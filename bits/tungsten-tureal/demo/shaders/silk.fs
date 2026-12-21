#version 330
in vec2 fragTexCoord;
in vec3 world,normal;
in vec4 lightCoord;
uniform vec3 sun,viewPos;
uniform sampler2D shadowMap;
uniform float night;
uniform int channelView;
out vec4 finalColor;

float fill(float d) {
    float w=max(.0008,.58*fwidth(d));
    return 1.-smoothstep(-w,w,d);
}
float line(float x,float width) { return fill(abs(x)-width); }
float compass(vec2 q) {
    vec2 p=abs(q);
    return fill(min(p.x+.18*p.y,p.y+.18*p.x)-.175);
}
float brocade(vec2 uv) {
    float x=abs(uv.x),y=uv.y;
    float edge=min(min(1.74-x,y),6.38+.69*x-y);
    float hem=max(line(edge-.054,.036),line(edge-.23,.012));
    float chain=x>1.5 ? y : uv.x*1.21;
    vec2 knot=vec2(edge-.15,mod(chain+.135,.27)-.135);
    hem=max(hem,fill(dot(abs(knot),vec2(1.,.58))-.049));
    vec2 q=uv-vec2(0.,2.74);
    float a=atan(q.y,q.x),r=length(q);
    float seal=max(line(r-.815,.018),line(r-.902,.009));
    seal=max(seal,line(r-1.12,.024));
    float teeth=abs(fract(32.*a/3.141593+.5)-.5);
    seal=max(seal,fill(max(teeth-.105,abs(r-1.014)-.072)));
    vec2 d=mat2(.7071,-.7071,.7071,.7071)*q;
    float star=max(compass(q*vec2(.82,.63)),compass(d*1.38));
    float sun=max(fill(r-.216),line(r-.315,.03));
    seal=max(seal,max(sun,star*fill(.38-r)));
    float thread=line(x,.012)*fill(1.18-r);
    float pendant=line(abs(y-5.12)+1.75*x-.42,.039);
    float drops=max(line(y-4.6,.028),line(y-5.68,.035))*fill(x-.124);
    float rays=fill(max(abs(q.y)-2.13,x-.19))*line(abs(x-.09),.012)*fill(1.16-r);
    return max(hem,max(seal,max(max(thread,pendant),max(rays,drops))));
}
void main() {
    vec2 uv=fragTexCoord;
    vec3 n=normalize(normal),v=normalize(viewPos-world),l=normalize(sun);
    if(dot(n,v)<0.) n=-n;
    vec3 p=lightCoord.xyz*.5+.5;
    float sh=0.;
    for(int i=-1;i<=1;i++) for(int j=-1;j<=1;j++) {
        vec2 z=texture(shadowMap,p.xy+vec2(i,j)/4096.).rg;
        float gap=p.z-(z.r+z.g/255.);
        sh+=(1.-smoothstep(.00028,.0014,gap))/9.;
    }
    float mark=brocade(uv);
    vec3 dye=world.x< -14. ? vec3(.54,.012,.042) : vec3(.009,.153,.225);
    float warp=cos(83.*uv.x),weft=cos(124.*uv.y);
    float silk=1.+.075*warp*weft+.064*cos(17.*uv.x);
    float damask=sin(22.*uv.x+3.*sin(7.*uv.y))*sin(14.*uv.y);
    dye*=silk*(1.+.09*damask);
    float nl=dot(n,l);
    vec3 sky=vec3(.23,.34,.54)*(.97+.37*n.y);
    vec3 key=vec3(3.72,2.18,1.26)*(.4+.6*sh);
    float rim=pow(max(0.,1.-dot(v,n)),3.);
    vec3 cloth=dye*(sky+key*(max(nl,0.)+.57*max(-nl,0.)));
    cloth+=vec3(.2,.125,.085)*rim*(.7+sh);
    float glint=pow(max(0.,dot(n,normalize(v+l))),22.);
    vec3 gold=vec3(1.,.54,.115)*silk*(.84+.5*n.y+.85*abs(nl)+sh*3.*glint);
    vec3 color=mix(cloth,gold,mark);
    color*=mix(vec3(1.),vec3(.17,.21,.38),night);
    if(channelView==2) color=n*.5+.5;
    finalColor=vec4(color,1.);
}
