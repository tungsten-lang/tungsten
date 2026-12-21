#version 330
in vec3 localPoint;
out vec4 finalColor;
float stroke(float d,float w) {
    float aa=max(.0001,fwidth(d)*.55);
    return 1.-smoothstep(w-aa,w+aa,abs(d));
}
void main() {
    vec2 p=localPoint.xy;
    float r=length(p),a=atan(p.y,p.x);
    float t=a*9.54929659;
    float ribs=cos(24.*a);
    vec3 base=vec3(.006,.016,.036)+vec3(.012,.03,.046)*(.5+.5*cos(r*17.+ribs));
    float edge=stroke(r-4.36,.034)+.5*stroke(r-4.26,.012);
    float ticks=stroke(fract(t+.5)-.5,.06)*stroke(r-4.16,.048+.054*step(.98,cos(a*12.)));
    float lace=stroke(r-3.28-.12*cos(a*24.),.009)+stroke(r-3.28+.12*cos(a*24.),.009);
    float stars=stroke(length(vec2(r-3.28,fract(t*.4+.5)-.5)),.034);
    float rings=stroke(r-1.65,.009)+stroke(r-1.73,.008)+stroke(r-3.52,.012);
    vec3 gold=vec3(1.,.55,.19)*(.47+.28*sin(2.*a)+.21*cos(4.*a));
    finalColor=vec4(base+gold*(edge+ticks+.35*lace+.4*rings)+vec3(1.8,1.2,.47)*stars,1.);
}
