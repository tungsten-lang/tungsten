// Isolated chamber for regression tests and the high-speed insert.
// The setup specifies initial conditions only. Use the production kernels.
kernel void sprayFixture(device uint *counts,device Flight *flights,device Pocket *gas,
                         device float4 *grid,uint i [[thread_position_in_grid]]){
    if(i<NC)grid[i]=0.;
    if(i==0)counts[6]=15;
    if(i>=15)return;
    int pair=int(i)/2;
    float sign=(i%2)==0?-1.:1.;
    float radius=sign<0.?.00020:.00018;
    float combined=.00038;
    float speed=.48,angle=.15;
    if(pair==1)angle=.91;                     // grazing
    if(pair==2){speed=3.20;angle=.35;}       // high energy
    if(pair==3){speed=3.20;angle=1.02;}      // near miss
    if(pair==4){speed=-.48;angle=0.;}        // already separating
    if(pair==5){speed=3.20;angle=.86;}       // high shear
    float sep=combined*sqrt(max(0.,1.-angle*angle))+.45*STEP*abs(speed);
    if(pair==4)sep=.98*combined;
    float3 p=float3(-1.5+.45*float(pair),.8,1.28);
    p+=.5*sign*float3(sep,angle*combined,0.)/SCALE;
    float3 v=float3(-sign*.5*speed,0.,0.);
    if(i==14){                                // later rival for input 13
        p=float3(1.2,.8,1.28)+float3(.00080,0.,0.)/SCALE;
        v=float3(-.70,0.,0.);
    }
    int mass=int(round(volumeAt(radius)*RHO*1.e13));
    device Flight &f=flights[i];
    f.id=float4(float(i),7700.,0.,7800.);
    f.tree=float4(-1.,0.,0.,float(i+1));
    f.from=float4(p,float(mass));
    f.velocity=float4(v,float(mass)*(sign>0.?2.:1.));
    f.current.w=radius;
    placeDrop(gas[NW*NB+i],f);
}
