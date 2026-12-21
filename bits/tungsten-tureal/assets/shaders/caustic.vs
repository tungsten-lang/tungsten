#version 330
// One photon per sample of the spot's entrance pupil. The first
// interface carries the material normal, the back face is planar.
uniform sampler2D normals,filterMap,lampDepth;
uniform mat4 beam,inverseBeam;
uniform vec3 source,axis,power;
uniform vec4 cone; // inner cosine, outer cosine, range, receiver distance
out vec3 flux;
void main() {
    int n=textureSize(normals,0).x;
    ivec2 p=ivec2(gl_VertexID%n,gl_VertexID/n);
    vec4 surface=texelFetch(normals,p,0);
    gl_Position=vec4(2.,2.,2.,1.);
    gl_PointSize=4.;
    flux=vec3(0.);
    if(surface.w<=0. || surface.w>=1.) return;
    vec4 dye=texelFetch(filterMap,p,0);
    if(max(dye.r,max(dye.g,dye.b))<=0.) return;
    float depth=texelFetch(lampDepth,p,0).r;
    vec4 world=inverseBeam*vec4((vec2(p)+.5)*2./float(n)-1.,depth*2.-1.,1.);
    vec3 entry=world.xyz/world.w;
    vec3 ray=normalize(entry-source);
    float cosTheta=dot(ray,axis);
    if(cosTheta<=cone.y) return;
    vec3 normal=normalize(surface.xyz);
    if(dot(ray,normal)>0.) normal=-normal;
    vec3 inside=refract(ray,normal,surface.w);
    if(dot(inside,axis)<.01) return;
    vec3 exitPoint=entry+inside*(dye.w/dot(inside,axis));
    vec3 outgoing=refract(inside,-axis,1./surface.w);
    float forward=dot(outgoing,axis);
    float remaining=cone.w-dot(exitPoint-source,axis);
    if(forward<.01 || remaining<=0.) return;
    vec3 hit=exitPoint+outgoing*(remaining/forward);
    float d2=dot(hit-source,hit-source);
    float attenuation=max(0.,1.-d2/(cone.z*cone.z));
    flux=dye.rgb*power*smoothstep(cone.y,cone.x,cosTheta)*
         (cosTheta*cosTheta*cosTheta*attenuation*attenuation/(cone.w*cone.w));
    gl_Position=beam*vec4(hit,1.);
}
