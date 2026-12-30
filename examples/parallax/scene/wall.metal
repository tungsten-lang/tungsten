// A subgrid film on the moving W. A trace sample covers only the part
// of one solver step spent in contact. A bouncing drop starts a fresh
// Flight so all earlier masses, radii and energies remain immutable.
struct FilmSample {
    float4 interval;   // start tick, stop tick, incident slot, outbound slot or -1
    float4 patch;      // world surface position, temperature C
    float4 shape;      // volume radius, radial stretch, vapor gap m, original radius
    float4 motion;     // incoming normal m/s, We, Oh, outgoing normal m/s
    float4 transfer;   // evaporated 0.1 ng, W debit nJ, retained 0.1 ng, sensible nJ
    float4 axis;       // world normal, 0 wet / 1 insulated / 2 dry
    float4 centre;     // world centre, first contact tick
    float4 flow;       // outgoing or tangent velocity, noise seed
};
struct FilmLaw {
    float gap,stretch,release,normal,we,oh;
};
// Lubrication pressure below a disk fed by conduction-limited evaporation:
// mean pressure ~ 3 mu k (Tw-Tsat) a^2 / (2 rho_v L gap^4).
// Effective asperity clearance and contact-boiling onset are artistic
// material parameters. The normal impact pressure can collapse the film.
FilmLaw filmLaw(float r,float speed,float wall,float age,float rough){
    float we=2.*RHO*r*speed*speed/SIGMA;
    float oh=carotid(pow(speed/(2.*r),2.))/sqrt(2.*RHO*r*SIGMA);
    float tau=capTime(r);
    float T=373.15+.5*max(0.,wall-BOIL);
    float kv=.025*pow(T/373.15,1.24),mu=1.23e-5*pow(T/373.15,1.05);
    float pressure=2.*SIGMA/r+RHO*speed*speed;
    float film=pow(1.5*mu*kv*max(0.,wall-BOIL)*r*r/(pressure*LATENT*(101325./(461.52*T))),.25);
    bool lift=wall>200. && film>6.e-6+rough;
    float release=2.62*tau*(1.+.8*oh);
    float recover=lift?smoothstep(.36,1.,age/release):0.;
    float maximum=pow(1.+.65*we,.25)*exp(-.85*oh);
    float stretch=1.+(max(1.,maximum)-1.+(lift?.05:.48))*smoothstep(0.,.34,age/release)*(1.-recover);
    float rebound=lift?speed*.86*exp(-5.*oh)/(1.+.023*we):0.;
    // Very weak hits remain supported on their vapor layer. There is no
    // energy for a resolved free flight against gravity and viscous drag.
    if(rebound*rebound<2.*GRAV*max(film,.04*r))rebound=0.;
    return FilmLaw{lift?film*sqrt(stretch):0.,stretch,release,rebound,we,oh};
}
FilmLaw filmLaw(float r,float speed,float wall,float age){
    return filmLaw(r,speed,wall,age,0.);
}
int substrate(float3 q,float3 n){
    int k=toolNode(q-1.48*CELL*n);
    if(iron(nodePos(k))<=0.)return k;
    // At the bevel the nearest voxel centre may still lie in air.
    for(int i=1;i<=4;i++){
        k=toolNode(q-(1.48+float(i))*CELL*n);
        if(iron(nodePos(k))<=0.)return k;
    }
    return -1;
}
float3 toolPoint(float3 q,float3 a){return rotateOut(q,a)+float3(0.,a.z,0.);}
kernel void coolPatches(device float4 *solid,device const int *debited,uint i [[thread_position_in_grid]]){
    if(i>=NW || debited[i]==0)return;
    float q=float(debited[i])*1.e-9;
    solid[i].x-=q/CAP;
    solid[i].z+=q;
}
