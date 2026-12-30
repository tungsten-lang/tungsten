// All records are keyed by (source flight, fragment seed cell), independently of
// GPU append order. Keep detached solids out of the water mass balance.
struct Flake {
    float4 key;      // tick, deposit, fragment, dislodging flight (-1 thermal)
    float4 pos;      // world centre, equivalent disk radius m
    float4 drift;    // velocity m/s, thickness m
    float4 load;     // organic, char, ash ug, remaining sensible heat uJ
    float4 energy;   // initial heat, loss to air, transfer to bath, bath contact tick
    float4 work;     // stored, fluid, adhesion J/m^2, release tick
    float4 axis;     // unit normal, spin rad/s
    float4 impulse;  // metal collision speed, bath speed, temperature at landing, hinge azimuth
};

// Work done as a moving contact line crosses a loose edge. Resolve the
// largest local load, breaking ties by stable flight seed. A
// vapor cushion transmits pressure but cannot pull on the edge by wetting.
float pry(float3 point,float r,float h,device const FilmSample *trace,int first,int end,
          float3 a,float3 b,thread int &actor,thread float3 &slip){
    float best=0.,seed=-1.;
    for(int j=first;j<end;j++){
        FilmSample f=trace[j];
        float3 delta=(f.patch.xyz-point)*SCALE;
        float width=f.shape.x*f.shape.y;
        float reach=width+r;
        if(dot(delta,delta)>=reach*reach)continue;
        float fraction=saturate(circleArea(width,r,length(delta))/(PI_W*r*r));
        float3 n=f.axis.xyz;
        float3 u=f.flow.xyz-toolSpeed(localTool(f.patch.xyz,b),a,b);
        u-=dot(u,n)*n;
        float dt=(f.interval.y-f.interval.x)*STEP;
        float slide=length(u)*dt;
        float sweep=saturate((slide+max(0.,width-f.shape.w)+f.motion.x*dt)/(2.*r));
        if(f.interval.x>f.centre.w)sweep=saturate(slide/(2.*r));
        float pressure=2.*SIGMA/max(width,1.e-6)+RHO*dot(u,u);
        float work=pressure*h/(1.+f.shape.z/h);
        if(f.shape.z==0.)work+=SIGMA;
        work*=fraction*sweep;
        if(work>best || (work==best && f.flow.w>seed)){
            best=work;seed=f.flow.w;actor=int(f.interval.z);slip=u;
        }
    }
    return best;
}

kernel void flyFlakes(device Flake *pieces,device atomic_int *counts,device const float *time,
                       device const float4 *grid,device const float4 *pic,device const int4 *bins,
                       device atomic_int *trade,device atomic_int *push,device Pocket *gas,
                       device Flake *samples,device const float4 *shapes,uint i [[thread_position_in_grid]]){
    if(i>=MAX_EVENTS || int(i)>=atomic_load_explicit(counts+16,memory_order_relaxed))return;
    Flake f=pieces[i];
    float tick=round(time[0]*180.)+1.;
    float3 b=pose(tick/180.),a=pose((tick-1.)/180.);
    float3 p=f.pos.xyz,v=f.drift.xyz;
    float r=f.pos.w,h=f.drift.w,mass=massOf(f.load);
    float area=PI_W*r*r;
    float4 shape=shapes[i];
    f.impulse.xy=0.;
    if(tick>f.work.w && f.energy.w==0.){
        float3 start=p;
        // Resolve angular motion of a tumbling disk. Viscous torque
        // damps spin. Projected area controls pressure drag.
        float3 axis=f.axis.xyz;

        float w=f.axis.w;
        float drag=sqrt(shape.x)*1.83e-5*r/(mass*1.e-9);
        f.axis.w=w/(1.+STEP*32.*drag);
        float angle=.5*STEP*(w+f.axis.w);
        float3 hinge=float3(cos(f.impulse.w),0.,sin(f.impulse.w));
        f.axis.xyz=normalize(axis*cos(angle)+cross(hinge,axis)*sin(angle));
        float face=abs(dot(f.axis.xyz,v))/max(.0001,length(v));
        float projected=area*face+shape.w/PI_W*h*sqrt(max(0.,1.-face*face));
        float rate=(11.+5.*face)*drag+.5*1.19*1.17*projected*length(v)/(mass*1.e-9);
        float3 next=(v-float3(0.,STEP*GRAV,0.))/(1.+STEP*rate);
        p+=(next+v)*(.5*STEP/SCALE);v=next;
        float3 q=localTool(p,b);
        float clearance=iron(q)*SCALE;
        if(clearance<shape.z+.5*h){
            float3 n=toolNormal(q),normal=rotateOut(n,b);
            float proj=abs(dot(f.axis.xyz,normal));
            float dist=.5*h*proj+shape.z*sqrt(max(0.,1.-proj*proj));
            if(clearance<dist){
                p+=normal*((dist-clearance)/SCALE);
                float3 wall=toolSpeed(q,a,b);
                float approach=max(0.,dot(wall-v,normal));
                f.impulse.x=approach;
                v+=normal*(1.24*approach);
            }
        }
        float3 n=outward(grid,p);
        float endFill=wetFraction(grid,p-n*(r/SCALE));
        int cell=endFill>=.485?wetCell(bins,p-.42*CELL*n):-1;
        float dt=STEP;
        if(cell>=0){
            float old=wetFraction(grid,start-n*(r/SCALE));
            float t=saturate((.485-old)/max(endFill-old,1.e-6));
            dt*=t;
            p=mix(start,p,t);
            f.energy.w=tick-1.+max(.001,t);
        }
        float K=coatTemp(f.load)+273.15;
        float ht=.026/r+.84*SB*(K+295.15)*(K*K+295.15*295.15);
        float cooling=(2.*area+shape.w*h)*1.e6*ht/(CD*mass);
        float heat=(f.load.w+(ROOM-START)*CD*mass*dt*cooling)/(1.+dt*cooling);
        f.energy.y+=f.load.w-heat;
        f.load.w=heat;
        if(cell>=0){
            float3 u=bathVelocity(pic,p-.42*CELL*n);
            f.impulse.yz=float2(length(v-u),coatTemp(f.load));
            parcelKick(push,cell,int(round(mass*1.e4)),v-u);
            int qHeat=int(round(f.load.w*1000.));
            tradeLiquid(trade,cell,0,qHeat);
            f.energy.z=float(qHeat)*.001;
            f.load.w-=f.energy.z;
            v=u;f.axis=float4(n,0.);
        }
    }else if(f.energy.w>0.){
        // Wetted solids are a passive tracer of the liquid, not water.
        v=bathVelocity(pic,p-.42*CELL*f.axis.xyz);
        p+=v*(STEP/SCALE);
        float3 n=outward(grid,p);
        float error=wetFraction(grid,p)-.485;
        p+=n*(clamp(error,-.25,.25)*CELL);
        f.axis.xyz=n;
    }
    f.key.x=tick;f.pos.xyz=p;f.drift.xyz=v;
    pieces[i]=f;
    int k=atomic_fetch_add_explicit(counts+17,1,memory_order_relaxed);
    if(k<int(MAX_EVENTS)*16)samples[k]=f;
    device Pocket &body=gas[NW*NB+LANES+i];
    float radius=pow(.75*r*r*h,1./3.);
    body.centre=float4(p,-radius/SCALE);
    body.speed=float4(f.axis.xyz*(r/radius),-5.);
    body.clock=float4(f.load.xyz,coatTemp(f.load));
}
kernel void weighFlakes(device const Flake *pieces,device const uint *counts,
                        device float4 *stats,uint i [[thread_position_in_grid]]){
    if(i>=256)return;
    float4 inventory=0.,exchange=0.;
    for(uint j=i;j<min(counts[16],MAX_EVENTS);j+=256){
        Flake f=pieces[j];
        inventory+=f.load;
        exchange.xyz+=f.energy.xyz;
        if(f.energy.w>0.)exchange.w+=massOf(f.load);
    }
    stats[2*i]=inventory;stats[2*i+1]=exchange;
}
