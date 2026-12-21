#version 330
#include "layer_air.glsl"
in vec3 world,localPoint,normal;
in vec4 fragColor;
uniform vec3 viewPos;
uniform float opacityScale;
layout(location=0) out vec4 finalColor;
layout(location=1) out vec4 glassPass;
void main() {
    float t=atan(localPoint.y,localPoint.x);
    float shine=pow(max(0.,cos(4.*t+localPoint.z)),18.);
    vec3 color=fragColor.rgb*(.77+4.2*shine)+vec3(1.,.78,.54)*(.08+1.7*shine);
    float opacity=fragColor.a*opacityScale;
    if(peelMode!=0) glassLayer(world,viewPos,normalize(normal),color,opacity,finalColor,glassPass);
    else finalColor=vec4(layerAir(color,length(viewPos-world)),opacity);
}
