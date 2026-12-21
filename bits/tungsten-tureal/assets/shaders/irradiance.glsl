// Color zero normally goes to the screen. During voxelization the three
// outputs carry diffuse reflectance, a unit normal with height, and emission.
layout(location=0) out vec4 finalColor;
layout(location=1) out vec4 voxelNormal;
layout(location=2) out vec4 voxelEmission;
uniform float captureSide, bounceGain;

void storeSurface(vec3 reflectance,vec3 n,vec3 emitted) {
    finalColor=vec4(clamp(reflectance,0.,1.),1.);
    voxelNormal=vec4(n,captureSide*(1.+gl_FragCoord.z));
    // Negative alpha means constant emission. Otherwise alpha stores the
    // daylight multiplier and the current night fraction is added to it.
    voxelEmission=vec4(emitted,-1.);
}
#ifndef TUREAL_STATIC_CAPTURE
#include "field.glsl"
vec3 irradiance(vec3 p,vec3 n) {
    if(bounceGain<=0.) return vec3(0.);
    return bounceGain*fieldLight(p,n);
}
#endif
