// Material disks stay on the moving W. Mass is in micrograms of material
// originating in the blood. Energy is in microjoules above the 37 C bath.
// Atmospheric oxygen participates in the rate law, outside that mass budget.
struct Deposit {
    float4 foot;      // die-local position, pinned radius in m
    float4 load;      // organics, char, mineral ash, sensible energy
    float4 id;        // input flight, deposition tick, initial mass, stable seed
    float4 damage;    // broken links, bonded area fraction, elastic G, fracture work nJ
    float4 chart;     // arena offset, side length, peak loading, cell area sum
};
struct Burn {
    float4 key;       // tick, flight, deposit C, substrate C
    float4 location;  // world position, radius
    float4 load;      // remaining phases and energy
    float4 delta;     // pyrolysed, oxidised, airborne particulate, gas
    float4 power;     // W supply, environment loss, outgoing enthalpy, reaction heat
    float4 surface;   // thickness, roughness, oxygen availability, droplet coverage
    float4 jet;       // world launch velocity, seed
    float4 foot;      // die-local position, initial mass
};
struct Fume {
    float4 pos;       // world position, smoke mass
    float4 wind;      // velocity, thermal excess
    float4 spread;    // radius, age, gas mass, initial T
};
constant float CD=CB*.001, YIELD_C=.31, ASH=.045;
constant float CRACK=670., OXIDE=22600.; // microjoules per microgram
float massOf(float4 load){return load.x+load.y+load.z;}
// Irregular triangles, each with three cohesive interfaces. All graph
// indices are local to the deposit. Never serialize an arena pointer.
struct Facet {
    float4 key;        // flight, local id, released component id or -1, release tick
    float4 ab;         // material vertices in the unit disk
    float4 cp;         // third vertex, centroid
    float4 ties;       // neighbours across AB, BC and CA (-1 at rim), area share
    float4 cut;        // first break ticks, component shape factor
    float4 work;       // fracture work (nJ) at each edge, local shrinkage multiplier
    float4 state;      // in-plane displacement, flood fill stamp and queue link
};
float3 tangentU(float3 n){return normalize(cross(n,abs(n.z)<.9?float3(0,0,1):float3(1,0,0)));}
float2 cornerOf(Facet f,int e){return e==0?f.ab.xy:(e==1?f.ab.zw:f.cp.xy);}
float cross2(float2 a,float2 b){return a.x*b.y-a.y*b.x;}

float diskRadius(Deposit p){
    if(p.damage.y<=0.)return 0.;
    float f=massOf(p.load)/(p.id.z*p.damage.y);
    return p.foot.w*(.69+.31*smoothstep(ASH,.48,f));
}
float coatTemp(float4 load){return START+load.w/(CD*max(1.e-14,massOf(load)));}
float3 crust(Deposit p){
    if(p.damage.y<=0.)return 0.;
    float a=diskRadius(p);
    float3 h=p.load.xyz*1.e-9/(float3(1310.,480.,2150.)*PI_W*a*a*p.damage.y);
    // Series resistance of a porous coating. The thicker carbon
    // skeleton both impedes conduction and interrupts the vapor film.
    float R=dot(h,1./float3(.32,.093,.46));
    return float3(h.x+h.y+h.z,dot(h,float3(.11,.43,.29)),R);
}
float circleArea(float a,float b,float d){
    if(d>=a+b)return 0.;
    if(d<=abs(a-b))return PI_W*min(a,b)*min(a,b);
    float x=(d*d+a*a-b*b)/max(2.*d,1.e-12);
    float y=sqrt(max(0.,a*a-x*x));
    return max(0.,a*a*atan2(y,x)+b*b*atan2(y,d-x)-d*y);
}
// Integrate the remaining irregular footprint. Approximate grazes with
// a disk per material element, bounded by the full analytical overlap.
float coveredArea(Deposit p,float3 q,float a,float r,float d,device const Facet *mesh){
    float area=circleArea(a,r,d);
    if(area<=0. || p.damage.y>=1.)return area;
    if(r>=d+a)return PI_W*a*a*p.damage.y;
    float3 offset=(q-p.foot.xyz)*SCALE,n=toolNormal(p.foot.xyz);
    float3 u=tangentU(n);
    float2 plane=float2(dot(offset,u),dot(offset,cross(n,u)));
    int side=int(p.chart.y);
    float result=0.;
    for(int j=0;j<2*side*side;j++){
        Facet f=mesh[int(p.chart.x)+j];
        if(f.key.w>0.)continue;
        result+=circleArea(a*sqrt(f.ties.w),r,distance(plane,f.cp.zw*a));
    }
    return min(area,result);
}
// Query only the preceding step's disks. Fixed-point sums make film
// feedback independent of GPU append order even at overlapping deposits.
// Returns coverage, exposed temperature, excess asperity height and R.
float4 footprint(float3 q,float radius,float wall,device const Deposit *patches,
                 device atomic_int *cover,int count,device const Facet *mesh){
    int4 sums=0;
    for(int i=0;i<count;i++){
        Deposit p=patches[i];
        float d=distance(q,p.foot.xyz)*SCALE;
        if(p.damage.y<=0. || d>=radius+p.foot.w)continue;
        float a=diskRadius(p);
        float area=coveredArea(p,q,a,radius,d,mesh);
        float weight=saturate(area/(PI_W*radius*radius));
        if(weight<1.e-5)continue;
        addBin(cover,i,int(round(1.e6*saturate(area/(PI_W*a*a*p.damage.y)))));
        float3 h=crust(p);
        sums+=int4(round(weight*float4(1.e6,coatTemp(p.load)*1.e3,h.y*1.e10,h.z*1.e9)));
    }
    if(sums.x==0)return float4(0.,wall,0.,0.);
    float f=float(sums.x)*1.e-6;
    float4 mean=float4(sums)/max(f,1.);
    return float4(min(f,1.),mix(wall,mean.y*.001/min(f,1.),min(f,1.)),mean.z*1.e-10,mean.w*1.e-9);
}
void stain(device Deposit *patches,device atomic_int *counts,int i,float tick,float3 q,
           float r,float spread,int dry,int heat,float seed){
    int j=atomic_fetch_add_explicit(counts+12,1,memory_order_relaxed);
    if(j>=int(MAX_EVENTS))return;
    float m=float(dry)*.0001;
    float4 load=float4(m*(1.-ASH),0.,m*ASH,float(heat)*.001);
    patches[j]=Deposit{float4(q,r*max(1.,spread)),load,float4(i,tick,m,seed),float4(0.,1.,0.,0.),float4(0.)};
}
