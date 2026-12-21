#version 330
#include "rays.glsl"
in vec3 world;
out vec4 finalColor;
void main() {
    vec3 p=vec3(world.x,world.y,3.);
    vec3 d=vec3(0.,0.,-1.);
    RayHit hit;
    bool found=traceClosest(p,d,0.,10.,hit);
    vec3 light=traceRadiance(p,d,2,10.,vec3(0.),-d,vec3(0.));
    finalColor=vec4(light.r,found ? hit.distance*.2 : 0.,
        traceOccluded(p,d,.001,2.5) ? 1. : 0.,1.);
}
