#version 330
in vec2 fragTexCoord;
uniform sampler2D texture0, cameraDepth, glow, shadowMap;
uniform vec4 settings;
// A positive span denotes an orthographic, display-referred color pass.
uniform vec2 chart;
uniform vec3 sun, viewPos;
uniform mat4 invVP, lightVP;
out vec4 finalColor;
float hash(vec2 p) { return fract(52.982*fract(dot(p,vec2(.06711056,.00583715)))); }
vec3 film(vec3 x) {
    x=max(x,vec3(0.));
    return clamp((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14),0.,1.);
}
float luminance(vec3 c) { return dot(c,vec3(.2126,.7152,.0722)); }
// Filter along high-contrast edges, retaining the original when the
// longer filter would cross a silhouette.
vec3 edge(vec2 uv) {
    vec2 t=1./vec2(textureSize(texture0,0));
    vec3 c=texture(texture0,uv).rgb;
    float a=luminance(texture(texture0,uv-t).rgb);
    float b=luminance(texture(texture0,uv+t*vec2(1,-1)).rgb);
    float d=luminance(texture(texture0,uv+t*vec2(-1,1)).rgb);
    float e=luminance(texture(texture0,uv+t).rgb);
    float lo=min(min(a,b),min(d,e)), hi=max(max(a,b),max(d,e));
    if(hi-lo<max(.012,.16*hi)) return c;
    vec2 dir=vec2(d+e-a-b,a+d-b-e);
    dir=t*clamp(dir/(min(abs(dir.x),abs(dir.y))+.035*(a+b+d+e)+.005),vec2(-5),vec2(5));
    vec3 x=.5*(texture(texture0,uv-dir/6.).rgb+texture(texture0,uv+dir/6.).rgb);
    vec3 y=.5*x+.25*(texture(texture0,uv-dir*.5).rgb+texture(texture0,uv+dir*.5).rgb);
    float l=luminance(y);
    return mix(c,(l<lo || l>hi) ? x:y,.82);
}
// Reconstruct the visible endpoint, march towards it in light space and
// integrate sunlit haze only up to the nearest opaque surface.
vec3 scatter(vec2 uv,float jitter) {
    float depth=texture(cameraDepth,uv).r;
    vec4 p=invVP*vec4(vec3(uv,depth)*2.-1.,1.);
    vec3 ray=p.xyz/p.w-viewPos;
    float len=min(length(ray),45.);
    ray=normalize(ray);
    vec3 a=(lightVP*vec4(viewPos,1.)).xyz*.5+.5;
    vec3 delta=(lightVP*vec4(ray*len,0.)).xyz*.5;
    vec3 sum=vec3(0.);
    for(int i=0;i<24;i++) {
        float f=(float(i)+jitter)/24.;
        vec3 pos=a+delta*f;
        vec4 z=texture(shadowMap,pos.xy);
        vec3 vis=step(pos.z-.0003,z.a<.5 ? z.rgb : vec3(z.x+z.y/255.));
        float h=viewPos.y+ray.y*f*len;
        sum+=vis*exp(-.095*max(0.,h)-.03*f*len);
    }
    float phase=pow(max(0.,dot(ray,normalize(sun))),5.);
    return mix(vec3(1.,.73,.41),vec3(.26,.38,.68),settings.w)
          *sum*(len/24.)*(.0016+.019*phase)*(1.-.64*settings.w);
}
// Orthographic view-space distances in units of one pixel. Resolve the
// tangent using the shallower depth slope on each axis so silhouettes
// do not project a dark halo onto distant objects.
float contact(vec2 uv,float seed) {
    vec2 size=vec2(textureSize(cameraDepth,0));
    float pixels=size.y/chart.x;
    float zScale=2.*length(invVP[2].xyz)*pixels;
    float z=texture(cameraDepth,uv).r;
    if(z>=1.) return 1.;
    vec2 t=1./size;
    float left=(texture(cameraDepth,uv-vec2(t.x,0.)).r-z)*zScale;
    float right=(z-texture(cameraDepth,uv+vec2(t.x,0.)).r)*zScale;
    float down=(texture(cameraDepth,uv-vec2(0.,t.y)).r-z)*zScale;
    float up=(z-texture(cameraDepth,uv+vec2(0.,t.y)).r)*zScale;
    vec3 normal=normalize(vec3(abs(left)<abs(right) ? -left:-right,abs(down)<abs(up) ? -down:-up,1.));
    float radius=clamp(.32*pixels,3.,67.);
    float a=6.283185*seed;
    vec2 dir=vec2(cos(a),sin(a));
    float total=0.;
    for(int i=0;i<16;i++) {
        float r=(float(i)+.5)/16.;
        vec2 delta=round(dir*(1.22+radius*r*r));
        float h=texture(cameraDepth,uv+delta*t).r;
        vec3 d=vec3(delta,(z-h)*zScale);
        float len=max(length(d),.001);
        float weight=1.-smoothstep(.19,1.,len/radius);
        total+=weight*max(0.,dot(normal,d)/len-.105);
        dir=mat2(-.737369,.675490,-.675490,-.737369)*dir;
    }
    return max(.5,1.-chart.y*total/16.);
}

void main() {
    vec2 uv=fragTexCoord;
    float jitter=hash(gl_FragCoord.xy);
    vec3 c=edge(uv);
    if(chart.x>0.) {
        // Stock and third-party game materials supply display RGB. Keep
        // their midtones intact, with a soft shoulder for bright lanterns.
        c=max(c,vec3(0.));
        if(chart.y>0.) c*=contact(uv,jitter);
        if(settings.y>.5) c+=texture(glow,uv).rgb*mix(.14,.29,settings.w);
        c*=settings.x*(1.-.28*dot(uv-.5,uv-.5));
        vec3 peak=max(c-.82,vec3(0.));
        c=min(c,vec3(.82))+.18*(1.-exp(-peak/.18));
        finalColor=vec4(c+(jitter-.5)/255.,1.);
        return;
    }
    if(settings.z>.5) c+=scatter(uv,jitter);
    if(settings.y>.5) c+=texture(glow,uv).rgb*.23;
    vec2 off=uv-.5;
    c*=settings.x*(1.-.72*dot(off,off));
    c=pow(film(c),vec3(.454545));
    finalColor=vec4(c+(jitter-.5)/255.,1.);
}
