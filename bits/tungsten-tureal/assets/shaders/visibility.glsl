// Line of sight from a biased receiver to one of the eight surrounding
// probe centers. A fixed set of samples can miss a short crossing at a
// corner or a one-cell divider very close to either endpoint.
bool probeBlocked(vec3 start,vec3 target,bool traverse) {
    if(solid(target)) return true;
    if(!traverse)
        return solid(mix(start,target,.25)) || solid(mix(start,target,.5)) ||
               solid(mix(start,target,.75));
    ivec3 cell=ivec3(floor(start)), last=ivec3(floor(target));
    if(all(equal(cell,last))) return false;
    vec3 d=target-start;
    ivec3 stepDir=ivec3(sign(d));
    vec3 delta=1./max(abs(d),vec3(1.e-7));
    vec3 dist=mix(fract(start),1.-fract(start),greaterThan(d,vec3(0.)));
    vec3 edge=mix(dist*delta,vec3(2.),equal(stepDir,ivec3(0)));
    // Each axis spans at most four boundaries for this probe lattice.
    // Cross tied planes together, so a point contact alone does not occlude.
    for(int k=0;k<12;k++) {
        if(solid(vec3(cell)+.5)) return true;
        float t=min(edge.x,min(edge.y,edge.z));
        if(t>=1.) return false;
        bvec3 move=lessThanEqual(edge,vec3(t));
        cell+=ivec3(move)*stepDir;
        if(all(equal(cell,last))) return false;
        edge+=vec3(move)*delta;
    }
    return true;
}
