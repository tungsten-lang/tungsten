// Loom / the night navigator. Four rotating brass orreries above the
// woven current. The bottom eighth is the gondola's palette in Skylark.
const float tau = 6.2831853;
const vec3 ink = vec3(.028,.075,.19);
const vec3 ocean = vec3(.02,.43,.52);
const vec3 copper = vec3(.88,.245,.135);
const vec3 gold = vec3(1.,.68,.235);
const vec3 paper = vec3(1.,.935,.69);
const vec3 foam = vec3(.44,.96,.82);

float line(float d,float w,float px) {
    return 1.-smoothstep(w-px,w+px,abs(d));
}
float dust(vec2 p) {
    vec3 q=fract(p.xyx*vec3(.1357,.1211,.1713));
    q+=dot(q,q.yzx+19.19);
    return fract((q.x+q.y)*q.z);
}
float star(vec2 p,float size,float px) {
    p=abs(p);
    float d=min(p.x,p.y)+.24*max(p.x,p.y);
    return 1.-smoothstep(.24*size-px,.24*size+px,d);
}
vec3 carriage(float x) {
    const vec3 paints[8]=vec3[8](vec3(.39,.22,.14),vec3(.84,.59,.28),gold,
        vec3(.09,.23,.26),vec3(.98,.34,.07),paper,vec3(.22,.14,.13),vec3(.39,.22,.14));
    return paints[int(floor(8.*x))];
}

void mainImage(out vec4 color,in vec2 pixel) {
    vec2 uv=pixel/iResolution.xy;
    float u=uv.x, v=1.-uv.y;
    if(v>=.875) { color=vec4(carriage(u),1.); return; }
    float px=.78/iResolution.y;
    float t=iTime;
    float x=tau*u;
    float pleat=cos(16.*x);
    float scallop=.024*pleat+.01*cos(32.*x);
    float y=v-.37;
    float border=abs(y)-.246+.55*scallop;
    float wave=y+.095*sin(4.*x+.77*t)+.03*cos(12.*x-.87*t)+.009*cos(28.*x+t);
    vec3 cloth=mix(ink,ocean,.45+.35*cos(7.*wave+2.)+.2*sin(5.*x+t));
    cloth+=vec3(.04,.29,.205)*exp(-24.*abs(wave));
    float thread=fract(38.*wave+.27*t)-.5;
    cloth=mix(cloth,foam,.50*line(thread,.075,px*60.)*exp(-13.*abs(wave)));
    vec2 cell=vec2(72.*u,36.*v);
    float seed=dust(floor(cell));
    vec2 mote=(fract(cell)-.5)*vec2(1.,.9);
    float sparkle=.12+.16*pow(.5+.5*sin(7.*seed+2.*t),3.);
    if(seed>.67) cloth=mix(cloth,paper,star(mote,sparkle,px*36.));
    // Enamel lobes, stitched every sixteenth of a turn.
    vec3 canopy=mix(copper,vec3(.62,.08,.14),.5+.5*cos(8.*x));
    canopy=mix(canopy,paper,step(.0,sin(16.*x))*.17);
    canopy=mix(canopy,ink,smoothstep(.324,.328,abs(y)+scallop));
    canopy=mix(canopy,gold,line(abs(y)+scallop-.326,.005,px));
    canopy=mix(canopy,gold,line(abs(y)+scallop-.342,.002,px));
    canopy=mix(canopy,gold,line(v-.795,.01,px));
    canopy=mix(canopy,foam,line(v-.821,.003,px));
    canopy=mix(canopy,gold,line(fract(16.*u)-.5,.021,px*16.));
    canopy=mix(canopy,paper,star(vec2((fract(16.*u)-.5)*.14,abs(y)-.282),.021,px));
    cloth=mix(cloth,canopy,smoothstep(-px,px,border));
    cloth=mix(cloth,ink,line(border,.02,px));
    cloth=mix(cloth,gold,line(abs(border)-.014,.004,px));
    cloth=mix(cloth,paper,line(abs(border)-.005,.0015,px));

    vec2 p=vec2((fract(u*4.+.5)-.5)*.477,y);
    float r=length(p), a=atan(p.y,p.x);
    float tip=.159+.022*cos(8.*a)+.01*cos(16.*a);
    cloth=mix(cloth,ink,1.-smoothstep(tip-px,tip+px,r));
    cloth=mix(cloth,gold,line(r-tip,.003,px));
    cloth=mix(cloth,foam,line(r-.146,.002,px));
    float tick=cos(48.*a+1.2*t);
    cloth=mix(cloth,gold,line(r-.131,.004+.005*max(0.,cos(12.*a+.3*t)),px)*smoothstep(.40,.72,tick));
    cloth=mix(cloth,gold,line(r-.115,.002,px));
    // Bevels on a moving compass, with a crescent rotating at the hub.
    float angle=a-.36*t+2.*iMouse.x/iResolution.x;
    float face=cos(angle*8.);
    float radius=.039+.076*pow(.5+.5*face,3.)*(.84+.16*cos(angle*4.));
    vec3 brass=mix(gold,paper,step(0.,sin(angle*8.)));
    cloth=mix(cloth,brass,1.-smoothstep(radius-px,radius+px,r));
    cloth=mix(cloth,copper,line(r-.044,.009,px));
    cloth=mix(cloth,ink,1.-smoothstep(.032,.035,r));
    float moon=length(p-.016*vec2(cos(t),sin(t)));
    cloth=mix(cloth,paper,line(r,.025,px)*smoothstep(.021,.024,moon));
    cloth=mix(cloth,foam,star(vec2(r-.207,.20*sin(a*2.)),.028,px));
    cloth*=.96-.04*pleat+.035*(dust(pixel)-.5);
    color=vec4(cloth,1.);
}
