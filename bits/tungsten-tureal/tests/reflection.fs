#version 330
#include "reflection.glsl"
in vec3 world;
out vec4 finalColor;
void main() {
    if(reflectionSize==0.) {
        // Six interior walls. Encode direction at 4x intensity. Clipping
        // to a display texture would lose most of the test colors.
        finalColor=vec4(2.+2.*normalize(world),1.);
        return;
    }
    int face=int(gl_FragCoord.x)/100;
    vec3 wall=vec3(.75,-.5,.25);
    wall[face/2]=face%2==0 ? 2. : -2.;
    vec3 start=gl_FragCoord.y>100. ? vec3(.58,.31,-.72) : vec3(0.);
    vec3 radiance=roomReflection(start,normalize(wall-start),0.,vec3(0.));
    finalColor=vec4(.25*radiance,1.);
}
