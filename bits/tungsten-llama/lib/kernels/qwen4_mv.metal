// Candidate specializations for Qwen4-35B-A3B. Each SIMD group owns
// R rows. Only use schedules that pass the tuning harness reference check.
// K is a multiple of 128. The caller dispatches exactly rows/R SIMD groups.
#include <metal_stdlib>
using namespace metal;
constant int K [[function_constant(0)]];
constant int R [[function_constant(1)]];
constant int N [[function_constant(2)]];

inline float from_e4m3(uchar b) {
  ushort v = ushort((b & 127) << 7) | ushort((b & 128) << 8);
  return float(as_type<half>(v)) * 256.0f;
}

inline float from_e2m1(uchar b) {
  ushort v = ushort((b & 7) << 9) | ushort((b & 8) << 12);
  return float(as_type<half>(v)) * 16384.0f;
}

kernel void mx_rows(device const uchar *__restrict__ w [[buffer(0)]],
                    device const uchar *__restrict__ scales [[buffer(1)]],
                    device const float *__restrict__ x [[buffer(2)]],
                    device float *__restrict__ out [[buffer(3)]],
                    uint tid [[thread_position_in_grid]]) {
  uint row = (tid >> 5) * R;
  float v[4] = {};
  #pragma clang loop unroll_count(4)
  for (uint i = tid & 31; i < K; i += 32) {
    float a = x[i];
    #pragma unroll
    for (uint j = 0; j < R; j++) {
      uint p = (row + j) * K + i;
      float scale = as_type<float>(uint(scales[p >> 5]) << 23);
      v[j] += a * from_e4m3(w[p]) * scale;
    }
  }
  #pragma unroll
  for (uint j = 0; j < R; j++) {
    float sum = simd_sum(v[j]);
    if (!(tid & 31)) out[row + j] = sum;
  }
}

// Verify two adjacent tokens with the same packed weight reads. Each
// lane accumulates its 32-stride subsequence in order for both tokens.
// Place each result in its own N-wide row for the shared argmax pass.
kernel void mx_two(device const uchar *w [[buffer(0)]],
                   device const uchar *scales [[buffer(1)]],
                   device const float *x [[buffer(2)]],
                   device float *out [[buffer(3)]],
                   uint tid [[thread_position_in_grid]]) {
  uint lane = tid & 31;
  uint row = (tid >> 5) * R;
  float a[4] = {}, b[4] = {};
  #pragma clang loop unroll(disable)
  for (uint i = lane; i < K; i += 128) {
    #pragma unroll
    for (uint z = 0; z < 4; z++) {
      uint col = i + 32 * z;
      float x0 = x[col], x1 = x[K + col];
      #pragma unroll
      for (uint j = 0; j < R; j++) {
        uint p = (row + j) * K + col;
        float scale = as_type<float>(uint(scales[p >> 5]) << 23);
        float v = from_e4m3(w[p]);
        a[j] += x0 * v * scale;
        b[j] += x1 * v * scale;
      }
    }
  }
  #pragma unroll
  for (uint j = 0; j < R; j++) {
    float sa = simd_sum(a[j]), sb = simd_sum(b[j]);
    if (lane == 0) {
      out[row + j] = sa;
      out[N + row + j] = sb;
    }
  }
}

kernel void bf_rows(device const ushort *__restrict__ w [[buffer(0)]],
                    device const float *__restrict__ x [[buffer(1)]],
                    device float *__restrict__ out [[buffer(2)]],
                    uint tid [[thread_position_in_grid]]) {
  uint row = (tid >> 5) * R;
  float v[4] = {};
  #pragma clang loop unroll(disable)
  for (uint i = tid & 31; i < K; i += 32) {
    float a = x[i];
    #pragma unroll
    for (uint j = 0; j < R; j++)
      v[j] += as_type<float>(uint(w[(row + j) * K + i]) << 16) * a;
  }
  #pragma unroll
  for (uint j = 0; j < R; j++) {
    float sum = simd_sum(v[j]);
    if (!(tid & 31)) out[row + j] = sum;
  }
}

inline void nv_project(device const uchar *w, device const uchar *scales,
                       device const float *global_scale, device const int *ids,
                       device const float2 *x, device float *out, uint tid, uint slot) {
  uint row = slot * N + ((tid >> 5) * R) % N;
  uint expert = ids[slot];
  uint base = expert * N + row % N;
  // Gate/up takes one input per token, down takes one per expert.
  uint offset = (K == 512 ? slot : slot / 8) * (K / 2);
  float v[4] = {};
  #pragma clang loop unroll(disable)
  for (uint i = tid & 31; i < K / 2; i += 32) {
    float2 a = x[offset + i];
    #pragma unroll
    for (uint j = 0; j < R; j++) {
      uint p = (base + j) * (K / 2) + i;
      uchar b = w[p];
      v[j] += (from_e2m1(b) * a.x + from_e2m1(b >> 4) * a.y) * from_e4m3(scales[p >> 3]);
    }
  }
  #pragma unroll
  for (uint j = 0; j < R; j++) {
    float sum = simd_sum(v[j]);
    if (!(tid & 31)) out[row + j] = sum * global_scale[expert];
  }
}

kernel void nv_rows(device const uchar *__restrict__ w [[buffer(0)]],
                    device const uchar *__restrict__ scales [[buffer(1)]],
                    device const float *__restrict__ global_scale [[buffer(2)]],
                    device const int *__restrict__ ids [[buffer(3)]],
                    device const float2 *__restrict__ x [[buffer(4)]],
                    device float *__restrict__ out [[buffer(5)]],
                    uint tid [[thread_position_in_grid]]) {
  nv_project(w, scales, global_scale, ids, x, out, tid, ((tid >> 5) * R) / N);
}

kernel void nv_ordered(device const uchar *__restrict__ w [[buffer(0)]],
                       device const uchar *__restrict__ scales [[buffer(1)]],
                       device const float *__restrict__ global_scale [[buffer(2)]],
                       device const int *__restrict__ ids [[buffer(3)]],
                       device const float2 *__restrict__ x [[buffer(4)]],
                       device float *__restrict__ out [[buffer(5)]],
                       device const uint *order [[buffer(6)]],
                       uint tid [[thread_position_in_grid]]) {
  uint slot = order[((tid >> 5) * R) / N];
  nv_project(w, scales, global_scale, ids, x, out, tid, slot);
}
