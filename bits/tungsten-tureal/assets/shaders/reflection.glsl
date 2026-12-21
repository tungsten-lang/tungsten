// Inputs and output are linear radiance. The caller supplies the sky or
// other distant lighting for uncovered directions and points outside.
uniform samplerCube reflectionMap;
uniform vec3 reflectionEye, reflectionLow, reflectionHigh;
uniform float reflectionSize;

vec3 roomReflection(vec3 p,vec3 ray,float roughness,vec3 sky) {
    if(reflectionSize<=0.) return sky;
    vec3 margins=min(p-reflectionLow,reflectionHigh-p);
    float border=min(margins.x,min(margins.y,margins.z));
    if(border<=0.) return sky;
    vec3 planes=mix(reflectionLow,reflectionHigh,greaterThanEqual(ray,vec3(0.)));
    vec3 travel=abs(planes-p)/max(abs(ray),vec3(.000001));
    float d=min(travel.x,min(travel.y,travel.z));
    vec3 dir=p+ray*d-reflectionEye;
    // Approximate a rough specular lobe with a widening angular footprint.
    float width=roughness*roughness*reflectionSize*d/max(length(dir),.001);
    vec4 sampleRGB=textureLod(reflectionMap,dir,log2(max(1.,width)));
    return mix(sky,sampleRGB.rgb+sky*(1.-sampleRGB.a),smoothstep(0.,.15,border));
}
