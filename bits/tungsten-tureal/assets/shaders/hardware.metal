#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace metal::raytracing;

// Match PageVertex, native/metal_rt.m Hit and TUCamera.
struct Vertex {
    packed_float3 p,n;
    packed_float2 uv;
    uchar4 color;
};
struct Instance {
    device const Vertex *v;
    device const ushort *indices;
    texture2d<float> albedo;
    uint projection,mask;
    device const Vertex *rest;
    float eta,width;
    float4 tint,surface,filter;
    float4 x,y,z;
};
struct Camera {
    float4 eye,target,sun;
    uint width,height,textures,samples;
};
struct Lamp {
    float4 position,direction,intensity,radius;
};
struct Surface {
    float3 p,n,base,through;
    float mirror,power,opacity,eta,width;
    float3 axis;
    uint mask,id;
    bool back;
};
static_assert(sizeof(Vertex)==36 && sizeof(Instance)==144,"hit buffer layout");
constexpr sampler repeatUV(coord::normalized,address::repeat,filter::linear,mip_filter::linear);

inline float3 sky(float3 d,float3 sun) {
    float y=saturate(d.y*1.8f);
    float glow=saturate(dot(d,sun));
    return mix(float3(.94,.66,.45),float3(.045,.20,.48),sqrt(y))
        + float3(1,.54,.21)*(1.8f*powr(glow,12.f)+14.f*powr(glow,450.f));
}

inline bool closest(instance_acceleration_structure scene,device const Instance *meta,
                    ray r,uint mask,bool textures,float cone,thread Surface &s,bool simple=false,bool transmission=false) {
    intersector<triangle_data,instancing> query;
    query.assume_geometry_type(geometry_type::triangle);
    for(int layer=0;layer<(simple ? 1 : 12);layer++) {
        auto h=query.intersect(r,scene,mask);
        if(h.type==intersection_type::none) return false;
        device const Instance &m=meta[h.instance_id];
        s.mask=m.mask;
        s.id=h.instance_id;
        bool volume=(m.mask&128u)!=0;
        // Opaque sun blockers do not need vertex or texture fetches.
        if(mask==2 && m.surface.w==0.f && !volume) { s.opacity=1.f; return true; }
        uint k=h.primitive_id*3;
        uint3 idx=uint3(k,k+1,k+2);
        if(m.indices) idx=uint3(m.indices[k],m.indices[k+1],m.indices[k+2]);
        Vertex a=m.v[idx.x],b=m.v[idx.y],c=m.v[idx.z];
        float2 st=h.triangle_barycentric_coord;
        float3 w=float3(1.f-st.x-st.y,st);
        float3 p=a.p*w.x+b.p*w.y+c.p*w.z;
        float3 n=a.n*w.x+b.n*w.y+c.n*w.z;
        if(dot(n,n)<1e-8f) n=cross(float3(b.p)-float3(a.p),float3(c.p)-float3(a.p));
        s.p=r.origin+r.direction*h.distance;
        // A closed interface on the transmission path consumes normals
        // and medium properties only. Reflected sheen still reads albedo.
        if(transmission && volume) {
            if(m.projection==1) n=normalize(p);
            s.opacity=0;
        } else {
            float2 uv=a.uv*w.x+b.uv*w.y+c.uv*w.z;
            if(m.projection==1) {
                n=normalize(p);
                uv=float2(atan2(n.z,n.x)*.15915494f+.5f,acos(clamp(n.y,-1.f,1.f))*.31830989f);
            } else if(m.projection==2) {
                float3 axis=abs(n);
                uv=axis.y>max(axis.x,axis.z) ? p.xz : (axis.x>axis.z ? p.zy : p.xy);
            } else if(m.projection==3) uv=p.xy;
            float4 paint=(float4(a.color)*w.x+float4(b.color)*w.y+float4(c.color)*w.z)/255.f;
            float4 texel=1.f;
            if(!is_null_texture(m.albedo) && (textures || m.surface.w!=0.f)) {
                // Estimate the UV footprint of one pixel using the surface
                // area ratio. Propagate the cone through reflected segments.
                float3 ab=float3(b.p)-float3(a.p),ac=float3(c.p)-float3(a.p);
                float2 st1=float2(b.uv)-float2(a.uv),st2=float2(c.uv)-float2(a.uv);
                float density=m.projection==0 ? sqrt(abs(st1.x*st2.y-st1.y*st2.x)/max(length(cross(ab,ac)),1e-9f))
                    : m.projection==1 ? .25f/max(length(p),.0001f) : 1.f;
                float footprint=cone*h.distance*abs(m.surface.z)*density/max(length(m.x.xyz),1e-6f);
                float lod=log2(max(1.f,footprint*float(m.albedo.get_width())));
                texel=m.albedo.sample(repeatUV,uv*m.surface.z,level(lod));
            }
            float opacity=paint.a*m.tint.a*texel.a*m.filter.w;
            if(!simple && m.surface.w>0.f && opacity<m.surface.w) {
                r.min_distance=h.distance+max(.00015f,h.distance*2e-6f);
                if(r.min_distance>=r.max_distance) return false;
                continue;
            }
            s.opacity=m.surface.w<0.f ? saturate(opacity) : 1.f;
            s.through=s.opacity<.999f ? exp(m.filter.rgb*s.opacity)*(1.f-s.opacity) : float3(0);
            if(mask==2 && !volume) return true;
            s.base=paint.rgb*paint.rgb*m.tint.rgb*(textures ? texel.rgb : float3(1));
        }
        float3x3 basis=float3x3(m.x.xyz,m.y.xyz,m.z.xyz);
        float3 normal=cross(basis[1],basis[2])*n.x+cross(basis[2],basis[0])*n.y+cross(basis[0],basis[1])*n.z;
        s.n=normalize(normal);
        if(dot(s.n,r.direction)>0.f) s.n=-s.n;
        s.eta=m.eta;
        s.width=m.width;
        if(volume) {
            s.opacity=0;
            s.axis=normalize(cross(basis*(float3(b.p)-float3(a.p)),basis*(float3(c.p)-float3(a.p))));
            s.back=dot(s.axis,r.direction)>0.f;
            if(s.back) s.axis=-s.axis;
            if(dot(s.n,s.axis)<=0.f) s.n=s.axis;
        } else if(!simple && s.eta<.99999f) {
            float3 origin=m.rest[idx.x].p;
            s.axis=normalize(cross(basis*(float3(m.rest[idx.y].p)-origin),basis*(float3(m.rest[idx.z].p)-origin)));
            if(dot(s.axis,r.direction)>0.f) s.axis=-s.axis;
        }
        s.mirror=m.surface.x;
        s.power=m.surface.y;
        return true;
    }
    return false;
}

// Each entry identifies a placed solid. The most recently entered
// material occupies the segment. Removing an older overlapping volume
// leaves the top medium intact. Four levels cover nested containers.
struct Media { uint4 ids; uint count; };

inline bool solid(const thread Surface &s) { return (s.mask&128u)!=0; }
inline float3 absorption(device const Instance *meta,const thread Media &m,float distance) {
    return m.count ? exp(meta[m.ids[m.count-1]].filter.rgb*distance) : float3(1);
}

inline void start_inside(thread Media &m,const thread Surface &s) {
    // The first back face can be the camera's own enclosing surface.
    if(!m.count && solid(s) && s.back) { m.ids.x=s.id; m.count=1; }
}

inline bool transition(thread Media &m,const thread Surface &s) {
    if(s.back) {
        for(uint i=0;i<m.count;i++) if(m.ids[i]==s.id) {
            for(uint j=i+1;j<m.count;j++) m.ids[j-1]=m.ids[j];
            m.count--;
            break;
        }
    } else {
        if(m.count>=4) return false;
        m.ids[m.count++]=s.id;
    }
    return true;
}

// The material stores reciprocal IOR. Don't pop a solid on total
// internal reflection. Trace its next interface from the actual hit.
inline bool cross_glass(device const Instance *meta,thread Media &m,const thread Surface &s,
                        thread float3 &d,bool bend,thread float &loss) {
    Media next=m;
    if(!transition(next,s)) return false;
    loss=0;
    if(bend) {
        float before=m.count ? meta[m.ids[m.count-1]].eta : 1.f;
        float after=next.count ? meta[next.ids[next.count-1]].eta : 1.f;
        float ratio=after/before;
        if(abs(ratio-1.f)>1e-6f) {
            float3 normal=s.n;
            float3 outRay=refract(d,normal,ratio);
            if(dot(outRay,s.axis)>.0f) {
                normal=s.axis;
                outRay=refract(d,normal,ratio);
            }
            if(dot(outRay,outRay)<.5f) {
                float3 bounced=reflect(d,normal);
                d=dot(bounced,s.axis)>0.f ? bounced : reflect(d,s.axis);
                return true;
            }
            float cosine=ratio>1.f ? -dot(outRay,normal) : -dot(d,normal);
            float r=(1.f-ratio)/(1.f+ratio);
            loss=mix(r*r,1.f,powr(1.f-saturate(cosine),5.f));
            d=normalize(outRay);
        }
    }
    m=next;
    return true;
}

inline float3 visibility(instance_acceleration_structure scene,device const Instance *meta,
                         float3 p,float3 direction,float distance) {
    float3 light=1;
    Media media={};
    for(int i=0;i<10;i++) {
        Surface block;
        if(!closest(scene,meta,ray(p,direction,.001f,distance),2,false,0.f,block))
            return light*absorption(meta,media,distance);
        if(block.opacity>=.999f) return 0;
        float travel=length(block.p-p);
        start_inside(media,block);
        light*=absorption(meta,media,travel);
        if(solid(block)) {
            if(!transition(media,block)) return 0;
        } else light*=block.through;
        distance-=travel;
        if(distance<.002f) break;
        p=block.p;
    }
    return light;
}

// The camera, volume and photon kernels each specialize this flag.
// Alpha-tested geometry and optical sheets take the general path.
constant bool solidReference [[function_constant(1)]];

inline float3 surface_visibility(instance_acceleration_structure scene,device const Instance *meta,
                         float3 p,float3 direction,float distance) {
    if(!solidReference) return visibility(scene,meta,p,direction,distance);
    // Opaque or closed glass only. No UVs, mip selection, alpha
    // rejection, sheet transmission or smooth normals in this query.
    intersector<triangle_data,instancing> query;
    query.assume_geometry_type(geometry_type::triangle);
    float3 light=1;
    Media media={};
    for(int i=0;i<10;i++) {
        auto hit=query.intersect(ray(p,direction,.001f,distance),scene,2);
        if(hit.type==intersection_type::none) return light*absorption(meta,media,distance);
        Surface block;
        block.id=hit.instance_id;
        block.mask=meta[block.id].mask;
        if(!solid(block)) return 0;
        // The instance descriptor uses Metal's default clockwise
        // winding. The outward-wound shell uses the opposite convention.
        block.back=!hit.triangle_front_facing;
        block.p=p+direction*hit.distance;
        float travel=length(block.p-p);
        start_inside(media,block);
        light*=absorption(meta,media,travel);
        if(!transition(media,block)) return 0;
        distance-=travel;
        if(distance<.002f) break;
        p=block.p;
    }
    return light;
}

// Bounded medium. All three passes use world coordinates,
// including lights and blockers outside the camera frustum.
struct Projector {
    float4 position,direction,intensity,focus,gain;
};
struct Field {
    float4 lower,upper;
    uint side,orders,beams,bend;
    Projector beam[4];
    float4 density;
};
static_assert(sizeof(Field)==384,"TUField");
constexpr sampler clampLinear(coord::normalized,address::clamp_to_edge,filter::linear);
inline uint address3(uint3 p,uint n) { return p.x+n*(p.y+n*p.z); }

// Clip both incident light and eye segments against the same medium.
// A lamp can be far outside the volume and still illuminate it.
inline float2 air_interval(float3 p,float3 d,float limit,constant Field &v) {
    float3 inv=1.f/select(d,float3(1e-8f),abs(d)<1e-8f);
    float3 ta=(v.lower.xyz-p)*inv,tb=(v.upper.xyz-p)*inv;
    float3 a=min(ta,tb),b=max(ta,tb);
    return float2(max(0.f,max(a.x,max(a.y,a.z))),min(limit,min(b.x,min(b.y,b.z))));
}

constexpr sampler periodic(coord::normalized,address::repeat,filter::linear);

// Density is stored as a dimensionless periodic lattice. Integrate only
// the part inside the box. Unit grids reduce to the homogeneous solution.
inline float attenuation(float3 p,float3 d,float limit,constant Field &v,texture3d<half> grid) {
    float2 range=air_interval(p,d,limit,v);
    float lengthInAir=max(0.f,range.y-range.x);
    if(!v.density.w || lengthInAir==0.f) return exp(-v.lower.w*lengthInAir);
    float3 extent=v.upper.xyz-v.lower.xyz;
    float3 span=d*lengthInAir/extent;
    uint count=clamp(uint(ceil(length(span)*v.density.w)),1u,12u);
    float3 step=span/float(count);
    float3 uv=(p-v.lower.xyz+d*range.x)/extent-v.density.xyz+.5f*step;
    float sum=0;
    for(uint i=0;i<count;i++) {
        sum+=float(grid.sample(periodic,uv).x);
        uv+=step;
    }
    return exp(-v.lower.w*lengthInAir*sum/float(count));
}

kernel void inject_air(instance_acceleration_structure scene [[buffer(0)]],
                       device const Instance *meta [[buffer(1)]],constant Camera &c [[buffer(3)]],
                       device const Lamp *lamps [[buffer(4)]],constant Field &v [[buffer(5)]],
                       device uchar4 *links [[buffer(6)]],texture3d<half,access::write> direct [[texture(0)]],
                       texture3d<half> grid [[texture(5)]],uint3 id [[thread_position_in_grid]]) {
    float3 step=(v.upper.xyz-v.lower.xyz)/float(v.side);
    float3 p=v.lower.xyz+(float3(id)+.5f)*step;
    float sigma=v.lower.w;
    if(v.density.w) sigma*=float(grid.sample(periodic,(float3(id)+.5f)/float(v.side)-v.density.xyz).x);
    float3 sun=normalize(c.sun.xyz);
    float3 sunPass=surface_visibility(scene,meta,p,sun,10000.f)*attenuation(p,sun,10000.f,v,grid);
    float3 light=float3(.009,.014,.022)+float3(.19,.118,.065)*sunPass;
    for(uint j=0;j<uint(c.sun.w)+v.beams;j++) {
        float4 position,direction,intensity;
        float radius=.01f;
        if(j<uint(c.sun.w)) {
            device const Lamp &l=lamps[j];
            position=l.position; direction=l.direction; intensity=l.intensity; radius=l.radius.x;
        } else {
            constant Projector &b=v.beam[j-uint(c.sun.w)];
            position=b.position; direction=b.direction; intensity=b.intensity;
        }
        float3 delta=position.xyz-p;
        float d2=dot(delta,delta),range2=position.w*position.w;
        if(d2>=range2 || d2<1e-7f) continue;
        float len=sqrt(d2);
        float3 L=delta/len;
        float angle=dot(-L,direction.xyz);
        if(angle<=direction.w) continue;
        float falloff=1.f-d2/range2;
        float reach=len-radius;
        float3 pass=reach>.001f ? surface_visibility(scene,meta,p,L,reach) : float3(1);
        light+=pass*intensity.rgb*(.07957747f*smoothstep(direction.w,intensity.w,angle)*falloff*falloff*
            attenuation(p,L,len,v,grid)/max(.36f,d2));
    }
    direct.write(half4(half3(light*v.upper.w),half(min(sigma,65504.f))),id);
    if(v.orders<2) return;
    // One trace per undirected link. A filter stores three spectral
    // transmittances so later orders cannot leak white light through it.
    uint base=3*address3(id,v.side);
    for(uint axis=0;axis<3;axis++) {
        float3 axisDir=0; axisDir[axis]=1;
        float3 w=id[axis]+1==v.side ? float3(0) : surface_visibility(scene,meta,p,axisDir,step[axis]);
        links[base+axis]=uchar4(uchar3(saturate(w)*255.f+.5f),0);
    }
}

kernel void scatter_air(constant Field &v [[buffer(5)]],device const uchar4 *links [[buffer(6)]],
                        texture3d<half,access::read> direct [[texture(0)]],
                        texture3d<half,access::read> prior [[texture(1)]],
                        texture3d<half,access::write> result [[texture(2)]],
                        uint3 id [[thread_position_in_grid]]) {
    float3 step=(v.upper.xyz-v.lower.xyz)/float(v.side);
    float4 local=float4(direct.read(id));
    float3 total=0;
    uint base=address3(id,v.side)*3;
    for(uint a=0;a<3;a++) {
        uint3 axis=0; axis[a]=1;
        if(id[a]+1<v.side) {
            float4 src=float4(prior.read(id+axis));
            total+=src.rgb*float3(links[base+a].rgb)*(1.f-exp(-step[a]*src.a));
        }
        if(id[a]>0) {
            float4 src=float4(prior.read(id-axis));
            total+=src.rgb*float3(links[3*address3(id-axis,v.side)+a].rgb)*(1.f-exp(-step[a]*src.a));
        }
    }
    result.write(half4(half3(local.rgb+total*(v.upper.w/(6.f*255.f))),half(local.a)),id);
}

// Midpoint quadrature clipped to the current ray segment. Weight each
// step by exact Beer-Lambert extinction, even when the last step is short.
inline float4 integrate_air(float3 p,float3 d,float limit,constant Field &v,
                            texture3d<half> air,uint budget) {
    float2 bounds=air_interval(p,d,limit,v);
    float lo=bounds.x,hi=bounds.y;
    if(hi<=lo) return float4(0,0,0,1);
    float3 extent=v.upper.xyz-v.lower.xyz;
    uint count=clamp(uint(ceil(length(d*(hi-lo)/extent)*v.side)),1u,budget);
    float step=(hi-lo)/float(count);
    float pass=exp(-step*v.lower.w);
    float3 coord=(p-v.lower.xyz+d*(lo+.5f*step))/extent;
    float3 delta=d*step/extent;
    float3 light=0;
    float weight=1;
    for(uint i=0;i<count;i++) {
        float4 cell=float4(air.sample(clampLinear,coord));
        if(v.density.w) pass=exp(-step*cell.a);
        light+=weight*cell.rgb*(1.f-pass);
        weight*=pass;
        coord+=delta;
    }
    return float4(light,weight);
}

// A thin optical sheet with a shaped entrance and the undeformed
// triangle's orientation at the exit plane. Move all the way to the
// rear interface to avoid recrossing the displaced front surface.
inline bool transmit(thread const Surface &s,thread float3 &p,thread float3 &d) {
    float3 inside=refract(d,s.n,s.eta);
    float3 outgoing=refract(inside,s.axis,1.f/s.eta);
    if(dot(outgoing,outgoing)<.5f || dot(inside,s.axis)>=-.001f) return false;
    p+=inside*(s.width/max(.18f,-dot(inside,s.axis)));
    d=normalize(outgoing);
    return true;
}

inline float3x3 light_frame(float3 forward) {
    float3 up=abs(forward.y)<.99f ? float3(0,1,0) : float3(0,0,1);
    float3 right=normalize(cross(forward,up));
    return float3x3(right,cross(right,forward),forward);
}

inline void deposit(device atomic_uint *flux,int2 pixel,uint layer,uint pitch,uint n,float3 power) {
    if(any(pixel<0) || any(pixel>=int(n))) return;
    uint base=3*((layer*pitch+uint(pixel.y))*pitch+uint(pixel.x));
    uint3 q=uint3(saturate(power)*512.f+.5f);
    for(uint j=0;j<3;j++) atomic_fetch_add_explicit(flux+base+j,q[j],memory_order_relaxed);
}

kernel void trace_photons(instance_acceleration_structure scene [[buffer(0)]],
                          device const Instance *meta [[buffer(1)]],constant Field &v [[buffer(5)]],
                          device atomic_uint *flux [[buffer(7)]],constant uint &pitch [[buffer(8)]],
                          texture3d<half> grid [[texture(5)]],uint3 id [[thread_position_in_grid]]) {
    constant Projector &l=v.beam[id.z];
    uint n=uint(l.focus.w);
    if(any(id.xy>=n)) return;
    float3x3 basis=light_frame(l.direction.xyz);
    float2 coord=(float2(id.xy)+.5f)*(2.f/float(n))-1.f;
    if(dot(coord,coord)>1.f) return;
    float3 d=normalize(basis*float3(coord*l.focus.z,1));
    float cosTheta=dot(d,l.direction.xyz);
    float3 energy=smoothstep(l.direction.w,l.intensity.w,cosTheta)*cosTheta*cosTheta*cosTheta;
    float3 p=l.position.xyz;
    float remaining=l.position.w;
    bool focused=false;
    Media media={};
    uint gate=8u<<id.z;
    for(int layer=0;layer<14;layer++) {
        Surface s;
        if(remaining<=.001f || !closest(scene,meta,ray(p,d,.001f,remaining),3|gate,false,0.f,s,solidReference,solidReference)) return;
        float segment=length(s.p-p);
        remaining-=segment;
        start_inside(media,s);
        if(media.count) energy*=absorption(meta,media,segment);
        else if(v.side) energy*=attenuation(p,d,segment,v,grid);
        p=s.p;
        if(solid(s)) {
            float loss;
            bool enabled=(s.mask&gate)!=0;
            if(!cross_glass(meta,media,s,d,enabled,loss)) return;
            energy*=1.f-loss;
            focused=focused || (enabled && s.eta<.99999f);
            continue;
        }
        float3 projected=(p-l.position.xyz)*basis;
        if(s.opacity>=.999f) {
            if(!focused || abs(projected.z-l.focus.x)>l.focus.y) return;
            float2 hit=(.5f+.5f*projected.xy/(projected.z*l.focus.z))*float(n)-.5f;
            int2 base=int2(floor(hit));
            float2 f=fract(hit);
            energy*=saturate(dot(-d,s.n));
            deposit(flux,base,id.z,pitch,n,energy*((1-f.x)*(1-f.y)));
            deposit(flux,base+int2(1,0),id.z,pitch,n,energy*(f.x*(1-f.y)));
            deposit(flux,base+int2(0,1),id.z,pitch,n,energy*((1-f.x)*f.y));
            deposit(flux,base+1,id.z,pitch,n,energy*(f.x*f.y));
            return;
        }
        energy*=s.through;
        if((s.mask&gate) && s.eta<.99999f) {
            if(!transmit(s,p,d)) return;
            remaining-=length(p-s.p);
            focused=true;
        }
    }
}

kernel void resolve_photons(constant Field &v [[buffer(5)]],device const uint *flux [[buffer(7)]],
                            constant uint &pitch [[buffer(8)]],texture2d_array<half,access::write> atlas [[texture(3)]],
                            uint3 id [[thread_position_in_grid]]) {
    constant Projector &l=v.beam[id.z];
    float3 sum=0;
    if(all(id.xy<uint(l.focus.w))) {
        for(int j=-1;j<=1;j++) for(int i=-1;i<=1;i++) {
            int2 q=int2(id.xy)+int2(i,j);
            if(any(q<0) || any(q>=int(l.focus.w))) continue;
            uint b=3*((id.z*pitch+uint(q.y))*pitch+uint(q.x));
            sum+=float3(flux[b],flux[b+1],flux[b+2])*float((i?1:2)*(j?1:2));
        }
    }
    sum*=l.intensity.rgb*l.gain.x/(512.f*16.f*l.focus.x*l.focus.x);
    atlas.write(half4(half3(min(sum,65504.f)),1),id.xy,id.z);
}

inline float3 focused_light(float3 p,constant Field &v,texture2d_array<half> atlas) {
    float3 sum=0;
    for(uint j=0;j<v.beams;j++) {
        constant Projector &l=v.beam[j];
        float3 pos=(p-l.position.xyz)*light_frame(l.direction.xyz);
        if(pos.z<=0.f || abs(pos.z-l.focus.x)>l.focus.y) continue;
        float2 uv=.5f+.5f*pos.xy/(pos.z*l.focus.z);
        if(all(uv>=0.f) && all(uv<1.f))
            sum+=float3(atlas.sample(clampLinear,uv*(l.focus.w/float(atlas.get_width())),j).rgb);
    }
    return sum;
}

constant bool interactive [[function_constant(0)]];
constant bool batchShadows [[function_constant(2)]];

// Bound the reflected path to one texture lookup at its first surface.
// Weak reflections use the sky. Strong mirrors retain off-camera hits
// without recursively launching a new shadow ray for every lamp.
inline float3 reflected_light(instance_acceleration_structure scene,device const Instance *meta,
                              float3 p,float3 d,float3 sun,bool textures,float cone,float mirror) {
    float3 background=sky(d,sun);
    if(mirror<.5f) return .32f*background;
    Surface h;
    if(!closest(scene,meta,ray(p,d,.001f,10000.f),4,textures,cone,h)) return background;
    float3 hit=h.base*(h.power+.23f+saturate(dot(h.n,sun))*float3(2.9,1.97,1.19));
    return mix(hit,background,1.f-exp(-.000076f*length_squared(h.p-p)));
}

// The inline and batched paths compute the same spectral visibility.
// Save the unoccluded RGB contribution including the camera path weight.
// Each pixel owns its list, so resolving it needs no floating-point atomics.
struct ShadowRay {
    packed_float3 p;
    float reach;
    packed_float3 direction;
    uint prior;
    packed_float3 contribution;
};
struct PathColor { packed_float3 radiance; uint pixel; };
static_assert(sizeof(ShadowRay)==44 && sizeof(PathColor)==16,"shadow buffer layout");
// Only the most recent job for a pixel owns its accumulated path.
// The high bit marks that job. All older links are plain indices.
constant uint endOfList=0x7fffffffu;
constant uint listHead=0x80000000u;

inline bool defer_shadow(device ShadowRay *rays,device atomic_uint *args,uint capacity,
                         thread uint &head,float3 p,float3 direction,float reach,float3 energy) {
    if(!batchShadows) return false;
    // One reservation for all participating lanes. Dense groups are
    // cheaper to trace in place. On overflow the caller traces inline.
    uint lanes=simd_sum(1u);
    if(lanes>19) return false;
    uint offset=simd_prefix_exclusive_sum(1u);
    uint start=0;
    if(simd_is_first()) {
        start=atomic_fetch_add_explicit(args+3,lanes,memory_order_relaxed);
        uint groups=(min(capacity,start+lanes)+63)/64;
        atomic_fetch_max_explicit(args,groups,memory_order_relaxed);
    }
    uint index=simd_broadcast_first(start)+offset;
    if(index>=capacity) return false;
    rays[index]=ShadowRay{p,reach,direction,head,energy};
    head=index;
    return true;
}

inline void develop(texture2d<float,access::write> pixels,constant Camera &c,uint2 id,float3 color) {
    float2 screen=1.f/float2(c.width,c.height);
    float2 uv=(float2(id)+.5f)*screen*2.f-1.f;
    float3 x=color*(1.12f-.18f*dot(uv,uv))/float(c.samples);
    float3 rgb=saturate(x*(2.51f*x+.03f)/(x*(2.43f*x+.59f)+.14f));
    pixels.write(float4(powr(rgb,float3(.454545f)),1),id);
}

kernel void trace_shadows(instance_acceleration_structure scene [[buffer(0)]],
                          device const Instance *meta [[buffer(1)]],
                          texture2d<float,access::write> pixels [[texture(4)]],constant Camera &c [[buffer(3)]],
                          device const PathColor *paths [[buffer(10)]],
                          device ShadowRay *rays [[buffer(9)]],
                          device atomic_uint *args [[buffer(11)]],constant uint &capacity [[buffer(12)]],
                          uint index [[thread_position_in_grid]]) {
    if(index>=min(capacity,atomic_load_explicit(args+3,memory_order_relaxed))) return;
    device ShadowRay &r=rays[index];
    float3 pass=surface_visibility(scene,meta,r.p,r.direction,r.reach);
    // A single queued contribution needs no dependency on other lanes.
    if(r.prior==(listHead|endOfList)) {
        PathColor path=paths[index];
        develop(pixels,c,uint2(path.pixel%c.width,path.pixel/c.width),
            float3(path.radiance)+pass*float3(r.contribution));
    } else r.contribution=pass*float3(r.contribution);
}

// Every ray in a list has finished before this indirect dispatch.
kernel void resolve_shadows(texture2d<float,access::write> pixels [[texture(4)]],
                            constant Camera &c [[buffer(3)]],device const ShadowRay *rays [[buffer(9)]],
                            device const PathColor *paths [[buffer(10)]],
                            device atomic_uint *args [[buffer(11)]],constant uint &capacity [[buffer(12)]],
                            uint index [[thread_position_in_grid]]) {
    if(index>=min(capacity,atomic_load_explicit(args+3,memory_order_relaxed))) return;
    uint next=rays[index].prior;
    if(!(next&listHead) || next==(listHead|endOfList)) return;
    PathColor path=paths[index];
    float3 color=float3(path.radiance)+rays[index].contribution;
    for(uint i=next&~listHead;i!=endOfList;i=rays[i].prior) color+=rays[i].contribution;
    develop(pixels,c,uint2(path.pixel%c.width,path.pixel/c.width),color);
}

inline float3 radiance(instance_acceleration_structure scene,device const Instance *meta,
                       float3 eye,float3 d,float3 sun,bool textures,float cone,device const Lamp *lamps,uint count,
                       constant Field &v,texture3d<half> air,texture2d_array<half> atlas,
                       device ShadowRay *rays,device atomic_uint *args,uint capacity,thread uint &head) {
    float3 color=0,weight=1,p=eye;
    uint mask=1;
    int bounces=0;
    Media media={};
    for(int i=0;i<14;i++) {
        Surface s;
        bool found=closest(scene,meta,ray(p,d,.001f,10000.f),mask,textures,cone,s,solidReference,batchShadows);
        if(found) start_inside(media,s);
        if(media.count) {
            if(!found) break;
            weight*=absorption(meta,media,length(s.p-p));
        } else if(v.side) {
            uint budget=interactive ? (bounces ? 3u : 8u) : (bounces ? 4u : 16u);
            float4 result=integrate_air(p,d,found ? length(s.p-p) : 10000.f,v,air,budget);
            color+=weight*result.rgb;
            weight*=result.a;
        }
        if(!found) {
            color+=weight*sky(d,sun);
            break;
        }
        if(solid(s)) {
            bool exterior=media.count==0;
            float3 reflected=reflect(d,s.n);
            float loss;
            if(!cross_glass(meta,media,s,d,v.bend!=0,loss)) break;
            if(exterior && loss>0.f) {
                float3 sheen=sky(reflected,sun);
                if(!interactive && i==0) {
                    Surface mirror;
                    if(closest(scene,meta,ray(s.p,reflected,.001f,10000.f),4,textures,cone,mirror,solidReference))
                        sheen=mirror.base*(mirror.power+.23f+saturate(dot(mirror.n,sun)));
                }
                color+=weight*loss*sheen;
            }
            weight*=1.f-loss;
            p=s.p;
            continue;
        }
        float haze=media.count ? 0.f : 1.f-exp(-.000076f*length_squared(s.p-p));
        color+=weight*haze*sky(d,sun);
        weight*=1.f-haze;
        float3 n=s.n;
        float3 ambient=mix(float3(.105,.079,.065),float3(.34,.47,.72),.5f+.5f*n.y);
        float3 direct=(v.bend&2) && s.opacity>=.999f ? s.base*focused_light(s.p,v,atlas) : float3(0);
        float nl=saturate(dot(n,sun));
        if(nl>0.f) {
            float spec=powr(saturate(dot(n,normalize(sun-d))),96.f);
            float3 diffuseSpec=s.base*nl+spec*(.12f+3.f*s.mirror);
            float3 irradiance=float3(2.9,1.97,1.19);
            if(!defer_shadow(rays,args,capacity,head,s.p+n*.001f,sun,10000.f,
                             weight*s.opacity*(irradiance*diffuseSpec)))
                direct+=surface_visibility(scene,meta,s.p+n*.001f,sun,10000.f)*irradiance*diffuseSpec;
        }
        for(uint j=0;j<count;j++) {
            device const Lamp &l=lamps[j];
            float3 toLight=l.position.xyz-s.p;
            float d2=dot(toLight,toLight),range2=l.position.w*l.position.w;
            if(d2>=range2 || dot(n,toLight)<=0.f) continue;
            float len=sqrt(d2);
            float3 L=toLight/len;
            float angle=dot(-L,l.direction.xyz);
            if(angle<=l.direction.w) continue;
            float energy=smoothstep(l.direction.w,l.intensity.w,angle);
            float falloff=1.f-d2/range2;
            float3 flux=l.intensity.rgb*(energy*falloff*falloff/max(d2,.04f));
            float reach=len-l.radius.x;
            float gloss=powr(saturate(dot(n,normalize(L-d))),96.f);
            float3 diffuseSpec=s.base*dot(n,L)+gloss*(.13f+2.8f*s.mirror);
            if(reach>.001f) {
                if(defer_shadow(rays,args,capacity,head,s.p+n*.001f,L,reach,
                                weight*s.opacity*flux*diffuseSpec)) continue;
                flux*=surface_visibility(scene,meta,s.p+n*.001f,L,reach);
            }
            direct+=flux*diffuseSpec;
        }
        float fresnel=powr(1.f-saturate(dot(-d,n)),5.f);
        float reflectivity=s.mirror+(1.f-s.mirror)*fresnel*.55f;
        color+=weight*s.opacity*(s.base*(ambient*(1.f-reflectivity)+s.power)+direct);
        if(s.opacity<.999f) {
            weight*=s.through;
            p=s.p;
            if(!solidReference && v.bend && s.eta<.99999f && !transmit(s,p,d)) {
                if(++bounces>2) break;
                d=reflect(d,s.n);
                mask=4;
            }
        } else {
            if(s.mirror<=0.f || ++bounces>2) break;
            weight*=reflectivity*mix(float3(1),sqrt(s.base),.37f);
            p=s.p+n*.001f;
            d=reflect(d,n);
            if(interactive) {
                color+=weight*reflected_light(scene,meta,p,d,sun,textures,cone,s.mirror);
                break;
            }
            mask=4;
        }
        if(max(weight.x,max(weight.y,weight.z))<.012f) break;
    }
    return color;
}

kernel void trace_scene(instance_acceleration_structure scene [[buffer(0)]],
                        device const Instance *meta [[buffer(1)]], texture2d<float,access::write> pixels [[texture(4)]],
                        constant Camera &c [[buffer(3)]], device const Lamp *lamps [[buffer(4)]],
                        constant Field &v [[buffer(5)]],texture3d<half> air [[texture(0)]],
                        texture2d_array<half> atlas [[texture(3)]],
                        device ShadowRay *rays [[buffer(9)]],device PathColor *paths [[buffer(10)]],
                        device atomic_uint *args [[buffer(11)]],constant uint &capacity [[buffer(12)]],
                        uint2 id [[thread_position_in_grid]]) {
    float3 f=normalize(c.target.xyz-c.eye.xyz);
    float3 right=normalize(cross(f,abs(f.y)>.9999f ? float3(0,0,-1) : float3(0,1,0)));
    float3 up=cross(right,f);
    uint head=endOfList;
    float3 color=0;
    const float2 taps[4]={float2(.375,.125),float2(.875,.375),float2(.125,.625),float2(.625,.875)};
    float2 screen=1.f/float2(c.width,c.height);
    for(uint i=0;i<(solidReference ? 1u : c.samples);i++) {
        float2 uv=((float2(id)+((solidReference || c.samples==1) ? float2(.5f) : taps[i]))*screen*2.f-1.f)*c.eye.w;
        float3 d=normalize(f+right*uv.x*c.target.w-up*uv.y);
        color+=radiance(scene,meta,c.eye.xyz,d,normalize(c.sun.xyz),c.textures!=0,2.f*c.eye.w*screen.y,lamps,uint(c.sun.w),v,air,atlas,rays,args,capacity,head);
    }
    // Each pixel writes its own head. A full queue leaves the remaining
    // contributions inline and never publishes a partial list node.
    if(batchShadows && head!=endOfList) {
        paths[head]=PathColor{color,id.x+c.width*id.y};
        rays[head].prior|=listHead;
    } else develop(pixels,c,id,color);
}
