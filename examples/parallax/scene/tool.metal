// Object-space SDF of a milled W. The tool has a bevel, a narrow lip
// on its front face and a round stem welded behind its middle stroke.
float leg(float2 p, float2 a, float2 b){
    float2 v=b-a;
    return length(p-a-v*saturate(dot(v,p-a)/dot(v,v)));
}
float glyph(float2 p) {
    p.x=abs(p.x);
    float2 base=float2(.464,-.606);
    float d=min(leg(p,float2(.922,.722),base),leg(p,float2(0,.398),base));
    return max(d-.161,p.y-.650);
}
float bevel(float a,float b,float r) {
    float2 u=float2(a,b)+r;
    return min(0.,max(u.x,u.y))+length(max(u,0.))-r;
}
float iron(float3 p) {
    float body=bevel(glyph(p.xy),abs(p.z)-.178,.037);
    float stem=max(length(p.xz+float2(0,.228))-.075,.23-p.y);
    float collar=bevel(length(p.xz+float2(0,.21))-.13,abs(p.y-.488)-.20,.021);
    return min(body,min(stem,collar));
}
float3 toolNormal(float3 p) {
    float2 h=float2(.0012,0);
    return normalize(float3(iron(p+h.xyy)-iron(p-h.xyy),iron(p+h.yxy)-iron(p-h.yxy),iron(p+h.yyx)-iron(p-h.yyx)));
}
float3 dieSpace(float3 p,float yaw,float roll){
    p.xz=turn(p.xz,yaw); p.xy=turn(p.xy,roll);
    return p;
}
