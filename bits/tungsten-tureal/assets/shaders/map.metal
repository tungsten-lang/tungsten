#include <metal_stdlib>
using namespace metal;

struct Frame { float4 view, orbit, light, extent; };
struct Pose { int slot, casts; packed_float3 offset; float scale, c, s; };
struct Vertex { packed_float3 position, normal; uchar4 color; };
struct Varying {
    float4 screen [[position]];
    float3 world, normal, shadow;
    float4 color;
};

float3 rotateMap(float3 p,constant Pose &o) {
    return float3(o.c*p.x+o.s*p.z,p.y,o.c*p.z-o.s*p.x);
}

float3 lightClip(float3 world,constant Frame &f) {
    float3 light=normalize(f.light.xyz);
    float3 right=abs(light.y)>.9999 ? float3(1,0,0) : normalize(cross(float3(0,1,0),light));
    float3 up=cross(light,right);
    return float3(2.*dot(world,right)/f.light.w,2.*dot(world,up)/f.light.w,.5-dot(world,light)/(2.*f.light.w));
}

vertex float4 mapDepth(uint i [[vertex_id]],device const Vertex *v [[buffer(0)]],
                      constant Frame &f [[buffer(1)]],constant Pose &o [[buffer(2)]]) {
    return float4(lightClip(rotateMap(v[i].position,o)*o.scale+float3(o.offset),f),1);
}

vertex Varying mapVertex(uint i [[vertex_id]],device const Vertex *v [[buffer(0)]],
                        constant Frame &f [[buffer(1)]],constant Pose &o [[buffer(2)]]) {
    Varying a;
    a.world=rotateMap(v[i].position,o)*o.scale+float3(o.offset);
    a.normal=rotateMap(v[i].normal,o);
    a.color=float4(v[i].color)/255.;
    float2 ground=a.world.xz-f.view.xy;
    float across=dot(ground,f.orbit.xy*float2(1,-1));
    float forward=dot(ground,f.orbit.yx);
    float up=a.world.y*f.orbit.z-forward*f.orbit.w;
    float depth=a.world.y*f.orbit.w+forward*f.orbit.z;
    a.screen=float4(float2(across*f.extent.y/f.extent.x,up)*2./f.view.z,.5-depth/(4.*f.light.w),1);
    a.shadow=lightClip(a.world,f);
    return a;
}

float mapVisibility(float3 p,depth2d<float> shadow) {
    constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear,compare_func::less_equal);
    float2 uv=p.xy*float2(.5,-.5)+.5;
    float3 plane=cross(dfdx(p),dfdy(p));
    float2 slope=abs(plane.z)>1.e-9 ? -plane.xy/plane.z : float2(0.);
    if(any(abs(p.xy)>1.)) return 1.;
    float texel=1./float(shadow.get_width());
    float bias=(.35+min(3.,length(slope)*1.45))*texel;
    float lit=0.;
    for(int i=0;i<4;i++) {
        float2 delta=(float2(i&1,i>>1)-.5)*texel;
        lit+=shadow.sample_compare(s,uv+delta,p.z+dot(slope,delta*float2(2,-2))-bias);
    }
    return lit*.25;
}

// TUREAL_MAP_MATERIAL

fragment float4 mapColor(Varying in [[stage_in]],constant Frame &f [[buffer(1)]],depth2d<float> shadow [[texture(0)]]) {
    float lit=mapVisibility(in.shadow,shadow);
    return float4(mapSurface(in,f,lit),1);
}

struct Ink { packed_float2 xy,uv; uchar4 rgba; int font; };
struct Mark { float4 pos [[position]]; float2 uv; float4 color; int font [[flat]]; };
vertex Mark inkVertex(uint i [[vertex_id]],device const Ink *v [[buffer(0)]],constant Frame &f [[buffer(1)]]) {
    Ink a=v[i];
    Mark o;
    o.pos=float4(float2(a.xy)/f.extent.xy*float2(2,-2)+float2(-1,1),0,1);
    o.uv=a.uv;
    o.color=float4(a.rgba)/255.;
    o.font=a.font;
    return o;
}
fragment float4 inkColor(Mark in [[stage_in]],array<texture2d<float>,4> atlas [[texture(0)]]) {
    constexpr sampler s(coord::normalized,filter::linear,address::clamp_to_edge);
    float4 c=in.color;
    if(in.font>=0) c.a*=atlas[in.font].sample(s,in.uv).r;
    return c;
}
