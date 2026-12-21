#version 330
#include "local.glsl"
in vec3 world;
uniform vec3 ray;
uniform int probeIndex;
out vec4 finalColor;
void main() {
    float value=ray==vec3(0.) ?
        surfaceVisibility(probeIndex,vec3(world.xy,-2.),8.,vec3(0,0,1),1.,1.) :
        surfaceVisibility(0,ray,8.,-normalize(ray),1.,1.);
    finalColor=vec4(vec3(value),1.);
}
