// Binary encounters between flying parcels. Predict on an immutable
// snapshot so a thread can never collide with a partially written product.
struct Sweep {
    float4 origin;   // initial world position, radius in metres
    float4 travel;   // displacement in metres, original flight slot
    float4 velocity; // unconstrained end velocity, stable branch seed
    float4 key;      // site, birth, generation, sibling
};
struct Encounter {
    float4 event;    // fractional tick, outcome, input slots A and B
    float4 products; // output slots (-1 if absent), count
    float4 centre;   // centre of mass, relative speed
    float4 axis;     // line of centres, normalized impact parameter
    float4 physics;  // We, Oh, relative kinetic energy J, lost mechanical energy J
    float4 radii;    // incoming radii, volume-equivalent combined radius, noise seed
    float4 a,b;      // incoming velocities and integer mass units
};
kernel void resetSweeps(device uint *counts,uint i [[thread_position_in_grid]]){
    if(i==0)counts[8]=0;
}
kernel void predictSpray(device atomic_int *counts,device const Flight *flights,device const Pocket *gas,
                         device Sweep *sweeps,device const float *time,uint i [[thread_position_in_grid]]){
    if(i>=LANES || int(i)>=atomic_load_explicit(counts+6,memory_order_relaxed))return;
    device const Flight &f=flights[i];
    float start=round(time[0]*180.);
    if(f.contact.w!=0. || f.id.w<=0. || f.id.w>start)return;
    Pocket drop=gas[NW*NB+i];
    if(drop.speed.w!=-2.)return;
    float3 p=drop.centre.xyz,v=drop.speed.xyz;
    float r=f.current.w;
    if(iron(localTool(p,pose(start/180.)))*SCALE<r*.999)return;
    float3 end=p;
    freeStep(end,v,r,STEP);
    int k=atomic_fetch_add_explicit(counts+8,1,memory_order_relaxed);
    sweeps[k]=Sweep{float4(p,r),float4((end-p)*SCALE,float(i)),float4(v,f.tree.w),
                    float4(f.id.xyz,f.tree.y)};
}
// Symmetric quadratic time of first contact. Reject departing pairs, even
// when they overlap at launch. Use the conjugate form near tangency.
float entry(Sweep a,Sweep b){
    float3 x=(b.origin.xyz-a.origin.xyz)*SCALE;
    float3 d=b.travel.xyz-a.travel.xyz;
    float gap=a.origin.w+b.origin.w;
    if(any(abs(x)>abs(d)+gap))return 2.;
    float approach=-dot(x,d);
    if(approach<=0.)return 2.;
    float c=dot(x,x)-gap*gap;
    if(c<=0.)return 0.;
    float disc=approach*approach-dot(d,d)*c;
    return disc<0.?2.:c/(approach+sqrt(disc));
}
// Coincident events must select the same pair across parallel replays.
bool precedes(Sweep a,Sweep b){
    if(a.velocity.w!=b.velocity.w)return a.velocity.w<b.velocity.w;
    for(int k=0;k<4;k++)if(a.key[k]!=b.key[k])return a.key[k]<b.key[k];
    for(int k=0;k<4;k++)if(a.origin[k]!=b.origin[k])return a.origin[k]<b.origin[k];
    return false;
}
bool airborne(Sweep s,float t,float start,device const float4 *grid){
    // Test both ends and the midpoint along the pre-contact path against
    // the moving die and liquid, including the radius of the drop.
    for(int k=0;k<=2;k++){
        float u=.5*float(k)*t;
        float3 p=s.origin.xyz+u*s.travel.xyz/SCALE;
        if(iron(localTool(p,pose((start+u)/180.)))*SCALE<.999*s.origin.w)return false;
        if(wetFraction(grid,p)>.485-1.8*s.origin.w/DX &&
           wetFraction(grid,p-outward(grid,p)*(s.origin.w/SCALE))>=.485)return false;
    }
    return true;
}
kernel void pairSpray(device const uint *counts,device const Sweep *sweeps,device float2 *choice,
                      device const float4 *grid,device const float *time,uint i [[thread_position_in_grid]]){
    if(i>=counts[8])return;
    Sweep a=sweeps[i];
    uint best=i;
    float at=2.,start=round(time[0]*180.);
    for(uint j=0;j<counts[8];j++){
        if(i==j)continue;
        Sweep b=sweeps[j];
        float t=entry(a,b);
        if(t>1. || t>at || (t==at && !precedes(b,sweeps[best])))continue;
        if(!airborne(a,t,start,grid) || !airborne(b,t,start,grid))continue;
        at=t;best=j;
    }
    choice[i]=float2(float(best),at);
}

float dropRadius(int mass){
    // Refine the Metal fast-math cube root so a large merged drop
    // round-trips to the integer mass ledger to within one unit.
    float cube=float(mass)*1.e-13/(4.1887902*RHO);
    float r=pow(cube,1./3.);
    return r+(cube/(r*r)-r)/3.;
}
float surfaceJ(float r){return 4.*PI_W*SIGMA*r*r;}
constant int MERGE=1, BOUNCE=2, BREAKUP=3;
// Collision map for animation. B=0 is head-on. Weak grazing contacts
// keep a film of gas. Viscosity and a large size disparity suppress
// separation. Stretching needs less inertia than head-on rebound breakup.
int collisionMode(float we,float oh,float B,float ratio){
    float drive=we*exp(-8.*oh)*4.*ratio/((1.+ratio)*(1.+ratio));
    if(drive>16.-8.*B*B && B<.985)return BREAKUP;
    if(B>=.985)return BOUNCE;
    if(B>.64+.19*smoothstep(0.,2.,drive) && we*(1.-B*B)<2.2)return BOUNCE;
    return MERGE;
}
// No centre-of-mass kinetic energy is available for deformation. All
// product velocities are relative to the barycentre until the final write.
kernel void collideSpray(device atomic_int *counts,device const Sweep *sweeps,device const float2 *choice,
                         device Flight *flights,device Pocket *gas,device Encounter *history,
                         device const float *time,uint i [[thread_position_in_grid]]){
    if(int(i)>=atomic_load_explicit(counts+8,memory_order_relaxed))return;
    uint j=uint(choice[i].x);
    if(j==i || uint(choice[j].x)!=i)return;
    Sweep a=sweeps[i],b=sweeps[j];
    if(!precedes(a,b))return;
    int ia=int(a.travel.w),ib=int(b.travel.w);
    device Flight &fa=flights[ia],&fb=flights[ib];
    device Pocket &da=gas[NW*NB+ia],&db=gas[NW*NB+ib];
    float t=choice[i].y;
    float3 pa=a.origin.xyz+t*a.travel.xyz/SCALE,pb=b.origin.xyz+t*b.travel.xyz/SCALE;
    float3 va=mix(da.speed.xyz,a.velocity.xyz,t),vb=mix(db.speed.xyz,b.velocity.xyz,t);
    float3 dv=vb-va;
    float speed=length(dv);
    if(speed<1.e-6)return;
    float3 n=length(pb-pa)>1.e-8?normalize(pb-pa):-dv/speed;
    float closing=-dot(dv,n);
    if(closing<=0.)return;
    float3 tangent=dv+closing*n;
    float B=saturate(length(tangent)/speed);
    int ma=int(fa.from.w),mb=int(fb.from.w),mass=ma+mb;
    int ha=int(fa.velocity.w),hb=int(fb.velocity.w),heat=ha+hb;
    float w=float(mb)/float(mass);
    float3 p=mix(pa,pb,w),v=mix(va,vb,w);
    float ra=a.origin.w,rb=b.origin.w,r=dropRadius(mass);
    float diameter=2.*min(ra,rb),shear=speed/diameter;
    float we=RHO*diameter*speed*speed/SIGMA;
    float oh=carotid(shear*shear)/sqrt(RHO*SIGMA*diameter);
    float ke=.5e-13*float(ma)*w*speed*speed;
    int mode=collisionMode(we,oh,B,min(ra,rb)/max(ra,rb));
    int m[3]={mass,0,0},h[3]={heat,0,0};
    float3 offset[3]={float3(0.),float3(0.),float3(0.)};
    float3 slip[3]={float3(0.),float3(0.),float3(0.)};
    float input=ke+surfaceJ(ra)+surfaceJ(rb);
    if(mode==BREAKUP){
        // Stretch two lobes apart around a central ligament bead. Pay
        // for all new area first. The bead stays in the barycentric frame.
        int bead=int(round(float(min(ma,mb))*(.08+.13*B)));
        int left=ma-int(round(float(bead)*(1.-w))),right=mass-left-bead;
        float rl=dropRadius(left),rr=dropRadius(right),rs=dropRadius(bead);
        float available=ke*exp(-10.*oh)+surfaceJ(ra)+surfaceJ(rb)-surfaceJ(rl)-surfaceJ(rr)-surfaceJ(rs);
        if(bead<1 || left<1 || right<1 || available<=0.)mode=MERGE;
        else{
            m[0]=left;m[1]=right;m[2]=bead;
            h[0]=int(round(float(heat)*float(left)/float(mass)));
            h[1]=int(round(float(heat-h[0])*float(right)/float(right+bead)));
            h[2]=heat-h[0]-h[1];
            float3 axis=normalize(tangent+n*(.5*closing));
            offset[0]=-axis*(rl+rs);offset[1]=axis*(rr+rs);
            float3 bias=(offset[0]*float(left)+offset[1]*float(right))/float(mass);
            for(int k=0;k<3;k++)offset[k]-=bias;
            float frac=float(right)/float(left+right);
            float3 relative=axis*sqrt(.94*available/(1.e-13*float(left)*frac));
            slip[0]=-frac*relative;slip[1]=(1.-frac)*relative;
        }
    }
    if(mode==BOUNCE){
        m[0]=ma;m[1]=mb;h[0]=ha;h[1]=hb;
        float restitution=exp(-11.*oh-.15*we*(1.-B*B));
        float3 relative=tangent+n*(closing*restitution);
        slip[0]=-w*relative;slip[1]=(1.-w)*relative;
        offset[0]=-w*(ra+rb)*n;offset[1]=(1.-w)*(ra+rb)*n;
    }
    int first=atomic_fetch_add_explicit(counts+6,mode,memory_order_relaxed);
    int event=atomic_fetch_add_explicit(counts+9,1,memory_order_relaxed);
    if(first+mode>int(LANES) || event>=int(LANES))return;
    float stamp=round(time[0]*180.)+max(.001,t);
    float seed=floor(siteSample(uint(a.velocity.w),uint(b.velocity.w))*8388608.);
    float loss=input;
    float4 slots=float4(-1.,-1.,-1.,float(mode));
    for(int k=0;k<mode;k++){
        int slot=first+k;
        slots[k]=float(slot);
        float radius=mode==BOUNCE?(k==0?ra:rb):dropRadius(m[k]);
        loss-=surfaceJ(radius)+.5e-13*float(m[k])*dot(slip[k],slip[k]);
        device Flight &out=flights[slot];
        out.id=float4(fa.id.xy,max(fa.id.z,fb.id.z),stamp);
        out.from=float4(p+offset[k]/SCALE,float(m[k]));
        out.velocity=float4(v+slip[k],float(h[k]));
        out.current.w=radius;
        out.tree=float4(float(ia),float(k),0.,floor(siteSample(uint(seed),uint(k))*8388608.));
        out.contact.xyz=out.from.xyz;
        placeDrop(gas[NW*NB+slot],out);
    }
    // For a glancing rebound the dissipated normal energy may be
    // smaller than an ulp of surface energy. Avoid subtracting those.
    if(mode==BOUNCE){
        float restit=exp(-11.*oh-.15*we*(1.-B*B));
        loss=.5e-13*float(ma)*w*closing*closing*(1.-restit*restit);
    }
    // Negative times terminate both inputs without touching the bath.
    fa.contact=float4(pa,-stamp);fb.contact=float4(pb,-stamp);
    fa.normal=float4(va,0.);fb.normal=float4(vb,0.);
    da.centre=0.;db.centre=0.;
    history[event]=Encounter{float4(stamp,float(mode),float(ia),float(ib)),slots,
        float4(p,speed),float4(n,B),float4(we,oh,ke,max(0.,loss)),
        float4(ra,rb,r,seed),float4(va,float(ma)),float4(vb,float(mb))};
}
