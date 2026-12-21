#version 330
// TUREAL_STATIC_CAPTURE
#include "wind.glsl"
// TUREAL_DEFORMATION
in vec3 vertexPosition;
in vec3 vertexNormal;
in vec2 vertexTexCoord;
in vec4 vertexColor;
in vec4 vertexTangent;
layout(location = 9) in mat4 instanceTransform;
layout(location = 13) in vec4 jointIds;
layout(location = 14) in vec4 jointWeights;
uniform int useSkin;
uniform vec4 jointRows[192];
uniform int useInstances;
uniform int mapFlags;
uniform float time;
#ifdef TUREAL_DEFORM
uniform vec4 deformation;
#endif
uniform mat4 mvp;
uniform mat4 matModel;
uniform mat4 lightVP;
#ifdef TUREAL_AIR
uniform ivec2 airRange;
#endif
out vec3 world;
out vec3 normal;
out vec2 fragTexCoord;
out vec4 fragColor;
out vec4 lightCoord;
out vec4 worldTangent;
out vec3 localPoint;
out vec3 localNormal;
void main() {
    localPoint = vertexPosition;
    localNormal = vertexNormal;
    vec3 tangent = vertexTangent.xyz;
#ifdef TUREAL_STATIC_CAPTURE
    mat4 model = matModel;
#else
    if (useSkin != 0) {
        vec4 a=vec4(0.), b=vec4(0.), c=vec4(0.);
        for (int i=0;i<4;i++) {
            int j=3*int(jointIds[i]);
            a+=jointWeights[i]*jointRows[j];
            b+=jointWeights[i]*jointRows[j+1];
            c+=jointWeights[i]*jointRows[j+2];
        }
        vec4 v=vec4(vertexPosition,1.);
        localPoint=vec3(dot(a,v),dot(b,v),dot(c,v));
        mat3 linear=transpose(mat3(a.xyz,b.xyz,c.xyz));
        tangent=linear*tangent;
        if (abs(determinant(linear))>1.e-8)
            localNormal=transpose(inverse(linear))*vertexNormal;
    }
    mat4 model = useInstances != 0 ? instanceTransform : matModel;
#endif
#ifdef TUREAL_DEFORM
    deform(localPoint,localNormal,tangent,vertexTexCoord,vertexColor,model,time,deformation);
#endif
    world = vec3(model * vec4(localPoint,1));
    // Only explicitly tagged procedural batches use vertex alpha for wind
    // and emission. Use a shared wind field for sun and color passes.
    if ((mapFlags & 8192)!=0) {
        localPoint=bend(localPoint,world,time,int(vertexColor.a*255.+.5));
        world=vec3(model*vec4(localPoint,1));
    }
    normal = normalize(mat3(model)*localNormal);
#ifdef TUREAL_STATIC_CAPTURE
    worldTangent = vec4(0.);
#else
    worldTangent = vec4(mat3(model)*tangent,vertexTangent.w);
#endif
    fragTexCoord = vertexTexCoord;
    fragColor = vertexColor;
    lightCoord = lightVP * vec4(world,1);
#ifdef TUREAL_AIR
    int index = gl_VertexID-airRange.x+gl_InstanceID*airRange.y;
    vec2 pixel = vec2(index&255,index>>8);
    gl_PointSize = 1.;
    gl_Position = vec4((pixel+.5)/128.-1.,0.,1.);
#elif defined(TUREAL_STATIC_CAPTURE)
    gl_Position = mvp * vec4(localPoint,1);
#else
    gl_Position = mvp * vec4(useInstances != 0 ? world : localPoint,1);
#endif
}
