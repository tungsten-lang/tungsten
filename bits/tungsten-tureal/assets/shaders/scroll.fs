#version 330
// Unwrap each world-aligned ring into the contiguous logical atlas
// used by the light transport, visibility and surface shaders.
uniform sampler2D texture0,geometry,emission;
uniform ivec2 shift;
layout(location=0) out vec4 diffuse;
layout(location=1) out vec4 normal;
layout(location=2) out vec4 glow;
void main() {
    ivec2 dst=ivec2(gl_FragCoord.xy);
    ivec2 src=dst/96*96+(dst%96+shift)%96;
    diffuse=texelFetch(texture0,src,0);
    normal=texelFetch(geometry,src,0);
    glow=texelFetch(emission,src,0);
}
