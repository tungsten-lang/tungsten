#version 330
#include "local.glsl"
in vec3 world;
in vec4 lightCoord;
uniform sampler2D mirrorMap, shadowMap;
uniform vec3 sun,viewPos;
uniform float night,time;
uniform vec2 resolution;
uniform int mirrored;
out vec4 finalColor;
void main() {
    vec3 v=normalize(viewPos-world);
    vec2 uv=gl_FragCoord.xy/resolution;
    vec2 p=world.xz;
    vec2 slope=vec2(0.);
    float a=.026;
    vec2 axis=vec2(.51,.86);
    float f=3.7;
    for(int i=0;i<8;i++) {
        float wave=dot(axis,p)*f+time*(.77+sqrt(f)*.52)+2.4*dot(slope,axis);
        slope+=axis*a*cos(wave+sin(dot(p,axis.yx)*2.));
        axis=mat2(.36,.93295,-.93295,.36)*axis;
        a*=.81;
        f*=1.76;
    }
    vec3 n=normalize(vec3(slope.x,1.,slope.y));
    float fresnel=.05+.95*pow(1.-max(0.,dot(v,n)),4.);
    vec3 q=lightCoord.xyz*.5+.5;
    vec3 sh=step(q.z-.00045,bandDepth(texture(shadowMap,q.xy)));
    vec3 base=mix(vec3(.004,.154,.162),vec3(.002,.018,.028),night)*(.46+sh*.9);
    vec2 coord=vec2(uv.x,1.-uv.y)+vec2(.15,.29)*slope;
    vec3 reflected=mirrored!=0 ? texture(mirrorMap,coord).rgb : vec3(.11,.28,.36)*(1.-.85*night);
    vec3 r=reflect(-v,n);
    float sunSpark=pow(max(0.,dot(r,normalize(sun))),480.);
    vec3 c=mix(base,reflected,clamp(.16+.94*fresnel,0.,1.));
    c+=sunSpark*vec3(7.,5.,2.6)*sh*(1.-.8*night);
    // The reflected color comes from the mirrored view. The small glints
    // and turquoise light beneath each fixture follow the rippled normal.
    ivec2 list=lightList(world.xz);
    for(int i=0;i<lightCount+list.y;i++) {
        vec4 src,axis,power;
        int id=readLamp(i,list.x,src,axis,power);
        vec3 delta=src.xyz-world;
        float d2=max(1.e-5,dot(delta,delta)), x=d2/(src.w*src.w);
        if(x>=1.) continue;
        vec3 dir=delta*inversesqrt(d2);
        float cone=smoothstep(axis.w,power.w,dot(-dir,axis.xyz));
        if(cone<=0.) continue;
        float nl=max(0.,dot(n,dir));
        vec3 shadow=localLight(id,-delta,src.w,n,nl);
        float strength=cone*(id==0 ? 1.+.57*night : 1.+14.*night);
        float sparkle=pow(max(0.,dot(r,dir)),140.);
        c+=shadow*power.rgb*strength*(1.-x*x)*(1.-x*x)*(.012*nl+sparkle*1.7)/(.9+d2);
    }
    finalColor=vec4(c,1.);
}
