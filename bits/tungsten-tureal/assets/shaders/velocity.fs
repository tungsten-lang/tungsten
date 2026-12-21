#version 330
uniform sampler2D texture0;
in vec4 nowClip,oldClip;
in float oldDepth;
out vec4 velocity;
void main() {
    float z=texelFetch(texture0,ivec2(gl_FragCoord.xy),0).r;
    if(abs(z-gl_FragCoord.z)>0.000002) discard;
    // Signed UV displacement from current to prior, with both cameras
    // unjittered. A point behind the previous eye has no valid history.
    vec2 delta=oldClip.w>0. ? .5*(oldClip.xy/oldClip.w-nowClip.xy/nowClip.w) : vec2(2.);
    velocity=vec4(delta,oldDepth,1.);
}
