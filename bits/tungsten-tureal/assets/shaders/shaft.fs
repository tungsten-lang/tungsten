#version 330
// Horizontal cross-sections of a rotating cone. Each slice depth tests
// against the opaque world, so foreground masts and cliffs hide the mist.
in vec3 localPoint, world;
#include "local.glsl"
uniform int mapFlags, channelView;
uniform float time, night;
uniform vec3 viewPos;
out vec4 finalColor;
void main() {
    if(channelView>=16) discard;
    vec3 p=localPoint;
    float axial=dot(p,vec3(.957826,-.287348,0.));
    float radius=.115+.148*max(0.,axial);
    vec2 crossSection=vec2(dot(p.xy,vec2(.287348,.957826)),p.z);
    float r=length(crossSection)/radius;
    float fade=smoothstep(.12,.36,axial)*(1.-smoothstep(5.,9.,axial));
    float density=exp(-r*r*3.)+.28*(1.-smoothstep(.63,1.,r));
    float mist=1.+.08*sin(world.z*6.+world.x*3.-time*.9)+.04*cos(world.y*13.+time*.7);
    // Integrate optical depth per unit distance along the viewing ray.
    float stepSize=.0625/max(.22,abs(normalize(viewPos-world).y));
    float shaft=fade*density*mist*(.52+.48*night)/(.4+.38*max(0.,axial));
    vec3 filterLight=vec3(1.);
    int beam=((mapFlags>>14)&15)-1;
    if(shaft>0. && beam>=0 && beam<lightCount && localLayout.x>0) {
        vec4 src=lightSource[beam];
        filterLight=localLight(localLayout.z+beam,world-src.xyz,src.w,vec3(0.),1.);
    }
    float halo=3.2*exp(-dot(p,p)*6.)+9.*exp(-dot(p,p)*22.);
    vec3 gold=mix(vec3(1.,.69,.27),vec3(1.,.88,.56),exp(-r*r*8.));
    gold*=mix(vec3(1.),filterLight,shaft/max(.000001,shaft+halo));
    finalColor=vec4(gold,clamp((shaft+halo)*stepSize,0.,1.));
}
