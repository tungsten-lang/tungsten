#version 330
// Flat-shaded miniatures, cut turf, water and a contour wash for unsurveyed ground.
in vec4 fragColor, lightCoord;
in vec3 world, normal;
uniform sampler2D shadowMap;
uniform vec3 sun;
uniform float time;
uniform vec4 framing;
out vec4 finalColor;

float hash(vec2 p) {
    vec3 q = fract(vec3(p.xyx) * vec3(.1031,.1030,.0973));
    q += dot(q, q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float noise(vec2 p) {
    vec2 a=floor(p), t=fract(p);
    t=t*t*(3.-2.*t);
    return mix(mix(hash(a),hash(a+vec2(1,0)),t.x),
               mix(hash(a+vec2(0,1)),hash(a+vec2(1)),t.x),t.y);
}
float shade() {
    // Interpolate visibility from the four closest texels. Correct for
    // receiver slope before comparing against each packed depth.
    vec3 p = lightCoord.xyz/lightCoord.w*.5+.5;
    ivec2 size = textureSize(shadowMap,0);
    vec3 hit = vec3(p.xy*vec2(size)-.5,p.z);
    vec3 plane = cross(dFdx(hit),dFdy(hit));
    vec2 slope = abs(plane.z)>1.e-10 ? -plane.xy/plane.z : vec2(0.);
    if (any(lessThan(p,vec3(0.))) || any(greaterThan(p,vec3(1.)))) return 1.;
    ivec2 base = ivec2(floor(hit.xy));
    vec2 f = fract(hit.xy);
    float v = 0.;
    for (int x=0;x<=1;x++) for (int y=0;y<=1;y++) {
        ivec2 off = ivec2(x,y);
        vec2 delta = vec2(off)-f;
        vec2 weight = 1.-abs(delta);
        ivec2 cell = clamp(base+off,ivec2(0),size-1);
        vec2 packedDepth = texelFetch(shadowMap,cell,0).rg;
        float depth = hit.z+dot(slope,vec2(cell)-hit.xy)-1.6/65025.;
        v += step(depth,packedDepth.x+packedDepth.y/255.)*weight.x*weight.y;
    }
    return v;
}
void main() {
    vec2 p=world.xz;
    vec3 n=normalize(normal);
    float nl=max(dot(n,normalize(sun)),0.);
    float light=shade();
    float cloud=noise(p*.28+vec2(time*.036,0.));
    float grain=hash(floor(p*49.))-.5;
    int tag=int(fragColor.a*255.+.5);
    vec3 c=fragColor.rgb;
    if(tag==251) {
        // Hand-drawn contours on the blank side of the survey.
        float h=noise(p*.43)*4.+noise(p*1.3)*.44;
        float contour=1.-smoothstep(.0,.085,abs(fract(h)-.5));
        c+=.024*grain+.038*contour+.045*(h-2.);
    } else if(tag==252) {
        c*=.86+.21*noise(p*1.9)+.09*noise(p*9.)+.07*grain;
    } else if(tag==253) {
        vec2 uv=p*vec2(3.,16.);
        float current=time*1.3;
        float wave=noise(uv-vec2(current,0.)+noise(p*2.+time*.32));
        c=mix(vec3(.073,.40,.43),vec3(.26,.75,.70),wave);
        c+=vec3(.32,.49,.44)*smoothstep(.81,.92,wave);
        c+=.035*grain;
    }
    vec3 ambient=mix(vec3(.45,.52,.62),vec3(.63,.70,.81),.5+.5*n.y);
    c*=ambient+vec3(.63,.54,.34)*nl*light;
    c*=.94+.10*cloud;
    vec2 screen=(gl_FragCoord.xy-framing.xy)/framing.zw;
    float fade=smoothstep(.25,.83,length(screen));
    c=mix(c,vec3(.078,.177,.187),.38*fade);
    finalColor=vec4(c,1.);
}
