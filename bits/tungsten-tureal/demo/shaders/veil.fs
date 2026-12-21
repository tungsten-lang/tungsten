#version 330
#include "local.glsl"
#include "layer_air.glsl"
in vec2 fragTexCoord;
in vec3 world;
uniform vec3 viewPos;
uniform sampler2D texture0;
uniform vec4 coverage;
uniform float opacityScale;
uniform vec2 detail;
uniform int channelView;
layout(location=0) out vec4 finalColor;
layout(location=1) out vec4 glassPass;
float ink(float d) {
    float aa=max(.0005,.58*fwidth(d));
    return 1.-smoothstep(-aa,aa,d);
}
float thread(float x,float w) { return ink(abs(x)-w); }
// A solar eclipse embroidered in beaten gold, fixed in rest space.
float embroidery(vec2 p) {
    float x=abs(p.x);
    float edge=min(1.56-x,min(p.y,7.84-.64*x-p.y));
    float hem=max(thread(edge-.075,.047),thread(edge-.205,.014));
    vec2 q=p-vec2(0.,3.31);
    float r=length(q),a=atan(q.y,q.x);
    float halo=max(thread(r-.84,.021),thread(r-.94,.012));
    float sun=ink(r-.66)*ink(.58-length(q-vec2(.18,-.17)));
    float spoke=abs(fract(a*3.81972+.5)-.5);
    float rays=ink(max(max(.98-r,r-1.22),spoke-.17+(.98-r)*(-.43)));
    float star=ink(min(abs(q.x)+.11*abs(q.y),abs(q.y)+.11*abs(q.x))-.061);
    float chain=ink(abs(fract(.96*p.y)-.5)+2.2*x-.28);
    float drop=thread(abs(p.y-5.75)+1.56*x-.61,.035);
    float seam=thread(x,.016)*ink(abs(q.y)-3.06);
    return max(max(hem,halo),max(max(sun,rays),max(star,max(drop,max(chain,seam)*ink(1.14-r)))));
}
void main() {
    vec2 uv=fragTexCoord;
    vec3 n=normalize(cross(dFdx(world),dFdy(world)));
    vec3 view=normalize(viewPos-world);
    if(dot(n,view)<0.) n=-n;
    vec3 dye=world.x < -19. ? vec3(.003,.062,.102) : vec3(.24,.014,.021);
    float mark=embroidery(uv);
    float opacity=1.;
    if(coverage.x==1.) {
        vec4 lace=texture(texture0,uv*detail.x);
        if(lace.a<coverage.y) discard;
        mark=max(mark,.84*lace.r);
    } else if(coverage.x==2.) {
        vec4 cloth=texture(texture0,uv*detail.x);
        opacity=cloth.a*opacityScale;
        mark=max(mark,cloth.r);
        dye=mix(dye,world.x<-19. ? vec3(.025,.47,.61) : vec3(.76,.079,.135),.2+.65*cloth.g);
    }
    vec3 silk=mix(dye,vec3(1.,.54,.135),mark);
    vec3 light=vec3(.43,.52,.67);
    ivec2 list=lightList(world.xz);
    for(int i=0;i<lightCount+list.y;i++) {
        vec4 src,axis,power;
        int id=readLamp(i,list.x,src,axis,power);
        vec3 v=world-src.xyz;
        float d2=max(dot(v,v),.01),s=d2/(src.w*src.w);
        if(s>=1.) continue;
        vec3 l=v*inversesqrt(d2);
        float cone=axis.w<0. ? 1. : smoothstep(axis.w,power.w,dot(l,axis.xyz));
        light+=power.rgb*(cone*abs(dot(n,l))*pow(1.-s*s,2.)/(.24+d2))*.2;
    }
    float weave=1.+.061*cos(92.*uv.x)*cos(138.*uv.y);
    vec3 c=silk*light*weave*(.44+.64*max(0.,dot(n,normalize(vec3(-.55,.35,.7)))));
    c+=mark*vec3(.63,.31,.059);
    if(channelView==2) c=n*.5+.5;
    if(peelMode!=0) glassLayer(world,viewPos,n,c,opacity,finalColor,glassPass);
    else finalColor=vec4(layerAir(c,length(viewPos-world)),opacity);
}
