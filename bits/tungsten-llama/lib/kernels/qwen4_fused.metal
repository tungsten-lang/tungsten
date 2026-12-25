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
  #pragma clang loop unroll_count(16)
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

// One group per output channel, two token accumulators sharing the
// entire 8192-column dot product, including the injection channels.
kernel void q4_hc_down_two(device const uchar *dw [[buffer(0)]],
                           device const uchar *ds [[buffer(1)]],
                           device const uchar *iw [[buffer(2)]],
                           device const uchar *is [[buffer(3)]],
                           device const float *x [[buffer(4)]],
                           device float *low [[buffer(5)]],
                           device float *inj [[buffer(6)]],
                           uint group [[threadgroup_position_in_grid]],
                           uint lane [[thread_index_in_simdgroup]]) {
  bool inject = group >= 256;
  uint row = inject ? group - 256 : group;
  device const uchar *w = inject ? iw : dw;
  device const uchar *s = inject ? is : ds;
  float a = 0, b = 0;
  #pragma clang loop unroll_count(16)
  for (uint i = lane; i < 8192; i += 32) {
    uint p = row * 8192 + i;
    uchar value = w[p];
    ushort bits = ushort((value & 127) << 7) | ushort((value & 128) << 8);
    float v = float(as_type<half>(bits)) * 256.0f;
    float scale = as_type<float>(uint(s[p >> 5]) << 23);
    a += x[i] * v * scale;
    b += x[8192 + i] * v * scale;
  }
  a = simd_sum(a);
  b = simd_sum(b);
  if (!lane) {
    if (inject) {
      inj[row] = a;
      inj[row + 4] = b;
    } else {
      a *= 0.25f;
      b *= 0.25f;
      low[row] = a / (1.0f + exp(-a));
      low[row + 256] = b / (1.0f + exp(-b));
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
  #pragma clang loop unroll_count(4)
  for (uint i = lane; i < 2048; i += 32)
    v += as_type<float>(uint(w[i]) << 16) * x[i];
  float sum = simd_sum(v);
  if (lane == 0) {
    if (group < split) ya[row] = sum;
    else yb[row] = sum;
  }
}

// Reuse a BF16 matrix row across both verification tokens. The two
// adjacent matrices may have different output strides (e.g. 256 and 1).
kernel void q4_bf_pair_two(device const ushort *a [[buffer(0)]],
                           device const ushort *b [[buffer(1)]],
                           device const float *x [[buffer(2)]],
                           device float *ya [[buffer(3)]],
                           device float *yb [[buffer(4)]],
                           constant uint &split [[buffer(5)]],
                           constant uint &tail [[buffer(6)]],
                           uint group [[threadgroup_position_in_grid]],
                           uint lane [[thread_index_in_simdgroup]]) {
  uint row = group < split ? group : group - split;
  device const ushort *w = (group < split ? a : b) + row * 2048;
  float first = 0, second = 0;
  #pragma clang loop unroll_count(64)
  for (uint i = lane; i < 2048; i += 32) {
    float v = as_type<float>(uint(w[i]) << 16);
    first += v * x[i];
    second += v * x[2048 + i];
  }
  first = simd_sum(first);
  second = simd_sum(second);
  if (lane == 0) {
    device float *out = group < split ? ya : yb;
    out[row] = first;
    out[row + (group < split ? split : tail)] = second;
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
  // Share the maximum and exponentials across all eight SIMD groups.
  // Unroll the two remaining serial loops but keep each sum in order.
  threadgroup float maxima[8];
  float m = -INFINITY;
  for (int i = int(tid); i < length; i += 256) m = max(m, scores[i]);
  m = simd_max(m);
  if (!lane) maxima[simd] = m;
  threadgroup_barrier(mem_flags::mem_threadgroup);
  m = simd_max(maxima[lane & 7]);
  for (int i = int(tid); i < length; i += 256) scores[i] = fast::exp(scores[i] - m);
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if (!tid) {
    float denom = 0;
    #pragma clang loop unroll_count(16)
    for (int i = 0; i < length; i++) denom += scores[i];
    inv = denom == 0.0f ? 0.0f : 1.0f / denom;
  }
  threadgroup_barrier(mem_flags::mem_threadgroup);
  for (int i = int(tid); i < length; i += 256) scores[i] *= inv;
  threadgroup_barrier(mem_flags::mem_threadgroup);
  float result = 0;
  #pragma clang loop unroll_count(8)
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
  #pragma unroll
  for (uint i = 0; i < 8; i++) {
    float best = -INFINITY;
    for (uint j = 0; j < 8; j++) best = max(best, p[j]);
    best = simd_max(best);
    uint order = 0xffffffffu;
    for (uint j = 0; j < 8; j++) {
      if (p[j] == best) order = min(order, reverse_bits(lane + 32 * j));
    }
    uint winner = reverse_bits(simd_min(order));
    // Keep the eight candidates in registers across selections.
    for (uint j = 0; j < 8; j++)
      if (winner == lane + 32 * j) p[j] = -INFINITY;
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

// One SIMD group per head. Each lane owns both halves of a rotary
// pair and the six unrotated elements at the same stride. Write K and
// V directly to the final cache. During MTP the rotary position leads
// the KV position by one. A prime-only call has no query groups.
kernel void q4_prepare_attention(
    device const float *packed_q [[buffer(0)]],
    device const float *k [[buffer(1)]],
    device const float *v [[buffer(2)]],
    device const float *qn [[buffer(3)]],
    device const float *kn [[buffer(4)]],
    device const float *cosines [[buffer(5)]],
    device const float *sines [[buffer(6)]],
    device float *q [[buffer(7)]],
    device float *gate [[buffer(8)]],
    device float *kc [[buffer(9)]],
    device float *vc [[buffer(10)]],
    constant uint &pos [[buffer(11)]],
    constant uint &rotary [[buffer(12)]],
    constant float &eps [[buffer(13)]],
    constant uint &heads [[buffer(14)]],
    uint group [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_simdgroup]]) {
  uint token = group / heads;
  // 2 heads prime KV, 16 prepare a live query, 18 do both.
  uint h = group % heads + (heads == 16 ? 2 : 0);
  bool key = h < 2;
  uint cache = (pos + token) * 512 + h * 256 + lane;
  uint query = (token * 16 + h - 2) * 256;
  device const float *src = key ? k + token * 512 + h * 256 : packed_q + 2 * query;
  device const float *scale = key ? kn : qn;
  float sum = 0;
  #pragma clang loop unroll(disable)
  for (uint i = lane; i < 256; i += 32) sum += src[i] * src[i];
  float r = 1.0f / sqrt(simd_sum(sum) * (1.0f / 256.0f) + eps);
  uint angle = (rotary + token) * 32 + lane;
  float c = cosines[angle], s = sines[angle];
  float a = src[lane] * r * scale[lane];
  float b = src[32 + lane] * r * scale[32 + lane];
  device float *out = key ? kc + cache : q + query + lane;
  // Match partial_rope_neox. Multiply the high half before contraction.
  out[0] = fma(a, c, -b * s);
  out[32] = fma(a, s, b * c);
  for (uint i = 64; i < 256; i += 32)
    out[i] = src[i + lane] * r * scale[i + lane];
  if (key) {
    for (uint i = 0; i < 256; i += 32)
      vc[cache + i] = v[token * 512 + h * 256 + lane + i];
  } else {
    for (uint i = 0; i < 256; i += 32)
      gate[query + lane + i] = src[256 + lane + i];
  }
}

// Each thread owns eight channel values in a single residual stream.
// Keep them in registers between the update and RMSNorm. The stored
// residual is still needed by the following block and by the draft.
kernel void q4_inject_norm(device float *h [[buffer(0)]],
                           device const float *y [[buffer(1)]],
                           device const float *inj [[buffer(2)]],
                           device const float *w [[buffer(3)]],
                           device float *out [[buffer(4)]],
                           constant float &eps [[buffer(5)]],
                           uint group [[threadgroup_position_in_grid]],
                           uint tid [[thread_position_in_threadgroup]]) {
  threadgroup float partial[8];
  uint base = group * 2048 + tid;
  uint input = (group / 4) * 2048 + tid;
  float weight = 2.0f / (1.0f + exp(-inj[group] * 0.25f));
  float x[8], sum = 0;
  #pragma unroll
  for (uint j = 0; j < 8; j++) {
    x[j] = fma(y[input + 256 * j], weight, h[base + 256 * j]);
    h[base + 256 * j] = x[j];
    sum = fma(x[j], x[j], sum);
  }
  float sub = simd_sum(sum);
  if (!(tid & 31)) partial[tid / 32] = sub;
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if (tid < 32) {
    float total = simd_sum(tid < 8 ? partial[tid] : 0.0f);
    if (!tid) partial[0] = total;
  }
  threadgroup_barrier(mem_flags::mem_threadgroup);
  float r = 1.0f / sqrt(partial[0] / 2048.0f + eps);
  #pragma unroll
  for (uint j = 0; j < 8; j++)
    out[base + 256 * j] = x[j] * r * w[(group % 4) * 2048 + tid + 256 * j];
}
