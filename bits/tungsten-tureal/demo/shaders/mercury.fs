#version 330
#include "rays.glsl"
in vec3 world,normal,localPoint;
in vec4 fragColor;
uniform vec3 viewPos;
uniform int traceEnabled;
uniform float time;
out vec4 finalColor;
float line(float d,float w) {
    float aa=max(.0001,fwidth(d)*.65);
    return 1.-smoothstep(w-aa,w+aa,abs(d));
}
vec3 dusk(vec3 d) {
    float h=d.y;
    vec3 upper=mix(vec3(.89,.38,.19),vec3(.065,.16,.32),smoothstep(.0,.65,h));
    vec3 sea=mix(vec3(.012,.027,.048),vec3(.058,.23,.27),smoothstep(-.46,.0,h));
    return mix(sea,upper,smoothstep(-.04,.025,h))+
           vec3(1.25,.75,.33)*exp(-abs(h-.04)*19.);
}
void main() {
    // The large and small spheres share a local origin. Instance motion
    // is translational and uniformly scaled, so the smooth normal is exact.
    vec3 n=normalize(localPoint);
    vec3 eye=normalize(viewPos-world);
    vec3 ray=reflect(-eye,n);
    vec3 from=world+n*.003;
    vec3 key=normalize(vec3(-.71,.81,.43));
    vec3 environment=dusk(ray);
    float sunlight=max(0.,dot(n,key));
    if(traceEnabled!=0) {
        environment=traceRadiance(from,ray,2,60.,environment,key,vec3(1.55,.95,.62));
        if(sunlight>0. && traceOccluded(from,key,.001,45.)) sunlight=0.;
    }
    float fresnel=pow(1.-clamp(dot(eye,n),0.,1.),4.);
    vec3 tint=mix(fragColor.rgb,vec3(1.),fresnel);
    vec3 color=environment*tint+sunlight*vec3(.14,.09,.05);
    color+=vec3(9.,6.2,3.7)*pow(max(0.,dot(key,ray)),180.)*step(.001,sunlight);
    // Inlaid ecliptic and moving minute track.
    float a=atan(n.x,n.z)+time*.27;
    float h=dot(n,normalize(vec3(.27,1.,-.12)));
    float ticks=line(sin(a*72.),.135)*line(h,.018+.021*step(.98,cos(12.*a)));
    float brass=max(line(abs(h)-.047,.005),max(ticks,line(abs(h)-.063,.003)));
    vec3 gilt=vec3(1.,.55,.16)*(.55+1.76*max(0.,n.y+.5)+fresnel);
    finalColor=vec4(mix(color,gilt,brass),1.);
}
