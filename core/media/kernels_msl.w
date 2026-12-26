# core/media/kernels_msl — GENERATED from core/media/kernels.w by
# scripts/gen-media-kernels.sh. Do not edit: change the `@gpu fn` source and
# run the script (its --check mode compares the two).

-> media_kernels_msl
  <<~MSL
    // Tungsten @gpu kernel output — do not edit by hand
    #include <metal_stdlib>
    #include <metal_simdgroup_matrix>
    using namespace metal;

    // Threadgroup-wide reductions across up to 1024 threads (32 simdgroups).
    inline float __tg_sum_f32(float v, threadgroup float *s, uint sl, uint si, uint n_simds) {
      float sm = simd_sum(v);
      if (sl == 0) { s[si] = sm; }
      threadgroup_barrier(mem_flags::mem_threadgroup);
      float partial = (sl < n_simds) ? s[sl] : 0.0f;
      float total = (si == 0) ? simd_sum(partial) : 0.0f;
      if (si == 0 && sl == 0) { s[0] = total; }
      threadgroup_barrier(mem_flags::mem_threadgroup);
      return s[0];
    }
    inline float __tg_max_f32(float v, threadgroup float *s, uint sl, uint si, uint n_simds) {
      float sm = simd_max(v);
      if (sl == 0) { s[si] = sm; }
      threadgroup_barrier(mem_flags::mem_threadgroup);
      float partial = (sl < n_simds) ? s[sl] : -INFINITY;
      float total = (si == 0) ? simd_max(partial) : -INFINITY;
      if (si == 0 && sl == 0) { s[0] = total; }
      threadgroup_barrier(mem_flags::mem_threadgroup);
      return s[0];
    }
    inline int __tg_min_i32(int v, threadgroup int *s, uint sl, uint si, uint n_simds) {
      int sm = simd_min(v);
      if (sl == 0) { s[si] = sm; }
      threadgroup_barrier(mem_flags::mem_threadgroup);
      int partial = (sl < n_simds) ? s[sl] : INT_MAX;
      int total = (si == 0) ? simd_min(partial) : INT_MAX;
      if (si == 0 && sl == 0) { s[0] = total; }
      threadgroup_barrier(mem_flags::mem_threadgroup);
      return s[0];
    }

    uint luma_code(uint v, uint rs, uint gs, uint bs, uint bits) {
      uint k = (((2126 * ((v >> rs) & 255)) + (7152 * ((v >> gs) & 255))) + (722 * ((v >> bs) & 255)));
      if ((bits == 8)) {
        return (((219 * k) + 42075000) / 2550000);
      }
      return (((876 * k) + 164475000) / 2550000);
    }

    uint sum_channel(uint even, uint odd, uint s) {
      uint t = even;
      if (((s & 8) != 0)) {
        t = odd;
      }
      return ((t >> (s & 16)) & 65535);
    }

    float3 fetch_yuv(device ushort *sy16, device ushort *sc16, device uchar *sy8, device uchar *sc8, constant uint *p, int x, int y) {
      int w = p[0];
      int h = p[1];
      int st = p[2];
      int cst = p[12];
      int cw = ((w + 1) / 2);
      int ch = ((h + 1) / 2);
      int i0 = (x / 2);
      int i1 = min((i0 + (x & 1)), (cw - 1));
      int j0 = (y / 2);
      int j1 = clamp(((j0 + ((y & 1) * 2)) - 1), 0, (ch - 1));
      float yv = 0.0f;
      float cb = 0.0f;
      float cr = 0.0f;
      if ((p[11] == 2)) {
        yv = (((sy16[((y * st) + x)] >> 6) - 64.0f) / 876.0f);
        cb = ((0.375f * ((sc16[((j0 * cst) + (2 * i0))] >> 6) + (sc16[((j0 * cst) + (2 * i1))] >> 6))) + (0.125f * ((sc16[((j1 * cst) + (2 * i0))] >> 6) + (sc16[((j1 * cst) + (2 * i1))] >> 6))));
        cr = ((0.375f * ((sc16[(((j0 * cst) + (2 * i0)) + 1)] >> 6) + (sc16[(((j0 * cst) + (2 * i1)) + 1)] >> 6))) + (0.125f * ((sc16[(((j1 * cst) + (2 * i0)) + 1)] >> 6) + (sc16[(((j1 * cst) + (2 * i1)) + 1)] >> 6))));
        cb = ((cb - 512.0f) / 896.0f);
        cr = ((cr - 512.0f) / 896.0f);
      } else {
        yv = ((sy8[((y * st) + x)] - 16.0f) / 219.0f);
        cb = ((0.375f * (sc8[((j0 * cst) + (2 * i0))] + sc8[((j0 * cst) + (2 * i1))])) + (0.125f * (sc8[((j1 * cst) + (2 * i0))] + sc8[((j1 * cst) + (2 * i1))])));
        cr = ((0.375f * (sc8[(((j0 * cst) + (2 * i0)) + 1)] + sc8[(((j0 * cst) + (2 * i1)) + 1)])) + (0.125f * (sc8[(((j1 * cst) + (2 * i0)) + 1)] + sc8[(((j1 * cst) + (2 * i1)) + 1)])));
        cb = ((cb - 128.0f) / 224.0f);
        cr = ((cr - 128.0f) / 224.0f);
      }
      float3 c = float3((yv + (1.5748f * cr)), ((yv - (0.18732427293064876f * cb)) - (0.46812427293064876f * cr)), (yv + (1.8556f * cb)));
      return clamp(c, 0.0f, 1.0f);
    }

    float3 fetch_rgb(device uint *src, device float *srcf, device ushort *sy16, device ushort *sc16, device uchar *sy8, device uchar *sc8, constant uint *p, int x, int y) {
      uint v;
      uint o;
      uint kind = p[11];
      if ((kind == 0)) {
        v = src[((y * p[2]) + x)];
        return (float3(float(((v >> p[3]) & 255)), float(((v >> p[4]) & 255)), float(((v >> p[5]) & 255))) / 255.0f);
      }
      if ((kind == 1)) {
        o = (((y * p[2]) + x) * 4);
        return clamp(float3(srcf[o], srcf[(o + 1)], srcf[(o + 2)]), 0.0f, 1.0f);
      }
      return fetch_yuv(sy16, sc16, sy8, sc8, p, x, y);
    }

    float4 layer_pixel(device uint *atlas, uint off, int w, int h, int x, int y) {
      if (((((x < 0) || (y < 0)) || (x >= w)) || (y >= h))) {
        return float4(0.0f, 0.0f, 0.0f, 0.0f);
      }
      uint v = atlas[((off + (y * w)) + x)];
      return (float4(float((v & 255)), float(((v >> 8) & 255)), float(((v >> 16) & 255)), float((v >> 24))) / 255.0f);
    }

    float3 spline_sample(device float *work, uint off, int lw, float d, float m, int x, int y) {
      float gx = ((((x + 0.5f) / d) - 0.5f) + m);
      float gy = ((((y + 0.5f) / d) - 0.5f) + m);
      float ix = floor(gx);
      float iy = floor(gy);
      float t = (gx - ix);
      float u = (gy - iy);
      float s = (1.0f - t);
      float v = (1.0f - u);
      float4 wx = (float4(((s * s) * s), (((((3.0f * t) - 6.0f) * t) * t) + 4.0f), (((((3.0f * s) - 6.0f) * s) * s) + 4.0f), ((t * t) * t)) / 6.0f);
      float4 wy = (float4(((v * v) * v), (((((3.0f * u) - 6.0f) * u) * u) + 4.0f), (((((3.0f * v) - 6.0f) * v) * v) + 4.0f), ((u * u) * u)) / 6.0f);
      int o = (((off + ((int(iy) - 1) * lw)) + int(ix)) - 1);
      float4 acc = float4(0.0f, 0.0f, 0.0f, 0.0f);
      float4 r = ((((((device const float4*)work)[o] * wx.x) + (((device const float4*)work)[(o + 1)] * wx.y)) + (((device const float4*)work)[(o + 2)] * wx.z)) + (((device const float4*)work)[(o + 3)] * wx.w));
      acc = (r * wy.x);
      o += lw;
      r = ((((((device const float4*)work)[o] * wx.x) + (((device const float4*)work)[(o + 1)] * wx.y)) + (((device const float4*)work)[(o + 2)] * wx.z)) + (((device const float4*)work)[(o + 3)] * wx.w));
      acc += (r * wy.y);
      o += lw;
      r = ((((((device const float4*)work)[o] * wx.x) + (((device const float4*)work)[(o + 1)] * wx.y)) + (((device const float4*)work)[(o + 2)] * wx.z)) + (((device const float4*)work)[(o + 3)] * wx.w));
      acc += (r * wy.z);
      o += lw;
      r = ((((((device const float4*)work)[o] * wx.x) + (((device const float4*)work)[(o + 1)] * wx.y)) + (((device const float4*)work)[(o + 2)] * wx.z)) + (((device const float4*)work)[(o + 3)] * wx.w));
      acc += (r * wy.w);
      return float3(acc.x, acc.y, acc.z);
    }

    float3 blend_over(uint mode, float3 b, float3 s, float a) {
      if ((mode == 1)) {
        return ((b + s) - (b * s));
      }
      if ((mode == 2)) {
        return min((b + s), 1.0f);
      }
      if ((mode == 3)) {
        return ((b * s) + (b * (1.0f - a)));
      }
      return (s + (b * (1.0f - a)));
    }

    float3 fx_pixel(device uint *src, device float *srcf, device ushort *sy16, device ushort *sc16, device uchar *sy8, device uchar *sc8, device uint *atlas, device float *work, constant uint *p, constant float *q, int x, int y, uint n) {
      uint o;
      uint f;
      uint kind;
      float r1;
      float g1;
      float b1;
      float3 s;
      int lw;
      float4 t4;
      float lx;
      float ly;
      int w3;
      int h3;
      float fx;
      float fy;
      int ix;
      int iy;
      float tx;
      float ty;
      float4 l;
      float4 l10;
      float4 l01;
      float4 l11;
      float3 c = fetch_rgb(src, srcf, sy16, sc16, sy8, sc8, p, x, y);
      uint k = 0;
      while ((k < n)) {
        o = (32 + (k * 32));
        f = (k * 32);
        kind = p[o];
        if ((kind == 1)) {
          r1 = ((((q[f] * c.x) + (q[(f + 1)] * c.y)) + (q[(f + 2)] * c.z)) + q[(f + 3)]);
          g1 = ((((q[(f + 4)] * c.x) + (q[(f + 5)] * c.y)) + (q[(f + 6)] * c.z)) + q[(f + 7)]);
          b1 = ((((q[(f + 8)] * c.x) + (q[(f + 9)] * c.y)) + (q[(f + 10)] * c.z)) + q[(f + 11)]);
          c = clamp(float3(r1, g1, b1), 0.0f, 1.0f);
        } else if ((kind == 2)) {
          s = float3(0.0f, 0.0f, 0.0f);
          lw = p[(o + 3)];
          if ((p[(o + 6)] == 1)) {
            t4 = ((device const float4*)work)[((p[(o + 2)] + (y * lw)) + x)];
            s = float3(t4.x, t4.y, t4.z);
          } else {
            s = spline_sample(work, p[(o + 2)], lw, float(p[(o + 6)]), float(p[(o + 7)]), x, y);
          }
          c = blend_over(p[(o + 1)], c, (s * q[f]), q[f]);
        } else {
          lx = (x - q[(f + 1)]);
          ly = (y - q[(f + 2)]);
          w3 = p[(o + 3)];
          h3 = p[(o + 4)];
          if (((((lx > -(1.0f)) && (ly > -(1.0f))) && (lx < w3)) && (ly < h3))) {
            fx = floor(lx);
            fy = floor(ly);
            ix = fx;
            iy = fy;
            tx = (lx - fx);
            ty = (ly - fy);
            l = layer_pixel(atlas, p[(o + 2)], w3, h3, ix, iy);
            if (((tx > 0.0f) || (ty > 0.0f))) {
              l10 = layer_pixel(atlas, p[(o + 2)], w3, h3, (ix + 1), iy);
              l01 = layer_pixel(atlas, p[(o + 2)], w3, h3, ix, (iy + 1));
              l11 = layer_pixel(atlas, p[(o + 2)], w3, h3, (ix + 1), (iy + 1));
              l = mix(mix(l, l10, tx), mix(l01, l11, tx), ty);
            }
            l = (l * q[f]);
            c = blend_over(p[(o + 1)], c, float3(l.x, l.y, l.z), l.w);
          }
        }
        k += 1;
      }
      return c;
    }

    float luma_709(float3 c) {
      return (((0.2126f * c.x) + (0.7152f * c.y)) + (0.0722f * c.z));
    }

    [[max_total_threads_per_threadgroup(1024)]]
    kernel void frame_yuv(
      device uint *src [[buffer(0)]],
      device ushort *y16 [[buffer(1)]],
      device ushort *c16 [[buffer(2)]],
      device uchar *y8 [[buffer(3)]],
      device uchar *c8 [[buffer(4)]],
      constant uint *p [[buffer(5)]],
      uint3 __tid [[thread_position_in_grid]],
      uint3 __tid_in_tg [[thread_position_in_threadgroup]],
      uint3 __tg_id [[threadgroup_position_in_grid]],
      uint3 __tg_size [[threads_per_threadgroup]],
      uint __simd_lane [[thread_index_in_simdgroup]],
      uint __simd_id [[simdgroup_index_in_threadgroup]]
    ) {
      uint __tg_total = __tg_size.x * __tg_size.y * __tg_size.z;
      uint m0;
      uint m1;
      uint t0;
      uint t1;
      uint tm;
      uint n8;
      uint cb8;
      uint cr8;
      uint n10;
      uint cb10;
      uint cr10;
      uint i = int(__tid.x);
      uint j = int(__tid.y);
      uint w = p[0];
      uint h = p[1];
      uint vs = p[8];
      uint x0 = (i * 2);
      uint y0 = (j * vs);
      if (((x0 >= w) || (y0 >= h))) {
        return;
      }
      uint x1 = min((x0 + 1), (w - 1));
      uint y1 = min(((y0 + vs) - 1), (h - 1));
      uint xm = x0;
      if ((x0 > 0)) {
        xm = (x0 - 1);
      }
      uint ym = y0;
      if ((y0 > 0)) {
        ym = (y0 - 1);
      }
      uint st = p[2];
      uint rs = p[3];
      uint gs = p[4];
      uint bs = p[5];
      uint bits = p[6];
      uint a0 = src[((y0 * st) + x0)];
      uint b0 = src[((y0 * st) + x1)];
      uint a1 = src[((y1 * st) + x0)];
      uint b1 = src[((y1 * st) + x1)];
      uint ys = p[9];
      if ((bits == 8)) {
        y8[((y0 * ys) + x0)] = uchar(luma_code(a0, rs, gs, bs, 8));
        y8[((y0 * ys) + x1)] = uchar(luma_code(b0, rs, gs, bs, 8));
        y8[((y1 * ys) + x0)] = uchar(luma_code(a1, rs, gs, bs, 8));
        y8[((y1 * ys) + x1)] = uchar(luma_code(b1, rs, gs, bs, 8));
      } else {
        y16[((y0 * ys) + x0)] = ushort((luma_code(a0, rs, gs, bs, 10) << 6));
        y16[((y0 * ys) + x1)] = ushort((luma_code(b0, rs, gs, bs, 10) << 6));
        y16[((y1 * ys) + x0)] = ushort((luma_code(a1, rs, gs, bs, 10) << 6));
        y16[((y1 * ys) + x1)] = ushort((luma_code(b1, rs, gs, bs, 10) << 6));
      }
      uint siting = p[7];
      uint wm = 1;
      uint w0 = 2;
      if ((siting == 1)) {
        wm = 0;
        w0 = 1;
      }
      uint um = 0;
      uint u0 = 1;
      uint u1 = (vs - 1);
      if (((siting == 2) && (vs == 2))) {
        um = 1;
        u0 = 2;
      }
      uint ev = (u0 * ((w0 * (a0 & 16711935)) + (b0 & 16711935)));
      uint od = (u0 * ((w0 * ((a0 >> 8) & 16711935)) + ((b0 >> 8) & 16711935)));
      ev += (u1 * ((w0 * (a1 & 16711935)) + (b1 & 16711935)));
      od += (u1 * ((w0 * ((a1 >> 8) & 16711935)) + ((b1 >> 8) & 16711935)));
      if ((wm != 0)) {
        m0 = src[((y0 * st) + xm)];
        m1 = src[((y1 * st) + xm)];
        ev += ((u0 * (m0 & 16711935)) + (u1 * (m1 & 16711935)));
        od += ((u0 * ((m0 >> 8) & 16711935)) + (u1 * ((m1 >> 8) & 16711935)));
      }
      if ((um != 0)) {
        t0 = src[((ym * st) + x0)];
        t1 = src[((ym * st) + x1)];
        tm = src[((ym * st) + xm)];
        ev += (((w0 * (t0 & 16711935)) + (t1 & 16711935)) + (wm * (tm & 16711935)));
        od += (((w0 * ((t0 >> 8) & 16711935)) + ((t1 >> 8) & 16711935)) + (wm * ((tm >> 8) & 16711935)));
      }
      uint d = (((wm + w0) + 1) * ((um + u0) + u1));
      uint r = sum_channel(ev, od, rs);
      uint g = sum_channel(ev, od, gs);
      uint b = sum_channel(ev, od, bs);
      uint cs = p[10];
      if ((bits == 8)) {
        n8 = (112 / d);
        cb8 = (((n8 * (((9278 * b) - (2126 * r)) - (7152 * g))) + 304016865) / 2365890);
        cr8 = (((n8 * (((7874 * r) - (7152 * g)) - (722 * b))) + 258011295) / 2007870);
        c8[((j * cs) + x0)] = uchar(cb8);
        c8[(((j * cs) + x0) + 1)] = uchar(cr8);
      } else {
        n10 = (448 / d);
        cb10 = (((n10 * (((9278 * b) - (2126 * r)) - (7152 * g))) + 1212518625) / 2365890);
        cr10 = (((n10 * (((7874 * r) - (7152 * g)) - (722 * b))) + 1029033375) / 2007870);
        c16[((j * cs) + x0)] = ushort((cb10 << 6));
        c16[(((j * cs) + x0) + 1)] = ushort((cr10 << 6));
      }
    }

    [[max_total_threads_per_threadgroup(1024)]]
    kernel void frame_fx_reduce(
      device uint *src [[buffer(0)]],
      device float *srcf [[buffer(1)]],
      device ushort *sy16 [[buffer(2)]],
      device ushort *sc16 [[buffer(3)]],
      device uchar *sy8 [[buffer(4)]],
      device uchar *sc8 [[buffer(5)]],
      device uint *atlas [[buffer(6)]],
      device float *work [[buffer(7)]],
      constant uint *p [[buffer(8)]],
      constant float *q [[buffer(9)]],
      constant float *taps [[buffer(10)]],
      device float *out [[buffer(11)]],
      uint3 __tid [[thread_position_in_grid]],
      uint3 __tid_in_tg [[thread_position_in_threadgroup]],
      uint3 __tg_id [[threadgroup_position_in_grid]],
      uint3 __tg_size [[threads_per_threadgroup]],
      uint __simd_lane [[thread_index_in_simdgroup]],
      uint __simd_id [[simdgroup_index_in_threadgroup]]
    ) {
      uint __tg_total = __tg_size.x * __tg_size.y * __tg_size.z;
      int i = int(__tid.x);
      int j = int(__tid.y);
      int w = p[0];
      int lw = p[18];
      if (((i >= lw) || (j >= p[1]))) {
        return;
      }
      int x = (((i - int(p[15])) * int(p[14])) + int(p[16]));
      int n = p[17];
      float3 acc = float3(0.0f, 0.0f, 0.0f);
      int k = 0;
      while ((k < n)) {
        acc += (fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, clamp((x + k), 0, (w - 1)), j, p[13]) * taps[k]);
        k += 1;
      }
      ((device float4*)out)[((j * lw) + i)] = float4(acc.x, acc.y, acc.z, 1.0f);
    }

    [[max_total_threads_per_threadgroup(1024)]]
    kernel void frame_fx_conv(
      device float *src [[buffer(0)]],
      device float *out [[buffer(1)]],
      constant float *taps [[buffer(2)]],
      constant int *c [[buffer(3)]],
      uint3 __tid [[thread_position_in_grid]],
      uint3 __tid_in_tg [[thread_position_in_threadgroup]],
      uint3 __tg_id [[threadgroup_position_in_grid]],
      uint3 __tg_size [[threads_per_threadgroup]],
      uint __simd_lane [[thread_index_in_simdgroup]],
      uint __simd_id [[simdgroup_index_in_threadgroup]]
    ) {
      uint __tg_total = __tg_size.x * __tg_size.y * __tg_size.z;
      int x;
      int y;
      int i = int(__tid.x);
      int j = int(__tid.y);
      if (((i >= c[0]) || (j >= c[1]))) {
        return;
      }
      float4 acc = float4(0.0f, 0.0f, 0.0f, 0.0f);
      int n = c[7];
      int last = (c[2] - 1);
      int st = c[3];
      int k = 0;
      if ((c[8] == 0)) {
        x = (((i - c[5]) * c[4]) + c[6]);
        while ((k < n)) {
          acc += (((device const float4*)src)[((j * st) + clamp((x + k), 0, last))] * taps[k]);
          k += 1;
        }
      } else {
        y = (((j - c[5]) * c[4]) + c[6]);
        while ((k < n)) {
          acc += (((device const float4*)src)[((clamp((y + k), 0, last) * st) + i)] * taps[k]);
          k += 1;
        }
      }
      ((device float4*)out)[((c[9] + (j * c[0])) + i)] = acc;
    }

    [[max_total_threads_per_threadgroup(1024)]]
    kernel void frame_fx_yuv(
      device uint *src [[buffer(0)]],
      device float *srcf [[buffer(1)]],
      device ushort *sy16 [[buffer(2)]],
      device ushort *sc16 [[buffer(3)]],
      device uchar *sy8 [[buffer(4)]],
      device uchar *sc8 [[buffer(5)]],
      device uint *atlas [[buffer(6)]],
      device float *work [[buffer(7)]],
      constant uint *p [[buffer(8)]],
      constant float *q [[buffer(9)]],
      device ushort *y16 [[buffer(10)]],
      device ushort *c16 [[buffer(11)]],
      device uchar *y8 [[buffer(12)]],
      device uchar *c8 [[buffer(13)]],
      uint3 __tid [[thread_position_in_grid]],
      uint3 __tid_in_tg [[thread_position_in_threadgroup]],
      uint3 __tg_id [[threadgroup_position_in_grid]],
      uint3 __tg_size [[threads_per_threadgroup]],
      uint __simd_lane [[thread_index_in_simdgroup]],
      uint __simd_id [[simdgroup_index_in_threadgroup]]
    ) {
      uint __tg_total = __tg_size.x * __tg_size.y * __tg_size.z;
      uint i = int(__tid.x);
      uint j = int(__tid.y);
      uint w = p[0];
      uint h = p[1];
      uint vs = p[8];
      uint x0 = (i * 2);
      uint y0 = (j * vs);
      if (((x0 >= w) || (y0 >= h))) {
        return;
      }
      uint x1 = min((x0 + 1), (w - 1));
      uint y1 = min(((y0 + vs) - 1), (h - 1));
      uint xm = x0;
      if ((x0 > 0)) {
        xm = (x0 - 1);
      }
      uint ym = y0;
      if ((y0 > 0)) {
        ym = (y0 - 1);
      }
      uint n = p[13];
      uint bits = p[6];
      float3 a0 = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x0, y0, n);
      float3 b0 = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x1, y0, n);
      float3 a1 = a0;
      float3 b1 = b0;
      if ((y1 != y0)) {
        a1 = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x0, y1, n);
        b1 = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x1, y1, n);
      }
      uint siting = p[7];
      float wm = 1.0f;
      float w0 = 2.0f;
      if ((siting == 1)) {
        wm = 0.0f;
        w0 = 1.0f;
      }
      float um = 0.0f;
      float u0 = 1.0f;
      float u1 = 0.0f;
      if ((vs == 2)) {
        u1 = 1.0f;
        if ((siting == 2)) {
          um = 1.0f;
          u0 = 2.0f;
        }
      }
      float3 acc = ((u0 * ((w0 * a0) + b0)) + (u1 * ((w0 * a1) + b1)));
      if ((wm > 0.0f)) {
        acc += (u0 * fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, xm, y0, n));
        if ((u1 > 0.0f)) {
          acc += (u1 * fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, xm, y1, n));
        }
      }
      if ((um > 0.0f)) {
        acc += (w0 * fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x0, ym, n));
        acc += fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x1, ym, n);
        acc += (wm * fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, xm, ym, n));
      }
      acc = (acc / (((wm + w0) + 1.0f) * ((um + u0) + u1)));
      float ya = luma_709(acc);
      float cb = ((acc.z - ya) / 1.8556f);
      float cr = ((acc.x - ya) / 1.5748f);
      uint ys = p[9];
      uint cs = p[10];
      if ((bits == 8)) {
        y8[((y0 * ys) + x0)] = uchar(((luma_709(a0) * 219.0f) + 16.5f));
        y8[((y0 * ys) + x1)] = uchar(((luma_709(b0) * 219.0f) + 16.5f));
        y8[((y1 * ys) + x0)] = uchar(((luma_709(a1) * 219.0f) + 16.5f));
        y8[((y1 * ys) + x1)] = uchar(((luma_709(b1) * 219.0f) + 16.5f));
        c8[((j * cs) + x0)] = uchar(((cb * 224.0f) + 128.5f));
        c8[(((j * cs) + x0) + 1)] = uchar(((cr * 224.0f) + 128.5f));
      } else {
        y16[((y0 * ys) + x0)] = ushort((uint(((luma_709(a0) * 876.0f) + 64.5f)) << 6));
        y16[((y0 * ys) + x1)] = ushort((uint(((luma_709(b0) * 876.0f) + 64.5f)) << 6));
        y16[((y1 * ys) + x0)] = ushort((uint(((luma_709(a1) * 876.0f) + 64.5f)) << 6));
        y16[((y1 * ys) + x1)] = ushort((uint(((luma_709(b1) * 876.0f) + 64.5f)) << 6));
        c16[((j * cs) + x0)] = ushort((uint(((cb * 896.0f) + 512.5f)) << 6));
        c16[(((j * cs) + x0) + 1)] = ushort((uint(((cr * 896.0f) + 512.5f)) << 6));
      }
    }

    [[max_total_threads_per_threadgroup(1024)]]
    kernel void frame_fx_rgb(
      device uint *src [[buffer(0)]],
      device float *srcf [[buffer(1)]],
      device ushort *sy16 [[buffer(2)]],
      device ushort *sc16 [[buffer(3)]],
      device uchar *sy8 [[buffer(4)]],
      device uchar *sc8 [[buffer(5)]],
      device uint *atlas [[buffer(6)]],
      device float *work [[buffer(7)]],
      constant uint *p [[buffer(8)]],
      constant float *q [[buffer(9)]],
      device uint *out8 [[buffer(10)]],
      device float *outf [[buffer(11)]],
      uint3 __tid [[thread_position_in_grid]],
      uint3 __tid_in_tg [[thread_position_in_threadgroup]],
      uint3 __tg_id [[threadgroup_position_in_grid]],
      uint3 __tg_size [[threads_per_threadgroup]],
      uint __simd_lane [[thread_index_in_simdgroup]],
      uint __simd_id [[simdgroup_index_in_threadgroup]]
    ) {
      uint __tg_total = __tg_size.x * __tg_size.y * __tg_size.z;
      uint r;
      uint g;
      uint b;
      uint x = int(__tid.x);
      uint y = int(__tid.y);
      if (((x >= p[0]) || (y >= p[1]))) {
        return;
      }
      float3 c = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x, y, p[13]);
      uint o = ((y * p[9]) + x);
      if ((p[6] == 32)) {
        ((device float4*)outf)[o] = float4(c.x, c.y, c.z, 1.0f);
      } else {
        r = ((c.x * 255.0f) + 0.5f);
        g = ((c.y * 255.0f) + 0.5f);
        b = ((c.z * 255.0f) + 0.5f);
        out8[o] = (((r | (g << 8)) | (b << 16)) | 4278190080);
      }
    }

  MSL
