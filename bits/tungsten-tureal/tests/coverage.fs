#version 330
in vec3 world;
uniform float pitch,constantLight;
out vec4 finalColor;
void main() {
    vec2 p=fract(world.xy/pitch);
    float light=constantLight<0. ? float(p.x<.32 && p.y<.61) : constantLight;
    finalColor=vec4(light*vec3(3.,.7,.18),1.);
}
