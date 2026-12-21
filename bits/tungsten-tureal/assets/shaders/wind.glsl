// Use identical local displacements in color, sun and velocity passes.
vec3 bend(vec3 p, vec3 world, float seconds, int tag) {
    if(tag==252) {
        float reach=clamp(fract(world.x-.29)-.03,0.,.5);
        float phase=seconds*4.1-world.x*16.+world.y*3.;
        p.z+=reach*(.15*sin(phase)+.072*cos(phase*1.61));
        p.y+=reach*.061*sin(.72*phase);
    } else if(tag==251) {
        float wind=sin(seconds*1.8+world.x*2.2+world.z*1.3+world.y*1.2);
        p.x+=.018*wind;
        p.z+=.009*sin(world.y*3.+wind+seconds*.72);
    }
    return p;
}
