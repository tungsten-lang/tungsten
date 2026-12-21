// Local coordinates in metres. Tension holds the top edge fixed. Broad
// waves travel down the panel and slowly shear the smaller vertical pleats.
vec3 foldSilk(vec2 uv, float phase, float gust) {
    float x=uv.x, y=uv.y, h=y/7.6;
    float hang=smoothstep(0.,1.35,y);
    float wave=1.82*y-2.*phase+.75*x;
    float billow=gust*sin(wave+.44*sin(phase));
    float tilt=gust*sin(.71*phase-.5*y);
    float pleat=5.6*x+.57*sin(1.3*y+.95*x)+.64*billow;
    float ridge=sin(pleat)+.26*sin(2.*pleat+.83);
    float swell=.49*billow+.21*tilt+.13*ridge+.06*sin(10.*x+y+billow);
    float push=.37*gust+.28*tilt+.12*billow;
    return vec3(x+hang*(h*push-.068*x+.034*ridge),
                -y+hang*(.034*ridge+h*(.16+.15*billow+.085*tilt*x)),
                hang*(.28*gust+.15*ridge+h*swell));
}

void deform(inout vec3 p, inout vec3 n, inout vec3 tangent, vec2 uv,
            vec4 color, mat4 model, float t, vec4 params) {
    float phase=t*2.0943951+.41*model[3].x;
    p=foldSilk(uv,phase,params.x);
    vec3 dx=foldSilk(uv+vec2(.004,0.),phase,params.x)-p;
    vec3 dy=foldSilk(uv+vec2(0.,.004),phase,params.x)-p;
    tangent=normalize(dx);
    n=normalize(cross(dy,dx));
}
