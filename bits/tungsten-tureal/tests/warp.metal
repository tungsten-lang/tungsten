// One mesh can act as a moving door or as a focusing sheet. Exercise
// positions, normals, UVs and vertex color without changing topology.
void deform(thread Vertex &v,uint index,float time,float4 control) {
    float3 p=v.p;
    v.n=normalize(float3(p.xy*control.y,1.f));
    p.x+=control.x+time*control.z;
    v.p=p;
    v.uv=float2(v.uv)+float2(control.w,0);
    if(control.w>0.f) v.color.rgb=uchar3(255,80+index%20,0);
}
