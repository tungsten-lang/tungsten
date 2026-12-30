// A chrome sphere split into eleven floating slices and a kinetic matrix.
// Geometric illustrations, not projections of the actual theorem witnesses.
float carving(float3 q, float t, bool matrix){
    if(matrix){
        float2 row=clamp(round(q.xz/.126),float2(-8.,-4.5),float2(8.,4.5));
        row.y=clamp(floor(q.z/.126)+.5,-4.5,4.5);
        float amp=.5+.25*cos(.65*row.x+1.83*t)+.25*sin(1.26*row.y+2.84*t+.7*row.x);
        float3 d=abs(q-float3(.126*row.x,.38*amp-.19,.126*row.y))-float3(.050,.074+.18*amp,.05);
        return min(max(d.x,max(d.y,d.z)),0.)+length(max(d,0.))-.006;
    }
    float step=.166+.055*(.5+.5*cos(t*1.82));
    float i=clamp(round(q.y/step),-5.,5.);
    float2 flat=q.xz;
    flat.x-=.06*cos(2.28*t+i*.44);
    float r=sqrt(max(.01,.800-i*i*.024));
    return bevel(length(flat)-r,abs(q.y-i*step)-.052,.009);
}
float3 sculpture(float2 v, float t) {
    float3 bg=sky(v,t)*.33;
    float2 p=v-float2(t>=30.?.405:.36,-.015);
    bg+=float3(.018,.077,.17)*exp(-4.*length(p));
    if(t<25.)return bg*(.26+.74*smoothstep(-.15,.43,v.x));
    bool mat=t>=30.;
    float l=t-(mat?30.:25.);
    float3 eye=mat?float3(2.8,2.3,2.7):float3(.48,.94,4.0);
    eye.xz=turn(eye.xz,.35*l);
    float3 f=normalize(-eye), x=normalize(cross(f,float3(0,1,0)));
    float3 dir=normalize(f*(1.31+.094*sin(.8*l))+p.x*x+p.y*cross(x,f));
    float3 ro=eye;
    ro.xy=turn(ro.xy,mat?.15:-.38+.089*l);
    dir.xy=turn(dir.xy,mat?.15:-.38+.089*l);
    float d=2., a;
    float3 q;
    float bloom=0.;
    for(int j=0;j<100;j++){
        q=ro+d*dir;
        a=carving(q,l,mat);
        bloom+=.003*exp(-37.*abs(a));
        if(a<.00085 || d>7.)break;
        d+=max(.0006,a*.70);
    }
    bg+=float3(.16,.36,.94)*bloom;
    if(d>7. || a>.001)return bg;
    float2 h=float2(.0015,0);
    float3 n=normalize(float3(carving(q+h.xyy,l,mat)-a,carving(q+h.yxy,l,mat)-a,carving(q+h.yyx,l,mat)-a));
    float3 ref=reflect(dir,n);
    float rim=pow(1.-saturate(dot(n,-dir)),2.);
    float F=pow(abs(ref.y),4.);
    float bands=.86*exp(-19.*abs(ref.x-.41))+.52*exp(-22.*abs(ref.y+.25))+.67*exp(-17.*abs(ref.z+.55));
    float3 c=float3(.022,.101,.26)*(.23+.57*F)+ice*(.076+bands)+rim*blue;
    float ao=0.;
    for(int i=1;i<=4;i++){
        float step=.034*float(i);
        ao+=saturate(1.-carving(q+n*step,l,mat)/step);
    }
    if(mat) {
        float s=sin(round(q.x/.126)*.65+floor(q.z/.126)*1.32+l*3.17);
        c= mix(c,float3(1.4,.084,.024)*(1.2+ref.y*.8),smoothstep(.68,.80,s));
        c*=.55+.46*n.y+.36*rim;
    } else {
        float step=.166+.055*(.5+.5*cos(l*1.82));
        float index=round(q.y/step);
        float line=abs(q.y-step*index);
        c+=ice*.72*exp(-170.*abs(line-.040));
        c+=coral*(.8+.74*bands)*smoothstep(.92,1.,cos(index*.45-l*1.1));
    }
    return c*exp(-.45*ao)+.045*blue;
}

// The digits are sampled from the independently checked product. An
// inverse cylinder projection runs them around the lens, like a drum.
constant ushort marks[10]={119,36,93,109,46,107,123,37,127,111};
float segment(float2 q,int b){
    int m=marks[b];
    float f=1.;
    for(int j=0;j<7;j++){
        if((m&(1<<j))==0)continue;
        bool wide=(j==0||j==3||j==6);
        float yy=wide?(3.-float(j))*.11:(j<3?.165:-.165);
        float xx=wide?0.:((j==1||j==4)?-.19:.19);
        float2 a=abs(q-float2(xx,yy))-(wide?float2(.159,0.):float2(0.,.142));
        f=min(f,length(max(a,0.)));
    }
    return f;
}
float3 digitRain(float2 uv,float t,device const uchar* data) {
    float u=t-50.;
    float2 p=turn(uv,.19-.037*u);
    float r=max(.013,length(p));
    float2 v=float2(atan2(p.y,p.x)/tau+.5,.36/r+.24*u);
    float2 tags=v*float2(228.,19.);
    tags.y+=floor(tags.x)*5.;
    int id=int(floor(tags.x))+228*int(floor(tags.y));
    int number=clamp(int(data[id&65535])-48,0,9);
    float2 q=fract(tags)-.5;
    q.y=-q.y;
    float intensity=exp(-132.*pow(segment(q,number),2.));
    float stripe=pow(.5+.5*sin(floor(tags.x)*.16-t*3.6),9.);
    float3 c=mix(blue,coral,smoothstep(.53,.68,fract(tags.x*.004)));
    float shade=smoothstep(.11,.55,r);
    c*=shade*(intensity+.03)*(.12+stripe*.68)*(.17+.77*seed(floor(tags)));
    return c*(.05+.9*smoothstep(.04,.45,abs(uv.y)))+.18*blue*exp(-12.*r);
}

// Perspective lanes with separately advected packet trains. Each has a
// lead pulse, a long exposure trail and secondary reflections on the deck.
float3 lanes(float2 uv,float t,float kick) {
    float h=t-63.33333;
    float2 axis=turn(uv-float2(.46+.087*cos(.51*h),.016+.043*sin(.66*h)),.16*sin(h*.45));
    float r=length(axis);
    float a=atan2(axis.y,axis.x)/tau+.5;
    float d=1./max(.04,r);
    float3 c=sky(uv,t)*.25+.069*blue*exp(-4.*r);
    for(int layer=0;layer<3;layer++){
        float n=58.+layer*47.;
        float path=a*n+layer*3.29;
        float lane=floor(path);
        float rand=seed(float2(lane,layer+4.));
        float z=.49*(.26+rand)*d+(1.91+2.38*rand)*h;
        float y=(fract(path)-.5)*r;
        float edge=exp(-abs(y)*59.);
        float pulse=fract(z)-.5;
        float v=.26*exp(-abs(pulse)*6.1)+.88*exp(-511.*pulse*pulse);
        float fall=smoothstep(.045,.31,r)*(.2+.8*rand);
        float3 col=mix(float3(.073,.28,.89),float3(.29,1.,1.47),rand);
        if(rand>.79)col=float3(1.4,.114,.021);
        c+=col*fall*(edge*(.12+.48*kick+v)+exp(-abs(y)*18.)*.16*v);
    }
    c+=flare(axis,ice)*.38;
    float space=t<70.?smoothstep(-.05,.46,uv.x):smoothstep(.09,.53,abs(uv.y));
    return c*(.028+.78*space);
}

// Project a twisted strip around the optical axis. The circular cross
// section is foil-thin where it turns away from the camera.
float3 harmonics(float2 v,float t,float accent) {
    bool words=t<64.;
    float sec=words?t-55.:t-75.;
    float2 p=turn(v,words?.32:-.26+.14*sin(t*.52));
    float3 c=sky(v,t)*.2;
    float3 waves=0.;
    float shift=sin(1.1*sec);
    float a=atan2(p.y,p.x);
    float r=length(p);
    for(int j=0;j<48;j++){
        float w=float(j)/48.;
        float phase=sec*1.43+4.*w;
        float x=p.x+.06*shift;
        float band=sin(x*4.2+phase)*.138+sin(x*10.-2.*phase+w*4.)*.038;
        float spin=.093*sin(6.*a+sec*2.+w*3.)+.028*cos(12.*a-sec*3.+w*3.);
        float l=mix(abs(p.y-band-(w-.5)*.26),abs(r-.336-spin-(w-.5)*.21),words?.0:smoothstep(.0,2.4,sec)*(1.-smoothstep(7.5,10.,sec)));
        float bright=.24+.76*pow(.5+.5*cos(w*43.+a*3.+sec*2.4),4.);
        float3 color=mix(float3(.013,.23,.85),float3(.44,1.,1.28),w);
        if(w>.78)color=float3(1.,.232,.041);
        waves+=bright*color*(.68*exp(-896.*l)+.026*exp(-92.*l));
    }
    if(words)return c+waves*(.008+.47*smoothstep(.10,.40,abs(v.y)));
    return c+waves*(.65+.39*accent)+.069*blue*exp(-12.*abs(r-.34));
}

// Twelve brushed titanium shutter leaves. Their overlap advances as
// the aperture opens, cutting a dodecagon out of the collimated light.
float3 aperture(float2 v,float t) {
    float u=(t-85.)*.2;
    float radius=.085+.125*pow(saturate(sin(3.14159*u)),.63);
    float a=atan2(v.y,v.x)+.81*u+.108*sin(u*8.);
    float section=tau/12.;
    float r=length(v);
    float at=a+acos(clamp(radius/max(.001,r),.0,1.));
    float sector=floor(at/section);
    float phase=a-sector*section;
    float2 pn=float2(r*cos(phase),r*sin(phase));
    float q=abs(pn.x-radius);
    float ellipse=r*cos(fract(a/section+.5)*section-.5*section);
    float w=saturate(1.-smoothstep(radius-.001,radius+.001,ellipse));
    float3 metal=mix(float3(.005,.013,.023),float3(.117,.225,.341),saturate(.43+.47*cos(a*2.4)));
    float brush=noise(float2(pn.x*1170.,pn.y*5.+sector));
    metal*=.64+.49*brush;
    metal+=float3(.59,.78,1.4)*exp(-640.*q)*.38;
    metal*=.31+.65*smoothstep(0.,.088,q);
    float3 color=mix(metal,float3(.006,.018,.057),w);
    color+=.116*blue*exp(-31.*abs(ellipse-radius));
    color+=ice*exp(-930.*abs(ellipse-radius));
    float3 ring=blue*exp(-452.*abs(r-.429))*.33+ice*exp(-490.*abs(r-.417))*.18;
    ring+=coral*strip(r-.402,.009)*pow(saturate(cos(144.*a)),6.)*.9;
    color+=ring;
    float sweep=smoothstep(.75,1.,sin(a+u*6.));
    color+=.12*blue*exp(-7.*r)*sweep;
    return color*(1.-.78*smoothstep(.14,.28,abs(v.x)));
}
