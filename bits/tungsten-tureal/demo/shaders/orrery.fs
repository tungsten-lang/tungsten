#version 330
#include "irradiance.glsl"
#include "reflection.glsl"
in vec3 world,normal,localPoint;
in vec2 fragTexCoord;
in vec4 fragColor,lightCoord;
uniform sampler2D shadowMap,texture0;
uniform vec3 sun,viewPos;
uniform int channelView,clustered,showClusters,eclipse;
uniform vec2 detail;
uniform float night;

float shadow(float nl) {
    vec3 s=lightCoord.xyz*.5+.5;
    if(any(lessThan(s,vec3(0.))) || any(greaterThan(s,vec3(1.)))) return 1.;
    float sum=0.;
    for(int i=-1;i<=1;i++) for(int j=-1;j<=1;j++) {
        vec2 depth=texture(shadowMap,s.xy+vec2(i,j)/float(textureSize(shadowMap,0).x)).rg;
        sum+=step(s.z-.00013-.00026*(1.-nl),depth.r+depth.g/255.);
    }
    return sum/9.;
}

void main() {
    vec3 n=normalize(normal), eye=normalize(viewPos-world);
    vec3 albedo=pow(fragColor.rgb,vec3(2.2));
    int tag=int(fragColor.a*255.+.5);
    bool brass=tag==254 || clustered!=0, lamp=tag==252, planet=tag==251;
    vec3 emission=lamp ? albedo*3.25 : vec3(0.);
    if(captureSide!=0.) {
        storeSurface(lamp ? vec3(0.) : albedo*(brass ? .06:1.),n,emission);
        return;
    }
    if(channelView==2) { finalColor=vec4(.5+.5*n,1.); return; }
    if(clustered!=0 && showClusters!=0) {
        vec3 patch=.52+.47*cos(detail.y*6.283+vec3(.4,2.49,4.58));
        finalColor=vec4(patch*(.12+.84*abs(dot(eye,n))),1.);
        return;
    }
    if(lamp) { finalColor=vec4(emission,1.); return; }
    vec3 a=abs(n);
    vec2 uv=a.y>max(a.x,a.z) ? world.xz : (a.x>a.z ? world.zy : world.xy);
    float rock=texture(texture0,uv*.62).r;
    float rough=brass ? .21 : .47;
    if(channelView==1) albedo=vec3(.52);
    else if(!brass && !planet) albedo*=.68+.95*rock;
    if(clustered!=0) {
        float seam=abs(fract(5.*fragTexCoord.y+.25)-.5);
        float inset=smoothstep(.326,.405,seam);
        albedo=mix(albedo,vec3(.025,.155,.22),inset);
        rough=.166+.104*inset;
    }
    vec3 l=normalize(sun), ray=reflect(-eye,n);
    float nl=max(dot(l,n),0.), lit=shadow(nl)*(1.-night*.93);
    float rim=pow(1.-max(0.,dot(n,eye)),4.);
    vec3 fill=irradiance(world,n);
    vec3 diffuse=albedo*(vec3(.016,.019,.027)+fill+nl*lit*vec3(1.27,1.,.69));
    vec3 sky=mix(vec3(.024,.06,.12),vec3(.67,.82,1.2),smoothstep(-.05,.52,ray.y));
    vec3 env=roomReflection(world,ray,rough,sky);
    vec3 metal=brass ? albedo : vec3(.04);
    float shine=pow(max(0.,dot(ray,l)),brass ? 156.:35.);
    vec3 color=diffuse*(brass ? .22 : 1.);
    color+=mix(metal,vec3(1.),rim)*(env*(1.-rough*.75)+lit*shine*vec3(3.,2.1,1.));
    if(planet) {
        vec3 p=normalize(localPoint);
        float y=p.y-.21*p.x+.075*sin(8.*p.x+3.*p.z+sin(11.*p.y));
        float curl=sin(16.*p.x+5.*p.z+8.*y)+.48*cos(25.*p.z-12.*p.y);
        float band=y+.026*curl+.012*sin(41.*y+curl);
        float cloud=.5+.5*sin(17.*band+.5*sin(92.*band));
        float streak=smoothstep(.68,1.,sin(64.*band+curl));
        vec3 gas=mix(albedo*.041,albedo*.6,cloud);
        gas=mix(gas,vec3(.77,.93,.98),.36*streak+.52*smoothstep(.71,1.,abs(y)));
        float corona=pow(1.-max(0.,dot(eye,n)),2.8);
        color=gas*(.31+1.59*nl)+env*(.05+.51*rim)+vec3(.05,.62,1.17)*corona;
        if(eclipse!=0) {
            float limb=pow(1.-max(0.,dot(eye,n)),1.85);
            vec3 back=normalize(vec3(-.42,.6,-.84));
            float morning=smoothstep(-.07,.12,dot(n,back));
            vec3 aurora=vec3(.048,.14,.59)*(.2+.8*cloud)+vec3(.2,.72,1.)*streak*.19;
            vec3 nocturne=aurora*.28+limb*vec3(.06,.85,2.8);
            nocturne+=morning*vec3(1.,.34,.05)*(.55+cloud+streak+limb*4.);
            color=mix(color,nocturne,night);
        }
    }
    if(eclipse!=0 && !planet) color*=mix(vec3(1.),vec3(.2,.14,.33),night);
    finalColor=vec4(color,1.);
}
