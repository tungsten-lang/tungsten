#version 330
#include "local.glsl"
#include "irradiance.glsl"
in vec3 world, normal;
in vec4 fragColor, lightCoord;
uniform sampler2D shadowMap, texture0;
uniform vec3 viewPos, sun;
uniform float night;
uniform int channelView;

float visibility(float angle) {
    vec3 p=lightCoord.xyz*.5+.5;
    float total=0.;
    float texel=1./float(textureSize(shadowMap,0).x);
    for(int i=-2;i<=2;i++) for(int j=-2;j<=2;j++) {
        vec2 z=texture(shadowMap,p.xy+vec2(i,j)*texel).rg;
        float slope=sqrt(max(0.,1.-angle*angle))/max(.055,angle);
        total+=step(p.z-.000055-texel*.04*slope,z.r+z.g/255.);
    }
    return total*.04;
}
void main() {
    vec3 n=normalize(normal), v=normalize(viewPos-world);
    vec3 base=pow(fragColor.rgb,vec3(2.2));
    int tag=int(fragColor.a*255.+.5);
    bool brass=tag==254, porcelain=tag==253;
    if(channelView!=1 && !porcelain) {
        vec3 a=abs(n);
        vec2 uv=a.y>max(a.x,a.z) ? world.xz : (a.x>a.z ? world.zy : world.xy);
        base*=mix(1.,texture(texture0,uv*.6).r*2.,brass ? .09:.3);
    }
    vec3 diffuse=brass ? .06*base : base;
    if(captureSide!=0.) {
        storeSurface(diffuse,n,vec3(0.));
        return;
    }
    vec3 dir=normalize(sun);
    float nl=max(dot(n,dir),0.);
    vec3 top=(1.-night)*vec3(.42,.40,.37)*visibility(nl);
    vec3 light=vec3(.012+.026*(1.+n.y))*(1.-.82*night)+top*nl;
    for(int i=0;i<lightCount;i++) {
        vec4 source=lightSource[i],axis=lightDirection[i],power=lightPower[i];
        vec3 delta=source.xyz-world;
        float d2=max(dot(delta,delta),.0001), x=d2/(source.w*source.w);
        vec3 l=delta*inversesqrt(d2);
        float angle=dot(n,l);
        float cone=smoothstep(axis.w,power.w,-dot(l,axis.xyz));
        if(x>=1. || angle<=0. || cone<=0.) continue;
        float sh=localVisibility(localLayout.z+i,-delta,source.w,n,angle);
        light+=power.rgb*(angle*cone*sh*(1.-x*x)*(1.-x*x)/(.24+d2));
    }
    vec3 c=diffuse*(light+irradiance(world,n));
    float rim=pow(1.-max(0.,dot(n,v)),4.);
    vec3 r=reflect(-v,n);
    float shine=pow(max(0.,dot(r,dir)),brass ? 60. : 18.);
    c+=top*shine*(brass ? 4.*base : vec3(porcelain ? .24:.035));
    if(brass) c+=base*(.09+1.2*smoothstep(.17,.35,r.y)+.45*rim);
    if(porcelain) c+=vec3(.045)*rim;
    if(channelView==2) c=n*.5+.5;
    finalColor=vec4(c,1.);
}
