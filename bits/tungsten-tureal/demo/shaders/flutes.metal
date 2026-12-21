// A pressure wave travels across a convex lens. Derive the normal from
// the same height field that the intersection structure sees.
float sag(float2 p,float t,float4 controls) {
    float r=length(p);
    float a=atan2(p.y,p.x+1.e-6f);
    float envelope=smoothstep(.25f,.75f,r)*(1.f-smoothstep(2.43f,2.79f,r));
    float phase=9.f*r+1.25f*cos(7.f*a+t*controls.y)-1.6f*t;
    float convex=.36f*(1.f-r*r/10.5625f);
    return controls.x*(convex+.033f*envelope*cos(phase));
}

void deform(thread Vertex &v,uint index,float time,float4 controls) {
    float2 p=float3(v.p).xy;
    if(controls.z>0.f) {
        if(abs(v.n.z)<.5f) {
            v.n=normalize(float3(p,0));
            return;
        }
        if(v.p.z<0) {
            float curvature=.23f*controls.x;
            v.p=float3(p,-.46f-curvature*(1.f-dot(p,p)/10.5625f));
            v.n=normalize(float3(2.f*curvature*p/10.5625f,-1.f));
            return;
        }
    }
    float2 dx=float2(.002f,0),dy=dx.yx;
    float z=sag(p,time,controls);
    float x=sag(p-dx,time,controls)-sag(p+dx,time,controls);
    float y=sag(p-dy,time,controls)-sag(p+dy,time,controls);
    v.p=float3(p,z);
    v.n=normalize(float3(x,y,.004f));
    if(v.color.a==255) v.color.rgb=uchar3(245,167,65);
}
