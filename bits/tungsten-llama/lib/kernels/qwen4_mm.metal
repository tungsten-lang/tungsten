// Y[M,N] = X[M,K] W[N,K]^T. Token-major activations, row-major packed
// weights. MXFP8 uses a shared binary exponent per 32 columns.
#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;

inline float fp8(uchar b) {
  ushort bits = ushort((b & 127) << 7) | ushort((b & 128) << 8);
  return float(as_type<half>(bits)) * 256.0f;
}

// Each SIMD group accumulates a rectangular output tile. Load both the
// activation column and the weight column once per outer product. Keep
// the lane-strided traversal and 32-way reduction of single-token decode.
template <bool BF, uint TM, uint TN>
inline void outer_product(device const uchar *w, device const uchar *scales,
                          device const float *x, device float *y,
                          uint k, uint n, uint m, uint tid) {
  const uint n0 = ((tid / 32) * TN) % n;
  const uint m0 = ((tid / 32) * TN) / n * TM;
  float acc[TN][TM] = {};
  #pragma clang loop unroll(disable)
  for (uint p = tid % 32; p < k; p += 32) {
    float a[TM];
    #pragma unroll
    for (uint i = 0; i < TM; i++)
      a[i] = x[min(m0 + i, m - 1) * k + p];
    #pragma unroll
    for (uint j = 0; j < TN; j++) {
      uint offset = (n0 + j) * k + p;
      float b = BF ? as_type<float>(uint(((device const ushort *)w)[offset]) << 16)
                   : fp8(w[offset]);
      float s = BF ? 1.0f : as_type<float>(uint(scales[offset / 32]) << 23);
      #pragma unroll
      for (uint i = 0; i < TM; i++) acc[j][i] += a[i] * b * s;
    }
  }
  #pragma unroll
  for (uint j = 0; j < TN; j++) {
    #pragma unroll
    for (uint i = 0; i < TM; i++) {
      float sum = simd_sum(acc[j][i]);
      if (tid % 32 == 0 && m0 + i < m) y[(m0 + i) * n + n0 + j] = sum;
    }
  }
}

kernel void q4_mx_mm(device const uchar *w [[buffer(0)]],
                     device const uchar *scales [[buffer(1)]],
                     device const float *x [[buffer(2)]],
                     device float *y [[buffer(3)]],
                     constant uint &k [[buffer(4)]],
                     constant uint &n [[buffer(5)]],
                     constant uint &m [[buffer(6)]],
                     uint tid [[thread_position_in_grid]]) {
  outer_product<false, 8, 4>(w, scales, x, y, k, n, m, tid);
}

kernel void q4_bf_mm(device const uchar *w [[buffer(0)]],
                     device const float *x [[buffer(1)]],
                     device float *y [[buffer(2)]],
                     constant uint &n [[buffer(3)]],
                     constant uint &m [[buffer(4)]],
                     uint tid [[thread_position_in_grid]]) {
  outer_product<true, 8, 4>(w, w, x, y, 2048, n, m, tid);
}

// Three- and four-token verification use a smaller tile than prefill.
kernel void q4_mx_short(device const uchar *w [[buffer(0)]],
                        device const uchar *scales [[buffer(1)]],
                        device const float *x [[buffer(2)]],
                        device float *y [[buffer(3)]],
                        constant uint &k [[buffer(4)]],
                        constant uint &n [[buffer(5)]],
                        constant uint &m [[buffer(6)]],
                        uint tid [[thread_position_in_grid]]) {
  outer_product<false, 4, 4>(w, scales, x, y, k, n, m, tid);
}

kernel void q4_bf_short(device const uchar *w [[buffer(0)]],
                        device const float *x [[buffer(1)]],
                        device float *y [[buffer(2)]],
                        constant uint &n [[buffer(3)]],
                        constant uint &m [[buffer(4)]],
                        uint tid [[thread_position_in_grid]]) {
  outer_product<true, 4, 4>(w, w, x, y, 2048, n, m, tid);
}

// One output channel per SIMD group. Both verification rows use the
// same lane-strided products and reduction tree as single-token decode.
kernel void q4_bf_two(device const uchar *w [[buffer(0)]],
                     device const float *x [[buffer(1)]],
                     device float *y [[buffer(2)]],
                     constant uint &n [[buffer(3)]],
                     constant uint &m [[buffer(4)]],
                     uint tid [[thread_position_in_grid]]) {
  outer_product<true, 2, 1>(w, w, x, y, 2048, n, 2, tid);
}

// The predictor projects two input rows and eight residual streams.
// Use static accumulators for these shapes and for prompt priming.
kernel void q4_draft_bf(device const uchar *w [[buffer(0)]],
                        device const float *x [[buffer(1)]],
                        device float *y [[buffer(2)]],
                        constant uint &k [[buffer(3)]],
                        constant uint &n [[buffer(4)]],
                        constant uint &m [[buffer(5)]],
                        uint tid [[thread_position_in_grid]]) {
  if (m == 2)
    outer_product<true, 2, 1>(w, w, x, y, k, n, 2, tid);
  else
    outer_product<true, 8, 1>(w, w, x, y, k, n, m, tid);
}

// Four SIMD groups share 32x32 weight and activation tiles. Each produces
// four 8x8 blocks of FP32 results. The last token tile can be partial.
// Hardware matrix products accumulate in a different order from decode.
template <bool BF>
inline void matrix_product(device const uchar *w, device const uchar *scales,
                           device const float *x, device float *y,
                           uint k, uint n, uint m, uint group, uint tid,
                           threadgroup float *a, threadgroup float *b) {
  uint n0 = (group % (n / 32)) * 32;
  uint m0 = (group / (n / 32)) * 32;
  uint sm = (tid / 64) * 16;
  uint sn = ((tid / 32) % 2) * 16;
  simdgroup_float8x8 c00(0.0f), c01(0.0f), c10(0.0f), c11(0.0f);
  for (uint p = 0; p < k; p += 32) {
    #pragma unroll
    for (uint i = tid; i < 1024; i += 128) {
      uint col = p + i % 32;
      uint row = i / 32;
      uint offset = (n0 + row) * k + col;
      b[i] = BF ? as_type<float>(uint(((device const ushort *)w)[offset]) << 16)
                : fp8(w[offset]) * as_type<float>(uint(scales[offset / 32]) << 23);
      a[i] = x[min(m0 + row, m - 1) * k + col];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint z = 0; z < 32; z += 8) {
      simdgroup_float8x8 a0, a1, b0, b1;
      simdgroup_load(a0, a + sm * 32 + z, 32);
      simdgroup_load(a1, a + (sm + 8) * 32 + z, 32);
      simdgroup_load(b0, b + sn * 32 + z, 32, ulong2(0), true);
      simdgroup_load(b1, b + (sn + 8) * 32 + z, 32, ulong2(0), true);
      simdgroup_multiply_accumulate(c00, a0, b0, c00);
      simdgroup_multiply_accumulate(c01, a0, b1, c01);
      simdgroup_multiply_accumulate(c10, a1, b0, c10);
      simdgroup_multiply_accumulate(c11, a1, b1, c11);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
  }
  threadgroup float *tile = a + sm * 32 + sn;
  simdgroup_store(c00, tile, 32);
  simdgroup_store(c01, tile + 8, 32);
  simdgroup_store(c10, tile + 8 * 32, 32);
  simdgroup_store(c11, tile + 8 * 32 + 8, 32);
  threadgroup_barrier(mem_flags::mem_threadgroup);
  for (uint i = tid; i < 1024; i += 128) {
    uint token = m0 + i / 32;
    if (token < m) y[token * n + n0 + i % 32] = a[i];
  }
}

kernel void q4_mx_mma(device const uchar *w [[buffer(0)]],
                      device const uchar *scales [[buffer(1)]],
                      device const float *x [[buffer(2)]],
                      device float *y [[buffer(3)]],
                      constant uint &k [[buffer(4)]],
                      constant uint &n [[buffer(5)]],
                      constant uint &m [[buffer(6)]],
                      uint group [[threadgroup_position_in_grid]],
                      uint tid [[thread_position_in_threadgroup]]) {
  threadgroup float a[1024], b[1024];
  matrix_product<false>(w, scales, x, y, k, n, m, group, tid, a, b);
}

kernel void q4_bf_mma(device const uchar *w [[buffer(0)]],
                      device const float *x [[buffer(1)]],
                      device float *y [[buffer(2)]],
                      constant uint &n [[buffer(3)]],
                      constant uint &m [[buffer(4)]],
                      uint group [[threadgroup_position_in_grid]],
                      uint tid [[thread_position_in_threadgroup]]) {
  threadgroup float a[1024], b[1024];
  matrix_product<true>(w, w, x, y, 2048, n, m, group, tid, a, b);
}
