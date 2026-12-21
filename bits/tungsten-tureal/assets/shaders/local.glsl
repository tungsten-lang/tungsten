// Shared by the opaque, reflected and sea passes.
uniform int lightCount;
uniform vec4 lightSource[12], lightDirection[12], lightPower[12];
uniform vec4 lightBounds; // XZ origin, reciprocal cell size, cells per side
uniform sampler2D lightAtlas;
vec4 lightTexel(int id) {
    return texelFetch(lightAtlas,ivec2(id&255,id>>8),0);
}
ivec2 lightList(vec2 p) {
    if(lightBounds.w==0.) return ivec2(0);
    vec2 cell=floor((p-lightBounds.xy)*lightBounds.z);
    if(any(lessThan(cell,vec2(0))) || any(greaterThanEqual(cell,lightBounds.ww))) return ivec2(0);
    return ivec2(lightTexel(int(cell.x)+int(cell.y)*int(lightBounds.w)).xy);
}
uniform sampler2D localMap;
// Fixed sources precede the moving set, in the same order as cube faces.
// Pack four sizes per register for the 256 stationary and 12 moving lamps.
uniform vec4 lampWidths[67];
uniform vec2 localDisk; // radius in world units, comparison boundary in pixels
uniform ivec3 localLayout; // tile pixels, columns, number of stationary lamps
int readLamp(int i,int first,out vec4 source,out vec4 axis,out vec4 power) {
    if(i<lightCount) {
        source=lightSource[i];
        axis=lightDirection[i];
        power=lightPower[i];
        return localLayout.z+i;
    }
    int ref=first+i-lightCount;
    int base=int(lightTexel(ref>>2)[ref&3]);
    source=lightTexel(base);
    axis=lightTexel(base+1);
    power=lightTexel(base+2);
    return (base-int(lightBounds.w*lightBounds.w))/3;
}

// A cleared texel is white in either format. Scalar maps encode depth
// in RG. RGB16 filters mark independent depth comparisons with alpha 0.
vec3 bandDepth(vec4 z) {
    return z.a<.5 ? z.rgb : vec3(z.r+z.g/255.);
}
float lampDistance(ivec2 p) {
    vec3 z=bandDepth(texelFetch(localMap,p,0));
    return min(z.r,min(z.g,z.b));
}

vec3 litTap(ivec2 p,float receiver) {
    return step(receiver,bandDepth(texelFetch(localMap,p,0)));
}

// The border covers the four adjacent comparisons at a cube edge.
// Larger offsets must be projected independently, even across corners.
vec2 lampTexel(int index,vec3 p,out ivec2 origin) {
    float size=float(localLayout.x);
    vec3 a=abs(p);
    vec2 uv;
    int face;
    if(a.x>=a.y && a.x>=a.z) {
        face=p.x>0. ? 0 : 1;
        uv=vec2(sign(p.x)*p.z,p.y)/a.x;
    } else if(a.y>=a.z) {
        face=p.y>0. ? 2 : 3;
        uv=vec2(sign(p.y)*p.x,p.z)/a.y;
    } else {
        face=p.z>0. ? 4 : 5;
        uv=vec2(-sign(p.z)*p.x,p.y)/a.z;
    }
    int tile=index*6+face;
    // Half a tile of margin on either side of the quotient, even at
    // the maximum layout of 1608 faces in 41 columns.
    int row=int((float(tile)+.5)/float(localLayout.y));
    origin=ivec2(tile-row*localLayout.y,row)*localLayout.x;
    return .5*((size-2.)*uv+size-1.);
}

vec3 lampCompare(int index,vec3 p,float depth) {
    ivec2 origin;
    vec2 texel=lampTexel(index,p,origin);
    ivec2 q=origin+ivec2(texel);
    vec2 f=fract(texel);
    return mix(mix(litTap(q,depth),litTap(q+ivec2(1,0),depth),f.x),
               mix(litTap(q+ivec2(0,1),depth),litTap(q+ivec2(1),depth),f.x),f.y);
}

// Direct center ray for GI, shafts and the standard surface filter.
vec3 localLight(int index,vec3 ray,float range,vec3 normal,float cosine) {
    if(localLayout.x==0) return vec3(1.);
    float size=float(localLayout.x);
    float dist=length(ray);
    if(dist<.001*range) return vec3(1.);
    vec3 p=ray+normal*(1.-cosine)*dist*2.1/size;
    return lampCompare(index,p,length(p)/range*(1.-1.4/size)-.00015);
}

// Opposite pairs give a zero-mean disk without frame-dependent noise.
vec2 diskOffset(int i) {
    const vec2 samples[6]=vec2[6](
        vec2(.35,.43),vec2(-.12,.87),vec2(.90,.11),
        vec2(.50,-.72),vec2(.12,-.24),vec2(-.67,-.51));
    return samples[i>>1]*((i&1)==0 ? 1. : -1.);
}

// Estimate the depth of the receiver plane along an offset direction.
// Clamp at grazing incidence where nearly parallel rays miss the plane.
float lampPlane(vec3 direction,vec3 n,float front,float center) {
    return center*front/clamp(-dot(n,direction),front*.75,front*1.5);
}

// Bilinear weights act on blocker contributions, never on the raw
// depth. Filtering depth itself would blend the background into a
// silhouette and invent occluders as a narrow shadow moves.
vec2 blockerTap(ivec2 q,float plane) {
    float z=lampDistance(q);
    return z<plane ? vec2(z,1.) : vec2(0.);
}
vec2 blockerFootprint(int index,vec3 dir,float plane) {
    ivec2 origin;
    vec2 t=lampTexel(index,dir,origin);
    ivec2 q=origin+ivec2(t);
    vec2 f=fract(t);
    return mix(mix(blockerTap(q,plane),blockerTap(q+ivec2(1,0),plane),f.x),
               mix(blockerTap(q+ivec2(0,1),plane),blockerTap(q+ivec2(1),plane),f.x),f.y);
}

// Percentage-closer soft shadows for a disk emitter. Search radial
// depths, then project the emitter through the mean blocker distance.
vec3 surfaceLight(int index,vec3 ray,float range,vec3 n,float cosine,float energy) {
    // Retain the center filter on dim fill light. Fade in the radius
    // continuously to keep the transition stable under a moving beam.
    if(localLayout.x==0) return vec3(1.);
    if(localDisk.x<=0. || gl_FragCoord.x<localDisk.y || energy<=.08)
        return localLight(index,ray,range,n,cosine);
    float emitter=localDisk.x*lampWidths[index>>2][index&3];
    float radius=emitter*smoothstep(.08,.22,energy);
    if(radius<=0.) return localLight(index,ray,range,n,cosine);
    float size=float(localLayout.x), dist=length(ray);
    if(dist<.001*range) return vec3(1.);
    vec3 p=ray+n*(1.-cosine)*dist*2.1/size;
    float d=length(p), depth=d/range*(1.-1.4/size)-.00015;
    vec3 center=lampCompare(index,p,depth);
    vec3 w=p/d;
    float front=-dot(n,w);
    if(front<.05) return center;
    vec3 u=normalize(cross(w,abs(w.y)<.95 ? vec3(0,1,0) : vec3(1,0,0)));
    mat2x3 basis=mat2x3(u,cross(w,u));
    float search=min(.35,2.*radius/d);
    float sum=0., hits=0.;
    if(emitter>.15) {
        // A thin blocker can fall between all eight outer rays. For
        // broad emitters cover the inner disk and center as well.
        for(int j=0;j<17;j++) {
            vec2 offset=diskOffset(j&7)*(j<8 ? 1. : j<16 ? .28 : 0.);
            vec3 dir=normalize(w+basis*offset*search);
            float plane=lampPlane(dir,n,front,depth);
            vec2 b=blockerFootprint(index,dir,plane);
            sum+=b.x*depth/plane;
            hits+=b.y;
        }
    } else for(int j=0;j<8;j++) {
        vec3 dir=normalize(w+basis*diskOffset(j)*search);
        ivec2 origin;
        vec2 t=lampTexel(index,dir,origin);
        float z=lampDistance(origin+ivec2(t+.5));
        if(z<lampPlane(dir,n,front,depth)) {
            // Express the blocker separation along the center ray.
            // A parallel occluder then gives the same estimate on both
            // sides of an edge even when only a few taps hit it.
            sum+=z*depth/lampPlane(dir,n,front,depth);
            hits+=1.;
        }
    }
    if(hits==0.) return center;
    float blocker=max(sum*range/hits,.001*range);
    float width=min(search,radius*(1./blocker-1./d));
    if(width<=.5/size) return center;
    vec3 visible=vec3(0.);
    for(int j=0;j<12;j++) {
        vec3 dir=normalize(w+basis*diskOffset(j)*width);
        visible+=lampCompare(index,dir,lampPlane(dir,n,front,depth));
    }
    return mix(center,visible/12.,min(1.,hits)*smoothstep(.5,2.,width*size));
}

// Existing scalar shaders and depth probes retain their visibility API.
float localVisibility(int i,vec3 v,float r,vec3 n,float c) {
    vec3 t=localLight(i,v,r,n,c);
    return (t.r+t.g+t.b)/3.;
}
float surfaceVisibility(int i,vec3 v,float r,vec3 n,float c,float energy) {
    vec3 t=surfaceLight(i,v,r,n,c,energy);
    return (t.r+t.g+t.b)/3.;
}

// Diagnostic channels 16..271 isolate a stationary source on stock
// materials. Keep a small amount of surface detail in the unlit area.
vec3 lampView(int channel,vec3 position,vec3 n,vec3 albedo,bool sea) {
    int index=channel-16;
    vec3 base=vec3(.038,.084,.124)*(.67+albedo)*(.8+.2*n.y);
    if(index<0 || index>=localLayout.z || localLayout.x==0) return base;
    int id=int(lightBounds.w*lightBounds.w)+3*index;
    vec4 src=lightTexel(id),axis=lightTexel(id+1),power=lightTexel(id+2);
    vec3 ray=position-src.xyz;
    float d2=max(.00001,dot(ray,ray)), x=d2/(src.w*src.w);
    if(x>=1.) return base;
    vec3 w=ray*inversesqrt(d2);
    float cone=smoothstep(axis.w,power.w,dot(w,axis.xyz));
    float cosine=max(0.,-dot(n,w));
    float attenuation=cone*(sea ? 1. : cosine)*(1.-x*x)*(1.-x*x)/((sea ? .5 : .24)+d2);
    if(attenuation<=0.) return base;
    float energy=attenuation*max(power.r,max(power.g,power.b));
    vec3 visibility=surfaceLight(index,ray,src.w,n,cosine,energy);
    return base+visibility*attenuation*power.rgb*(.78+.62*albedo);
}
