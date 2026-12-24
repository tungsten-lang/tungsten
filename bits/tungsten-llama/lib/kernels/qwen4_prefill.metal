// Qwen 4 prompt processing. Buffers are token-major. The GDN state,
// convolution tails and KV cache have the same layout as in decode.
#include <metal_stdlib>
using namespace metal;

kernel void q4_embed(device const ushort *table [[buffer(0)]],
                     device const uint *ids [[buffer(1)]],
                     device float *h [[buffer(2)]],
                     uint i [[thread_position_in_grid]]) {
  h[i] = as_type<float>(uint(table[ids[i / 8192] * 2048 + i % 2048]) << 16);
}

// Each SIMD group visits one matrix row. Reuse each weight across
// several tokens without changing the per-lane dot product order.
// Keep TILE in sync with the dispatch count in Qwen4.forward.
constant uint TILE = 16;

kernel void q4_mx_prompt(device const uchar *w [[buffer(0)]],
                         device const uchar *scales [[buffer(1)]],
                         device const float *x [[buffer(2)]],
                         device float *y [[buffer(3)]],
                         constant uint &k [[buffer(4)]],
                         constant uint &rows [[buffer(5)]],
                         constant uint &count [[buffer(6)]],
                         uint tid [[thread_position_in_grid]]) {
  uint row = (tid / 32) % rows;
  uint start = (tid / 32) / rows * TILE;
  float v[TILE] = {};
  #pragma clang loop unroll(disable)
  for (uint i = tid % 32; i < k; i += 32) {
    uint p = row * k + i;
    uchar b = w[p];
    ushort bits = ushort((b & 127) << 7) | ushort((b & 128) << 8);
    float a = float(as_type<half>(bits)) * 256.0f;
    float scale = as_type<float>(uint(scales[p / 32]) << 23);
    #pragma unroll
    for (uint j = 0; j < TILE; j++)
      v[j] += x[min(start + j, count - 1) * k + i] * a * scale;
  }
  #pragma unroll
  for (uint j = 0; j < TILE; j++) {
    float sum = simd_sum(v[j]);
    if (tid % 32 == 0 && start + j < count) y[(start + j) * rows + row] = sum;
  }
}

kernel void q4_bf_prompt(device const ushort *w [[buffer(0)]],
                         device const float *x [[buffer(1)]],
                         device float *y [[buffer(2)]],
                         constant uint &rows [[buffer(3)]],
                         constant uint &count [[buffer(4)]],
                         uint tid [[thread_position_in_grid]]) {
  uint row = (tid / 32) % rows;
  uint start = (tid / 32) / rows * TILE;
  float v[TILE] = {};
  #pragma clang loop unroll(disable)
  for (uint i = tid % 32; i < 2048; i += 32) {
    float a = as_type<float>(uint(w[row * 2048 + i]) << 16);
    #pragma unroll
    for (uint j = 0; j < TILE; j++)
      v[j] += a * x[min(start + j, count - 1) * 2048 + i];
  }
  #pragma unroll
  for (uint j = 0; j < TILE; j++) {
    float sum = simd_sum(v[j]);
    if (tid % 32 == 0 && start + j < count) y[(start + j) * rows + row] = sum;
  }
}

// Four independent 2048-wide streams per token. Both reductions use
// the decode kernel's 256 threads and the same tree of eight SIMD sums.
inline float reduce_stream(float val, threadgroup float *partial, uint tid) {
  uint lane = tid % 32;
  float sum = simd_sum(val);
  if (lane == 0) partial[tid / 32] = sum;
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if (tid < 32) {
    float total = simd_sum(lane < 8 ? partial[lane] : 0.0f);
    if (lane == 0) partial[0] = total;
  }
  threadgroup_barrier(mem_flags::mem_threadgroup);
  return partial[0];
}

kernel void q4_norm(device const float *x [[buffer(0)]],
                    device const float *w [[buffer(1)]],
                    device float *out [[buffer(2)]],
                    constant float &eps [[buffer(3)]],
                    uint group [[threadgroup_position_in_grid]],
                    uint tid [[thread_position_in_threadgroup]]) {
  threadgroup float partial[8];
  uint base = group * 2048;
  float sum = 0;
  #pragma clang loop unroll(disable)
  for (uint i = tid; i < 2048; i += 256) {
    float a = x[base + i];
    sum += a * a;
  }
  float r = 1.0f / sqrt(reduce_stream(sum, partial, tid) / 2048.0f + eps);
  #pragma clang loop unroll(disable)
  for (uint i = tid; i < 2048; i += 256)
    out[base + i] = x[base + i] * r * w[(group % 4) * 2048 + i];
}

kernel void q4_mix(device const float *mix [[buffer(0)]],
                   device const float *normalized [[buffer(1)]],
                   device float *out [[buffer(2)]],
                   uint i [[thread_position_in_grid]]) {
  uint base = i / 2048 * 8192 + i % 2048;
  float acc = 0;
  #pragma clang loop unroll(disable)
  for (uint s = 0; s < 4; s++) {
    uint j = base + s * 2048;
    float g = 1.0f / (1.0f + exp(-mix[j]));
    acc += g * normalized[j];
  }
  out[i] = acc * 0.25f;
}

kernel void q4_inject(device float *h [[buffer(0)]],
                      device const float *y [[buffer(1)]],
                      device const float *inj [[buffer(2)]],
                      uint i [[thread_position_in_grid]]) {
  float w = 2.0f / (1.0f + exp(-inj[i / 2048] * 0.25f));
  h[i] += y[i / 8192 * 2048 + i % 2048] * w;
}

kernel void q4_ple_gate(device const float *k [[buffer(0)]],
                        device const float *q [[buffer(1)]],
                        device const float *v [[buffer(2)]],
                        device float *out [[buffer(3)]],
                        uint group [[threadgroup_position_in_grid]],
                        uint tid [[thread_position_in_threadgroup]]) {
  threadgroup float partial[8];
  uint base = group * 2048;
  float dot = 0;
  #pragma clang loop unroll(disable)
  for (uint i = tid; i < 2048; i += 256) dot += k[base + i] * q[base + i];
  float total = reduce_stream(dot, partial, tid) / sqrt(2048.0f);
  float mag = sqrt(max(fabs(total), 1.0e-6f));
  float gate = 1.0f / (1.0f + exp(total < 0 ? mag : -mag));
  #pragma clang loop unroll(disable)
  for (uint i = tid; i < 2048; i += 256)
    out[base + i] = gate * v[group / 4 * 2048 + i];
}

// A convolution can read directly from the complete chunk, including
// earlier rows that would have been shifted into the tail during decode.
inline float at_time(device const float *history, device const float *x,
                     int time, int tail, uint channel) {
  return time < 0 ? history[(tail + time) * 8192 + channel]
                  : x[time * 8192 + channel];
}

kernel void q4_ple_conv(device const float *weight [[buffer(0)]],
                        device const float *history [[buffer(1)]],
                        device const float *x [[buffer(2)]],
                        device const float *gate [[buffer(3)]],
                        device float *h [[buffer(4)]],
                        device float *next [[buffer(5)]],
                        constant int &count [[buffer(6)]],
                        device float *first [[buffer(7)]],
                        constant int &verify [[buffer(8)]],
                        device float *second [[buffer(9)]],
                        device float *third [[buffer(10)]],
                        uint i [[thread_position_in_grid]]) {
  uint c = i % 8192;
  int t = int(i / 8192);
  float s0 = at_time(history, x, t - 9, 9, c);
  float s3 = at_time(history, x, t - 6, 9, c);
  float s6 = at_time(history, x, t - 3, 9, c);
  float cur = x[i];
  device const float *w = weight + c * 4;
  float v = w[0] * s0 + w[1] * s3 + w[2] * s6 + w[3] * cur;
  float sig = 1.0f / (1.0f + exp(-v));
  h[i] += gate[i] + v * sig;
  // Neighboring timesteps read overlapping histories. Keep every
  // possible accepted prefix separate until the target chooses one.
  if (verify && t + 1 < count) {
    device float *dst = t == 0 ? first : (t == 1 ? second : third);
    for (int j = 0; j < 9; j++)
      dst[j * 8192 + c] = at_time(history, x, j + t - 8, 9, c);
  }
  for (int j = t; j < 9; j += count)
    next[j * 8192 + c] = at_time(history, x, count - 9 + j, 9, c);
}

kernel void q4_gdn_conv(device const float *weight [[buffer(0)]],
                        device float *history [[buffer(1)]],
                        device const float *x [[buffer(2)]],
                        device float *q [[buffer(3)]],
                        device float *k [[buffer(4)]],
                        device float *v [[buffer(5)]],
                        device float *next [[buffer(6)]],
                        constant int &count [[buffer(7)]],
                        constant int &verify [[buffer(8)]],
                        device float *second [[buffer(9)]],
                        device float *third [[buffer(10)]],
                        uint c [[thread_position_in_grid]]) {
  device const float *w = weight + 4 * c;
  float a = history[c], b = history[8192 + c], d = history[16384 + c];
  for (int t = 0; t < count; t++) {
    float cur = x[t * 8192 + c];
    float conv = w[0] * a + w[1] * b + w[2] * d + w[3] * cur;
    float y = conv * (1.0f / (1.0f + exp(-conv)));
    if (c < 2048) q[t * 2048 + c] = y;
    else if (c < 4096) k[t * 2048 + c - 2048] = y;
    else v[t * 4096 + c - 4096] = y;
    a = b;
    b = d;
    d = cur;
    // Each thread owns one channel and has read its entire input.
    if (verify && t + 1 < count) {
      device float *dst = t == 0 ? history : (t == 1 ? second : third);
      dst[c] = a;
      dst[8192 + c] = b;
      dst[16384 + c] = d;
    }
  }
  next[c] = a;
  next[8192 + c] = b;
  next[16384 + c] = d;
}

kernel void q4_gates(device const float *a [[buffer(0)]],
                     device const float *b [[buffer(1)]],
                     device const float *alog [[buffer(2)]],
                     device const float *bias [[buffer(3)]],
                     device float *g [[buffer(4)]],
                     device float *beta [[buffer(5)]],
                     constant uint &size [[buffer(6)]],
                     uint i [[thread_position_in_grid]]) {
  if (i >= size) return;
  float sp = log(1.0f + exp(a[i] + bias[i % 32]));
  g[i] = exp(-exp(alog[i % 32]) * sp);
  beta[i] = 1.0f / (1.0f + exp(-b[i]));
}

// A SIMD group owns a value channel. Keep its 128 state elements in
// registers for the entire chunk. Preserve the per-step reduction tree.
kernel void q4_delta(device const float *q [[buffer(0)]],
                     device const float *k [[buffer(1)]],
                     device const float *v [[buffer(2)]],
                     device const float *g [[buffer(3)]],
                     device const float *beta [[buffer(4)]],
                     device float *prev [[buffer(5)]],
                     device float *out [[buffer(6)]],
                     device float *next [[buffer(7)]],
                     constant uint &count [[buffer(8)]],
                     constant int &verify [[buffer(9)]],
                     device float *second [[buffer(10)]],
                     device float *third [[buffer(11)]],
                     uint tid [[thread_position_in_grid]]) {
  uint channel = tid / 32;
  uint head = channel / 128;
  uint lane = tid % 32;
  float s[4];
  for (uint i = 0; i < 4; i++) s[i] = prev[4 * tid + i];
  for (uint t = 0; t < count; t++) {
    uint h = t * 32 + head;
    uint offset = t * 2048 + (head / 2) * 128 + lane * 4;
    uint value = t * 4096 + channel;
    float mem = 0;
    for (uint i = 0; i < 4; i++) {
      s[i] *= g[h];
      mem += s[i] * k[offset + i];
    }
    float delta = (v[value] - simd_sum(mem)) * beta[h];
    float y = 0;
    for (uint i = 0; i < 4; i++) {
      s[i] += k[offset + i] * delta;
      y += s[i] * q[offset + i];
    }
    float result = simd_sum(y);
    if (lane == 0) out[value] = result;
    // Disjoint slices. A rejected draft selects this slot directly.
    // Mode 2 is a single proposal. Save the first rank-one update
    // instead of overwriting the input with 524,288 floats. Each key
    // serves two heads, so only the first channel of the even head
    // writes it. Both candidate states use the same original input.
    if (verify == 2 && t == 0) {
      if (channel % 256 == 0) {
        for (uint i = 0; i < 4; i++) second[offset + i] = k[offset + i];
      }
      if (!lane) {
        second[2048 + channel] = delta;
        if (channel % 128 == 0) second[6144 + head] = g[head];
      }
    } else if (verify && t + 1 < count) {
      device float *dst = t == 0 ? prev : (t == 1 ? second : third);
      for (uint i = 0; i < 4; i++) dst[4 * tid + i] = s[i];
    }
  }
  for (uint i = 0; i < 4; i++) next[4 * tid + i] = s[i];
}

// On a miss restore only the first row. Preserve the rounded decay
// before the multiply-add, exactly as in q4_delta above.
kernel void q4_replay_delta(device float *state [[buffer(0)]],
                            device const float *update [[buffer(1)]],
                            uint tid [[thread_position_in_grid]]) {
  uint channel = tid / 32, head = channel / 128;
  uint offset = (head / 2) * 128 + (tid % 32) * 4;
  float g = update[6144 + head], delta = update[2048 + channel];
  for (uint i = 0; i < 4; i++) {
    float decayed = state[4 * tid + i] * g;
    state[4 * tid + i] = fma(update[offset + i], delta, decayed);
  }
}

kernel void q4_rope(device float *x [[buffer(0)]],
                    device const float *cosines [[buffer(1)]],
                    device const float *sines [[buffer(2)]],
                    constant uint &heads [[buffer(3)]],
                    constant uint &size [[buffer(4)]],
                    uint tid [[thread_position_in_grid]]) {
  if (tid >= size) return;
  uint head = tid / 32;
  uint i = head * 256 + tid % 32;
  uint j = head / heads * 32 + tid % 32;
  float a = x[i], b = x[i + 32];
  x[i] = a * cosines[j] - b * sines[j];
  x[i + 32] = a * sines[j] + b * cosines[j];
}

kernel void q4_combine(device const float *routed [[buffer(0)]],
                       device const float *scores [[buffer(1)]],
                       device const float *shared_y [[buffer(2)]],
                       device const float *gate [[buffer(3)]],
                       device float *y [[buffer(4)]],
                       uint i [[thread_position_in_grid]]) {
  uint token = i / 2048;
  float acc = 0;
  // Match the decode kernel's runtime-length sum, including rounding.
  #pragma clang loop unroll(disable)
  for (uint j = 0; j < 8; j++) {
    uint slot = token * 8 + j;
    acc += scores[slot] * routed[slot * 2048 + i % 2048];
  }
  float g = 1.0f / (1.0f + exp(-gate[token]));
  y[i] = acc + g * shared_y[i];
}

// Stable rank of each (token, selected expert) pair in expert order.
// Only the scheduling order changes. Outputs stay in original slot order.
kernel void q4_order(device const int *ids [[buffer(0)]],
                     device uint *order [[buffer(1)]],
                     constant uint &count [[buffer(2)]],
                     uint i [[thread_position_in_grid]]) {
  if (i >= count) return;
  // Up to 128 tokens times eight slots fit in the low ten bits.
  // Encode a tile length on its first entry and zero on its followers.
  uint rank = 0, before = 0, remaining = 0;
  for (uint j = 0; j < count; j++) {
    bool same = ids[j] == ids[i];
    before += uint(same && j < i);
    remaining += uint(same && j >= i);
    rank += uint(ids[j] < ids[i]);
  }
  uint rows = (before & 3u) == 0 ? min(remaining, 4u) : 0;
  order[rank + before] = (rows << 10) | i;
}
