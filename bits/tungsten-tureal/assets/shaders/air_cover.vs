#version 330
// One instance per triangle. An indexed mesh reuses its existing index
// buffer as an instanced attribute. Posed vertices stay in three maps.
layout(location=0) in uvec3 corners;
uniform int indexed,vertexCount;
uniform sampler2D positions,points,normals;
uniform vec4 airRegion;
ivec2 pixelOf(int i) { return ivec2(i&255,i>>8); }
flat out vec4 vertex[9];
void main() {
    gl_Position=vec4(2.,2.,0.,1.);
    ivec3 index=indexed!=0 ? ivec3(corners) : 3*gl_InstanceID+ivec3(0,1,2);
    index+=vertexCount*(gl_VertexID/24);
    vec4 v0=texelFetch(positions,pixelOf(index.x),0);
    vec4 v1=texelFetch(positions,pixelOf(index.y),0);
    vec4 v2=texelFetch(positions,pixelOf(index.z),0);
    vec3 a=(v0.xyz-airRegion.xyz)/airRegion.w;
    vec3 b=(v1.xyz-airRegion.xyz)/airRegion.w;
    vec3 c=(v2.xyz-airRegion.xyz)/airRegion.w;
    vec3 lo=max(vec3(0.),floor(min(a,min(b,c))-.50001));
    vec3 hi=min(vec3(63.,31.,63.),floor(max(a,max(b,c))+.00001));
    if(any(greaterThan(lo,hi))) return;
    // Tight strips for small faces. Larger triangles emit one rectangle
    // per row of eight slices, with exact intersection in the fragment.
    int part=(gl_VertexID/6)%4,first=int(lo.y),last=int(hi.y);
    int y=last-first<4 ? first+part : max(first,((first>>3)+part)*8);
    if(y>last) return;
    int end=last-first<4 ? y : min(last,y|7);
    vec2 org=vec2(0.,64.*float(y>>3));
    vec2 low=org+vec2(64.*float(y&7),0.)+lo.xz;
    vec2 high=org+vec2(64.*float(end&7),0.)+hi.xz+1.;
    int k=gl_VertexID%6;
    vec2 pixel=vec2(k==1 || k==2 || k==3 ? high.x : low.x,k>=2 && k<=4 ? high.y : low.y);
    vertex[0]=vec4(a,v0.w);
    vertex[3]=vec4(b,v1.w);
    vertex[6]=vec4(c,v2.w);
    for(int i=0;i<3;i++) {
        vertex[3*i+1]=texelFetch(points,pixelOf(index[i]),0);
        vertex[3*i+2]=texelFetch(normals,pixelOf(index[i]),0);
    }
    gl_Position=vec4(pixel/vec2(256.,128.)-1.,0.,1.);
}
