#version 330
#include "local.glsl"
#include "reflection.glsl"
in vec3 world, normal, localPoint, localNormal;
in vec4 lightCoord, fragColor;
uniform sampler2D texture0, texture2, texture3, texture4, shadowMap;
uniform vec3 viewPos, sun;
uniform float time, night, seaLevel;
uniform int channelView;
#include "irradiance.glsl"

float plasma(vec3 p) {
    float sum=0., w=.5;
    for(int i=0;i<5;i++) {
        p+=.59*sin(p.yzx*1.51+time*vec3(.83,.36,.57));
        sum+=w*dot(sin(p),cos(p.zxy));
        p=p.yzx*1.91+vec3(3.,17.,29.);
        w*=.57;
    }
    return sum;
}

vec3 visibility(float angle) {
    vec3 q=lightCoord.xyz*.5+.5;
    if(max(abs(q.x-.5),abs(q.y-.5))>.498) return vec3(1.);
    float texel=1./float(textureSize(shadowMap,0).x);
    vec3 total=vec3(0.);
    float bias=texel*(.25+1.75*(1.-angle));
    for(int i=-1;i<2;i++) for(int j=-1;j<2;j++) {
        total+=step(q.z-bias,bandDepth(texture(shadowMap,q.xy+texel*vec2(i,j))));
    }
    return total/9.;
}

vec3 direct(vec3 n,vec3 v,vec3 l,vec3 base,float m,float rough) {
    vec3 h=normalize(l+v);
    float nh=max(dot(n,h),0.), nv=max(.001,dot(n,v)), nl=max(dot(n,l),0.);
    float a=rough*rough;
    float d=nh*nh*(a*a-1.)+1.;
    float D=a*a/(3.14159*d*d);
    float k=(rough+1.)*(rough+1.)/8.;
    vec3 F=mix(vec3(.04),base,m);
    F+=(1.-F)*pow(1.-max(dot(v,h),0.),5.);
    vec3 spec=D*F/(4.*mix(nv,1.,k)*mix(nl,1.,k));
    return (base*(1.-m)*(1.-F)/3.14159+min(spec,vec3(12.)))*nl;
}

void main() {
    if(captureSide==0. && viewPos.y<seaLevel && world.y<seaLevel) discard;
    int tag=int(fragColor.a*255.+.5);
    vec3 base=pow(fragColor.rgb,vec3(2.2));
    bool leaf=tag==251;
    bool metal=tag==254;
    vec3 v=normalize(viewPos-world), l=normalize(sun);
    vec3 n=normalize(normal)*(gl_FrontFacing || captureSide!=0. ? 1.:-1.);
    float d=length(viewPos-world);
    float rough=metal ? .235:.76;
    float ao=1.;
    float m=metal ? .93:0.;
    if(channelView!=1 && (tag==255 || metal)) {
        // Dominant-axis projection stays attached to moving architectural parts.
        vec3 axis=abs(localNormal);
        vec3 p=metal ? localPoint : world;
        vec3 plane=metal ? axis : abs(n);
        vec2 uv=(plane.y>max(plane.x,plane.z) ? p.xz : plane.x>plane.z ? p.zy:p.xy);
        uv*=metal ? .49:.265;
        vec3 rock=texture(texture0,uv).rgb;
        vec2 xy=texture(texture2,uv).rg*2.-1.;
        float grit=texture(texture3,uv).r;
        float cavities=texture(texture4,uv).r;
        vec3 dx=dFdx(world), dy=dFdy(world);
        vec3 s=cross(dy,n), t=cross(n,dx);
        vec3 tangent=s*dFdx(uv).x+t*dFdy(uv).x;
        vec3 bitangent=s*dFdx(uv).y+t*dFdy(uv).y;
        float scale=inversesqrt(max(1.e-12,max(dot(tangent,tangent),dot(bitangent,bitangent))));
        n=normalize(n+(tangent*xy.x+bitangent*xy.y)*scale*(metal ? .12:.7));
        if(metal) {
            rough+=grit*.095;
            base*=.72+.6*rock.r;
        } else {
            float verdant=smoothstep(.45,.66,texture(texture0,uv*.39).g+.19*n.y);
            base*=mix(.21+rock*1.9,vec3(.21,.39,.12),verdant);
            ao=.35+.65*cavities;
            rough=.41+.57*grit;
            float wet=1.-smoothstep(0.,.6,world.y+.18*rock.r);
            base*=1.-.48*wet;
            rough*=1.-.75*wet;
        }
    }
    vec3 diffuse=base*(1.-m)*ao;
    if(captureSide!=0.) {
        storeSurface(diffuse,n,vec3(0.));
        if(tag==253 || tag==252) voxelEmission=vec4(2.*base,2.5);
        return;
    }
    float ndl=clamp(dot(n,l),0.,1.);
    vec3 sh=visibility(ndl);
    vec3 sky=mix(vec3(.24,.47,.72),vec3(.047,.10,.24),night);
    vec3 ground=mix(vec3(.082,.117,.12),vec3(.015,.038,.065),night);
    vec3 source=mix(vec3(6.6,3.76,1.64),vec3(.18,.39,.75),night);
    vec3 radiant=mix(ground,sky,clamp(.45+.55*n.y,0.,1.));
    vec3 r=reflect(-v,n);
    float rim=pow(1.-max(0.,dot(n,v)),4.);
    vec3 env=mix(ground*.38,sky*1.85,smoothstep(-.18,.25,r.y));
    env+=source*pow(max(0.,dot(l,r)),42.)*sh*.68;
    if(metal || rough<.4) env=roomReflection(world,r,rough,env);
    vec3 c=base*radiant*(1.-m)*ao*.57;
    c+=diffuse*irradiance(world,n);
    c+=mix(mix(vec3(.025),base,m),vec3(.75),rim)*env*(1.-rough*.72)*ao;
    c+=source*sh*direct(n,v,l,base,m,rough);
    if(leaf) c+=base*(.105+sh*max(-dot(l,n),0.)*.57)*source;
    ivec2 list=lightList(world.xz);
    for(int i=0;i<list.y;i++) {
        vec4 src,axis,power;
        int id=readLamp(i,list.x,src,axis,power);
        vec3 delta=src.xyz-world;
        float d2=max(1.e-5,dot(delta,delta)), x=d2/(src.w*src.w);
        vec3 dir=delta*inversesqrt(d2);
        float nl=dot(n,dir);
        if(x>=1. || nl<=0.) continue;
        vec3 shadow=localLight(id,-delta,src.w,n,nl);
        float radiance=(id==0 ? (1.+night*.57)/(.9+d2) : (1.+night*14.)/(.3+d2));
        c+=power.rgb*shadow*radiance*(1.-x*x)*(1.-x*x)*direct(n,v,dir,base,m,rough);
    }
    if(tag==253 || tag==252) c=base*(5.+night*2.);
    if(tag==250) {
        float fire=plasma(localPoint*9.);
        c=mix(vec3(3.5,.28,.019),vec3(12.,5.2,1.17),smoothstep(-1.2,1.,fire));
        c+=vec3(13.,6.,1.)*rim;
    }
    float fog=1.-exp(-.003*d-.018*max(0.,d-26.)-.005*d*exp(-max(world.y,0.)*.6));
    vec3 air=mix(vec3(.155,.36,.45)+vec3(.53,.25,.095)*pow(max(0.,dot(l,-v)),5.),vec3(.018,.046,.098),night);
    c=mix(c,air,fog);
    if(channelView==2) c=n*.5+.5;
    finalColor=vec4(c,1.);
}
