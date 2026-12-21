#version 330
#include "local.glsl"
in vec3 world,normal;
in vec4 fragColor,lightCoord;
uniform vec3 sun,viewPos;
uniform sampler2D texture0,shadowMap;
uniform float seaLevel,night,time;
uniform int channelView;
uniform int alpenglow;
out vec4 finalColor;
void main() {
    if(viewPos.y<seaLevel && world.y<seaLevel) discard;
    vec3 n=normalize(normal),v=normalize(viewPos-world),l=normalize(sun);
    vec3 p=lightCoord.xyz*.5+.5;
    vec3 sh=vec3(0.);
    for(int i=-1;i<=1;i++) for(int j=-1;j<=1;j++) {
        sh+=step(p.z-.0006,bandDepth(texture(shadowMap,p.xy+vec2(i,j)/4096.)))/9.;
    }
    int tag=int(fragColor.a*255.+.5);
    vec3 base=pow(fragColor.rgb,vec3(2.2));
    vec3 w=abs(n);
    vec2 uv=(w.z>max(w.x,w.y)?world.xy:w.x>w.y?world.zy:world.xz)*.34;
    float value=texture(texture0,uv).r;
    if(channelView!=1) base*=.46+1.25*value;
    vec3 color=base*(vec3(.138,.22,.32)*(.91+.47*n.y)+vec3(3.6,2.08,1.)*sh*max(0.,dot(l,n)));
    if(alpenglow!=0) color=base*(vec3(.145,.236,.38)*(.93+.45*n.y)+vec3(4.6,2.1,.91)*sh*max(0.,dot(l,n)));
    if(tag==254) {
        vec3 r=reflect(-v,n);
        float f=smoothstep(-.03,.23,r.y);
        color=base*(vec3(.15,.13,.1)+f*vec3(1.24,1.43,1.6))+color*.33;
        color+=base*sh*12.*pow(max(0.,dot(l,r)),42.);
    }
    color*=mix(vec3(1.),vec3(.08,.13,.25),night);
    ivec2 list=lightList(world.xz);
    for(int i=0;i<lightCount+list.y;i++) {
        vec4 src,axis,power;
        int id=readLamp(i,list.x,src,axis,power);
        vec3 ray=world-src.xyz;
        float d2=max(.00001,dot(ray,ray)),x=d2/(src.w*src.w);
        if(x>=1.) continue;
        vec3 dir=ray*inversesqrt(d2);
        float cone=smoothstep(axis.w,power.w,dot(dir,axis.xyz));
        float nl=max(0.,-dot(n,dir));
        if(nl*cone<=0.) continue;
        vec3 sh=localLight(id,ray,src.w,n,nl);
        color+=base*power.rgb*(cone*nl*sh*(1.-x*x)*(1.-x*x)/(.24+d2));
    }
    if(tag==253 || tag==252) color=base*6.;
    if(tag==250) {
        vec3 q=world-vec3(-14,24.88,-20);
        float k=sin(7.*q.y+sin(9.*q.z+time)*2.+time)+sin(q.x*9.+time);
        color=mix(vec3(3.,.35,.02),vec3(16.,7.,1.3),.5+.25*k);
        color+=vec3(9.,4.,.6)*pow(max(0.,1.-dot(n,v)),3.);
    }
    vec3 haze=vec3(.32,.48,.66)*mix(1.,.14,night);
    color=mix(haze,color,exp((alpenglow!=0 ? -.0006:-.0029)*length(viewPos-world)));
    if(channelView==2) color=n*.5+.5;
    finalColor=vec4(color,1.);
}
