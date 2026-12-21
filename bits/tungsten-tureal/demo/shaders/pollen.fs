#version 330
in vec2 point;
in float light;
uniform float night;
out vec4 finalColor;
void main() {
    float d=dot(point,point);
    finalColor=vec4(vec3(4.2,2.27,.47),light*(exp(-d*11.)+.11*exp(-d*4.))*(.6+night*.4));
}
