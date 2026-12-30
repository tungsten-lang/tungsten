// Macro reconstruction in the centre-of-mass frame. Positions use mm,
// velocities mm/ms. Preserve the measured impact plane and product
// velocities. A neck and damped surface modes interpolate unresolved shapes.
struct MicroLens {
    float3 right,up,eye;
};
struct Form {
    float3 p;
    float r;
    float3 axis;
    float stretch;
};
struct Plate {
    Form a,b,bead;
    float bridge,join;
    int number;
};
float3 oriented(MicroLens m,float3 p){
    return float3(dot(m.right,p),dot(m.up,p),dot(m.eye,p));
}
float3 read3(constant float *e,int k){return float3(e[k],e[k+1],e[k+2]);}
float surfaceTime(float mm){return sqrt(1060.*.001*mm*mm*mm/.05589);}
float vibration(float r,float t,float amplitude,float phase){
    float relax=1060.*r*r/(5000.*.0036);
    return 1.+amplitude*exp(-t/relax)*cos(2.828427*t/surfaceTime(r)+phase);
}
Form stateAt(constant float *e,int i,MicroLens lens,float3 com,float dt){
    int k=32+40*i;
    bool arriving=i<2;
    float3 x=read3(e,k+(arriving?12:4));
    float3 velocity=read3(e,k+(arriving?16:8));
    float3 p=60.*(x-read3(e,8))+(velocity-com)*dt;
    return Form{oriented(lens,p),1000.*e[k+23],float3(1,0,0),1.};
}
Plate reconstructContact(constant float *e,float t){
    float3 va=read3(e,24),vb=read3(e,28);
    float3 centre=mix(va,vb,e[31]/(e[27]+e[31]));
    float3 line=read3(e,12),flight=normalize(va-vb);
    float3 plane=normalize(cross(flight,line));
    float3 vertical=cross(plane,flight);
    float tilt=e[1]==3.?-.44:.12;
    float orbit=.12+.14*sin(.026*e[233]);
    float3 right=cos(tilt)*flight-sin(tilt)*vertical;
    float3 up=cross(plane,right);
    MicroLens lens={right,up*cos(orbit)-plane*sin(orbit),plane*cos(orbit)+up*sin(orbit)};
    float3 normal=oriented(lens,line);
    Form a=stateAt(e,0,lens,centre,min(t,0.));
    Form b=stateAt(e,1,lens,centre,min(t,0.));
    Plate s={a,b,a,0.,0.,2};
    if(t<0.)return s;
    float r=e[22]*1000.;
    float age=t/surfaceTime(r);
    Form left=stateAt(e,2,lens,centre,t);
    if(e[1]==1.){
        // Surface tension retracts a narrowing pair of lobes into the
        // combined volume. The principal axis tumbles with the incident slip.
        float q=smoothstep(0.,1.03,age);
        float angle=-age*e[15]*.7;
        normal.xy=turn(normal.xy,angle);
        float stretch=vibration(r,t,.31,0.);
        float3 shift=normal*(a.r+b.r)*(1.-q);
        float w=e[31]/(e[27]+e[31]);
        float blend=.0001+.106*sqrt(q)*(1.-q);
        float neck=smoothstep(.0,.21,age);
        s.a=Form{left.p-shift*w,mix(a.r,r,q),normal,mix(1.,stretch,q)};
        s.b=Form{left.p+shift*(1.-w),mix(b.r,r,q),normal,mix(1.,stretch,q)};
        s.join=blend+.075*neck*(1.-q);
        if(q>=1.)s.number=1;
    }else{
        Form rightDrop=stateAt(e,3,lens,centre,t);
        if(e[1]==2.){
            // Flatten along the line of centres, then spring back.
            float q=smoothstep(0.,.25,age);
            left.axis=rightDrop.axis=normal;
            left.stretch=vibration(left.r,t,-.20*q,-.45);
            rightDrop.stretch=vibration(rightDrop.r,t,-.20*q,-.45);
            s.a=left;s.b=rightDrop;
        }else{
            // Temporarily join the stretched lobes. Their centres reach
            // the measured outgoing tracks as the ligament pinches off.
            float q=smoothstep(0.,.82,age);
            float3 axis=normalize(rightDrop.p-left.p);
            s.a=Form{mix(a.p,left.p,q),mix(a.r,left.r,q),axis,vibration(left.r,t,-.23*q,.75)};
            s.b=Form{mix(b.p,rightDrop.p,q),mix(b.r,rightDrop.r,q),axis,vibration(rightDrop.r,t,-.23*q,.75)};
            s.bead=stateAt(e,4,lens,centre,t);
            axis=normalize(s.b.p-s.a.p);
            s.a.axis=axis;s.b.axis=axis;
            s.bead.p=s.a.p+axis*dot(s.bead.p-s.a.p,axis);
            s.bead.r*=smoothstep(.07,.61,age);
            s.bead.axis=axis;
            s.bead.stretch=1.+.43*q*exp(-1.62*age);
            s.number=3;
            s.bridge=.127*sqrt(smoothstep(0.,.23,age))*sqrt(1.-smoothstep(.20,1.12,age));
            s.join=.056*smoothstep(0.,.23,age)*(1.-smoothstep(.55,1.22,age));
        }
    }
    return s;
}
float ellipsoid(float3 p,Form f){
    float3 d=p-f.p;
    float lateral=sqrt(f.stretch);
    float3 q=d*lateral+f.axis*dot(d,f.axis)*(1./f.stretch-lateral);
    return (length(q)-f.r)*min(f.stretch,1./lateral);
}
float unite(float a,float b,float k){
    if(k<.00001)return min(a,b);
    float h=max(0.,k-abs(a-b));
    return min(a,b)-h*h*.25/k;
}
float fluidDistance(float3 p,thread const Plate &s){
    float a=ellipsoid(p,s.a);
    if(s.number==1)return a;
    float d=unite(a,ellipsoid(p,s.b),s.join);
    if(s.number==3){
        float3 axis=s.b.p-s.a.p;
        float along=saturate(dot(p-s.a.p,axis)/dot(axis,axis));
        float filament=distance(p,s.a.p+along*axis)-s.bridge;
        if(s.bridge>.00015)d=unite(d,filament,s.join);
        if(s.bead.r>.0001)d=unite(d,ellipsoid(p,s.bead),s.join);
    }
    return d;
}
// The connected shapes are surfaces of revolution. Integrate perpendicular
// discs to recover the volume and first moment of the smooth union. The
// transient neck draws from the lobes instead of adding visible liquid.
float4 integrateShape(thread const Plate &s,int sections){
    float3 axis=normalize(s.b.p-s.a.p);
    float3 radial=normalize(cross(axis,float3(0.,0.,1.)));
    float lo=-2.*s.a.r,hi=length(s.b.p-s.a.p)+2.*s.b.r;
    float step=(hi-lo)/float(sections);
    float sum=0.,moment=0.;
    for(int j=0;j<sections;j++){
        float x=lo+(float(j)+.5)*step;
        float3 p=s.a.p+x*axis;
        if(fluidDistance(p,s)>=0.)continue;
        float inside=0.,outside=.66;
        for(int k=0;k<14;k++){
            float mid=.5*(inside+outside);
            if(fluidDistance(p+radial*mid,s)<0.)inside=mid;else outside=mid;
        }
        float r=.5*(inside+outside);
        sum+=r*r;moment+=x*r*r;
    }
    return float4(s.a.p+axis*(moment/sum),sum*step);
}
Form corrected(Form f,float4 balance){
    f.p=(f.p-balance.xyz)*balance.w;
    f.r*=balance.w;
    return f;
}
void conserve(thread Plate &s,float4 balance){
    s.a=corrected(s.a,balance);s.b=corrected(s.b,balance);s.bead=corrected(s.bead,balance);
    s.bridge*=balance.w;s.join*=balance.w;
}
kernel void balanceMacro(constant float *e,device float4 *adjust,uint i [[thread_position_in_grid]]){
    if(i>0)return;
    adjust[0]=float4(0.,0.,0.,1.);
    adjust[1]=0.;
    if(e[232]<=0. || e[1]==2.)return;
    Plate s=reconstructContact(e,e[232]);
    if(s.number==1 || (s.bridge==0. && s.join==0.))return;
    float r=1000.*e[22];
    float target=4.*r*r*r/3.;
    float4 integral=integrateShape(s,384);
    float4 balance=float4(integral.xyz,pow(target/integral.w,1./3.));
    adjust[0]=balance;
    conserve(s,balance);
    float4 check=integrateShape(s,769);
    adjust[1]=float4(check.xyz,abs(check.w/target-1.));
}
float extent(Form f){
    return max((abs(f.p.x)+f.r)*.36,abs(f.p.y)+1.08*f.r);
}
float3 softboxes(float3 ray){
    float3 key=normalize(float3(-.55,.77,.37));
    float3 amber=normalize(float3(.67,.44,-.56));
    float3 studio=float3(3.4,3.8,4.5)*pow(saturate(dot(ray,key)),31.);
    studio+=float3(4.8,1.48,.29)*pow(saturate(dot(ray,amber)),17.);
    float strip=abs(ray.y+.22*ray.x-.66);
    studio+=float3(1.65,1.53,1.25)*exp(-42.*strip)*smoothstep(-.8,-.1,-ray.x);
    studio+=float3(.35,.57,.88)*exp(-52.*abs(ray.x-.84))*smoothstep(-.9,.45,ray.y);
    studio+=float3(2.25,.41,.07)*exp(-18.*abs(ray.y+.82))*smoothstep(-.52,.52,ray.x);
    return studio;
}
float3 macroLight(float3 p,thread const Plate &s,float3 view){
    float2 h=float2(.00043,0.);
    float3 n=normalize(float3(fluidDistance(p+h.xyy,s)-fluidDistance(p-h.xyy,s),
                              fluidDistance(p+h.yxy,s)-fluidDistance(p-h.yxy,s),
                              fluidDistance(p+h.yyx,s)-fluidDistance(p-h.yyx,s)));
    float3 refl=reflect(view,n);
    float grazing=1.-saturate(-dot(n,view));
    float3 body=float3(.164,.0026,.0048)*(.28+.73*saturate(.46-n.y+.25*n.x));
    body+=float3(.66,.023,.002)*pow(saturate(.12-n.y),4.);
    body+=float3(.24,.008,.002)*pow(grazing,.8);
    float3 lit=softboxes(refl);
    // Trace a second reflected ray to resolve the opposing drop in the film.
    float3 pos=p+.002*n;
    for(int k=0;k<28;k++){
        float d=fluidDistance(pos,s);
        if(d<.0004){lit=float3(.11,.002,.004)+.14*lit;break;}
        if(d>1.2)break;
        pos+=d*refl;
    }
    return body+lit*(.86+grazing)+pow(grazing,3.)*float3(1.3,.71,.44);
}
float3 backdrop(float2 uv,float time){
    float glow=exp(-3.1*dot(uv,uv));
    float3 c=float3(.003,.003,.006)+float3(.067,.0045,.003)*glow;
    c+=float3(.068,.011,.002)*exp(-4.5*length(uv-float2(.55,.12)));
    c+=float3(.007,.014,.026)*exp(-5.1*length(uv-float2(-.51,.22)));
    for(int i=0;i<3;i++){
        float scale=4.+float(i)*3.;
        float2 x=uv*scale+float2(9.7*i,time*(.001+.0003*i));
        float2 block=floor(x);
        float2 d=fract(x)-.15-.7*float2(seed(block),seed(block+5.4));
        float rad=length(d);
        float bulb=smoothstep(.72,1.,seed(block+1.1))*(1.-smoothstep(.015,.19,rad));
        c+=bulb*float3(.026,.005,.002);
    }
    return c;
}
kernel void microscope(device uchar4 *film,device const uchar4 *ink,constant float *e,device const float4 *adjust,uint i [[thread_position_in_grid]]){
    if(i>=2073600)return;
    float2 xy=float2(i%1920,i/1920)+.5;
    float3 c=float3(.036,.04,.055);
    float frame=e[233];
    if(xy.y>97. && xy.y<878.){
        float2 uv=(xy-float2(960.,501.))/float2(1080.,-1080.);
        Plate s=reconstructContact(e,e[232]);
        conserve(s,adjust[0]);
        float halfSize=max(.36,extent(s.a));
        if(s.number>1)halfSize=max(halfSize,extent(s.b));
        float3 p=float3(uv*(halfSize*3.82),.85);
        float3 view=float3(0.,0.,-1.);
        float3 hdr=backdrop(uv,frame);
        for(int j=0;j<72;j++){
            float d=fluidDistance(p,s);
            if(d<.00017){
                hdr=macroLight(p,s,view);
                break;
            }
            p+=view*d*.92;
            if(p.z<-.65)break;
        }
        c=grade(hdr)+(seed(xy+frame*.371)-.5)*.014;
    }
    float4 txt=float4(ink[i])/255.;
    c=mix(c,txt.xyz,txt.w);
    c*=smoothstep(0.,10.,frame)*(1.-smoothstep(163.,179.,frame));
    film[i]=uchar4(uchar3(saturate(c)*255.+.5),255);
}
