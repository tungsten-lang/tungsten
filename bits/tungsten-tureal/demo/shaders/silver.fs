#version 330
#include "irradiance.glsl"
#include "reflection.glsl"
in vec3 world,normal;
in vec4 fragColor,lightCoord;
uniform sampler2D texture0,shadowMap;
uniform vec3 viewPos,sun;
uniform float night,polish;
uniform int channelView;

void main() {
    vec3 n=normalize(normal);
    vec3 base=pow(fragColor.rgb,vec3(2.2));
    int tag=int(fragColor.a*255.+.5);
    bool silver=tag==253, gold=tag==254, lamp=tag==252;
    bool metal=silver || gold;
    vec3 emit=lamp ? base*(3.8+night*1.6) : vec3(0.);
    vec3 diffuse=metal || lamp ? vec3(0.) : base;
    if(captureSide!=0.) {
        storeSurface(diffuse,n,emit);
        return;
    }
    vec3 eye=normalize(viewPos-world);
    vec3 ray=reflect(-eye,n);
    vec3 l=normalize(sun);
    float rough=silver ? polish : gold ? .165 : .46;
    if(!metal && !lamp && channelView!=1) {
        vec3 a=abs(n);
        vec2 uv=a.y>max(a.x,a.z) ? world.xz : (a.x>a.z ? world.zy : world.xy);
        float grain=texture(texture0,uv*.56).r;
        diffuse*=.6+.95*grain;
        rough=.33+.31*grain;
    }
    float edge=pow(clamp(1.-dot(n,eye),0.,1.),5.);
    vec3 f0=silver ? vec3(.91,.94,.97) : gold ? vec3(.97,.56,.19) : vec3(.043);
    vec3 fresnel=mix(f0,vec3(1.),edge);
    vec3 sky=mix(vec3(.024,.032,.052),vec3(.64,.76,.91),smoothstep(-.12,.29,ray.y));
    vec3 env=roomReflection(world,ray,rough,sky);
    vec3 pos=lightCoord.xyz*.5+.5;
    vec2 z=texture(shadowMap,pos.xy).rg;
    float shade=step(pos.z-.00015,z.r+z.g/255.)*(1.-night);
    float gloss=pow(max(0.,dot(ray,l)),mix(180.,12.,rough));
    vec3 c=diffuse*(vec3(.17,.22,.31)+irradiance(world,n)+.94*shade*max(0.,dot(n,l)));
    c+=fresnel*(env*(1.-.56*rough)+shade*gloss*vec3(2.2,1.6,.84));
    if(lamp) c=emit;
    if(channelView==2) c=n*.5+.5;
    finalColor=vec4(c,1.);
}
