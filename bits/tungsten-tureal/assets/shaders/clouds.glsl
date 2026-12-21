// A single moving, periodic density field shared by the visible
// surfaces, the reflection camera and the indirect light injection.
uniform vec4 cloudProjection; // phase XZ, reciprocal span, altitude
uniform vec2 cloudCover;      // coverage, maximum opacity

float cloudNoise(vec2 p) {
    uvec2 cell=uvec2(ivec2(floor(p)));
    uvec4 x=(cell.x+uvec4(0,1,0,1)) & 127u;
    uvec4 y=(cell.y+uvec4(0,0,1,1)) & 127u;
    uvec4 h=x*0x9e3779b9u+y*0x85ebca6bu;
    h=(h^(h>>16u))*0x7feb352du;
    h=(h^(h>>15u))*0x846ca68bu;
    vec4 v=vec4(h>>8u)*(1./16777216.);
    vec2 u=fract(p);
    u=u*u*(3.-2.*u);
    return mix(mix(v.x,v.y,u.x),mix(v.z,v.w,u.x),u.y);
}

float cloudLight(vec3 point,vec3 towardSun) {
    if(cloudCover.y<=0. || cloudCover.x<=0. || towardSun.y<=0. || point.y>=cloudProjection.w)
        return 1.;
    if(cloudCover.x>=1.) return 1.-cloudCover.y;
    vec2 hit=point.xz+(cloudProjection.w-point.y)*towardSun.xz/max(.02,towardSun.y);
    vec2 p=hit*cloudProjection.z-cloudProjection.xy;
    float field=.62*cloudNoise(p)+.26*cloudNoise(2.*p+vec2(14.2,35.7))
               +.12*cloudNoise(4.*p+vec2(51.3,7.9));
    float edge=mix(.91,.09,cloudCover.x);
    return 1.-cloudCover.y*smoothstep(edge-.13,edge+.13,field);
}
