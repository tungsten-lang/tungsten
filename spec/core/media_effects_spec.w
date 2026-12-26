# spec: compiled -- FrameEffects run on Metal, linked only into compiled programs
# spec: interpreter-rejects -- media is compiled-only
# FrameEffects (core/media/frame_effects.w): grade, blur, glow, blend modes,
# image layers and text on the GPU, against the same arithmetic done here in
# doubles.
#
# Checks: exact values of a grade; every blend mode with alpha and opacity;
# layers off the edge and between pixels; the blur of a noise picture against
# the true Gaussian at sigmas from 0.8 to 24, on sizes that are no multiple of
# the decimation; order of effects; live opacity and position; text; odd
# strides, BGRA and RGBA32F sources; the Y'CbCr the encoder gets, unrounded on
# the way, in 10 bits; and a whole encode with effects from raw frames and from
# decoded surfaces.
#
# Run:
#   bin/tungsten spec/core/media_effects_spec.w

use core/media/frame_gpu

passed = Atomic.new(0)

-> check(name, condition)
  raise "FAIL " + name if !condition
  passed.increment()
  << "PASS " + name

-> raises?(needle, &)
  begin
    yield
  rescue e
    return e.to_s.index(needle) != nil
  false

if !FrameEffects.available?
  check("without Metal FrameEffects says so", raises?("needs Metal") -> FrameEffects.new(64, 64))
  << "ALL PASS media_effects_spec ([passed.load()] checks, no Metal)"
  exit(0)

DEV = media_gpu()[:device]

-> noise(w, h) (i64 i64)
  px = ByteArray.new(w * h * 4)
  i = 0 ## i64
  n = w * h * 4 ## i64
  s = 5 ## i64
  while i < n
    s = (s * 1103515245 + 12345) & 0x7FFF_FFFF
    px[i] = (s >> 16) & 255
    i += 1
  px

-> flat(w, h, c)
  px = ByteArray.new(w * h * 4)
  i = 0
  while i < w * h * 4
    px[i] = c[i % 4]
    i += 1
  px

# The unrounded result: a buffer of w * h * 4 floats.
-> exact(fx, px, opts = {})
  out = metal_buffer(DEV, fx.width * fx.height * 16)
  fx.render(px, {into: out, format: :rgba32f}.merge(opts))
  out

-> at(out, w, x, y, c)
  metal_buffer_read_f32(out, (y * w + x) * 4 + c)

-> near?(a, b, eps = ~0.000001)
  (a - b).abs <= eps

-> clip(v)
  v < ~0.0 ? ~0.0 : (v > ~1.0 ? ~1.0 : v)

# ---- grade ----

px = flat(8, 8, [200, 100, 50, 255])
c = [200 / ~255.0, 100 / ~255.0, 50 / ~255.0]
fx = FrameEffects.new(8, 8)
fx.grade(contrast: 1.2, saturation: 1.3, brightness: 0.05)
out = exact(fx, px)
k = c.map -> (v) (v - ~0.5) * ~1.2 + ~0.55
l = ~0.2126 * k[0] + ~0.7152 * k[1] + ~0.0722 * k[2]
want = k.map -> (v) clip(l + (v - l) * ~1.3)
check("grade: contrast about 0.5, brightness, saturation about luma", (0..2).all? -> (i) near?(at(out, 8, 3, 3, i), want[i]))
bytes = fx.render(px)
check("render rounds to RGBA bytes, opaque", (0..2).all? -> (i) bytes[100 + i] == (want[i] * 255 + ~0.5).floor.to_i && bytes[103] == 255)
fx.close
fx = FrameEffects.new(8, 8)
check("no effects: the picture itself", fx.render(px) == px)
fx.color_matrix([0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0.1])
out = exact(fx, px)
check("color_matrix swaps and offsets", near?(at(out, 8, 0, 0, 0), c[2]) && near?(at(out, 8, 0, 0, 1), c[1]) && near?(at(out, 8, 0, 0, 2), c[0] + ~0.1))
fx.close

# ---- layers and blend modes ----

# A canvas of one premultiplied colour: 60% of (0.8, 0.4, 0.2).
swatch = Canvas.new(4, 4)
swatch.rect(0, 0, 4, 4, fill: "rgba(204, 102, 51, 0.6)")
sp = swatch.pixel(1, 1)
raw = u8[4 * 4 * 4]
ccall("w_media_copy_rows", raw, 0, 16, swatch.data_pointer, 0, swatch.stride, 16, 4)
s = (0..3).map -> (i) raw[i] / ~255.0
check("the layer is premultiplied with alpha 0.6", raw[3] == 153 && (raw[0] - 122).abs <= 1)
[["normal", -> (b, v, a) v + b * (~1.0 - a)],
 ["screen", -> (b, v, a) b + v - b * v],
 ["add", -> (b, v, a) clip(b + v)],
 ["multiply", -> (b, v, a) b * v + b * (~1.0 - a)]].each -> (m)
  [1, 0.5].each -> (o)
    fx = FrameEffects.new(8, 8)
    fx.image(swatch, 2, 3, opacity: o, mode: m[0])
    out = exact(fx, px)
    f = m[1]
    q = o.to_f
    inside = (0..2).all? -> (i) near?(at(out, 8, 3, 4, i), f.call(c[i], s[i] * q, s[3] * q))
    outside = [[1, 4], [6, 4], [3, 2], [3, 7]].all? -> (p) (0..2).all? -> (i) near?(at(out, 8, p[0], p[1], i), c[i])
    check("[m[0]] at opacity [o]: inside the layer blended, outside untouched", inside && outside)
    fx.close
check("an unknown blend mode is refused", raises?("blend mode") -> FrameEffects.new(8, 8).image(swatch, 0, 0, mode: :dodge))

fx = FrameEffects.new(8, 8)
a = fx.image(swatch, -2, -1)
b = fx.image(swatch, 6, 7)
z = fx.image(swatch, 100, 100)
out = exact(fx, px)
on = ~0.4 * c[0] + s[0]
check("layers may hang over the edges", near?(at(out, 8, 1, 2, 0), on) && near?(at(out, 8, 2, 2, 0), c[0]) && near?(at(out, 8, 7, 7, 0), on) && near?(at(out, 8, 5, 7, 0), c[0]))
a.opacity = 0
b.x = 0
b.y = 0
out = exact(fx, px)
check("opacity and position are live", near?(at(out, 8, 0, 0, 0), on) && near?(at(out, 8, 3, 3, 0), on) && near?(at(out, 8, 7, 7, 0), c[0]))
b.x = 1.25
b.y = 2
out = exact(fx, px)
edge = ~0.75 * s[0] + c[0] * (~1.0 - ~0.75 * s[3])
last = ~0.25 * s[0] + c[0] * (~1.0 - ~0.25 * s[3])
check("a fractional position interpolates", near?(at(out, 8, 1, 3, 0), edge) && near?(at(out, 8, 2, 3, 0), on) && near?(at(out, 8, 5, 3, 0), last) && near?(at(out, 8, 0, 3, 0), c[0]))
fx.close

# A resized image keeps its aspect ratio.
fx = FrameEffects.new(64, 64)
e = fx.image(swatch, 0, 0, width: 16)
check("width: alone keeps the aspect ratio", e.width == 16 && e.height == 16)
fx.close

# ---- blur ----

# The true Gaussian (doubles, out to 6 sigma, border repeated) at one pixel.
-> gauss_at(px, w, h, sigma, x, y, c)
  r = (sigma * ~6.0).ceil.to_i ## i64
  g = f64[2 * r + 1]
  sum = ~0.0 ## f64
  i = 0 - r ## i64
  while i <= r
    v = Math.exp(~0.0 - i * i / (~2.0 * sigma * sigma)) ## f64
    g[i + r] = v
    sum += v
    i += 1
  acc = ~0.0 ## f64
  j = 0 - r ## i64
  while j <= r
    yy = y + j ## i64
    yy = 0 if yy < 0
    yy = h - 1 if yy >= h
    row = ~0.0 ## f64
    i = 0 - r
    while i <= r
      xx = x + i ## i64
      xx = 0 if xx < 0
      xx = w - 1 if xx >= w
      row += g[i + r] * px[(yy * w + xx) * 4 + c]
      i += 1
    acc += g[j + r] * row
    j += 1
  acc / (sum * sum * ~255.0)

BW = 203
BH = 117
field = noise(BW, BH)
# Large flat areas and hard edges as well as noise.
i = 0
while i < BW * BH
  x = i % BW
  y = i / BW
  if x > 60 && x < 140 && y > 30 && y < 90
    v = x < 100 ? 255 : 0
    field[i * 4] = v
    field[i * 4 + 1] = 255 - v
    field[i * 4 + 2] = v
  i += 1
points = [[0, 0], [1, 1], [202, 116], [0, 60], [101, 0], [99, 60], [100, 60], [101, 61], [61, 31], [60, 90], [140, 89], [150, 100], [37, 71], [180, 13], [202, 50], [120, 116]]
[0.8, 2.5, 4, 5.5, 8, 13, 24].each -> (sigma)
  fx = FrameEffects.new(BW, BH)
  fx.blur(sigma)
  out = exact(fx, field)
  worst = ~0.0
  points.each -> (p)
    (0..2).each -> (ch)
      d = (at(out, BW, p[0], p[1], ch) - gauss_at(field, BW, BH, sigma.to_f, p[0], p[1], ch)).abs
      worst = d if d > worst
  check("blur [sigma]: within [(worst * 1000000).round] millionths of the true Gaussian (step [fx.effects[0].plan.step])", worst < ~0.0001)
  fx.close
check("a sigma out of range is refused", raises?("sigma") -> FrameEffects.new(8, 8).blur(0))

# ---- glow, order ----

fx = FrameEffects.new(BW, BH)
fx.grade(contrast: 0.8)
fx.glow(8, opacity: 0.4)
out = exact(fx, field)
ok = points.all? -> (p)
  v = (field[(p[1] * BW + p[0]) * 4] / ~255.0 - ~0.5) * ~0.8 + ~0.5
  g = (gauss_at(field, BW, BH, ~8.0, p[0], p[1], 0) - ~0.5) * ~0.8 + ~0.5
  near?(at(out, BW, p[0], p[1], 0), v + ~0.4 * (g - v * g), ~0.0002)
check("grade then glow: the graded picture's blur screened over it", ok)
fx.close

fx = FrameEffects.new(BW, BH)
fx.image(swatch, 100, 50)
fx.blur(6)
fx.blur(5)
fx.image(swatch, 0, 0)
out = exact(fx, field)
fx2 = FrameEffects.new(BW, BH)
fx2.image(swatch, 100, 50)
fx2.blur(Math.sqrt(~61.0))
out2 = exact(fx2, field)
# Away from the border, which each blur repeats anew.
apart = ([[100, 50], [99, 60], [102, 53], [120, 58]].map -> (p) (at(out, BW, p[0], p[1], 1) - at(out2, BW, p[0], p[1], 1)).abs).max
check("a layer under two blurs is blurred twice: 6 and 5 make sqrt 61 ([(apart * 1000000).round] millionths)", apart < ~0.0003)
b0 = at(out2, BW, 1, 1, 0)
check("a layer after the blurs is not blurred", (at(out, BW, 1, 1, 0) - (s[0] + b0 * ~0.4)).abs < ~0.02)
fx.close
fx2.close

# ---- text ----

fx = FrameEffects.new(320, 120)
t = fx.text("Tungsten", 20, 80, size: 48, weight: "bold", fill: "#ffffff")
got = fx.render(flat(320, 120, [0, 0, 0, 255]))
direct = Canvas.new(320, 120, background: "#000")
direct.text(20, 80, "Tungsten", size: 48, weight: "bold", fill: "#ffffff")
ref = u8[320 * 120 * 4]
ccall("w_media_copy_rows", ref, 0, 1280, direct.data_pointer, 0, direct.stride, 1280, 120)
worst = 0
i = 0
while i < got.size
  d = (got[i] - ref[i]).abs
  worst = d if d > worst
  i += 1
check("text looks as Canvas draws it on the picture ([worst] codes apart at most)", worst <= 3)
t.x = 10000
check("text moved out of the frame is gone", fx.render(flat(320, 120, [0, 0, 0, 255])) == flat(320, 120, [0, 0, 0, 255]))
fx.close
fx = FrameEffects.new(320, 120)
fx.text("mid", 160, 60, size: 40, anchor: :middle, baseline: :middle, fill: "#fff")
got = fx.render(flat(320, 120, [0, 0, 0, 255]))
left = 0
right = 0
y = 0
while y < 120
  x = 0
  while x < 160
    left += got[(y * 320 + x) * 4]
    right += got[(y * 320 + 160 + x) * 4]
    x += 1
  y += 1
check("anchor and baseline work", left > 5000 && right > 5000)
fx.close

# ---- sources ----

fx = FrameEffects.new(BW, BH)
fx.grade(saturation: 0.5)
want = fx.render(field)
wide = ByteArray.new((BW * 4 + 13) * BH + 5)
ccall("w_media_copy_rows", wide, 5, BW * 4 + 13, field, 0, nil, BW * 4, BH)
check("odd strides and offsets", fx.render(wide, stride: BW * 4 + 13, offset: 5) == want)
swapped = ByteArray.new(field.size)
floats = metal_buffer(DEV, BW * BH * 16)
i = 0
while i < BW * BH
  swapped[i * 4] = field[i * 4 + 2]
  swapped[i * 4 + 1] = field[i * 4 + 1]
  swapped[i * 4 + 2] = field[i * 4]
  metal_buffer_write_f32(floats, i * 4, field[i * 4] / ~255.0)
  metal_buffer_write_f32(floats, i * 4 + 1, field[i * 4 + 1] / ~255.0)
  metal_buffer_write_f32(floats, i * 4 + 2, field[i * 4 + 2] / ~255.0)
  i += 1
check("BGRA frames", fx.render(swapped, input: :bgra) == want)
check("RGBA32F frames", fx.render(floats, input: :rgba32f) == want)
fx.close

# ---- into the encoder ----

W = 640
H = 480
frame = noise(W, H)
fx = FrameEffects.new(W, H)
fx.grade(contrast: 0.7, saturation: 0.9)
fx.glow(12, opacity: 0.3)
fx.image(swatch, 11, 13, width: 40)
soft = exact(fx, frame)
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1], effects: fx)
surface = ccall("w_media_encoder_surface", enc.handle)
target = FrameTarget.surface(surface, 0)
pass = FramePass.new(W, H, fx, nil, 1)
source = FrameSource.pixels(frame, 0, nil, W, H, "rgba", false)
metal_command_buffer_wait(pass.run(source, target))
all = ccall("w_media_surface_bytes", surface)
worst_y = 0
worst_c = 0
off = 0
y = 0
while y < H
  x = 0
  while x < W
    lum = ~0.2126 * at(soft, W, x, y, 0) + ~0.7152 * at(soft, W, x, y, 1) + ~0.0722 * at(soft, W, x, y, 2)
    code = (all[(y * W + x) * 2] + all[(y * W + x) * 2 + 1] * 256) / 64
    d = (code - (64 + ~876.0 * lum)).abs
    worst_y = d if d > worst_y
    x += 7
  y += 5
y = 0
while y < H
  x = 2
  while x < W
    m = [~0.0, ~0.0, ~0.0]
    [[0, 0], [0, 1]].each -> (o)
      [[-1, 1], [0, 2], [1, 1]].each -> (t)
        (0..2).each -> (ch) m[ch] += t[1] * at(soft, W, x + t[0], y + o[1], ch) / ~8.0
    lum = ~0.2126 * m[0] + ~0.7152 * m[1] + ~0.0722 * m[2]
    o = W * H * 2 + (y / 2 * W + x) * 2
    cb = (all[o] + all[o + 1] * 256) / 64
    cr = (all[o + 2] + all[o + 3] * 256) / 64
    d = (cb - (512 + ~896.0 * (m[2] - lum) / ~1.8556)).abs
    worst_c = d if d > worst_c
    d = (cr - (512 + ~896.0 * (m[0] - lum) / ~1.5748)).abs
    worst_c = d if d > worst_c
    x += 14
  y += 6
check("the encoder gets the unrounded result in 10 bits (at most [worst_y.round(4)] / [worst_c.round(4)] of a code off)", worst_y < ~0.502 && worst_c < ~0.502)
source.release
target.release
pass.close
ccall("w_media_surface_release", surface)
enc.close
fx.close

-> means(path)
  dec = VideoDecoder.new(path, format: :nv12)
  r = []
  while (p = dec.read) != nil
    s = 0 ## i64
    n = W * H ## i64
    i = 0 ## i64
    while i < n
      s += p[i] ## i64
      i += 1
    r.push(s * ~1.0 / n)
  dec.close
  r

TMP = "/tmp/tungsten_media_effects_spec_" + OS.capture("echo $PPID").strip()
Dir.mkdir_p(TMP)
grey = flat(W, H, [128, 128, 128, 255])

-> encode_with(path, fx, frames, &)
  enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1], effects: fx)
  frames.times -> (i) yield enc, i
  mux = Mux.new(path, rate: [30, 1])
  mux.append(enc.segment)
  mux.close
  enc.close

white = Canvas.new(W, H, background: "#fff")
fx = FrameEffects.new(W, H)
fx.grade(contrast: 0.5)
veil = fx.image(white, 0, 0, opacity: 0)
encode_with(TMP + "/fade.mp4", fx, 20) -> (enc, i)
  veil.opacity = i / ~19.0
  enc.encode(grey)
got = means(TMP + "/fade.mp4")
base = (128 / ~255.0 - ~0.5) * ~0.5 + ~0.5
check("a fade animated frame by frame, in order", got.size == 20 && (0..19).all? -> (i) (got[i] - (16 + 219 * (base + (1 - base) * i / ~19.0))).abs < ~1.0)
veil.opacity = 0.5
dec = VideoDecoder.new(TMP + "/fade.mp4", format: :p010)
encode_with(TMP + "/again.mp4", fx, 20) -> (enc, i) enc.encode(dec.surface)
dec.close
twice = means(TMP + "/again.mp4")
ok = twice.size == 20 && (0..19).all? -> (i)
  v = ((got[i] - 16) / ~219.0 - ~0.5) * ~0.5 + ~0.5
  (twice[i] - (16 + 219 * (v * ~0.5 + ~0.5))).abs < ~1.0
check("effects on decoded surfaces", ok)
check("effects of another size are refused", raises?("640x480") -> VideoEncoder.new(1280, 720, effects: fx))
fx.close

OS.capture("rm -rf [TMP]")
<< "ALL PASS media_effects_spec ([passed.load()] checks)"
