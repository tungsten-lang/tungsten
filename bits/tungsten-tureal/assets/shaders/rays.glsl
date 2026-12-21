// Available to opaque material shaders. Direction is a unit vector,
// distances are in world metres. Nodes escape to the next sibling.
uniform sampler2D rayTree;
uniform ivec2 rayRange;
struct RayHit {
    float distance;
    vec3 point,normal,barycentric;
    int object,instance,face;
    vec3 color,emission;
    float mirror;
};
vec4 rayRecord(int i) {
    return texelFetch(rayTree,ivec2(i&2047,i>>11),0);
}
bool rayQuery(vec3 origin,vec3 d,float nearT,float farT,bool stopFirst,out RayHit result) {
    vec3 inv=mix(vec3(-1.),vec3(1.),greaterThanEqual(d,vec3(0.)))/max(abs(d),vec3(1.e-20));
    int hit=-1;
    if(rayRange.y<=rayRange.x || textureSize(rayTree,0).x!=2048) return false;
    for(int at=rayRange.x;at<rayRange.y;) {
        vec4 a=rayRecord(at),b=rayRecord(at+1);
        // Both branches must make progress, including on an empty
        // sampler during a material transition.
        if(!(a.w>=float(at+2) && a.w<=float(rayRange.y) && b.w<=4.)) return false;
        vec3 s=(a.xyz-origin)*inv,t=(b.xyz-origin)*inv;
        vec3 lo=min(s,t),hi=max(s,t);
        if(max(nearT,max(lo.x,max(lo.y,lo.z)))>min(farT,min(hi.x,min(hi.y,hi.z)))) {
            at=int(a.w);
            continue;
        }
        at+=2;
        int end=at+3*int(b.w);
        for(;at<end;at+=3) {
            vec3 e=rayRecord(at+1).xyz,f=rayRecord(at+2).xyz;
            vec3 p=cross(d,f),q=origin-rayRecord(at).xyz;
            float det=dot(e,p);
            if(abs(det)<1.e-12) continue;
            float u=dot(q,p)/det;
            if(u<0. || u>1.) continue;
            vec3 k=cross(q,e);
            float v=dot(d,k)/det;
            if(v<0. || u+v>1.) continue;
            float z=dot(f,k)/det;
            if(z<nearT || z>=farT) continue;
            if(stopFirst) return true;
            hit=at;
            farT=z;
            result.barycentric=vec3(1.-u-v,u,v);
        }
    }
    if(hit<0) return false;
    vec4 b=rayRecord(hit+1),c=rayRecord(hit+2);
    result.distance=farT;
    result.point=origin+farT*d;
    vec3 n=normalize(cross(b.xyz,c.xyz));
    result.normal=dot(n,d)>0. ? -n : n;
    result.object=int(rayRecord(hit).w);
    result.instance=int(b.w);
    result.face=int(c.w);
    vec4 material=rayRecord(2*result.object);
    result.color=material.rgb;
    result.mirror=material.a;
    result.emission=rayRecord(2*result.object+1).rgb;
    return true;
}
bool traceClosest(vec3 origin,vec3 direction,float minimum,float limit,out RayHit hit) {
    return rayQuery(origin,direction,minimum,limit,false,hit);
}
bool traceOccluded(vec3 origin,vec3 direction,float minimum,float limit) {
    RayHit ignored;
    return rayQuery(origin,direction,minimum,limit,true,ignored);
}
// Directional illumination with finite shadow segments and iterative
// specular transport. Custom integrators can use the two queries above.
vec3 traceRadiance(vec3 origin,vec3 direction,int bounces,float reach,vec3 sky,vec3 sun,vec3 power) {
    vec3 sum=vec3(0.),weight=vec3(1.);
    RayHit hit;
    for(int i=0;i<bounces;i++) {
        if(!traceClosest(origin,direction,.0005,reach,hit)) break;
        origin=hit.point+hit.normal*.0005;
        float diffuse=max(0.,dot(hit.normal,sun));
        if(diffuse>0. && traceOccluded(origin,sun,.0005,reach)) diffuse=0.;
        sum+=weight*(hit.emission+(1.-hit.mirror)*hit.color*(sky*.14+power*diffuse));
        weight*=hit.mirror*hit.color;
        if(max(weight.r,max(weight.g,weight.b))<.002) return sum;
        direction=reflect(direction,hit.normal);
    }
    return sum+weight*sky;
}
