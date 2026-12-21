// The pass works in local coordinates, before the astrolabe pivot.
void deform(thread Vertex &v,uint index,float time,float4 controls) {
    float3 p=v.p;
    float phase=5.f*atan2(p.y,p.x)+time*1.9f+.65f*p.z;
    float pulse=controls.x*cos(phase);
    p.xy*=1.f+.061f*pulse;
    p.z+=.37f*controls.x*sin(phase);
    v.p=p;
    v.color.a=uchar(float(v.color.a)*(1.f+.44f*pulse));
}
