// conv_net.metal: the kernels of conv_net.w. Activations are planar slices of four channels: value[n][slice][y][x] is a float4.
// A 3x3 weight is a float4x4 for each (out slice, in slice, tap): column j is input channel j.
#include <metal_stdlib>
using namespace metal;

struct Shape { int w, h, ic, oc; int n, add, a, b; };   // sizes of one conv or resample; ic, oc count slices; add: 1 = add to what is there

inline uint cn_hash(uint x) { x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16; return x; }
inline float cn_unit(uint x) { return (float(cn_hash(x) >> 8) + 0.5) / 16777216.0; }
inline float cn_gauss(uint x) { return sqrt(-2.0 * log(cn_unit(x))) * cos(6.2831853 * cn_unit(x ^ 0x9e3779b9u)); }

kernel void cn_init(device float* p [[buffer(0)]], constant uint& seed [[buffer(1)]], constant float& std [[buffer(2)]], uint i [[thread_position_in_grid]]) { p[i] = std * cn_gauss(cn_hash(seed) + i * 2654435761u); }

// 3x3, zero padding. Also the gradient with respect to the input, when W is the transposed weight (cn_transpose)
kernel void cn_conv(device const float4* x [[buffer(0)]], device const float4x4* W [[buffer(1)]], device const float4* bias [[buffer(2)]], device float4* z [[buffer(3)]], constant Shape& S [[buffer(4)]], uint i [[thread_position_in_grid]]) {
  int px = int(i) % S.w, t = int(i) / S.w, py = t % S.h; t /= S.h; int oc = t % S.oc, n = t / S.oc; int area = S.w * S.h; float4 acc = S.b ? bias[oc] : float4(0);
  device const float4* base = x + n * S.ic * area + py * S.w + px; device const float4x4* w = W + oc * S.ic * 9; bool in = px > 0 && py > 0 && px < S.w - 1 && py < S.h - 1;
  if (in) for (int ic = 0; ic < S.ic; ic++) { device const float4* c = base + ic * area; device const float4* u = c - S.w; device const float4* d = c + S.w;
      acc += w[0] * u[-1] + w[1] * u[0] + w[2] * u[1] + w[3] * c[-1] + w[4] * c[0] + w[5] * c[1] + w[6] * d[-1] + w[7] * d[0] + w[8] * d[1]; w += 9; }
  else for (int ic = 0; ic < S.ic; ic++) { device const float4* c = base + ic * area; for (int k = 0; k < 9; k++) { int dx = k % 3 - 1, dy = k / 3 - 1; int qx = px + dx, qy = py + dy; if (qx < 0 || qy < 0 || qx >= S.w || qy >= S.h) continue; acc += w[k] * c[dy * S.w + dx]; } w += 9; }
  z[i] = S.add ? z[i] + acc : acc;
}
kernel void cn_transpose(device const float4x4* W [[buffer(0)]], device float4x4* T [[buffer(1)]], constant Shape& S [[buffer(2)]], uint i [[thread_position_in_grid]]) {
  int k = int(i) % 9, t = int(i) / 9, ic = t % S.ic, oc = t / S.ic; T[(ic * S.oc + oc) * 9 + 8 - k] = transpose(W[i]);
}
// weight gradient, one image at a time (part), then summed over the batch
kernel void cn_wgrad(device const float4* x [[buffer(0)]], device const float4* g [[buffer(1)]], device float4x4* part [[buffer(2)]], constant Shape& S [[buffer(3)]], uint i [[thread_position_in_grid]]) {
  int n = int(i) % S.n, t = int(i) / S.n, k = t % 9; t /= 9; int ic = t % S.ic, oc = t / S.ic; int dx = k % 3 - 1, dy = k / 3 - 1, area = S.w * S.h; device const float4* a = x + (n * S.ic + ic) * area; device const float4* b = g + (n * S.oc + oc) * area;
  float4x4 M = float4x4(0); int x0 = max(0, -dx), x1 = min(S.w, S.w - dx), y0 = max(0, -dy), y1 = min(S.h, S.h - dy);
  for (int y = y0; y < y1; y++) { device const float4* ar = a + (y + dy) * S.w + dx; device const float4* br = b + y * S.w; for (int q = x0; q < x1; q++) { float4 u = ar[q], v = br[q]; M[0] += v * u.x; M[1] += v * u.y; M[2] += v * u.z; M[3] += v * u.w; } }
  part[i] = M;
}
kernel void cn_wsum(device const float4x4* part [[buffer(0)]], device float4x4* d [[buffer(1)]], constant Shape& S [[buffer(2)]], uint i [[thread_position_in_grid]]) { float4x4 M = part[i * S.n]; for (int n = 1; n < S.n; n++) M += part[int(i) * S.n + n]; d[i] = M; }
kernel void cn_brow(device const float4* g [[buffer(0)]], device float4* part [[buffer(1)]], constant Shape& S [[buffer(2)]], uint i [[thread_position_in_grid]]) { float4 a = 0; device const float4* r = g + int(i) * S.w; for (int x = 0; x < S.w; x++) a += r[x]; part[i] = a; }
kernel void cn_bsum(device const float4* part [[buffer(0)]], device float4* d [[buffer(1)]], constant Shape& S [[buffer(2)]], uint i [[thread_position_in_grid]]) { float4 a = 0; for (int n = 0; n < S.n; n++) for (int y = 0; y < S.h; y++) a += part[(n * S.oc + int(i)) * S.h + y]; d[i] = a; }

kernel void cn_silu(device const float4* x [[buffer(0)]], device float4* z [[buffer(1)]], uint i [[thread_position_in_grid]]) { float4 v = x[i]; z[i] = v / (1.0 + exp(-v)); }
kernel void cn_silu_back(device const float4* x [[buffer(0)]], device const float4* g [[buffer(1)]], device float4* d [[buffer(2)]], constant int& add [[buffer(3)]], uint i [[thread_position_in_grid]]) { float4 v = x[i], s = 1.0 / (1.0 + exp(-v)); float4 r = g[i] * s * (1.0 + v * (1.0 - s)); d[i] = add ? d[i] + r : r; }
kernel void cn_add(device const float4* a [[buffer(0)]], device const float4* b [[buffer(1)]], device float4* z [[buffer(2)]], uint i [[thread_position_in_grid]]) { z[i] = a[i] + b[i]; }
kernel void cn_pass(device const float4* g [[buffer(0)]], device float4* d [[buffer(1)]], constant int& add [[buffer(2)]], uint i [[thread_position_in_grid]]) { d[i] = add ? d[i] + g[i] : g[i]; }
// halve (mean of 2x2) and double (repeat); each is the other's gradient, up to the factor S.a / S.b. S.w, S.h: the SMALL size; S.oc: slices x batch
kernel void cn_half(device const float4* x [[buffer(0)]], device float4* z [[buffer(1)]], constant Shape& S [[buffer(2)]], uint i [[thread_position_in_grid]]) {
  int px = int(i) % S.w, t = int(i) / S.w, py = t % S.h, c = t / S.h; device const float4* r = x + c * S.w * S.h * 4 + (py * 2) * S.w * 2 + px * 2; float4 v = (r[0] + r[1] + r[S.w * 2] + r[S.w * 2 + 1]) * (float(S.a) / float(S.b)); z[i] = S.add ? z[i] + v : v;
}
kernel void cn_double(device const float4* x [[buffer(0)]], device float4* z [[buffer(1)]], constant Shape& S [[buffer(2)]], uint i [[thread_position_in_grid]]) {
  int bw = S.w * 2, px = int(i) % bw, t = int(i) / bw, py = t % (S.h * 2), c = t / (S.h * 2); float4 v = x[(c * S.h + py / 2) * S.w + px / 2] * (float(S.a) / float(S.b)); z[i] = S.add ? z[i] + v : v;
}
// the length of the whole gradient: squares summed by the thousand, then one factor that brings it down to the limit
kernel void cn_square(device const float* g [[buffer(0)]], device float* part [[buffer(1)]], constant int& n [[buffer(2)]], constant int& at [[buffer(3)]], uint i [[thread_position_in_grid]]) { float s = 0; int a = int(i) * 1024, b = min(a + 1024, n); for (int j = a; j < b; j++) s += g[j] * g[j]; part[at + int(i)] = s; }
kernel void cn_clip(device const float* part [[buffer(0)]], device float* clip [[buffer(1)]], constant int& n [[buffer(2)]], constant float& limit [[buffer(3)]], uint i [[thread_position_in_grid]]) { float s = 0; for (int j = 0; j < n; j++) s += part[j]; s = sqrt(s); clip[0] = s > limit ? limit / s : (s >= 0.0 ? 1.0 : 0.0); clip[1] = s; }   // a gradient that is not a number changes nothing
kernel void cn_adam(device float* p [[buffer(0)]], device const float* g [[buffer(1)]], device float* m [[buffer(2)]], device float* v [[buffer(3)]], device float* e [[buffer(4)]], constant float4& K [[buffer(5)]], constant float& ema [[buffer(6)]], device const float* clip [[buffer(7)]], uint i [[thread_position_in_grid]]) {   // K: lr, 1/(1-b1^t), 1/(1-b2^t), eps
  float d = g[i] * clip[0]; m[i] = 0.9 * m[i] + 0.1 * d; v[i] = 0.99 * v[i] + 0.01 * d * d; p[i] -= K.x * (m[i] * K.y) / (sqrt(v[i] * K.z) + K.w); e[i] = ema * e[i] + (1.0 - ema) * p[i];
}
kernel void cn_copy(device const float* a [[buffer(0)]], device float* b [[buffer(1)]], uint i [[thread_position_in_grid]]) { b[i] = a[i]; }
