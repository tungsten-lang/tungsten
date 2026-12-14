// Combined projections for the Qwen4 35B text decoder. Keep the
// per-lane accumulation order used by the individual projections.
#include <metal_stdlib>
using namespace metal;

// Both matrices consume the same four normalized residual streams.
// Schedule the four injection rows with the 256 bottleneck rows, so
// their long dot products no longer run alone on an idle GPU.
kernel void q4_hc_down(device const uchar *dw [[buffer(0)]],
                       device const uchar *ds [[buffer(1)]],
                       device const uchar *iw [[buffer(2)]],
                       device const uchar *is [[buffer(3)]],
                       device const float *x [[buffer(4)]],
                       device float *low [[buffer(5)]],
                       device float *inj [[buffer(6)]],
                       uint group [[threadgroup_position_in_grid]],
                       uint lane [[thread_index_in_simdgroup]]) {
  const uint token = group / 130;
  group %= 130;
  x += token * 8192;
  low += token * 256;
  inj += token * 4;
  const bool inject = group >= 128;
  const uint row = 2 * (inject ? group - 128 : group);
  device const uchar *w = inject ? iw : dw;
  device const uchar *s = inject ? is : ds;
  float acc[2] = {};
  #pragma clang loop unroll_count(4)
  for (uint i = lane; i < 8192; i += 32) {
    float v = x[i];
    #pragma unroll
    for (uint r = 0; r < 2; r++) {
      uint p = (row + r) * 8192 + i;
      uchar b = w[p];
      ushort bits = ushort((b & 127) << 7) | ushort((b & 128) << 8);
      float a = float(as_type<half>(bits)) * 256.0f;
      acc[r] += v * a * as_type<float>(uint(s[p >> 5]) << 23);
    }
  }
  #pragma unroll
  for (uint r = 0; r < 2; r++) {
    float sum = simd_sum(acc[r]);
    if (lane == 0) {
      if (inject) inj[row + r] = sum;
      else {
        float v = sum * 0.25f;
        low[row + r] = v / (1.0f + exp(-v));
      }
    }
  }
}

// Two independent BF16 projections, one SIMD group per output row.
// Used for GDN controls (32+32), routing (256+1), and K/V (512+512).
kernel void q4_bf_pair(device const ushort *a [[buffer(0)]],
                       device const ushort *b [[buffer(1)]],
                       device const float *x [[buffer(2)]],
                       device float *ya [[buffer(3)]],
                       device float *yb [[buffer(4)]],
                       constant uint &split [[buffer(5)]],
                       uint group [[threadgroup_position_in_grid]],
                       uint lane [[thread_index_in_simdgroup]]) {
  uint row = group < split ? group : group - split;
  device const ushort *w = (group < split ? a : b) + row * 2048;
  float v = 0;
  #pragma clang loop unroll(disable)
  for (uint i = lane; i < 2048; i += 32)
    v += as_type<float>(uint(w[i]) << 16) * x[i];
  float sum = simd_sum(v);
  if (lane == 0) {
    if (group < split) ya[row] = sum;
    else yb[row] = sum;
  }
}

// A SIMD group scores an entire position. Within it use the original
// eight 32-column sums followed by the same 8-way reduction. Only the
// softmax and value pass need to synchronize across positions.
kernel void q4_attention(device const float *q [[buffer(0)]],
                         device const float *k [[buffer(1)]],
                         device const float *v [[buffer(2)]],
                         device float *out [[buffer(3)]],
                         constant int &first_length [[buffer(4)]],
                         uint h [[threadgroup_position_in_grid]],
                         uint tid [[thread_position_in_threadgroup]],
                         uint simd [[simdgroup_index_in_threadgroup]],
                         uint lane [[thread_index_in_simdgroup]]) {
  threadgroup float scores[2048];
  threadgroup float inv;
  // Flatten [token, 16 heads]. All K/V rows have been written, but
  // each query can see only the prefix through its own position.
  const int length = first_length + int(h / 16);
  uint base = ((h % 16) / 8) * 256;
  float query[8];
  #pragma unroll
  for (uint j = 0; j < 8; j++) query[j] = q[h * 256 + 32 * j + lane];
  for (int i = int(simd); i < length; i += 8) {
    float part = 0.0f;
    #pragma unroll
    for (uint j = 0; j < 8; j++) {
      float sum = simd_sum(query[j] * k[base + i * 512 + j * 32 + lane]);
      if (lane == j) part = sum;
    }
    float total = simd_sum(part);
    if (lane == 0) scores[i] = total * 0.0625f;
  }
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if (tid == 0) {
    float m = -INFINITY;
    for (int i = 0; i < length; i++) m = max(m, scores[i]);
    float denom = 0;
    for (int i = 0; i < length; i++) {
      float e = fast::exp(scores[i] - m);
      scores[i] = e;
      denom += e;
    }
    inv = denom == 0.0f ? 0.0f : 1.0f / denom;
  }
  threadgroup_barrier(mem_flags::mem_threadgroup);
  for (int i = int(tid); i < length; i += 256) scores[i] *= inv;
  threadgroup_barrier(mem_flags::mem_threadgroup);
  float result = 0;
  for (int i = 0; i < length; i++) result += scores[i] * v[base + i * 512 + tid];
  out[h * 256 + tid] = result;
}

// Reproduce the 256-way stride-halving probability tree with eight
// values in each lane. Its strict comparison resolves ties in bit-reversed
// order. Preserve that order even when several experts have equal logits.
kernel void q4_route(device const float *logits [[buffer(0)]],
                     device int *ids [[buffer(1)]],
                     device float *weights [[buffer(2)]],
                     uint token [[threadgroup_position_in_grid]],
                     uint lane [[thread_index_in_simdgroup]]) {
  #pragma clang fp reassociate(off)
  logits += token * 256;
  ids += token * 8;
  weights += token * 8;
  float p[8];
  float m = -INFINITY;
  for (uint j = 0; j < 8; j++) {
    p[j] = logits[lane + 32 * j];
    m = max(m, p[j]);
  }
  m = simd_max(m);
  for (uint j = 0; j < 8; j++) p[j] = exp(p[j] - m);
  float sum = ((p[0] + p[4]) + (p[2] + p[6])) + ((p[1] + p[5]) + (p[3] + p[7]));
  for (uint stride = 16; stride; stride >>= 1)
    sum += simd_shuffle_xor(sum, stride);
  for (uint j = 0; j < 8; j++) p[j] /= sum;
  float selected[8];
  for (uint i = 0; i < 8; i++) {
    float best = -INFINITY;
    for (uint j = 0; j < 8; j++) best = max(best, p[j]);
    best = simd_max(best);
    uint order = 0xffffffffu;
    for (uint j = 0; j < 8; j++) {
      if (p[j] == best) order = min(order, reverse_bits(lane + 32 * j));
    }
    uint winner = reverse_bits(simd_min(order));
    if ((winner & 31) == lane) p[winner >> 5] = -INFINITY;
    if (!lane) {
      ids[i] = int(winner);
      selected[i] = best;
    }
  }
  if (!lane) {
    float total = 0;
    for (uint i = 0; i < 8; i++) total += selected[i];
    for (uint i = 0; i < 8; i++) weights[i] = selected[i] / total;
  }
}
