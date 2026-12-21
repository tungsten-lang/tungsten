#version 330
#include "local.glsl"
uniform vec3 ray;
out vec4 finalColor;
void main() {
    float light=localVisibility(0,ray,8.,-normalize(ray),1.);
    finalColor=vec4(vec3(light),1.);
}
