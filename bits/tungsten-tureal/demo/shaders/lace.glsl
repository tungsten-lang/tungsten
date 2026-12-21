// Rest-space openwork. Alpha drives surface, direct shadows and fog.
// Red carries the distance to the stitched edge for the visible silk.
float lancet(vec2 p,vec2 extent) {
    vec2 q=abs(p)/extent;
    return (q.x+q.y*q.y-1.)*extent.x;
}
void mainImage(out vec4 color,in vec2 pixel) {
    vec2 uv=pixel/iResolution.xy;
    float x=abs(fract(uv.x+.5)-.5)*8.,y=(1.-uv.y)*8.;
    vec2 q=vec2(x,y-3.31);
    float r=length(q),a=atan(q.y,q.x);
    // Paired pierced arches bracket the original embroidered eclipse.
    float cut=lancet(vec2(x-.77,y-1.18),vec2(.45,.91));
    cut=min(cut,lancet(vec2(x-.83,y-5.58),vec2(.46,1.25)));
    cut=min(cut,lancet(vec2(x,y-5.74),vec2(.265,.50)));
    cut=min(cut,lancet(vec2(x,y-1.53),vec2(.20,.52)));
    float arc=abs(fract(a*3.8197186)-.5)*.26;
    cut=min(cut,max(abs(r-1.119)-.15,arc-.064));
    cut=min(cut,max(r-.74,.574-length(q-vec2(.18,-.17))));
    // Preserve a continuous border and a thin diamond lattice.
    float diamonds=abs(fract(1.7*x+1.18*y)-.5);
    float crossbar=abs(fract(1.7*x-1.18*y)-.5);
    if(y<2.1 || y>4.6) cut=max(cut,(.038-min(crossbar,diamonds))*.54);
    cut=max(cut,.26-min(1.56-x,min(y,7.84-.64*x-y)));
    color=vec4(1.-smoothstep(.013,.034,cut),0.,0.,smoothstep(-.006,.006,cut));
}
