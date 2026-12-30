// Solid heat equation in the W's rest frame. All thermal exchanges use J,
// water masses use micrograms. The 3.04 mm solid cells stop above the collar.
// The cut through the handle is insulated. World positions use CELL as in flow.
constant int3 WS=int3(48,40,14), WO=int3(24,17,7);
constant int NW=48*40*14, NB=16, NV=32;
constant float DS=DX*2., AREA=DS*DS, CAP=19250.*150.*DS*AREA;
constant float CB=3594., KB=.52, START=37., BOIL=100., ROOM=22.;
constant float LATENT=2256400., HV=(LATENT+CB*(BOIL-START))*1.e-9;
constant float PARCEL=RHO*DX*DX*DX*.25e9;
// Subcell imperfections are material coordinates, fixed for the entire
// shot. They vary wetting film thickness, neck size and nucleation position.
float siteSample(uint site,uint channel){
    uint u=site*747796405u+channel*2891336453u+277803737u;
    u=((u>>((u>>28u)+4u))^u)*277803737u;
    return float((u>>22u)^u)*2.32830643654e-10;
}
float skinCapacity(uint i){
    return RHO*CB*AREA*mix(2.5e-6,15.e-6,siteSample(i,0));
}

constant float PI_W=3.14159265;
constant float SB=5.6703744e-8;
int node(int3 q){return q.x+48*(q.y+40*q.z);}
float3 nodePos(int i){return (float3(int3(i%48,(i/48)%40,i/1920)-WO)+.5)*(2.*CELL);}
bool inMetal(int3 q){return all(q>=0)&&all(q<WS);}
int toolNode(float3 q){return node(clamp(int3(floor(q/(2.*CELL)))+WO,int3(0),WS-1));}
float fourth(float a){return a*a*a*a;}
struct Pocket {
    float4 centre; // world xyz, gas mass in micrograms
    float4 speed;  // m/s xyz, surface drainage time in s, negative while immersed
    float4 clock;  // birth, detachment, exposure ticks, largest radius in m
    float4 source; // birth x/y, detachment speed m/s, remaining film thickness m
};
constant uint MAX_EVENTS=131072;
struct BubbleEvent {
    float4 ticks;   // 1800 Hz physical clock, final tick is rupture or collapse
    float4 source;  // birth x/y, site number, release speed
    float4 centre;  // terminal world position, last radius m
    float4 flow;    // local velocity m/s, peak radius m
    float4 vent;    // vented ug (zero for collapse), film m, gas m/s, opening time s
    float4 jet;     // outward normal, speed of focused liquid m/s
};
struct Puff {
    float4 centre; // world xyz, mass of added steam in micrograms
    float4 speed;  // m/s xyz, entrained dry air in micrograms
    float4 phase;  // K above room, condensate micrograms, radius m, age s
};
struct Record {
    float4 process; // evaporated, recondensed in liquid, vented (ug), merge count
    float4 counts;  // inception, detachment, collapse, rupture
    float4 path;    // mass in transit, summed ascent mm, rising samples above 1 mm, active
};
// State x is temperature change, so small heat fluxes survive float precision.
// y stores interfacial sensible energy. z and w integrate wet and dry losses.
kernel void initialiseHeat(device float4 *solid,device Pocket *bubbles,device Puff *gas,device Record *log,
                           device int4 *push,device atomic_uint *total,uint i [[thread_position_in_grid]]){
    if(i==0)atomic_store_explicit(total,0,memory_order_relaxed);
    if(i<NW){solid[i]=0.;log[i]=Record{};}
    if(i<NW*NB)bubbles[i]=Pocket{};
    if(i<NW*NV+MAX_EVENTS)gas[i]=Puff{};
    if(i<NC)push[i]=0;
}
kernel void resetHeat(device int4 *liquid,device int4 *contact,device int4 *push,device int *returns,
                      uint i [[thread_position_in_grid]]){
    if(i<NC){liquid[i]=0;push[i]=0;returns[i]=0;}
    if(i<NW)contact[i]=0;
}
int fluidCell(float3 x){return cellIndex(clamp(int3(x),int3(1),int3(NX-2,NY-2,NZ-2)));}
void addBin(device atomic_int *buf,int i,int v){
    atomic_fetch_add_explicit(buf+i,v,memory_order_relaxed);
}
kernel void contacts(device const float4 *X,device const float4 *V,device const float *time,
                     device atomic_int *liquid,device atomic_int *contact,device int *index,
                     uint i [[thread_position_in_grid]]){
    if(i>=NP)return;
    index[i]=-1;
    float3 x=X[i].xyz;
    if(x.y>NY-1.5)return;
    int j=fluidCell(x);
    addBin(liquid,j*4,1);
    if(V[i].w!=0.)addBin(liquid,j*4+1,int(round(V[i].w*1.e7)));
    addBin(liquid,j*4+3,int(round(X[i].w*4096.)));
    if(X[i].w<.23)return; // nonvolatile residue
    float3 q=localTool((x-CENTRE)*CELL,pose(time[0]+10.*STEP));
    float gap=iron(q);
    if(gap>1.47*CELL)return;
    // Project the contact patch one half-cell below the milled surface.
    float3 core=q-toolNormal(q)*(gap+1.48*CELL);
    int3 c=int3(floor(core/(2.*CELL)))+WO;
    if(!inMetal(c))return;
    int k=node(c);
    if(iron(nodePos(k))>0.)return;
    index[i]=k;
    addBin(contact,k*4,1);
    addBin(contact,k*4+1,int(round(V[i].w*1.e7)));
    addBin(contact,k*4+3,int(round(X[i].w*4096.)));
}
float liquidTemperature(int4 b){
    return START+float(b.y)*1.e-7*4096./(CB*PARCEL*1.e-9*max(1.,float(b.w)));
}
// Bromley horizontal-cylinder film coefficient with vapour properties
// approximated at the mean film temperature. 19.3 mm stroke diameter.
// Transition to a wet Newton boundary as the film loses stability.
float filmFlux(float wall,float surface){
    float excess=max(0.,wall-BOIL);
    float Tf=373.15+.5*excess;
    float rv=101325./(461.52*Tf);
    float kv=.025*pow(Tf/373.15,1.24);
    float mu=1.23e-5*pow(Tf/373.15,1.05);
    float L=LATENT+.4*2090.*excess;
    float h=.62*pow(kv*kv*kv*rv*(RHO-rv)*GRAV*L/(mu*.0193*max(1.,excess)),.25);
    float radiation=.16*SB*(fourth(wall+273.15)-fourth(surface+273.15));
    return max(0.,mix(2900.,h,smoothstep(180.,290.,wall))*(wall-surface)+radiation);
}
kernel void conduct(device const float4 *old,device float4 *out,device const int4 *contact,
                    device float4 *exchange,device const float *time,uint i [[thread_position_in_grid]]){
    if(i>=NW)return;
    float3 q=nodePos(i);
    exchange[i]=0.;
    if(iron(q)>0.){out[i]=0.;return;}
    float4 s=old[i];
    float wall=time[1]+s.x;
    int3 c=int3(i%48,(i/48)%40,i/1920);
    float dQ=0.,exposed=0.;
    for(int k=0;k<6;k++){
        int3 h=c;h[k/2]+=k%2==0?1:-1;
        if(!inMetal(h))continue;
        int j=node(h);
        if(iron(nodePos(j))>0.){exposed+=1.;continue;}
        // Symmetric face conductance. IAEA table for hot tungsten.
        float K=clamp(113.-.022*(time[1]+273.15+.5*(old[j].x+s.x)-1200.),100.,155.);
        dQ+=K*DS*STEP*(old[j].x-s.x);
    }
    int4 wet=contact[i];
    float A=AREA*min(1.,float(wet.x)/20.);
    float dryA=max(0.,.73*exposed*AREA-A);
    float air=STEP*dryA*(10.*(wall-ROOM)+.16*SB*(fourth(wall+273.15)-fourth(ROOM+273.15)));
    float Q=0.;
    if(wet.x>0){
        float capacity=skinCapacity(i);
        float skin=START+s.y/capacity;
        float bulk=liquidTemperature(wet);
        float3 a=pose(time[0]);
        float slip=length(toolSpeed(q,a,pose(time[0]+10.*STEP)));
        // Forced convection perturbs the insulating film as the W moves.
        float Fr=slip*slip/(GRAV*.0193);
        float sweep=pow(1.+Fr,.25);
        Q=STEP*A*filmFlux(wall,skin)*sweep;

        // Thin wetting layer. Conduction across a subgrid thermal boundary
        // layer warms the bulk. Excess heat replaces and vaporises liquid.
        float sensible=STEP*A*(KB/mix(.00023,.00064,siteSample(i,1)))*max(0.,skin-bulk);
        float energy=s.y+Q-sensible;
        float latent=max(0.,energy-capacity*(BOIL-START));
        float dm=min(latent/HV,PARCEL*.004*float(wet.x));
        s.y=energy-dm*HV;
        exchange[i]=float4(sensible/float(wet.x),dm/float(wet.x),dm,A);
    }
    s.x+=(dQ-air-Q)/CAP;
    s.z+=Q;s.w+=air;
    out[i]=s;
}
// Local liquid finite volumes exchange equal and opposite heat. Parcel
// advection transports the remaining enthalpy with the FLIP velocities.
kernel void diffuseBlood(device const int4 *bins,device float *diffusion,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    int4 a=bins[i];
    if(a.x==0){diffusion[i]=0.;return;}
    float t=liquidTemperature(a),flux=0.;
    for(int k=0;k<6;k++){
        int4 b=bins[i+(k%2==0?-1:1)*JUMP[k/2]];
        if(b.x>0)flux+=KB*DX*STEP*(liquidTemperature(b)-t);
    }
    diffusion[i]=flux/float(a.x);
}
kernel void receiveHeat(device float4 *X,device float4 *V,device const int *index,
                        device const float4 *exchange,device const int4 *bins,
                        device const float *diffusion,device const int *returns,device const int2 *trade,uint i [[thread_position_in_grid]]){
    if(i>=NP||X[i].y>NY-1.5)return;
    int j=fluidCell(X[i].xyz),k=index[i];
    float back=float(returns[j])*1.e-5/float(max(1,bins[j].x));
    float2 a=k>=0?exchange[k].xy:float2(0.);
    // Mass and sensible heat exchange with the subgrid spray in this
    // cell. The same marker population was counted in contacts().
    float2 net=float2(trade[j])*float2(1.e-4,1.e-9)/float(max(1,bins[j].x));
    X[i].w+=(back-a.y+net.x)/PARCEL;
    V[i].w+=a.x+back*HV+diffusion[j]+net.y;
}
// Gas pockets share an attachment site, then move independently. A slot
// remains attached until lift + drag overcome the neck's capillary force.
float gasRadius(float mass,float y){
    float pressure=101325.+RHO*GRAV*max(0.,-y*SCALE);
    float volume=mass*1.e-9*(461.52*373.15)/pressure;
    float r=pow(max(0.,.238732415*volume),1./3.);
    return r*pow(pressure/(pressure+2.*SIGMA/max(1.e-6,r)),1./3.);
}
float volumeAt(float radius){return 4.1887902*radius*radius*radius;}
float fillAt(device const float4 *grid,float3 p){
    float3 x=p/CELL+CENTRE-.5;
    if(any(x<0.)||any(x>=float3(NX-1,NY-1,NZ-1)))return 0.;
    int j=cellIndex(int3(x));
    float sum=0.;
    for(int k=0;k<8;k++){
        float w=grid[j+corner(k)].w;
        sum+=weight(k,fract(x))*(w<0.?1.:saturate(w));
    }
    return sum;
}
int dropCell(device const int4 *bins,float3 x){
    int j=fluidCell(x);
    if(bins[j].x>0)return j;
    for(int k=0;k<6;k++){
        int neighbour=j+(k%2==0?-1:1)*JUMP[k/2];
        if(bins[neighbour].x>0)return neighbour;
    }
    return -1;
}
// Volume growth enters the divergence constraint. Drag, cap retraction
// and a collapsing cavity's upward jet enter the momentum predictor.
void displace(device atomic_int *push,float3 x,float dv,float3 force){
    if(any(x<2.)||any(x>float3(NX-2,NY-2,NZ-2)))return;
    int j=cellIndex(int3(x));
    for(int z=-1;z<=1;z++)for(int y=-1;y<=1;y++)for(int k=-1;k<=1;k++){
        int a=(j+z*ZS+y*NX+k)*4;
        float w=(k==0?.50:.25)*(z==0?.50:.25)*(y==0?.50:.25);
        int4 v=int4(round(1.e6*w*float4(force,dv)));
        for(int h=0;h<4;h++)addBin(push,a+h,v[h]);
    }
}
// One thread owns an entire site, so transfers between attached and
// detached pockets and the vent queue never need unordered slot allocation.
kernel void nucleate(device const float4 *exchange,device const float4 *grid,device const float4 *pic,
                     device const int4 *bins,device Pocket *allGas,device Puff *mist,device Record *ledger,
                     device atomic_int *push,device const float *time,device atomic_int *returns,
                     device BubbleEvent *events,device atomic_uint *total,uint i [[thread_position_in_grid]]){
    if(i>=NW)return;
    Record rec=ledger[i];
    float fresh=exchange[i].z;
    if(fresh==0. && rec.path.x==0.)return;
    float3 a=pose(time[0]),b=pose(time[0]+10.*STEP);
    float3 centre=nodePos(i),normal=toolNormal(centre);
    float3 grain=float3(siteSample(i,2),siteSample(i,3),siteSample(i,4))-.5;
    centre+=2.2*CELL*(grain-normal*dot(grain,normal));
    normal=toolNormal(centre);

    float3 foot=centre-normal*iron(centre);
    float3 wall=rotateOut(foot,b)+float3(0,b.z,0),n=rotateOut(normal,b);
    float3 toolV=toolSpeed(foot,a,b);
    float size=siteSample(i,5);
    float neck=.00009+.0019*size*size;

    float tick=round(time[0]*180.)+1.;
    device Pocket *slots=allGas+i*NB;
    if(fresh>0. && slots[0].centre.w==0.){
        slots[0].centre=float4(wall,0.);
        slots[0].speed=float4(toolV,-1.);
        slots[0].clock=float4(tick,0,0,0);
        slots[0].source=float4(wall.xy,0,0);
        rec.counts.x+=1.;
    }
    rec.process.x+=fresh;
    int spare=-1;
    rec.path.x=0.;rec.path.w=0.;
    for(int h=NB-1;h>=0;h--){
        Pocket pocket=slots[h];
        float m=pocket.centre.w;
        if(m<=0. && (h!=0||fresh==0.)){spare=h;continue;}
        float3 p=pocket.centre.xyz;
        float3 v=pocket.speed.xyz;
        float drain=pocket.speed.w;
        float oldR=gasRadius(m,p.y);
        float3 lastPos=p;
        bool attached=h==0;
        if(attached)m+=fresh;
        float r=gasRadius(m,p.y), vol=volumeAt(r);
        pocket.clock.w=max(pocket.clock.w,r);
        float3 x=p/CELL+CENTRE;
        float4 u=gatherFlow(pic,x);
        float3 liquidV=u.xyz/max(.12,u.w);
        float3 rel=liquidV-v;
        float cd=.72;
        float drag=.5*RHO*cd*PI_W*r*r*length(rel);
        float lift=(RHO-.598)*vol*GRAV;
        float3 reaction=0.;
        if(attached){
            p=wall+n*(r*.86/SCALE);
            v=toolV;
            // A small wet neck can also peel when the site runs dry.
            float peel=length(float3(0.,lift,0.)+drag*rel);
            if(spare>0 && (peel>PI_W*SIGMA*neck||fresh<=0.||(r>.00115&&fillAt(grid,p+float3(0,r/SCALE,0))<.30))){
                rec.counts.y+=1.;
                attached=false;
                v=toolV+n*.043;
                pocket.clock.y=tick;pocket.source.z=length(v-liquidV);
            }
        }else{
            // Half the displaced liquid mass acts as added inertia.
            float added=.5*RHO*vol+m*1.e-9;
            float3 prev=p;
            v+=(rel*drag+float3(0,lift,0))*(STEP/(added+STEP*drag));
            reaction=(v-liquidV)*(drag*STEP/(RHO*DX*DX*DX));
            p+=v*(STEP/SCALE);
            float3 q=localTool(p,b);
            float gap=iron(q);
            if(gap<r/SCALE){
                float3 axis=rotateOut(toolNormal(q),b);
                p+=axis*(r/SCALE-gap);
                v+=axis*max(0.,dot(toolSpeed(q,a,b)-v,axis));
            }
            rec.path.y+=max(0.,(p.y-prev.y)*SCALE*1000.);
            if(v.y>0. && p.y>wall.y+CELL)rec.path.z+=1.;
        }
        float3 top=p+float3(0,r/SCALE,0);
        float cover=fillAt(grid,top);
        x=p/CELL+CENTRE;
        int recipient=dropCell(bins,x);
        bool burst=false;
        float3 axis=float3(0.,1.,0.);
        float R=max(.00005,r);
        float tau=sqrt(RHO*R*R*R/SIGMA), capSpeed=R/tau;
        float slip=length(v-liquidV);
        float shear=(capSpeed+slip)/R;
        float oh=carotid(shear*shear)/sqrt(RHO*SIGMA*R);
        float film=0.,exitSpeed=0.,opening=0.,focus=0.;
        if(!attached){
            // A wave can bury a cap again. Rewet it before allowing another
            // drainage cycle. Sample the lower pole for large bubbles.
            if(cover>.66 && recipient>=0){drain=-1.;pocket.clock.z=0.;}
            if(cover<.38||drain>=0.||recipient<0){
                float3 slope;
                for(int d=0;d<3;d++){
                    float3 delta=0.;delta[d]=CELL*.63;
                    slope[d]=fillAt(grid,top-delta)-fillAt(grid,top+delta);
                }
                axis=normalize(slope+float3(0.,.36+max(0.,-slope.y),0.));
                top=p+axis*(r/SCALE);
                bool wet=recipient>=0 || fillAt(grid,p-axis*(r/SCALE))>.18;
                if(drain<0.){
                    pocket.clock.z=tick;
                    pocket.source.w=clamp(R*.008,1.2e-6,11.e-6)*(.76+.47*siteSample(i,8));
                    drain=0.;
                }
                // Mobile-interface thin-film closure. Capillary drainage is
                // slowed by viscosity and accelerated by tangential strain.
                float stretch=length(rel-axis*dot(rel,axis))/R;
                float rate=1.74/(tau*(1.+6.*oh))+.36*stretch;
                float critical=(.21+.24*siteSample(i,9))*1.e-6;
                drain+=STEP;
                film=max(critical,pocket.source.w*exp(-rate*STEP));
                pocket.source.w=film;
                float vn=dot(v-liquidV,axis);
                v-=axis*vn*(1.-exp(-4.*STEP/tau));
                if(film<=critical || !wet){
                    burst=true;
                    // Two free surfaces pull the opening rim (Taylor-Culick).
                    float rim=sqrt(2.*SIGMA/(RHO*film));
                    opening=1.57*r/rim;
                    focus=wet ? 2.55*capSpeed*exp(-10.*oh)*smoothstep(.00026,.00095,r) : 0.;
                }
            }else if(recipient>=0){
                // Conduction-limited subcooled collapse in the cold bath.
                // Return both the condensed mass and its enthalpy locally.
                float cold=max(0.,BOIL-liquidTemperature(bins[recipient]));
                float htc=KB/max(.00010,r);
                float back=min(m,htc*4.*PI_W*r*r*cold*STEP/HV);
                if(back>.997*m)back=m;
                addBin(returns,recipient,int(round(back*1.e5)));
                rec.process.y+=back;m-=back;
                if(m<=0.)rec.counts.z+=1.;
            }
        }
        if(burst){
            // Gas released at the cap becomes a hot, initially undiluted puff.
            int j=i*NV+(int(rec.counts.w)%NV);
            // At capacity, mix into the closest existing parcel. Preserve
            // both water and dry air, enthalpy and linear momentum.
            if(mist[j].centre.w>0.){
                float minimum=1.e8;
                for(int q=0;q<NV;q++){
                    float3 d=mist[i*NV+q].centre.xyz-top;
                    if(dot(d,d)<minimum){j=i*NV+q;minimum=dot(d,d);}
                }
                rec.process.w+=1.;
            }

            float3 ventDir=normalize(axis+.18*liquidV);
            // A portion of the Laplace pressure head drives the gas out.
            exitSpeed=min(2.8,.116*sqrt(4.*SIGMA/(.598*max(.0001,r))));
            float3 jetV=v*.52+ventDir*exitSpeed;
            float prior=mist[j].centre.w+mist[j].speed.w*1.008;
            float fraction=m/(prior+m);
            mist[j].centre=float4(mix(mist[j].centre.xyz,top,fraction),mist[j].centre.w+m);
            mist[j].speed.xyz=mix(mist[j].speed.xyz,jetV,fraction);
            mist[j].phase=float4(100.-ROOM,0.,max(r,mist[j].phase.z),0.);

            rec.process.z+=m;rec.counts.w+=1.;
        }
        if(burst || m<=0.){
            uint id=atomic_fetch_add_explicit(total,1u,memory_order_relaxed);
            if(id<MAX_EVENTS){
                BubbleEvent e;
                e.ticks=float4(pocket.clock.xyz,tick);
                e.source=float4(pocket.source.xy,float(i),pocket.source.z);
                e.centre=float4(p,r);
                e.flow=float4(liquidV,pocket.clock.w);
                e.vent=float4(m,film,exitSpeed,opening);
                e.jet=float4(axis,focus);
                events[id]=e;
            }
            m=0.;
        }
        // Air above the pool accommodates the vanished gas on rupture.
        float dV=burst?0.:(volumeAt(gasRadius(m,p.y))-volumeAt(oldR))/(DX*DX*STEP);
        // Displace liquid at the leading side of a moving pocket. The
        // opposite volume at its trailing side fills the wake.
        float3 step=(p-lastPos)/CELL;
        float dist=length(step);
        if(dist>.003 && oldR>0.){
            float swept=min(1.12,PI_W*oldR*oldR*dist/(DX*STEP));
            float3 delta=step*(max(.70,r/DX)/dist);
            displace(push,x+delta,swept,float3(0.));
            displace(push,x-delta,-swept,float3(0.));
        }
        displace(push,x,clamp(dV,-1.2,1.2),clamp(reaction,-.52,.52));

        int dst=(!attached && h==0)?spare:h;
        if(dst!=h)slots[h]=Pocket{};
        slots[dst]=pocket;
        slots[dst].centre=float4(p,m);
        slots[dst].speed=float4(v,drain);
        if(m<=0.)spare=dst;
        else {rec.path.x+=m;rec.path.w+=1.;}
    }
    ledger[i]=rec;
}
// Independent reduction of component inventories. V.w is sensible heat
// carried by the remaining liquid, measured relative to its initial state.
kernel void weigh(device const float4 *solid,device const Record *ledger,device const Pocket *bubbles,
                  device const Puff *mist,device const float4 *V,device float4 *stats,
                  uint id [[thread_position_in_grid]]){
    if(id>=256)return;
    float4 Q=0.,mass=0.,events=0.,clouds=0.,motion=0.;
    for(int i=id;i<NW;i+=256){
        float4 s=solid[i];
        Q+=float4(-s.x*CAP,s.y,s.z,s.w);
        mass+=ledger[i].process;
        events+=ledger[i].counts;
        motion.xy+=ledger[i].path.yz;
        motion.z=max(motion.z,-s.x);
    }
    for(int i=id;i<NW*NB;i+=256)clouds.x+=bubbles[i].centre.w;
    for(int i=id;i<NW*NV+MAX_EVENTS;i+=256){
        // Independent moist enthalpy audit, including entrained air.
        float m=mist[i].centre.w,dry=mist[i].speed.w,drop=mist[i].phase.y;
        float rise=mist[i].phase.x,T=rise+ROOM;
        float q=dry*(1006.+.008*2010.)*rise+m*2010.*(T-100.);
        motion.w+=abs(q-drop*(LATENT+2170.*(100.-T)))*1.e-9;
        clouds.y+=m;

        clouds.z+=mist[i].phase.y;
    }
    for(int i=id;i<NP;i+=256)clouds.w+=V[i].w;
    stats[id*5]=Q;stats[id*5+1]=mass;stats[id*5+2]=events;
    stats[id*5+3]=clouds;stats[id*5+4]=motion;
}

// A cap retracts in a fraction of a tick. Integrate each lobe of its
// impulse over the step, so even a substep collapse has the right weight.
float bellIntegral(float a,float b,float lo,float hi){
    return smoothstep(lo,hi,b)-smoothstep(lo,hi,a);
}
float capTime(float r){return sqrt(RHO*r*r*r/SIGMA);}
kernel void recoil(device const BubbleEvent *events,device const uint *total,device const float *time,
                   device atomic_int *push,uint i [[thread_position_in_grid]]){
    if(i>=min(total[0],MAX_EVENTS))return;
    BubbleEvent e=events[i];
    if(e.jet.w<=0.)return;
    float age=(round(time[0]*180.)+1.-e.ticks.w)*STEP;
    float r=e.centre.w,tau=capTime(r);
    float a=(age-e.vent.w)/tau,b=a+STEP/tau;
    if(a>=2.6)return;
    float rim=bellIntegral(a,b,0.,.48);
    float sink=bellIntegral(a,b,.09,1.11);
    float jet=bellIntegral(a,b,1.11,1.84);
    float settle=bellIntegral(a,b,1.84,2.6);
    float3 n=e.jet.xyz;
    float3 x=(e.centre.xyz+e.flow.xyz*age/SCALE)/CELL+CENTRE;
    if(any(x<2.)||any(x>float3(NX-2,NY-2,NZ-2)))return;
    // The central column and annulus exchange equal/opposite momentum.
    // Capillary speed sets the scale, diluted by the displaced cell mass.
    float impulse=e.jet.w*min(1.,volumeAt(r)/(DX*DX*DX));
    int centre=cellIndex(int3(x));
    for(int k=0;k<6;k++){
        int offset=JUMP[k/2]*(k%2==0?1:-1);
        float3 d=0.;d[k/2]=k%2==0?1.:-1.;
        float3 radial=d-dot(d,n)*n;
        float3 kick=(.34*rim-.28*sink)*radial+
                    (.39*sink-.95*jet+.18*settle)*n*dot(radial,radial);
        int3 units=int3(round(1.e6*impulse*.25*kick));
        for(int h=0;h<3;h++){
            addBin(push,4*(centre+offset)+h,units[h]);
            addBin(push,4*centre+h,-units[h]);
        }
    }
}

kernel void clearRelief(device int *relief,uint i [[thread_position_in_grid]]){
    if(i<NC)relief[i]=0;
}
// Sub-cell reconstruction of the same stages. This only refines the
// optical isosurface, never adds water or thermal energy to the solver.
kernel void resolveCaps(device const BubbleEvent *events,device const uint *total,device const float *time,
                         device atomic_int *delta,uint i [[thread_position_in_grid]]){
    if(i>=MAX_EVENTS)return;
    if(i>=total[0])return;
    BubbleEvent e=events[i];
    if(e.jet.w<=0.)return;
    float r=e.centre.w,tau=capTime(r);
    float age=(round(time[0]*180.)-e.ticks.w)*STEP;
    float u=max(0.,age-e.vent.w)/tau;
    float3 n=e.jet.xyz;
    float3 p=e.centre.xyz+(age*e.flow.xyz+.38*r*n)/SCALE;
    if(u>3.7)return;
    float3 x=p/CELL+CENTRE;
    float scale=max(.68,r/DX);
    int span=min(9,int(ceil(3.8*scale)));
    for(int z=-span;z<=span;z++)for(int y=-span;y<=span;y++)for(int k=-span;k<=span;k++){
        int3 c=int3(x)+int3(k,y,z);
        if(boundary(c))continue;
        float3 d=(float3(c)+.5-x)/scale;
        float v=dot(n,d);
        float radial=sqrt(max(0.,dot(d,d)-v*v));
        float ring=radial-.94-.75*u;
        float wave=exp(-6.*ring*ring-.86*u-1.4*v*v);
        float bowl=exp(-1.5*radial*radial-.97*v*v)*(1.-smoothstep(.32,1.49,u));
        float column=exp(-3.5*radial*radial-1.2*(v-.55)*(v-.55))*smoothstep(.94,1.62,u)*(1.-smoothstep(1.75,2.54,u));
        float offset=(.33*wave-.91*bowl+.93*column)*min(1.,r/DX);
        int value=int(round(offset*65536.));
        if(value!=0)addBin(delta,cellIndex(c),value);
    }
}
kernel void relief(device float *field,device const int *delta,uint i [[thread_position_in_grid]]){
    if(i<NC)field[i]=saturate(field[i]+clamp(float(delta[i])/65536.,-.85,.9));
}
