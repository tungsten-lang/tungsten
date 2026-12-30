// Each flight gets a unique slot, including all branches of a splash.
// Its visible body can become entrained air after impact. That air never
// enters the vapor ledger. Positions use world units, all dynamics SI.
constant uint LANES=MAX_EVENTS;
struct Flight {
    float4 id;       // nucleation site, birth tick, generation, departure tick
    float4 from;     // initial center, mass in 0.1 ng units
    float4 velocity; // initial velocity, sensible heat nJ
    float4 contact;  // point on moving surface, arrival tick (negative for a non-bath transfer)
    float4 normal;   // outward normal, inward normal speed relative to bath
    float4 current;  // liquid velocity at arrival, drop radius
    float4 response; // entrained air radius, pinch tick, Weber, Ohnesorge
    float4 vent;     // position and tick when air escapes again
    float4 tree;     // parent slot (-1 for jet), sibling index, children, stable phase seed
    float4 work;     // available, new surface, motion + lift (J), rim bead count
};
kernel void clearFlights(device Flight *records,device Pocket *gas,device uint *counts,
                         uint i [[thread_position_in_grid]]){
    if(i<19)counts[i]=0;
    if(i<LANES){records[i]=Flight{};gas[NW*NB+i]=Pocket{};gas[NW*NB+LANES+i]=Pocket{};}
}
kernel void clearTrade(device int2 *trade,device uint *counts,device int *debit,device int *cover,uint i [[thread_position_in_grid]]){
    if(i<NC)trade[i]=0;
    if(i<NW)debit[i]=0;
    if(i<MAX_EVENTS)cover[i]=0;
    // Freeze the reader frontier before any thread appends this step.
    if(i==0){counts[7]=counts[6];counts[13]=counts[12];counts[15]=counts[10];}
}
void tradeLiquid(device atomic_int *trade,int cell,int mass,int heat){
    addBin(trade,cell*2,mass);
    addBin(trade,cell*2+1,heat);
}
// Use deposited liquid only. The immersed solid carries a negative flag
// and must not be mistaken for blood. Ignore the portion inside the tool.
float wetFraction(device const float4 *grid,float3 p){
    float3 x=p/CELL+CENTRE-.5;
    if(x.y<1.)return 1.;
    if(any(x<0.)||any(x>=float3(NX-1,NY-1,NZ-1)))return 0.;
    int j=cellIndex(int3(x));
    float sum=0.,valid=0.;
    float3 f=fract(x);
    for(int k=0;k<8;k++){
        float a=grid[j+corner(k)].w;
        float w=a<0.?0.:weight(k,f);
        valid+=w;
        sum+=w*min(a,1.);
    }
    return sum/max(.2,valid);
}
float3 outward(device const float4 *grid,float3 p){
    float3 d;
    for(int k=0;k<3;k++){
        float3 h=0.;h[k]=.54*CELL;
        d[k]=wetFraction(grid,p-h)-wetFraction(grid,p+h);
    }
    float len=length(d);
    return len>.025?d/len:float3(0.,1.,0.);
}
// Mass transfer uses actual populated marker bins after advection, not
// the interpolated fill estimate from the start of the step.
int wetCell(device const int4 *bins,float3 p){
    float3 x=clamp(p/CELL+CENTRE,float3(2.),float3(NX-2.01,NY-2.01,NZ-2.01));
    int j=cellIndex(int3(x)),out=-1;
    float best=100.;
    for(int a=-1;a<=1;a++)for(int b=-1;b<=1;b++)for(int c=-1;c<=1;c++){
        int q=j+a+b*NX+c*ZS;
        if(bins[q].x<2||bins[q].w<6144)continue;
        float3 delta=float3(a,b,c)+.5-fract(x);
        float dist=dot(delta,delta);
        if(dist<best){out=q;best=dist;}
    }
    return out;
}
float3 bathVelocity(device const float4 *pic,float3 p){
    float4 u=gatherFlow(pic,p/CELL+CENTRE);
    return u.xyz/max(.16,u.w);
}
void parcelKick(device atomic_int *push,int cell,int mass,float3 relative){
    // Convert momentum to a cell-average velocity increment.
    float frac=float(mass)*1.e-13/(RHO*DX*DX*DX);
    int3 kick=int3(round(relative*(frac*1.e6)));
    for(int k=0;k<3;k++)addBin(push,4*cell+k,kick[k]);
}
void placeDrop(device Pocket &d,Flight life){
    d.centre=float4(life.from.xyz,-life.current.w/SCALE);
    d.speed=float4(life.velocity.xyz,-2.);
}
bool eject(BubbleEvent e,float tick,device const float4 *grid,device const float4 *pic,
           device const int4 *bins,device Flight *records,device Pocket *gas,device atomic_int *counts,
           device atomic_int *trade,device atomic_int *push){
    float r=e.centre.w;
    float we=RHO*e.jet.w*e.jet.w*r/SIGMA;
    if(we<=3. || e.jet.y<=.45)return false;
    float delay=e.vent.w+1.84*capTime(r);
    if(tick!=e.ticks.w+ceil(delay/STEP))return false;
    float3 n=e.jet.xyz,base=e.centre.xyz+(e.flow.xyz*delay+.38*r*n)/SCALE;
    // A breaking wave or receding die can carry the launch point away
    // from the liquid. Require a donor under a real interface.
    int cell=wetCell(bins,base-.45*CELL*n);
    if(cell<0)return false;
    float3 start=base+n*(.87*r/SCALE);
    if(wetFraction(grid,start)>.38 || iron(localTool(start,pose(tick/180.)))<.145*r/SCALE)return false;
    // Thin gas gaps alongside the die are not open air. Require a clear
    // outward path beyond the cap, or keep the jet submerged.
    for(int k=1;k<=5;k++){
        float3 test=start+float(k)*CELL*n;
        if(wetFraction(grid,test)>.46 || iron(localTool(test,pose(tick/180.)))<0.)return false;
    }
    float radius=.145*r;
    int mass=int(round(volumeAt(radius)*RHO*1.e13));
    int heat=int(round(float(mass)*1.e-4*CB*(liquidTemperature(bins[cell])-START)));
    float3 u=bathVelocity(pic,base-.45*CELL*n);
    float3 v=u+e.jet.w*n;
    int slot=atomic_fetch_add_explicit(counts+6,1,memory_order_relaxed);
    if(slot>=int(LANES))return false;
    device Flight &f=records[slot];
    f.tree=float4(-1.,0.,0.,floor(siteSample(uint(e.source.z),uint(e.ticks.x))*8388608.));
    f.id=float4(e.source.z,e.ticks.x,0.,tick);
    f.from=float4(start,float(mass));
    f.velocity=float4(v,float(heat));
    f.current.w=radius;
    tradeLiquid(trade,cell,-mass,-heat);
    parcelKick(push,cell,mass,u-v);
    placeDrop(gas[NW*NB+slot],f);
    return true;
}
// Particle drag for a sphere in air. Semi-implicit damping keeps the
// much smaller daughter drops stable.
void freeStep(thread float3 &p,thread float3 &v,float r,float dt){
    float re=2.*r*1.19*length(v)/1.83e-5;
    float drag=4.5*1.83e-5*(1.+.15*pow(re,.687))/(RHO*r*r);
    float3 next=(v-float3(0.,GRAV*dt,0.))/(1.+dt*drag);
    p+=(v+next)*(.5*dt/SCALE);
    v=next;
}
// An attached drop is stored in the die frame. clock holds the contact
// tick, incidence speed, remaining mass and heat. source holds the patch
// and nonvolatile residue. The trace drives sound and the close-up.
void evolveFilm(device Flight *records,uint i,device Pocket *gas,device atomic_int *counts,
                device const float4 *solid,device atomic_int *debit,device Puff *mist,
                device FilmSample *trace,float initial,float tick,device Deposit *patches,
                device atomic_int *cover,device float4 *coatings,device const Facet *mesh){
    device Pocket &d=gas[NW*NB+i];
    device Flight &f=records[i];
    float3 q=d.source.xyz,n=toolNormal(q);
    float start=max(tick-1.,d.clock.x);
    float3 a=pose((tick-1.)/180.),b=pose(tick/180.);
    int k=substrate(q,n);
    if(k<0){addBin(counts,11,1);return;}
    float wall=initial+solid[k].x, r0=f.current.w;
    float age=(start-d.clock.x)*STEP;
    int previous=min(int(MAX_EVENTS),atomic_load_explicit(counts+13,memory_order_relaxed));
    float footprintRadius=abs(d.centre.w)*SCALE*(d.clock.x==start?1.:max(1.,f.normal.w));
    float4 coat=footprint(q,footprintRadius,wall,patches,cover,previous,mesh);
    // The exposed coating is cooler and rougher than the bare metal.
    // Apply the remaining series resistance across the conduction path.
    float face=coat.y;
    // A wider wet footprint dilutes the average roughness. It cannot
    // spontaneously restore the vapor film while contact lines remain
    // pinned in this coating. Reserve the sign of the dry mass for wetting.
    bool pinned=d.source.w<0. && coat.x>0.;
    float barrier=pinned?INFINITY:coat.z;
    FilmLaw law=filmLaw(r0,d.clock.y,face,age,barrier);
    d.source.w=(law.gap==0. && coat.x>0.?-1.:1.)*abs(d.source.w);
    bool lift=law.normal>0. && age<law.release && tick>=d.clock.x+law.release/STEP;
    float stop=lift?clamp(d.clock.x+law.release/STEP,start,tick):tick;
    float dt=(stop-start)*STEP;
    int mass=int(d.clock.z),heat=int(d.clock.w),dry=int(abs(d.source.w));
    float r=r0*pow(float(mass)/f.from.w,1./3.);
    float T=START+float(heat)/(.0001*CB*float(mass));
    float3 tangent=f.normal.xyz;
    bool insulated=law.gap>0.;
    // Quadrature over the flattening and recoil. In wet contact the
    // thermal penetration depth grows diffusively. Limit the flux by
    // vapor escape. An intact gas gap adds its own thermal resistance.
    float qJ=0.;
    for(int j=0;j<6;j++){
        float t=age+dt*(float(j)+.5)/6.;
        FilmLaw mid=filmLaw(r0,d.clock.y,face,t,barrier);
        float area=PI_W*r*r*mid.stretch*mid.stretch;
        float skin=min(r/(mid.stretch*mid.stretch),sqrt(PI_W*KB*t/(RHO*CB)));
        float wet=min(2.1e6,KB*max(0.,face-T)/(max(1.e-6,skin)+KB*coat.w));
        float kv=.025*pow(1.+max(0.,face-BOIL)/746.3,1.24);
        float vapor=kv*max(0.,face-BOIL)/(max(1.e-6,mid.gap)+kv*coat.w);
        float rad=.16*SB*max(0.,fourth(face+273.15)-fourth(T+273.15));
        qJ+=(insulated?vapor+rad:wet)*area*dt/6.;
    }
    // Energy fronts heat a thin interfacial layer first. Heating the
    // escaping fraction to saturation and vaporising it both cost heat.
    float incoming=min(qJ*1.e9,CAP*max(0.,wall-T)*1.e9);
    float sat=CB*(BOIL-START)*1.e-4;
    float specific=HV*1.e5; // nJ per 0.1 ng, relative to START
    float sensible=float(mass)*CB*max(0.,min(face,BOIL)-START)*1.e-4;
    float active=smoothstep(BOIL,BOIL+38.,face);
    float available=max(0.,incoming-min(incoming*(1.-.82*active),max(0.,sensible-float(heat))));
    int dm=min(mass-dry,int(floor(available/max(1.,specific-float(heat)/float(mass)))));
    if(face<=BOIL)dm=0;
    int retained=mass-dm;
    int enthalpy=int(round(min(float(heat)+incoming-float(dm)*specific,
                                max(float(heat)*float(retained)/float(mass),min(sat*float(retained),sensible)))));
    int withdrawn=max(0,enthalpy+int(round(float(dm)*specific))-heat);
    addBin(debit,k,withdrawn);
    r=r0*pow(float(retained)/f.from.w,1./3.);
    law=filmLaw(r0,d.clock.y,face,age+dt,barrier);
    float3 g=dieSpace(float3(0.,-GRAV,0.),b.x,b.y);
    tangent+=dt*(g-dot(g,n)*n);
    tangent*=exp(-dt*(insulated?14.:3./capTime(r0)));
    q+=tangent*(dt/SCALE);
    n=toolNormal(q);
    q-=iron(q)*n;
    tangent-=n*dot(tangent,n);
    float3 normal=rotateOut(n,b),hit=toolPoint(q,b);
    float3 v=toolSpeed(q,a,b)+rotateOut(tangent,b);
    float height=r/(law.stretch*law.stretch);
    float3 centre=hit+normal*((height+law.gap)/SCALE);
    d.source.xyz=q;d.clock.zw=float2(retained,enthalpy);
    d.centre=float4(centre,-r/SCALE);
    d.speed.xyz=normal*law.stretch;
    f.normal=float4(tangent,law.stretch);
    f.contact.xyz=centre;
    bool residue=retained==dry;
    if(residue){
        d.speed.w=-5.;
        stain(patches,counts,int(i),tick,q,r0,law.stretch,dry,enthalpy,f.tree.w);
    }
    int child=-1;
    float exitSpeed=0.;
    if(lift && !residue){
        child=atomic_fetch_add_explicit(counts+6,1,memory_order_relaxed);
        if(child>=int(LANES))return;
        exitSpeed=law.normal;
        v+=normal*exitSpeed;
        f.contact=float4(hit,-tick);
        f.normal=float4(normal,d.clock.y);
        d.centre=0.;
        device Flight &out=records[child];
        out.id=float4(f.id.xyz,tick);
        out.tree=float4(float(i),0.,0.,floor(siteSample(uint(f.tree.w),uint(tick))*8388608.));
        float3 p=centre,u=v;
        freeStep(p,u,r,(tick-stop)*STEP);
        out.from=float4(p,float(retained));
        out.velocity=float4(u,float(enthalpy));
        out.current.w=r;
        placeDrop(gas[NW*NB+child],out);
        gas[NW*NB+child].source.w=float(dry);
    }
    int j=atomic_fetch_add_explicit(counts+10,1,memory_order_relaxed);
    if(j>=int(MAX_EVENTS))return;
    coatings[j]=coat;
    trace[j]=FilmSample{float4(start,stop,float(i),float(child)),float4(hit,wall),
        float4(r,law.stretch,law.gap,r0),float4(d.clock.y,law.we,law.oh,exitSpeed),
        float4(dm,withdrawn,retained,enthalpy),float4(normal,residue?2.:(insulated?1.:0.)),
        float4(centre,d.clock.x),float4(v,f.tree.w)};
    if(dm>0){
        float m=float(dm)*.0001;
        float radius=pow(m*1.e-9/(.598*4.1887902),1./3.);
        float jet=float(dm)*1.e-13/(.598*2.*PI_W*r*law.stretch*max(law.gap,5.e-6)*max(1.e-7,dt));
        mist[NW*NV+j]=Puff{float4(centre,m),float4(v+normal*min(2.,.12*jet),0.),
                           float4(BOIL-ROOM,0.,radius,0.)};
    }
}

// Subgrid closure. A focusing column and a stretched rim compete for
// the same liquid and recoverable energy. SI units throughout. The
// fractions for focusing, viscous attenuation and lift are film parameters.
struct Fragment {
    int mass;
    float radius, speed, lift, areaWork, motionWork;
};
Fragment sizeFragment(int mass,float r,float ratio,float speed,float lift){
    int m=int(round(float(mass)*ratio*ratio*ratio));
    float a=r*pow(float(m)/float(mass),1./3.);
    // Upper bound on elevation gain, even for a tilted surface.
    return Fragment{m,a,speed,lift,4.*PI_W*SIGMA*a*a,
                    float(m)*1.e-13*(.5*speed*speed+GRAV*lift)};
}
void hitWater(device Flight *records,uint parent,device Pocket &drop,
              device atomic_int *trade,device atomic_int *push,device atomic_int *counts,
              float tick,float3 contact,float3 v,float3 n,float3 u,int cell,bool deep){
    device Flight &f=records[parent];
    float r=f.current.w;
    float speed=max(0.,dot(u-v,n));
    float we=2.*RHO*speed*speed*r/SIGMA;
    float cap=sqrt(SIGMA/(RHO*r));
    float shear=max(speed,cap)/r;
    float oh=carotid(shear*shear)/sqrt(RHO*SIGMA*2.*r);
    float tauD=capTime(r);
    f.contact=float4(contact,tick);
    f.normal=float4(n,speed);
    f.current.xyz=u;
    f.response.zw=float2(we,oh);
    int mass=int(f.from.w),heat=int(f.velocity.w);
    parcelKick(push,cell,mass,v-u);
    addBin(counts,2,1);
    float incidence=saturate(speed/max(.001,length(u-v)));
    float damping=exp(-10.*oh);
    float recovery=damping*incidence;
    float strength=we*recovery;
    if(deep && speed>0. && n.y>.38){
        float surface=4.*PI_W*SIGMA*r*r;
        float normalKE=.5*float(mass)*1.e-13*speed*speed;
        float3 slip=v-u+speed*n;
        float focus=1./(1.+dot(slip,slip)/(cap*cap));
        // Capillary waves can pinch off a column even at low Weber
        // number. As r shrinks, increasing Oh quenches the rebound.
        float budget=.50*(damping*damping*focus*surface+recovery*normalKE);
        Fragment core=sizeFragment(mass,r,.47,damping*sqrt(.28*cap*cap+.24*speed*speed),1.65*r);
        float cost=core.areaWork+core.motionWork;
        int column=(core.mass>0 && core.mass<mass && cost<=budget)?1:0;
        float remaining=budget-float(column)*cost;
        // Excess normal stress over Laplace pressure sustains the rim.
        // Spread a fraction of the volume around a torus, then find the
        // fastest-growing Rayleigh-Plateau wavelength on that ligament.
        float spread=pow(1.+strength,.25);
        float rimR=r*spread;
        float ligament=sqrt(.12*volumeAt(r)/(2.*PI_W*PI_W*rimR));
        float wavelength=2.*PI_W*ligament/.697;
        float bead=pow(.75*ligament*ligament*wavelength,1./3.);
        Fragment rim=sizeFragment(mass,r,bead/r,.54*speed*damping,length(float2(rimR,.93*r)));
        int satellites=0;
        if(strength>4. && rim.mass>0){
            float excess=.5*surface*(strength-4.)/12.;
            int modes=int(floor(2.*PI_W*rimR/wavelength));
            int byEnergy=int(floor(min(remaining,excess)/(rim.areaWork+rim.motionWork)));
            int byMass=(mass-column*core.mass-1)/rim.mass;
            satellites=min(modes,min(byEnergy,byMass));
        }
        int branches=column+satellites;
        f.work=float4(budget,0.,0.,0.);
        if(branches>0){
            int first=atomic_fetch_add_explicit(counts+6,branches,memory_order_relaxed);
            if(first+branches<=int(LANES)){
                float3 axis=normalize(cross(n,float3(0.,0.,1.)));
                float3 lateral=cross(n,axis);
                float offset=2.*PI_W*siteSample(uint(f.tree.w),7);
                for(int j=0;j<branches;j++){
                    bool central=j<column;
                    Fragment child=central?core:rim;
                    float az=offset+2.*PI_W*float(j-column)/float(max(1,satellites));
                    float3 radial=axis*cos(az)+lateral*sin(az);
                    float3 direction=central?normalize(n+.35*slip/cap):normalize(n+.93*radial);
                    float3 displacement=central?n*child.lift:n*(.93*r)+radial*rimR;
                    float launch=ceil(tick+max(1.,(central?2.1:1.3)*tauD/STEP));
                    float3 p=contact+(u*((launch-tick)*STEP)+displacement)/SCALE;
                    float3 ejectV=u+direction*child.speed;
                    int warmth=int(round(float(heat)*float(child.mass)/float(mass)));
                    device Flight &next=records[first+j];
                    next.id=float4(f.id.xy,f.id.z+1.,launch);
                    next.from=float4(p,float(child.mass));
                    next.velocity=float4(ejectV,float(warmth));
                    next.current.w=child.radius;
                    next.tree=float4(float(parent),float(j),0.,floor(siteSample(uint(f.tree.w),uint(j))*8388608.));
                    mass-=child.mass;heat-=warmth;
                    parcelKick(push,cell,child.mass,u-ejectV);
                }
                addBin(counts,3,branches);
                f.tree.z=float(branches);
                f.work.y=float(column)*core.areaWork+float(satellites)*rim.areaWork;
                f.work.z=float(column)*core.motionWork+float(satellites)*rim.motionWork;
                f.work.w=float(satellites);
            }
        }
    }
    tradeLiquid(trade,cell,mass,heat);
    // A compressed air film can be pinched off under the closing
    // dimple. A separate air pocket follows the local bath velocity.
    if(deep && strength>.26 && n.y>.32){
        f.response.x=r*(.083+.18*smoothstep(.26,3.5,strength))*recovery;
        f.response.y=ceil(tick+max(1.,1.28*tauD/STEP));
        addBin(counts,4,1);
    }
    drop.centre=0.;
}

void closeCavity(device Flight &f,device Pocket &air,device const float4 *grid,
                 device const float4 *pic,device atomic_int *push,device atomic_int *counts,
                 float tick){
    float r=f.current.w,tauD=capTime(r);
    float dt=STEP*(tick-f.contact.w);
    float3 n=f.normal.xyz;
    float3 p=f.contact.xyz+f.current.xyz*dt/SCALE;
    // Delayed focusing of the crater and its annular counter-impulse.
    float a=dt/tauD,b=a+STEP/tauD;
    if(a<3.){
        float fraction=volumeAt(r)/(DX*DX*DX);
        float amplitude=f.normal.w*fraction*exp(-6.*f.response.w);
        float pressure=amplitude*(bellIntegral(a,b,0.,1.9)-.43*bellIntegral(a,b,1.9,3.));
        float3 x=p/CELL+CENTRE;
        displace(push,x-.42*n,0.,pressure*n);
        displace(push,x-1.3*n,0.,-pressure*n);
    }
    float radius=f.response.x;
    if(radius<=0.||tick<f.response.y||f.vent.w>0.)return;
    if(tick==f.response.y){
        air.centre=float4(p-n*(.82*r/SCALE),-radius/SCALE);
        air.speed=float4(f.current.xyz-n*(.12*f.normal.w),-3.);
        return;
    }
    float3 pos=air.centre.xyz;
    float3 fluid=bathVelocity(pic,pos);
    float shear=f.normal.w/r;
    float rise=2.*RHO*GRAV*radius*radius/(9.*carotid(shear*shear));
    float3 v=fluid+float3(0.,rise,0.)+n*(.26*f.normal.w*exp(-dt/(4.*tauD)));
    pos+=v*(STEP/SCALE);
    float3 bTool=pose(tick/180.),q=localTool(pos,bTool);
    float gap=iron(q)-radius/SCALE;
    if(gap<0.)pos-=rotateOut(toolNormal(q),bTool)*gap;
    if(wetFraction(grid,pos+float3(0.,radius/SCALE,0.))<.485){
        f.vent=float4(pos,tick);
        air.centre=0.;
        addBin(counts,5,1);
    }else{
        air.centre.xyz=pos;
        air.speed.xyz=v;
    }
}
kernel void advanceRain(device const BubbleEvent *events,device atomic_int *counts,device const float *time,
                        device const float4 *grid,device const float4 *pic,device const int4 *bins,
                        device Flight *records,device Pocket *gas,device atomic_int *trade,
                        device atomic_int *push,device const float4 *solid,device atomic_int *debit,
                        device Puff *mist,device FilmSample *trace,device Deposit *patches,
                        device atomic_int *cover,device float4 *coatings,device const Facet *mesh,uint i [[thread_position_in_grid]]){
    float tick=round(time[0]*180.)+1.;
    // A jet has exactly one eligible departure tick. Neither that jet nor
    // newly reserved fragments can be visited by this dispatch.
    if(i<MAX_EVENTS && int(i)<atomic_load_explicit(counts,memory_order_relaxed) &&
       events[i].jet.w>0. && eject(events[i],tick,grid,pic,bins,records,gas,counts,trade,push))
        addBin(counts,1,1);
    if(i>=LANES || int(i)>=atomic_load_explicit(counts+7,memory_order_relaxed))return;
    device Flight &f=records[i];
    if(f.id.w==0. || tick<f.id.w || f.contact.w<0.)return;
    device Pocket &body=gas[NW*NB+i];
    if(f.contact.w>0.){
        closeCavity(f,body,grid,pic,push,counts,tick);
        return;
    }
    if(tick==f.id.w){placeDrop(body,f);return;}
    if(body.speed.w==-5.)return; // owned by fireDeposits
    if(body.speed.w==-4.){
        evolveFilm(records,i,gas,counts,solid,debit,mist,trace,time[1],tick,patches,cover,coatings,mesh);
        return;
    }
    float r=f.current.w;
    float3 before=body.centre.xyz,p=before,v=body.speed.xyz;
    // A midair collision already advanced the incoming paths to begin.
    float begin=max(f.id.w,tick-1.);
    freeStep(p,v,r,(tick-begin)*STEP);
    float3 b=pose(tick/180.);
    if(iron(localTool(p,b))*SCALE<=r){
        // Refine the first crossing relative to the moving, bevelled W.
        float lo=0.,hi=1.;
        for(int j=0;j<12;j++){
            float u=.5*(lo+hi);
            float3 at=pose(mix(begin,tick,u)/180.);
            if(iron(localTool(mix(before,p,u),at))*SCALE>r)lo=u;else hi=u;
        }
        float touch=max(begin,min(tick-.000977,mix(begin,tick,hi)));
        float3 a=pose(touch/180.);
        float3 centre=mix(before,p,hi);
        float3 q=localTool(centre,a),axis=toolNormal(q);
        q-=iron(q)*axis;
        float3 normal=rotateOut(axis,a);
        float3 wall=toolSpeed(q,pose((touch-1.)/180.),a);
        float3 relative=mix(body.speed.xyz,v,hi)-wall;
        float approach=-dot(relative,normal);
        // Leave a submerged intersection for the bath to absorb.
        if(approach>0. && wetFraction(grid,centre)<.485 && substrate(q,axis)>=0){
            float dry=body.source.w>0.?body.source.w:max(1.,round(.23*f.from.w));
            body.source=float4(q,dry);
            body.clock=float4(touch,approach,f.from.w,f.velocity.w);
            body.speed.w=-4.;
            f.normal.xyz=dieSpace(relative+approach*normal,a.x,a.y);
            evolveFilm(records,i,gas,counts,solid,debit,mist,trace,time[1],tick,patches,cover,coatings,mesh);
            return;
        }
        p=toolPoint(q,b)+rotateOut(axis,b)*(r/SCALE);
        v+=normal*max(0.,approach);
    }
    body.centre.xyz=p;body.speed.xyz=v;
    // Diagnostic state only until contact. Keep drops carried away
    // by the withdrawing W in the inventory, never force a return.
    f.contact.xyz=p;
    f.normal=float4(v,iron(localTool(p,pose(tick/180.)))*SCALE-r);
    if(wetFraction(grid,p)<.485-1.8*r/DX)return;
    float3 n=outward(grid,p);
    float3 right=p-n*(r/SCALE),left=before-n*(r/SCALE);
    float high=wetFraction(grid,right);
    if(high<.485)return;
    float low=wetFraction(grid,left);
    float fraction=low<.485?saturate((.485-low)/max(.00001,high-low)):0.;
    float3 hit=mix(left,right,fraction);
    int cell=wetCell(bins,hit-.42*CELL*n);
    if(cell<0)return;
    float3 u=bathVelocity(pic,hit-.42*CELL*n);
    bool deep=wetFraction(grid,hit-1.6*CELL*n)>.65;
    hitWater(records,i,body,trade,push,counts,min(tick,begin+max(.001,fraction*(tick-begin))),hit,v,n,u,cell,deep);
    closeCavity(f,body,grid,pic,push,counts,tick);
}
kernel void weighRain(device const Flight *flights,device const uint *total,device int4 *stats,device const Pocket *gas,device const FilmSample *trace,
                     uint i [[thread_position_in_grid]]){
    if(i>=256)return;
    int2 cargo=0;
    for(uint j=i;j<min(total[6],LANES);j+=256){
        Flight f=flights[j];
        if(f.id.w>0. && f.contact.w==0.){
            Pocket p=gas[NW*NB+j];
            if(p.speed.w==-5.)continue;
            cargo+=p.speed.w==-4.?int2(p.clock.zw):int2(f.from.w,f.velocity.w);
        }
    }
    int2 wall=0;
    for(uint j=i;j<min(total[10],MAX_EVENTS);j+=256)wall+=int2(trace[j].transfer.xy);
    stats[i]=int4(cargo,wall);
}

// Optical refinement for waves smaller than the FLIP stencil. The actual
// collision and impulse above always run at 1,800 Hz, even on unfilmed steps.
// Integrate a dispersive capillary-gravity packet with cylindrical spreading
// and viscous attenuation on a separate 0.12 mm pitch surface.
constant float PITCH=.00012;
constant int SIDE=2048;
kernel void clearWaves(device int *raster,uint i [[thread_position_in_grid]]){
    if(i<SIDE*SIDE)raster[i]=0;
}
kernel void waterRings(device const Flight *flights,device const uint *total,device const float *time,
                       device atomic_int *raster,uint i [[thread_position_in_grid]]){
    if(i>=min(total[6],LANES))return;
    Flight f=flights[i];
    if(f.contact.w<=0. || f.normal.y<.38 || f.normal.w<.01)return;
    float t=(round(time[0]*180.)-f.contact.w)*STEP;
    if(t<0. || t>.034)return;
    float r=f.current.w;
    float tauD=capTime(r);
    float k=.58/max(.00014,r);
    float freq=sqrt(k*(GRAV+SIGMA*k*k/RHO));
    float group=(GRAV+3.*SIGMA*k*k/RHO)/(2.*freq);
    float nu=carotid(pow(f.normal.w/r,2.))/RHO;
    float fade=exp(-2.*nu*k*k*t);
    float amp=r*min(1.45,.63*sqrt(f.response.z))*f.normal.y;
    if(fade*amp<.0000015)return;
    float2 centre=(f.contact.xz*SCALE+f.current.xz*t)/PITCH+float(SIDE)/2.;
    float width=2.6/k+.14*group*t;
    float radius=group*t;
    float z=t/tauD;
    float crown=smoothstep(0.,.46,z)*(1.-smoothstep(.74,2.8,z));
    float tip=smoothstep(.39,1.84,z)*(1.-smoothstep(2.,3.8,z));
    float sheet=1.+.85*sqrt(z);
    int span=min(170,int(ceil((radius+1.86*width)/PITCH)));
    for(int a=-span;a<=span;a++)for(int b=-span;b<=span;b++){
        int2 q=int2(centre)+int2(a,b);
        if(any(q<0)||any(q>=SIDE))continue;
        float2 delta=(float2(q)-centre)*PITCH;
        float d=length(delta);
        float window=(d-radius)/width;
        if(abs(window)>1.85 && z>4.)continue;
        float value=.46*fade*rsqrt(1.+d*k)*cos(k*d-freq*t)*exp(-1.4*window*window);
        if(z<4.){
            float u=d/r;
            float ridge=u-sheet;
            value+=crown*(1.16*exp(-2.1*ridge*ridge)-1.3*exp(-.73*u*u));
            value+=1.82*tip*exp(-1.7*u*u);
        }
        int mark=int(round(1.e8*amp*value));
        if(mark!=0)addBin(raster,q.x+SIDE*q.y,mark);
    }
}
float heightAt(device const int *raster,float2 xy){
    float2 x=xy*SCALE/PITCH+float(SIDE)/2.;
    if(any(x<0.)||any(x>=float(SIDE-1)))return 0.;
    int j=int(x.x)+SIDE*int(x.y);
    float2 w=fract(x);
    float a=mix(float(raster[j]),float(raster[j+1]),w.x);
    float b=mix(float(raster[j+SIDE]),float(raster[j+SIDE+1]),w.x);
    return clamp(mix(a,b,w.y)*1.e-8,-.001,.001);
}
void refineBath(device const int *raster,float3 eye,float3 ray,thread float3 &n,thread float &f){
    float2 p=eye.xz+f*ray.xz;
    float scale=smoothstep(.23,.80,n.y);
    float coeff=scale*n.y/(SCALE*min(-.28,dot(n,ray)));
    float h=heightAt(raster,p);
    float2 pt=p+ray.xz*(coeff*h);
    f+=coeff*heightAt(raster,pt);
    float2 d=float2(PITCH/SCALE,0.);
    float2 grad=float2(heightAt(raster,pt+d)-heightAt(raster,pt-d),
                       heightAt(raster,pt+d.yx)-heightAt(raster,pt-d.yx))/(2.*PITCH);
    n=normalize(n-scale*n.y*float3(grad.x,0.,grad.y));
}
