// Entraining moist thermals. Each vented bubble contributes one parcel,
// with a conserved mass of added water. Condensation releases latent heat.
// Absolute air humidity is specified per kg of dry air at one atmosphere.
constant float HUM=.008, CPA=1006., CPV=2010., CPW=4180.;
constant float3 AC=float3(64,17,52);
constant float ADX=1.5*DX;
constant int NA=128*116*104;
int airIndex(int3 c){return c.x+128*(c.y+116*c.z);}
bool inAir(int3 c){return all(c>=0)&&all(c<int3(128,116,104));}
float satHumidity(float T){
    float p=611.21*exp((18.678-T/234.5)*(T/(257.14+T)));
    return .62198*p/max(1.,101325.-p);
}
float fogFraction(float T,float ratio){
    return saturate(1.-max(0.,satHumidity(T)-HUM)/max(1.e-12,ratio));
}
float2 equilibrium(float mass,float dry){
    if(dry<.00001)return float2(100.-ROOM,0.);
    float ratio=mass/dry, heat=CPA+HUM*CPV;
    float elevation=(100.-ROOM)*ratio*CPV/(heat+ratio*CPV);
    float lo=ROOM+elevation,hi=100.;

    if(fogFraction(lo,ratio)==0.)return float2(elevation,0.);
    for(int k=0;k<14;k++){
        float t=.5*(lo+hi);
        float demand=heat*(t-ROOM)+ratio*CPV*(t-100.);
        float L=LATENT+(CPW-CPV)*(100.-t);
        if(demand>ratio*fogFraction(t,ratio)*L)hi=t;else lo=t;
    }
    float T=.5*(lo+hi);
    // Close the enthalpy balance even in the very humid limit.
    float cond=(heat*(T-ROOM)+ratio*CPV*(T-100.))/(LATENT+(CPW-CPV)*(100.-T));
    return float2(T-ROOM,clamp(dry*cond,0.,mass));
}
kernel void clearAir(device int4 *grid,uint i [[thread_position_in_grid]]){
    if(i<NA)grid[i]=0;
}
kernel void entrain(device const Puff *mist,device atomic_int *grid,uint i [[thread_position_in_grid]]){
    if(i>=NW*NV+MAX_EVENTS||mist[i].centre.w<=0.)return;
    Puff p=mist[i];
    int3 c=int3(floor(p.centre.xyz*(SCALE/ADX)+AC));
    if(!inAir(c))return;
    int j=airIndex(c)*4;
    int4 total=int4(round(float4(p.speed.xyz,1.)*(p.centre.w+p.speed.w)*32.));
    for(int k=0;k<4;k++)addBin(grid,j+k,total[k]);
}
kernel void steam(device Puff *mist,device const int4 *grid,device const float *time,
                  uint i [[thread_position_in_grid]]){
    if(i>=NW*NV+MAX_EVENTS||mist[i].centre.w<=0.)return;
    Puff p=mist[i];
    float3 x=p.centre.xyz,v=p.speed.xyz;
    float dry=p.speed.w,m=p.centre.w,r=p.phase.z;
    float3 wind=0., rotation=0.;float count=0.;
    int3 c=int3(floor(x*(SCALE/ADX)+AC));
    for(int k=0;k<7;k++){
        int3 j=c;if(k<6)j[k/2]+=k%2==0?-1:1;
        if(inAir(j)){
            float4 g=float4(grid[airIndex(j)]);
            wind+=g.xyz;count+=g.w;
            // Neighbouring jets generate local shear. Estimate the ambient
            // vorticity from centred differences of the momentum field.
            rotation+=cross(float3(j-c),g.xyz/(g.w+4300.))/(2.*ADX);

        }
    }
    wind/=max(1.,count);
    float bulk=1.19;
    float speed=length(v-.58*wind*min(1.,count/17000.));
    float dAir=STEP*bulk*4.*PI_W*r*r*.075*(.043+speed)*1.e9;
    float previous=m+dry*(1.+HUM);
    dry+=dAir;
    float2 eq=equilibrium(m,dry);
    float vap=m-eq.y+HUM*dry;
    float vol=1.e-9*(dry*287.05+vap*461.52)*(eq.x+ROOM+273.15)/101325.;
    float mass=m+dry*(1.+HUM);
    float lift=GRAV*(bulk*vol*1.e9-mass)/(mass+.5*bulk*vol*1.e9);
    // An updraft entrains ambient air along the hot vertical strokes.
    // Free-convection velocity scale with expansion at film temperature.
    float3 b=pose(time[0]+10.*STEP),q=localTool(x,b);
    float gap=iron(q);
    float plume=exp(-max(0.,gap)*SCALE/.014);
    float gPrime=GRAV*max(0.,time[1]-ROOM)/(273.15+time[1]);
    float rise=.74*sqrt(gPrime*clamp(x.y*SCALE+.015,.015,.11));
    float3 ambient=wind*min(.67,count/(count+26000.));
    ambient.y+=plume*rise;

    v=mix(ambient,v,previous/mass)+float3(0.,STEP*lift,0.);
    v+=STEP*11.*(wind-v);
    // Transverse lift on the entraining jet. Rotate the slip vector so
    // this term cannot add kinetic energy in the ambient frame.
    float omega=length(rotation);
    if(omega>.01){
        float3 axis=rotation/omega;
        float angle=min(.065,STEP*.38*omega);
        float3 slip=v-ambient;
        v=ambient+slip*cos(angle)+cross(axis,slip)*sin(angle)
          +axis*dot(axis,slip)*(1.-cos(angle));
    }

    x+=v*(STEP/SCALE);
    r=pow(max(1.e-18,.238732415*vol),1./3.);
    q=localTool(x,b);gap=iron(q);
    if(gap<r*.48/SCALE){
        float3 n=rotateOut(toolNormal(q),b);
        x+=n*(r*.48/SCALE-gap);
        v+=n*max(0.,dot(toolSpeed(q,pose(time[0]),b)-v,n));
    }
    mist[i].centre=float4(x,m);
    mist[i].speed=float4(v,dry);
    mist[i].phase=float4(eq,r,p.phase.w+STEP);
}
// Reconstruct optical extinction only from condensed droplets. Saturated
// invisible vapour contributes no white colour. Normalised 3D kernels.
kernel void scatterMist(device const Puff *mist,device atomic_int *grid,uint i [[thread_position_in_grid]]){
    if(i>=NW*NV+MAX_EVENTS||mist[i].phase.y<=0.)return;
    Puff p=mist[i];
    float3 x=p.centre.xyz*(SCALE/ADX)+AC-.5;
    float spread=max(.65,p.phase.z*.245/ADX);
    float3 axis=normalize(float3(.0001,.0001,0)+p.speed.xyz);
    float stretch=1.+min(1.55,length(p.speed.xyz)*3.2);

    int range=min(19,int(ceil(2.6*spread*stretch)));
    float factor=p.phase.y*1.e-9/(15.74961*stretch*pow(spread*ADX,3.));
    if(!inAir(int3(x)))return;
    for(int z=-range;z<=range;z++)for(int y=-range;y<=range;y++)for(int k=-range;k<=range;k++){
        int3 j=int3(x)+int3(k,y,z);
        float3 dx=(float3(j)-x)/spread;
        dx-=axis*dot(dx,axis)*(1.-1./stretch);
        float a=dot(dx,dx);
        if(inAir(j) && a<6.76)addBin(grid,airIndex(j),int(round(1.e8*factor*exp(-.5*a))));
    }
}
float mistDensity(device const int *grid,float3 x){
    int3 j=int3(floor(x));
    if(!inAir(j)||!inAir(j+1))return 0.;
    int i=airIndex(j);
    float3 f=fract(x);
    float a=mix(mix(float(grid[i]),float(grid[i+1]),f.x),mix(float(grid[i+128]),float(grid[i+129]),f.x),f.y);
    i+=128*116;
    float b=mix(mix(float(grid[i]),float(grid[i+1]),f.x),mix(float(grid[i+128]),float(grid[i+129]),f.x),f.y);
    return 1.e-8*mix(a,b,f.z);
}
float3 fogged(float3 col,float3 eye,float3 dir,float stop,device const int *grid){
    float begin=max(0.,(eye.z-1.94)/max(.01,-dir.z));
    float end=min(stop,(eye.z+1.94)/max(.01,-dir.z));
    float3 scatter=0.;
    float T=1.;
    float step=ADX/SCALE;
    float3 p=(eye+(begin+.5*step)*dir)*(SCALE/ADX)+AC-.5;
    for(int k=0;k<164 && begin+float(k)*step<end;k++,p+=dir){
        float water=1030.*mistDensity(grid,p);
        float soot=6800.*mistDensity(grid+NA,p);
        float extinction=water+soot;
        if(extinction<.000001)continue;
        float transmission=exp(-extinction*ADX);
        float3 x=(p-AC+.5)*(ADX/SCALE);
        float light=exp(-1.6*(abs(x.z)+.66*abs(x.y)+.22*abs(x.x)));
        float3 shade=mix(float3(.52,.61,.73),float3(1.,.68,.51),light);
        shade=mix(shade,float3(.047,.043,.056)*(.45+.55*light),soot/extinction);
        scatter+=shade*T*(1.-transmission);
        T*=transmission;
        if(T<.004)break;
    }
    return col*T+scatter;
}

// Dry aerosol shares the velocity grid with the steam but never adds
// water or condenses. Retain the material inventory outside the lens.
kernel void carrySmoke(device Fume *cloud,device const uint *counts,device const int4 *grid,
                       device const float *time,uint i [[thread_position_in_grid]]){
    if(i>=min(counts[14],MAX_EVENTS))return;
    Fume f=cloud[i];
    if(f.pos.w<=0.)return;
    float3 pos=f.pos.xyz,v=f.wind.xyz;
    float radius=f.spread.x;
    int3 c=int3(floor(pos*(SCALE/ADX)+AC));
    float4 wind=0.;
    for(int j=0;j<7;j++){
        int3 cell=c;
        if(j<6)cell[j/2]+=j%2==0?1:-1;
        if(inAir(cell))wind+=float4(grid[airIndex(cell)]);
    }
    float3 a=pose(time[0]),b=pose(time[0]+10.*STEP),q=localTool(pos,b);
    float gap=iron(q)*SCALE;
    float boundaryLayer=exp(-max(0.,gap)/.009);
    float3 axis=rotateOut(toolNormal(q),b);
    float3 air=wind.xyz/(wind.w+19000.)+boundaryLayer*(.23*toolSpeed(q,a,b)+float3(0.,.31,0.));
    float rise=GRAV*f.wind.w/(295.15+f.wind.w);
    v+=STEP*(float3(0.,rise,0.)+52.*(air-v));
    float next=sqrt(radius*radius+STEP*(1.8e-5+.09*radius*length(v-air)));
    f.wind.w*=pow(radius/next,3.);
    pos+=v*(STEP/SCALE);
    q=localTool(pos,b);
    float d=iron(q)-.46*next/SCALE;
    if(d<0.){
        pos-=axis*d;
        v+=axis*max(0.,dot(toolSpeed(q,a,b)-v,axis));
    }
    cloud[i].pos.xyz=pos;
    cloud[i].wind=float4(v,f.wind.w);
    cloud[i].spread.xy=float2(next,f.spread.y+STEP);
}
kernel void scatterSmoke(device const Fume *cloud,device const uint *counts,
                         device atomic_int *grid,uint i [[thread_position_in_grid]]){
    if(i>=min(counts[14],MAX_EVENTS))return;
    Fume f=cloud[i];
    if(f.pos.w<=0.)return;
    float3 at=f.pos.xyz*(SCALE/ADX)+AC-.5;
    float width=max(.48,f.spread.x/ADX);
    float peak=1.e8*f.pos.w*1.e-9/(15.74961*pow(width*ADX,3.));
    if(peak<.5)return;
    int size=int(ceil(2.8*width));
    for(int z=-size;z<=size;z++)for(int y=-size;y<=size;y++)for(int x=-size;x<=size;x++){
        int3 c=int3(round(at))+int3(x,y,z);
        if(!inAir(c))continue;
        float3 u=(float3(c)-at)/width;
        float w=dot(u,u);
        if(w<7.84)addBin(grid,NA+airIndex(c),int(round(peak*exp(-.5*w))));
    }
}
