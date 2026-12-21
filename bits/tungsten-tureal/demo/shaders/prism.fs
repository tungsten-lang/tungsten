#version 330
#include "layer_air.glsl"
in vec3 localPoint,world,normal;
in vec4 fragColor;
uniform vec3 viewPos;
uniform float opacityScale;
layout(location=0) out vec4 finalColor;
layout(location=1) out vec4 glassPass;
float line(float d,float width,float aa) {
    return 1.-smoothstep(width-aa,width+aa,abs(d));
}
void main() {
    vec2 p=localPoint.xy;
    float radius=length(p),angle=atan(p.y,p.x);
    float aa=max(.001,fwidth(radius)*.65);
    vec2 axis=p/max(radius,.001);
    vec3 face=normalize(normal);
    vec3 right=vec3(face.z,0.,-face.x);
    vec3 radial=right*axis.x+vec3(0.,axis.y,0.);
    float facet=fract(angle*3.81972+.5)-.5;
    float bevel=step(2.79,radius)-step(3.14,radius);
    float curve=.65*radius/3.25+bevel*(.68*cos(17.952*(radius-2.79))+.12*cos(6.28318*facet));
    // Scalloped concentric flutes cut into the same surface seen by
    // the camera and the lamp. Their slope concentrates the light.
    float cut=8.8*radius+.92*cos(9.*angle);
    float flute=smoothstep(.35,1.15,radius)*(1.-smoothstep(2.46,2.8,radius));
    vec3 tangent=right*(-axis.y)+vec3(0.,axis.x,0.);
    vec3 groove=radial-tangent*(.94*sin(9.*angle)/max(radius,.35));
    vec3 n=normalize(face+curve*radial+.21*flute*sin(cut)*groove);
    vec3 view=normalize(viewPos-world);
    if(dot(n,view)<0.) n=-n;
    float glint=pow(1.-max(0.,dot(n,view)),3.);
    vec3 r=reflect(-view,n);
    float horizon=exp(-abs(r.y-.31)*14.);
    float window=pow(max(0.,dot(r,normalize(vec3(-.72,.41,.57)))),24.);
    vec3 color=vec3(.012,.021,.045)+.12*fragColor.rgb;
    color+=vec3(.33,.65,.98)*glint+vec3(.95,.74,.54)*(.6*horizon+1.3*window);
    // Gilt bezel, minute scale and a compass rose cut into the glass.
    float a=abs(facet);
    float tick=abs(fract(angle*19.09859+.5)-.5);
    float ticks=line(tick,.078,5.*aa)*line(radius-2.96,.055+.076*step(a,.05),aa);
    float ring=max(line(radius-2.784,.018,aa),line(radius-2.69,.009,aa));
    float rose=line(radius-2.48+.18*cos(12.*angle),.011,aa);
    float studs=line(length(vec2(radius-2.48,facet*.67)),.047,aa);
    float spokes=line(a, .014,aa)*line(radius-2.55,.16,aa);
    float trim=max(max(max(rose,studs),spokes),max(ring,ticks));
    float faceGold=smoothstep(3.14-aa,3.14+aa,radius);
    float ridge=.27+.65*line(radius-3.17,.012,aa)+line(radius-3.223,.009,aa);
    vec3 gold=vec3(1.,.53,.16)*(.58+.46*axis.y+.95*window+.24*cos(6.*angle+radius));
    color=mix(color,gold*ridge+vec3(.13,.053,.023),faceGold);
    color+=trim*vec3(1.,.68,.31)*(1.8+1.2*axis.y);
    color+=vec3(1.,.83,.44)*pow(max(0.,dot(axis,normalize(vec2(-1.,2.)))),62.)*
           (4.*faceGold+trim+bevel);
    float alpha=fragColor.a*opacityScale;
    if(peelMode!=0) glassLayer(world,viewPos,n,color,alpha,finalColor,glassPass);
    else finalColor=vec4(layerAir(color,length(viewPos-world)),alpha);
}
