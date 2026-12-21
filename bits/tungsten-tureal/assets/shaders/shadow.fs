#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
in vec3 localPoint, localNormal;
in vec3 world;
uniform vec4 shadowOrigin; // xyz source, w reciprocal range or zero for sun
uniform float emitterRadius,opacityScale;
uniform int mapFlags;
uniform vec3 logFilter;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
uniform vec4 coverage, baseFactor;
uniform vec2 detail;
out vec4 finalColor;
// TUREAL_SOLID_SUN
// TUREAL_SOLID_LOCAL
// Stratify a 4x4 block of light-space samples. A fixed permutation per
// block and surface keeps a still shadow still. Ordinary depth testing
// then selects the closest accepted layer for each sample independently.
float sampleThreshold() {
    uvec2 p=uvec2(gl_FragCoord.xy);
    uint h=uint(coverage.z)+uint(gl_PrimitiveID)*1597334677u;
    h^=(p.x>>2)*2246822519u ^ (p.y>>2)*3266489917u;
    h^=h>>16; h*=0x7feb352du; h^=h>>15; h*=0x846ca68bu; h^=h>>16;
    uint x=p.x&3u,y=p.y&3u;
    uint rank=((x^y)&1u)*8u+(y&1u)*4u+((x^y)&2u)+(y>>1);
    rank=(rank*((h>>4)|1u)+h)&15u;
    return (float(rank)+(float((h>>12)&255u)+.5)/256.)/16.;
}
void main() {
    float depth=gl_FragCoord.z;
    vec3 block=vec3(1.);
#ifndef TUREAL_SOLID_SUN
#ifndef TUREAL_SOLID_LOCAL
    float alpha=1.;
    if ((mapFlags & 1)!=0) {
        if ((mapFlags & 512)!=0) {
            vec3 p=localPoint*detail.x, w=pow(abs(localNormal),vec3(6.));
            w/=max(1.e-7,w.x+w.y+w.z);
            alpha=texture(texture0,p.zy).a*w.x+texture(texture0,p.xz).a*w.y+texture(texture0,p.xy).a*w.z;
        } else alpha=texture(texture0,fragTexCoord*detail.x).a;
    }
    float base=fragColor.a*((mapFlags & 128)!=0 ? baseFactor.a : colDiffuse.a);
    float opacity=(mapFlags & 257)==257 ? mix(base,alpha,detail.y) : mix(1.,alpha,detail.y)*base;
    if(coverage.x==1. && opacity<coverage.y) discard;
    if(coverage.x==2.) {
        float a=clamp(opacity*opacityScale,0.,1.);
        float threshold=sampleThreshold();
        if((mapFlags&524288)==0) {
            if(a<threshold) discard;
        } else block=step(vec3(threshold),1.-(1.-a)*exp(logFilter*a));
    }
#endif
    if(shadowOrigin.w>0.) {
        float distanceToSource=length(world-shadowOrigin.xyz);
        if(distanceToSource<emitterRadius) discard;
        // A fragment outside the spherical reach can still be inside a
        // cube corner. Leave the clear value and depth intact there.
        depth=distanceToSource*shadowOrigin.w;
        if(depth>=1.) discard;
    }
#endif
    // Minimum blending keeps the nearest accepted depth per band.
    // Opaque depth still rejects hidden layers in all three bands.
    if((mapFlags&524288)!=0) {
        finalColor=vec4(mix(vec3(1.),vec3(depth),block),0.);
        return;
    }
    depth*=255.;
    finalColor = vec4(floor(depth)/255.0, fract(depth), 0.0, 1.0);
}
