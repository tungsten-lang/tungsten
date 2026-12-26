# spec: compiled -- media encodes through VideoToolbox and Metal, linked only into compiled programs
# spec: interpreter-rejects -- media is compiled-only
# The GPU half of VideoEncoder (core/media/frame_gpu.w, core/media/kernels.w).
#
# Checks: exact Y'CbCr codes of known colours; for every 8-bit RGB triple the
# GPU's luma is the exact rounding of the BT.709 value, and the CPU converter
# agrees but for 53 (10-bit) and 15 (8-bit) triples whose value lies halfway
# between two codes, by one code; chroma is the CPU's bit for bit, in
# 8 and 10 bits, 4:2:0 and 4:2:2, each siting, RGBA / BGRA / ARGB, odd sizes and
# strides wider than the row; the same through the encoder's own pixel
# buffers; frames from a ByteArray (reused at once), an address, an Mmap, a
# Metal buffer and a misaligned offset come out in order, with B-frames, as
# the CPU path's do; convert: :cpu and machines without Metal encode the same.
#
# Run:
#   bin/tungsten spec/core/media_gpu_spec.w
#   TUNGSTEN_MEDIA_NO_METAL=1 bin/tungsten spec/core/media_gpu_spec.w   # the fallback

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

if !VideoEncoder.available?
  << "ALL PASS media_gpu_spec (no media on this platform)"
  exit(0)

# ---- helpers ----

# A frame every pixel of which depends on its place, and is not smooth.
-> noise(w, h, stride, seed) (i64 i64 i64 i64)
  px = ByteArray.new(stride * h)
  i = 0 ## i64
  n = stride * h ## i64
  s = seed ## i64
  while i < n
    s = (s * 1103515245 + 12345) & 0x7FFF_FFFF
    px[i] = (s >> 16) & 255
    i += 1
  px

-> flat(w, h, r, g, b)
  px = ByteArray.new(w * h * 4)
  i = 0
  while i < w * h
    px[i * 4] = r
    px[i * 4 + 1] = g
    px[i * 4 + 2] = b
    px[i * 4 + 3] = 255
    i += 1
  px

# [Y' bytes, CbCr bytes] of the GPU converter, tight rows.
-> gpu_convert(px, w, h, stride, input, bits, vsub, siting)
  sz = bits == 8 ? 1 : 2
  cw = (w + 1) / 2 * 2
  ch = (h + vsub - 1) / vsub
  g = media_gpu()
  y = metal_buffer(g[:device], w * h * sz)
  c = metal_buffer(g[:device], cw * ch * sz)
  pass = FramePass.new(w, h, nil, nil, 1)
  source = FrameSource.pixels(px, 0, stride, w, h, input, false)
  target = FrameTarget.new(bits, vsub, siting, y, c, w, cw)
  metal_command_buffer_wait(pass.run(source, target))
  source.release
  pass.close
  yb = ByteArray.new(w * h * sz)
  cb = ByteArray.new(cw * ch * sz)
  ccall("w_media_copy_rows", yb, 0, nil, y, 0, nil, w * h * sz, 1)
  ccall("w_media_copy_rows", cb, 0, nil, c, 0, nil, cw * ch * sz, 1)
  target.release
  [yb, cb]

# The CPU converter's planes, split the same way.
-> cpu_convert(px, w, h, stride, input, bits, vsub, siting)
  name = vsub == 2 ? (bits == 8 ? "nv12" : "p010") : (bits == 8 ? "nv16" : "p210")
  all = ccall("w_media_convert", px, w, h, stride, input, name, ["left", "center", "topleft"][siting])
  sz = bits == 8 ? 1 : 2
  cn = (w + 1) / 2 * 2 * ((h + vsub - 1) / vsub) * sz
  yb = ByteArray.new(w * h * sz)
  cb = ByteArray.new(cn)
  ccall("w_media_copy_rows", yb, 0, nil, all, 0, nil, w * h * sz, 1)
  ccall("w_media_copy_rows", cb, 0, nil, all, w * h * sz, nil, cn, 1)
  [yb, cb]

# [samples that differ, largest difference in codes]
-> difference(a, b, bits)
  n = a.size ## i64
  return [-1, -1] if b.size != n
  count = 0 ## i64
  most = 0 ## i64
  i = 0 ## i64
  if bits == 8
    while i < n
      d = (a[i] ## i64) - (b[i] ## i64) ## i64
      d = 0 - d if d < 0
      count += 1 if d != 0
      most = d if d > most
      i += 1
  else
    while i < n
      va = (a[i] ## i64) + (a[i + 1] ## i64) * 256 ## i64
      vb = (b[i] ## i64) + (b[i + 1] ## i64) * 256 ## i64
      d = (va - vb) / 64 ## i64
      d = 0 - d if d < 0
      count += 1 if va != vb
      most = d if d > most
      i += 2
  [count, most]

-> u16_at(b, i)
  b[i * 2] + b[i * 2 + 1] * 256

# Mean luma code (8-bit) of each frame of a movie.
-> frame_means(path)
  dec = VideoDecoder.new(path, format: :nv12)
  means = []
  while (px = dec.read) != nil
    n = dec.width * dec.height ## i64
    s = 0 ## i64
    i = 0 ## i64
    while i < n
      s += px[i] ## i64
      i += 16
    means.push((s * ~16.0 / n).round)
  dec.close
  means

# The movie's frames one after another, as NV12.
-> movie_bytes(path)
  dec = VideoDecoder.new(path, format: :nv12)
  frames = []
  while (px = dec.read(u8[dec.frame_bytes])) != nil
    frames.push(px)
  dec.close
  frames

-> psnr(a, b)
  s = 0 ## i64
  n = a.size ## i64
  i = 0 ## i64
  while i < n
    d = (a[i] ## i64) - (b[i] ## i64) ## i64
    s += d * d
    i += 1
  return ~99.0 if s == 0
  ~10.0 * Math.log(~65025.0 * n / s) / Math.log(~10.0)

TMP = "/tmp/tungsten_media_gpu_spec_" + OS.capture("echo $PPID").strip()
Dir.mkdir_p(TMP)

-> movie(name, encoder)
  path = "[TMP]/[name].mp4"
  mux = Mux.new(path, rate: [30, 1])
  mux.append(encoder.segment)
  mux.close
  encoder.close
  path

METAL = media_gpu() != false

if !METAL
  # No Metal: the same encoder on the CPU, and clear errors for what needs it.
  enc = VideoEncoder.new(640, 360, codec: :hevc10, rate: [30, 1])
  check("without Metal the encoder converts on the CPU", enc.stats[:converter] == "cpu")
  12.times -> (i) enc.encode(flat(640, 360, i * 20, i * 20, i * 20))
  want = (0..11).map -> (i) (16 + ~219.0 * i * 20 / 255).round
  got = frame_means(movie("fallback", enc))
  check("without Metal: frames in order, right levels", got.size == 12 && (0..11).all? -> (i) (got[i] - want[i]).abs <= 1)
  check("without Metal convert: :metal says why", raises?("needs Metal") -> VideoEncoder.new(640, 360, convert: :metal))
  check("without Metal effects say why", raises?("needs Metal") -> FrameEffects.new(640, 360))
  check("without Metal effects are not available", !FrameEffects.available?)
  OS.capture("rm -rf [TMP]")
  << "ALL PASS media_gpu_spec ([passed.load()] checks, no Metal)"
  exit(0)

# ---- known colours ----

# [r, g, b, 10-bit Y', Cb, Cr, 8-bit Y', Cb, Cr], worked out by hand from
# Y' = .2126 R' + .7152 G' + .0722 B', Cb = (B' - Y') / 1.8556, Cr = (R' - Y') / 1.5748.
[[0, 0, 0, 64, 512, 512, 16, 128, 128],
 [255, 255, 255, 940, 512, 512, 235, 128, 128],
 [128, 128, 128, 504, 512, 512, 126, 128, 128],
 [255, 0, 0, 250, 409, 960, 63, 102, 240],
 [0, 255, 0, 691, 167, 105, 173, 42, 26],
 [0, 0, 255, 127, 960, 471, 32, 240, 118],
 [255, 255, 0, 877, 64, 553, 219, 16, 138]].each -> (t)
  px = flat(4, 2, t[0], t[1], t[2])
  ten = gpu_convert(px, 4, 2, 16, "rgba", 10, 2, 0)
  eight = gpu_convert(px, 4, 2, 16, "rgba", 8, 2, 0)
  ok10 = u16_at(ten[0], 0) == t[3] * 64 && u16_at(ten[1], 0) == t[4] * 64 && u16_at(ten[1], 1) == t[5] * 64
  ok8 = eight[0][0] == t[6] && eight[1][0] == t[7] && eight[1][1] == t[8]
  check("rgb([t[0]], [t[1]], [t[2]]) is [t[3]]/[t[4]]/[t[5]] in 10 bits, [t[6]]/[t[7]]/[t[8]] in 8", ok10 && ok8)

# ---- every colour ----

-> all_colours
  px = ByteArray.new(4096 * 4096 * 4)
  i = 0 ## i64
  while i < 16777216
    px[i * 4] = i & 255
    px[i * 4 + 1] = (i >> 8) & 255
    px[i * 4 + 2] = i >> 16
    px[i * 4 + 3] = 255
    i += 1
  px

# How many luma samples are not the exact rounding (halves up) of the real value.
-> inexact(y, bits)
  bad = 0 ## i64
  i = 0 ## i64
  while i < 16777216
    k = 2126 * (i & 255) + 7152 * ((i >> 8) & 255) + 722 * (i >> 16) ## i64
    if bits == 8
      bad += 1 if (y[i] ## i64) != (219 * k + 42075000) / 2550000
    else
      v = (y[i * 2] ## i64) + (y[i * 2 + 1] ## i64) * 256 ## i64
      bad += 1 if v != (876 * k + 164475000) / 2550000 * 64
    i += 1
  bad

every = all_colours()
[10, 8].each -> (bits)
  g = gpu_convert(every, 4096, 4096, 16384, "rgba", bits, 2, 0)
  c = cpu_convert(every, 4096, 4096, 16384, "rgba", bits, 2, 0)
  check("[bits]-bit luma of all 16,777,216 colours is exact", inexact(g[0], bits) == 0)
  dy = difference(g[0], c[0], bits)
  dc = difference(g[1], c[1], bits)
  << "     [bits]-bit luma: CPU and GPU differ for [dy[0]] colours, by at most [dy[1]] code; chroma for [dc[0]]"
  check("[bits]-bit luma: the CPU's differs for the known [bits == 10 ? 53 : 15], by one code", dy[1] == 1 && dy[0] == (bits == 10 ? 53 : 15))
  check("[bits]-bit chroma is the CPU's bit for bit", dc[0] == 0)

# ---- formats, sitings, sizes, strides ----

[[64, 48, 256], [35, 23, 140], [35, 23, 200], [2, 2, 8], [1, 1, 4]].each -> (s)
  px = noise(s[0], s[1], s[2], 7)
  worst = 0
  chroma = 0
  [8, 10].each -> (bits)
    [2, 1].each -> (vsub)
      [0, 1, 2].each -> (siting)
        ["rgba", "bgra", "argb"].each -> (input)
          g = gpu_convert(px, s[0], s[1], s[2], input, bits, vsub, siting)
          c = cpu_convert(px, s[0], s[1], s[2], input, bits, vsub, siting)
          d = difference(g[0], c[0], bits)[1]
          worst = d if d > worst
          chroma += difference(g[1], c[1], bits)[0]
  check("[s[0]]x[s[1]], stride [s[2]]: 36 conversions agree with the CPU", worst <= 1 && chroma == 0)

# ---- the encoder's own pixel buffers ----

[["hevc10", 10], ["hevc", 8], ["prores422", 10]].each -> (t)
  w = 1278
  h = 722
  px = noise(w, h, w * 4, 11)
  enc = VideoEncoder.new(w, h, codec: t[0], convert: :metal)
  surface = ccall("w_media_encoder_surface", enc.handle)
  target = FrameTarget.surface(surface, 0)
  pass = FramePass.new(w, h, nil, nil, 1)
  source = FrameSource.pixels(px, 0, nil, w, h, "rgba", false)
  metal_command_buffer_wait(pass.run(source, target))
  want = cpu_convert(px, w, h, w * 4, "rgba", t[1], target.vsub, 0)
  all = ccall("w_media_surface_bytes", surface)
  got = [ByteArray.new(want[0].size), ByteArray.new(want[1].size)]
  check("[t[0]]: the surface holds two planes", all.size == want[0].size + want[1].size)
  ccall("w_media_copy_rows", got[0], 0, nil, all, 0, nil, got[0].size, 1)
  ccall("w_media_copy_rows", got[1], 0, nil, all, got[0].size, nil, got[1].size, 1)
  dy = difference(got[0], want[0], t[1])
  dc = difference(got[1], want[1], t[1])
  check("[t[0]]: the kernel fills the encoder's planes (stride [target.stride], [t[1]]-bit, 4:2:[target.vsub == 2 ? 0 : 2])", dy[1] <= 1 && dc[0] == 0)
  source.release
  target.release
  pass.close
  ccall("w_media_surface_release", surface)
  enc.close

# ---- whole encodes ----

W = 640
H = 480
N = 40
LEVELS = (0..N - 1).map -> (i) 8 + i * 6

# N flat frames of rising grey with a B-frame encoder, each from `give`.
-> levels_ok?(path)
  got = frame_means(path)
  return false if got.size != N
  (0..N - 1).all? -> (i) (got[i] - (16 + ~219.0 * LEVELS[i] / 255)).abs <= ~1.5

enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1])
check("frames of 640 x 360 and up go to the GPU", enc.stats[:converter] == "metal")
one = ByteArray.new(W * H * 4)
counts = LEVELS.map -> (v)
  ccall("w_media_copy_rows", one, 0, nil, flat(W, H, v, v, v), 0, nil, W * H * 4, 1)
  enc.encode(one)
check("encode returns the frames in the open segment", counts == (1..N).to_a)
check("frames counts those still on the GPU", enc.frames == N)
seg = enc.segment
check("the segment has B-frames", seg.frames == N && seg.pts != seg.pts.sort)
mux = Mux.new("[TMP]/bytes.mp4", rate: [30, 1])
mux.append(seg)
mux.close
st = enc.stats
check("stats tell the GPU's time", st[:gpu_s] > 0 && st[:frames] == N)
enc.close
check("one ByteArray refilled after every encode: levels in order", levels_ok?("[TMP]/bytes.mp4"))

raw = File.open("[TMP]/frames.rgba", "w")
LEVELS.each -> (v) raw.write(flat(W, H, v, v, v))
raw.close
m = File.mmap("[TMP]/frames.rgba")
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1])
N.times -> (i) enc.encode(m, W * 4, i * W * H * 4)
check("an Mmap with offsets: levels in order", levels_ok?(movie("mmap", enc)))
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1], convert: :cpu)
N.times -> (i) enc.encode(m, W * 4, i * W * H * 4)
check("convert: :cpu stays on the CPU", enc.stats[:converter] == "cpu")
check("an Mmap on the CPU path: levels in order", levels_ok?(movie("mmap_cpu", enc)))
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1])
check("an Mmap too short for the frame is refused", raises?("too short") -> enc.encode(m, W * 4, N * W * H * 4 - 4))
enc.close
m.close
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1])
check("a closed Mmap is refused", raises?("closed") -> enc.encode(m, W * 4, 0))
check("a stride below the row is refused", raises?("stride") -> enc.encode(one, W * 4 - 4))
check("a short ByteArray is refused", raises?("too short") -> enc.encode(ByteArray.new(100)))
enc.close

# A Metal buffer the program fills on its own queue, never waiting.
dev = media_gpu()[:device]
queue = metal_queue(dev)
shared = metal_buffer(dev, W * H * 4)
level = metal_buffer(dev, 4 * N)
fill = metal_pipeline(metal_compile_source(dev, "#include <metal_stdlib>\nusing namespace metal;\nkernel void fill(device uint *o \[\[buffer(0)]], constant uint *v \[\[buffer(1)]], constant uint &k \[\[buffer(2)]], uint i \[\[thread_position_in_grid]]) { o\[i] = v\[k]; }"), "fill")
LEVELS.each_with_index -> (v, i) metal_buffer_write_i32(level, i, v + v * 256 + v * 65536)
index = (0..N - 1).map -> (i)
  b = metal_buffer(dev, 4)
  metal_buffer_write_i32(b, 0, i)
  b
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1], queue: queue)
draws = []
N.times -> (i)
  metal_batch_begin(queue)
  metal_dispatch_n(queue, fill, [shared, level, index[i]], W * H)
  draws.push(metal_batch_commit_async(queue))
  enc.encode(shared)
check("a Metal buffer redrawn on the encoder's queue without waiting: levels in order", levels_ok?(movie("queue", enc)))
draws.each -> (cb) metal_command_buffer_wait(cb)
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1])
N.times -> (i)
  metal_dispatch_n(queue, fill, [shared, level, index[i]], W * H)
  enc.encode(shared)
check("a Metal buffer without queue: levels in order", levels_ok?(movie("buffer", enc)))

# The same picture by every road: padded rows, an odd offset, an address, BGRA.
-> picture(frame, stride, lead, swap)
  px = ByteArray.new(lead + stride * H)
  y = 0 ## i64
  while y < H
    x = 0 ## i64
    while x < W
      o = lead + y * stride + x * 4 ## i64
      px[o + (swap ? 2 : 0)] = (x * 255 / W + frame * 3) & 255
      px[o + 1] = y * 255 / H
      px[o + (swap ? 0 : 2)] = ((x + y) / 4) & 255
      px[o + 3] = 255
      x += 1
    y += 1
  px

-> encode_picture(name, stride, lead, swap, opts)
  enc = VideoEncoder.new(W, H, {codec: :hevc10, rate: [30, 1], quality: 0.8, input: swap ? :bgra : :rgba}.merge(opts))
  12.times -> (i) enc.encode(picture(i, stride, lead, swap), stride, lead)
  movie_bytes(movie(name, enc))

ref = encode_picture("cpu", W * 4, 0, false, convert: :cpu)
[["tight", W * 4, 0, false], ["padded", W * 4 + 256, 0, false], ["odd offset", W * 4 + 64, 3, false], ["odd stride", W * 4 + 7, 0, false],
 ["bgra", W * 4, 0, true]].each -> (t)
  got = encode_picture(t[0].replace(" ", "_"), t[1], t[2], t[3], convert: :metal)
  worst = ~99.0
  got.each_with_index -> (f, i)
    p = psnr(f, ref[i])
    worst = p if p < worst
  check("[t[0]] rows on the GPU: the CPU path's movie ([worst.round(1)] dB or better)", got.size == ref.size && worst > 45)

# ---- decoded surfaces ----

dec = VideoDecoder.new("[TMP]/cpu.mp4", format: :p010)
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [30, 1], quality: 0.9)
n = 0
while (s = dec.surface) != nil
  n += 1 if s.frame == n && s.width == W
  enc.encode(s)
dec.close
again = movie_bytes(movie("surface", enc))
worst = ~99.0
again.each_with_index -> (f, i)
  p = psnr(f, ref[i])
  worst = p if p < worst
check("decode to surfaces, encode them: the same movie ([worst.round(1)] dB)", n == 12 && again.size == 12 && worst > 42)

# ---- refusals and small frames ----

check("small frames stay on the CPU", (VideoEncoder.new(320, 180)).stats[:converter] == "cpu")
check("24-bit input stays on the CPU", (VideoEncoder.new(W, H, input: :rgb24)).stats[:converter] == "cpu")
check("24-bit input with convert: :metal is refused", raises?("rgb24") -> VideoEncoder.new(W, H, input: :rgb24, convert: :metal))
check("an unknown convert: is refused", raises?("convert") -> VideoEncoder.new(W, H, convert: :gpu))
small = VideoEncoder.new(64, 64, convert: :metal)
small.encode(flat(64, 64, 9, 9, 9))
check("convert: :metal takes small frames too", small.stats[:converter] == "metal" && small.segment.frames == 1)
small.close

OS.capture("rm -rf [TMP]")
<< "ALL PASS media_gpu_spec ([passed.load()] checks)"
