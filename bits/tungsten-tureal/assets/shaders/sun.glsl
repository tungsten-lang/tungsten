// Orthographic percentage-closer soft shadows. The filter grows with
// separation from the average blocker, in the current light projection.
// x = tangent of the apparent half angle, y = optional comparison divider.
uniform vec2 sunDisk;
uniform mat4 lightVP;
const vec2 sunOffsets[16]=vec2[16](
    vec2(0.17678,0.00000), vec2(-0.22577,0.20683),
    vec2(0.03456,-0.39377), vec2(0.28457,0.37117),
    vec2(-0.52222,-0.09237), vec2(0.49470,-0.31468),
    vec2(-0.16547,0.61553), vec2(-0.31556,-0.60759),
    vec2(0.68464,0.25003), vec2(-0.71226,0.29401),
    vec2(0.34335,-0.73373), vec2(0.25373,0.80893),
    vec2(-0.76475,-0.44319), vec2(0.89713,-0.19723),
    vec2(-0.54751,0.77877), vec2(-0.12649,-0.97609)
);

vec3 sunDepthGap(ivec2 cell,vec3 receiver,vec2 slope) {
    vec3 z=bandDepth(texelFetch(shadowMap,cell,0));
    return receiver.z+dot(vec2(cell)+.5-receiver.xy,slope)-z;
}

vec3 sunGap(ivec2 cell,vec3 receiver,vec2 slope,int size) {
    if(any(lessThan(cell,ivec2(0))) || any(greaterThanEqual(cell,ivec2(size)))) return vec3(-1.);
    return sunDepthGap(cell,receiver,slope);
}

// Interpolate comparison results, so an edge never creates a phantom
// depth halfway between a cliff and the ground.
vec3 sunTap(vec2 pixel,vec3 receiver,vec2 slope,int size,float bias) {
    ivec2 cell=ivec2(floor(pixel-.5));
    vec2 t=fract(pixel-.5);
    mat4x3 gap;
    // A single check covers all four texels except at the border.
    // Keep the exact receiver-plane correction for each neighbor.
#ifndef TUREAL_CHECK_EACH_TEXEL
    if(all(greaterThanEqual(cell,ivec2(0))) && all(lessThan(cell,ivec2(size-1)))) {
        gap=mat4x3(sunDepthGap(cell,receiver,slope),
                 sunDepthGap(cell+ivec2(1,0),receiver,slope),
                 sunDepthGap(cell+ivec2(0,1),receiver,slope),
                 sunDepthGap(cell+ivec2(1,1),receiver,slope));
    } else
#endif
    {
        gap=mat4x3(sunGap(cell,receiver,slope,size),
                 sunGap(cell+ivec2(1,0),receiver,slope,size),
                 sunGap(cell+ivec2(0,1),receiver,slope,size),
                 sunGap(cell+ivec2(1,1),receiver,slope,size));
    }
    return mix(mix(step(gap[0],vec3(bias)),step(gap[1],vec3(bias)),t.x),
               mix(step(gap[2],vec3(bias)),step(gap[3],vec3(bias)),t.x),t.y);
}

vec3 diskLight(vec3 p) {
    int size=textureSize(shadowMap,0).x;
    vec3 receiver=vec3(p.xy*float(size),p.z);
    // Use the geometric receiver plane even on normal-mapped surfaces.
    vec3 plane=cross(dFdx(receiver),dFdy(receiver));
    vec2 slope=abs(plane.z)>1.e-10 ? -plane.xy/plane.z : vec2(0.);
    if(any(lessThan(p,vec3(0.))) || any(greaterThan(p,vec3(1.)))) return vec3(1.);
    vec3 u=vec3(lightVP[0].x,lightVP[1].x,lightVP[2].x);
    vec3 w=vec3(lightVP[0].z,lightVP[1].z,lightVP[2].z);
    float scale=float(size)*sunDisk.x*length(u)/max(length(w),1.e-8);
    float limit=clamp(float(size)*.006,3.,16.);
    float bias=1.6/65025.;
    vec3 first=sunGap(ivec2(receiver.xy),receiver,slope,size);
    float center=max(first.x,max(first.y,first.z));
    vec3 covered=first;
    float blockers=center>bias ? 1. : 0.;
    float sum=blockers*center;
    for(int i=0;i<16;i++) {
        ivec2 cell=ivec2(floor(receiver.xy+sunOffsets[i]*limit));
        vec3 sampleGap=sunGap(cell,receiver,slope,size);
        covered=min(covered,sampleGap);
        float gap=max(sampleGap.r,max(sampleGap.g,sampleGap.b));
        if(gap>bias) { sum+=gap; blockers+=1.; }
    }
    if(blockers==0.) return vec3(1.);
    if(all(greaterThan(covered,vec3(bias)))) return vec3(0.);
    float radius=clamp(scale*sum/blockers,.85,limit);
    vec3 total=vec3(0.);
    for(int i=0;i<16;i++)
        total+=sunTap(receiver.xy+sunOffsets[i]*radius,receiver,slope,size,bias);
    return total/16.;
}
