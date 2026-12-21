void deform(inout vec3 p, inout vec3 n, inout vec3 tangent, vec2 uv,
            vec4 color, mat4 model, float t, vec4 params) {
    p.xy += vec2(params.x + t*params.y, params.z);
}
