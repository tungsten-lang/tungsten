#version 330
// The temporal buffer stores the offset to the last sample. Reverse
// it to draw arrows in the direction of travel, in output pixels.
in vec2 fragTexCoord;
uniform sampler2D texture0,surface;
uniform vec3 display;
out vec4 finalColor;

vec2 motion(vec2 uv) {
    ivec2 size=textureSize(texture0,0);
    vec4 v=texelFetch(texture0,clamp(ivec2(uv*size),ivec2(0),size-1),0);
    return v.a>.5 && all(lessThan(abs(v.xy),vec2(1.))) ? -v.xy*display.xy*display.z : vec2(0.);
}

void main() {
    vec2 uv=fragTexCoord;
    vec3 rgb=max(texture(surface,uv).rgb,vec3(0.));
    float l=dot(rgb,vec3(.21,.72,.07));
    vec3 ink=mix(vec3(.016,.062,.105),vec3(.21,.42,.54),sqrt(l/(l+1.)));
    vec2 v=motion(uv);
    float speed=length(v);
    vec3 hue=mix(vec3(.99,.42,.17),vec3(.14,.94,.91),smoothstep(-.42,.42,v.x/max(.001,speed)));
    vec3 color=mix(ink,hue+.18*ink,smoothstep(.015,.18,speed)*(.52+.45*speed/(speed+.8)));

    // One sampled vector per cell. Logarithmic length keeps both small
    // gusts and fast silhouettes legible in a moving camera.
    vec2 pixel=uv*display.xy;
    vec2 origin=floor(pixel/32.)*32.+16.;
    vec2 arrow=motion(origin/display.xy);
    float s=length(arrow);
    if(s>.085) {
        vec2 axis=arrow/s;
        vec2 d=pixel-origin;
        float x=dot(d,axis), y=abs(dot(d,vec2(-axis.y,axis.x)));
        float r=clamp(4.+3.*log2(1.+s),4.,12.);
        float shaft=length(vec2(x-clamp(x,-r,r),y));
        vec2 head=vec2(r-x,y);
        float tip=length(head-vec2(clamp(.5*(head.x+head.y),0.,4.)));
        float line=min(shaft,tip);
        color=mix(color,vec3(.015,.067,.1),.75*(1.-smoothstep(1.2,2.2,line)));
        color=mix(color,vec3(1.,.98,.84),1.-smoothstep(.4,1.35,line));
    }
    finalColor=vec4(color,1.);
}
