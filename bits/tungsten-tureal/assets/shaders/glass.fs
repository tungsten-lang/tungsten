#version 330
#include "reflection.glsl"
uniform sampler2D lightLayer,passLayer,behind,opaqueDepth,surfaceDepth,moments;
uniform int weighted;
uniform mat4 inverseVP;
out vec4 finalColor;

vec3 positionAt(vec2 uv,float z) {
    vec4 w=inverseVP*vec4(vec3(uv,z)*2.-1.,1.);
    return w.xyz/w.w;
}
vec3 background(ivec2 pixel,vec2 offset,float z) {
    vec3 straight=texelFetch(behind,pixel,0).rgb;
    if(dot(offset,offset)<.0001) return straight;
    vec2 size=vec2(textureSize(behind,0));
    vec2 p=gl_FragCoord.xy;
    vec2 q=p+offset;
    float border=min(min(q.x,q.y),min(size.x-q.x,size.y-q.y));
    // Only fetch inside the bounded copy. Outside the frustum use the
    // outgoing ray and its intersection with the room's proxy box.
    vec3 bg=straight;
    bool foreground=false;
    if(border>=.5) {
        ivec2 a=ivec2(q-.5),b=min(a+1,ivec2(size)-1);
        float nearZ=min(min(texelFetch(opaqueDepth,a,0).r,texelFetch(opaqueDepth,b,0).r),
                        min(texelFetch(opaqueDepth,ivec2(a.x,b.y),0).r,texelFetch(opaqueDepth,ivec2(b.x,a.y),0).r));
        foreground=nearZ<=z;
        if(!foreground) bg=textureLod(behind,q/size,0.).rgb;
    }
    if(reflectionSize>0. && (border<6. || foreground)) {
        vec3 pos=positionAt(q/size,z);
        vec3 dir=normalize(positionAt(q/size,.8)-positionAt(q/size,0.));
        vec3 outside=roomReflection(pos,dir,0.,straight);
        return mix(outside,bg,foreground ? 0. : smoothstep(.5,6.,border));
    }
    return mix(straight,bg,smoothstep(.5,6.,border));
}
void main() {
    ivec2 pixel=ivec2(gl_FragCoord.xy);
    vec4 pass=texelFetch(passLayer,pixel,0);
    if(weighted==0 && pass.r<0.) discard;
    vec4 layer=texelFetch(lightLayer,pixel,0);
    vec2 offset=vec2(layer.a,pass.a);
    float z;
    if(weighted!=0) {
        if(layer.a<=0.) discard;
        vec4 m=texelFetch(moments,pixel,0);
        z=pass.a/layer.a;
        offset=m.xy/layer.a;
        layer.rgb*=(1.-exp(-m.z))/layer.a;
        pass.rgb=exp(-pass.rgb);
    } else z=texelFetch(surfaceDepth,pixel,0).r;
    finalColor=vec4(layer.rgb+pass.rgb*background(pixel,offset,z),1.);
}
