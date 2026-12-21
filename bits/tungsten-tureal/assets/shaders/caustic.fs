#version 330
in vec3 flux;
out vec4 energy;
void main() {
    // Unit integral tent on a four-pixel footprint.
    vec2 t=max(vec2(0.),1.-abs(gl_PointCoord*2.-1.));
    energy=vec4(flux*(.25*t.x*t.y),0.);
}
