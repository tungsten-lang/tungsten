// Sample the front-to-back integral at the surface distance.
uniform vec3 layerScale; // inverse raster size and inverse fog reach
uniform sampler2D layerVolume,previousDepth;
uniform vec3 logFilter;
uniform vec2 slab; // reciprocal index of refraction and slab width
uniform int peelMode; // 1 peel, 2 weighted, 3 lamp
uniform float shiftLimit;
layout(location=3) out vec4 glassMoments;
uniform mat4 opticalVP;

vec4 layerEndpoint(int k,vec2 uv) {
    if(k<=0) return vec4(0.);
    vec2 tile=vec2((k-1)%8,(k-1)/8);
    return textureLod(layerVolume,(tile+uv)*.125,0.);
}
vec4 layerFog(float distanceToEye) {
    if(layerScale.z<=0.) return vec4(0.);
    vec2 border=4./vec2(textureSize(layerVolume,0));
    vec2 uv=clamp(gl_FragCoord.xy*layerScale.xy,border,1.-border);
    float z=min(1.,distanceToEye*layerScale.z)*4096.;
    int k=min(63,int(sqrt(z)));
    float t=(z-float(k*k))/float(2*k+1);
    return mix(layerEndpoint(k,uv),layerEndpoint(k+1,uv),t);
}
vec3 layerAir(vec3 color,float distanceToEye) {
    vec4 air=layerFog(distanceToEye);
    return color*(1.-air.a)+air.rgb;
}

// The eye ray bends at entry and emerges parallel after the second
// interface. Project the displaced exit point, not a constant UV bias.
vec2 slabOffset(vec3 point,vec3 incident,vec3 n) {
    if(slab.y<=0. || slab.x>=1.) return vec2(0.);
    if(dot(n,incident)>0.) n=-n;
    vec3 ray=refract(incident,n,slab.x);
    vec3 exitPoint=point+ray*(slab.y/max(.02,-dot(ray,n)));
    vec4 clip=opticalVP*vec4(exitPoint,1.);
    if(clip.w<=0.) return vec2(0.);
    vec2 shift=(clip.xy/clip.w*.5+.5)/layerScale.xy-gl_FragCoord.xy;
    return clamp(shift,vec2(-shiftLimit),vec2(shiftLimit));
}
void glassLayer(vec3 point,vec3 eye,vec3 n,vec3 color,float alpha,out vec4 light,out vec4 pass) {
    if(alpha<=0.) discard;
    if(peelMode==1 && gl_FragCoord.z>=texelFetch(previousDepth,ivec2(gl_FragCoord.xy),0).r-6.e-8) discard;
    vec3 through=(1.-alpha)*exp(logFilter*alpha);
    if(peelMode==3) {
        light=vec4(normalize(n),slab.x);
        pass=vec4(through,slab.y);
        return;
    }
    float distanceToEye=length(eye-point);
    vec4 fog=layerFog(distanceToEye);
    vec2 shift=slabOffset(point,normalize(point-eye),n);
    // Only radiance behind the material is filtered. The air in front
    // already appears once in the background sampled by the composite.
    light=vec4(color*(alpha*(1.-fog.a))+fog.rgb*(1.-through),shift.x);
    pass=vec4(through,shift.y);
    if(peelMode==2) {
        // Commutative sums. Keep spectral optical density independent
        // of visibility weights so every sheet contributes absorption.
        float w=(.02+alpha*alpha)*clamp(100./(.25+distanceToEye*distanceToEye),.01,50.);
        float aw=alpha*w;
        light=vec4(light.rgb*w,aw);
        pass=vec4(-log(max(vec3(1.e-20),through)),aw*gl_FragCoord.z);
        glassMoments=vec4(aw*shift,-log(max(1.e-20,1.-alpha)),0.);
    }
}
