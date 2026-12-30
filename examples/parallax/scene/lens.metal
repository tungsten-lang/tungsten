#include <metal_stdlib>
using namespace metal;
constant float tau = 6.28318530718;
constant float3 blue = float3(.09,.43,1.16);
constant float3 ice = float3(.49,.93,1.2);
constant float3 coral = float3(1.28,.112,.032);
float2 turn(float2 p, float a) {
    float s=sin(a), c=cos(a); return float2(c*p.x-s*p.y,s*p.x+c*p.y);
}
float seed(float2 p) {
    float3 v=fract(float3(p.xyx)*float3(.1031,.1030,.0973));
    v+=dot(v,v.yzx+33.33);return fract((v.x+v.y)*v.z);
}
float noise(float2 p) {
    float2 i=floor(p), f=fract(p);
    f=f*f*(3.-2.*f);
    return mix(mix(seed(i),seed(i+float2(1,0)),f.x),
               mix(seed(i+float2(0,1)),seed(i+1.),f.x),f.y);
}
float cloud(float2 p) {
    float n=0.,h=.5;
    for(int j=0;j<6;j++){
        n+=h*noise(p);
        p=float2(1.632*p.x+1.214*p.y,1.632*p.y-1.214*p.x)+3.11;
        h*=.501;
    }
    return n;
}
float firefly(float2 p, float n, float s) {
    float2 v=p*n, k=floor(v); float r=seed(k+s);
    float2 q=fract(v)-.15-.7*float2(seed(k+.31),seed(k+83.2));
    return smoothstep(.962,1.,r)*exp(-dot(q,q)*(.75/(n*n*1.0e-6)));
}
float3 sky(float2 p, float t) {
    float2 v=turn(p,.37)+float2(.006*t,.005*sin(.18*t));
    float dust=cloud(v*3.9+.1);
    float f = exp(-abs(v.y+.4-.46*dust)*8.);
    float nebula=pow(cloud(v*9.+5.*dust),3.)*f;
    float stars=0.;
    stars+=firefly(v,32.,11.)*2.;
    stars+=firefly(v*1.01,89.,58.)*.74;
    stars+=firefly(v*1.02,187.,41.)*.38;
    return float3(.001,.002,.006)+float3(.046,.108,.26)*nebula
      + (.42+.9*f)*stars*mix(ice,float3(1,.82,.68),dust);
}
float3 flare(float2 q,float3 color) {
    float r=length(q);
    float power= .00055/(.000055+r*r)+.47*exp(-9.*r)+.08*exp(-3.2*r);
    power+=.4*exp(-520.*abs(q.y)-4.7*abs(q.x))+.067*exp(-90.*abs(q.y)-2.6*abs(q.x));
    power+=.027*pow(.5+.5*sin(31.*atan2(q.x,q.y)+1.8),8.)*exp(-5.*r);
    return color*power;
}
float strip(float dist,float w){return 1.-smoothstep(w,w+.00125,abs(dist));}
float3 grade(float3 hdr){
    hdr=max(hdr,0.);
    float3 x=hdr*1.10;
    return pow(saturate((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14)),float3(.45455));
}
