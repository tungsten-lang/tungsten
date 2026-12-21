#version 330
// #define TUREAL_VELOCITY_PAIRS
#include "wind.glsl"
// TUREAL_DEFORMATION
in vec3 vertexPosition;
in vec4 vertexColor;
#ifdef TUREAL_DEFORM
in vec3 vertexNormal;
in vec4 vertexTangent;
in vec2 vertexTexCoord;
uniform vec4 deformation,lastDeformation;
#endif
layout(location=13) in vec4 jointIds;
layout(location=14) in vec4 jointWeights;
uniform mat4 currentVP,lastVP,rasterVP;
#ifdef TUREAL_VELOCITY_PAIRS
layout(std140) uniform VelocityPairs {
    mat4 transforms[256];
};
#else
uniform mat4 currentWorld,lastWorld;
#endif
uniform vec4 lastZ,jointRows[192],oldRows[192];
uniform int useSkin,useWind;
uniform vec2 seconds;
out vec4 nowClip,oldClip;
out float oldDepth;
void main() {
#ifdef TUREAL_VELOCITY_PAIRS
    mat4 currentWorld=transforms[2*gl_InstanceID];
    mat4 lastWorld=transforms[2*gl_InstanceID+1];
#endif
    vec4 v=vec4(vertexPosition,1.), a=v, b=v;
#ifdef TUREAL_DEFORM
    vec3 na=vertexNormal,nb=na,ta=vertexTangent.xyz,tb=ta;
#endif
    if(useSkin!=0) {
#ifdef TUREAL_DEFORM
        vec4 ra[3],rb[3];
        for(int k=0;k<3;k++) ra[k]=rb[k]=vec4(0.);
#endif
        a.xyz=b.xyz=vec3(0.);
        for(int i=0;i<4;i++) {
            int j=3*int(jointIds[i]);
            for(int k=0;k<3;k++) {
#ifdef TUREAL_DEFORM
                ra[k]+=jointWeights[i]*jointRows[j+k];
                rb[k]+=jointWeights[i]*oldRows[j+k];
#else
                a[k]+=jointWeights[i]*dot(jointRows[j+k],v);
                b[k]+=jointWeights[i]*dot(oldRows[j+k],v);
#endif
            }
        }
#ifdef TUREAL_DEFORM
        for(int k=0;k<3;k++) {
            a[k]=dot(ra[k],v);
            b[k]=dot(rb[k],v);
        }
        mat3 la=transpose(mat3(ra[0].xyz,ra[1].xyz,ra[2].xyz));
        mat3 lb=transpose(mat3(rb[0].xyz,rb[1].xyz,rb[2].xyz));
        ta=la*ta;
        tb=lb*tb;
        if(abs(determinant(la))>1.e-8) na=transpose(inverse(la))*na;
        if(abs(determinant(lb))>1.e-8) nb=transpose(inverse(lb))*nb;
#endif
    }
#ifdef TUREAL_DEFORM
    deform(a.xyz,na,ta,vertexTexCoord,vertexColor,currentWorld,seconds.x,deformation);
    deform(b.xyz,nb,tb,vertexTexCoord,vertexColor,lastWorld,seconds.y,lastDeformation);
#endif
    if(useWind!=0) {
        int tag=int(vertexColor.a*255.+.5);
        a.xyz=bend(a.xyz,(currentWorld*a).xyz,seconds.x,tag);
        b.xyz=bend(b.xyz,(lastWorld*b).xyz,seconds.y,tag);
    }
    a=currentWorld*a;
    b=lastWorld*b;
    gl_Position=rasterVP*a;
    nowClip=currentVP*a;
    oldClip=lastVP*b;
    oldDepth=dot(lastZ,b);
}
