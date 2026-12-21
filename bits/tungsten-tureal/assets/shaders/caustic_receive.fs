#version 330
uniform sampler2D sceneDepth,energy0,energy1,energy2,energy3;
uniform int beamCount;
uniform mat4 inverseCamera,beam[4];
uniform vec4 plane[4];
uniform float tolerance[4];
out vec4 color;

vec3 receiveLight(int i,vec4 world,sampler2D light) {
    float distance=abs(dot(plane[i],world));
    if(distance>=tolerance[i]) return vec3(0.);
    vec4 clip=beam[i]*world;
    if(clip.w<=0. || any(greaterThan(abs(clip.xy),vec2(clip.w)))) return vec3(0.);
    vec3 energy=textureLod(light,clip.xy/clip.w*.5+.5,0.).rgb;
    return energy*(1.-smoothstep(.4*tolerance[i],tolerance[i],distance));
}
void main() {
    ivec2 pixel=ivec2(gl_FragCoord.xy);
    float z=texelFetch(sceneDepth,pixel,0).r;
    if(z>=1.) discard;
    vec2 uv=gl_FragCoord.xy/vec2(textureSize(sceneDepth,0));
    vec4 world=inverseCamera*vec4(vec3(uv,z)*2.-1.,1.);
    world/=world.w;
    vec3 energy=receiveLight(0,world,energy0);
    if(beamCount>=2) energy+=receiveLight(1,world,energy1);
    if(beamCount>=3) energy+=receiveLight(2,world,energy2);
    if(beamCount>=4) energy+=receiveLight(3,world,energy3);
    color=vec4(energy,0.);
}
