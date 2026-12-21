#version 330
in vec3 world;
in vec4 lightCoord;
uniform sampler2D shadowMap;
uniform sampler2D texture0;
uniform sampler2D mirrorMap;
uniform vec2 mirrorSize;
uniform vec2 seaOptics; // authored finish and optional comparison boundary
uniform vec3 towardsEye;
uniform int mapFlags;
uniform int packedShore;
uniform int channelView;
uniform float time;
uniform vec3 sun;
uniform vec4 vessel;
uniform float night;
#include "local.glsl"
#include "sun.glsl"
#include "clouds.glsl"
out vec4 finalColor;
float hash(vec2 v) { return fract(sin(dot(v,vec2(39.73,117.11)))*437.37); }
float noise(vec2 p) {
    vec2 i=floor(p), f=fract(p);
    f=f*f*(3.-2.*f);
    return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+1.),f.x),f.y);
}
#include "swell.glsl"
// Each code holds the closest occupied column in a row. A pair of
// equidistant columns is resolved on the fragment's side of the center.
vec2 shoreDistances(vec2 p,ivec2 center,ivec2 dim) {
    ivec2 texel=center+2;
    if(any(lessThan(texel,ivec2(0))) || any(greaterThanEqual(texel,dim))) return vec2(2.);
    ivec4 b=ivec4(texelFetch(texture0,texel,0)*255.+.5);
    int rows=b.r | (b.g<<8) | (b.b<<16) | (b.a<<24);
    if(rows==0x24924924) return vec2(2.);
    if((rows & 0x3f000)==0) return vec2(0.);
    // Column offsets + 2, four bits each. Two lookup tables resolve
    // the symmetric cases on the left and right halves respectively.
    int columns=p.x<float(center.x) ? 0x04061312 : 0x44063312;
    vec2 dist=vec2(4.);
    for(int y=-2;y<=2;++y) {
        ivec2 shift=(ivec2(rows,rows>>3)&7)<<2;
        ivec2 x=((ivec2(columns)>>shift)&15)-2;
        vec2 a=max(abs(p-vec2(center+ivec2(x.x,y)))-.5,vec2(0.));
        vec2 b=max(abs(p-vec2(center+ivec2(x.y,y)))-.5,vec2(0.));
        dist=min(dist,vec2(dot(a,a),dot(b,b)));
        rows>>=6;
    }
    return sqrt(dist);
}

// Exact distance to the edges of nearby unit tiles. Each terrain texel
// describes dry land, shallow water or open sea. Borders face open water.
vec2 coast(vec2 p) {
    ivec2 dim=textureSize(texture0,0);
    ivec2 center=ivec2(floor(p+.5));
    if ((mapFlags & 1)==0) return vec2(2.);
    if (packedShore!=0) return shoreDistances(p,center,dim);
    if (any(lessThan(center,ivec2(-2))) ||
        any(greaterThanEqual(center,dim+2))) return vec2(2.);
    vec2 dist=vec2(4.);
    for (int y=-2; y<=2; ++y) for (int x=-2; x<=2; ++x) {
        ivec2 cell=center+ivec2(x,y);
        if (any(lessThan(cell,ivec2(0))) || any(greaterThanEqual(cell,dim))) continue;
        float h=texelFetch(texture0,cell,0).r;
        vec2 v=max(abs(p-vec2(cell))-.5,vec2(0.));
        float dd=dot(v,v);
        if (h>.8) dist.x=min(dist.x,dd);
        if (h>.2) dist.y=min(dist.y,dd);
    }
    return sqrt(dist);
}
// The mirror is cleared to transparent black. Filter radiance and
// coverage together, then fill the uncovered part with the sky. Keep
// footprints proportional to the view when the mirror resolution changes.
vec3 lagoon(vec3 water,vec2 st,vec2 rippleUV,vec3 waves,float foam,
            float shoal,float wake,float ripple,float transmission) {
    float rough=seaOptics.x==1. ? .08 : (seaOptics.x==2. ? .46 : 1.);
    vec3 n=normalize(vec3(-waves.x,1.,-waves.y));
    vec3 ray=reflect(-towardsEye,n);
    float grazing=pow(1.-clamp(dot(n,towardsEye),0.,1.),5.);
    float horizon=1.-smoothstep(0.,.95,ray.y);
    float dusk=clamp((.8-sun.y)*2.5,0.,1.);
    vec3 veil=mix(vec3(.29,.63,.82),vec3(1.35,.48,.19),dusk);
    vec3 sky=mix(vec3(.055,.20,.37),veil,horizon)*(.42+.58*transmission);
    sky=mix(sky,mix(vec3(.004,.014,.047),vec3(.04,.14,.26),horizon),night);
    vec2 center=st+rippleUV*(.12+rough*1.24);
    // Long strokes along the projected vertical spread lamp highlights.
    // Reduce the footprint on crests so that the nearest glints stay sharp.
    vec2 stride=vec2(.0015*(ripple-.5),.0075)*rough*(1.28-.81*wake);
    vec4 reflected=texture(mirrorMap,center)*.375;
    reflected+=.25*(texture(mirrorMap,center-stride)+texture(mirrorMap,center+stride));
    reflected+=.0625*(texture(mirrorMap,center-2.*stride)+texture(mirrorMap,center+2.*stride));
    vec2 border=min(center,1.-center);
    reflected*=smoothstep(0.,.022,min(border.x,border.y));
    vec3 light=reflected.rgb+sky*(1.-clamp(reflected.a,0.,1.));
    float weight=mix(.84-.36*rough,.97,grazing);
    weight*=1.-.88*clamp(foam,0.,1.);
    weight*=1.-.35*shoal;
    return mix(water,light,weight);
}

void main() {
    vec2 p=world.xz;
    bool tuned=seaLook.y>0. && gl_FragCoord.x>=seaLook.z;
    float t=time*.35*(tuned ? seaWind.w : 1.);
    float weave=noise(p*vec2(.4,.7)+t*.1);
    float ripple=noise(p*2.5-vec2(.52,.7)*t);
    float wake=noise(vec2((p.x-p.y)*1.6,(p.x+p.y)*9.+weave*3.+ripple)+t);
    vec2 depth=coast(p);
    float shoal=1.-smoothstep(0.,1.94,depth.y+.23*(weave-.5));
    vec3 sea=mix(vec3(.018,.102,.188),vec3(.039,.378,.452),weave*.78+wake*.16);
    sea=mix(sea,vec3(.069,.65,.66)+vec3(.08,.12,.065)*ripple,shoal*.88);
    // Two thin, broken surf lines travel toward the coast. Dampen the
    // narrowest features when seeing the whole chart from a distance.
    float bank=depth.x+.14*(ripple-.5)+.045*(wake-.5);
    float breaker=.42+.21*sin(2.7*t+weave*5.);
    float foam=1.-smoothstep(.018,.078,abs(bank-breaker));
    foam+=.48*(1.-smoothstep(.012,.05,abs(bank-breaker-.28)));
    foam*=smoothstep(.18,.68,ripple+.3*wake)*smoothstep(.13,.27,bank);
    float pixel=length(fwidth(p));
    foam*=1.-smoothstep(.042,.16,pixel);
    if(tuned) foam*=seaLook.x;
    sea=mix(sea,vec3(.78,.98,.89),foam*.85);
    sea+=vec3(.23,.38,.27)*shoal*smoothstep(.76,.96,ripple);
    vec3 q=lightCoord.xyz/lightCoord.w*.5+.5;
    vec3 shade=step(bandDepth(texture(shadowMap,q.xy))+.00004,vec3(q.z));
    if(sunDisk.x>0. && gl_FragCoord.x>=sunDisk.y) shade=1.-diskLight(q);
    if(channelView>=16) {
        finalColor=vec4(lampView(channelView,world,vec3(0,1,0),sea,true),1.);
        return;
    }
    if(channelView==8) {
        finalColor=vec4(vec3(1.-shade),1.);
        return;
    }
    float transmission=cloudLight(world,sun);
    if(channelView==9) {
        finalColor=vec4(vec3(transmission),1.);
        return;
    }
    if(all(greaterThan(q.xy,vec2(0))) && all(lessThan(q.xy,vec2(1)))) sea*=1.-shade*mix(.36,.09,night);
    sea+=smoothstep(.81,.96,wake)*(.08+.14*weave);
    vec2 delta=p-vessel.xy;
    float aft=-dot(delta,vessel.zw);
    float side=abs(dot(delta,vec2(-vessel.w,vessel.z)));
    if(aft>-.7 && aft<2.9 && side<1.5 && dot(vessel.zw,vessel.zw)>.5) {
        float edge=.17+.32*(aft+.38)+.05*(ripple-.5);
        float bow=1.-smoothstep(.03,.15,abs(side-edge));
        float stern=(1.-smoothstep(.16,.48,side))*smoothstep(.39,.84,aft);
        float fade=smoothstep(-.7,-.36,aft)*(1.-smoothstep(.35,2.85,aft));
        float spray=clamp((bow+stern)*fade*(.24+.81*wake),0.,1.);
        sea=mix(sea,vec3(.82,.97,.92),spray);
    }
    float dusk=clamp((.8-sun.y)*2.,0.,1.);
    sea=mix(sea,sea*vec3(.82,.7,.88)+vec3(.11,.02,.04),dusk);
    sea+=vec3(.89,.5,.19)*dusk*smoothstep(.65,.94,wake)*weave;
    vec3 midnight=sea*vec3(.24,.44,.64)+vec3(.004,.013,.065);
    midnight+=vec3(.11,.36,.55)*foam*shoal;
    midnight+=vec3(.045,.12,.21)*smoothstep(.83,.96,wake);
    sea=mix(sea,midnight,night);
    // The diffuse sea keeps skylight. Direct glints lose the full
    // sunlight contribution. Reflections and local lights follow.
    sea*=1.-.54*(1.-transmission)*(1.-night);
    vec3 waves=vec3(0.);
    if(tuned) {
        waves=swell(p,pixel,time*seaWind.w)*mix(1.,.58,shoal);
        float froth;
        vec2 drift=seaWind.xy*(time*seaWind.w);
        vec2 surface=p+vec2(.077*weave,.061*ripple);
        float spray=mix(noise((surface-drift*.59)*19.),.5,smoothstep(.02,.075,pixel));
        float cover=1.-(1.-dot(shade,vec3(.2126,.7152,.0722)))*transmission;
        sea=waveColor(sea,waves,shoal,ripple,wake,spray,cover,night,sun,towardsEye,froth);
        foam=max(foam,froth);
    }
    if(mirrorSize.x>0.) {
        // With Y kept up on both cameras the mirror is vertically flipped.
        // Reflected sky has zero coverage. Keep the deep water visible there.
        vec2 uv=gl_FragCoord.xy/mirrorSize;
        vec2 rip=vec2(ripple-.5,wake-.5)*vec2(.011,.024);
        if(tuned) {
            vec2 back=towardsEye.xz/max(.001,length(towardsEye.xz));
            rip+=vec2(dot(waves.xy,vec2(back.y,-back.x)),dot(waves.xy,back))*vec2(.027,.053);
        }
        if(seaOptics.x>0. && uv.x>=seaOptics.y) {
            sea=lagoon(sea,vec2(uv.x,1.-uv.y),rip,waves,foam,shoal,wake,ripple,transmission);
        } else {
            vec4 reflection=texture(mirrorMap,vec2(uv.x,1.-uv.y)+rip);
            float angle=pow(1.-clamp(towardsEye.y,0.,1.),3.);
            float amount=(.37+.63*angle+.11*night)*(1.-.77*clamp(foam,0.,1.));
            sea=mix(sea,reflection.rgb,amount*reflection.a);
        }
    }
    ivec2 list=lightList(world.xz);
    for(int i=0;i<lightCount+list.y;i++) {
        vec4 source,axis,power;
        int lampId=readLamp(i,list.x,source,axis,power);
        vec3 delta=source.xyz-world;
        float d2=max(.00001,dot(delta,delta));
        float x=d2/(source.w*source.w);
        if(x>=1.) continue;
        vec3 lamp=delta*inversesqrt(d2);
        float cone=smoothstep(axis.w,power.w,-dot(lamp,axis.xyz));
        if(cone<=0.) continue;
        float energy=cone*max(power.r,max(power.g,power.b))*(1.-x*x)*(1.-x*x)/(.5+d2);
        vec3 filtered=cone*surfaceLight(lampId,-delta,source.w,vec3(0.,1.,0.),max(0.,lamp.y),energy);
        float shimmer=.22+.43*ripple+1.5*smoothstep(.61,.92,wake);
        if(tuned) shimmer*=clamp(1.+1.5*dot(waves.xy,lamp.xz),.32,1.7);
        sea+=filtered*shimmer*power.rgb*(1.-x*x)*(1.-x*x)/(.5+d2);
    }
    finalColor=vec4(sea,1.);
}
