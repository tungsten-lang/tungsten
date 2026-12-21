#version 330
in vec3 world;
uniform vec3 sun, viewPos;
uniform float night, time;
uniform int alpenglow;
out vec4 finalColor;
float hash(vec2 p) {
    vec3 q=fract(p.xyx*vec3(.1031,.103,.0973));
    q+=dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float noise(vec2 p) {
    vec2 f=fract(p); f=f*f*(3.-2.*f);
    vec2 i=floor(p);
    return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),
               mix(hash(i+vec2(0,1)),hash(i+1.),f.x),f.y);
}
float cloud(vec2 p) {
    float s=0., a=.54;
    for(int i=0;i<6;i++){
        s+=a*noise(p);
        p=mat2(1.6,1.25,-1.25,1.6)*p+13.7;
        a*=.5;
    }
    return s;
}
void main() {
    vec3 rd=normalize(world-viewPos);
    vec3 l=normalize(sun);
    float y=max(rd.y,0.);
    float mu=max(0.,dot(rd,l));
    vec3 day=mix(vec3(1.5,1.1,.69),vec3(.036,.31,.72),smoothstep(0.,.44,y));
    day=mix(day,vec3(.03,.13,.39),smoothstep(.35,1.,y));
    if(alpenglow!=0) {
        day=mix(vec3(1.95,.71,.29),vec3(.058,.22,.4),smoothstep(.03,.38,y));
        day+=vec3(1.2,.46,.2)*pow(mu,10.);
    }
    vec3 sky=mix(day,vec3(.012,.029,.074)*exp(-3.*y),night);
    vec2 p=rd.xz/(y+.055)*1.35+time*.009;
    float f=cloud(p);
    float cloudCover=smoothstep(.56,.8,f)*smoothstep(.025,.19,y);
    vec3 cloudColor=mix(vec3(2.7,2.2,1.6),vec3(.7,.89,1.13),smoothstep(.49,.8,f));
    if(alpenglow!=0) cloudColor*=vec3(1.,.53,.36);
    float star=hash(floor(p*190.));
    sky+=night*step(.9985,star)*pow(max(0.,1.-2.*length(fract(p*190.)-.5)),3.)*2.;
    sky=mix(sky,cloudColor*mix(1.,.011,night),cloudCover);
    sky+=mix(vec3(1.,.71,.36),vec3(.04,.09,.22),night)
        *(.44*pow(mu,6.)+4.*pow(mu,89.)+10.*pow(mu,1300.)+19.*smoothstep(.99978,.99984,mu));
    finalColor=vec4(sky,1.);
}
