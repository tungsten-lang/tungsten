// Material-frame macro reconstruction. Lengths in initial droplet radii.
// Locally planar W, viewed just above grazing with a specular return.
struct LensDrop {
    float3 p;
    float a,h;
    float age,heat,crust,film;
};
float3 furnace(float3 v){
    float3 rim=float3(6.2,1.44,.23)*pow(saturate(dot(v,normalize(float3(.68,.37,-.5)))),19.);
    float bar=abs(v.y+.28*v.x-.62);
    rim+=float3(5.3,6.2,7.2)*exp(-33.*bar)*smoothstep(.15,.45,-v.x);
    rim+=float3(1.3,1.82,2.45)*exp(-52.*abs(v.x-.71))*smoothstep(-.26,.78,v.y);
    rim+=float3(1.9,.66,.22)*exp(-36.*abs(v.y+.55-.22*v.x));
    rim+=float3(1.9,.32,.06)*pow(saturate(-v.y),2.);
    rim+=float3(.23,.44,.85)*pow(saturate(dot(v,normalize(float3(-.4,.88,.27)))),9.);
    return rim;
}
float3 rubyLight(float3 coord,float3 view,LensDrop s){
    float2 d=coord.xz;
    float2 p=float2(atan2(d.x,d.y)*1.91,coord.y*2.8);
    float amp=.026*s.heat*(1.-s.film*.78)+.08*s.crust;
    float2 u=coord.xy*6.8+coord.z*2.4;
    float2 flow=float2(.4,-1.2)*s.age;
    float2 blemish=float2(cloud(u+flow),noise(u*5.-flow)-.5);
    float3 n=normalize(coord/float3(s.a,s.h,s.a)+amp*float3(blemish.x-.48,blemish.y,0.));
    float edge=1.-saturate(-dot(n,view));
    float f=.042+.958*pow(edge,5.);
    float3 reflected=furnace(reflect(view,n));
    float3 col=float3(.115,.00095,.0022)*(.44+.56*abs(n.y));
    col+=float3(.56,.014,.0015)*pow(saturate(.23-n.y),3.);
    col+=float3(.35,.005,.002)*pow(edge,1.55);
    float rim=exp(-58.*abs(edge-.59));
    col+=float3(.14,.019,.004)*rim*(.25+.75*saturate(-n.x));
    col+=reflected*(.36+1.3*f);
    float rough=cloud(p*5.);
    return mix(col,float3(.026,.005,.004)*(.4+rough)+.105*reflected*rough,s.crust);
}
// Analytic ellipsoid intersection. The reflected image is attenuated
// with distance to the specular foot on the brushed metal.
float3 lensHit(float3 o,float3 v,LensDrop s,thread float &coverage){
    float3 size=float3(s.a,s.h,s.a);
    float3 r=(o-s.p)/size,d=v/size;
    float dd=dot(d,d),b=dot(r,d);
    float disc=(b*b/dd-dot(r,r)+1.);
    coverage=smoothstep(-.006,.006,disc);
    if(disc<-.006)return 0.;
    float t=-b/dd-sqrt(max(0.,disc)/dd);
    float3 x=o+v*t;
    if(x.y<0.||t<=0.){coverage=0.;return 0.;}
    return rubyLight((x-s.p)/size,v,s);
}
float3 basalt(float3 p,float3 v,LensDrop s,float2 xy){
    float2 x=p.xz;
    float d=length(x);
    float rough=cloud(x*2.6);
    float hot=noise(x*4.+10.*rough);
    float scuff=cloud(x*float2(6.,56.)+rough*.92);
    float grain=seed(xy);
    float fire=.31+1.37*rough*rough+.46*hot+.24*scuff;
    float3 metal=pow(fire,3.)*float3(1.48,.19,.022);
    float blur=smoothstep(.44,5.6,abs(x.y));
    metal=mix(metal,float3(1.61,.23,.029)*(.84+.33*rough),blur);
    metal*=.82+.31*mix(grain,.55,blur);
    float dist=max(0.,d/s.a-.7);
    float hover=max(0.,s.p.y-s.h);
    float shadow=.4*exp(-.75*dist*dist-hover)+.53*exp(-3.*dist*dist-3.*hover);
    metal*=1.-shadow;
    float3 ref=reflect(v,float3(0.,1.,0.));
    ref.x+=(scuff-.5)*.13;ref.y+=(grain-.45)*.005;
    float coverage=0.;
    float3 mirror=lensHit(p,ref,s,coverage);
    metal=mix(metal,mirror,.36*coverage*exp(-.08*abs(x.y)));
    float bright=exp(-14.*abs(d/s.a-1.))*exp(-2.*hover);
    return metal+bright*float3(.85,.27,.018)*s.heat;
}
kernel void hotPlate(device uchar4 *output,device const uchar4 *ink,constant float *e,
                     uint i [[thread_position_in_grid]]){
    if(i>=2073600)return;
    float2 xy=float2(i%1920,i/1920)+.5;
    float3 rgb=float3(.036,.04,.055);
    float frame=e[8],ms=e[0];
    if(xy.y>97.&&xy.y<878.){
        float r=e[2],radius=e[3]/r,t=clamp(ms,0.,e[1]);
        FilmLaw law=filmLaw(r,e[4],e[6],t*.001);
        float stretch=law.stretch;
        bool lifted=ms>e[1] && e[5]>0.;
        float crust=e[5]==0.?smoothstep(.62,1.,t/e[1]):0.;
        float h=radius/(stretch*stretch);
        float wet=law.gap<=0.?smoothstep(0.,.14,t/e[1]*max(1.,e[1]/.12)):0.;
        float y=h*(1.-.24*wet)+law.gap/r;
        if(ms<0.)y-=ms*.001*e[4]/r;
        if(lifted)y+=(ms-e[1])*.001*e[5]/r;
        float boil=e[7]>0.?min(1.,.36+.28*log(1.+e[7])):0.;
        float age=t*min(5.,12./e[1]);
        LensDrop s=LensDrop{float3(0.,y,0.),radius*stretch,h,age,boil,crust,law.gap>0.?1.:0.};
        float scale=mix(178.,226.,smoothstep(1.,16.,ms));
        float2 uv=(xy-float2(960.,688.))/float2(scale,-scale);
        float ang=.092+.015*sin(frame*.018);
        float3 view=float3(0.,-sin(ang),-cos(ang));
        float3 o=float3(uv.x,uv.y*cos(ang),-uv.y*sin(ang))-view*64.;
        float3 bg=float3(.0024,.0047,.011)+.009*float3(1.,1.33,2.)*cloud(uv*.53+age*.017);
        bg+=float3(.36,.038,.003)*exp(-1.45*abs(uv.y+.34))*(.48+.59*noise(uv*.83));
        // The distant incandescence is out of focus.
        for(int j=0;j<3;j++){
            float2 q=uv*(1.+float(j)*.32)+float2(.014*age+j,2.7*j-.04*age);
            float2 k=floor(q);
            float b=length(fract(q)-.2-.6*float2(seed(k),seed(k+.07)));
            bg+=float3(.2,.055,.009)*smoothstep(.8,1.,seed(k+.63))*(1.-smoothstep(.06,.27,b));
        }
        float3 metal=basalt(o-view*(o.y/view.y),view,s,xy);
        float3 col=mix(metal,bg,smoothstep(.04,.46,uv.y));
        float coverage=0.;
        float3 liquid=lensHit(o,view,s,coverage);
        col=mix(col,liquid,coverage);
        // Growing caps on the wet contact line. The same mass-clock
        // intervals end in the vent pulses on the isolated soundtrack.
        for(int k=0;k<int(e[11]);k++){
            float4 cap=float4(e[12+4*k],e[13+4*k],e[14+4*k],e[15+4*k]);
            float rad=cap.z;
            float3 centre=float3(.92*s.a*cap.x,.91*rad,.92*s.a*cap.y);
            float3 ray=centre-o;
            float3 offset=view*dot(ray,view)-ray;
            float inside=rad*rad-dot(offset,offset);
            if(inside<=0.||rad<.004)continue;
            float3 rel=offset-view*sqrt(inside);
            float3 point=centre+rel;
            if(point.y<0.)continue;
            float3 u=(point-s.p)/float3(s.a,s.h,s.a);
            if(dot(u,u)<1. || (point.z<0. && coverage>.2))continue;
            float3 n=rel/rad;
            float rim=1.-saturate(-dot(view,n));
            float3 skin=mix(float3(.18,.006,.003),float3(.96,.24,.036),pow(rim,1.2));
            skin+=furnace(reflect(view,n))*(.31+.59*rim);
            skin+=float3(.28,.083,.011)*smoothstep(.7,1.,cap.w);
            col=mix(col,skin,smoothstep(0.,.12*rad*rad,inside));
        }
        float haze=(1.-smoothstep(.04,.36,abs(uv.y)))*(.38+.62*exp(-abs(uv.x)));
        col+=float3(.34,.059,.007)*haze*(1.-.55*coverage);
        // Optical wisps follow the transfer rate and footprint. Their
        // microstructure is illustrative, separate from the tank plume.
        float steam=boil*(1.-.6*s.film)*smoothstep(0.,.04,t);
        float2 w=float2(abs(uv.x)-s.a,uv.y);
        float2 flow=float2(.4*age,-1.45*age);
        float swirl=cloud(uv*2.1+flow);
        float flicker=cloud(uv*float2(5.,2.8)+flow+swirl*2.6);
        float density=exp(-2.4*abs(w.x-.23*w.y+.38*swirl-.2)-.82*max(0.,w.y));
        density*=smoothstep(-.19,.14,w.y)*smoothstep(.28,.73,flicker);
        col+=float3(.38,.42,.53)*density*steam*(1.-.81*coverage);
        col*=1.-.57*smoothstep(.58,1.15,abs(uv.x)*scale/960.);
        rgb=grade(col)+(seed(xy+frame*.617)-.5)*.014;
    }
    float4 txt=float4(ink[i])/255.;
    rgb=mix(rgb,txt.xyz,txt.w);
    rgb*=smoothstep(0.,8.,frame)*(1.-smoothstep(167.,179.,frame));
    output[i]=uchar4(uchar3(saturate(rgb)*255.+.5),255);
}
