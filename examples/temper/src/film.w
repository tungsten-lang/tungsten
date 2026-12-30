# Temper, a two-minute Tungsten film based on Heat.
# 120 bpm, one bar every two seconds. Scene functions for the inherited
# shots take local time in the original cut. See frame for the new edit.
use core/metal

ROOT = __DIR__ + "/../"
SCALE = Env.get("FILM_SCALE", "1").to_i
FPS = Env.get("FILM_FPS", "60").to_i
W = 1920 * SCALE
H = 1080 * SCALE
SIM = 60 / FPS              # simulation steps a frame
FILM_END = ~120.0
CODEC = Env.get("FILM_CODEC", "hevc10") == "h264" ? :h264 : :hevc10
RATE = Env.get("FILM_MBPS", SCALE == 1 ? "40" : "110").to_i * 1000000
SANS = "Avenir Next"
MONO = "Menlo"
WHITE = "#fff4e4"
ASH = "#a79c90"
AMBER = "#f5b04a"
RED = "#ff5a4a"

# ------------------------------------------------------------------------------------------------ numbers
-> clampf(v, lo, hi) (f64 f64 f64) f64
  r = v ## f64
  r = lo if r < lo
  r = hi if r > hi
  r

# 0 before a, 1 after a + w
-> ramp(t, a, w) (f64 f64 f64) f64
  clampf((t - a) / w, ~0.0, ~1.0)

-> smooth(u) (f64) f64
  r = clampf(u, ~0.0, ~1.0) ## f64
  r * r * (~3.0 - ~2.0 * r)

# fast in, long settle
-> settle(u) (f64) f64
  r = clampf(u, ~0.0, ~1.0) ## f64
  k = ~1.0 - r ## f64
  ~1.0 - k * k * k * k * k

# a window: rises over fin at a, falls over fout before b
-> window(t, a, b, fin, fout) (f64 f64 f64 f64 f64) f64
  x = ramp(t, a, fin) ## f64
  y = ~1.0 - ramp(t, b - fout, fout) ## f64
  smooth(x) * smooth(y)

-> mixf(a, b, u) (f64 f64 f64) f64
  a + (b - a) * u

-> exp_decay(t, a, half) (f64 f64 f64) f64
  return ~0.0 if t < a
  Math.exp((a - t) / half * ~0.6931)

-> fl(i)
  i + ~0.0

# ------------------------------------------------------------------------------------------------ the GPU
DEV = metal_device()
LIB = metal_compile_source(DEV, read_file(ROOT + "src/kernels.metal"))
QUEUE = metal_queue(DEV)
PIPES = {}

-> pipe(name)
  PIPES[name] = metal_pipeline(LIB, name) if PIPES[name] == nil
  PIPES[name]

-> run(name, bufs, threads)
  metal_dispatch_n(QUEUE, pipe(name), bufs, threads)

-> params(values)
  b = metal_buffer(DEV, 256)
  i = 0
  while i < values.size
    metal_buffer_write_f32(b, i, values[i] + ~0.0)
    i += 1
  b

BUF = {}
-> buffer(name, bytes)
  BUF[name] = metal_buffer(DEV, bytes) if BUF[name] == nil
  BUF[name]

SW = W / 4
SH = H / 4
TW = SW / 4
TH = SH / 4
HDR = metal_buffer(DEV, W * H * 16)
UI_BUF = metal_buffer(DEV, W * H * 4)
HOT_BUF = metal_buffer(DEV, W * H * 4)
OUT_BUF = metal_buffer(DEV, W * H * 4)
NEAR_A = metal_buffer(DEV, SW * SH * 16)
NEAR_B = metal_buffer(DEV, SW * SH * 16)
STREAK = metal_buffer(DEV, SW * SH * 16)
STREAK_B = metal_buffer(DEV, SW * SH * 16)
WIDE_A = metal_buffer(DEV, TW * TH * 16)
WIDE_B = metal_buffer(DEV, TW * TH * 16)
P = metal_buffer(DEV, 256)
Q = metal_buffer(DEV, 256)
D_SHRINK1 = params([W, H])
D_SHRINK2 = params([SW, SH])
D_NEAR_H = params([SW, SH, 1, 0, ~4.5 * SCALE, 0])
D_NEAR_V = params([SW, SH, 0, 1, ~4.5 * SCALE, 0])
D_WIDE_H = params([TW, TH, 1, 0, ~9.0 * SCALE, 0])
D_WIDE_V = params([TW, TH, 0, 1, ~9.0 * SCALE, 0])
D_STREAK = params([SW, SH, 1, 0, ~42.0 * SCALE, ~1.4])
D_STREAK_V = params([SW, SH, 0, 1, ~1.0, 0])

-> setp(i, v)
  metal_buffer_write_f32(P, i, v + ~0.0)

-> setq(i, v)
  metal_buffer_write_f32(Q, i, v + ~0.0)

UI = Canvas.new(1920, 1080, scale: SCALE)
HOT = Canvas.new(1920, 1080, scale: SCALE)

UI_VIEW = metal_buffer_view(UI_BUF, 8, W * H * 4)
HOT_VIEW = metal_buffer_view(HOT_BUF, 8, W * H * 4)
OUT_VIEW = metal_buffer_view(OUT_BUF, 8, W * H * 4)

-> upload(canvas, view)
  src = canvas.data_pointer ## i64
  n = W * H * 4 ## i64
  dst = ccall_nobox("w_u8_live_data_ptr", view) ## i64
  ccall_nobox("memcpy", dst, src, n)

# the look of the frame being drawn; every scene may change it
LOOK = {ui: ~1.0, hot: ~5.0, picture: ~1.0, near: ~0.16, wide: ~0.10, streak: ~0.05, fringe: ~0.004, exposure: ~1.0, vignette: ~0.55, grain: ~0.05, flash: ~0.0, fade: ~1.0, shake: ~0.0, zoom: ~0.0, blur: ~0.0}

-> reset_look
  LOOK[:ui] = ~1.0
  LOOK[:hot] = ~5.0
  LOOK[:picture] = ~1.0
  LOOK[:near] = ~0.16
  LOOK[:wide] = ~0.10
  LOOK[:streak] = ~0.05
  LOOK[:fringe] = ~0.0016
  LOOK[:exposure] = ~1.0
  LOOK[:vignette] = ~0.55
  LOOK[:grain] = ~0.05
  LOOK[:flash] = ~0.0
  LOOK[:fade] = ~1.0
  LOOK[:shake] = ~0.0
  LOOK[:zoom] = ~0.0
  LOOK[:blur] = ~0.0

# ------------------------------------------------------------------------------------------------ type

# Letters arrive one after another, each rising a little as it clears.
-> reveal(c, x, y, s, size, u, opts)
  font = {size: size, family: SANS, weight: 600, fill: WHITE, spacing: 0}
  font = font.merge(opts)
  anchor = opts[:anchor]
  total = c.text_width(s, font)
  px = x + ~0.0
  px = x - total / ~2.0 if anchor == "middle"
  px = x - total if anchor == "end"
  font.delete(:anchor)
  chars = s.chars
  n = chars.size
  k = 0
  done = ""
  while k < n
    ch = chars[k]
    a = settle(clampf(u * (n + ~9.0) / ~9.0 - k / ~9.0, ~0.0, ~1.0))
    if a > ~0.003
      at = k == 0 ? ~0.0 : c.text_width(done, font)
      c.text(px + at, y + (~1.0 - a) * size * ~0.22, ch, font.merge({opacity: a}))
    done = done + ch
    k += 1
  total

# Typed code: characters appear one by one behind a glowing cursor. parts: [[text, colour], ...]
-> typed(x, y, parts, size, u, cursor)
  total = 0
  parts.each -> (r)
    total += r[0].chars.size
  show = (u * total).floor.to_i
  show = total if show > total
  px = x + ~0.0
  left = show
  i = 0
  while i < parts.size && left > 0
    letters = parts[i][0].chars
    used = letters.size
    used = left if used > left
    s = letters.slice(0, used).join("")
    UI.text(px, y, s, size: size, family: MONO, fill: parts[i][1])
    px += UI.text_width(s, size: size, family: MONO)
    left -= used
    i += 1
  if cursor > ~0.0
    HOT.rect(px + size * ~0.08, y - size * ~0.80, size * ~0.50, size * ~1.02, fill: "#ff9a3c", opacity: cursor * ~0.55)
  px

# a soft darkening of the picture behind type
-> scrim_low(top, o)
  UI.rect(-20, top, 1960, 1100 - top, fill: Canvas.linear(0, top, 0, 1080, [[0, "#00000000"], [~0.30, "#00000090"], [~0.60, "#000000dc"], [1, "#000000f0"]]), opacity: o)

-> scrim_pool(cx, cy, rx, ry, o)
  UI.save
  UI.translate(cx, cy)
  UI.scale_by(ry / ~100.0)
  UI.ellipse(0, 0, rx / ry * ~100.0, 100, fill: Canvas.radial(~0.5, ~0.5, ~0.5, [[0, "#000000f8"], [~0.50, "#000000ec"], [~0.80, "#00000070"], [1, "#00000000"]], units: :bbox), opacity: o)
  UI.restore

-> caption(t, a, b, s, y, size)
  o = window(t, a, b, ~0.45, ~0.35)
  return 0 if o <= ~0.002
  u = ramp(t, a, ~0.9)
  UI.save
  UI.alpha = o
  reveal(UI, 960, y, s, size, u, {anchor: "middle"})
  UI.restore
  0

# ------------------------------------------------------------------------------------------------ the mark
CAP_L = "M228 98 L307 98 L290 145 L244 145 Z"
CAP_R = "M318 98 L412 98 L396 145 L301 145 Z"
STEM = "M295 156 L346 156 L321 239 L270 239 Z"
SEAM = "M307 101 L293 141"

# The T of Tungsten, its pieces sliding home as u goes 0..1; heat 0..1 lights them.
-> mark(cx, cy, k, u, heat, opacity)
  return 0 if opacity <= ~0.003
  v = settle(u)
  off = (~1.0 - v) * ~150.0
  copper = Canvas.linear(235, 85, 330, 255, [[0, "#ffd196"], [~0.27, "#f89b56"], [~0.52, "#c86536"], [1, "#662b22"]])
  rows = [[CAP_L, ~0.0 - off, ~0.0 - off * ~0.25], [CAP_R, off, ~0.0 - off * ~0.25], [STEM, ~0.0, off]]
  i = 0
  while i < 3
    r = rows[i]
    [UI, HOT].each_with_index -> (c, layer)
      c.save
      c.alpha = layer == 0 ? opacity * v : opacity * v * heat
      c.translate(cx, cy)
      c.scale_by(k)
      c.translate(~0.0 - ~320.0 + r[1], ~0.0 - ~168.0 + r[2])
      if layer == 0
        c.path(r[0], fill: copper)
      else
        c.path(r[0], fill: "#ff9b46")
      c.restore
    i += 1
  HOT.save
  HOT.alpha = opacity * v
  HOT.translate(cx, cy)
  HOT.scale_by(k)
  HOT.translate(~-320.0, ~-168.0)
  HOT.path(SEAM, stroke: "#ffd9a8", width: ~2.6, fill: "none", linecap: "round")
  HOT.restore
  0

# ------------------------------------------------------------------------------------------------ 0-12 cold
-> filament(t, heat, yaw, dist, tilt, spread, vis)
  setp(4, heat)
  setp(5, yaw)
  setp(6, dist)
  setp(7, tilt)
  setp(8, spread)
  setp(9, vis)
  setp(10, ~0.085)
  run("filament", [HDR, P], W * H)

-> scene_cold(t)
  warm = smooth(ramp(t, ~6.6, ~5.4))
  h = Math.pow(warm, ~1.7) * ~1.12
  filament(t, h, mixf(~0.62, ~0.10, smooth(t / ~12.0)), mixf(~3.9, ~2.55, smooth(t / ~12.0)), mixf(~0.30, ~0.06, smooth(t / ~12.0)), ~0.08 + warm * ~1.3, smooth(ramp(t, ~0.2, ~2.6)))
  LOOK[:near] = ~0.10 + h * ~0.12
  LOOK[:wide] = ~0.05 + h * ~0.13
  LOOK[:streak] = ~0.02 + h * ~0.10
  LOOK[:shake] = ramp(t, ~10.0, ~2.0) * ~0.0016

# ------------------------------------------------------------------------------------------------ 12-16 title
-> ground(x, y, strength, size, cold)
  setp(4, x)
  setp(5, y)
  setp(6, strength)
  setp(7, size)
  setp(8, cold)
  run("ground", [HDR, P], W * H)

-> sparks(amount, speed, heat, up)
  setp(10, amount)
  setp(11, speed)
  setp(12, heat)
  setp(13, up)
  metal_batch_barrier(QUEUE)
  run("sparks", [HDR, P], W * H)

-> scene_title(t)
  u = t - ~12.0
  ground(~0.5, ~0.42, ~0.55 * exp_decay(t, ~12.0, ~1.4) + ~0.07, ~0.62, ~1.0)
  sparks(~0.16 * exp_decay(t, ~12.0, ~2.4) + ~0.03, ~0.9, ~1.0, ~1.0)
  LOOK[:flash] = exp_decay(t, ~12.0, ~0.10) * ~3.2
  LOOK[:shake] = exp_decay(t, ~12.0, ~0.22) * ~0.010
  LOOK[:zoom] = exp_decay(t, ~12.0, ~0.25) * ~0.10 + u * ~0.006
  LOOK[:blur] = exp_decay(t, ~12.0, ~0.12) * ~0.16
  LOOK[:hot] = ~2.2 + ~7.0 * exp_decay(t, ~12.0, ~0.55)
  out = ~1.0 - ramp(t, ~15.6, ~0.4)
  mark(960, 400, ~2.35, ramp(t, ~12.0, ~0.28) * ~0.6 + ~0.4, ~0.25 + exp_decay(t, ~12.0, ~0.8), out)
  UI.save
  UI.alpha = out
  reveal(UI, 960, 745, "tungsten", 158, ramp(t, ~12.05, ~0.9), {anchor: "middle", weight: "bold", spacing: 4})
  reveal(UI, 960, 850, "pseudocode that runs", 50, ramp(t, ~13.9, ~1.0), {anchor: "middle", weight: 500, fill: AMBER, spacing: 2})
  UI.restore

# ------------------------------------------------------------------------------------------------ 16-32 units
# a card: start, end, headline, code lines [[text, colour]...], result, result colour, result size
OPC = "#ff9a4a"
NUM = "#ffd58a"
UNIT = "#8fd0c4"
CODE = "#f3e9dc"
CARDS = [
  {a: ~16.0, b: ~20.0, head: "Write the equation.", lines: [[["c", CODE], [" = ", OPC], ["299_792_458", NUM], [" m/s", UNIT]], [["m", CODE], [" = ", OPC], ["1", NUM], [" kg", UNIT]], [["<< ", OPC], ["m·c²", CODE]]], out: "≈8.988×10¹⁶ J", col: WHITE, size: 150},
  {a: ~20.0, b: ~24.0, head: "Change the units.", lines: [[["<< ", OPC], ["60", NUM], [" mph", UNIT], [" * ", OPC], ["90", NUM], [" min", UNIT], [" | ", OPC], ["km", UNIT]]], out: "144.84096 km", col: WHITE, size: 150},
  {a: ~24.0, b: ~28.0, head: "Catch the mistake.", lines: [[["<< ", OPC], ["2", NUM], [" m", UNIT], [" + ", OPC], ["2", NUM], [" lbs", UNIT]]], out: "error: quantity dimension mismatch in PLUS", col: RED, size: 60}
]

-> scene_units(t)
  k = 0
  while k < CARDS.size - 1 && t >= CARDS[k][:b]
    k += 1
  card = CARDS[k]
  a = card[:a]
  long = card[:b] - a > ~3.0
  u = t - a
  side = k % 2 == 0 ? ~0.82 : ~0.68
  ground(side + ~0.02 * Math.sin(t * ~0.8), ~0.62, ~0.12 + ~0.30 * exp_decay(t, a + (long ? ~2.0 : ~1.0), ~0.5), ~0.55, ~1.4)
  sparks(~0.035, ~0.35, ~0.8, ~1.0)
  enter = settle(u / ~0.45)
  leave = ramp(t, card[:b] - ~0.14, ~0.14)
  dy = (~1.0 - enter) * ~260.0 - leave * leave * ~420.0
  LOOK[:zoom] = exp_decay(t, a, ~0.16) * ~0.05 + u * ~0.004
  LOOK[:blur] = exp_decay(t, a, ~0.05) * ~0.10
  LOOK[:shake] = exp_decay(t, a, ~0.10) * ~0.0022
  LOOK[:fringe] = ~0.0016 + exp_decay(t, a, ~0.08) * ~0.03
  land = a + (long ? ~2.0 : ~1.0)
  [UI, HOT].each -> (c)
    c.save
    c.translate(0, dy)
    c.alpha = enter * (~1.0 - leave)
  reveal(UI, 210, 236, card[:head], 64, ramp(t, a + ~0.03, ~0.55), {weight: 600, fill: AMBER})
  n = card[:lines].size
  size = n > 1 ? 74 : 92
  y0 = n > 1 ? 396 : 470
  span = (land - a - ~0.22) / n
  i = 0
  while i < n
    v = ramp(t, a + ~0.10 + i * span, span * ~0.92)
    typed(210, y0 + i * 112, card[:lines][i], size, v, v > ~0.0 && (v < ~1.0 || i == n - 1) ? (t < land ? ~1.0 : ~0.0) : ~0.0) if v > ~0.0
    i += 1
  if t >= land
    r = t - land
    o = settle(r / ~0.30)
    yr = y0 + (n - 1) * 112 + ~70.0 + card[:size]
    glow = exp_decay(t, land, ~0.35)
    UI.text(210, yr, card[:out], size: card[:size], family: MONO, weight: "bold", fill: card[:col], opacity: o)
    HOT.text(210, yr, card[:out], size: card[:size], family: MONO, weight: "bold", fill: card[:col] == RED ? "#ff3a20" : "#ff9a3c", opacity: ~0.10 + ~0.9 * glow)
    LOOK[:shake] = LOOK[:shake] + exp_decay(t, land, ~0.10) * (card[:col] == RED ? ~0.006 : ~0.0025)
    LOOK[:flash] = exp_decay(t, land, ~0.07) * ~0.22
  UI.restore
  HOT.restore

# ------------------------------------------------------------------------------------------------ 32-44 Blood, GMP
# capture/bench.txt: "<row> <tungsten ms> <blood ms> <gmp ms or ->", from bench/labels.rb on this Mac
BENCH = {}
File.read(ROOT + "capture/bench.txt").split("\n").each -> (l)
  f = l.strip.split(" ")
  BENCH[f[0]] = [f[1].to_f, f[2].to_f, f[3] == "-" ? ~0.0 : f[3].to_f] if f.size == 4 && l[0] != "#"

-> ms_text(v)
  return v.round(0).to_i.to_s + " ms" if v >= ~50.0
  v.round(1).to_s + " ms"

# a wire from x0 as long as its time, with a bright head while it burns
-> wire(x0, y, len, full, h, hot, o)
  UI.rect(x0, y - h / 2, full, h, fill: "#241d18", rx: h / 2, opacity: o)
  return 0 if len < ~1.0
  g = Canvas.linear(x0, 0, x0 + len, 0, hot ? [[0, "#5a1c08"], [~0.6, "#ff7a1e"], [1, "#ffe2b0"]] : [[0, "#3a1410"], [~0.7, "#a8332a"], [1, "#e0644e"]])
  UI.rect(x0, y - h / 2, len, h, fill: g, rx: h / 2, opacity: o)
  HOT.rect(x0, y - h / 2, len, h, fill: g, rx: h / 2, opacity: o * (hot ? ~0.42 : ~0.10))
  HOT.circle(x0 + len, y, h * ~0.52, fill: "#ffd9a0", opacity: o * (hot ? ~0.9 : ~0.25))
  0

# The first quote is the full response to bench/opinion.rb. The second is
# the editor's own reaction to this production.
-> reviews(t)
  first = t < ~24.0
  a = first ? ~20.0 : ~24.0
  u = t - a
  filament(t, ~0.44 + u * ~0.04, ~1.18 - u * ~0.03, ~3.62 - u * ~0.12, ~0.62, ~1.6, ~0.24)
  scrim_pool(960, 550, 1320, 610, ~0.92)
  lines = first ? ["“Dimensional unit conversion", "in expressions is clever, but automatic", "formatting hides numeric precision.”"] : ["“I love that the language doing", "the physics can also draw the light", "and play the strings.”"]
  byline = first ? "QWEN4   /   35B-A3B     ·     ON THE SYNTAX" : "CODEX   /   GPT-6     ·     ON MAKING THIS FILM"
  UI.text(196, 266, byline, size: 32, family: MONO, fill: AMBER, opacity: settle(u * ~3.0))
  i = 0
  while i < 3
    reveal(UI, 190, 452 + 128 * i, lines[i], 84, ramp(u, ~0.12 * i, ~0.52), {weight: 600})
    i += 1
  LOOK[:zoom] = u * ~0.006
  LOOK[:fade] = ~1.0 - smooth(ramp(u, ~3.8, ~0.2))

-> plunge(t)
  u = t - ~28.0
  setp(3, u)
  run("quench", [HDR,P], W * H)
  LOOK[:wide] = ~0.14
  LOOK[:streak] = ~0.028
  LOOK[:shake] = ~0.008 * exp_decay(u, ~1.68, ~0.22)
  LOOK[:flash] = ~0.32 * exp_decay(u, ~1.68, ~0.11)
  o = window(u, ~3.54, ~6.0, ~0.54, ~0.13)
  scrim_low(660, o * ~0.93)
  UI.text(960, 952, "TUNGSTEN   /   BLOOD", size: 66, family: SANS, fill: WHITE, weight: 700, spacing: 8, anchor: "middle", opacity: o)

-> tag(s, a)
  UI.text(172, 134, s, size: 32, family: MONO, fill: AMBER, opacity: a)

-> foot(s)
  UI.text(172, 988, s, size: 31, family: SANS, fill: "#c4b7aa", weight: 500)

-> split_bars(t, row, y, name, data, a)
  u = settle(ramp(t, a + ~0.15 * row, ~1.3))
  full = data[0] > data[1] ? data[0] : data[1]
  UI.text(172, y+15, name, size: 41, family: SANS, weight: 600, fill: WHITE, opacity: u)
  i = 0
  while i < 2
    len = data[i] / full * ~770.0 * u
    yy = y + i * 45 - 22
    wire(586, yy, len, ~774.0, 20, i == 0, u)
    UI.text(1386, yy + 12, data[i].round(1).to_s + " ms", size: 34, family: MONO, weight: 600, fill: i == 0 ? AMBER : "#ff9182", opacity: u)
    i += 1

-> race_scene(t)
  u = t - ~34.0
  ground(~0.21, ~0.28, ~0.08, ~0.62, ~1.7)
  tag("TUNGSTEN  /  BLOOD 0.0.23     +     ONE THREAD", settle(u*~5.0))
  reveal(UI, 168, 264, "Four loops. Two sizes.", 86, ramp(u, ~0.0, ~0.68), {weight: "bold"})
  heads = ["SMALL", "LARGE"]
  i = 0
  while i < 2
    x = 780 + i*490
    UI.text(x, 370, heads[i], size: 34, family: MONO, fill: ASH, opacity: settle(u*~3.0))
    g = BENCH["geo[i]"]
    reveal(UI, x, 854, g[0].round(2).to_s + "×", 101, ramp(u, ~2.7 + ~0.37*i, ~0.45), {weight: "bold", fill: AMBER})
    i += 1
  rows = [["N-body", "nbody-500000", "nbody-5000000"],["Spectral norm","spectral-norm-1000","spectral-norm-2500"],["Fannkuch","fannkuch-redux-9","fannkuch-redux-10"],["Mandelbrot","mandelbrot-1000","mandelbrot-4000"]]
  i = 0
  while i < 4
    o = settle(ramp(u, ~0.12+i*~0.19, ~0.76))
    y = 459 + i*86
    UI.text(172, y, rows[i][0], size: 50, family: SANS, fill: WHITE, weight: 600, opacity: o)
    j = 0
    while j < 2
      r = BENCH[rows[i][j+1]]
      m = r[1] / r[0]
      x = 780 + j * 490
      UI.text(x, y, m.round(2).to_s + "×", size: 47, family: MONO, fill: m > ~1.0 ? WHITE : "#ff9081", weight: "bold", opacity: o)
      wire(x+168, y-16, m*~61.0*o, ~218.0, 15, m > ~1.0, o)
      j += 1
    i += 1
  reveal(UI, 172, 844, "Geometric mean", 52, ramp(u, ~2.35, ~0.52), {weight: 600,fill: AMBER})
  foot("Blood time ÷ tuned Tungsten time. Higher favors Tungsten. Same output, 9 runs per case on M3 Max.")
  LOOK[:fade] = ~1.0 - smooth(ramp(u, ~5.83, ~0.17))

# The point set and the moving binary lattice are illustrations. Each
# matrix scene is labeled with the field and the cost model being counted.
-> research(t)
  mat = t >= ~68.0
  u = t - (mat ? ~68.0 : ~62.0)
  ground(~0.72, ~0.48, ~0.085, ~0.63, ~1.58)
  sparks(~0.026, ~0.31, ~0.62, ~1.0)
  if mat
    tag("METAFLIP  /  MATRIX MULTIPLICATION OVER GF(2)", settle(u*~4.0))
    reveal(UI, 165, 315, "10 × 16  ·  16 × 17", 84, ramp(u, ~0.05, ~0.75), {weight: 600})
    a = smooth(ramp(u, ~0.91, ~1.26))
    count = (~2720.0-~1026.0*a).round.to_i
    UI.text(164, 560, commas(count), size: 200, family: SANS, weight: "bold", fill: WHITE)
    UI.text(174, 645, "multiplications", size: 56, family: SANS, fill: AMBER, weight: 600)
    reveal(UI, 174, 796, "Schoolbook takes 2,720.", 50, ramp(u, ~2.05, ~0.55), {weight: 500})
    foot("Counts exclude additions. The September search found 795 leads across four tables. Review continues.")
    fade_grid = smooth(ramp(u, ~2.53, ~0.54))
    i = 0
    while i < 170
      row = i / 17
      col = i % 17
      bright = ~0.5 + ~0.5*Math.sin(col*~0.91+row*~0.74-u*~3.1)
      x = 1030 + col*40 + row*~7.5
      y = 384 + row*46 - col*~5.0
      o = settle(ramp(u, ~0.02*(row+col), ~0.63)) * (~1.0 - ~0.96*fade_grid)
      UI.rect(x, y, 28, 32, fill: bright > ~0.5 ? AMBER : UNIT, rx: 3, opacity: (~0.13+~0.84*bright)*o)
      HOT.rect(x, y, 28, 32, fill: "#ff9030", rx: 3, opacity: bright*bright*bright*~0.56*o)
      i += 1
    reveal(UI, 1050, 534, "596", 164, ramp(u, ~2.66, ~0.50), {weight: "bold", fill: AMBER})
    reveal(UI, 1058, 622, "candidate improvements", 51, ramp(u, ~2.84, ~0.57), {weight: 600})
    reveal(UI, 1058, 696, "after a first literature check", 43, ramp(u, ~3.07, ~0.52), {weight: 500})
  else
    tag("UNSTABLEMATHS  /  OPENAI MATH PROJECT", settle(u*~4.0))
    reveal(UI, 166, 337, "748 manuscripts", 86, ramp(u, ~0.0, ~0.56), {weight: "bold"})
    reveal(UI, 166, 448, "379 active families", 72, ramp(u, ~0.39, ~0.65), {weight: 600,fill: AMBER})
    reveal(UI, 170, 632, "Borsuk in nine dimensions", 54, ramp(u, ~1.75, ~0.6), {weight: 600})
    reveal(UI, 170, 731, "It takes 11 smaller pieces.", 62, ramp(u, ~2.36, ~0.6), {weight: "bold"})
    foot("December 12 inventory. For the projector set, 10 pieces fail and 11 of smaller diameter suffice.")
    i = 0
    while i < 379
      angle = i*~2.399963+u*~0.34
      q = ~1.0 - ~2.0*(i+~0.5)/~379.0
      r = Math.sqrt(~1.0-q*q)
      depth = r*Math.cos(angle)
      o = settle(ramp(u, i*~0.0025, ~0.72))
      k = (~0.36+~0.64*o)*~332.0
      x = ~1390.0 + r*Math.sin(angle)*k
      y = ~535.0 + (q*~0.91+depth*~0.415)*k
      bright = ~0.56 + ~0.43*(depth*~0.91-q*~0.415)
      UI.circle(x,y,~2.6+bright*~7.0,fill: i % 11 == 0 ? UNIT : WHITE, opacity: bright*o)
      HOT.circle(x,y,~3.1+bright*~7.0,fill: AMBER, opacity: bright*bright*o*~0.62)
      i += 1
  LOOK[:zoom] = ~0.004*u

-> throughput(t)
  u = t - ~74.0
  ground(~0.14, ~0.42, ~0.055, ~0.7, ~1.3)
  tag("HAMMER  /  32 CONNECTIONS     ·     HTTP/1.1", settle(u*~3.0))
  reveal(UI, 168, 243, "How many replies in a second?", 73, ramp(u, ~0.0, ~0.64), {weight: 600})
  rows = [["Forge max",0],["Bun",5],["Deno",6],["Rust std",3],["Go net/http",4],["Node.js",7],["Forge router",2]]
  i = 0
  while i < rows.size
    y = 334+i*74
    r = BENCH["web[rows[i][1]]"][0]
    o = settle(ramp(u, i*~0.09, ~1.3))
    UI.text(172, y+14, rows[i][0], size: 40, family: SANS, weight: 600, fill: WHITE, opacity: o)
    wire(525, y, r*~4.8*o, ~910.0, 22, i == 0 || i == 6, o)
    UI.text(1470, y+14, r.round(1).to_s + "k", size: 40, family: MONO, weight: "bold", fill: WHITE, opacity: o)
    i += 1
  wrk = BENCH["web1"][0].round(1)
  reveal(UI, 172, 899, "On Forge max, wrk measured [wrk]k replies/s.", 44, ramp(u, ~3.7, ~0.89), {weight: 600, fill: AMBER})
  foot("12-byte reply over loopback. No pipelining. Median of three 3 s runs on M3 Max. Worker models differ.")

-> tools_scene(t)
  u = t - ~82.0
  ground(~0.20, ~0.54, ~0.065, ~0.71, ~0.85)
  tag("COMMAND LINE   /   262,144 LOG LINES", settle(u*~4.0))
  reveal(UI, 165, 279, "What if we ported three commands?", 76, ramp(u, ~0.05, ~0.64), {weight: 600})
  split_bars(u,0,435,"grep -Fc",BENCH["grep"],~0.2)
  split_bars(u,1,610,"diff -q",BENCH["equal"],~0.2)
  split_bars(u,2,785,"wc -l",BENCH["wc"],~0.2)
  UI.text(588, 910, "Tungsten", size: 38, family: SANS,fill: AMBER,weight: 600)
  UI.text(863, 910, "macOS", size: 38, family: SANS,fill: "#ff9182",weight: 600)
  foot("Single-purpose ports. Fixed string, equal files, line count. 17 MB per file, median of 11 runs on M3 Max.")

-> scene_big(t)
  r = BENCH["mul8M"]
  ground(~0.3, ~0.35, ~0.20 + ~0.3 * exp_decay(t, ~42.0, ~0.5), ~0.6, ~1.2)
  sparks(~0.06, ~0.8, ~1.0, ~1.0)
  LOOK[:shake] = exp_decay(t, ~38.0, ~0.14) * ~0.006 + exp_decay(t, ~42.0, ~0.2) * ~0.010
  LOOK[:flash] = exp_decay(t, ~42.0, ~0.09) * ~0.9
  LOOK[:zoom] = (t - ~38.0) * ~0.004
  reveal(UI, 210, 190, "BigInt   /   About 8 million bits per operand.", 64, ramp(t, ~38.0, ~0.7), {weight: 600})
  # the race: 4 s of film for Blood's whole time, so every wire grows at its true relative speed
  now = (t - ~38.3) / ~3.7 * r[1]
  rows = [["Tungsten", r[0], true, AMBER, "parallel"], ["GMP", r[2], false, "#cfc4b8", "1 core"], ["Blood", r[1], false, "#e88a7a", "1 core"]]
  o = settle(ramp(t, ~38.1, ~0.4))
  i = 0
  while i < 3
    row = rows[i]
    y = 350 + i * 170
    k = ~1140.0 / r[1]
    v = clampf(now, ~0.0, row[1])
    done = now >= row[1]
    UI.text(210, y + 16, row[0], size: 50, family: SANS, weight: 600, fill: row[3], opacity: o)
    UI.text(210, y + 60, row[4], size: 31, family: SANS, weight: 500, fill: "#dbcabd", opacity: o)
    wire(560, y, v * k, ~0.0, 30, i == 0, o)
    tx = 560 + v * k + 34
    if tx > 1500
      UI.text(560 + v * k - 40, y - 34, ms_text(done ? row[1] : v), size: 42, family: MONO, weight: "bold", fill: row[3], anchor: "end", opacity: o)
    else
      UI.text(tx, y + 15, ms_text(done ? row[1] : v), size: 42, family: MONO, weight: "bold", fill: row[3], opacity: o) if now > ~0.0
    i += 1
  if t >= ~42.0
    x1 = (r[1] / r[0]).round(1).to_s
    glow = exp_decay(t, ~42.0, ~0.5)
    big = "[x1]× Blood’s throughput"
    UI.text(210, 925, big, size: 112, family: SANS, weight: "bold", fill: WHITE, opacity: settle(ramp(t, ~42.0, ~0.2)))
    HOT.text(210, 925, big, size: 112, family: SANS, weight: "bold", fill: "#ff8a30", opacity: ~0.06 + ~0.8 * glow)
  UI.text(1710, 1010, "Estimated ms per product, 5 trials on M3 Max. GMP 6.3.0 and Blood 0.0.23 use one core.", size: 29, family: SANS, weight: 500, fill: "#c4b7aa", anchor: "end", opacity: o)
  0

# ------------------------------------------------------------------------------------------------ 44-52 digits
DIGITS = 41024320
COLS = 10800
ROWS = 3799

-> load_digits
  return 0 if BUF["digits"] != nil
  raw = File.read_bytes(ROOT + "capture/mersenne.txt")
  raise "Missing digits" if raw.size < DIGITS
  buf = buffer("digits", DIGITS)
  view = metal_buffer_view(buf, 8, DIGITS)
  unpack_digits(raw, view, DIGITS)
  atlas = Canvas.new(640, 96)
  i = 0
  while i < 10
    atlas.text(i * 64 + 32, 82, i.to_s, size: 98, family: MONO, weight: "bold", fill: "#fff", anchor: "middle")
    i += 1
  ab = buffer("atlas", 640 * 96)
  av = metal_buffer_view(ab, 8, 640 * 96)
  px = atlas.bytes(true)
  k = 0 ## i64
  while k < 640 * 96
    av[k] = px[k * 4 + 3]
    k += 1
  atlas.close
  0

-> unpack_digits(src, dst, n) (u8[] u8[] i64) i64
  i = 0 ## i64
  while i < n
    dst[i] = src[i] - 48
    i += 1
  n

-> scene_digits(t)
  load_digits
  u = (t - ~44.0) / ~7.75
  # from three digits tall to the whole wall, by a constant ratio
  v = smooth(clampf(u * ~1.02, ~0.0, ~1.0))
  rows = ~4.2 * Math.exp(v * Math.log(ROWS * ~1.04 / ~4.2))
  cx = mixf(~3.6, COLS / ~2.0, clampf((rows - ~4.2) / (ROWS - ~4.2), ~0.0, ~1.0))
  cy = mixf(~1.4, ROWS / ~2.0, clampf((rows - ~4.2) / (ROWS - ~4.2), ~0.0, ~1.0))
  setp(4, cx)
  setp(5, cy)
  setp(6, rows)
  setp(7, COLS)
  setp(8, ROWS)
  setp(9, DIGITS)
  # one pass of light, gone before the last line of type
  sweep = t < ~47.7 ? ~4.0 : (t - ~47.7) * ~0.5
  setp(10, cy + (sweep * ~1.8 - ~0.9) * rows)
  dim = window(t, ~44.9, ~47.3, ~0.4, ~0.3) + window(t, ~48.0, ~51.7, ~0.4, ~0.02)
  setp(11, ~1.25 - (t < ~47.6 ? ~0.55 : ~0.86) * clampf(dim, ~0.0, ~1.0))
  run("digit_wall", [BUF["digits"], BUF["atlas"], HDR, P], W * H)
  LOOK[:near] = ~0.20
  LOOK[:wide] = ~0.12
  LOOK[:fringe] = ~0.0
  LOOK[:flash] = exp_decay(t, ~44.0, ~0.08) * ~0.5
  LOOK[:fade] = t >= ~51.75 ? ~0.0 : ~1.0
  scrim_pool(960, 575, 1150, 400, clampf(dim, ~0.0, ~1.0)) if t < ~47.6
  o1 = window(t, ~44.9, ~47.3, ~0.35, ~0.3)
  if o1 > ~0.002
    UI.text_runs(960, 580, [["2", {}], ["136,279,841", {size: 92, shift: 76}], [" − 1", {}]], size: 190, family: SANS, weight: "bold", fill: WHITE, anchor: "middle", opacity: o1)
    UI.text(960, 700, "one integer in Tungsten", size: 52, family: SANS, weight: 500, fill: AMBER, anchor: "middle", opacity: o1)
  o2 = window(t, ~48.0, ~51.9, ~0.35, ~0.02)
  if o2 > ~0.002
    count = smooth(ramp(t, ~48.0, ~2.0)) * DIGITS
    UI.text(960, 580, commas(count.floor.to_i) + " digits", size: 170, family: SANS, weight: "bold", fill: WHITE, anchor: "middle", opacity: o2)
    UI.text(960, 700, "The camera just crossed 41 million digits.", size: 60, family: SANS, weight: 500, fill: AMBER, anchor: "middle", opacity: o2 * smooth(ramp(t, ~50.0, ~0.4)))
  0

-> commas(n)
  s = n.to_s
  out = ""
  i = 0
  while i < s.size
    out = out + "," if i > 0 && (s.size - i) % 3 == 0
    out = out + s[i]
    i += 1
  out

# ------------------------------------------------------------------------------------------------ 52-60 proof
# 1 + 2 + ... + n, twice, is a rectangle n by n + 1: the picture of the theorem Satori checks
-> scene_proof(t)
  ground(~0.72, ~0.45, ~0.055, ~0.55, ~0.9)
  u = t - ~52.0
  n = 9
  g = ~56.0
  x0 = ~1130.0
  y0 = ~250.0
  o = window(t, ~52.0, ~60.0, ~0.6, ~0.5)
  join = smooth(ramp(t, ~54.2, ~1.6))
  i = 0
  while i < n
    j = 0
    while j <= i
      a = settle(ramp(t, ~52.2 + i * ~0.11 + j * ~0.03, ~0.5)) * o
      x = x0 + j * g
      y = y0 + i * g
      UI.circle(x, y, ~17.0, fill: "#cfd6dd", opacity: a * ~0.92)
      # the second triangle, turned round, slides into the empty half
      b = smooth(ramp(t, ~53.6, ~0.6)) * o
      if b > ~0.0
        hx = x0 + (n - j) * g + (~1.0 - join) * ~190.0
        hy = y0 + (n - 1 - i) * g + (~1.0 - join) * ~90.0
        UI.circle(hx, hy, ~17.0, fill: "#ff9a4a", opacity: b)
        HOT.circle(hx, hy, ~17.0, fill: "#ff7a22", opacity: b * (~0.10 + ~0.5 * exp_decay(t, ~55.8, ~0.6)))
      j += 1
    i += 1
  lab = smooth(ramp(t, ~55.7, ~0.5)) * o
  UI.text(x0 + n * g / ~2.0, y0 + n * g + ~32.0, "n × (n + 1)", size: 38, family: SANS, weight: 600, fill: ASH, anchor: "middle", opacity: lab)
  UI.save
  UI.alpha = o
  HOT.save
  HOT.alpha = o
  reveal(UI, 210, 270, "Now prove it.", 70, ramp(t, ~52.1, ~0.9), {weight: 600})
  UI.text(210, 340, "Satori, a proof language written in Tungsten", size: 34, family: SANS, weight: 500, fill: ASH, opacity: smooth(ramp(t, ~52.9, ~0.6)))
  typed(210, 500, [["+ ", OPC], ["gauss ", CODE], ["(n : ℕ) :", ASH]], 46, ramp(t, ~54.0, ~0.7), ~0.0)
  typed(270, 572, [["2 * tri n = n * (n + 1)", CODE]], 46, ramp(t, ~54.7, ~0.9), ~0.0)
  v = ramp(t, ~55.9, ~0.18)
  typed(270, 662, [["auto", NUM]], 72, v, t > ~55.6 && t < ~56.8 ? ~1.0 : ~0.0) if t > ~55.6
  if t >= ~57.0
    p = settle(ramp(t, ~57.0, ~0.4))
    glow = exp_decay(t, ~57.0, ~0.6)
    UI.path("M 218 792 L 240 816 L 284 760", stroke: "#8fe0b0", width: 9, fill: "none", linecap: "round", linejoin: "round", opacity: p)
    HOT.path("M 218 792 L 240 816 L 284 760", stroke: "#4fe08a", width: 9, fill: "none", linecap: "round", linejoin: "round", opacity: p * (~0.10 + glow * ~0.7))
    UI.text(312, 812, "true for every n", size: 58, family: SANS, weight: "bold", fill: WHITE, opacity: p)
    q = smooth(ramp(t, ~57.8, ~0.5))
    UI.text(312, 872, "Satori used arithmetic and ring checkers.", size: 32, family: SANS, weight: 500, fill: ASH, opacity: q)
  UI.restore
  HOT.restore
  LOOK[:near] = ~0.12
  LOOK[:fade] = smooth(ramp(t, ~52.0, ~0.4))
  LOOK[:flash] = ramp(t, ~59.2, ~0.8) * ramp(t, ~59.2, ~0.8) * ~0.5
  0

# ------------------------------------------------------------------------------------------------ 60-76 the montage

GRID = {}
-> grid_view(keep, white, warmth, gain)
  metal_batch_barrier(QUEUE)
  pb = BUF["show"]
  if pb == nil
    pb = buffer("show", 256)
  metal_buffer_write_f32(pb, 0, fl(W))
  metal_buffer_write_f32(pb, 1, fl(H))
  metal_buffer_write_f32(pb, 4, keep)
  metal_buffer_write_f32(pb, 5, white)
  metal_buffer_write_f32(pb, 6, warmth)
  metal_buffer_write_f32(pb, 7, gain)
  run("grid_show", [BUF["grid"], HDR, pb], W * H)

-> grid_decay(keep)
  pb = buffer("fade", 256)
  metal_buffer_write_f32(pb, 4, keep)
  run("grid_fade", [buffer("grid", W * H * 4), pb], W * H)
  metal_batch_barrier(QUEUE)

# a simulation remembers which step it has reached, so a still can catch up
SIMS = {lorenz: -1, galaxy: -1, scott: -1, waves: -1}

LORENZ_N = 1000000
-> lorenz_step(k)
  first = k == 0
  grid_decay(first ? ~0.0 : ~0.90)
  pb = buffer("lp" + (k % 2).to_s, 256)
  yaw = ~0.42 + (k - 185) * ~0.0046
  vals = [fl(W), fl(H), ~0.0, ~0.0, ~0.0, yaw, ~0.0172, ~0.0075, ~6.0, first ? ~1.0 : ~0.0]
  i = 0
  while i < vals.size
    metal_buffer_write_f32(pb, i, vals[i])
    i += 1
  run("lorenz", [buffer("ls", LORENZ_N * 12), BUF["grid"], pb], LORENZ_N)

BODIES = 32768
-> hash01(i, s) (i64 i64) f64
  h = (i * 2654435761 + s * 2246822519 + 374761393) & 4294967295 ## i64
  h = ((h ^ (h >> 15)) * 739982445) & 4294967295
  h = ((h ^ (h >> 12)) * 695872825) & 4294967295
  h = h ^ (h >> 15)
  x = h ## f64
  x / ~4294967296.0

-> galaxy_seed
  pos = buffer("pos", BODIES * 16)
  vel = buffer("vel", BODIES * 16)
  i = 0
  while i < BODIES
    g = i < BODIES / 2 ? 0 : 1
    first = i == 0 || i == BODIES / 2
    r = first ? ~0.0 : ~0.06 + ~1.12 * Math.pow(hash01(i, 1), ~0.92)
    a = hash01(i, 2) * ~6.2831853
    y = first ? ~0.0 : (hash01(i, 3) - ~0.5) * ~0.07
    mass = first ? ~1.0 : ~0.35 / (BODIES / 2)
    inside = ~1.0 + ~0.35 * Math.pow(r / ~1.17, ~1.5)
    v = first ? ~0.0 : Math.sqrt(inside / Math.sqrt(r * r + ~0.0025))
    x = r * Math.cos(a)
    z = r * Math.sin(a)
    vx = ~0.0 - v * Math.sin(a)
    vz = v * Math.cos(a)
    # tilt the two disks differently and set them on a grazing course
    tilt = g == 0 ? ~0.45 : ~-1.05
    ct = Math.cos(tilt)
    st = Math.sin(tilt)
    x2 = x * ct - y * st
    y2 = x * st + y * ct
    vx2 = vx * ct
    vy2 = vx * st
    side = g == 0 ? ~-1.0 : ~1.0
    metal_buffer_write_f32(pos, i * 4, x2 + side * ~1.45)
    metal_buffer_write_f32(pos, i * 4 + 1, y2 + side * ~0.42)
    metal_buffer_write_f32(pos, i * 4 + 2, z)
    metal_buffer_write_f32(pos, i * 4 + 3, mass)
    metal_buffer_write_f32(vel, i * 4, vx2 - side * ~0.62)
    metal_buffer_write_f32(vel, i * 4 + 1, vy2)
    metal_buffer_write_f32(vel, i * 4 + 2, vz + side * ~0.16)
    metal_buffer_write_f32(vel, i * 4 + 3, ~0.0)
    i += 1

-> galaxy_step(k)
  galaxy_seed if k == 0
  grid_decay(k == 0 ? ~0.0 : ~0.72)
  pb = buffer("gp" + (k % 2).to_s, 256)
  vals = [fl(W), fl(H), ~0.0, ~0.0, fl(BODIES), ~0.0125, ~0.06, ~0.3 + k * ~0.0028, ~0.62, ~0.265]
  i = 0
  while i < vals.size
    metal_buffer_write_f32(pb, i, vals[i])
    i += 1
  run("gravity", [BUF["pos"], BUF["vel"], pb], BODIES)
  metal_batch_barrier(QUEUE)
  run("drift", [BUF["pos"], BUF["vel"], BUF["grid"], pb], BODIES)

GS_W = 640
GS_H = 360
-> scott_step(k)
  a = buffer("gsa", GS_W * GS_H * 8)
  b = buffer("gsb", GS_W * GS_H * 8)
  pb = buffer("gsp", 256)
  if k == 0
    va = metal_buffer_view(a, -32, GS_W * GS_H * 2)
    seed_scott(va, GS_W, GS_H)
    vals = [~0.0, ~0.0, ~0.0, ~0.0, fl(GS_W), fl(GS_H), ~0.0545, ~0.0620]
    i = 0
    while i < vals.size
      metal_buffer_write_f32(pb, i, vals[i])
      i += 1
  n = k == 0 ? 150 : 26
  i = 0
  while i < n
    run("gray_scott", [a, b, pb], GS_W * GS_H)
    metal_batch_barrier(QUEUE)
    run("gray_scott", [b, a, pb], GS_W * GS_H)
    metal_batch_barrier(QUEUE)
    i += 1

# the seeds are drops along a W
-> seed_scott(v, w, h) (f32[] i64 i64) i64
  i = 0 ## i64
  while i < w * h
    v[i * 2] = ~1.0
    v[i * 2 + 1] = ~0.0
    i += 1
  k = 0 ## i64
  while k < 240
    u = k / ~60.0 ## f64
    leg = u.floor.to_i ## i64
    f = u - leg ## f64
    x0 = ~0.20 + leg * ~0.15 ## f64
    down = leg % 2 == 0 ## bool
    yy = down ? ~0.18 + f * ~0.64 : ~0.82 - f * ~0.46 ## f64
    yy = ~0.36 + f * ~0.46 if leg == 2
    yy = ~0.82 - f * ~0.64 if leg == 3
    cx = ((x0 + f * ~0.15) * w).to_i ## i64
    cy = (yy * h).to_i ## i64
    dy = -6 ## i64
    while dy <= 6
      dx = -6 ## i64
      while dx <= 6
        at = (cy + dy) * w + cx + dx ## i64
        v[at * 2] = ~0.5
        v[at * 2 + 1] = ~0.25 + ~0.1 * hash01(at, 7)
        dx += 1
      dy += 1
    k += 1
  0

WV_W = 1280
WV_H = 720
-> waves_step(k)
  a = buffer("wva", WV_W * WV_H * 8)
  b = buffer("wvb", WV_W * WV_H * 8)
  n = k == 0 ? 500 : 17
  i = 0
  while i < n
    at = k == 0 ? i : 500 + (k - 1) * 17 + i
    pb = buffer("wvp" + i.to_s, 256)
    metal_buffer_write_f32(pb, 4, fl(WV_W))
    metal_buffer_write_f32(pb, 5, fl(WV_H))
    metal_buffer_write_f32(pb, 6, at * ~0.21)
    from = at % 2 == 0 ? a : b
    to = at % 2 == 0 ? b : a
    run("wave_step", [from, to, pb], WV_W * WV_H)
    metal_batch_barrier(QUEUE)
    i += 1
  GRID[:waves] = (500 + k * 17) % 2 == 0 ? a : b

# bring a simulation to step k (each step in its own command buffer, so a catch-up cannot pile up)
-> advance(name, k)
  while SIMS[name] < k
    SIMS[name] = SIMS[name] + 1
    metal_batch_begin(QUEUE)
    lorenz_step(SIMS[name]) if name == :lorenz
    galaxy_step(SIMS[name]) if name == :galaxy
    scott_step(SIMS[name]) if name == :scott
    waves_step(SIMS[name]) if name == :waves
    metal_batch_commit(QUEUE)

# which picture is up: [start, end, name]
SHOTS = [
  [~60.0, ~62.0, "mandelbrot"], [~62.0, ~64.0, "lorenz"], [~64.0, ~66.0, "qjulia"], [~66.0, ~68.0, "waves"],
  [~68.0, ~70.0, "scott"], [~70.0, ~73.0, "galaxy"], [~73.0, ~73.5, "qjulia"], [~73.5, ~74.0, "lorenz"],
  [~74.0, ~74.5, "waves"], [~74.5, ~75.0, "mandelbrot"], [~75.0, ~75.5, "digits"], [~75.5, ~76.0, "galaxy"]
]
LABELS = {
  "mandelbrot": ["z² + c", "the Mandelbrot set"],
  "lorenz": ["ẋ = 10(y − x)", "1,000,000 paths that start 0.001 apart"],
  "qjulia": ["q² + c", "a quaternion Julia set"],
  "waves": ["∂²u/∂t² = c²∇²u", "light through two slits"],
  "scott": ["∂v/∂t = D∇²v + uv² − (f + k)v", "chemistry growing from a W"],
  "galaxy": ["F = G·m₁m₂/r²", "32,768 stars, each pulling on every other"]
}

-> shot_at(t)
  k = 0
  while k < SHOTS.size - 1 && t >= SHOTS[k][1]
    k += 1
  SHOTS[k]

# a step count for a simulation that runs while its shots are up
-> steps_until(name, t)
  total = ~0.0
  i = 0
  while i < SHOTS.size
    s = SHOTS[i]
    if s[2] == name && t > s[0]
      e = t < s[1] ? t : s[1]
      total += e - s[0]
    i += 1
  (total * ~60.0 + ~0.5).floor.to_i

# simulations run before the frame's own batch
-> montage_prepare(t)
  s = shot_at(t)[2]
  advance(:lorenz, 185 + steps_until("lorenz", t)) if s == "lorenz"
  advance(:galaxy, 40 + steps_until("galaxy", t)) if s == "galaxy"
  advance(:scott, steps_until("scott", t)) if s == "scott"
  advance(:waves, steps_until("waves", t)) if s == "waves"

-> scene_montage(t)
  s = shot_at(t)
  a = s[0]
  u = t - a
  name = s[2]
  if name == "mandelbrot"
    z = steps_until(name, t) / ~60.0
    setp(4, ~-0.743643)
    setp(5, ~0.131825)
    setp(6, ~1.7 * Math.exp(~0.0 - z * ~2.75))
    setp(7, z * ~0.35)
    setp(8, ~520.0)
    run("mandelbrot", [HDR, P], W * H)
  if name == "qjulia"
    z = steps_until(name, t) / ~60.0
    setp(4, ~0.6 + z * ~0.75)
    setp(5, ~-0.30 + ~0.16 * Math.sin(z * ~1.3))
    setp(6, ~0.62 + ~0.06 * Math.cos(z * ~1.1))
    setp(7, ~0.10 + ~0.22 * Math.sin(z * ~0.9 + ~0.6))
    setp(8, ~-0.18)
    run("qjulia", [HDR, P], W * H)
  # the same points spread over more pixels at 4K: the density that reads as white falls with them
  grid_view(~1.0, SCALE == 1 ? ~900.0 : ~250.0, ~1.05, ~1.5) if name == "lorenz"
  grid_view(~1.0, SCALE == 1 ? ~420.0 : ~110.0, ~1.0, ~1.9) if name == "galaxy"
  if name == "scott"
    setp(4, fl(GS_W))
    setp(5, fl(GS_H))
    run("metal_show", [BUF["gsa"], HDR, P], W * H)
  if name == "waves"
    setp(4, fl(WV_W))
    setp(5, fl(WV_H))
    run("wave_show", [GRID[:waves], HDR, P], W * H)
  if name == "digits"
    load_digits
    vals = [COLS / ~2.0, ROWS / ~2.0, ~60.0, fl(COLS), fl(ROWS), fl(DIGITS), ROWS / ~2.0, ~1.3]
    i = 0
    while i < vals.size
      setp(4 + i, vals[i])
      i += 1
    run("digit_wall", [BUF["digits"], BUF["atlas"], HDR, P], W * H)
  fast = s[1] - a < ~1.5
  LOOK[:zoom] = exp_decay(t, a, ~0.12) * (fast ? ~0.05 : ~0.09) + u * ~0.012
  LOOK[:flash] = exp_decay(t, a, a == ~60.0 ? ~0.06 : ~0.035) * (a == ~60.0 ? ~2.4 : (s[1] - a < ~0.4 ? ~0.0 : ~0.45))
  LOOK[:blur] = exp_decay(t, a, ~0.05) * ~0.20
  LOOK[:shake] = exp_decay(t, a, ~0.12) * ~0.0045
  LOOK[:fringe] = ~0.0012 + exp_decay(t, a, ~0.07) * ~0.05
  LOOK[:near] = ~0.18
  LOOK[:vignette] = ~0.7
  lab = LABELS[name]
  if !fast && lab != nil
    o = window(t, a + ~0.12, s[1], ~0.25, ~0.10)
    x = 120 + (~1.0 - settle(ramp(t, a + ~0.12, ~0.4))) * ~-60.0
    scrim_low(740, o * ~0.9)
    UI.rect(x, 862, 6, 122, fill: AMBER, rx: 3, opacity: o)
    HOT.rect(x, 862, 6, 122, fill: "#ff9a3c", rx: 3, opacity: o * ~0.5)
    UI.save
    UI.alpha = o
    UI.shadow("#000000cc", 0, 2, 14)
    UI.text(x + 34, 918, lab[0], size: 58, family: SANS, weight: "bold", fill: WHITE)
    UI.text(x + 34, 972, lab[1], size: 36, family: SANS, weight: 500, fill: "#e5d8c8")
    UI.restore
  if t >= ~62.0 && t < ~66.0
    UI.save
    UI.shadow("#000000cc", 0, 2, 14)
    UI.text(1800, 972, "simulated and drawn on the GPU, in Tungsten", size: 36, family: SANS, weight: 600, fill: "#e5d8c8", anchor: "end", opacity: window(t, ~62.3, ~65.9, ~0.4, ~0.3))
    UI.restore
  0

# ------------------------------------------------------------------------------------------------ 76-84 the score, the film itself
STRIP = {img: nil, meta: nil}

# capture/strip.png: bars 53 to 56 as our engraver sets them; strip.txt: its size, then "x y tick" for the theme's heads
-> load_strip
  return 0 if STRIP[:img] != nil
  STRIP[:img] = Canvas.load_image(ROOT + "capture/strip.png")
  rows = []
  File.read(ROOT + "capture/strip.txt").split("\n").each -> (l)
    f = l.strip.split(" ")
    if f.size >= 2
      v = []
      f.each -> (x)
        v.push(x.to_f)
      rows.push(v)
  STRIP[:meta] = rows
  0

# the place of a tick on the strip, between the heads we know
-> strip_x(tick)
  m = STRIP[:meta]
  i = 1
  while i < m.size - 1 && m[i + 1][2] <= tick
    i += 1
  a = m[i]
  return a[0] if i >= m.size - 1
  b = m[i + 1]
  a[0] + (b[0] - a[0]) * clampf((tick - a[2]) / (b[2] - a[2]), ~0.0, ~1.0)

# capture/encode.txt: "<name> <frames a second> <wall s>" for this film's own frames, Tungsten and ffmpeg
ENCODE = {}
if File.exist?(ROOT + "capture/encode.txt")
  File.read(ROOT + "capture/encode.txt").split("\n").each -> (l)
    f = l.strip.split(" ")
    ENCODE[f[0]] = [f[1].to_f, f[2].to_f] if f.size == 3

-> scene_score(t)
  load_strip
  flash = exp_decay(t, ~76.0, ~0.12) * ~2.2
  ground(~0.42, ~0.5, ~0.10 + ~0.5 * exp_decay(t, ~76.0, ~0.8), ~0.6, ~1.0)
  sparks(~0.07, ~0.7, ~1.0, ~1.0)
  LOOK[:flash] = flash
  LOOK[:shake] = exp_decay(t, ~76.0, ~0.2) * ~0.008
  m = STRIP[:meta]
  iw = m[0][0]
  ih = m[0][1]
  tick = (t - ~76.0) * ~192.0
  away = smooth(ramp(t, ~79.6, ~0.8))
  k = mixf(~1.0, ~0.78, away)
  px = strip_x(tick)
  play = ~800.0
  x = play - px * k
  y = mixf(~480.0, ~292.0, away) - ih * k / ~2.0
  up = settle(ramp(t, ~76.0, ~0.6))
  UI.image(STRIP[:img], x, y + (~1.0 - up) * ~200.0, iw * k, ih * k, opacity: up)
  # Light each pitch under the playhead.
  HOT.rect(play - 2, y - 20, 4, ih * k + 40, fill: "#ff8a30", rx: 2, opacity: ~0.55 * up)
  i = 1
  while i < m.size
    h = m[i]
    if tick >= h[2]
      age = (tick - h[2]) / ~192.0
      lit = Math.exp(~0.0 - age * ~1.4)
      HOT.circle(x + h[0] * k, y + h[1] * k, (~20.0 + ~58.0 * lit) * k, fill: Canvas.radial(~0.5, ~0.5, ~0.5, [[0, "#ffb566"], [~0.35, "#ff8a3090"], [1, "#ff6a1000"]], units: :bbox), opacity: ~0.16 + ~0.84 * lit)
      if i > 1 && i <= 5
        q = m[i - 1]
        HOT.line(x + q[0] * k, y + q[1] * k, x + h[0] * k, y + h[1] * k, stroke: "#ffb566", width: 7, linecap: "round", opacity: ~0.8 * (~1.0 - smooth(ramp(t, ~78.6, ~0.8))))
    i += 1
  UI.save
  UI.alpha = ~1.0 - smooth(ramp(t, ~79.5, ~0.4))
  reveal(UI, 960, 1000, "1,308 notes performed by Tungsten Arranger.", 50, ramp(t, ~76.5, ~0.9), {anchor: "middle", weight: 600})
  UI.restore
  if t >= ~80.0
    o = smooth(ramp(t, ~80.0, ~0.4))
    reveal(UI, 210, 690, "Tungsten AV   /   4K HEVC Main10 encoding", 60, ramp(t, ~80.0, ~0.7), {weight: 600})
    w = ENCODE["tungsten"]
    f = ENCODE["ffmpeg"]
    rows = [["Tungsten", w[0], true, AMBER], ["FFmpeg", f[0], false, "#cfc4b8"]]
    i = 0
    while i < 2
      r = rows[i]
      g = smooth(ramp(t, ~80.8 + i * ~0.10, ~1.1))
      yy = 790 + i * 76
      len = r[1] / ~87.0 * ~900.0 * g
      UI.text(210, yy + 14, r[0], size: 42, family: SANS, weight: 600, fill: r[3], opacity: o)
      wire(450, yy, len, ~0.0, 24, r[2], o)
      UI.text(450 + len + 34, yy + 13, (r[1] * g).round(2).to_s + " frames/s", size: 36, family: MONO, weight: "bold", fill: r[3], opacity: g)
      i += 1
    reveal(UI, 210, 975, "A photo finish on the same encoder.", 60, ramp(t, ~82.0, ~0.6), {weight: "bold", fill: AMBER}) if t >= ~82.0
    UI.text(1740, 1010, "6 RGBA frames repeated to 120. Median of 5 runs on M3 Max. FFmpeg 9.1 fast bilinear. Timings overlap.", size: 28, family: SANS, weight: 500, fill: "#c4b7aa", anchor: "end", opacity: smooth(ramp(t, ~81.0, ~0.5)))
  0

# ------------------------------------------------------------------------------------------------ 84-96 logo
-> scene_logo(t)
  cool = exp_decay(t, ~84.0, ~2.6)
  ground(~0.5, ~0.42, ~0.75 * cool + ~0.05, ~0.62, ~0.8)
  sparks(~0.20 * cool + ~0.012, ~0.55, ~1.05, ~1.0)
  LOOK[:flash] = exp_decay(t, ~84.0, ~0.17) * ~2.6
  LOOK[:shake] = exp_decay(t, ~84.0, ~0.25) * ~0.010
  LOOK[:zoom] = ~0.10 * exp_decay(t, ~84.0, ~0.4) + (t - ~84.0) * ~0.0028
  LOOK[:hot] = ~2.0 + ~9.0 * cool
  LOOK[:blur] = exp_decay(t, ~84.0, ~0.12) * ~0.18
  mark(960, 400, ~2.35, ~1.0, ~0.10 + cool, ~1.0)
  reveal(UI, 960, 745, "tungsten", 158, ramp(t, ~84.3, ~1.2), {anchor: "middle", weight: "bold", spacing: 4})
  reveal(UI, 960, 850, "Even the compiler is written in Tungsten.", 50, ramp(t, ~86.0, ~1.2), {anchor: "middle", weight: 500, fill: AMBER})
  reveal(UI, 960, 960, "tungsten-lang.org", 40, ramp(t, ~88.0, ~1.2), {anchor: "middle", weight: 500, fill: ASH, spacing: 1})
  LOOK[:fade] = ~1.0 - smooth(ramp(t, ~90.0, ~1.9))
  0

# ------------------------------------------------------------------------------------------------ one frame
-> jitter(t, s)
  Math.sin(t * ~71.0 + s * ~2.1) * ~0.6 + Math.sin(t * ~113.0 + s * ~5.3) * ~0.4

-> frame(n, t)
  reset_look
  UI.clear
  HOT.clear
  setp(0, W)
  setp(1, H)
  setp(2, t)
  montage_prepare(t - ~28.0) if t >= ~88.0 && t < ~104.0
  metal_batch_begin(QUEUE)
  if t < ~4.0
    scene_cold(t * ~3.0)
    scrim_low(740, ~0.7)
    caption(t, ~0.28, ~3.93, "What if the equation were the code?", 940, 76)
  elsif t < ~8.0
    scene_title(t + ~8.0)
  elsif t < ~20.0
    scene_units(t + ~8.0)
  elsif t < ~28.0
    reviews(t)
  elsif t < ~34.0
    plunge(t)
  elsif t < ~40.0
    race_scene(t)
  elsif t < ~46.0
    scene_big(t - ~2.0)
  elsif t < ~54.0
    scene_digits(t - ~2.0)
  elsif t < ~62.0
    scene_proof(t - ~2.0)
  elsif t < ~74.0
    research(t)
  elsif t < ~82.0
    throughput(t)
  elsif t < ~88.0
    tools_scene(t)
  elsif t < ~104.0
    scene_montage(t - ~28.0)
  elsif t < ~112.0
    scene_score(t - ~28.0)
  else
    scene_logo(t - ~28.0)
  upload(UI, UI_VIEW)
  upload(HOT, HOT_VIEW)
  setq(0, W)
  setq(1, H)
  setq(2, LOOK[:ui])
  setq(3, LOOK[:hot])
  setq(4, LOOK[:picture])
  lb = buffer("layerq", 256)
  i = 0
  vals = [fl(W), fl(H), LOOK[:ui], LOOK[:hot], LOOK[:picture]]
  while i < 5
    metal_buffer_write_f32(lb, i, vals[i])
    i += 1
  metal_batch_barrier(QUEUE)
  run("layers", [UI_BUF, HOT_BUF, HDR, lb], W * H)
  metal_batch_barrier(QUEUE)
  run("shrink", [HDR, NEAR_A, D_SHRINK1], SW * SH)
  metal_batch_barrier(QUEUE)
  run("shrink", [NEAR_A, WIDE_A, D_SHRINK2], TW * TH)
  run("blur", [NEAR_A, STREAK_B, D_STREAK], SW * SH)
  run("blur", [NEAR_A, NEAR_B, D_NEAR_H], SW * SH)
  metal_batch_barrier(QUEUE)
  run("blur", [NEAR_B, NEAR_A, D_NEAR_V], SW * SH)
  run("blur", [WIDE_A, WIDE_B, D_WIDE_H], TW * TH)
  run("blur", [STREAK_B, STREAK, D_STREAK_V], SW * SH)
  metal_batch_barrier(QUEUE)
  run("blur", [WIDE_B, WIDE_A, D_WIDE_V], TW * TH)
  metal_batch_barrier(QUEUE)
  q = [fl(W), fl(H), fl(n), LOOK[:near], LOOK[:wide], LOOK[:streak], LOOK[:fringe], LOOK[:exposure], LOOK[:vignette], LOOK[:grain], clampf(LOOK[:flash] - ~0.02, ~0.0, ~20.0), LOOK[:fade], LOOK[:shake] * jitter(t, ~1.0), LOOK[:shake] * jitter(t, ~2.0) * ~1.6, LOOK[:zoom], fl(SW), fl(SH), fl(TW), fl(TH), LOOK[:blur]]
  i = 0
  while i < q.size
    setq(i, q[i])
    i += 1
  run("finish", [HDR, NEAR_A, WIDE_A, STREAK, OUT_BUF, Q], W * H)
  metal_batch_commit(QUEUE)

# ------------------------------------------------------------------------------------------------ flashes
# WCAG 2.3.1's general flash: a pair of opposing changes in relative luminance of 0.1 or more, the darker below 0.8. The frame
# is 16 x 9 cells; a second fails when a quarter of the cells flash more than three times in it. (Red flashes are not counted.)
CELLS = 144
-> cell_light(px, w, h, out) (u8[] i64 i64 f64[]) i64
  c = 0 ## i64
  while c < 144
    x0 = (c % 16) * w / 16 ## i64
    y0 = (c / 16) * h / 9 ## i64
    sum = ~0.0 ## f64
    n = 0 ## i64
    y = y0 + 4 ## i64
    while y < y0 + h / 9
      x = x0 + 4 ## i64
      while x < x0 + w / 16
        k = (y * w + x) * 4 ## i64
        r = px[k] ## f64
        g = px[k + 1] ## f64
        b = px[k + 2] ## f64
        sum = sum + ~0.2126 * Math.pow(r / ~255.0, ~2.2) + ~0.7152 * Math.pow(g / ~255.0, ~2.2) + ~0.0722 * Math.pow(b / ~255.0, ~2.2)
        n += 1
        x += 12
      y += 12
    d = n ## f64
    out[c] = sum / d
    c += 1
  0

-> flashes
  ext = f64[CELLS]
  dir = i64[CELLS]
  now = f64[CELLS]
  turns = []
  CELLS.times ->
    turns.push([])
  n = 0
  while n < (FILM_END * FPS).to_i
    frame(n, fl(n) / FPS)
    cell_light(OUT_VIEW, W, H, now)
    c = 0
    while c < CELLS
      v = now[c]
      e = ext[c]
      if n == 0
        ext[c] = v
      elsif dir[c] >= 0 && v > e || dir[c] <= 0 && v < e
        if dir[c] == 0 && (v - e).abs >= ~0.1
          dir[c] = v > e ? 1 : -1
        ext[c] = v if dir[c] != 0
      elsif (v - e).abs >= ~0.1 && (v < e ? v : e) < ~0.8
        turns[c].push(n)
        dir[c] = v > e ? 1 : -1
        ext[c] = v
      c += 1
    n += 1
  worst = 0
  at = 0
  n = 0
  while n < (FILM_END * FPS).to_i
    counts = []
    turns.each -> (t)
      counts.push(t.select(-> (f) f >= n && f < n + FPS).size)
    q = counts.sort[CELLS * 3 / 4]
    if q > worst
      worst = q
      at = n
    n += 6
  << "worst second: from [(fl(at) / FPS).round(2)] s, a quarter of the frame turns [worst] times ([worst / 2] flashes; the limit is 3)"

# ------------------------------------------------------------------------------------------------ the commands
-> main(args)
  if args[0] == "still"
    i = 1
    while i + 1 < args.size
      t = args[i].to_f
      frame((t * FPS).round.to_i, t)
      Canvas.write_pixels(OUT_VIEW, W, H, args[i + 1])
      << "still [t] s -> [args[i + 1]]"
      i += 2
    return 0
  if args[0] == "render"
    out = args[1]
    segdir = args[2]
    audio = args[3]
    a = args.size > 5 ? args[4].to_f : ~0.0
    b = args.size > 5 ? args[5].to_f : FILM_END
    first = (a * FPS).round.to_i
    last = (b * FPS).round.to_i
    t0 = clock
    per = 2 * FPS
    # The timeline is locked. Keep the writer's audio lookahead inside that cut.
    mux = Mux.new(out, rate: [FPS, 1], frames: last - first, audio: audio == "-" ? nil : audio)
    n = first
    while n < last
      stop = n + per
      stop = last if stop > last
      enc = VideoEncoder.new(W, H, codec: CODEC, rate: [FPS, 1], bitrate: RATE)
      while n < stop
        frame(n, fl(n) / FPS)
        enc.encode(OUT_VIEW, W * 4)
        n += 1
      seg = enc.segment
      mux.append(seg)
      seg.release
      enc.close
      el = clock - t0
      << "[(fl(n) / FPS).round(1)] s of film, [el.round(1)] s, [((n - first) / el).round(1)] frames a second" if (n / per) % 6 == 0
    mux.close
    << "wrote [out]: [last - first] frames in [(clock - t0).round(1)] s"
    return 0
  if args[0] == "flashes"
    flashes
    return 0
  if args[0] == "frames"
    fd = File.open(args[1], "wb")
    n = (args[2].to_f * FPS).round.to_i
    last = (args[3].to_f * FPS).round.to_i
    while n < last
      frame(n, fl(n) / FPS)
      fd.write(OUT_VIEW)
      n += 1
    fd.close
    << "wrote raw RGBA frames [W]x[H] to [args[1]]"
    return 0
  << "usage: film still <seconds> <out.png> ... | film render <out.mp4> <segments dir> <audio.wav | -> \[from to]"
  2

exit main(ARGV)
