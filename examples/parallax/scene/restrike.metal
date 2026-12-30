// Paired replay. Freeze the same recorded W cell at 35.56 ms, overlay
// the real patch in one trial only, and use the production film kernel
// for both. Match incoming size, normal speed, position and energy.
kernel void restrike(device const Burn *burn,device Flight *records,device Pocket *gas,
                     device atomic_int *counts,device float4 *solid,device atomic_int *debit,
                     device Puff *mist,device FilmSample *trace,device Deposit *patches,
                     device atomic_int *cover,device float4 *coatings,device const float4 *damage,device const Facet *mesh,constant float *control,uint i [[thread_position_in_grid]]){
    if(i>0)return;
    Burn sample=burn[64];
    float3 q=sample.foot.xyz;
    int k=substrate(q,toolNormal(q));
    float r=.000080,speed=.46;
    float mass=round(volumeAt(r)*RHO*1.e13);
    float tick=sample.key.x+1.;
    patches[0]=Deposit{float4(q,burn[0].location.w),sample.load,
                        float4(sample.key.y,burn[0].key.x,sample.foot.w,sample.jet.w),damage[64],float4(0.,sqrt(control[4]*.5),0.,0.)};
    solid[k]=0.;
    for(int j=0;j<15;j++)atomic_store_explicit(counts+j,0,memory_order_relaxed);
    atomic_store_explicit(counts+6,2,memory_order_relaxed);
    for(int j=0;j<2;j++){
        atomic_store_explicit(cover,0,memory_order_relaxed);
        atomic_store_explicit(debit+k,0,memory_order_relaxed);
        atomic_store_explicit(counts+13,j,memory_order_relaxed);
        Flight f={};
        f.from.w=mass;
        f.current.w=r;
        f.tree.w=sample.jet.w;
        records[j]=f;
        Pocket d={};
        d.centre.w=-r/SCALE;
        d.source=float4(q,round(.23*mass));
        d.speed.w=-4.;
        d.clock=float4(tick-1.,speed,mass,0.);
        gas[NW*NB+j]=d;
        evolveFilm(records,j,gas,counts,solid,debit,mist,trace,sample.key.w,tick,patches,cover,coatings,mesh);
    }
}
