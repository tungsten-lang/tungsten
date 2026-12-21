// Rest-space motion shared by the editor preview and placed instances.
// The cloth starts at x=.02. Keep every mast vertex fixed.
void deform(inout vec3 p, inout vec3 n, inout vec3 tangent, vec2 uv,
            vec4 color, mat4 model, float t, vec4 params) {
    if (p.z!=0. || p.y<.94 || p.y>1.35) return;
    float x=max(0.,p.x-.02);
    float wave=5.*t+dot(model[3].xz,vec2(2.2,1.3))-13.*x+2.*p.y;
    float z=.18*sin(wave);
    float slope=x*.18*cos(wave);
    float lift=.042*sin(.64*wave);
    float roll=x*.02688*cos(.64*wave);
    vec3 dx=vec3(1.,lift-13.*roll,z-13.*slope);
    vec3 dy=vec3(0.,1.+2.*roll,2.*slope);
    p.yz+=x*vec2(lift,z);
    n=sign(n.z)*normalize(cross(dx,dy));
    tangent=normalize(dx);
}
