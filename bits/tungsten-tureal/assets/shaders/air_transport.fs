#version 330
// One camera volume in an 8 x 4 atlas. Source RGB is radiance per
// scattering event, alpha is extinction per metre (-1 for solid).
uniform sampler2D texture0,firstOrder,cameraDepth;
uniform mat4 invVP;
uniform vec3 viewPos;
uniform vec2 tile,halfSpan; // transport dimensions, tangent of half-FOV
uniform float reach,albedo;
uniform int stage; // 0 reduce, 1 propagate, 2 integrate only the increment
out vec4 finalColor;

ivec2 address(ivec3 p) {
    return p.xy+ivec2(p.z&7,p.z>>3)*ivec2(tile);
}

vec4 sourceAt(ivec3 p) {
    return texelFetch(texture0,address(p),0);
}

float thickness(int k) {
    return reach*(2.*float(k)+1.)/1024.;
}

// A symmetric 3 x 3 box uses four bilinear samples at +/- 2/3 pixel.
// Clamp inside the current slice, including odd-sized edge tiles.
vec4 gatherLayer(vec2 uv,int k) {
    vec2 size=vec2(textureSize(texture0,0))/8.;
    vec2 stepUV=(2./3.)/size, edge=.5/size;
    vec2 lo=clamp(uv-stepUV,edge,1.-edge),hi=clamp(uv+stepUV,edge,1.-edge);
    vec2 offset=vec2(k&7,k>>3);
    return .25*(textureLod(texture0,(offset+lo)/8.,0.)+
                textureLod(texture0,(offset+hi)/8.,0.)+
                textureLod(texture0,(offset+vec2(lo.x,hi.y))/8.,0.)+
                textureLod(texture0,(offset+vec2(hi.x,lo.y))/8.,0.));
}

vec4 reduceLayer(ivec3 p,vec2 uv) {
    float depth=textureLod(cameraDepth,uv,0.).r;
    vec4 surface=invVP*vec4(vec3(uv,depth)*2.-1.,1.);
    float stop=length(surface.xyz/surface.w-viewPos);
    if(reach*float(p.z*p.z)/1024.>=stop) return vec4(0.,0.,0.,-1.);
    vec4 a=gatherLayer(uv,2*p.z), b=gatherLayer(uv,2*p.z+1);
    vec4 cell=a+(1.-a.a)*b;
    float sigma=-log(max(1.-cell.a,1.e-6))/thickness(p.z);
    return vec4(cell.rgb/max(1.e-7,cell.a),sigma);
}

// Sweep the two radial paths and four transverse paths. Rotate the
// transverse quadrature between shells to prevent horizontal and
// vertical shafts around small lamps. Keep it fixed over time.
vec3 radial(ivec3 p,int stepZ,float transmit) {
    vec3 sum=vec3(0.);
    for(p.z+=stepZ;p.z>=0 && p.z<32;p.z+=stepZ) {
        vec4 s=sourceAt(p);
        if(s.a<0. || transmit<.0001) break;
        float next=transmit*exp(-s.a*thickness(p.z));
        sum+=(transmit-next)*s.rgb;
        transmit=next;
    }
    return sum;
}

vec3 transverse(ivec3 p,vec2 dir,float ds,float transmit) {
    vec2 pos=vec2(p.xy)+.5;
    vec2 base=vec2(p.z&7,p.z>>3)*tile;
    vec2 scale=1./(tile*vec2(8.,4.));
    vec3 sum=vec3(0.);
    for(int i=0;i<96;i++) {
        pos+=dir;
        if(any(lessThan(pos,vec2(.5))) || any(greaterThan(pos,tile-.5))) break;
        vec4 s=textureLod(texture0,(base+pos)*scale,0.);
        if(s.a<0. || transmit<.0001) break;
        float next=transmit*exp(-s.a*ds);
        sum+=(transmit-next)*s.rgb;
        transmit=next;
    }
    return sum;
}

vec3 incident(ivec3 p,vec2 uv,vec4 s) {
    // Convert a one-cell interval to an arc length at this range using
    // the differential of the normalized camera ray. Start each path
    // at the receiver's center, accounting for its own half interval.
    float angle=(float(p.z)+.5)*.97080552;
    vec2 dir=vec2(cos(angle),sin(angle));
    vec2 slope=(uv*2.-1.)*halfSpan;
    float inv=1./(1.+dot(slope,slope));
    float r=reach*(float(p.z*p.z+p.z)+.5)/1024.;
    float halfZ=exp(-.5*s.a*thickness(p.z));
    vec3 sum=2.*(1.-halfZ)*s.rgb+radial(p,-1,halfZ)+radial(p,1,halfZ);
    for(int j=0;j<2;j++) {
        vec2 d=2.*halfSpan*dir/tile;
        float h=dot(d,slope);
        float ds=r*sqrt(max(0.,inv*(dot(d,d)-h*h*inv)));
        float halfT=exp(-.5*s.a*ds);
        sum+=2.*(1.-halfT)*s.rgb+transverse(p,dir,ds,halfT)+transverse(p,-dir,ds,halfT);
        dir=vec2(-dir.y,dir.x);
    }
    return sum/6.;
}

void main() {
    ivec2 px=ivec2(gl_FragCoord.xy),block=px/ivec2(tile);
    ivec3 p=ivec3(px-block*ivec2(tile),block.x+8*block.y);
    vec2 uv=(vec2(p.xy)+.5)/tile;
    if(stage==0) {
        finalColor=reduceLayer(p,uv);
    } else if(stage==1) {
        vec4 s=sourceAt(p);
        if(s.a<=0.) { finalColor=s; return; }
        // S[n+1] = S[1] + albedo * K(S[n]). Reusing S[1] here rather
        // than accumulating S[n] avoids counting lower orders twice.
        vec3 direct=texelFetch(firstOrder,px,0).rgb;
        finalColor=vec4(direct+albedo*incident(p,uv,s),s.a);
    } else {
        float transmit=1.;
        vec3 sum=vec3(0.);
        for(int i=0;i<=p.z;i++) {
            ivec3 at=ivec3(p.xy,i);
            vec4 s=sourceAt(at);
            if(s.a<0.) break;
            float next=transmit*exp(-s.a*thickness(i));
            vec3 direct=texelFetch(firstOrder,address(at),0).rgb;
            sum+=(transmit-next)*max(vec3(0.),s.rgb-direct);
            transmit=next;
        }
        finalColor=vec4(sum,1.);
    }
}
