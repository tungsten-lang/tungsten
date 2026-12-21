#version 330
// One fragment per transverse sub-ray. Each channel stores the
// absorbed fraction along one axis, before averaging the 16 rays.
flat in vec4 vertex[9];
uniform sampler2D texture0;
uniform int mapFlags;
uniform float opacityScale;
uniform vec4 layer; // cutoff (-1 for opaque), base alpha, tiling, strength
uniform vec3 logFilter;
layout(location=0) out vec4 finalColor;
layout(location=1) out vec4 green;
layout(location=2) out vec4 blue;

float absorption(float alpha) {
    return opacityScale<0. ? step(layer.x,alpha) : clamp(alpha*opacityScale,0.,1.);
}
float material(vec3 bary) {
    if(layer.x<0.) return 1.;
    float base=layer.y*dot(bary,vec3(vertex[0].w,vertex[3].w,vertex[6].w));
    if((mapFlags&1)==0) return absorption(base);
    vec4 p=vertex[1]*bary.x+vertex[4]*bary.y+vertex[7]*bary.z;
    vec4 n=vertex[2]*bary.x+vertex[5]*bary.y+vertex[8]*bary.z;
    float alpha;
    // Sample the finest resident mip. Adjacent pixels in the atlas
    // are not necessarily neighbors in UV space.
    if((mapFlags&512)!=0) {
        vec3 q=p.xyz*layer.z,w=pow(abs(n.xyz),vec3(6.));
        w/=max(1.e-7,w.x+w.y+w.z);
        alpha=textureLod(texture0,q.zy,0.).a*w.x+textureLod(texture0,q.xz,0.).a*w.y+
              textureLod(texture0,q.xy,0.).a*w.z;
    } else alpha=textureLod(texture0,vec2(p.w,n.w)*layer.z,0.).a;
    float opacity=(mapFlags&256)!=0 ? mix(base,alpha,layer.w) : mix(1.,alpha,layer.w)*base;
    return absorption(opacity);
}
// A shared edge belongs to just one face of a translucent sheet.
// Orient the top-left rule consistently for either winding.
bool owns(vec2 edge,float det) {
    edge*=sign(det);
    return edge.y>0. || (edge.y==0. && edge.x<0.);
}
float hit(vec3 a,vec3 e,vec3 f,vec3 c,vec2 sampleAt) {
    float det=e.y*f.z-e.z*f.y;
    if(abs(det)<1.e-10) return 0.;
    vec2 v=c.yz+sampleAt-a.yz;
    float s=(v.x*f.z-v.y*f.y)/det,t=(v.y*e.y-v.x*e.z)/det;
    if(s<-.00001 || t<-.00001 || s+t>1.00001) return 0.;
    if(opacityScale>=0. && ((s<=.00001 && !owns(-f.yz,det)) ||
       (t<=.00001 && !owns(e.yz,det)) || (s+t>=.99999 && !owns(f.yz-e.yz,det)))) return 0.;
    float h=a.x+e.x*s+f.x*t;
    if(h<c.x+.5 || h>=c.x+1.5) return 0.;
    return material(vec3(1.-s-t,s,t));
}
void main() {
    ivec2 pixel=ivec2(gl_FragCoord.xy)>>2;
    vec3 c=vec3(pixel.x&63,(pixel.x>>6)+8*(pixel.y>>6),pixel.y&63);
    vec2 sub=fract(gl_FragCoord.xy*.25);
    vec3 a=vertex[0].xyz,e=vertex[3].xyz-a,f=vertex[6].xyz-a;
    vec3 a3=vec3(c.x<63. ? hit(a,e,f,c,sub) : 0.,
                    c.y<31. ? hit(a.yzx,e.yzx,f.yzx,c.yzx,sub) : 0.,
                    c.z<63. ? hit(a.zxy,e.zxy,f.zxy,c.zxy,sub) : 0.);
    finalColor=vec4(a3,0.);
    if(any(lessThan(logFilter,vec3(0.)))) {
        finalColor.rgb=1.-(1.-a3)*exp(logFilter.r*a3);
        green=vec4(1.-(1.-a3)*exp(logFilter.g*a3),0.);
        blue=vec4(1.-(1.-a3)*exp(logFilter.b*a3),0.);
    } else green=blue=finalColor;
}
