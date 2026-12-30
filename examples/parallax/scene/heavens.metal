// Intersect the eye ray with an ice giant, its nearly edge-on dust disk
// and an eclipsing satellite. All three cast shadows in the same space.
float3 heavens(float2 uv, float t, float travel) {
    bool end = t>=90., metric=t>=10. && !end;
    float u=end ? (t-90.)*.1 : (metric ? (t-10.)*.2 : travel);
    float a=metric ? -.43+.12*u : (end ? .36-.21*u : .17-.15*u);
    float2 ctr = metric ? float2(.56+.16*u,-.14) : (end?float2(.16-.16*u,-.16*u):float2(.14-.14*u,-.335+u*.25));
    float R=metric ? .45+.12*u : (end?1.36*exp(-3.65*u)+.217: .268+1.29*exp(-5.4*u));
    float2 v=turn(uv-ctr,a);
    float2 p=v/R;
    float d=length(p);
    float2 sunDir=normalize(float2(-.29+u*.56,1.));
    if(metric) sunDir=normalize(float2(-1.,.44));
    if(end) sunDir=normalize(float2(-.45,.97));
    float2 sp=sunDir*(.936+.11*sin(u*3.95+.18));
    float3 light=normalize(float3(sunDir,metric?-.18:-.89+u*.34));
    float3 c=sky(uv,t);
    float atmo=exp(-max(0.,d-1.)*33.);
    float lobe=pow(saturate(dot(normalize(p+.0001),sunDir)),7.);
    float3 halo=(blue*(.1+1.14*lobe)*atmo+.073*blue*exp(-max(0.,d-1.)*4.));
    float tilt=metric?.20:(end?.35-.22*u:.05+.15*u);
    float3 plane=normalize(float3(.0,1.,tilt));
    float3 rp=float3(p,-p.y/tilt);
    float r=length(rp);
    float3 world=float3(p,sqrt(saturate(1.-d*d)));
    if(d<1.){
        float3 normal=normalize(world);
        float2 loc=float2(atan2(world.x,world.z)+t*.018,asin(world.y));
        float f=cloud(4.*loc+11.);
        float g=cloud(18.*loc+f*2.0);
        float land=cloud(50.*loc+8.*g);
        float h=cloud(9.*loc+3.5*f+float2(.014*t,g));
        float filament=noise(loc*float2(18.,353.)+12.*f);
        float3 rock=mix(float3(.008,.03,.08),float3(.24,.49,.71),smoothstep(.35,.66,f+.05*g));
        float storm=smoothstep(.43,.69,h+.23*(land-.4));
        float3 albedo=mix(rock,float3(.77,.84,.94),storm)*(.56+.25*filament+.4*land);
        float dt=dot(light,normal);
        float3 toRing=world-(dot(plane,world)/dot(plane,light))*light;
        float shadow=length(toRing);
        float over=(dot(plane,world)<0.) ? 1.-.79*smoothstep(1.25,1.31,shadow)*(1.-smoothstep(2.10,2.37,shadow)):1.;
        float fres=pow(1.-world.z,2.9);
        c=albedo*(.007+max(0.,dt)*1.69*over);
        c+=fres*(.021+.36*lobe+1.39*saturate(dt+.34))*blue;
        c+=exp(-abs(d-.996)*210.)*(.05+3.*lobe)*ice;
        c+=.005*blue*smoothstep(-.2,.8,normal.y);
    } else c+=halo;
    if(r>1.205 && r<2.8 && (d>=1. || rp.z>world.z) ){
        float lines=.16+.58*noise(float2(446.*r,4.))+.29*noise(float2(64.*r,.2));
        float gaps=(.1+.9*smoothstep(.003,.015,abs(r-1.62)))*(.15+.85*smoothstep(.035,.04,abs(r-2.02)));
        float en=smoothstep(1.205,1.41,r)*(1.-smoothstep(2.25,2.78,r))*gaps;
        float q=dot(light,rp);
        float occlusion=q<0.?smoothstep(.98,1.04,length(rp-light*q)):1.;
        float3 key=mix(float3(.18,.37,.68),float3(.82,.91,1.),noise(float2(6.*r,1.)));
        float3 mineral=key*lines*(.03+occlusion*.74)*(.5+smoothstep(1.39,1.88,r));
        c=mix(c,mineral,en*(.36+.62*lines));
        c+=ice*.68*strip(r-1.868,.0025)*occlusion;
    }
    float2 q=v-R*sp;
    float exposed=smoothstep(.925,1.03,length(sp));
    c+=flare(q,ice)*(.10+exposed*1.18);
    c+=blue*.032*exp(-120.*abs(length(uv+ctr+.69*turn(R*sp,-a))-.125));
    if(metric) {
        float y=uv.y+.11-.08*uv.x;
        float x=-1.+2.25*smoothstep(.06,.77,u);
        c+=float3(.32,.83,1.)*exp(-620.*abs(y))*smoothstep(-.01,.01,x-uv.x);
        c+=flare(float2(uv.x-x,y),float3(.32,.74,1.3))*.86;
        c*=.26+.74*smoothstep(-.07,.51,uv.x);
    }
    if(!metric && t>4.85) c*=.31+.69*smoothstep(.0,.28,abs(uv.y));
    if(end) c*=1.-.86*smoothstep(.41,.8,u);
    return c;
}

float3 seconds(float2 p,float t, device const float4* points){
    float3 c=sky(p,t)*.56;
    float2 q=turn(p-float2(.32,.01),-.42+t*.015);
    float r=length(q);
    c+=blue*.11*exp(-13.*abs(r-.326));
    c+=blue*.21*(strip(r-.402,.0006)+strip(r-.21,.0003));
    float a=atan2(q.y,q.x);
    c+=ice*strip(r-.388,.007)*smoothstep(.97,1.,cos(a*120.))*.44;
    for(int i=0;i<30;i++){
        float4 o=points[i];
        float k=.010+.006*o.z+.006*o.w;
        float2 v=q-o.xy;
        float d=length(v);
        float3 col=i==0?coral:ice;
        float3 n=float3(v/k,sqrt(saturate(1.-d*d/(k*k))));
        float power=saturate(dot(n,normalize(float3(.3,.8,.5))));
        float3 ball=col*(.04+o.w*(.10+.46*power))+pow(power,23.)*2.+.5*pow(1.-n.z,3.)*blue;
        c+=col*o.w*exp(-d*53.)*.18;
        c=mix(c,ball,1.-smoothstep(k-.001,k+.001,d));
    }
    float hand=length(q-clamp(dot(q,points[0].xy)/dot(points[0].xy,points[0].xy),0.,1.)*points[0].xy);
    return c+coral*1.6*exp(-780.*hand);
}
