#version 330
uniform sampler2D hits,green,blue;
uniform int colored;
uniform int fractional;
uniform usampler2D baked;
layout(location=0) out vec4 finalColor;
layout(location=1) out vec4 packedLinks;
vec3 resolve(sampler2D rays,ivec2 p,uvec3 mask) {
    vec3 n=vec3(0.);
    // With no static sub-rays, four centered bilinear samples count
    // all 16 moving hits. Round back to integers before quantization.
    if(all(equal(mask,uvec3(0)))) {
        vec2 stepUV=1./vec2(2048.,1024.);
        vec2 base=(vec2(p)*4.+1.)*stepUV;
        n=textureLod(rays,base,0.).rgb+textureLod(rays,base+vec2(2.,0.)*stepUV,0.).rgb
         +textureLod(rays,base+vec2(0.,2.)*stepUV,0.).rgb+textureLod(rays,base+2.*stepUV,0.).rgb;
        return 1.-(fractional!=0 ? n*.25 : round(n*4.)/16.);
    }
    for(int i=0;i<16;i++) {
        vec3 moving=texelFetch(rays,p*4+ivec2(i&3,i>>2),0).rgb;
        n+=max(moving,vec3((mask>>uint(i))&1u));
    }
    return 1.-n/16.;
}
void main() {
    ivec2 p=ivec2(gl_FragCoord.xy);
    uvec3 mask=texelFetch(baked,p,0).rgb;
    vec3 r=resolve(hits,p,mask);
    finalColor=vec4(r,1.);
    if(colored!=0) {
        vec3 g=resolve(green,p,mask),b=resolve(blue,p,mask);
        // Every 24-bit integer is exactly representable in float32.
        // The gather needs just one nearest fetch per crossed connection.
        packedLinks=vec4(round(255.*r)*65536.+round(255.*g)*256.+round(255.*b),0.);
        finalColor.rgb=min(r,min(g,b));
    }
}
