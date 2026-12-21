// The solid grid, normals and ray set determine the first hit. Encode
// its atlas address as an exact integer and keep the attenuation in G.
// -1 reaches the environment, -2 is a probe inside solid geometry.
uniform sampler2D texture0,geometry;
uniform vec3 rays[64];
uniform int extended;

ivec2 address(ivec3 p) {
    return p.xz+96*ivec2(p.y%6,p.y/6);
}
ivec3 probeCell(ivec2 t) {
    return 2*ivec3(t.x%48,t.x/48+6*(t.y/48),t.y%48)+1;
}
vec2 firstHit(ivec3 cell,vec3 dir) {
    ivec3 stepDir=ivec3(sign(dir));
    vec3 delta=1./max(abs(dir),vec3(.00001)), edge=.5*delta;
    float reach=extended!=0 ? 48. : 16.;
    for(int i=0;i<84;i++) {
        float d=min(edge.x,min(edge.y,edge.z));
        if(d>reach) break;
        bvec3 move=lessThanEqual(edge,vec3(d));
        cell+=ivec3(move)*stepDir;
        if(any(lessThan(cell,ivec3(0))) || any(greaterThanEqual(cell,ivec3(96,24,96)))) break;
        ivec2 t=address(cell);
        if(texelFetch(texture0,t,0).a>.5) {
            float facing=-dot(dir,texelFetch(geometry,t,0).xyz);
            return vec2(float(t.y*576+t.x),smoothstep(0.,.3,facing)*(1.-smoothstep(.5625*reach,reach,d)));
        }
        edge+=vec3(move)*delta;
    }
    return vec2(-1.,0.);
}
