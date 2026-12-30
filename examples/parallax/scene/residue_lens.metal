// Local microscope looking down onto a pinned patch. All lengths here
// are normalized by its initial radius. Texture is locked to the metal.
float3 tungstenField(float2 p,float distanceFromFocus){
    float low=cloud(p*2.83);
    float polish=noise(p*float2(12.,298.));
    float scars=cloud(p*float2(3.,90.)+.73*low);
    float gr=cloud(p*66.+low*3.3);
    float fire=.21+1.43*low*low+.53*gr+.38*scars+.08*polish;
    float blur=smoothstep(.57,2.05,distanceFromFocus);
    fire=mix(fire,.91+.37*low,blur);
    return float3(1.53,.231,.021)*pow(fire,3.4);
}
float3 coalBed(float2 p,float conversion,float carbon,float mineral,float temp,float oxidation){
    float pores=cloud(p*42.);
    float bands=cloud(p*4.6);
    // Isotropic porous grain only. Every fissure comes from splitMap.
    float grain=noise(p*131.+pores);
    float pits=cloud(p*12.2+bands);
    float flakes=smoothstep(.38,.77,pores+.24*(grain-.5));
    float3 raw=mix(float3(.032,.0011,.0018),float3(.26,.015,.003),bands);
    raw+=float3(.78,.26,.12)*pow(saturate(1.-abs(bands-.56)*3.),11.)*flakes;
    float3 coal=float3(.008,.006,.009)*(.7+2.25*flakes+grain);
    coal+=float3(.045,.042,.044)*flakes*pits;
    float3 c=mix(raw,coal,smoothstep(.01,.7,conversion+.52*(bands-.48)));
    float ash=smoothstep(.15,.91,mineral+.63*(pores-.5)+.23*(pits-.5));
    c=mix(c,float3(.29,.246,.207)*(.16+.62*grain+.78*pores+flakes*.75),ash);
    float glow=smoothstep(565.,1010.,temp)*carbon;
    c+=float3(.20,.019,.002)*glow*(.27+pits*pores);
    c+=float3(.086,.019,.005)*glow*oxidation*flakes;
    return c;
}
// Integrate smoke released over the recent sample history. Resolve the
// turbulent folds optically. The 3D tank uses the separate Fume parcels.
float veil(float2 uv,float step,device const Burn *trace,float scale){
    float age=step*STEP;
    float density=0.;
    float2 drift=float2(.3,-1.)*age*228.;
    float twist=cloud(uv*2.2+drift);
    float stripe=cloud(uv*float2(5.5,3.3)+drift*2.15+twist*2.8);
    int last=int(floor(step));
    for(int j=0;j<19 && j<=last;j++){
        int k=last-j;
        Burn s=trace[k];
        if(s.delta.z<1.e-10)continue;
        float t=(step-float(k))*STEP;
        float heat=max(0.,s.key.z-ROOM);
        float buoy=GRAV*heat/(heat+295.);
        float h=(.052*t+.5*buoy*t*t)/scale;
        float width=.46+.22*sqrt(h);
        float2 q=float2(uv.x-.35*sin(2.66*h+age*190.)-.53*(twist-.5),uv.y-h);
        float g=exp(-.59*q.x*q.x/(width*width)-8.*q.y*q.y);
        density+=s.delta.z*1.e-9*6800.*g/(PI_W*width*width*scale*scale);
    }
    return 1.-exp(-density*(.039+1.15*pow(smoothstep(.28,.82,stripe),2.)));
}
float3 ashPortrait(float2 xy,float step,device const Burn *trace,device const float4 *map){
    int k=int(step);
    float u=fract(step);
    Burn a=trace[k],b=trace[k+1];
    float4 load=mix(a.load,b.load,u);
    float initial=a.foot.w,scale=trace[0].location.w;
    float r=mix(a.location.w,b.location.w,u)/scale;
    float depth=mix(a.surface.x,b.surface.x,u)/scale;
    float conversion=1.-load.x/(initial*(1.-ASH));
    float carbon=load.y/(initial*(1.-ASH)*YIELD_C);
    float mineral=load.z/max(1.e-12,massOf(load));
    float temp=mix(a.key.z,b.key.z,u);
    float oxidation=saturate(a.delta.y*1050.);
    float angle=.44+.14*smoothstep(65.,920.,step);
    float2 uv=(xy-float2(960.,582.))/float2(436.,-436.);
    float2 xz=float2(uv.x,-uv.y/sin(angle));
    float3 metal=tungstenField(xz,abs(xz.y));
    if(r<=0.)return metal;
    float outer=length(xz)/r;
    float light=1.-.74*exp(-1.9*max(0.,outer-1.)-1.5*max(0.,xz.y));
    float3 col=metal*light;
    float d=0.;
    float2 pos=xz;
    // March the top, fractured flanks and residual rim as a short height field.
    for(int j=0;j<16;j++){
        float h=depth*(1.25-float(j)/12.);
        pos.y=(h*cos(angle)-uv.y)/sin(angle);
        float edge=length(pos)/r;
        if(edge>1.11)continue;
        float rough=noise(pos*13.);
        float field=edge+.074*(rough-.5)+.085*(noise(pos*31.)-.5);
        float slab=(1.-smoothstep(.76,1.04,field))*(.76+.41*rough);
        if(h>depth*slab || field>=1.04)continue;
        // Refine the first visible height. A coarse slice alone leaves
        // the fracture pattern quantized into bands down the flanks.
        float lo=h,hi=h+depth/12.;
        for(int k=0;k<7;k++){
            float mid=.5*(hi+lo);
            pos.y=(mid*cos(angle)-uv.y)/sin(angle);
            float micro=noise(pos*13.);
            field=length(pos)/r+.074*(micro-.5)+.085*(noise(pos*31.)-.5);
            float top=depth*(1.-smoothstep(.76,1.04,field))*(.76+.41*micro);
            if(mid>top)hi=mid;else lo=mid;
        }
        float2 cut=splitMap(pos/r,a.key.x,map);
        if(cut.x>.5)continue;
        float3 body=coalBed(pos,conversion,carbon,mineral,temp,oxidation);
        float rim=smoothstep(.82,1.04,field);
        body+=float3(.65,.069,.002)*rim*(.56+.45*rough);
        body=mix(body,metal*.47+float3(.82,.066,.002),cut.y);
        col=mix(col,body,1.-smoothstep(1.,1.04,field));
        d=1.;
        break;
    }
    float atmosphere=smoothstep(.14,1.15,uv.y);
    float3 dark=float3(.003,.005,.011)+float3(.042,.009,.003)*cloud(uv*3.);
    dark+=float3(.21,.041,.006)*exp(-2.*abs(uv.y-.44));
    col=mix(col,dark,atmosphere*(1.-d));
    float fog=veil(uv-float2(0.,depth*.67),step,trace,scale);
    col=mix(col,float3(.37,.373,.42)*(.71+.35*cloud(uv*2.3)),fog);
    return col*(1.-.65*smoothstep(1.1,2.42,abs(uv.x)));
}
float3 twinPlate(float2 xy,float ms,device const FilmSample *trials,device const float4 *coats,
                 device const Burn *hist){
    int j=xy.x>=960.?1:0;
    FilmSample e=trials[j];
    float4 layer=coats[j];
    float stop=(e.interval.y-e.interval.x)*1000.*STEP;
    float t=clamp(ms,0.,stop);
    float r=e.shape.w;
    FilmLaw law=filmLaw(r,e.motion.x,layer.y,t*.001,layer.z);
    float a=law.stretch;
    float h=1./(a*a);
    float pad=j==0?0.:hist[64].surface.x/r;
    float y=pad+h+law.gap/r+max(0.,-ms)*.001*e.motion.x/r+max(0.,ms-stop)*.001*e.motion.w/r;
    if(j==1)y-=.14*h*smoothstep(0.,.08,ms);
    float2 uv=(xy-float2(480.+960.*float(j),745.))/float2(139.,-139.);
    float3 v=float3(0.,0.,-1.);
    float3 o=float3(uv,12.);
    float3 bg=float3(.003,.004,.011)+float3(.26,.038,.006)*exp(-abs(uv.y)*1.9);
    bg+=float3(.043,.019,.017)*cloud(uv*1.33+float2(ms*.08,.37));
    float2 p=float2(uv.x,-uv.y*12.);
    float3 col=mix(tungstenField(p*.59,abs(p.y)),bg,smoothstep(-.02,.13,uv.y));
    if(j==1){
        float edge=hist[64].location.w/r;
        float top=pad*(.93+.09*noise(float2(uv.x*12.,0.)));
        float w=smoothstep(-.12,.02,uv.y)*(1.-smoothstep(top-.015,top,uv.y));
        w*=1.-smoothstep(.79,1.,length(float2(uv.x/edge,(uv.y/pad-.5)*.68)));
        float3 c=coalBed(float2(uv.x/edge,uv.y),1.,.91,.13,hist[64].key.z,.72);
        col=mix(col,c,w);
    }
    LensDrop drop=LensDrop{float3(0.,y,0.),a,h,t*3.4,ms>=0.?.8:0.,0.,law.gap>0.?1.:0.};
    float alpha=0.;
    float3 ball=lensHit(o,v,drop,alpha);
    col=mix(col,ball,alpha);
    float2 side=float2(abs(uv.x)-a,uv.y-pad);
    float wisps=cloud(uv*float2(5.,3.)-float2(0.,ms*4.)+cloud(uv*2.7-ms)*3.);
    float steam=exp(-2.6*abs(side.x-.21*side.y)-1.39*max(0.,side.y));
    steam*=smoothstep(-.09,.2,side.y)*smoothstep(.26,.8,wisps)*smoothstep(0.,.12,ms);
    if(j==0)steam*=1.-smoothstep(stop,stop+.14,ms);
    return col+steam*float3(.33,.32,.39)*(1.-.8*alpha)*(j==0?.39:1.);
}
kernel void ashPlate(device uchar4 *output,device const uchar4 *ink,constant float *ctrl,
                     device const Burn *trace,device const FilmSample *trials,device const float4 *coats,device const float4 *map,
                     uint i [[thread_position_in_grid]]){
    if(i>=2073600)return;
    float2 xy=float2(i%1920,i/1920)+.5;
    float3 rgb=float3(.036,.04,.055);
    float frame=ctrl[3];
    if(xy.y>97. && xy.y<878.){
        float3 c=ctrl[2]<2.?ashPortrait(xy,ctrl[0],trace,map):twinPlate(xy,ctrl[1],trials,coats,trace);
        rgb=grade(c)+(seed(xy+frame*.51)-.5)*.013;
    }
    float4 txt=float4(ink[i])/255.;
    rgb=mix(rgb,txt.xyz,txt.w);
    rgb*=smoothstep(0.,8.,frame)*(1.-smoothstep(ctrl[4]-10.,ctrl[4]-1.,frame));
    output[i]=uchar4(uchar3(saturate(rgb)*255.+.5),255);
}
