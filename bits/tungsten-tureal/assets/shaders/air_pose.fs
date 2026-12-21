#version 330
// One texel per posed vertex. No interpolation between adjacent points.
in vec3 world,localPoint,localNormal;
in vec2 fragTexCoord;
in vec4 fragColor;
layout(location=0) out vec4 position;
layout(location=1) out vec4 pointU;
layout(location=2) out vec4 normalV;
void main() {
    position=vec4(world,fragColor.a);
    pointU=vec4(localPoint,fragTexCoord.x);
    normalV=vec4(localNormal,fragTexCoord.y);
}
