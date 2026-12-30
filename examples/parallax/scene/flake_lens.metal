struct RimFrame {
    Burn burn;
    float4 damage,counts;
    FilmSample drop;
};
// Extrude the measured polygon in the rotating material frame. Only
// thickness variation and the rough finish are reconstructed optically.
float chipSdf(float3 p,float aspect,float reach,device const float *tile){
    float2 x=p.xz;
    float d=outline(x,reach,tile);
    float top=aspect*(.81+.22*noise(x*4.1)+.14*noise(x*11.5));
    float bend=min(.082,aspect*.31)*sin(2.3*x.x+.48*x.y);
    return bevel(d,abs(p.y-bend)-top,min(.029,aspect*.25));
}
// Carry a material tangent with the recorded spin, including when the
// face passes through edge-on. Rechoosing a world up vector would snap.
float3 spunU(float3 n,float3 n0,float3 u0,float3 hinge){
    float c=dot(n0,n),s=dot(hinge,cross(n0,n));
    float3 dir=c*u0+s*cross(hinge,u0)+(1.-c)*dot(hinge,u0)*hinge;
    return normalize(dir-n*dot(dir,n));
}
float3 chipShade(float3 o,float3 v,float3 centre,float r,float aspect,float3 normal,float3 u,
                 float temp,float ash,thread float &nearest,float3 prior,float reach,device const float *tile,
                 float4 material,device const float4 *map){
    float3 p=(o-centre)/r;
    float t=-dot(p,v);
    float d2=dot(p+t*v,p+t*v);
    float bound=reach*reach+1.8*aspect*aspect;
    if(d2>bound || t<0.)return prior;
    float3 w=cross(normal,u);
    float3x3 axes=float3x3(u,normal,w);
    float3 view=v*axes;
    float3 origin=p*axes;
    float a=t-sqrt(bound-d2);
    float3 h;
    for(int k=0;k<64;k++){
        h=origin+a*view;
        float d=chipSdf(h,aspect,reach,tile);
        if(d<.002){
            if(a*r>nearest)return prior;
            nearest=a*r;
            float2 e=float2(.006,0.);
            float3 n=normalize(float3(chipSdf(h+e.xyy,aspect,reach,tile)-chipSdf(h-e.xyy,aspect,reach,tile),
                                      chipSdf(h+e.yxy,aspect,reach,tile)-chipSdf(h-e.yxy,aspect,reach,tile),
                                      chipSdf(h+e.yyx,aspect,reach,tile)-chipSdf(h-e.yyx,aspect,reach,tile)));
            float2 uv=h.xz+.44*h.y;
            if(abs(n.y)<.58)uv=float2(h.x+h.z,h.y*1.32);
            float pore=cloud(uv*36.);
            n=normalize(axes*n+.32*(pore-.49));
            // Broken internal interfaces can remain within a connected
            // piece. Trace those same bonds as the piece rotates and cools.
            float2 chart=material.xy+h.xz*sqrt(material.z);
            float seam=splitMap(chart,1.e5,map).y*smoothstep(.31,.62,abs(n.y));
            float3 c=coalBed(uv,1.,1.-ash,ash,temp,.5);
            float rim=pow(1.-abs(dot(n,v)),2.);
            c*=1.12+1.34*saturate(dot(n,normalize(float3(-1.,1.,.6))));
            c+=float3(.074,.081,.096)*pore*(.21+noise(uv*88.));
            c*=1.-.79*seam;
            c+=float3(.58,.17,.042)*rim*(.13+pore)+.024*furnace(reflect(v,n))*pore;
            c+=float3(1.7,.136,.004)*smoothstep(410.,960.,temp)*seam;
            return c;
        }
        a+=d*.68;
        if(a>t+sqrt(bound))break;
    }
    return prior;
}
float3 benchView(float2 xy,float tick,bool pass,bool wide,device const RimFrame *rows,device const Flake *detached,
                 device const float4 *map,device const Contour *shapes,device const float *atlas){
    float index=tick-rows[0].burn.key.x;
    int i=int(index);
    float s=fract(index);
    device const RimFrame &a=rows[i],&b=rows[i+1];
    Burn h=a.burn;
    float r0=rows[0].burn.location.w;
    float r=mix(h.location.w,b.burn.location.w,s)/r0;
    float depth=mix(h.surface.x,b.burn.surface.x,s)/r0;
    float T=mix(h.key.z,b.burn.key.z,s);
    float3 origin=mix(h.location.xyz,b.burn.location.xyz,s);
    float3 poseNow=pose(tick/180.);
    float3 n=toolNormal(h.foot.xyz);
    float3 u=normalize(cross(n,abs(n.z)<.9?float3(0,0,1):float3(1,0,0)));
    float3x3 basis=float3x3(rotateOut(u,poseNow),rotateOut(n,poseNow),rotateOut(cross(n,u),poseNow));
    float ang=wide?1.24:pass?.39:.99-.28*smoothstep(14.,66.,index);
    float2 uv=(xy-float2(960.,pass?634.:540.))/float2(1.,-1.)/(wide?286.:pass?198.:356.);
    float3 v=float3(0.,-sin(ang),-cos(ang));
    float3 eye=float3(uv.x,uv.y*cos(ang),-uv.y*sin(ang))-v*9.;
    float t=-eye.y/v.y;
    float2 xz=(eye+t*v).xz;
    float3 c=tungstenField(xz,abs(xz.y));
    c*=1.-.7*exp(-2.2*max(0.,length(xz)/max(r,1.e-7)-1.));
    c=mix(c,float3(.005,.006,.016)+float3(.093,.015,.004)*cloud(uv*2.),smoothstep(1.5,4.3,-xz.y));
    float nearest=t;
    float conversion=saturate(1.-h.load.x/(.955*h.foot.w));
    float ash=h.load.z/max(1.e-12,massOf(h.load));
    float carbon=h.load.y/max(1.e-12,massOf(h.load));
    // Look down through opened channels to the hot substrate.
    if(r>0. && abs(uv.x)<1.12 && abs(uv.y)<1.25){
        for(int j=0;j<=28;j++){
            float ray=t+depth*(1.27-float(j)*.045)/v.y;
            float3 p=eye+v*ray;
            float2 local=p.xz/r;
            float grit=noise(local*14.);
            float radial=length(local)+.074*(grit-.5);
            if(radial>1.)continue;
            float cap=depth*(.82+.28*grit)*(1.-smoothstep(.86,1.05,radial));
            if(p.y>cap||splitMap(local,tick,map).x>.5)continue;
            // Resolve the actual top intersection before reading the
            // narrow seams. A coarse depth step can skip a whole bond.
            float lo=ray+depth*.045/v.y;
            for(int k=0;k<6;k++){
                float mid=.5*(lo+ray);
                float3 spot=eye+mid*v;
                float2 disk=spot.xz/r;
                float grain=noise(disk*14.);
                float edge=length(disk)+.074*(grain-.5);
                float roof=depth*(.82+.28*grain)*(1.-smoothstep(.86,1.05,edge));
                if(spot.y>roof||splitMap(disk,tick,map).x>.5)lo=mid;
                else ray=mid;
            }
            local=(eye+ray*v).xz/r;
            float2 cut=splitMap(local,tick,map);
            float3 base=coalBed(local,conversion,carbon,ash,T,.48);
            float glow=saturate(1.55*cut.y+.22*smoothstep(.92,1.,radial));
            c=base*(.68+grit)+glow*float3(4.7,.72,.035)*(.34+.89*grit);
            nearest=ray;
            break;
        }
    }
    if(pass){
        float3 delta=(mix(a.drop.patch.xyz,b.drop.patch.xyz,s)-origin)*basis*SCALE/r0;
        float rad=mix(a.drop.shape.x,b.drop.shape.x,s)/r0;
        float stretch=mix(a.drop.shape.y,b.drop.shape.y,s);
        float gap=mix(a.drop.shape.z,b.drop.shape.z,s)/r0;
        delta.y=rad/(stretch*stretch)+gap;
        LensDrop ball=LensDrop{delta,rad*stretch,rad/(stretch*stretch),index*.032,.53,0.,1.};
        float mask=0.;
        float3 rgb=lensHit(eye,v,ball,mask);
        c*=1.-.63*exp(-dot(xz-delta.xz,xz-delta.xz)/(rad*rad));
        if(mask>0.){
            nearest=min(nearest,dot(delta-eye,v)-rad*sqrt(mask));
            c=mix(c,rgb,mask);
        }
        float steam=cloud(uv*4.+float2(.08,-.2)*index);
        c+=float3(.44,.4,.39)*smoothstep(.43,.8,steam)*exp(-1.5*abs(uv.x-delta.x)-3.*abs(uv.y-.06));
    }
    for(int j=0;j<int(a.counts.y);j++){
        Flake f=detached[int(a.counts.z)+j],g=detached[int(b.counts.z)+j];
        float3 point=(mix(f.pos.xyz,g.pos.xyz,s)-origin)*basis*SCALE/r0;
        float reach=shapes[j].span.z;
        if(distance(point,eye+v*dot(point-eye,v))>(reach*f.pos.w+f.drift.w)/r0)continue;
        float3 face=normalize(mix(f.axis.xyz,g.axis.xyz,s));
        float3 axis=face*basis;
        float3 hinge=float3(cos(f.impulse.w),0.,sin(f.impulse.w));
        float3 tangent=spunU(face,basis[1],basis[0],hinge)*basis;
        c=chipShade(eye,v,point,f.pos.w/r0,.5*f.drift.w/f.pos.w,axis,tangent,coatTemp(f.load),
                    f.load.z/massOf(f.load),nearest,c,reach,atlas+j*TILE_CHAR*TILE_CHAR,shapes[j].info,map);
    }
    return c*(1.-.59*smoothstep(pass?2.6:1.23,pass?5.1:2.8,abs(uv.x)));
}

float3 rubyPool(float2 q,float phase,float elapsed,float r,float speed,float3 eyeRay,thread float &height){
    float k=.57;
    float freq=sqrt(GRAV*k/r+SIGMA*pow(k/r,3.)/RHO);
    float group=(GRAV+3.*SIGMA*pow(k/r,2.)/RHO)/(2.*freq*r);
    float t=max(0.,elapsed);
    float radius=length(q);
    float w=radius-group*t;
    float decay=exp(-2.*.00345/RHO*pow(k/r,2.)*t);
    float response=smoothstep(0.,.000058,t)*min(1.,speed*4.)*decay;
    float ring=response*exp(-.14*w*w)*rsqrt(1.+k*radius);
    float grad=-ring*(k*sin(k*radius-freq*t)+.28*w*cos(k*radius-freq*t));
    height=ring*cos(k*radius-freq*t);
    float detail=cloud(q*.67+float2(.14,phase*.07));
    float2 slope=q/max(radius,.001)*grad+.08*float2(detail-.4,cloud(q*.42+.04*phase)-.5);
    float meniscus=exp(-5.*abs(radius-1.))*smoothstep(-.00015,.00014,elapsed);
    slope+=.26*meniscus*q/max(radius,.001);
    float3 n=normalize(float3(-slope.x,1.,-slope.y));
    float3 ref=reflect(eyeRay,n);
    float light=pow(.5+.5*cos(64.*ref.y+4.*ref.x),9.);
    float3 c=float3(.275,.0024,.004)*(.4+.95*detail);
    c+=float3(.99,.127,.077)*light*(.35+.51*detail);
    c+=.21*furnace(ref)+float3(.6,.28,.19)*meniscus;
    return c;
}
float3 arrivalView(float2 xy,float tick,float frame,int shot,device const Flake *rows,int last,float reach,device const float *tile,float4 material,device const float4 *map){
    Flake base=rows[0],end=rows[last];
    float r=base.pos.w;
    float index=tick-base.key.x;
    int i=int(index);
    float s=fract(index);
    Flake f=rows[i],g=rows[i+1];
    float dt=(tick-end.energy.w)*STEP;
    float3 v=float3(0.,0.,-1.);
    float3 axis=normalize(mix(f.axis.xyz,g.axis.xyz,s));
    float temp=mix(coatTemp(f.load),coatTemp(g.load),s);
    float aspect=.5*base.drift.w/r;
    float framing=max(1.,max(reach,aspect)*.61);
    float ash=base.load.z/massOf(base.load);
    float2 uv=(xy-float2(960.,509.))/float2(1.,-1.);
    float nearest=50.;
    float3 hinge=float3(cos(base.impulse.w),0.,sin(base.impulse.w));
    float3 u0=tangentU(base.axis.xyz);
    if(shot==2){
        float h=mix(f.pos.y,g.pos.y,s)*SCALE;
        float height=h*1000.;
        float t=index*STEP;
        float2 q=uv/185.*framing;
        float3 eye=float3(q,8.);
        float3 c=float3(.007,.008,.018)+float3(.20,.036,.008)*exp(-.39*abs(q.y-1.9+height*.03));
        float2 field=q+float2(0.,height*.32);
        // Defocused vertical glow of the receding brand and low, broad
        // reflected highlights coming up behind the falling piece.
        float sweep=(height-39.)*.041;
        float beam=abs(q.x+2.85+.47*q.y-.31*sweep);
        c+=float3(.72,.138,.021)*exp(-2.*beam*beam)*smoothstep(5.,83.,height);
        float lower=exp(-.17*max(0.,height));
        float gloss=.7+.3*sin(q.x*1.3+q.y*3.3+cloud(q)*4.);
        c+=float3(.72,.051,.022)*lower*gloss*exp(-.53*abs(q.y+1.31));
        c+=float3(.17,.025,.004)*cloud(field*.63+float2(.22*t,0.));
        c+=float3(.26,.075,.021)*pow(saturate(cloud(field*.32+.47*t)),4.);
        float3 pos=float3(1.4*clamp((mix(f.pos.x,g.pos.x,s)-base.pos.x)*15.,-1.,1.),.018*(height-38.),0.);
        c=chipShade(eye,v,pos,1.,aspect,axis,spunU(axis,base.axis.xyz,u0,hinge),temp,ash,nearest,c,reach,tile,material,map);
        return c*(1.-.76*smoothstep(1.5,5.6,length(q)));
    }
    // Local tangent plane follows the measured bath normal. Reconstruct
    // within the split step so the first wet frame agrees with the sound.
    int landing=int(ceil(end.energy.w-base.key.x));
    Flake hit=rows[landing],before=rows[landing-1];
    float3 n=hit.axis.xyz;
    float3 u=normalize(cross(n,abs(n.z)<.94?float3(0,0,1):float3(1,0,0)));
    float3x3 basis=float3x3(u,n,cross(u,n));
    float ang=.35;
    v=float3(0.,-sin(ang),-cos(ang));
    float2 q=(uv-float2(0.,-141.))/136.*framing;
    float3 eye=float3(q.x,q.y*cos(ang),-q.y*sin(ang))-v*14.;
    float3 pos=mix(f.pos.xyz,g.pos.xyz,s);
    if(i==landing-1)pos=mix(f.pos.xyz,g.pos.xyz,saturate(s/(end.energy.w-f.key.x)));
    pos=(pos-hit.pos.xyz)*basis*SCALE/r;
    axis=normalize(before.axis.xyz*basis);
    if(axis.y<0.)axis=-axis;
    float settle=smoothstep(-.00004,.00046,dt);
    axis=normalize(mix(axis,float3(0.,1.,0.),settle));
    float extent=aspect*axis.y+.83*sqrt(max(0.,1.-axis.y*axis.y));
    pos.y=mix(max(0.,pos.y)+extent,aspect*.22,settle);
    float t=-eye.y/v.y;
    float2 bed=(eye+t*v).xz;
    float h=0.;
    float3 c=rubyPool(bed,dt*1750.,dt,r,hit.impulse.y,v,h);
    c*=1.-.82*exp(-.55*dot(bed-pos.xz,bed-pos.xz));
    c=mix(c,float3(.054,.001,.006)+float3(.21,.007,.003)*cloud(q*.7),smoothstep(3.,8.,-bed.y));
    nearest=t+h/v.y;
    pos.y+=h*.31;
    float3 dir=spunU(before.axis.xyz,base.axis.xyz,u0,hinge)*basis;
    float3 tangent=normalize(dir-axis*dot(dir,axis));
    c=chipShade(eye,v,pos,1.,aspect,axis,tangent,temp,ash,nearest,c,reach,tile,material,map);
    float hot=saturate((hit.impulse.z-100.)/430.);
    if(hot>0. && dt>0.){
        float2 drift=q*float2(1.6,1.05)-float2(0.,dt*1520.);
        float curl=cloud(drift+1.57*cloud(drift*1.4));
        float fog=hot*smoothstep(0.,.0002,dt)*smoothstep(-.25,.31,q.y)*exp(-.47*abs(q.x)-dt*630.);
        c+=float3(.62,.59,.65)*fog*smoothstep(.18,.79,curl);
    }
    return c;
}
kernel void peelPlate(device uchar4 *output,device const uchar4 *ink,constant float *ctrl,
                     device const RimFrame *rim,device const Flake *track,device const Flake *detached,
                     device const float4 *map,device const Contour *shapes,device const float *atlas,uint i [[thread_position_in_grid]]){
    if(i>=2073600)return;
    float2 xy=float2(i%1920,i/1920)+.5;
    float3 rgb=float3(.036,.04,.055);
    float frame=ctrl[1];
    int shot=int(ctrl[2]);
    if(xy.y>97. && xy.y<878.){
        int id=int(ctrl[5]);
        int base=int(ctrl[6]);
        int offset=int(rim[base].counts.w);
        float3 c=(shot<2||shot==4)?benchView(xy,ctrl[0],shot==1,shot==4,rim+base,detached,map,
                                             shapes+offset,atlas+offset*TILE_CHAR*TILE_CHAR):
                         arrivalView(xy,ctrl[0],frame,shot,track,int(ctrl[3]),shapes[id].span.z,
                                     atlas+id*TILE_CHAR*TILE_CHAR,shapes[id].info,map);
        float scrim=(1.-smoothstep(175.,305.,xy.y))*smoothstep(.22,.63,abs(xy.x-960.)/960.);
        c*=mix(1.,.021,scrim);
        rgb=grade(c)+(seed(xy+frame*.51)-.5)*.012;
    }
    float4 txt=float4(ink[i])/255.;
    rgb=mix(rgb,txt.xyz,txt.w);
    rgb*=smoothstep(0.,7.,frame)*(1.-smoothstep(169.,179.,frame));
    output[i]=uchar4(uchar3(saturate(rgb)*255.+.5),255);
}
