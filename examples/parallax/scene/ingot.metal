float3 forge(float3 origin,float3 dir,float depth,float yaw,float roll,float height,float t,device const float4 *solid,float initial,thread float &hit){
    float3 o=dieSpace(origin-float3(0,height,0),yaw,roll);
    float3 d=dieSpace(dir,yaw,roll);
    float dist=0.;
    float3 p=o;
    hit=1.e5;
    for(int i=0;i<64;i++){
        p=o+d*dist;
        float a=iron(p);
        if(a<.00085){hit=dist;break;}
        dist+=a*.96;
        if(dist>min(depth,12.))break;
    }
    if(hit>depth)return float3(0.);
    float3 n=toolNormal(p);
    float r=pow(saturate(1.-dot(n,-d)),2.4);
    float2 q=p.xy+float2(.6,.45)*p.z;
    float ores=cloud(q*16.)*.6+cloud(q*56.)*.4;
    float grind=noise(q*float2(5.,820.));
    float m=seed(floor(q*476.));
    float lip=abs(glyph(p.xy)+.068);
    float flute=smoothstep(.004,.009,lip);
    float facing=saturate(.42+.67*n.z+.18*n.y);
    float k=1.-smoothstep(.34,1.12,p.y-.09);
    float3 metalPoint=p-1.48*CELL*n;
    float tw=initial+solid[toolNode(metalPoint)].x;
    // First Wien approximation near 640 nm. A massive W loses only a
    // few kelvin during this brief plunge, so its glow should linger.
    float hot=exp(22480.*(1./1273.15-1./(tw+273.15)));


    float heat=saturate(.08+.89*facing+.58*(ores-.49)+.086*(grind-.42)+.068*m);
    heat*=k*(.59+.41*flute);
    float3 ember=float3(1.9*heat*heat, .51*pow(heat,4.6), .034*pow(heat,8.));
    ember+=float3(1.8,.86,.26)*pow(saturate((heat-.78)*5.),2.);
    float3 ref=reflect(d,n);
    float3 steel=float3(.085,.092,.103)*(.1+.7*grind+.33*m);
    float bank=pow(max(0.,dot(ref,normalize(float3(-1.,1.,.2)))),18.);
    float soft=pow(1.-abs(ref.x+.21),16.);
    float3 sheen=float3(.23,.36,.51)*(bank+soft)*(.2+grind)+float3(.23,.011,.003)*max(0.,-ref.y);
    float metal=hot*smoothstep(.0,1.9,t);
    return steel*.56+sheen+ember*metal+float3(1.2,.24,.051)*(r+.37*(1.-flute))*k*metal;
}
struct TankLens {
    float3 eye,axis,right,up,target;
    float zoom;
    bool section;
};
TankLens tankLens(float t,float ride,float3 follow){
    float sec=t-35.;
    float dist=mix(2.58,4.02,smoothstep(.1,3.58,sec))-.47*ride;
    TankLens cam;
    cam.eye=float3(0.,2.19-.41*smoothstep(3.5,5.3,sec)+1.91*smoothstep(8.,11.,sec),dist);
    cam.target=float3(0.,1.45-1.15*smoothstep(1.6,4.91,sec)-.33*smoothstep(9.,11.,sec),0.);
    cam.zoom=1.7;
    cam.section=t>=40. && t<41.23333;
    if(ride< -5.5){
        // As the rim opens, climb to an overhead view wide enough to
        // see the satellite impacts. Return to macro on the last bead.
        float u=-6.-ride;
        float wide=smoothstep(.106,.255,u)*(1.-smoothstep(.45,.61,u));
        cam.target=follow;
        cam.eye=follow+mix(float3(.025-.05*u,.178,.108),float3(.028,.65,.055),wide);
        cam.zoom=mix(2.62+1.75*smoothstep(.55,.92,u),1.11,wide);
        cam.section=false;
    }else if(ride< -3.){
        float u=-4.-ride;
        cam.target=follow;
        cam.eye=follow+float3(.036-.061*u,.163+.033*u,.155-.017*u);
        cam.zoom=2.52+3.8*smoothstep(.13,.84,u);
        cam.section=false;
    }else if(ride<0.){
        float u=-1.-ride;
        cam.target=float3(.515-.065*u,.012+.023*u,.435+.245*u);
        cam.eye=cam.target+float3(.135-.18*u,.327+.17*u,.410-.219*u);
        cam.zoom=2.08+.41*u;
        cam.section=false;
    }else if(cam.section){
        // The near side of the opaque bath is optically cut away here.
        // We can see the vapour layer along the front face of the right leg.
        float u=(t-40.)/1.23333;
        cam.eye=float3(1.03-.28*u,-.175+.154*u,1.01);
        cam.target=float3(.435-.075*u,-.156+.115*u,.14);
        cam.zoom=1.58;
    }else if(t>=41.23333 && t<42.16667){
        float u=(t-41.23333)*1.0714;
        // Follow the front edge of the right foot. A steep angle resolves
        // the cavity below the retracting cap as well as the jet above it.
        cam.target=float3(.855-.113*u,.006,.180);
        cam.eye=cam.target+float3(.270-.206*u,.396,.521+.047*u);
        cam.zoom=2.61;
    }
    cam.axis=normalize(cam.target-cam.eye);
    cam.right=normalize(cross(cam.axis,float3(0,1,0)));
    cam.up=cross(cam.right,cam.axis);
    return cam;
}
kernel void clearTiles(device atomic_int *tiles,uint i [[thread_position_in_grid]]){
    if(i<8160)atomic_store_explicit(tiles+i*256,0,memory_order_relaxed);
}
kernel void indexBubbles(device const Pocket *pockets,device atomic_int *tiles,device const float *c,uint i [[thread_position_in_grid]]){
    if(i>=NW*NB+2*LANES||pockets[i].centre.w==0.)return;
    float4 a=pockets[i].centre;
    float r=a.w<0.?-a.w:gasRadius(a.w,a.y)/SCALE;
    if(pockets[i].speed.w<=-4.)r*=length(pockets[i].speed.xyz);
    TankLens cam=tankLens(c[0],c[5],float3(c[8],c[9],c[10]));
    float3 offset=a.xyz-cam.eye;
    float d=dot(offset,cam.axis);
    if(d<.09)return;
    float2 v=float2(dot(offset,cam.right),dot(offset,cam.up))*cam.zoom/d;
    float2 pixel=float2(960.,540.)+v*float2(1080.,-1080.);
    float bound=1.78*1080.*cam.zoom*r/max(.012,d-r)+1.;
    int2 lo=max(int2(0),int2(floor((pixel-bound)/16.)));
    int2 hi=min(int2(119,67),int2(floor((pixel+bound)/16.)));
    for(int y=lo.y;y<=hi.y;y++)for(int x=lo.x;x<=hi.x;x++){
        int base=256*(x+y*120);
        int slot=atomic_fetch_add_explicit(tiles+base,1,memory_order_relaxed)+1;
        if(slot<256)atomic_store_explicit(tiles+base+slot,int(i),memory_order_relaxed);
    }
}
float closestPocket(device const Pocket *gas,device const int *tiles,uint2 xy,
                    TankLens cam,float3 dir,float stop,thread float3 &normal,
                    thread float &age,thread float &radius){
    int base=(xy.x/16+(xy.y/16)*120)*256;
    int count=min(255,tiles[base]);
    float hit=stop;
    for(int k=1;k<=count;k++){
        Pocket p=gas[tiles[base+k]];
        float3 oc=p.centre.xyz-cam.eye;
        float r=p.centre.w<0.?-p.centre.w:gasRadius(p.centre.w,p.centre.y)/SCALE;
        // Oblate free pockets. Eotvos number sets deformation while the
        // r,r,r -> a,b,a map preserves the gas volume. Drainage flattens
        // an exposed cap before the rupture impulse.
        float eo=4.*RHO*GRAV*(r*SCALE)*(r*SCALE)/SIGMA;
        float cap=p.speed.w<0.?0.:1.-smoothstep(.24e-6,6.e-6,p.source.w);
        float aspect=clamp(1./(1.+.13*eo)-.27*cap,.53,1.);
        float axisScale=pow(aspect,1./3.);
        float3 warp=float3(axisScale,1./(axisScale*axisScale),axisScale);
        float3 l=oc*warp,v=dir*warp;
        // Inverse of the volume-preserving flattening in the die frame.
        float stretch=length(p.speed.xyz);
        float3 axis=p.speed.xyz/max(.000001,stretch);
        float shear=stretch*stretch-1./max(.01,stretch);
        if(p.speed.w<=-4.){
            l=oc/stretch+axis*(shear*dot(oc,axis));
            v=dir/stretch+axis*(shear*dot(dir,axis));
        }
        float vv=dot(v,v),proj=dot(l,v);
        float disc=proj*proj-vv*(dot(l,l)-r*r);
        if(disc<=0.)continue;
        float nearD=(proj-sqrt(disc))/vv;
        if(nearD<.04||nearD>=hit)continue;
        hit=nearD;normal=normalize((v*hit-l)*warp);
        if(p.speed.w<=-4.){
            float3 h=v*hit-l;
            normal=normalize(h/stretch+axis*(shear*dot(axis,h)));
        }
        age=p.speed.w;radius=r;
        if(age==-5.){
            float m=p.clock.x+p.clock.y+p.clock.z;
            float carbon=p.clock.y/max(m,1.e-9);
            float ash=p.clock.z/max(m,1.e-9);
            age=-5.-carbon-2.*ash;
            radius=p.clock.w; // surface temperature for deposit shading
        }

    }
    return hit;
}
float3 shadePocket(float3 behind,float3 dir,float3 n,float age,float radius,bool cut){
    float3 refl=reflect(dir,n);
    float border=1.-saturate(dot(n,-dir));
    float fresnel=.025+.975*pow(border,3.);
    float edge=pow(4.*border*(1.-border),6.);
    float cap=age<0.?0.:saturate(age/max(.0001,1.6*sqrt(RHO*pow(radius*SCALE,3.)/SIGMA)));
    // Reflect strip lights and the incandescent die in the thin cap.
    float3 lit=pow(saturate(dot(refl,normalize(float3(-.54,.75,.44)))),28.)*float3(2.4,2.28,2.1);
    lit+=pow(saturate(dot(refl,normalize(float3(.53,.35,-.61)))),34.)*float3(2.25,1.09,.28);
    lit+=exp(-48.*abs(refl.y-.63))*float3(.69,.79,.99);
    lit+=exp(-15.*abs(refl.y+.69))*float3(.98,.27,.06)*smoothstep(-.68,.41,refl.x);
    if(age<=-5.){
        float burn=-age-5.;
        float3 body=mix(float3(.075,.007,.002),float3(.004,.003,.003),saturate(burn));
        body=mix(body,float3(.18,.136,.10),saturate(burn-1.));
        return body+.026*lit+float3(.31,.039,.004)*smoothstep(565.,1090.,radius);
    }
    if(age==-2. || age==-4.){
        return float3(.20,.003,.002)*(.24+.76*abs(n.y))+lit*1.3+fresnel*float3(.81,.24,.096);
    }
    float3 body=mix(float3(.019,.0007,.0028),behind,cut?.16:.28);
    body+=float3(.33,.041,.007)*pow(saturate(-n.y),3.);
    body+=edge*float3(.11,.014,.004);
    body*=1.-.78*smoothstep(.17,.52,border);
    return mix(body,behind,cap*.28)+lit*(.52+.56*fresnel)+fresnel*float3(.55,.15,.064);
}
float3 blood(float2 uv,float t,float ride,device const float *field,device const float4 *solid,
             device const Pocket *gas,device const int *tiles,device const int *mist,device const int *waves,uint2 pixel,float initial,float3 follow){
    float sec=t-35.;
    float heat=smoothstep(.12,2.36,sec)*smoothstep(460.,950.,initial);
    float3 state=pose(t);
    float yaw=state.x,roll=state.y,height=state.z;
    TankLens cam=tankLens(t,ride,follow);
    float3 eye=cam.eye,target=cam.target;
    float3 dir=normalize(cam.zoom*cam.axis+uv.x*cam.right+uv.y*cam.up);
    float y;

    float3 stamp=forge(eye,dir,12.,yaw,roll,height,sec,solid,initial,y);
    // A cut through the bath reveals gas on the wetted metal. Attenuate
    // objects with their real distance behind the virtual cut plane.
    float3 bubbleN=0.;
    float age=0.,radius=0.;
    if(cam.section){
        float d=closestPocket(gas,tiles,pixel,cam,dir,y,bubbleN,age,radius);
        float dep=exp(-max(0.,y-.61)*2.6);
        float3 c=mix(float3(.084,.0005,.002),stamp*float3(.85,.21,.088),dep);
        if(d<y){
            c=shadePocket(c,dir,bubbleN,age,radius,true);
            float absorb=exp(-max(0.,d-.65)*2.99);
            c=mix(float3(.132,.0006,.003),c,absorb);
        }
        if(dir.y>.003){
            float h=-eye.y/dir.y;
            if(h<min(d,2.)){
                float3 p=eye+h*dir;
                float e=wetLevel(field,p);
                float v=saturate((.5-e)*1.3);
                float3 rim=float3(.95,.165,.03)*pow(v,2.);
                c+=rim*.25+float3(.14,.012,.003)*smoothstep(.0,.14,dir.y);
            }
        }
        return c+float3(.041,.001,.002)*heat;
    }
    float3 n;
    float f=liquid(field,eye,dir,y+.024,n);
    if(f<min(y+.024,9.) && n.y>.23)refineBath(waves,eye,dir,n,f);
    float2 p=eye.xz+dir.xz*f;
    float h=eye.y+dir.y*f;
    float3 mirror=reflect(dir,n);

    float slope=1.-saturate(n.y);
    float fresnel=.029+.971*pow(1.-saturate(dot(n,-dir)),5.);

    float3 c=float3(.008,.001,.004);
    float range=exp(-.110*dot(p,p));
    float rim=length(p*float2(.72,1.));
    float shine=exp(-1.7*rim)*heat;
    // Oxide-red scatter through thin rims, strong absorption in the body.
    float3 surf=float3(.039,.00027,.0018)*(.06+range*(.38+.48*noise(p*1.4)));
    surf+=float3(.031,.00043,.0014)*range*(1.+n.z)*heat;
    surf+=float3(.19,.0028,.0018)*shine;
    float reflection;
    if(f<10. && range>.03){
        float3 lit=forge(float3(p.x,h,p.y)+.003*n,mirror,5.,yaw,roll,height,sec,solid,initial,reflection);
        surf+=lit*min(.72,.084+fresnel*1.2)*float3(.86,.55,.32);
    }
    float key=pow(saturate(dot(mirror,normalize(float3(.51,.85,-.18)))),89.);
    float back=pow(saturate(dot(mirror,normalize(float3(-.32,.89,-.44)))),70.);
    float left=exp(-125.*abs(mirror.x+.7*mirror.y+.18))*smoothstep(.2,.8,mirror.y);
    float glint=exp(-74.*abs(mirror.y-.85))*smoothstep(-.24,.19,mirror.x);
    float bounce=pow(saturate(dot(mirror,normalize(float3(-.62,.15,.77)))),26.);
    float3 studio=float3(.6,.81,1.)*(key*1.15+glint*.66)+float3(1.,.82,.69)*(back*1.3+left+bounce*.45);
    surf+=range*studio*(.48+3.1*fresnel);
    float edge=pow(saturate(dot(mirror,normalize(float3(.35,.49,.8)))),58.);
    surf+=float3(1.,.76,.65)*range*edge*.83;
    float edgeLight=smoothstep(.09,.47,slope)*pow(1.-abs(mirror.z+.13)*.8,10.);
    surf+=float3(.107,.129,.16)*edgeLight*range;

    surf+=range*float3(.118,.0017,.0024)*smoothstep(.015,.25,h)*(.115+.74*saturate(n.z));
    surf+=range*float3(.24,.019,.016)*fresnel*min(1.,slope*3.);
    if(ride< -3.){
        // A strip softbox for glancing highlights on the tiny wave trains.
        float line=exp(-125.*abs(mirror.y-.678));
        surf+=float3(.81,.85,1.)*(.27*line+.31*pow(saturate(dot(mirror,normalize(float3(.12,.77,-.62)))),56.));
    }
    c=mix(c,surf,1.-smoothstep(7.,16.,f));
    if(y<f)c=stamp;

    float stop=min(y,f);
    float d=closestPocket(gas,tiles,pixel,cam,dir,stop,bubbleN,age,radius);
    if(d<stop){
        c=shadePocket(c,dir,bubbleN,age,radius,false);
        stop=d;
    }
    float2 xy=uv-float2(0.,(height-target.y)*.37);
    float light=exp(-4.6*length(xy*float2(.84,1.28)));
    c+=heat*light*float3(.103,.004,.002);
    if(t>=38.85)c=fogged(c,eye,dir,stop,mist);
    float fade=ride<0.?0.:smoothstep(9.1,10.6,sec);
    c*=1.-fade*.85;
    return c;
}
