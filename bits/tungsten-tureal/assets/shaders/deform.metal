#include <metal_stdlib>
using namespace metal;

// Mesh-local vertex after skinning. Each invocation starts from the
// source vertex. An instance group shares the resulting mesh.
struct Vertex {
    packed_float3 p,n;
    packed_float2 uv;
    uchar4 color;
};
struct Parameters { float4 controls; float time; };

// TUREAL_METAL_HOOK

kernel void deform_mesh(device const Vertex *source [[buffer(0)]],
                        device Vertex *result [[buffer(1)]],
                        constant Parameters &args [[buffer(2)]],
                        uint index [[thread_position_in_grid]]) {
    Vertex v=source[index];
    deform(v,index,args.time,args.controls);
    result[index]=v;
}
