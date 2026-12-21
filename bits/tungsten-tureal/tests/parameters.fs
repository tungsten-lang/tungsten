#version 330
uniform vec4 surface;
uniform vec3 lightTint;
uniform vec2 shift;
uniform float gain;
uniform ivec3 bias;
uniform int mode;
out vec4 finalColor;
void main() {
    vec3 color = surface.rgb * lightTint * gain + vec3(shift, 0.);
    if (mode == 2) color += vec3(bias) / 255.;
    finalColor = vec4(color, surface.a);
}
