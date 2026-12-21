#version 330
out vec4 finalColor;
bool solid(vec3 p) { return all(equal(ivec3(floor(p)),ivec3(2,3,2))); }
#include "visibility.glsl"

void main() {
    // 64 x 48 x 64 air samples around one probe. Non-integral starts
    // avoid ambiguous contacts and division by zero in the slab reference.
    ivec2 t=ivec2(gl_FragCoord.xy);
    vec3 p=vec3(t.x%64,t.x/64+8*(t.y/64),t.y%64);
    vec3 start=vec3(1.5,2.,1.5)+(p+.5)/16.;
    vec3 target=vec3(3.5);
    vec3 a=(vec3(2.,3.,2.)-start)/(target-start);
    vec3 b=(vec3(3.,4.,3.)-start)/(target-start);
    vec3 lo=min(a,b), hi=max(a,b);
    float first=max(0.,max(lo.x,max(lo.y,lo.z)));
    float last=min(1.,min(hi.x,min(hi.y,hi.z)));
    bool sampleHit=probeBlocked(start,target,false);
    bool cellHit=probeBlocked(start,target,true);
    finalColor=solid(start) ? vec4(0.,0.,0.,1.) :
        vec4(float(sampleHit),float(cellHit),float(first<last),1.);
}
