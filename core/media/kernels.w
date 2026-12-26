# core/media/kernels — the GPU half of the video path, as `@gpu fn` kernels.
#
#   frame_yuv        packed 8-bit RGB → BT.709 limited-range Y'CbCr, exact integers
#   frame_fx_reduce  effects up to a blur, low-passed and decimated along x
#   frame_fx_conv    one 1-D convolution of a blur (x or y, optionally decimating)
#   frame_fx_yuv     every effect of a pixel, straight to Y'CbCr
#   frame_fx_rgb     the same, to RGBA8 or RGBA32F (stills, tests)
#
# Programs do not load this file: core/media/kernels_msl.w holds the MSL the
# compiler emits for it, so no program that encodes video needs the kernels'
# source, writes .metal files next to its own, or runs a stale kernel. After an
# edit here run scripts/gen-media-kernels.sh; scripts/gen-media-kernels.sh
# --check fails when the two disagree. core/media/frame_gpu.w is the host side.
#
# Frame parameters, `p` (u32):
#
#   0 width        3..5 bit shift of R, G, B in a pixel   9  Y' stride, elements
#   1 height       6 output bits (8 / 10; 32 = f32)       10 CbCr stride, elements
#   2 source       7 chroma siting (0 left, 1 centre,     11 source kind (0 packed
#     stride,        2 top left)                              8-bit, 1 rgba32f,
#     pixels       8 rows per chroma row (2 = 4:2:0,          2 P010, 3 NV12)
#                    1 = 4:2:2)                           12 source CbCr stride,
#                                                            elements
#   13 effects to apply       14 decimation step (frame_fx_reduce)
#   15 margin   16 first tap  17 taps   18 output width
#
# then 32 words an effect from FX_BASE = 32 on, with `q` (f32) its reals, also
# 32 an effect from 0:
#
#   word 0 kind: 1 colour matrix, 2 blurred picture, 3 layer
#   word 1 blend mode: 0 normal, 1 screen, 2 add, 3 multiply
#   word 2 where its pixels start in `work` (blur, RGBA32F) or `atlas` (layer)
#   words 3, 4, 5 width, height, stride of those pixels
#   word 6 blur decimation (1: full size)     word 7 blur margin
#   q 0..11 the 3 x 4 colour matrix; or q0 opacity, q1 x, q2 y

# ---- exact integer conversion ----
#
# With K = 2126 R + 7152 G + 722 B the 10-bit luma code is
# round(64 + 876 K / 2550000) and everything fits 32 bits, so the division is
# the exact rounding (halves up) of the real value. Chroma is taken from
# weighted sums of the pixels a chroma sample covers (total weight d):
# Cb = round(512 + 448 (9278 B - 2126 R - 7152 G) / (d * 2365890)).

## u32: v
## u32: rs
## u32: gs
## u32: bs
## u32: bits
## u32: ret
@gpu fn luma_code(v, rs, gs, bs, bits)
  k = 2126 * ((v >> rs) & 255) + 7152 * ((v >> gs) & 255) + 722 * ((v >> bs) & 255) ## u32
  if bits == 8
    return (219 * k + 42075000) / 2550000
  return (876 * k + 164475000) / 2550000

# One channel of a weighted sum: `even` holds bytes 0 and 2 of the pixels, `odd` 1 and 3.
## u32: even
## u32: odd
## u32: s
## u32: ret
@gpu fn sum_channel(even, odd, s)
  t = even ## u32
  if (s & 8) != 0
    t = odd
  return (t >> (s & 16)) & 65535

## u32[]: src
## u16[]: y16
## u16[]: c16
## u8[]: y8
## u8[]: c8
## u32[] constant: p
@gpu fn frame_yuv(src, y16, c16, y8, c8, p)
  i = gpu.thread_position_in_grid.x ## u32
  j = gpu.thread_position_in_grid.y ## u32
  w = p[0] ## u32
  h = p[1] ## u32
  vs = p[8] ## u32
  x0 = i * 2 ## u32
  y0 = j * vs ## u32
  if x0 >= w || y0 >= h
    return
  x1 = min(x0 + 1, w - 1) ## u32
  y1 = min(y0 + vs - 1, h - 1) ## u32
  xm = x0 ## u32
  if x0 > 0
    xm = x0 - 1
  ym = y0 ## u32
  if y0 > 0
    ym = y0 - 1
  st = p[2] ## u32
  rs = p[3] ## u32
  gs = p[4] ## u32
  bs = p[5] ## u32
  bits = p[6] ## u32
  a0 = src[y0 * st + x0] ## u32
  b0 = src[y0 * st + x1] ## u32
  a1 = src[y1 * st + x0] ## u32
  b1 = src[y1 * st + x1] ## u32

  ys = p[9] ## u32
  if bits == 8
    y8[y0 * ys + x0] = luma_code(a0, rs, gs, bs, 8) ## u8
    y8[y0 * ys + x1] = luma_code(b0, rs, gs, bs, 8) ## u8
    y8[y1 * ys + x0] = luma_code(a1, rs, gs, bs, 8) ## u8
    y8[y1 * ys + x1] = luma_code(b1, rs, gs, bs, 8) ## u8
  else
    y16[y0 * ys + x0] = (luma_code(a0, rs, gs, bs, 10) << 6) ## u16
    y16[y0 * ys + x1] = (luma_code(b0, rs, gs, bs, 10) << 6) ## u16
    y16[y1 * ys + x0] = (luma_code(a1, rs, gs, bs, 10) << 6) ## u16
    y16[y1 * ys + x1] = (luma_code(b1, rs, gs, bs, 10) << 6) ## u16

  # Weights: 1 2 1 along an axis whose chroma sample sits on the first luma
  # sample, 1 1 where it sits between two.
  siting = p[7] ## u32
  wm = 1 ## u32
  w0 = 2 ## u32
  if siting == 1
    wm = 0
    w0 = 1
  um = 0 ## u32
  u0 = 1 ## u32
  u1 = vs - 1 ## u32
  if siting == 2 && vs == 2
    um = 1
    u0 = 2
  ev = u0 * (w0 * (a0 & 16711935) + (b0 & 16711935)) ## u32
  od = u0 * (w0 * ((a0 >> 8) & 16711935) + ((b0 >> 8) & 16711935)) ## u32
  ev += u1 * (w0 * (a1 & 16711935) + (b1 & 16711935))
  od += u1 * (w0 * ((a1 >> 8) & 16711935) + ((b1 >> 8) & 16711935))
  if wm != 0
    m0 = src[y0 * st + xm] ## u32
    m1 = src[y1 * st + xm] ## u32
    ev += u0 * (m0 & 16711935) + u1 * (m1 & 16711935)
    od += u0 * ((m0 >> 8) & 16711935) + u1 * ((m1 >> 8) & 16711935)
  if um != 0
    t0 = src[ym * st + x0] ## u32
    t1 = src[ym * st + x1] ## u32
    tm = src[ym * st + xm] ## u32
    ev += w0 * (t0 & 16711935) + (t1 & 16711935) + wm * (tm & 16711935)
    od += w0 * ((t0 >> 8) & 16711935) + ((t1 >> 8) & 16711935) + wm * ((tm >> 8) & 16711935)
  d = (wm + w0 + 1) * (um + u0 + u1) ## u32
  r = sum_channel(ev, od, rs) ## u32
  g = sum_channel(ev, od, gs) ## u32
  b = sum_channel(ev, od, bs) ## u32
  cs = p[10] ## u32
  # The subtractions wrap, and the offset brings the sum back above zero.
  if bits == 8
    n8 = 112 / d ## u32
    cb8 = (n8 * (9278 * b - 2126 * r - 7152 * g) + 304016865) / 2365890 ## u32
    cr8 = (n8 * (7874 * r - 7152 * g - 722 * b) + 258011295) / 2007870 ## u32
    c8[j * cs + x0] = cb8 ## u8
    c8[j * cs + x0 + 1] = cr8 ## u8
  else
    n10 = 448 / d ## u32
    cb10 = (n10 * (9278 * b - 2126 * r - 7152 * g) + 1212518625) / 2365890 ## u32
    cr10 = (n10 * (7874 * r - 7152 * g - 722 * b) + 1029033375) / 2007870 ## u32
    c16[j * cs + x0] = (cb10 << 6) ## u16
    c16[j * cs + x0 + 1] = (cr10 << 6) ## u16

# ---- sources ----

# R'G'B' of a BT.709 limited-range 4:2:0 picture at (x, y): chroma sited left,
# interpolated linearly.
## u16[]: sy16
## u16[]: sc16
## u8[]: sy8
## u8[]: sc8
## u32[] constant: p
## i32: x
## i32: y
## vec3: ret
@gpu fn fetch_yuv(sy16, sc16, sy8, sc8, p, x, y)
  w = p[0] ## i32
  h = p[1] ## i32
  st = p[2] ## i32
  cst = p[12] ## i32
  cw = (w + 1) / 2 ## i32
  ch = (h + 1) / 2 ## i32
  i0 = x / 2 ## i32
  i1 = min(i0 + (x & 1), cw - 1) ## i32
  j0 = y / 2 ## i32
  j1 = clamp(j0 + (y & 1) * 2 - 1, 0, ch - 1) ## i32
  yv = 0.0 ## f32
  cb = 0.0 ## f32
  cr = 0.0 ## f32
  if p[11] == 2
    yv = ((sy16[y * st + x] >> 6) - 64.0) / 876.0
    cb = 0.375 * ((sc16[j0 * cst + 2 * i0] >> 6) + (sc16[j0 * cst + 2 * i1] >> 6)) + 0.125 * ((sc16[j1 * cst + 2 * i0] >> 6) + (sc16[j1 * cst + 2 * i1] >> 6))
    cr = 0.375 * ((sc16[j0 * cst + 2 * i0 + 1] >> 6) + (sc16[j0 * cst + 2 * i1 + 1] >> 6)) + 0.125 * ((sc16[j1 * cst + 2 * i0 + 1] >> 6) + (sc16[j1 * cst + 2 * i1 + 1] >> 6))
    cb = (cb - 512.0) / 896.0
    cr = (cr - 512.0) / 896.0
  else
    yv = (sy8[y * st + x] - 16.0) / 219.0
    cb = 0.375 * (sc8[j0 * cst + 2 * i0] + sc8[j0 * cst + 2 * i1]) + 0.125 * (sc8[j1 * cst + 2 * i0] + sc8[j1 * cst + 2 * i1])
    cr = 0.375 * (sc8[j0 * cst + 2 * i0 + 1] + sc8[j0 * cst + 2 * i1 + 1]) + 0.125 * (sc8[j1 * cst + 2 * i0 + 1] + sc8[j1 * cst + 2 * i1 + 1])
    cb = (cb - 128.0) / 224.0
    cr = (cr - 128.0) / 224.0
  c = vec3(yv + 1.5748 * cr, yv - 0.18732427293064876 * cb - 0.46812427293064876 * cr, yv + 1.8556 * cb) ## vec3
  return clamp(c, 0.0, 1.0)

## u32[]: src
## f32[]: srcf
## u16[]: sy16
## u16[]: sc16
## u8[]: sy8
## u8[]: sc8
## u32[] constant: p
## i32: x
## i32: y
## vec3: ret
@gpu fn fetch_rgb(src, srcf, sy16, sc16, sy8, sc8, p, x, y)
  kind = p[11] ## u32
  if kind == 0
    v = src[y * p[2] + x] ## u32
    return vec3(((v >> p[3]) & 255) ## f32, ((v >> p[4]) & 255) ## f32, ((v >> p[5]) & 255) ## f32) / 255.0
  if kind == 1
    o = (y * p[2] + x) * 4 ## u32
    return clamp(vec3(srcf[o], srcf[o + 1], srcf[o + 2]), 0.0, 1.0)
  return fetch_yuv(sy16, sc16, sy8, sc8, p, x, y)

# ---- effects ----

# A premultiplied RGBA8 layer pixel; clear outside the layer.
## u32[]: atlas
## u32: off
## i32: w
## i32: h
## i32: x
## i32: y
## vec4: ret
@gpu fn layer_pixel(atlas, off, w, h, x, y)
  if x < 0 || y < 0 || x >= w || y >= h
    return vec4(0.0, 0.0, 0.0, 0.0)
  v = atlas[off + y * w + x] ## u32
  return vec4((v & 255) ## f32, ((v >> 8) & 255) ## f32, ((v >> 16) & 255) ## f32, (v >> 24) ## f32) / 255.0

# The blurred picture under a pixel: the low-resolution blur interpolated by
# cubic B-splines, whose own spread the blur's weights leave room for.
## f32[]: work
## u32: off
## i32: lw
## f32: d
## f32: m
## i32: x
## i32: y
## vec3: ret
@gpu fn spline_sample(work, off, lw, d, m, x, y)
  gx = (x + 0.5) / d - 0.5 + m ## f32
  gy = (y + 0.5) / d - 0.5 + m ## f32
  ix = floor(gx) ## f32
  iy = floor(gy) ## f32
  t = gx - ix ## f32
  u = gy - iy ## f32
  s = 1.0 - t ## f32
  v = 1.0 - u ## f32
  wx = vec4(s * s * s, (3.0 * t - 6.0) * t * t + 4.0, (3.0 * s - 6.0) * s * s + 4.0, t * t * t) / 6.0 ## vec4
  wy = vec4(v * v * v, (3.0 * u - 6.0) * u * u + 4.0, (3.0 * v - 6.0) * v * v + 4.0, u * u * u) / 6.0 ## vec4
  o = off + ((iy ## i32) - 1) * lw + (ix ## i32) - 1 ## i32
  acc = vec4(0.0, 0.0, 0.0, 0.0) ## vec4
  r = gpu.load_f4(work, o) * wx.x + gpu.load_f4(work, o + 1) * wx.y + gpu.load_f4(work, o + 2) * wx.z + gpu.load_f4(work, o + 3) * wx.w ## vec4
  acc = r * wy.x
  o += lw
  r = gpu.load_f4(work, o) * wx.x + gpu.load_f4(work, o + 1) * wx.y + gpu.load_f4(work, o + 2) * wx.z + gpu.load_f4(work, o + 3) * wx.w
  acc += r * wy.y
  o += lw
  r = gpu.load_f4(work, o) * wx.x + gpu.load_f4(work, o + 1) * wx.y + gpu.load_f4(work, o + 2) * wx.z + gpu.load_f4(work, o + 3) * wx.w
  acc += r * wy.z
  o += lw
  r = gpu.load_f4(work, o) * wx.x + gpu.load_f4(work, o + 1) * wx.y + gpu.load_f4(work, o + 2) * wx.z + gpu.load_f4(work, o + 3) * wx.w
  acc += r * wy.w
  return vec3(acc.x, acc.y, acc.z)

# Premultiplied colour `s` with alpha `a` over the opaque colour `b`.
## u32: mode
## vec3: b
## vec3: s
## f32: a
## vec3: ret
@gpu fn blend_over(mode, b, s, a)
  if mode == 1
    return b + s - b * s
  if mode == 2
    return min(b + s, 1.0)
  if mode == 3
    return b * s + b * (1.0 - a)
  return s + b * (1.0 - a)

# The first `n` effects at pixel (x, y), from the source: no intermediate
# picture is stored except the blurs' low-resolution ones.
## u32[]: src
## f32[]: srcf
## u16[]: sy16
## u16[]: sc16
## u8[]: sy8
## u8[]: sc8
## u32[]: atlas
## f32[]: work
## u32[] constant: p
## f32[] constant: q
## i32: x
## i32: y
## u32: n
## vec3: ret
@gpu fn fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x, y, n)
  c = fetch_rgb(src, srcf, sy16, sc16, sy8, sc8, p, x, y) ## vec3
  k = 0 ## u32
  while k < n
    o = 32 + k * 32 ## u32
    f = k * 32 ## u32
    kind = p[o] ## u32
    if kind == 1
      r1 = q[f] * c.x + q[f + 1] * c.y + q[f + 2] * c.z + q[f + 3] ## f32
      g1 = q[f + 4] * c.x + q[f + 5] * c.y + q[f + 6] * c.z + q[f + 7] ## f32
      b1 = q[f + 8] * c.x + q[f + 9] * c.y + q[f + 10] * c.z + q[f + 11] ## f32
      c = clamp(vec3(r1, g1, b1), 0.0, 1.0)
    elsif kind == 2
      s = vec3(0.0, 0.0, 0.0) ## vec3
      lw = p[o + 3] ## i32
      if p[o + 6] == 1
        t4 = gpu.load_f4(work, p[o + 2] + y * lw + x) ## vec4
        s = vec3(t4.x, t4.y, t4.z)
      else
        s = spline_sample(work, p[o + 2], lw, p[o + 6] ## f32, p[o + 7] ## f32, x, y)
      c = blend_over(p[o + 1], c, s * q[f], q[f])
    else
      lx = x - q[f + 1] ## f32
      ly = y - q[f + 2] ## f32
      w3 = p[o + 3] ## i32
      h3 = p[o + 4] ## i32
      if lx > -1.0 && ly > -1.0 && lx < w3 && ly < h3
        fx = floor(lx) ## f32
        fy = floor(ly) ## f32
        ix = fx ## i32
        iy = fy ## i32
        tx = lx - fx ## f32
        ty = ly - fy ## f32
        l = layer_pixel(atlas, p[o + 2], w3, h3, ix, iy) ## vec4
        if tx > 0.0 || ty > 0.0
          l10 = layer_pixel(atlas, p[o + 2], w3, h3, ix + 1, iy) ## vec4
          l01 = layer_pixel(atlas, p[o + 2], w3, h3, ix, iy + 1) ## vec4
          l11 = layer_pixel(atlas, p[o + 2], w3, h3, ix + 1, iy + 1) ## vec4
          l = mix(mix(l, l10, tx), mix(l01, l11, tx), ty)
        l = l * q[f]
        c = blend_over(p[o + 1], c, vec3(l.x, l.y, l.z), l.w)
    k += 1
  return c

## u32[]: src
## f32[]: srcf
## u16[]: sy16
## u16[]: sc16
## u8[]: sy8
## u8[]: sc8
## u32[]: atlas
## f32[]: work
## u32[] constant: p
## f32[] constant: q
## f32[] constant: taps
## f32[]: out
@gpu fn frame_fx_reduce(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, taps, out)
  i = gpu.thread_position_in_grid.x ## i32
  j = gpu.thread_position_in_grid.y ## i32
  w = p[0] ## i32
  lw = p[18] ## i32
  if i >= lw || j >= p[1]
    return
  x = (i - (p[15] ## i32)) * (p[14] ## i32) + (p[16] ## i32) ## i32
  n = p[17] ## i32
  acc = vec3(0.0, 0.0, 0.0) ## vec3
  k = 0 ## i32
  while k < n
    acc += fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, clamp(x + k, 0, w - 1), j, p[13]) * taps[k]
    k += 1
  gpu.store_f4(out, j * lw + i, vec4(acc.x, acc.y, acc.z, 1.0))

# c: 0 output width, 1 output height, 2 input rows or columns along the axis,
#    3 input stride, 4 step, 5 margin, 6 first tap (i32), 7 taps, 8 axis
#    (0 x, 1 y), 9 output offset (pixels)
## f32[]: src
## f32[]: out
## f32[] constant: taps
## i32[] constant: c
@gpu fn frame_fx_conv(src, out, taps, c)
  i = gpu.thread_position_in_grid.x ## i32
  j = gpu.thread_position_in_grid.y ## i32
  if i >= c[0] || j >= c[1]
    return
  acc = vec4(0.0, 0.0, 0.0, 0.0) ## vec4
  n = c[7] ## i32
  last = c[2] - 1 ## i32
  st = c[3] ## i32
  k = 0 ## i32
  if c[8] == 0
    x = (i - c[5]) * c[4] + c[6] ## i32
    while k < n
      acc += gpu.load_f4(src, j * st + clamp(x + k, 0, last)) * taps[k]
      k += 1
  else
    y = (j - c[5]) * c[4] + c[6] ## i32
    while k < n
      acc += gpu.load_f4(src, clamp(y + k, 0, last) * st + i) * taps[k]
      k += 1
  gpu.store_f4(out, c[9] + j * c[0] + i, acc)

## vec3: c
## f32: ret
@gpu fn luma_709(c)
  return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z

## u32[]: src
## f32[]: srcf
## u16[]: sy16
## u16[]: sc16
## u8[]: sy8
## u8[]: sc8
## u32[]: atlas
## f32[]: work
## u32[] constant: p
## f32[] constant: q
## u16[]: y16
## u16[]: c16
## u8[]: y8
## u8[]: c8
@gpu fn frame_fx_yuv(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, y16, c16, y8, c8)
  i = gpu.thread_position_in_grid.x ## u32
  j = gpu.thread_position_in_grid.y ## u32
  w = p[0] ## u32
  h = p[1] ## u32
  vs = p[8] ## u32
  x0 = i * 2 ## u32
  y0 = j * vs ## u32
  if x0 >= w || y0 >= h
    return
  x1 = min(x0 + 1, w - 1) ## u32
  y1 = min(y0 + vs - 1, h - 1) ## u32
  xm = x0 ## u32
  if x0 > 0
    xm = x0 - 1
  ym = y0 ## u32
  if y0 > 0
    ym = y0 - 1
  n = p[13] ## u32
  bits = p[6] ## u32
  a0 = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x0, y0, n) ## vec3
  b0 = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x1, y0, n) ## vec3
  a1 = a0 ## vec3
  b1 = b0 ## vec3
  if y1 != y0
    a1 = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x0, y1, n)
    b1 = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x1, y1, n)

  siting = p[7] ## u32
  wm = 1.0 ## f32
  w0 = 2.0 ## f32
  if siting == 1
    wm = 0.0
    w0 = 1.0
  um = 0.0 ## f32
  u0 = 1.0 ## f32
  u1 = 0.0 ## f32
  if vs == 2
    u1 = 1.0
    if siting == 2
      um = 1.0
      u0 = 2.0
  acc = u0 * (w0 * a0 + b0) + u1 * (w0 * a1 + b1) ## vec3
  if wm > 0.0
    acc += u0 * fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, xm, y0, n)
    if u1 > 0.0
      acc += u1 * fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, xm, y1, n)
  if um > 0.0
    acc += w0 * fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x0, ym, n)
    acc += fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x1, ym, n)
    acc += wm * fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, xm, ym, n)
  acc = acc / ((wm + w0 + 1.0) * (um + u0 + u1))
  ya = luma_709(acc) ## f32
  cb = (acc.z - ya) / 1.8556 ## f32
  cr = (acc.x - ya) / 1.5748 ## f32

  ys = p[9] ## u32
  cs = p[10] ## u32
  if bits == 8
    y8[y0 * ys + x0] = (luma_709(a0) * 219.0 + 16.5) ## u8
    y8[y0 * ys + x1] = (luma_709(b0) * 219.0 + 16.5) ## u8
    y8[y1 * ys + x0] = (luma_709(a1) * 219.0 + 16.5) ## u8
    y8[y1 * ys + x1] = (luma_709(b1) * 219.0 + 16.5) ## u8
    c8[j * cs + x0] = (cb * 224.0 + 128.5) ## u8
    c8[j * cs + x0 + 1] = (cr * 224.0 + 128.5) ## u8
  else
    y16[y0 * ys + x0] = (((luma_709(a0) * 876.0 + 64.5) ## u32) << 6) ## u16
    y16[y0 * ys + x1] = (((luma_709(b0) * 876.0 + 64.5) ## u32) << 6) ## u16
    y16[y1 * ys + x0] = (((luma_709(a1) * 876.0 + 64.5) ## u32) << 6) ## u16
    y16[y1 * ys + x1] = (((luma_709(b1) * 876.0 + 64.5) ## u32) << 6) ## u16
    c16[j * cs + x0] = (((cb * 896.0 + 512.5) ## u32) << 6) ## u16
    c16[j * cs + x0 + 1] = (((cr * 896.0 + 512.5) ## u32) << 6) ## u16

## u32[]: src
## f32[]: srcf
## u16[]: sy16
## u16[]: sc16
## u8[]: sy8
## u8[]: sc8
## u32[]: atlas
## f32[]: work
## u32[] constant: p
## f32[] constant: q
## u32[]: out8
## f32[]: outf
@gpu fn frame_fx_rgb(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, out8, outf)
  x = gpu.thread_position_in_grid.x ## u32
  y = gpu.thread_position_in_grid.y ## u32
  if x >= p[0] || y >= p[1]
    return
  c = fx_pixel(src, srcf, sy16, sc16, sy8, sc8, atlas, work, p, q, x, y, p[13]) ## vec3
  o = y * p[9] + x ## u32
  if p[6] == 32
    gpu.store_f4(outf, o, vec4(c.x, c.y, c.z, 1.0))
  else
    r = (c.x * 255.0 + 0.5) ## u32
    g = (c.y * 255.0 + 0.5) ## u32
    b = (c.z * 255.0 + 0.5) ## u32
    out8[o] = r | (g << 8) | (b << 16) | 4278190080
