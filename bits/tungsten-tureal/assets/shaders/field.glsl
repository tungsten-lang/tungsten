uniform vec4 volume;
uniform sampler2D probeR, probeG, probeB;
uniform sampler2D occupancy;
uniform int extended;
uniform int resolveCells;

vec3 readField(vec2 uv,vec3 n) {
    vec4 basis=vec4(1.,n);
    return vec3(dot(textureLod(probeR,uv,0.),basis),
                dot(textureLod(probeG,uv,0.),basis),
                dot(textureLod(probeB,uv,0.),basis));
}
vec2 probeUV(vec2 xz,float layer) {
    vec2 tile=vec2(mod(layer,6.),floor(layer/6.));
    return (tile+clamp(xz+.5,.5,47.5)/48.)/vec2(6.,2.);
}
bool solid(vec3 p) {
    ivec3 q=ivec3(clamp(floor(p),vec3(0.),vec3(95.,23.,95.)));
    return texelFetch(occupancy,q.xz+96*ivec2(q.y%6,q.y/6),0).a>.5;
}
#include "visibility.glsl"
// Reject probes behind the surface and probes separated from the
// receiver by solid voxels. Normalize the remaining trilinear weights.
vec3 visibleField(vec3 q,vec3 n) {
    vec3 g=clamp((q+n*1.1-1.5)*.5,vec3(0.),vec3(47.,11.,47.));
    vec3 base=floor(g), f=fract(g), acc=vec3(0.);
    float total=0.;
    for(int i=0;i<8;i++) {
        vec3 bit=vec3(i&1,(i>>1)&1,i>>2);
        vec3 w=mix(1.-f,f,bit), probe=base+bit;
        float weight=w.x*w.y*w.z;
        if(weight<=.00001) continue;
        vec3 target=2.*probe+1.5, d=target-q;
        float facing=dot(d,n);
        if(facing<=0.) continue;
        vec3 start=q+n*min(.85,facing);
        if(probeBlocked(start,target,resolveCells!=0)) continue;
        weight*=smoothstep(0.,.8,facing);
        acc+=weight*readField(probeUV(probe.xz,probe.y),n);
        total+=weight;
    }
    return max(acc,vec3(0.))/max(total,.12);
}
vec3 fieldLight(vec3 p,vec3 n) {
    // Sample in the air in front of the surface. Hardware interpolates XZ,
    // then we interpolate between layers without crossing atlas seams.
    vec3 g=((p-volume.xyz)/volume.w+n*1.35-1.5)*.5;
    vec3 margin=min(g,vec3(47.,11.,47.)-g);
    float edge=smoothstep(-.5,1.5,min(min(margin.x,margin.z),margin.y));
    if(edge<=0.) return vec3(0.);
    if(extended!=0) return edge*visibleField((p-volume.xyz)/volume.w,n);
    float h=clamp(g.y,0.,11.);
    float y=floor(h);
    vec3 a=readField(probeUV(g.xz,y),n);
    vec3 b=readField(probeUV(g.xz,min(y+1.,11.)),n);
    return edge*max(vec3(0.),mix(a,b,h-y));
}
