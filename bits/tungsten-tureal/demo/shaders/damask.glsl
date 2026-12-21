// Feathered silk with opaque metallic thread. The same alpha is
// sampled by the material, projected light maps and world transport.
void mainImage(out vec4 color,in vec2 pixel) {
    vec2 uv=pixel/iResolution.xy;
    float x=abs(fract(uv.x+.5)-.5)*8.,y=(1.-uv.y)*8.;
    float edge=min(1.56-x,min(y,7.84-.64*x-y));
    vec2 q=vec2(x,y-3.31);
    float r=length(q),a=atan(q.y,q.x);
    float petal=.94+.27*pow(abs(cos(6.*a)),.65);
    float petals=abs(r-petal);
    float vine=abs(x-.80-.47*sin(2.35*y+.72));
    float leaf=abs(x-.80+.47*sin(2.35*y+.72));
    float lines=min(min(abs(edge-.10),abs(r-.80)),petals);
    lines=min(lines,max(1.3-r,min(vine,leaf)));
    float thread=1.-smoothstep(.016,.036,lines);
    float band=cos(6.28318*(.56*y+.24*sin(4.*x)));
    float weave=.22+.22*(.5+.5*band)+.26*smoothstep(.22,0.82,x);
    float body=mix(weave,.75,1.-smoothstep(.50,.82,r));
    float density=mix(body,1.,max(thread,1.-smoothstep(.07,.2,edge)));
    color=vec4(thread,.5+.5*band,0.,density);
}
