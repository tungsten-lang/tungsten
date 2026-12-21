#version 330
// Keep the same face order, guard band and RG distance decode as land.fs.
// The HUD draws the actual atlas on texture unit zero with top-down UVs.
#define localMap texture0
#include "local.glsl"
in vec2 fragTexCoord;
uniform int lampIndex;
out vec4 finalColor;
void main() {
    vec2 uv=fragTexCoord;
    float heading=(uv.x-.125)*6.28318530718;
    float pitch=(.5-uv.y)*3.14159265359;
    vec3 ray=vec3(sin(heading)*cos(pitch),sin(pitch),-cos(heading)*cos(pitch));
    ivec2 origin;
    vec2 q=lampTexel(lampIndex,ray,origin);
    float d=lampDistance(origin+ivec2(floor(q+.5)));
    // Never interpolate across silhouettes. The clear color exceeds one.
    vec3 ink=vec3(.024,.079,.118);
    vec3 warm=vec3(1.,.69,.29);
    vec3 cool=vec3(.33,.88,.82);
    vec3 c=mix(warm,cool,smoothstep(.08,.46,d));
    c=mix(c,vec3(.066,.30,.42),smoothstep(.46,1.,d));
    if(d>1.) c=ink;
    // One fine line per 45 degrees and a brighter horizon.
    vec2 graticule=(uv-vec2(.125,.5))*vec2(8.,4.);
    vec2 line=abs(fract(graticule+.5)-.5)/fwidth(graticule);
    float grid=1.-smoothstep(.2,.85,min(line.x,line.y));
    c=mix(c,vec3(.85,.98,1.),grid*(abs(uv.y-.5)<.015 ? .47 : .18));
    finalColor=vec4(c,1.);
}
