// Decode and two-token verification. Each SIMD group finishes a
// gate/up pair, so activations are read once and only the gated result
// goes to device memory. Per token, groups 4096..4607 handle the shared expert.
#include <metal_stdlib>
using namespace metal;

inline float e4m3(uchar b) {
  ushort v = ushort((b & 127) << 7) | ushort((b & 128) << 8);
  return float(as_type<half>(v)) * 256.0f;
}

// Spread both E2M1 nibbles into a half2. The first product places
// two copies of the byte at bits 9 and 21, the second at 12 and 24.
// The masks keep the magnitude fields and the two signs respectively.
// Both halves still need the same power-of-two exponent correction.
inline float2 nv_pair(uchar b) {
  uint mag = (uint(b) * 0x00200200u) & 0x0e000e00u;
  uint sign = (uint(b) * 0x01001000u) & 0x80008000u;
  return float2(as_type<half2>(mag | sign));
}

// Spell out both rounded multiply-adds. Sharing a nibble pair between
// two inputs otherwise lets the compiler contract different operands.
inline float nv_mac(float sum, float2 x, uchar b, uchar scale) {
  float2 v = nv_pair(b);
  return fma(fma(v.y, x.y, v.x * x.x), e4m3(scale) * 16384.0f, sum);
}

inline float mx(device const uchar *w, device const uchar *s, uint i, float x) {
  return x * e4m3(w[i]) * as_type<float>(uint(s[i / 32]) << 23);
}

// When both tokens select an expert, let the first SIMD group process
// both inputs against the same block of packed weights.
inline uint other_slot(device const int *ids, uint token, uint expert, uint lane) {
  uint base = (1 - token) * 8;
  uint candidate = base + (lane & 7);
  return simd_min(uint(ids[candidate]) == expert ? candidate : 16u);
}

// Specialize before entering the dot product. Non-overlapping
// experts only need two accumulators and one activation vector.
template <bool Both>
inline void gate_rows(device const uchar *w, device const uchar *sc,
                      device const float2 *x, uint offset, uint lane,
                      thread float &g, thread float &u,
                      thread float &g2, thread float &u2) {
  #pragma clang loop unroll_count(4)
  for (uint i = lane; i < 1024; i += 32) {
    float2 a = x[i];
    uint p = offset + i;
    uchar b_g = w[p];
    g = nv_mac(g, a, b_g, sc[p / 8]);
    uint up_offset = p + 512 * 1024;
    uchar b_u = w[up_offset];
    u = nv_mac(u, a, b_u, sc[up_offset / 8]);
    if (Both) {
      float2 c = x[1024 + i];
      g2 = nv_mac(g2, c, b_g, sc[p / 8]);
      u2 = nv_mac(u2, c, b_u, sc[up_offset / 8]);
    }
  }
}

kernel void q4_gate_up(device const uchar *w [[buffer(0)]],
                       device const uchar *sc [[buffer(1)]],
                       device const float *gs [[buffer(2)]],
                       device const int *ids [[buffer(3)]],
                       device const float *x [[buffer(4)]],
                       device float *mid [[buffer(5)]],
                       device const uchar *gate [[buffer(6)]],
                       device const uchar *gsc [[buffer(7)]],
                       device const uchar *up [[buffer(8)]],
                       device const uchar *usc [[buffer(9)]],
                       device float *hidden [[buffer(10)]],
                       constant uint &paired [[buffer(11)]],
                       uint tid [[thread_position_in_grid]]) {
  uint row = tid / 32, lane = tid % 32;
  uint token = row / 4608;
  row %= 4608;
  x += token * 2048;
  mid += token * 4096;
  hidden += token * 512;
  float g = 0, u = 0;
  if (row < 4096) {
    uint expert = ids[token * 8 + row / 512];
    uint other = paired ? other_slot(ids, token, expert, lane) : 16;
    if (token && other < 16) return;
    float g2 = 0, u2 = 0;
    uint offset = (expert * 1024 + row % 512) * 1024;
    device const float2 *input = (device const float2 *)x;
    if (other < 16)
      gate_rows<true>(w, sc, input, offset, lane, g, u, g2, u2);
    else
      gate_rows<false>(w, sc, input, offset, lane, g, u, g2, u2);
    if (other < 16) {
      g2 = simd_sum(g2) * gs[expert];
      u2 = simd_sum(u2) * gs[expert];
      if (!lane) mid[other * 512 + row % 512] = g2 / (1.0f + exp(-g2)) * u2;
    }
    g = simd_sum(g) * gs[expert];
    u = simd_sum(u) * gs[expert];
    if (!lane) mid[row] = g / (1.0f + exp(-g)) * u;
  } else {
    if (paired && token) return;
    row -= 4096;
    float g1 = 0, u1 = 0;
    #pragma clang loop unroll_count(2)
    for (uint i = lane; i < 2048; i += 32) {
      uint p = row * 2048 + i;
      g += mx(gate, gsc, p, x[i]);
      u += mx(up, usc, p, x[i]);
      if (paired) {
        g1 += mx(gate, gsc, p, x[2048 + i]);
        u1 += mx(up, usc, p, x[2048 + i]);
      }
    }
    g = simd_sum(g);
    u = simd_sum(u);
    if (paired) {
      g1 = simd_sum(g1);
      u1 = simd_sum(u1);
      if (!lane) hidden[row + 512] = (g1 * (1.0f / (1.0f + exp(-g1)))) * u1;
    }
    if (!lane) hidden[row] = (g * (1.0f / (1.0f + exp(-g)))) * u;
  }
}

// Each SIMD group writes two output channels. No synchronization
// between the routed and shared experts is needed until the reduction.
kernel void q4_down(device const uchar *w [[buffer(0)]],
                    device const uchar *sc [[buffer(1)]],
                    device const float *gs [[buffer(2)]],
                    device const int *ids [[buffer(3)]],
                    device const float2 *mid [[buffer(4)]],
                    device float *out [[buffer(5)]],
                    device const uchar *sw [[buffer(6)]],
                    device const uchar *ss [[buffer(7)]],
                    device const float *hidden [[buffer(8)]],
                    device float *shared [[buffer(9)]],
                    constant uint &paired [[buffer(10)]],
                    uint tid [[thread_position_in_grid]]) {
  uint row = tid / 32 * 2, lane = tid % 32;
  uint token = row / 18432;
  row %= 18432;
  mid += token * 2048;
  out += token * 16384;
  hidden += token * 512;
  shared += token * 2048;
  float a = 0, b = 0;
  if (row < 16384) {
    uint slot = row / 2048;
    uint expert = ids[token * 8 + slot];
    uint other = paired ? other_slot(ids, token, expert, lane) : 16;
    if (token && other < 16) return;
    float a2 = 0, b2 = 0;
    uint offset = (expert * 2048 + row % 2048) * 256;
    #pragma clang loop unroll_count(2)
    for (uint i = lane; i < 256; i += 32) {
      float2 x = mid[slot * 256 + i];
      uint p = offset + i;
      uchar b_a = w[p];
      a = nv_mac(a, x, b_a, sc[p / 8]);
      uchar b_b = w[p + 256];
      b = nv_mac(b, x, b_b, sc[p / 8 + 32]);
      if (other < 16) {
        float2 c = mid[other * 256 + i];
        a2 = nv_mac(a2, c, b_a, sc[p / 8]);
        b2 = nv_mac(b2, c, b_b, sc[p / 8 + 32]);
      }
    }
    if (other < 16) {
      a2 = simd_sum(a2) * gs[expert];
      b2 = simd_sum(b2) * gs[expert];
      if (!lane) {
        out[other * 2048 + row % 2048] = a2;
        out[other * 2048 + row % 2048 + 1] = b2;
      }
    }
    a = simd_sum(a) * gs[expert];
    b = simd_sum(b) * gs[expert];
    if (!lane) {
      out[row] = a;
      out[row + 1] = b;
    }
  } else {
    if (paired && token) return;
    row -= 16384;
    float a1 = 0, b1 = 0;
    #pragma clang loop unroll_count(2)
    for (uint i = lane; i < 512; i += 32) {
      uint p = row * 512 + i;
      a += mx(sw, ss, p, hidden[i]);
      b += mx(sw, ss, p + 512, hidden[i]);
      if (paired) {
        a1 += mx(sw, ss, p, hidden[512 + i]);
        b1 += mx(sw, ss, p + 512, hidden[512 + i]);
      }
    }
    a = simd_sum(a);
    b = simd_sum(b);
    if (paired) {
      a1 = simd_sum(a1);
      b1 = simd_sum(b1);
      if (!lane) {
        shared[row + 2048] = a1;
        shared[row + 2049] = b1;
      }
    }
    if (!lane) {
      shared[row] = a;
      shared[row + 1] = b;
    }
  }
}

// Combine 4 stream projections without writing the 8192 raw gate logits.
kernel void q4_hc_up(device const uchar *w [[buffer(0)]],
                     device const uchar *s [[buffer(1)]],
                     device const float *low [[buffer(2)]],
                     device const float *norm [[buffer(3)]],
                     device float *x [[buffer(4)]],
                     uint tid [[thread_position_in_grid]]) {
  uint row = tid / 32, lane = tid % 32;
  uint token = row / 2048;
  row %= 2048;
  low += token * 256;
  norm += token * 8192;
  x += token * 2048;
  float v[4] = {};
  #pragma clang loop unroll_count(4)
  for (uint i = lane; i < 256; i += 32) {
    #pragma unroll
    for (uint j = 0; j < 4; j++)
      v[j] += mx(w, s, (row + j * 2048) * 256 + i, low[i]);
  }
  for (uint j = 0; j < 4; j++) v[j] = simd_sum(v[j]);
  if (!lane) {
    float acc = 0;
    #pragma clang loop unroll(disable)
    for (uint j = 0; j < 4; j++)
      acc += (1.0f / (1.0f + exp(-v[j]))) * norm[row + j * 2048];
    x[row] = acc * 0.25f;
  }
}

// Independent work in a single launch, 16 Q heads, 16 K heads,
// and 32 scalar pairs for the GatedDeltaNet update.
kernel void q4_controls(device float *q [[buffer(0)]],
                        device float *k [[buffer(1)]],
                        device const float *a [[buffer(2)]],
                        device const float *b [[buffer(3)]],
                        device const float *alog [[buffer(4)]],
                        device const float *bias [[buffer(5)]],
                        device float *g [[buffer(6)]],
                        device float *beta [[buffer(7)]],
                        constant float &eps [[buffer(8)]],
                        device const float *qs [[buffer(9)]],
                        device const float *ks [[buffer(10)]],
                        constant float &inv [[buffer(11)]],
                        uint h [[threadgroup_position_in_grid]],
                        uint lane [[thread_index_in_simdgroup]]) {
  uint token = h / 33;
  h %= 33;
  q += token * 2048;
  k += token * 2048;
  a += token * 32;
  b += token * 32;
  g += token * 32;
  beta += token * 32;
  if (h == 32) {
    float sp = log(1.0f + exp(a[lane] + bias[lane]));
    g[lane] = exp(-exp(alog[lane]) * sp);
    beta[lane] = 1.0f / (1.0f + exp(-b[lane]));
    return;
  }
  device float *x = (h < 16 ? q : k) + (h % 16) * 128;
  float sum = 0;
  #pragma clang loop unroll(disable)
  for (uint i = lane; i < 128; i += 32) sum += x[i] * x[i];
  float r = 1.0f / sqrt(simd_sum(sum) * inv + eps);
  device const float *scale = h < 16 ? qs : ks;
  for (uint i = lane; i < 128; i += 32) x[i] = x[i] * r * scale[i];
}

// Process all four residual streams for a pair of tokens. Both use
// the same packed matrix and the single-token order of all reductions.
kernel void q4_hc_up_two(device const uchar *w [[buffer(0)]],
                         device const uchar *s [[buffer(1)]],
                         device const float *low [[buffer(2)]],
                         device const float *norm [[buffer(3)]],
                         device float *x [[buffer(4)]],
                         uint tid [[thread_position_in_grid]]) {
  uint row = tid / 32, lane = tid % 32;
  float a[4] = {}, b[4] = {};
  #pragma clang loop unroll_count(4)
  for (uint i = lane; i < 256; i += 32) {
    #pragma unroll
    for (uint j = 0; j < 4; j++) {
      uint p = (row + j * 2048) * 256 + i;
      a[j] += mx(w, s, p, low[i]);
      b[j] += mx(w, s, p, low[i + 256]);
    }
  }
  for (uint j = 0; j < 4; j++) {
    a[j] = simd_sum(a[j]);
    b[j] = simd_sum(b[j]);
  }
  if (!lane) {
    float y = 0, z = 0;
    #pragma clang loop unroll(disable)
    for (uint j = 0; j < 4; j++) {
      y += (1.0f / (1.0f + exp(-a[j]))) * norm[row + j * 2048];
      z += (1.0f / (1.0f + exp(-b[j]))) * norm[row + j * 2048 + 8192];
    }
    x[row] = y * 0.25f;
    x[2048 + row] = z * 0.25f;
  }
}

// Preserve integer token IDs between consecutive GPU passes.
kernel void q4_append_id(device const int *id [[buffer(0)]],
                         device int *tokens [[buffer(1)]],
                         constant uint &offset [[buffer(2)]]) {
  tokens[offset] = id[0];
}

// The first target row is valid even after a rejected guess. Keep the
// best ID in each 32-word block of its long tail, plus every special ID.
// These scores only propose candidates. The target always scans all rows.
kernel void q4_draft_tail(device const uchar *w [[buffer(0)]],
                          device const uchar *s [[buffer(1)]],
                          device const float *x [[buffer(2)]],
                          device const float *prior [[buffer(3)]],
                          device float *logits [[buffer(4)]],
                          device uint *ids [[buffer(5)]],
                          constant uint &prefix [[buffer(6)]],
                          constant uint &blocks [[buffer(7)]],
                          uint tid [[thread_position_in_grid]]) {
  uint i = tid / 32, lane = tid % 32;
  uint row;
  if (i < blocks) {
    uint first = prefix + i * 32;
    float v = prior[first + lane];
    float best = simd_max(v);
    uint offset = simd_min(v == best ? lane : 32u);
    row = first + min(offset, 31u);
  } else {
    row = prefix + blocks * 32 + (i - blocks);
  }
  float dot = 0;
  #pragma clang loop unroll_count(4)
  for (uint c = lane; c < 2048; c += 32)
    dot += mx(w, s, row * 2048 + c, x[c]);
  float sum = simd_sum(dot);
  if (!lane) {
    ids[i] = row;
    logits[prefix + i] = sum;
  }
}

kernel void q4_draft_id(device const uint *choice [[buffer(0)]],
                        device const uint *ids [[buffer(1)]],
                        device uint *out [[buffer(2)]],
                        constant uint &prefix [[buffer(3)]]) {
  uint i = choice[0];
  out[0] = i < prefix ? i : ids[i - prefix];
}

// Keep the acceptance decision on the GPU. Both keys are already in
// the cache, but only the live query needs a projection and attention.
// Its rotary position equals the visible KV length in the draft layer.
kernel void q4_select_ahead(device const uint *target [[buffer(0)]],
                            device const uint *tokens [[buffer(1)]],
                            device const float *streams [[buffer(2)]],
                            device float *selected [[buffer(3)]],
                            device uint *next [[buffer(4)]],
                            device const float *x [[buffer(5)]],
                            device float *live_x [[buffer(6)]],
                            device const float *inj [[buffer(7)]],
                            device float *live_inj [[buffer(8)]],
                            device uint *length [[buffer(9)]],
                            constant uint &first [[buffer(10)]],
                            uint i [[thread_position_in_grid]]) {
  uint hit = uint(target[0] == tokens[1]);
  selected[i] = streams[hit * 8192 + i];
  if (i < 2048) live_x[i] = x[hit * 2048 + i];
  if (i < 4) live_inj[i] = inj[hit * 4 + i];
  if (!i) {
    next[0] = target[hit];
    length[0] = first + hit;
  }
}

template <bool Both>
inline float2 down_row(device const uchar *w, device const uchar *sc,
                       device const float2 *mid, uint base, uint lane,
                       uint slot, uint other) {
  float a = 0, b = 0;
  #pragma unroll
  for (uint i = lane; i < 256; i += 32) {
    uchar packed = w[base + i], scale = sc[(base + i) / 8];
    a = nv_mac(a, mid[slot * 256 + i], packed, scale);
    if (Both)
      b = nv_mac(b, mid[other * 256 + i], packed, scale);
  }
  return float2(a, b);
}

// One threadgroup owns an output channel for both verification rows.
// Eight SIMD groups compute the routed experts and the ninth computes
// the shared expert. Publish only the final two floats to device memory.
// An expert in both lists has one writer, at its first occurrence.
kernel void q4_down_pair(device const uchar *w [[buffer(0)]],
                         device const uchar *sc [[buffer(1)]],
                         device const float *gs [[buffer(2)]],
                         device const int *ids [[buffer(3)]],
                         device const float2 *mid [[buffer(4)]],
                         device const uchar *sw [[buffer(5)]],
                         device const uchar *ss [[buffer(6)]],
                         device const float *hidden [[buffer(7)]],
                         device const float *scores [[buffer(8)]],
                         device const float *gate [[buffer(9)]],
                         device float *out [[buffer(10)]],
                         uint row [[threadgroup_position_in_grid]],
                         uint simd [[simdgroup_index_in_threadgroup]],
                         uint lane [[thread_index_in_simdgroup]]) {
  threadgroup float values[18];
  if (simd < 8) {
    #pragma unroll
    for (uint token = 0; token < 2; token++) {
      uint slot = token * 8 + simd;
      uint expert = ids[slot];
      uint other = other_slot(ids, token, expert, lane);
      if (!token || other == 16) {
        uint base = (expert * 2048 + row) * 256;
        float2 dots = other < 16
            ? down_row<true>(w, sc, mid, base, lane, slot, other)
            : down_row<false>(w, sc, mid, base, lane, slot, other);
        float a = simd_sum(dots.x) * gs[expert];
        if (!lane) values[slot] = a;
        if (other < 16) {
          float b = simd_sum(dots.y) * gs[expert];
          if (!lane) values[other] = b;
        }
      }
    }
  } else {
    float a = 0, b = 0;
    #pragma clang loop unroll_count(8)
    for (uint i = lane; i < 512; i += 32) {
      uint p = row * 512 + i;
      a += mx(sw, ss, p, hidden[i]);
      b += mx(sw, ss, p, hidden[512 + i]);
    }
    a = simd_sum(a);
    b = simd_sum(b);
    if (!lane) {
      values[16] = a;
      values[17] = b;
    }
  }
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if (!simd && lane < 2) {
    float sum = 0;
    #pragma clang loop unroll(disable)
    for (uint j = 0; j < 8; j++) {
      uint slot = lane * 8 + j;
      sum += scores[slot] * values[slot];
    }
    float g = 1.0f / (1.0f + exp(-gate[lane]));
    out[lane * 2048 + row] = sum + g * values[16 + lane];
  }
}
