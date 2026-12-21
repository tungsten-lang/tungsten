#version 330
// TUREAL_STATIC_CAPTURE
// TUREAL_SOLID_CAMERA
#ifndef TUREAL_STATIC_CAPTURE
#include "reflection.glsl"
#include "layer_air.glsl"
#endif
in vec3 world;
in vec3 normal;
in vec2 fragTexCoord;
in vec4 fragColor;
in vec4 lightCoord;
in vec4 worldTangent;
in vec3 localPoint, localNormal;
uniform sampler2D texture0, texture1, texture2, texture3, texture4, texture5;
uniform sampler2D shadowMap;
uniform int mapFlags;
uniform bool turealDoubleSided;
uniform int channelView;
uniform vec2 detail, mrFactors;
uniform vec3 emissionFactor;
uniform float seaLevel;
uniform vec3 sun;
uniform vec3 viewPos;
uniform vec3 towardsEye;
uniform vec4 subjectA, subjectB;
uniform vec4 lanternGlass;
uniform vec4 colDiffuse;
uniform vec4 coverage, baseFactor;
uniform float night, opacityScale;
#ifndef TUREAL_STATIC_CAPTURE
#include "local.glsl"
#endif
#include "irradiance.glsl"
#ifndef TUREAL_STATIC_CAPTURE
#include "sun.glsl"
#include "clouds.glsl"
vec3 visibility(float lambert) {
    vec3 p = lightCoord.xyz/lightCoord.w * 0.5 + 0.5;
    if(sunDisk.x>0. && gl_FragCoord.x>=sunDisk.y) return diskLight(p);
    if (any(lessThan(p.xy,vec2(0))) || any(greaterThan(p.xy,vec2(1)))) return vec3(1.);
    float resolution=float(textureSize(shadowMap,0).x);
    float texelScale=2048./resolution;
    vec3 total=vec3(0.);
    for (int x=-1;x<=1;x++) for (int y=-1;y<=1;y++) {
        vec3 rgb=bandDepth(texture(shadowMap,p.xy+vec2(x,y)/resolution));
        total+=step(p.z-.00008*texelScale-.00028*texelScale*(1.-lambert),rgb);
    }
    return total/9.;
}
#endif
vec3 linearRGB(vec3 c) {
    return mix(pow((c+.055)/1.055,vec3(2.4)),c/12.92,lessThanEqual(c,vec3(.04045)));
}
vec3 displayRGB(vec3 c) {
    return mix(1.055*pow(max(c,vec3(0.)),vec3(1./2.4))-.055,c*12.92,lessThanEqual(c,vec3(.0031308)));
}
// Object-space projections follow placement and animation. Weight the
// three tangent planes by their alignment with the unperturbed normal.
vec3 weights() {
    vec3 face=(mapFlags & 1024)!=0 ? normalize(cross(dFdx(localPoint),dFdy(localPoint))) : localNormal;
    vec3 w=pow(abs(face),vec3(6.));
    return w/max(1.e-7,w.x+w.y+w.z);
}
vec4 sampleMap(sampler2D tex,vec2 uv) {
    if ((mapFlags & 512)==0) return texture(tex,uv);
    vec3 p=localPoint*detail.x, w=weights();
    return texture(tex,p.zy)*w.x + texture(tex,p.xz)*w.y + texture(tex,p.xy)*w.z;
}
vec3 mappedNormal(vec3 n,vec2 uv) {
    vec3 local=texture(texture2,uv).xyz*2.-1.;
    if((mapFlags & 4096)!=0) local.z=sqrt(max(0.,1.-dot(local.xy,local.xy)));
    local.xy*=coverage.z;
    if(dot(local,local)<1.e-12) return n;
    if((mapFlags & 64)!=0 && (mapFlags & 512)==0) {
        vec3 tangent=worldTangent.xyz-n*dot(n,worldTangent.xyz);
        if(dot(tangent,tangent)>1e-12) {
            tangent=normalize(tangent);
            vec3 bitangent=cross(n,tangent)*worldTangent.w;
            return normalize(mat3(tangent,bitangent,n)*local);
        }
    }
    vec3 a=dFdx(world), b=dFdy(world);
    vec2 u=dFdx(uv), v=dFdy(uv);
    // Solve for dp/du and dp/dv. Mirror UVs can reverse handedness.
    float det=u.x*v.y-u.y*v.x;
    if(abs(det)<1e-12) return n;
    vec3 t=(a*v.y-b*u.y)/det;
    vec3 s=(b*u.x-a*v.x)/det;
    t-=n*dot(t,n);
    if(dot(t,t)<1e-12) return n;
    t=normalize(t);
    vec3 bitangent=cross(n,t);
    // Image V grows down. OpenGL normal-map green points up, along -dp/dv.
    // Authored tangents above already encode this choice in their sign.
    if(dot(bitangent,s)>0.) bitangent=-bitangent;
    return normalize(mat3(t,bitangent,n)*local);
}
// Intersect the orthographic sightline with a vertical capsule. Only
// foreground fragments can fade. Their sun shadows remain in the scene.
float obstruction(vec4 actor) {
    if(actor.w<=0. || world.y<=actor.y+.015) return 0.;
    vec3 delta=(world-actor.xyz)/actor.w;
    float y=clamp((delta.y-dot(delta,towardsEye)*towardsEye.y)/max(.001,1.-towardsEye.y*towardsEye.y),.18,.81);
    delta.y-=y;
    float z=dot(delta,towardsEye);
    float r=length(delta-towardsEye*z);
    return smoothstep(.24,.43,z)*(1.-smoothstep(.39,.66,r));
}
void main() {
    // The virtual camera below the sea must not see submerged geometry.
#ifndef TUREAL_SOLID_CAMERA
    if(captureSide==0. && towardsEye.y<0. && world.y<=seaLevel) discard;
#endif
    vec2 uv=fragTexCoord*detail.x;
#ifdef TUREAL_VERTEX_COLOR
    vec4 texel=vec4(1.);
#else
    vec4 texel=sampleMap(texture0,uv);
#endif
    bool gltf=(mapFlags & 128)!=0;
    vec4 albedo=fragColor*(gltf ? baseFactor : colDiffuse);
    // glTF factors are linear. The game's hand-picked palette is sRGB.
    if((mapFlags & 128)==0) albedo.rgb=linearRGB(albedo.rgb);
    vec4 painted=vec4(linearRGB(texel.rgb),texel.a);
    if ((mapFlags & 257)==257) albedo=mix(albedo,painted,detail.y);
    else albedo*=mix(vec4(1.),painted,detail.y);
#ifndef TUREAL_SOLID_CAMERA
    if(coverage.x==1. && albedo.a<coverage.y) discard;
    if(captureSide==0. && (mapFlags & 2048)==0 && subjectA.w>0. && towardsEye.y>0.) {
        float fade=max(obstruction(subjectA),obstruction(subjectB));
        float threshold=fract(52.9829189*fract(dot(gl_FragCoord.xy,vec2(.06711056,.00583715))));
        if(fade>threshold) discard;
    }
#endif
    float opacity=coverage.x>=2. ? albedo.a*opacityScale : 1.;
    // A culled primitive only has front faces. Some virtual GL drivers
    // report back faces even for surviving triangles on an offscreen FBO.
    bool backFace=turealDoubleSided && !gl_FrontFacing;
    vec3 face=normalize(cross(dFdx(world),dFdy(world)));
    vec3 n=(mapFlags & 1024)==0 && dot(normal,normal)>1.e-10 ? normalize(normal) : (backFace ? -face : face);
#ifdef TUREAL_VERTEX_COLOR
    float metal=0.,ao=1.;
    vec3 emissive=vec3(0.);
#else
    if((mapFlags & 4)!=0) {
        vec3 perturbed;
        if ((mapFlags & 512)!=0) {
            vec3 p=localPoint*detail.x, w=weights();
            perturbed=mappedNormal(n,p.zy)*w.x + mappedNormal(n,p.xz)*w.y + mappedNormal(n,p.xy)*w.z;
        } else perturbed=mappedNormal(n,uv);
        n=normalize(mix(n,perturbed,detail.y));
    }
    if(backFace && captureSide==0.) n=-n;
    // The device binds white for absent maps so glTF factors still apply.
    float rough=gltf || (mapFlags & 8)!=0 ? mix(.85,mrFactors.y*sampleMap(texture3,uv).r,detail.y) : .85;
    float metal=gltf || (mapFlags & 2)!=0 ? mrFactors.x*sampleMap(texture1,uv).r*detail.y : 0.;
    float ao=(mapFlags & 16)!=0 ? mix(1.,sampleMap(texture4,uv).r,detail.y*coverage.w) : 1.;
    vec3 emissive=vec3(0.);
    if(gltf || (mapFlags & 32)!=0) emissive=linearRGB(sampleMap(texture5,uv).rgb)*emissionFactor*detail.y;
#endif
    if((mapFlags & 8192)!=0) {
        int tag=int(fragColor.a*255.+.5);
        if(tag==254) emissive+=vec3(3.8,1.42,.26)*night;
        if(tag==253) emissive+=vec3(.028,1.55,1.66)*(.53+night);
        if(tag==250) emissive+=vec3(3.8,1.64,.34);
        if(tag==249) emissive+=4.2*linearRGB(fragColor.rgb);
    }
    vec3 diffuse=albedo.rgb*(1.-metal)*ao;
#ifndef TUREAL_STATIC_CAPTURE
    if(captureSide!=0.)
#endif
    {
        storeSurface(diffuse,n,emissive);
        if((mapFlags & 8192)!=0) {
            int tag=int(fragColor.a*255.+.5);
            if(tag==254) voxelEmission=vec4(3.8,1.42,.26,0.);
            if(tag==253) voxelEmission=vec4(.028,1.55,1.66,.53);
        }
        return;
    }
#ifndef TUREAL_STATIC_CAPTURE
    if(channelView!=0) {
        vec3 preview=displayRGB(albedo.rgb);
        if(channelView==2) preview=vec3(metal);
        if(channelView==3) preview=n*.5+.5;
        if(channelView==4) preview=vec3(rough);
        if(channelView==5) preview=vec3(ao);
        if(channelView==6) preview=displayRGB(emissive);
        if(channelView>=16) preview=lampView(channelView,world,n,albedo.rgb,false);
        if(channelView==8) preview=vec3(visibility(max(0.,dot(n,normalize(sun)))));
        if(channelView==9) preview=vec3(cloudLight(world,sun));
        if(channelView==7) preview=vec3(fract(uv),mod(floor(uv.x*8.)+floor(uv.y*8.),2.)*.5);
        finalColor=vec4(preview,opacity);
        return;
    }
    vec3 l=normalize(sun), v=normalize(viewPos-world), h=normalize(l+v);
    float nl=max(0.,dot(n,l)), nv=max(.001,dot(n,v)), nh=max(0.,dot(n,h));
    vec3 light=visibility(nl)*nl*cloudLight(world,sun);
    // GGX direct specular and Schlick Fresnel with hemispherical fill.
    rough=max(.08,rough);
    float a2=pow(rough,4.);
    float d=a2/(3.141593*pow(nh*nh*(a2-1.)+1.,2.));
    float k=(rough+1.)*(rough+1.)*.125;
    float g=1./(4.*mix(nv,1.,k)*mix(nl,1.,k));
    vec3 f0=mix(vec3(.04),albedo.rgb,metal);
    vec3 f=f0+(1.-f0)*pow(1.-max(0.,dot(h,v)),5.);
    vec3 sky=mix(vec3(.32,.41,.53),vec3(.65,.76,.87),.5+.5*n.y);
    float dusk=clamp((.8-sun.y)*2.,0.,1.);
    sky*=mix(vec3(1.),vec3(.81,.76,.93),dusk);
    vec3 r=reflect(-v,n);
    float horizon=smoothstep(-.04-rough,.04+rough,r.y);
    vec3 reflected=mix(vec3(.14,.10,.08),sky*1.6,horizon);
    reflected+=vec3(1.3,1.2,1.)*pow(max(0.,dot(r,l)),mix(128.,3.,rough))*(1.-rough);
    if(metal>0.) reflected=roomReflection(world,r,rough,reflected);
    vec3 color=ao*(albedo.rgb*sky*sky*(1.-metal)+reflected*f0*metal);
    color+=light*mix(vec3(1.38,1.09,.72),vec3(1.6,.63,.26),dusk)*(albedo.rgb*(1.-metal)+d*g*f);
    color+=vec3(.03,.055,.075)*pow(1.-nv,4.);
    vec3 moon=vec3(.18,.34,.66)*(.18+.62*nl)*albedo.rgb;
    moon+=vec3(.018,.047,.092)*(.1+pow(1.-nv,3.));
    color=mix(color,moon,night);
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
        float z=max(0.,dot(n,lamp));
        if(cone*z<=0.) continue;
        float falloff=(1.-x*x)*(1.-x*x)/(.24+d2);
        float energy=cone*z*falloff*max(power.r,max(power.g,power.b));
        vec3 filtered=cone*surfaceLight(lampId,-delta,source.w,n,z,energy);
        if(!any(greaterThan(filtered,vec3(0.)))) continue;
        vec3 halfWay=normalize(v+lamp);
        float nhLocal=max(dot(n,halfWay),0.);
        float distribution=a2/(3.141593*pow(nhLocal*nhLocal*(a2-1.)+1.,2.));
        float geometry=1./(4.*mix(nv,1.,k)*mix(z,1.,k));
        vec3 fresnel=f0+(1.-f0)*pow(1.-max(0.,dot(halfWay,v)),5.);
        color+=filtered*falloff*power.rgb*z*(albedo.rgb*(1.-metal)+distribution*geometry*fresnel);
    }
    color+=emissive;
    color+=diffuse*irradiance(world,n);
    if((mapFlags & 2048)!=0 && lanternGlass.w>0.) {
        vec3 offset=world-lanternGlass.xyz;
        float r=length(offset.xz);
        float glass=(1.-smoothstep(.047,.053,abs(offset.y)))*(1.-smoothstep(.058,.066,r));
        color+=lanternGlass.w*glass*vec3(3.,1.45,.34)*albedo.rgb;
    }
    color=mix(vec3(.06,.28,.32),displayRGB(color),smoothstep(-.28,.13,world.y-seaLevel));
    if(coverage.x==2.) {
        if(peelMode!=0) {
            glassLayer(world,viewPos,n,color,opacity,finalColor,voxelNormal);
            return;
        }
        color=layerAir(color,length(viewPos-world));
    }
    finalColor=vec4(color,opacity);
#endif
}
