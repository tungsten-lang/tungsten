#version 330
in vec3 localPoint;
in vec4 fragColor;
uniform float time,night;
out vec4 finalColor;

// A moving density field on two transparent discs. Reconstruct polar
// coordinates in each plane so the etched arcs remain stable on zoom.
void main() {
    bool gold=fragColor.r>.5;
    float tilt=gold ? .35 : -.44;
    float incline=gold ? .34 : -.51;
    float x=dot(localPoint.xy,vec2(cos(tilt),sin(tilt)));
    float z=localPoint.z/cos(incline);
    float r=length(vec2(x,z)), a=atan(z,x);
    float t=time*6.2831853*(gold ? .3 : -.2);
    float center=gold ? 1.075 : .916;
    vec3 tint=gold ? vec3(1.,.36,.075) : vec3(.05,.59,1.);
    float w=max(.0015,fwidth(r));
    float d=r-center;
    float lines=0.;
    for(int i=0;i<5;i++) {
        float k=float(i)-2.;
        float u=d-k*.043-.008*sin(a*3.+k);
        float strand=1.-smoothstep(.001,.002+w,abs(u));
        lines+=strand*(.33+.29*cos(5.*a-t+k))*(1.-abs(k)*.22);
    }
    float wake=0.,core=0.;
    for(int i=0;i<3;i++) {
        float k=float(i);
        float u=d-.075*(k-1.)-.015*cos(a*2.+k);
        float theta=(t-a)*(gold ? 1. : -1.)+k*2.094395;
        float s=mod(theta,6.2831853);
        float tail=exp(-1.8*s);
        float radius=length(vec2(min(s,6.2831853-s),u));
        wake+=tail*(exp(-abs(u)*37.)+1.25*exp(-abs(u)*220.));
        core+=exp(-radius*36.)*4.5;
    }
    float haze=exp(-abs(d)*12.)*(.12+.075*sin(89.*r+4.*sin(3.*a-t)));
    vec3 fire=tint*(lines+haze+wake)+mix(tint,vec3(1.),.65)*core;
    finalColor=vec4(fire*(.82+night*.72),1.);
}
