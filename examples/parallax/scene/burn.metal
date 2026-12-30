// The input film has finished transferring water. Each fixed patch
// now has a finite heat capacity and two competing reaction rates.
kernel void fireDeposits(device Deposit *patches,device atomic_int *counts,
                         device const float *time,device const float4 *solid,
                         device atomic_int *debit,device const int *cover,
                         device const float4 *grid,device Pocket *gas,
                         device Burn *history,device Fume *cloud,device const FilmSample *films,
                         device float4 *damage,device Flake *pieces,device Facet *mesh,device float4 *shapes,
                         uint i [[thread_position_in_grid]]){
    if(i>=MAX_EVENTS || int(i)>=atomic_load_explicit(counts+12,memory_order_relaxed))return;
    Deposit p=patches[i];
    float tick=round(time[0]*180.)+1.;
    float3 q=p.foot.xyz,n=toolNormal(q);
    int nodeId=substrate(q,n);
    if(nodeId<0){addBin(counts,11,1);return;}
    float3 a=pose((tick-1.)/180.),b=pose(tick/180.);
    float3 point=toolPoint(q,b),axis=rotateOut(n,b);
    float3 motion=toolSpeed(q,a,b);
    float wet=smoothstep(.14,.58,wetFraction(grid,point+axis*.38*CELL));
    float masked=min(1.,float(cover[i])*1.e-6);
    float oxygen=(1.-wet)*(1.-masked);
    float wall=time[1]+solid[nodeId].x;
    // A completely delaminated patch remains in the ledger, with no
    // reaction, contact resistance, optical proxy or division by zero.
    if(p.damage.y<=0.){
        int k=atomic_fetch_add_explicit(counts+14,1,memory_order_relaxed);
        if(k>=int(MAX_EVENTS))return;
        damage[k]=float4(p.damage.x,0.,0.,0.);
        history[k]=Burn{float4(tick,p.id.x,START,wall),float4(point,0.),0.,0.,0.,
            float4(0.,0.,oxygen,0.),float4(motion,p.id.w),float4(q,p.id.z)};
        cloud[k]=Fume{};
        return;
    }
    float raw=p.load.x,c=p.load.y,energy=p.load.w;
    float supply=0.,exhaust=0.,loss=0.,react=0.,pyro=0.,oxid=0.;
    float radius=diskRadius(p),area=PI_W*radius*radius*p.damage.y;
    float3 film=crust(p);
    // Finite contact conductance and parallel air convection / radiation.
    // Implicit temperature step remains stable as the ash gets thin.
    float G=area*1.e6/(.5*film.z+1.6e-5);
    float dt=tick>p.id.y?STEP/4.:0.;
    for(int j=0;j<4;j++){
        float m=raw+c+p.load.z;
        float T=START+energy/(m*CD);
        float K=T+273.15;
        float h=area*1.e6*(23.+.83*SB*(K+295.15)*(K*K+295.15*295.15));
        float mid=(energy+dt*(G*(wall-START)+h*(ROOM-START)))/(m*CD+dt*(G+h))+START;
        float fromW=dt*G*(wall-mid),out=dt*h*(mid-ROOM);
        energy+=fromW-out;
        supply+=fromW;loss+=out;
        K=mid+273.15;
        // Arrhenius proxies. Only organics devolatilize. Char oxidation
        // also needs an exposed surface and diffusive oxygen supply.
        float dp=raw*(1.-exp(-dt*4.2e6*exp(-9100./K)));
        dp=min(dp,max(0.,energy-m*CD*120.)/CRACK);
        float available=c+dp*YIELD_C;
        float dc=available*(1.-exp(-dt*oxygen*2.9e5*exp(-9200./K)));
        float oxygenLimit=dt*area*1.e9*oxygen*(.17*1.1e-4)/((radius+.00008)*2.67);
        dc=min(dc,oxygenLimit);
        float released=dc*OXIDE-dp*CRACK;
        float gone=dp*(1.-YIELD_C)+dc;
        float carried=gone/m*(energy-dp*CRACK)+dc*OXIDE*.78;
        energy+=released-carried;
        react+=released;exhaust+=carried;
        raw-=dp;c=available-dc;pyro+=dp;oxid+=dc;
    }
    p.load=float4(raw,c,p.load.z,energy);
    fracturePatch(p,tick,n,a,b,motion,masked,counts,films,pieces,mesh,shapes);
    patches[i]=p;
    addBin(debit,nodeId,int(round(supply*1000.)));
    float temp=coatTemp(p.load);
    float smoke=pyro*(1.-YIELD_C)*mix(.19,.078,oxygen)+.006*oxid;
    float products=pyro*(1.-YIELD_C)+oxid-smoke;
    float3 jet=motion+axis*min(1.2,(products+smoke)*1.e-9/(STEP*.48*area));
    int k=atomic_fetch_add_explicit(counts+14,1,memory_order_relaxed);
    if(k>=int(MAX_EVENTS))return;
    damage[k]=p.damage;
    film=crust(p);radius=diskRadius(p);
    history[k]=Burn{float4(tick,p.id.x,temp,wall),float4(point,radius),p.load,
        float4(pyro,oxid,smoke,products),float4(supply,loss,exhaust,react),
        float4(film.xy,oxygen,masked),float4(jet,p.id.w),float4(q,p.id.z)};
    cloud[k]=Fume{float4(point+axis*(film.x/SCALE),smoke),float4(jet,temp-ROOM),
                  float4(radius,0.,products,temp)};
    // The render proxy occupies the pinned disk. Its height shrinks
    // with volume. Keep the attachment coordinates in material space.
    device Pocket &d=gas[NW*NB+int(p.id.x)];
    if(p.damage.y<=0.){d.centre=0.;return;}
    radius*=sqrt(p.damage.y);
    float h=max(.1e-6,.75*film.x);
    float r=pow(radius*radius*h,1./3.);
    d.centre=float4(point+axis*(h/SCALE),-r/SCALE);
    d.speed.xyz=axis*(radius/r);
    d.clock=float4(p.load.xyz,temp);
}
// Inventory is reduced from the actual deposits and moving parcels,
// independently of the material balance reconstructed on the CPU.
kernel void weighAsh(device const Deposit *patches,device const uint *counts,
                     device const Burn *history,device const Fume *cloud,
                     device float4 *stats,uint i [[thread_position_in_grid]]){
    if(i>=256)return;
    float4 mass=0.,exchange=0.,plume=0.;
    for(uint j=i;j<min(counts[12],MAX_EVENTS);j+=256){
        mass+=patches[j].load;
        plume.z+=round(patches[j].id.z*1.e4);
    }
    for(uint j=i;j<min(counts[14],MAX_EVENTS);j+=256){
        exchange+=history[j].power;
        plume.xy+=float2(cloud[j].pos.w,cloud[j].spread.z);
    }
    stats[3*i]=mass;stats[3*i+1]=exchange;stats[3*i+2]=plume;
}
