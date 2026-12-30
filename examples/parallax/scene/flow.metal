// SI units. Particle positions use grid coordinates, velocities use m/s.
// Cell-centred transfer, MAC projection, FLIP/PIC transport. One solid
// ghost cell around the tank. The screen runs ten times slower than the fluid.
constant int NX=192, NY=116, NZ=156, ZS=NX*NY, NC=ZS*NZ, DEP=39;
constant int NP=(NX-2)*(NZ-2)*DEP*4;
constant float STEP=1./1800., SCALE=.060, CELL=.038/1.5, DX=CELL*SCALE;
constant float RHO=1060., SIGMA=.05589, GRAV=9.81;
constant float3 CENTRE=float3(NX/2,DEP+1,NZ/2);
constant int3 JUMP=int3(1,NX,ZS);
int3 cellOf(int i){return int3(i%NX,(i/NX)%NY,i/ZS);}
int cellIndex(int3 a){return a.x+a.y*NX+a.z*ZS;}
bool boundary(int3 q){return any(q<1)||any(q>=int3(NX-1,NY-1,NZ-1));}
float3 pose(float t){
    float sec=t-35.;
    float press=smoothstep(38.3,40.5,t)-.81*smoothstep(42.15,45.05,t);
    return float3(1.13*exp(-sec*.6)+.29-.054*sec,.215*exp(-sec*.38)-.052,
                  1.41-1.42*press+2.15*smoothstep(8.1,10.78,sec));
}
float3 localTool(float3 p,float3 a){
    return dieSpace(p-float3(0,a.z,0),a.x,a.y);
}
float3 rotateOut(float3 q,float3 a){
    q.xy=turn(q.xy,-a.y); q.xz=turn(q.xz,-a.x); return q;
}
float3 toolSpeed(float3 q,float3 a,float3 b){
    return (rotateOut(q,b)-rotateOut(q,a)+float3(0,b.z-a.z,0))*(SCALE/STEP);
}
// Bird-Carreau, whole blood. g2 = 2 D:D in 1/s². Result in Pa s.
float carotid(float g2){
    return .00345+(.056-.00345)*pow(1.+3.313*3.313*g2,-.3216);
}
kernel void pour(device float4 *X,device float4 *V,device float *pressure,uint i [[thread_position_in_grid]]){
    if(i<NC)pressure[i]=max(0.,float(DEP+1-cellOf(i).y))*STEP*GRAV;
    if(i>=NP)return;
    int j=i>>2;
    int3 c=int3(j%(NX-2),j/((NX-2)*(NZ-2)),(j/(NX-2))%(NZ-2));
    int a=i&1,b=(i>>1)&1;
    float3 lattice=.25+.5*float3(a,b,a^b);
    float3 x=float3(c)+1.+lattice;
    // Initial capillary corrugations, under half a millimetre in total.
    float2 p=(x.xz-CENTRE.xz)*CELL;
    x.y+=1.4*exp((x.y-CENTRE.y)*.21)*(.105*cos(dot(p,float2(9.1,12.1)))+.064*sin(dot(p,float2(17.4,-6.1)))+.039*cos(p.x*24.9+p.y*4.2));
    X[i]=float4(x,1.); V[i]=0.;

}
kernel void clearBins(device int4 *bins,uint i [[thread_position_in_grid]]){
    if(i<NC) bins[i]=0;
}
int corner(int k){return (k&1)+((k>>1)&1)*NX+(k>>2)*ZS;}
float weight(int k,float3 f){
    float3 v=select(1.-f,f,(int3(k)&int3(1,2,4))!=0);
    return v.x*v.y*v.z;
}
// Fixed point sums make transfer independent of the atomic execution order.
kernel void deposit(device const float4 *X,device const float4 *V,device atomic_int *bins,uint i [[thread_position_in_grid]]){
    if(i>=NP)return;
    if(X[i].y>=NY-1.5)return;
    float3 x=X[i].xyz-.5, v=V[i].xyz;

    int j=cellIndex(int3(x));
    for(int k=0;k<8;k++){
        int q=4*(j+corner(k));
        int4 a=int4(round(float4(v,1.)*(32768.*X[i].w*weight(k,fract(x)))));
        atomic_fetch_add_explicit(&bins[q],a.x,memory_order_relaxed);
        atomic_fetch_add_explicit(&bins[q+1],a.y,memory_order_relaxed);
        atomic_fetch_add_explicit(&bins[q+2],a.z,memory_order_relaxed);
        atomic_fetch_add_explicit(&bins[q+3],a.w,memory_order_relaxed);
    }
}
// G.w is a volume fraction estimate, -1 inside a solid. Solid cells carry
// the actual vector velocity of the rotating and translating boundary.
kernel void unpack(device const int4 *bins,device float4 *G,device const float *time,
                   device float *sdf,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    int3 c=cellOf(i);
    float3 p=(float3(c)+.5-CENTRE)*CELL;
    if(boundary(c)){G[i]=float4(0,0,0,-1);sdf[i]=100.;return;}
    float3 a=pose(time[0]), q=localTool(p,a);
    float d=iron(q)/CELL;
    sdf[i]=d;
    if(d<0.){G[i]=float4(toolSpeed(q,a,pose(time[0]+10.*STEP)),-1.);return;}
    float4 w=float4(bins[i]);
    G[i]=float4(w.xyz/max(1.,w.w),w.w/131072.);
}
float3 adjacent(float4 n,float3 v){return n.w>=0. && n.w<.035?v:n.xyz;}
float cover(float4 n,float f){return n.w<0.?f:saturate(n.w);}
kernel void strain(device const float4 *G,device float4 *diag,device float4 *off,
                   device float4 *skin,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    float4 c=G[i];float3 v=c.xyz;
    if(c.w<0.){diag[i]=0.;off[i]=0.;skin[i]=0.;return;}
    float4 l=G[i-1],r=G[i+1],b=G[i-NX],u=G[i+NX],f=G[i-ZS],h=G[i+ZS];
    float3 g=.5*float3(cover(r,c.w)-cover(l,c.w),cover(u,c.w)-cover(b,c.w),cover(h,c.w)-cover(f,c.w));
    float size=length(g);
    skin[i]=float4(g/max(.085,size),size);
    if(c.w<.035){diag[i]=0.;off[i]=0.;return;}
    float3 dx=(adjacent(r,v)-adjacent(l,v))*(.5/DX);
    float3 dy=(adjacent(u,v)-adjacent(b,v))*(.5/DX);
    float3 dz=(adjacent(h,v)-adjacent(f,v))*(.5/DX);
    float3 dd=float3(dx.x,dy.y,dz.z);
    float3 shear=float3(dx.y+dy.x,dx.z+dz.x,dy.z+dz.y);
    float mu=carotid(2.*dot(dd,dd)+dot(shear,shear));
    diag[i]=float4(2.*mu*dd,mu);
    off[i]=float4(mu*shear,0.);
}
kernel void forces(device const float4 *G,device const float4 *diag,device const float4 *off,
                   device const float4 *skin,device const float *sdf,device const float *time,
                   device float4 *star,device const int4 *push,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    float4 c=G[i];
    if(c.w<.035){star[i]=c;return;}
    // div(2 mu D). Both shear components and spatial variations in viscosity
    // contribute. The free surface beyond the deposited markers is stress free.
    float3 sx=(off[i+1]-off[i-1]).xyz,sy=(off[i+NX]-off[i-NX]).xyz,sz=(off[i+ZS]-off[i-ZS]).xyz;
    float3 div=float3(diag[i+1].x-diag[i-1].x+sy.x+sz.y,
                      diag[i+NX].y-diag[i-NX].y+sx.x+sz.z,
                      diag[i+ZS].z-diag[i-ZS].z+sx.y+sy.z);
    float3 v=c.xyz+div*(STEP/(2.*RHO*DX));
    v.y-=STEP*GRAV;
    // Continuum surface force. n points into the liquid.
    float4 s=skin[i];
    float curvature=-.5*(skin[i+1].x-skin[i-1].x+skin[i+NX].y-skin[i-NX].y+skin[i+ZS].z-skin[i-ZS].z);
    v+=s.xyz*s.w*curvature*(STEP*SIGMA/(RHO*DX*DX));
    if(sdf[i]<5.7){
        float t=time[0];
        float3 a=pose(t),p=(float3(cellOf(i))+.5-CENTRE)*CELL;
        float3 q=localTool(p,a);
        float3 wall=toolSpeed(q,a,pose(t+10.*STEP));
        float3 n=rotateOut(toolNormal(q),a);
        float contact=1.-smoothstep(.05,1.4,sdf[i]);
        v+=contact*(.043*(wall-v)+.88*max(0.,dot(wall-v,n))*n);
    }
    v+=float3(push[i].xyz)*1.e-6;
    star[i]=float4(v,c.w);
}
float flux(float a,float b,float ma,float mb){
    if(ma<0.)return a<0.?max(a,b):a;
    if(mb<0.)return b>0.?min(a,b):b;

    if(ma<.24)return b;
    if(mb<.24)return a;
    return .5*(a+b);
}
kernel void stagger(device const float4 *star,device float4 *face,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    float4 a=star[i];float3 f=0.;
    for(int k=0;k<3;k++){
        int j=i+JUMP[k];
        if(j<NC){
            float4 b=star[j];f[k]=flux(a[k],b[k],a.w,b.w);
        }
    }
    face[i]=float4(f,a.w);
}
float divergence(device const float4 *a,int i){
    return a[i].x-a[i-1].x+a[i].y-a[i-NX].y+a[i].z-a[i-ZS].z;
}
// phi = pressure dt / (rho dx). Dirichlet at air and Neumann on
// moving solids. Store face mask in a float-exact six-bit integer.
kernel void poisson(device const float4 *f,device float4 *eq,device float *phi,device const int4 *push,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    if(f[i].w<.24){eq[i]=0.;phi[i]=0.;return;}
    float d=divergence(f,i)-float(push[i].w)*1.e-6;
    int flags=0;
    for(int k=0;k<3;k++){
        if(f[i-JUMP[k]].w>=0.)flags|=1<<(2*k);
        if(f[i+JUMP[k]].w>=0.)flags|=2<<(2*k);
    }
    // Mild one-sided correction for particle packing at the moving wall.
    float expansion=.003*(DX/STEP)*clamp(f[i].w-1.06,0.,.65);
    eq[i]=float4(expansion-d,1./float(max(1u,popcount(uint(flags)))),float(flags),d);
}
kernel void jacobi(device const float4 *eq,device const float *inP,device float *outP,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    float4 e=eq[i];
    if(e.y==0.){outP[i]=0.;return;}
    int flags=int(e.z);
    float a=e.x;
    for(int k=0;k<3;k++){
        if(flags&(1<<(2*k)))a+=inP[i-JUMP[k]];
        if(flags&(2<<(2*k)))a+=inP[i+JUMP[k]];
    }
    outP[i]=mix(inP[i],a*e.y,.86);
}
kernel void projectFlow(device const float4 *face,device const float *p,device float4 *result,
                        uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    float4 f=face[i];
    if(f.w>=0.)for(int k=0;k<3;k++){
        int j=i+JUMP[k];
        if(face[j].w>=0.)f[k]+=p[i]-p[j];
    }
    result[i]=f;
}
kernel void collocate(device const float4 *face,device const float4 *star,device const float4 *G,
                      device float4 *pic,device float4 *delta,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    float4 c=G[i];
    if(c.w<.035){pic[i]=0.;delta[i]=0.;return;}
    float3 v=star[i].xyz;
    if(c.w>=.24)v=.5*(face[i].xyz+float3(face[i-1].x,face[i-NX].y,face[i-ZS].z));
    pic[i]=float4(v,1.);delta[i]=float4(v-c.xyz,c.w);
}
float4 gatherFlow(device const float4 *field,float3 x){
    x=clamp(x-.5,float3(0.),float3(NX-1.001,NY-1.001,NZ-1.001));
    int j=cellIndex(int3(x));float4 sum=0.;
    for(int k=0;k<8;k++)sum+=weight(k,fract(x))*field[j+corner(k)];
    return sum;
}
kernel void carry(device float4 *X,device float4 *V,device const float4 *pic,device const float4 *delta,
                  device const float *time,uint i [[thread_position_in_grid]]){
    if(i>=NP)return;
    float3 x=X[i].xyz, v=V[i].xyz;
    float4 u=gatherFlow(pic,x);
    float3 gravity=float3(0,-GRAV*STEP,0);
    float3 grid=u.w>.015?u.xyz/u.w:v+gravity;
    float4 dv=gatherFlow(delta,x);
    // Once spray separates, integrate a ballistic drop with quadratic
    // drag. Blend back into the bulk as neighbouring markers arrive.
    float fluid=(1.-smoothstep(float(NY)-4.,float(NY)-2.,x.y))*smoothstep(.105,.215,dv.w);
    float3 falling=v+gravity-.33*STEP*length(v)*v;
    float3 flip=v+(u.w>.015?dv.xyz/u.w:gravity);
    float3 ball=.5*(v+falling);
    v=mix(falling,mix(grid,flip,.984),fluid);
    float4 mid=gatherFlow(pic,x+grid*(STEP*.5/DX));
    x+=mix(ball,mid.w>.015?mid.xyz/mid.w:grid,fluid)*(STEP/DX);
    float3 a=pose(time[0]),b=pose(time[0]+10.*STEP);
    float3 p=(x-CENTRE)*CELL, q=localTool(p,b);
    float d=iron(q)/CELL;
    if(d<.22){
        float3 n=rotateOut(toolNormal(q),b);
        float3 wall=toolSpeed(q,a,b);
        x+=n*(.22-d);
        v+=n*max(0.,dot(wall-v,n));v=mix(v,wall,.038);
    }
    float3 end=float3(NX,NY,NZ)-1.18;
    for(int k=0;k<3;k++){
        // Open top. Follow ballistic spray until it returns to the grid.
        if(k==1 && x.y>=1.18)continue;
        if(x[k]<1.18){x[k]=1.18; v[k]=max(v[k],0.);}
        if(x[k]>end[k]){x[k]=end[k];v[k]=min(0.,v[k]);}
    }
    X[i].xyz=x;
    V[i].xyz=v*min(1.,2.25/max(1.e-6,length(v)));
}

// Reconstruct the surface from marker mass. Keep isolated droplets and
// extend the wet side one cell inside the solid to avoid a dry seam.
float massAt(device const float4 *g,int j,float def){return g[j].w<0.?def:min(1.,g[j].w);}
kernel void reconstruct(device const float4 *g,device float *field,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    int3 c=cellOf(i);
    if(boundary(c)){field[i]=c.y<=DEP?1.:0.;return;}
    float a=g[i].w;
    if(a<0.){
        float f=0.;
        for(int k=0;k<3;k++)f=max(f,max(g[i-JUMP[k]].w,g[i+JUMP[k]].w));
        field[i]=min(1.,f);return;
    }
    float b=0.;
    for(int k=0;k<3;k++)b+=massAt(g,i+JUMP[k],a)+massAt(g,i-JUMP[k],a);
    float v=.34*min(a,1.)+.11*b;
    field[i]=max(v,min(1.,4.6*a+.51*b)*(1.-smoothstep(.08,.63,b)));
}
kernel void measure(device const float4 *G,device const float4 *eq,device const float4 *face,
                   device const float4 *diag,device float4 *stats,device const float4 *X,
                   device const float4 *V,device const int4 *source,uint id [[thread_position_in_grid]]){
    if(id>=256)return;
    float4 r=float4(0,0,0,0),s=float4(100.,0,0,0);
    for(int i=id;i<NC;i+=256)if(eq[i].y>0.){
        float before=eq[i].w,after=divergence(face,i)-float(source[i].w)*1.e-6;
        r+=float4(1.,before*before,after*after,0.);
        s.x=min(s.x,1000.*diag[i].w);
        s.y=max(s.y,1000.*diag[i].w);
    }
    for(int i=id;i<NP;i+=256){
        float y=X[i].y-CENTRE.y;
        s.z=max(s.z,y*DX*1000.);
        r.w+=(1.-X[i].w)*(250.*RHO*DX*DX*DX);
        s.w=max(s.w,length(V[i].xyz));
        if(!all(isfinite(X[i]))||!all(isfinite(V[i]))||X[i].w<.20||X[i].w>1.80)s.w=999.;
    }
    stats[id*2]=r;stats[id*2+1]=s;
    if(id<5)stats[512+id]=1000.*carotid(id==0?0.:pow(10.,float(id-1)*2.));
}
// Trilinear isosurface trace. The film sees the actual 3D density field,
// including overturning waves. Fade into the level set y=0 at the tank rim.
float wetLevel(device const float *field,float3 p){
    float3 a=p/CELL+CENTRE-.5;
    float blend=1.-smoothstep(.66,.989,length(p.xz/float2(2.38,1.92)));
    if(blend<.0001||a.y<0.||a.y>NY-1.01)return -p.y/CELL;
    int i=cellIndex(int3(a));
    float3 f=fract(a);
    float u=mix(mix(field[i],field[i+1],f.x),mix(field[i+NX],field[i+NX+1],f.x),f.y);
    i+=ZS;
    float w=mix(mix(field[i],field[i+1],f.x),mix(field[i+NX],field[i+NX+1],f.x),f.y);
    return mix(clamp(-p.y/CELL,-.5,.5),mix(u,w,f.z)-.485,blend);
}
float liquid(device const float *field,float3 eye,float3 ray,float until,thread float3 &n){
    n=float3(0,1,0);
    if(ray.y>-.018)return 95.;
    float plane=-eye.y/ray.y;
    float start=max(0.,max((eye.y-1.95)/-ray.y,(eye.z-1.95)/max(.01,-ray.z)));
    float end=min(until,min(16.,(eye.y+.85)/-ray.y));
    float h=CELL*.53;
    float d=start;
    for(int k=0;k<520 && d<end;k++,d+=h){
        float3 p=eye+d*ray;
        if(p.z< -1.96||abs(p.x)>2.42)return plane;
        if(wetLevel(field,p)>0.){
            float a=d-h,b=d;
            for(int j=0;j<6;j++){
                float m=.5*(a+b);
                if(wetLevel(field,eye+m*ray)>0.)b=m;else a=m;
            }
            p=eye+b*ray;
            float2 e=float2(.79*CELL,0.);
            float3 g=float3(wetLevel(field,p-e.xyy)-wetLevel(field,p+e.xyy),
                            wetLevel(field,p-e.yxy)-wetLevel(field,p+e.yxy),
                            wetLevel(field,p-e.yyx)-wetLevel(field,p+e.yyx));
            if(dot(g,g)>1.e-8)n=normalize(g);
            return b;
        }
    }
    return plane<start?plane:95.;
}
// Manufactured velocity field in a full domain. The CPU checks the
// x-acceleration against an independent finite difference of mu du/dy.
kernel void shearFixture(device float4 *grid,device float *sdf,uint i [[thread_position_in_grid]]){
    if(i>=NC)return;
    int3 c=cellOf(i);
    sdf[i]=100.;
    grid[i]=float4(.24*sin(.37*float(c.y-25)),0.,0.,boundary(c)?-1.:1.);
}
