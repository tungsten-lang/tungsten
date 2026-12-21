#version 330
#include "local.glsl"
// Fixed 64 x 32 x 64 cells. The atlas packs Y slices in eight columns.
// Neither camera matrices nor scene depth enter this calculation.
uniform sampler2D texture0,firstOrder,links,shadowMap,diagonals,broad;
uniform vec4 region,fog;
uniform mat4 lightVP;
uniform vec3 light;
uniform float albedo;
uniform int stage,useWalls,rays,spread;
// TUREAL_FILTERS
#ifdef TUREAL_FILTERS
#define Through vec3
float brightest(vec3 v) { return max(v.x,max(v.y,v.z)); }
vec3 bands(float packedValue) {
    uvec3 bits=uvec3(uint(packedValue))>>uvec3(16,8,0);
    return vec3(bits&255u)/255.;
}
#else
#define Through float
float brightest(float v) { return v; }
float bands(float v) { return v; }
#endif
out vec4 finalColor;

ivec2 address(ivec3 c) {
    return c.xz+64*ivec2(c.y&7,c.y>>3);
}

// Angular average of the same phase functions used by the camera pass.
// Account for the footprint of a finite cell at a narrow cone boundary.
vec3 illuminate(vec3 p) {
    vec3 sky=mix(vec3(.056,.131,.26),vec3(.008,.018,.047),light.x);
    vec3 solar=mix(vec3(1.08,.475,.16),vec3(.05,.082,.17),light.x);
    vec3 q=(lightVP*vec4(p,1.)).xyz*.5+.5;
    vec3 vis=vec3(1.);
    if(light.y>.5 && all(greaterThanEqual(q,vec3(0.))) && all(lessThanEqual(q,vec3(1.)))) {
        vis=step(q.z-.00045,bandDepth(textureLod(shadowMap,q.xy,0.)));
    }
    vec3 total=sky+.68*solar*vis;
    if(light.z<=0.) return total;
    ivec2 list=lightList(p.xz);
    for(int i=0;i<lightCount+list.y;i++) {
        vec4 src,axis,power;
        int id=readLamp(i,list.x,src,axis,power);
        vec3 v=p-src.xyz;
        float d2=max(dot(v,v),1.e-6),x=d2/(src.w*src.w);
        if(x>=1.) continue;
        float cone=1.;
        if(axis.w>=0.) {
            float along=dot(v,axis.xyz);
            if(along<=0.) continue;
            float side=length(v-along*axis.xyz);
            float outer=side*axis.w-along*sqrt(max(0.,1.-axis.w*axis.w));
            float inner=side*power.w-along*sqrt(max(0.,1.-power.w*power.w));
            float w=.45*region.w;
            cone=smoothstep(0.,1.,(w-outer)/max(1.e-6,2.*w+inner-outer));
            if(cone<=0.) continue;
        }
        vec3 visibility=localLight(id,v,src.w,vec3(0.),1.);
        float f=1.-x*x;
        total+=power.rgb*(visibility*cone*f*f*(.07957747*light.z)/(.24+d2));
    }
    return total;
}

// Approximate the growing solid angle of a sample using two source
// widths. Exchange radiance symmetrically through open connections.
// Retain blocked weight at the center. The opacity ratio preserves
// opacity-weighted energy when the two cells have different densities.
vec4 broaden(ivec3 c,int axis) {
    vec4 here=texelFetch(texture0,address(c),0);
    vec3 result=here.rgb;
    const float kernel[6]=float[6](.923116,.726149,.486752,.278037,.135335,.056135);
    for(int side=-1;side<=1;side+=2) {
        ivec3 d=ivec3(0);
        d[axis]=side;
        ivec3 p=c;
        Through w=Through(1./6.211048);
        for(int k=0;k<6;k++) {
            ivec3 next=p+d;
            if(uint(next[axis])>=uint(axis==1 ? 32 : 64)) break;
            if(useWalls!=0) w*=bands(texelFetch(links,address(min(p,next)),0)[axis]);
            if(brightest(w)<=0.) break;
            vec4 src=texelFetch(texture0,address(next),0);
            result+=w*kernel[k]*min(1.,src.a/max(here.a,.000001))*(src.rgb-here.rgb);
            p=next;
        }
    }
    return vec4(max(result,vec3(0.)),here.a);
}

vec4 sourceAt(ivec3 cell,float distanceCells) {
    ivec2 px=address(cell);
    if(spread==0 || distanceCells<=1.) return texelFetch(texture0,px,0);
    vec4 cone=texelFetch(broad,px,0);
    if(distanceCells>=9.) return cone;
    return mix(texelFetch(texture0,px,0),cone,smoothstep(1.,9.,distanceCells));
}

// March to the physical volume boundary. A shared open fraction is
// applied before entering the next cell. Negative directions fetch
// that fraction from the neighbor. Alpha stores full-cell opacity.
vec3 gatherAxis(ivec3 cell,ivec3 delta,int count,int axis,float initial) {
    Through transmit=Through(initial);
    vec3 sum=vec3(0.);
    ivec3 edge=cell+min(delta,ivec3(0));
    for(int j=0;j<count;j++) {
        cell+=delta;
        vec4 v=sourceAt(cell,float(j+1));
        if(useWalls!=0)
            transmit*=bands(texelFetch(links,address(edge),0)[axis]);
        if(brightest(transmit)<.0001) break;
        sum+=transmit*v.a*v.rgb;
        transmit*=1.-v.a;
        edge+=delta;
    }
    return sum;
}

// The anchor is the componentwise lower corner of the crossed square
// or cube, independent of travel direction. At an exact edge/corner tie
// require every incident face to be open. Min retains partial coverage
// without applying a single thin wall multiple times at the same tie.
vec3 faces(ivec3 c) {
    return texelFetch(texture0,address(min(c,ivec3(63,31,63))),0).rgb;
}
// Minima must be computed on each band, never on the packed integer.
float minimum(float a,float b) {
#ifndef TUREAL_FILTERS
    return min(a,b);
#else
    uvec3 mask=uvec3(16711680u,65280u,255u);
    uvec3 bits=min(uvec3(uint(a))&mask,uvec3(uint(b))&mask);
    return float(bits.x|bits.y|bits.z);
#endif
}
vec4 crossing(ivec3 c) {
    vec3 a=faces(c);
    vec3 x=faces(c+ivec3(1,0,0)),y=faces(c+ivec3(0,1,0)),z=faces(c+ivec3(0,0,1));
    float xy=minimum(minimum(a.x,a.y),minimum(x.y,y.x));
    float xz=minimum(minimum(a.x,a.z),minimum(x.z,z.x));
    float yz=minimum(minimum(a.y,a.z),minimum(y.z,z.y));
    float farX=faces(c+ivec3(0,1,1)).x;
    float farY=faces(c+ivec3(1,0,1)).y;
    float farZ=faces(c+ivec3(1,1,0)).z;
    return vec4(xy,xz,yz,minimum(minimum(xy,minimum(xz,yz)),minimum(farX,minimum(farY,farZ))));
}

// Six pairs through edges and four pairs through corners. The atlas
// stores unit-pitch opacity, so integrate over sqrt(2) or sqrt(3) cells.
const ivec3 slant[10]=ivec3[10](
    ivec3(1,1,0),ivec3(1,-1,0),ivec3(1,0,1),ivec3(1,0,-1),
    ivec3(0,1,1),ivec3(0,1,-1),ivec3(1,1,1),ivec3(1,1,-1),
    ivec3(1,-1,1),ivec3(1,-1,-1));
vec3 gatherSlant(ivec3 c,ivec3 d,int channel,float stride,float initial) {
    Through trans=Through(initial);
    ivec3 edge=c+min(d,ivec3(0));
    vec3 sum=vec3(0.);
    ivec3 limit=ivec3(63,31,63);
    ivec3 reach=(limit-c)*max(d,ivec3(0))+c*max(-d,ivec3(0))+63*(1-abs(d));
    int count=min(reach.x,min(reach.y,reach.z));
    for(int j=0;j<count;j++) {
        c+=d;
        if(useWalls!=0) trans*=bands(texelFetch(diagonals,address(edge),0)[channel]);
        if(brightest(trans)<.0001) break;
        vec4 v=sourceAt(c,float(j+1)*stride);
        float t=pow(max(0.,1.-v.a),stride);
        sum+=trans*(1.-t)*v.rgb;
        trans*=t;
        edge+=d;
    }
    return sum;
}

void main() {
    ivec2 px=ivec2(gl_FragCoord.xy);
    ivec3 c=ivec3(px.x&63,(px.x>>6)+8*(px.y>>6),px.y&63);
    if(stage==3) { finalColor=crossing(c); return; }
    if(stage>=4) { finalColor=broaden(c,stage-4); return; }
    if(stage==0) {
        vec3 p=region.xyz+(vec3(c)+.5)*region.w;
        float density=fog.x*exp(-max(0.,p.y-fog.y)/fog.z);
        float opacity=1.-exp(-density*region.w);
        finalColor=vec4(illuminate(p),opacity);
        return;
    }
    vec4 here=texelFetch(texture0,px,0);
    float h=sqrt(max(0.,1.-here.a));
    vec3 sum=6.*(1.-h)*here.rgb;
    sum+=gatherAxis(c,ivec3(-1,0,0),c.x,0,h);
    sum+=gatherAxis(c,ivec3(1,0,0),63-c.x,0,h);
    sum+=gatherAxis(c,ivec3(0,-1,0),c.y,1,h);
    sum+=gatherAxis(c,ivec3(0,1,0),31-c.y,1,h);
    sum+=gatherAxis(c,ivec3(0,0,-1),c.z,2,h);
    sum+=gatherAxis(c,ivec3(0,0,1),63-c.z,2,h);
    // Retain S1 between iterations. The last result goes into the
    // camera integrator, which already includes directional S1.
    vec3 base=stage==1 ? texelFetch(firstOrder,px,0).rgb : vec3(0.);
    if(rays==6) {
        finalColor=vec4(base+(albedo/6.)*sum,here.a);
        return;
    }
    // Normalized 26-point Lebedev quadrature. Every direction also
    // sees half the local cell before entering the first neighbor.
    sum*=1./21.;
    for(int i=0;i<10;i++) {
        float stride=i<6 ? sqrt(2.) : sqrt(3.);
        float weight=i<6 ? 4./105. : 9./280.;
        int channel=min(i/2,3);
        float t=pow(h,stride);
        vec3 pair=2.*(1.-t)*here.rgb;
        pair+=gatherSlant(c,slant[i],channel,stride,t);
        pair+=gatherSlant(c,-slant[i],channel,stride,t);
        sum+=weight*pair;
    }
    finalColor=vec4(base+albedo*sum,here.a);
}
