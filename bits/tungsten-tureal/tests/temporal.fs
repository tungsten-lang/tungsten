#version 330
in vec3 world;
in vec3 localPoint;
out vec4 finalColor;
void main() {
    if(world.z>.5) finalColor=vec4(.9,.02,.01,1.);
    else {
        float t=fract(139.*localPoint.x+7.*localPoint.y);
        finalColor=vec4(vec3(t<.34 ? .63 : .045),1.);
    }
}
