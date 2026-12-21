#version 330
// Scene-linear perspective pass. Reconstruct positions in the jittered
// camera that wrote the depth buffer, before reprojection and bloom.
in vec2 fragTexCoord;
uniform sampler2D texture0, cameraDepth, shadowMap, airGrid, indirectAir;
uniform float scatterSplit;
uniform float worldStart;
uniform int scatterOnly;
uniform int useAirGrid;
uniform float airSplit;
uniform vec3 sun, viewPos;
uniform mat4 invVP, lightVP;
uniform vec4 fog;       // extinction at base, base height, scale height, far limit
uniform vec4 contact;   // radius in metres, gain, focal length in pixels, phase
uniform vec2 light;     // night, shadowed sun
out vec4 finalColor;

vec3 positionAt(ivec2 pixel,ivec2 size) {
    pixel=clamp(pixel,ivec2(0),size-1);
    vec2 uv=(vec2(pixel)+.5)/vec2(size);
    float z=texelFetch(cameraDepth,pixel,0).r;
    vec4 p=invVP*vec4(vec3(uv,z)*2.-1.,1.);
    return p.xyz/p.w;
}

// Prefer the shorter tangent on either side of a depth discontinuity.
vec3 tangentAt(ivec2 px,ivec2 stepPx,ivec2 size,vec3 p) {
    vec3 a=p-positionAt(px-stepPx,size);
    vec3 b=positionAt(px+stepPx,size)-p;
    return dot(a,a)<dot(b,b) ? a:b;
}
float visibility(ivec2 px,ivec2 size,vec3 p,float distanceToEye,float seed) {
    float radius=contact.x;
    float footprint=min(80.,radius*contact.z/max(.001,distanceToEye));
    // A tiny disk reuses the same quantized depths and mistakes a remote
    // surface (even the sky enclosure) for a series of near occluders.
    if(footprint<=8. || distanceToEye<.001) return 1.;
    vec3 n=cross(tangentAt(px,ivec2(1,0),size,p),tangentAt(px,ivec2(0,1),size,p));
    n*=inversesqrt(max(1.e-20,dot(n,n)));
    float theta=6.2831853*seed;
    vec2 dir=vec2(cos(theta),sin(theta));
    float total=0.;
    for(int i=0;i<16;i++) {
        float r=(float(i)+.5)/16.;
        ivec2 d=ivec2(round(dir*(1.+footprint*r*r)));
        vec3 v=positionAt(px+d,size)-p;
        float len2=max(1.e-8,dot(v,v));
        float attenuation=max(0.,1.-len2/(radius*radius));
        total+=max(0.,dot(v,n)*inversesqrt(len2)-.12)*attenuation;
        dir=mat2(-.737369,.675490,-.675490,-.737369)*dir;
    }
    return max(.36,1.-contact.y*smoothstep(8.,16.,footprint)*total/16.);
}

// Front-to-back integration with exponential transmittance. Each segment
// scatters only its lost fraction. A cap bounds cost for the sky and keeps
// the solar map from wrapping across the shadow frustum.
vec3 integrate(vec3 color,vec3 ray,float distanceToEye,float jitter) {
    const int steps=32;
    float stepLen=min(distanceToEye,fog.w)/float(steps);
    vec3 delta=ray*stepLen;
    vec3 start=(lightVP*vec4(viewPos,1.)).xyz*.5+.5;
    vec3 slope=(lightVP*vec4(delta,0.)).xyz*.5;
    float transmit=1.;
    vec3 lit=vec3(0.);
    for(int i=0;i<steps;i++) {
        float t=float(i)+jitter;
        float h=max(0.,viewPos.y+delta.y*t-fog.y);
        float density=fog.x*exp(-h/fog.z);
        float next=transmit*exp(-density*stepLen);
        vec3 q=start+slope*t;
        vec3 vis=vec3(1.);
        if(light.y>.5 && all(greaterThanEqual(q,vec3(0.))) && all(lessThanEqual(q,vec3(1.)))) {
            vec4 z=textureLod(shadowMap,q.xy,0.);
            vis=step(q.z-.00045,z.a<.5 ? z.rgb : vec3(z.x+z.y/255.));
        }
        lit+=(transmit-next)*vis;
        transmit=next;
    }
    // Mild forward scattering, cool skylight in the terrain's shadow.
    float mu=clamp(dot(normalize(sun),ray),-1.,1.);
    float phase=.64*pow(1.36-1.2*mu,-1.5);
    vec3 sky=mix(vec3(.056,.131,.26),vec3(.008,.018,.047),light.x);
    vec3 beam=mix(vec3(1.08,.475,.16),vec3(.05,.082,.17),light.x);
    return color*transmit+sky*(1.-transmit)+beam*lit*(.32+.36*phase);
}

// Clamp to texel centers within a slice. No bilinear sample can
// cross to an unrelated layer at the atlas boundary.
vec4 endpoint(int k,vec2 offset) {
    if(k<=0) return vec4(0.);
    int layer=k-1;
    vec2 block=vec2(layer%8,layer/8);
    return textureLod(airGrid,(block+offset)/8.,0.);
}

vec3 indirectEndpoint(int k,vec2 uv) {
    if(k<=0) return vec3(0.);
    vec2 offset=vec2((k-1)%8,(k-1)/8);
    return textureLod(indirectAir,(offset+uv)/vec2(8.,4.),0.).rgb;
}

vec3 compositeAir(vec3 color,float distanceToEye) {
    vec2 border=4./vec2(textureSize(airGrid,0));
    vec2 uv=clamp(fragTexCoord,border,1.-border);
    float z=min(1.,distanceToEye/fog.w)*4096.;
    int k=min(63,int(sqrt(z)));
    float t=(z-float(k*k))/float(2*k+1);
    vec4 air=mix(endpoint(k,uv),endpoint(k+1,uv),t);
    vec3 multiple=vec3(0.);
    if(fragTexCoord.x>=scatterSplit && fragTexCoord.x<worldStart && scatterSplit<1.) {
        vec2 guard=vec2(4.,2.)/vec2(textureSize(indirectAir,0));
        vec2 at=clamp(fragTexCoord,guard,1.-guard);
        int j=k/2;
        float weight=(.25*z-float(j*j))/float(2*j+1);
        multiple=mix(indirectEndpoint(j,at),indirectEndpoint(j+1,at),weight);
    }
    if(scatterOnly!=0) return fragTexCoord.x>=worldStart && worldStart<1. ? air.rgb : multiple;
    return color*(1.-air.a)+air.rgb+multiple;
}

void main() {
    ivec2 px=ivec2(gl_FragCoord.xy), size=textureSize(cameraDepth,0);
    vec3 p=positionAt(px,size), ray=p-viewPos;
    float len=length(ray);
    float seed=fract(52.982*fract(dot(gl_FragCoord.xy,vec2(.06711056,.00583715)))+contact.w*.618034);
    vec3 color=texelFetch(texture0,px,0).rgb;
    if(contact.y>0.) color*=visibility(px,size,p,len,seed);
    if(fog.x>0. && len>.001)
        color=useAirGrid!=0 && fragTexCoord.x>=airSplit ? compositeAir(color,len) : integrate(color,ray/len,len,seed);
    finalColor=vec4(color,1.);
}
