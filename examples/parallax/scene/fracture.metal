// Material resolution is a length, not a number of potential pieces.
// Each patch allocates 2*n*n triangles from the shared tank arena.
constant float PITCH_CHAR=21.e-6;
float2 chartPoint(int x,int y,int n,uint seed){
    uint j=uint(x+(n+1)*y);
    float2 jitter=float2(siteSample(seed,3*j),siteSample(seed,3*j+1))-.5;
    if(x==0||x==n)jitter.x=0.;
    if(y==0||y==n)jitter.y=0.;
    float2 q=(float2(x,y)+.43*jitter*smoothstep(0.,.30,1.-abs((2.*float(x)/n-1.)*(2.*float(y)/n-1.))))*(2./float(n))-1.;
    // Smooth square-to-disk map. Jitter fades at the compressed corners.
    return q*sqrt(1.-.5*q.yx*q.yx);
}
bool diagonal(uint seed,int square){return siteSample(seed,uint(square)+900001u)>.5;}
void tessellate(thread Deposit &p,device Facet *mesh,device atomic_int *counts){
    uint seed=uint(p.id.w);
    int n=max(2,int(ceil(2.*p.foot.w/PITCH_CHAR)));
    int size=2*n*n;
    int base=atomic_fetch_add_explicit(counts+18,size,memory_order_relaxed);
    if(base+size>int(MAX_EVENTS))return;
    float sum=0.;
    for(int box=0;box<n*n;box++){
        int x=box%n,y=box/n;
        float2 a=chartPoint(x,y,n,seed),b=chartPoint(x+1,y,n,seed);
        float2 c=chartPoint(x+1,y+1,n,seed),d=chartPoint(x,y+1,n,seed);
        // Adjacent cells agree on the shared edge via the same diagonal hash.
        bool flip=diagonal(seed,box);
        float2 corner=flip?d:c;
        float2 opposite=flip?b:a;
        int left=x>0?2*(box-1)+int(diagonal(seed,box-1)):-1;
        int right=x+1<n?2*(box+1)+int(!diagonal(seed,box+1)):-1;
        int bottom=y>0?2*(box-n)+1:-1,top=y+1<n?2*(box+n):-1;
        for(int halfIndex=0;halfIndex<2;halfIndex++){
            int j=box*2+halfIndex;
            float2 v=halfIndex?c:a,w=halfIndex?d:b,z=halfIndex?opposite:corner;
            float area=.5*cross2(w-v,z-v);
            if(area<=0.){addBin(counts,11,1);return;}
            sum+=area;
            int neighbour=halfIndex?left:right;
            if(flip)neighbour=halfIndex?right:left;
            int inner=j^1;
            float3 links=float3(halfIndex?top:bottom,flip?inner:neighbour,flip?neighbour:inner);
            float2 centroid=(v+w+z)/3.;
            float shrink=.83+.31*siteSample(seed,uint(j)+51000u)+.06*length(centroid);
            mesh[base+j]=Facet{float4(p.id.x,j,-1.,0.),float4(v,w),float4(z,centroid),
                float4(links,area),float4(0.),float4(0.,0.,0.,shrink),float4(0.)};
        }
    }
    for(int j=0;j<size;j++)mesh[base+j].ties.w/=sum;
    p.chart=float4(base,n,0.,sum);
}
int backEdge(Facet f,int j){return int(f.ties.x)==j?0:(int(f.ties.y)==j?1:2);}
float edgeLength(Facet f,int e){return distance(cornerOf(f,e),cornerOf(f,(e+1)%3));}

// Quasi-static damped relaxation. Cohesive springs want to contract by
// the mean local eigenstrain. Elastic foundation springs pin them to W.
// A broken bond immediately unloads across the fissure on the next pass.
void equilibrate(device Facet *m,int size,float strain){
    for(int sweep=0;sweep<3;sweep++){
        for(int k=0;k<size;k++){
            int i=(sweep&1)?size-k-1:k;
            Facet f=m[i];
            if(f.key.w>0.)continue;
            float2 sum=0.;
            float stiffness=.34;
            for(int e=0;e<3;e++){
                int j=int(f.ties[e]);
                if(j<0 || f.cut[e]>0.)continue;
                Facet g=m[j];
                float2 d=g.cp.zw-f.cp.zw;
                float w=edgeLength(f,e)/max(1.e-6,length(d));
                sum+=w*(g.state.xy+.5*strain*(f.work.w+g.work.w)*d);
                stiffness+=w;
            }
            m[i].state.xy=mix(f.state.xy,sum/stiffness,.81);
        }
    }
}
// An existing crack concentrates traction at the incident vertex.
// Read only failures strictly before this tick. A crack front travels
// at most one neighbouring bond per fracture step, independent of order.
float tip(Facet f,float tick){
    float count=0.;
    for(int e=0;e<3;e++)if(f.cut[e]>0. && f.cut[e]<tick)count+=1.;
    return count;
}
void advanceCracks(thread Deposit &p,device Facet *m,int size,float strain,float G,float r,float tick){
    uint seed=uint(p.id.w);
    for(int i=0;i<size;i++){
        Facet f=m[i];
        if(f.key.w>0.)continue;
        for(int e=0;e<3;e++){
            int j=int(f.ties[e]);
            if(j<=i || f.cut[e]>0.)continue;
            Facet g=m[j];
            float2 d=g.cp.zw-f.cp.zw;
            float inv=1./max(1.e-12,dot(d,d));
            float2 u=(g.state.xy-f.state.xy)/strain;
            float stretch=max(0.,.5*(f.work.w+g.work.w)+dot(u,d)*inv);
            float shear=cross2(d,u)*inv;
            float len=edgeLength(f,e);
            float drive=G*(stretch*stretch+.28*shear*shear);
            float tips=tip(f,tick)+tip(g,tick);
            float focused=drive*(1.+1.54*min(tips,2.));
            float flaw=siteSample(seed,uint(i*3+e)+71000u);
            float toughness=.048+.151*flaw;
            if(focused<toughness)continue;
            int other=backEdge(g,i);
            float work=toughness*.5*len*length(d)*r*r*1.e9;
            m[i].cut[e]=tick;m[j].cut[other]=tick;
            m[i].work[e]=work;m[j].work[other]=work;
            p.damage.x+=1.;
            p.damage.w+=work;
        }
    }
}
// Flood fill through surviving bonds only. Each facet doubles as a
// queue node, so neither the perimeter nor the number of components
// requires a fixed local array or a designated unbreakable centre.
void releaseIslands(thread Deposit &p,device Facet *m,int size,float tick,float3 n,float3 a,float3 b,
                    float3 motion,device atomic_int *counts,device const FilmSample *films,
                    device Flake *pieces,device float4 *shapes,float h,float r,float G){
    int first=atomic_load_explicit(counts+15,memory_order_relaxed);
    int last=min(int(MAX_EVENTS),atomic_load_explicit(counts+10,memory_order_relaxed));
    float3 axis=rotateOut(n,b),u=rotateOut(tangentU(n),b),v=cross(axis,u);
    float3 centre=toolPoint(p.foot.xyz,b);
    float left=0.;
    bool shed=false;
    for(int root=0;root<size;root++){
        if(m[root].key.w>0.||m[root].state.z==tick)continue;
        int tail=root;
        m[root].state.zw=float2(tick,-1.);
        float area=0.,moment=0.,crack=0.,perimeter=0.,bond=0.,elastic=0.;
        float2 mean=0.;
        // Opposing loads from different droplets are not counted twice.
        int actor=-1;
        float best=0.,load=0.;
        float3 slip=0.;
        for(int i=root;i>=0;i=int(m[i].state.w)){
            Facet f=m[i];
            float w=f.ties.w;
            float2 xy=f.cp.zw;
            area+=w;mean+=xy*w;
            float inertia=dot(xy,xy);
            for(int e=0;e<3;e++){
                float2 offset=cornerOf(f,e)-xy;
                inertia+=dot(offset,offset)/12.;
                int j=int(f.ties[e]);
                if(j<0 || f.cut[e]>0.){
                    perimeter+=edgeLength(f,e);
                    crack+=.5*f.work[e]*1.e-9;
                }else if(m[j].state.z!=tick){
                    m[j].state.zw=float2(tick,-1.);
                    m[tail].state.w=float(j);tail=j;
                }
            }
            moment+=w*inertia;
            uint seed=uint(p.id.w);
            float defect=siteSample(seed,uint(i)+18000u);
            float field=noise(xy*2.13+float2(siteSample(seed,51),siteSample(seed,52))*37.);
            // Porous, thin margins have less bonded area per unit footprint.
            float intact=1.-.42*smoothstep(.74,1.,length(xy));
            bond+=w*intact*(.020+.091*field+.035*defect+.021*(1.-length(xy)));
            elastic+=w*G*f.work.w*f.work.w;
            if(last>first && p.damage.x>0.){
                float3 offset=(u*xy.x+v*xy.y)*(r/SCALE);
                int hit=-1;
                float3 flow=0.;
                float applied=pry(centre+offset,r*sqrt(w),h,films,first,last,a,b,hit,flow);
                // Integrate over loaded facets. The recorded actor is the
                // largest contributor, never an extrapolation to all facets.
                load+=w*applied;
                if(w*applied>best){best=w*applied;actor=hit;slip=flow;}
            }
        }
        float A=PI_W*r*r*area;
        float stored=max(0.,elastic/area-crack/A);
        float adhesion=bond/area;
        float applied=stored>adhesion?0.:load/area;
        float excess=stored+applied-adhesion;
        if(excess<=0. || crack<=0.){left+=area;continue;}
        int k=atomic_fetch_add_explicit(counts+16,1,memory_order_relaxed);
        if(k>=int(MAX_EVENTS))return;
        shed=true;
        mean/=area;
        float R=r*sqrt(area);
        float gyration=r*sqrt(max(.01*area,moment/area-dot(mean,mean)));
        float compact=max(1.,perimeter*r/(2.*PI_W*R));
        float4 share=p.load*(area/p.damage.y);
        float speed=sqrt(2.*.18*excess*A/(1.e-9*massOf(share)));
        float spin=speed*.495/gyration;
        float3 radial=u*mean.x+v*mean.y;
        float3 velocity=motion+speed*normalize(axis+.83*radial+.62*slip);
        float3 pos=centre+(radial*r+axis*(.5*h+1.e-6))/SCALE;
        pieces[k]=Flake{float4(tick,p.id.x,root,applied>0.?actor:-1),float4(pos,R),
            float4(velocity,h),share,float4(share.w,0.,0.,0.),float4(stored,applied,adhesion,tick),
            float4(axis,spin),float4(0.,0.,0.,atan2(axis.x,-axis.z))};
        float reach=0.;
        for(int i=root;i>=0;i=int(m[i].state.w)){
            for(int e=0;e<3;e++)reach=max(reach,distance(cornerOf(m[i],e),mean));
            m[i].key.zw=float2(root,tick);
            m[i].cut.w=compact;
        }
        shapes[k]=float4(compact,gyration,reach*r,perimeter*r);
    }
    if(shed){
        p.load*=left/p.damage.y;
        p.damage.y=left;
    }
}

void fracturePatch(thread Deposit &p,float tick,float3 n,float3 a,float3 b,float3 motion,float cover,
                   device atomic_int *counts,device const FilmSample *films,device Flake *pieces,
                   device Facet *mesh,device float4 *shapes){
    if(p.chart.y==0.)tessellate(p,mesh,counts);
    if(p.chart.y==0.)return;
    float initial=p.id.z*p.damage.y;
    float conversion=saturate(1.-p.load.x/(initial*(1.-ASH)));
    float carbon=saturate(p.load.y/(initial*(1.-ASH)*YIELD_C));
    float strain=.021*conversion+6.e-6*(coatTemp(p.load)-START);
    float h=crust(p).x,r=diskRadius(p);
    float G=.5*8.e6*h*strain*strain*carbon;
    float previous=p.damage.z;
    p.damage.zw=float2(G,0.);
    if(carbon<.06 || G<.004)return;
    // Continue redistributing stress after the peak until the front
    // arrests. A moving film can subsequently reopen a peeling front.
    if(G<=previous && tick>p.chart.z+5. && cover<=0.)return;
    int side=int(p.chart.y),size=2*side*side;
    device Facet *m=mesh+int(p.chart.x);
    equilibrate(m,size,strain);
    advanceCracks(p,m,size,strain,G,r,tick);
    if(p.damage.w>0. || G>previous)p.chart.z=tick;
    if(p.damage.x>0.)releaseIslands(p,m,size,tick,n,a,b,motion,counts,films,pieces,shapes,h,r,G);
}
