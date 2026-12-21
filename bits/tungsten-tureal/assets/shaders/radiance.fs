#version 330
#include "local.glsl"
uniform sampler2D texture0, geometry, emission, shadowMap;
#include "field.glsl"
#include "clouds.glsl"
uniform int reuseField;
uniform mat4 lightVP;
uniform vec3 sun, sunlight;
uniform float lampGain, night;
out vec4 finalColor;

void main() {
    ivec2 t=ivec2(gl_FragCoord.xy);
    vec4 diffuse=texelFetch(texture0,t,0);
    if(diffuse.a<.5) { finalColor=vec4(0.); return; }
    vec4 shape=texelFetch(geometry,t,0);
    vec3 n=normalize(shape.xyz);
    // Undo the shear applied when drawing this slice. Height is measured
    // from its midpoint. The sign identifies which projection won depth.
    float h=1.5-abs(shape.w);
    vec3 voxel=vec3(t.x%96,t.x/96+6*(t.y/96),t.y%96);
    vec3 p=volume.xyz+(voxel+.5+h*vec3(-sign(shape.w),1.,-1.))*volume.w;
    vec3 dir=normalize(sun);
    vec3 q=(lightVP*vec4(p+n*(.055*volume.w),1.)).xyz*.5+.5;
    vec3 lit=vec3(1.);
    if(all(greaterThan(q,vec3(0.))) && all(lessThan(q,vec3(1.)))) {
        lit=step(q.z-.0002,bandDepth(textureLod(shadowMap,q.xy,0.)));
    }
    vec3 sum=sunlight*(max(0.,dot(n,dir))*lit)*cloudLight(p,sun);
    ivec2 list=lightList(p.xz);
    for(int i=0;i<lightCount+list.y;i++) {
        vec4 src,axis,power;
        int id=readLamp(i,list.x,src,axis,power);
        vec3 delta=src.xyz-p;
        float d2=max(1.e-5,dot(delta,delta)), x=d2/(src.w*src.w);
        vec3 l=delta*inversesqrt(d2);
        float nl=dot(n,l);
        if(nl<=0. || x>=1.) continue;
        float cone=smoothstep(axis.w,power.w,-dot(l,axis.xyz));
        vec3 sh=localLight(id,-delta,src.w,n,nl);
        sum+=power.rgb*(lampGain*cone*sh*nl*(1.-x*x)*(1.-x*x)/(.24+d2));
    }
    vec4 emit=texelFetch(emission,t,0);
    // Jacobi iteration. The last complete gather is read-only until
    // this pass ends. Rebuild direct + emission, never add it twice.
    if(reuseField!=0) sum+=.92*fieldLight(p,n);
    vec3 c=diffuse.rgb*sum+emit.rgb*(emit.a<0. ? 1. : emit.a+night);
    // Keep tiny emitters from lighting an entire room as one bright voxel.
    finalColor=vec4(c/max(1.,max(c.r,max(c.g,c.b))*.25),1.);
}
