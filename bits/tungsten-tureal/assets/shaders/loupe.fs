#version 330
in vec2 fragTexCoord;
uniform sampler2D texture0;
uniform int mirror;
out vec4 finalColor;
void main() {
    ivec2 p=ivec2(fragTexCoord*vec2(textureSize(texture0,0)));
    vec4 sampleColor=texelFetch(texture0,clamp(p,ivec2(0),textureSize(texture0,0)-1),0);
    vec3 sky=mirror==1 ? vec3(.027,.115,.16)*(1.-sampleColor.a) : vec3(0.);
    finalColor=vec4(sampleColor.rgb+sky,1.);
}
