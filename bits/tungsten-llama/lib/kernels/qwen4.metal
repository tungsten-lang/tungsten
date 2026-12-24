// Ollama Qwen4-35B-A3B. Dense weights use MXFP8, while expert and
// n-gram tables use NVFP4. Both are packed low byte/nibble first.
#include <metal_stdlib>
using namespace metal;

inline float e4m3(uchar b) {
  float v = float(as_type<half>(ushort((b & 127) << 7))) * 256.0f;
  return (b & 128) ? -v : v;
}

inline float e2m1(uchar b) {
  float v = float(as_type<half>(ushort((b & 7) << 9))) * 16384.0f;
  return (b & 8) ? -v : v;
}

// One SIMD group per row. One E8M0 exponent per 32 values.
kernel void mx_mv(device const uchar *w [[buffer(0)]],
                  device const uchar *scales [[buffer(1)]],
                  device const float *x [[buffer(2)]],
                  device float *out [[buffer(3)]],
                  constant uint &width [[buffer(4)]],
                  uint row [[threadgroup_position_in_grid]],
                  uint lane [[thread_index_in_simdgroup]]) {
  float v = 0;
  for (uint i = lane; i < width; i += 32) {
    uint offset = row * width + i;
    float scale = as_type<float>(uint(scales[offset / 32]) << 23);
    v += x[i] * e4m3(w[offset]) * scale;
  }
  v = simd_sum(v);
  if (lane == 0) out[row] = v;
}

// Gate and up share a [256,1024,2048] tensor. The down projection
// reads one independent 512-vector per selected expert.
kernel void nv_expert(device const uchar *w [[buffer(0)]],
                      device const uchar *scale [[buffer(1)]],
                      device const float *global_scale [[buffer(2)]],
                      device const int *ids [[buffer(3)]],
                      device const float *x [[buffer(4)]],
                      device float *out [[buffer(5)]],
                      constant uint &width [[buffer(6)]],
                      constant uint &rows [[buffer(7)]],
                      constant uint &stride [[buffer(8)]],
                      uint group [[threadgroup_position_in_grid]],
                      uint lane [[thread_index_in_simdgroup]]) {
  uint slot = group / rows;
  uint expert = ids[slot];
  uint base = (expert * rows + group % rows) * width;
  float v = 0;
  for (uint i = 2 * lane; i < width; i += 64) {
    uchar b = w[(base + i) / 2];
    uint j = slot * stride + i;
    v += (e2m1(b) * x[j] + e2m1(b >> 4) * x[j + 1]) * e4m3(scale[(base + i) / 16]);
  }
  v = simd_sum(v);
  if (lane == 0) out[group] = v * global_scale[expert];
}

kernel void nv_swiglu(device const float *gu [[buffer(0)]],
                      device float *hidden [[buffer(1)]],
                      uint i [[thread_position_in_grid]]) {
  uint j = (i / 512) * 1024 + i % 512;
  hidden[i] = gu[j] / (1.0f + exp(-gu[j])) * gu[j + 512];
}

// One 76-byte record per hash head in shared memory. Packed values,
// block scales and global scale arrive together in the CPU gather.
struct NgramRow {
  uchar packed[64];
  uchar scales[8];
  float global_scale;
};

kernel void nv_ngram(device const NgramRow *rows [[buffer(0)]],
                     device float *out [[buffer(1)]],
                     uint i [[thread_position_in_grid]]) {
  device const NgramRow &row = rows[i / 128];
  uint col = i % 128;
  uchar b = row.packed[col / 2] >> ((col & 1) * 4);
  out[i] = e2m1(b) * e4m3(row.scales[col / 16]) * row.global_scale;
}

kernel void expand_bf16(device const ushort *src [[buffer(0)]],
                        device float *dst [[buffer(1)]],
                        constant float &bias [[buffer(2)]],
                        constant int &n [[buffer(3)]],
                        uint i [[thread_position_in_grid]]) {
  if (i < uint(n)) dst[i] = as_type<float>(uint(src[i]) << 16) + bias;
}
