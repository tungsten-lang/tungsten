#version 330
#include "paths.glsl"
uniform sampler2D paths;
uniform int reusePaths;
uniform vec3 zenith,horizon;
layout(location=0) out vec4 red;
layout(location=1) out vec4 green;
layout(location=2) out vec4 blue;

void main() {
    ivec2 t=ivec2(gl_FragCoord.xy);
    ivec3 cell=probeCell(t);
    red=green=blue=vec4(0.);
    if(texelFetch(texture0,address(cell),0).a>.5) return;
    int count=extended!=0 ? 64 : 32;
    for(int i=0;i<count;i++) {
        vec3 dir=rays[i];
        vec2 hit=reusePaths!=0 ? texelFetch(paths,t+ivec2(288*(i%8),96*(i/8)),0).xy : firstHit(cell,dir);
        int id=int(hit.x);
        vec3 l=vec3(0.);
        if(id>=0) l=texelFetch(texture0,ivec2(id%576,id/576),0).rgb*hit.y;
        else if(id==-1 && extended!=0 && dir.y>0.) l=mix(horizon,zenith,sqrt(dir.y));
        vec4 basis=vec4(1.,2.*dir)/float(count);
        red+=basis*l.r;
        green+=basis*l.g;
        blue+=basis*l.b;
    }
}
