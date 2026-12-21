#version 330
in vec3 world,normal;
in vec4 fragColor,lightCoord;
uniform sampler2D shadowMap,texture0,texture2;
uniform vec3 viewPos,sun;
uniform float seaLevel,night;
uniform int pageColors,channelView;
uniform int alpenglow;
out vec4 finalColor;
vec3 visibility() {
    vec3 p=lightCoord.xyz*.5+.5;
    if(any(lessThan(p,vec3(0.))) || any(greaterThan(p,vec3(1.)))) return vec3(1.);
    vec3 sum=vec3(0.);
    for(int i=-1;i<=1;i++) for(int j=-1;j<=1;j++) {
        vec4 z=texture(shadowMap,p.xy+vec2(i,j)/4096.);
        sum+=step(p.z-.0008,z.a<.5 ? z.rgb : vec3(z.r+z.g/255.));
    }
    return sum/9.;
}
void main() {
    if(viewPos.y<seaLevel && world.y<seaLevel) discard;
    vec3 n=normalize(normal),l=normalize(sun),v=normalize(viewPos-world);
    vec3 w=pow(abs(n),vec3(4.));
    w/=w.x+w.y+w.z;
    vec3 uv=world*.24;
    vec3 stone=texture(texture0,uv.yz).rgb*w.x+texture(texture0,uv.zx).rgb*w.y+texture(texture0,uv.xy).rgb*w.z;
    float m=texture(texture0,world.xz*.037).r;
    float grit=stone.r-.43;
    float steep=smoothstep(.35,.86,n.y+grit*.68);
    float snow=smoothstep(32.,42.,world.y+11.*grit+6.*steep+4.*sin(.22*world.x));
    vec3 rock=mix(vec3(.022,.023,.029),vec3(.27,.219,.19),stone.r);
    vec3 grass=mix(vec3(.013,.062,.021),vec3(.33,.37,.068),m*m*1.7);
    vec3 ground=mix(rock,grass,steep*(1.-smoothstep(16.,33.,world.y)));
    ground*=.58+stone.r*1.18;
    ground=mix(ground,vec3(.82,.92,1.)*(.88+grit*.36),snow);
    ground=mix(vec3(.25,.16,.091)*(.6+stone.r),ground,smoothstep(6.15,7.2,world.y+grit));
    if(channelView==1) ground=vec3(.47);
    vec3 sh=visibility();
    vec3 sky=vec3(.23,.39,.64)*(.38+.62*max(0.,n.y));
    vec3 c=ground*(sky+sh*max(0.,dot(n,l))*vec3(3.1,2.18,1.46));
    if(alpenglow!=0) {
        vec3 cold=vec3(.115,.225,.375)*(.4+.6*max(0.,n.y));
        c=ground*(cold+sh*max(0.,dot(n,l))*vec3(4.6,2.1,.91));
    }
    if(pageColors!=0) {
        float level=floor(fragColor.a*255.+.5);
        vec3 hue=.5+.5*cos(vec3(3.,1.,-1.)+level*1.76);
        vec2 f=fract((world.xz+128.)*(exp2(level)/256.));
        vec2 g=min(f,1.-f)/max(fwidth(world.xz)*exp2(level)/256.,vec2(.00001));
        c=mix(hue*(.31+.65*max(0.,n.y)),vec3(.007,.015,.023),1.-smoothstep(.2,1.,min(g.x,g.y)));
    }
    float d=length(viewPos-world);
    float fog=1.-exp(-.0026*d-.0034*d*exp(-max(0.,world.y-6.)*.12));
    if(alpenglow!=0) fog*=.24;
    vec3 air=vec3(.31,.45,.65)+vec3(.83,.45,.22)*pow(max(0.,dot(l,-v)),4.);
    c=mix(c,air,fog*(pageColors==0 ? 1.:.24));
    c*=mix(vec3(1.),vec3(.08,.13,.25),night);
    if(channelView==2) c=n*.5+.5;
    finalColor=vec4(c,1.);
}
