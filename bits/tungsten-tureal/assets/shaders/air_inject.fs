#version 330
#include "local.glsl"
// The 8 x 8 tiles each hold one depth layer of the camera frustum.
// Quadratic slice spacing gives small steps near the eye. Units are
// distance along a normalized ray, matching the scene depth resolve.
uniform vec2 tile;
uniform mat4 invVP,lightVP;
uniform vec3 sun,viewPos,light; // night, solar visibility enabled, lamp gain
uniform vec4 fog;
uniform sampler2D shadowMap,cameraDepth;
uniform sampler2D worldField,links;
uniform vec4 region;
uniform vec3 world; // split, show only higher orders, respect occluders
uniform int transport;
layout(location=0) out vec4 finalColor;
layout(location=1) out vec4 isotropic;

// A narrow cone may cross a slice without touching its center.
// Reject the segment's bounding sphere against the cone, then integrate
// the footprint only where the angular gradient can be large. Sample
// shadow visibility at the energy centroid so a blade of light doesn't
// alternate between a fully lit slab and empty space as the camera pans.
float footprint(vec3 d,vec3 ray,float len,float width,vec4 axis,float inner,out vec3 center) {
    center=d;
    if(axis.w<0.) return 1.;
    float axial=dot(d,axis.xyz);
    float radius=.5*len+width;
    if(axial < -radius) return 0.;
    float outerSin=sqrt(max(0.,1.-axis.w*axis.w));
    vec3 lateral=(d-axial*axis.xyz)*axis.w;
    float bound=radius+axial*outerSin;
    if(dot(lateral,lateral)>bound*bound) return 0.;
    float innerSin=sqrt(max(0.,1.-inner*inner));
    float sum=0.,moment=0.;
    for(int j=0;j<8;j++) {
        float t=len*((float(j)+.5)/8.-.5);
        vec3 v=d+t*ray;
        float along=dot(v,axis.xyz);
        float side=length(v-along*axis.xyz);
        float outside=side*axis.w-along*outerSin;
        float inside=side*inner-along*innerSin;
        // Widen only the transition across a cell's projected footprint.
        float w=smoothstep(0.,1.,(width-outside)/max(1.e-6,2.*width+inside-outside));
        if(along<=0.) w=0.;
        sum+=w;
        moment+=w*t;
    }
    if(sum>0.) center+=ray*(moment/sum);
    return sum*.125;
}

vec3 lamps(vec3 p,vec3 ray,float stepLen,out vec3 mean) {
    ivec2 list=lightList(p.xz);
    float width=max(.09,.72*length(p-viewPos)/tile.y);
    vec3 sum=vec3(0.);
    mean=vec3(0.);
    for(int i=0;i<lightCount+list.y;i++) {
        vec4 src,axis,power;
        int id=readLamp(i,list.x,src,axis,power);
        vec3 d=p-src.xyz;
        float d2=max(dot(d,d),1.e-6),x=d2/(src.w*src.w);
        if(x>=1.) continue;
        vec3 center;
        float cone=footprint(d,ray,stepLen,width,axis,power.w,center);
        if(cone<=0.) continue;
        d2=max(dot(center,center),1.e-6);
        vec3 dir=center*inversesqrt(d2);
        vec3 visible=localLight(id,center,src.w,vec3(0.),1.);
        // Forward lobe for light scattering toward the camera (g=.35).
        float mu=clamp(-dot(dir,ray),-1.,1.);
        float phase=.8775*pow(1.1225-.7*mu,-1.5);
        float fade=1.-x*x;
        vec3 incident=power.rgb*(fade*fade*cone*visible/(.24+d2));
        mean+=incident;
        sum+=incident*phase;
    }
    mean*=.07957747*light.z;
    return sum*(.07957747*light.z);
}

ivec2 worldAddress(ivec3 p) {
    return p.xz+64*ivec2(p.y&7,p.y>>3);
}

// Pull interpolation back to the receiver side of a covered connection.
// Hardware handles X and Z. Explicit Y interpolation keeps unrelated
// slices separate even when the atlas wraps to the next row.
vec3 worldLight(vec3 p) {
    vec3 cell=(p-region.xyz)/region.w;
    vec3 margin=min(cell,vec3(64.,32.,64.)-cell);
    float edge=min(margin.x,min(margin.y,margin.z));
    if(edge<=0.) return vec3(0.);
    vec3 q=clamp(cell-.5,vec3(0.),vec3(63.,31.,63.));
    ivec3 low=ivec3(q);
    vec3 f=fract(q);
    if(world.z>.5) {
        ivec3 nearCell=ivec3(q+.5);
        vec3 openFace=vec3(
            texelFetch(links,worldAddress(ivec3(low.x,nearCell.yz)),0).x,
            texelFetch(links,worldAddress(ivec3(nearCell.x,low.y,nearCell.z)),0).y,
            texelFetch(links,worldAddress(ivec3(nearCell.xy,low.z)),0).z);
        f=mix(step(vec3(.5),f),f,openFace);
    }
    vec2 offset=f.xz+.5;
    vec2 a=vec2(worldAddress(low))+offset;
    low.y=min(low.y+1,31);
    vec2 b=vec2(worldAddress(low))+offset;
    vec2 scale=vec2(1./512.,1./256.);
    return smoothstep(0.,2.,edge)*mix(textureLod(worldField,a*scale,0.).rgb,
                                      textureLod(worldField,b*scale,0.).rgb,f.y);
}

void main() {
    vec2 layer=floor(gl_FragCoord.xy/tile);
    vec2 uv=gl_FragCoord.xy/tile-layer;
    float k=layer.x+8.*layer.y;
    isotropic=vec4(0.);
    float stop=fog.w;
    if(transport!=0) {
        float depth=textureLod(cameraDepth,uv,0.).r;
        vec4 surface=invVP*vec4(vec3(uv,depth)*2.-1.,1.);
        stop=length(surface.xyz/surface.w-viewPos);
    }
    vec4 point=invVP*vec4(uv*2.-1.,.99,1.);
    vec3 ray=normalize(point.xyz/point.w-viewPos);
    float start=fog.w*k*k/4096.;
    float stepLen=fog.w*(2.*k+1.)/8192.;
    float mu=clamp(dot(normalize(sun),ray),-1.,1.);
    float phase=.64*pow(1.36-1.2*mu,-1.5);
    vec3 sky=mix(vec3(.056,.131,.26),vec3(.008,.018,.047),light.x);
    vec3 solar=mix(vec3(1.08,.475,.16),vec3(.05,.082,.17),light.x);
    vec3 beam=solar*(.32+.36*phase);
    vec4 front=vec4(0.);
    for(int j=0;j<2;j++) {
        float distanceHere=start+(float(j)+.5)*stepLen;
        vec3 p=viewPos+ray*distanceHere;
        float density=fog.x*exp(-max(0.,p.y-fog.y)/fog.z);
        float opacity=1.-exp(-density*stepLen);
        vec3 q=(lightVP*vec4(p,1.)).xyz*.5+.5;
        vec3 vis=vec3(1.);
        if(light.y>.5 && all(greaterThanEqual(q,vec3(0.))) && all(lessThanEqual(q,vec3(1.)))) {
            vis=step(q.z-.00045,bandDepth(textureLod(shadowMap,q.xy,0.)));
        }
        vec3 scatter=sky+beam*vis;
        vec3 mean=vec3(0.);
        if(light.z>0.) scatter+=lamps(p,ray,stepLen,mean);
        // Higher orders see the angular average, independent of which
        // way the camera views a beam. The phase functions average to 1.
        if(transport!=0 && distanceHere<=stop)
            isotropic+=(1.-isotropic.a)*opacity*vec4(sky+.68*solar*vis+mean,1.);
        front+=(1.-front.a)*opacity*vec4(scatter,1.);
    }
    if(world.x<1. && uv.x>=world.x) {
        vec3 diffuse=worldLight(viewPos+ray*(start+stepLen));
        front.rgb=front.a*diffuse+(world.y>.5 ? vec3(0.) : front.rgb);
    }
    finalColor=front;
}
