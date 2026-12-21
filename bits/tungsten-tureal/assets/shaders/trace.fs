#version 330
#include "paths.glsl"
out vec2 hit;
uniform sampler2D priorPaths;
uniform ivec2 scroll;
uniform ivec4 retained[64];
void main() {
    // Tile by direction so adjacent probe invocations march in parallel.
    ivec2 t=ivec2(gl_FragCoord.xy);
    ivec3 cell=probeCell(t%ivec2(288,96));
    int i=t.x/288+8*(t.y/96);
    if(any(notEqual(scroll,ivec2(0)))) {
        ivec4 r=retained[i];
        ivec2 p=cell.xz/2;
        if(all(greaterThanEqual(p,r.xy)) && all(lessThan(p,r.zw))) {
            // The cached ray cannot reach the incoming terrain. A hit
            // beyond the outgoing boundary becomes an environment miss.
            hit=texelFetch(priorPaths,t+scroll/2,0).rg;
            if(hit.x>=0.) {
                int id=int(hit.x);
                ivec2 local=ivec2(id%96,(id/576)%96)-scroll;
                if(any(lessThan(local,ivec2(0))) || any(greaterThanEqual(local,ivec2(96))))
                    hit=vec2(-1.,0.);
                else hit.x=float(id-scroll.x-scroll.y*576);
            }
            return;
        }
    }
    hit=texelFetch(texture0,address(cell),0).a>.5 ? vec2(-2.,0.) : firstHit(cell,rays[i]);
}
