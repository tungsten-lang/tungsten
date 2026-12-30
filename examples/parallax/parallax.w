# PARALLAX · camera, blocking, live typography and edit decisions, at 30 fps
use core/metal

BASE = __DIR__ + "/"
WIDTH = 1920
HEIGHT = 1080
RATE = 30
PIXELS = WIDTH * HEIGHT
DEVICE = metal_device()
SCREEN = metal_buffer(DEVICE, PIXELS * 4)
RGBA = metal_buffer_view(SCREEN, 8, PIXELS * 4)
GLASS = metal_buffer(DEVICE, PIXELS * 4)
TYPE = metal_buffer_view(GLASS, 8, PIXELS * 4)
LIGHTS = metal_buffer(DEVICE, 16384)
CONTROL = metal_buffer(DEVICE, 512)
DESK = metal_queue(DEVICE)
use scene/tank
TEXT = Canvas.new(WIDTH, HEIGHT)
SCRIPT = []
BOOK = {}
KEYS = []
File.read(BASE + "music/out/escape.notes.csv").split("\n").each ->(line)
  row = line.split(",")
  if row.size == 6 && row[0] != "on"
    KEYS.push([row[0].to_f, row[1].to_f, row[2].to_i, row[3].to_i, row[5].to_f])
PRODUCT = File.mmap(BASE + ".build/product")
DECIMAL = metal_buffer_for_mmap(DEVICE, PRODUCT, 0, 65536)
File.read(BASE + "scene/edit.txt").split("\n").each ->(line)
  if line.size > 4 && !line.starts_with?("#")
    r = line.split("|")
    SCRIPT.push([r[0].to_f, r[1].to_f, r[2], r[3].to_i, r[4].to_i, r[5].to_i, r[6].to_i, r[7], r[8], r[9]])

-> unit(x) (f64) f64
  return ~0.0 if x < ~0.0
  return ~1.0 if x > ~1.0
  x

-> ease(x) (f64) f64
  v = unit(x) ## f64
  v*v*(~3.0 - ~2.0*v)

-> copy_ink(view, ptr, n) (u8[] i64 i64) i64
  dest = ccall_nobox("w_u8_live_data_ptr", view) ## i64
  raw_memcpy(dest, ptr, n)
  n

# Thirty separate bodies moving around the optical axis. Metal projects
# their positions into a shallow depth of field and draws each arc.
-> orrery(t)
  j = 0
  while j < 30
    phase = ~6.283185307 * ((j ## f64) / ~30.0 + t / ~10.0)
    radius = ~0.326 + ~0.023 * Math.sin(phase * ~3.0 + t)
    metal_buffer_write_f32(LIGHTS, 4*j, Math.cos(phase) * radius)
    metal_buffer_write_f32(LIGHTS, 4*j+1, Math.sin(phase) * radius)
    metal_buffer_write_f32(LIGHTS, 4*j+2, Math.sin(phase + t * ~0.53))
    metal_buffer_write_f32(LIGHTS, 4*j+3, unit((t - ~15.02)*~16.0 - j))
    j += 1

# A trailing comet for each note played, with orbital radius set by
# pitch, phase by instrument and decay measured from the actual release.
-> players(t)
  u = t - ~75.0
  alpha = ease(u * ~2.8) * ease((~85.0 - t) * ~2.0)
  KEYS.each ->(k)
    age = t - k[0]
    if age >= ~0.0 && t < k[1] + ~2.4
      release = unit((t - k[1]) / ~2.4)
      life = (~1.0 - release) * (~1.0 - release) * alpha
      phase = k[3] * ~2.39996 + k[2] * ~0.05 + t * ~0.48 + age * ~0.85
      radius = ~70.0 + k[2] * ~6.8 + age * ~112.0
      depth = ~0.77 + ~0.32 * Math.sin(phase)
      x = ~960.0 + Math.cos(phase) * radius * depth * ~1.48
      y = ~514.0 - radius * Math.sin(phase) * ~0.53 - (x-~960.0) * ~0.23
      r = (~5.0 + ~15.0 * Math.exp(~-9.0 * age)) * depth * k[4]
      color = k[3] <= 3 ? "#ff7648" : "#c5faff"
      TEXT.circle(x,y,r*~3.5,fill: color,opacity: life*~0.085)
      TEXT.circle(x,y,r*~1.75,fill: color,opacity: life*~0.17)
      TEXT.circle(x,y,r,fill: color,opacity: life)

-> layer(t)
  TEXT.clear
  players(t) if t >= ~75.0 && t < ~85.0
  if BOOK[:seal] == 1
    if t >= ~44.27
      opacity = ease((t - ~44.27) / ~0.65) * ease((~46.6667 - t) / ~0.35)
      TEXT.text(960,590,"TUNGSTEN",family: "Helvetica Neue",size: 180,weight: 700,anchor: "middle",fill: "#ffffff",spacing: 29,opacity: opacity)
      TEXT.text(960,717,"PSEUDOCODE THAT RUNS",family: "Helvetica Neue",size: 38,weight: 600,anchor: "middle",fill: "#ffe5d4",spacing: 7,opacity: opacity)
    copy_ink(TYPE, TEXT.data_pointer, PIXELS * 4)
    return
  SCRIPT.each ->(cue)

    if t >= cue[0] && t < cue[1]
      mode = cue[2]
      dt = t - cue[0]
      span = cue[1] - cue[0]
      reveal = ease(dt / ~0.32)
      opacity = reveal * ease((cue[1] - t) / ~0.23)
      track = cue[6]
      px = cue[3]
      py = cue[4]
      family = "Helvetica Neue"
      wt = 500
      if mode == "display"
        family = "DIN Condensed"
        wt = 700
        py += (~1.0 - reveal) * ~56.0
      if mode == "book"
        family = "Baskerville"
        wt = 400
        py += (~1.0 - reveal) * ~22.0 - dt * ~2.5
      if mode == "code"
        family = "Menlo"
        wt = 500
      if mode == "head"
        wt = 700
        track += (~1.0 - ease(dt / span)) * ~8.0
      if mode == "small"
        wt = 600
      if mode == "pulse"
        wt = 300
        py += (~1.0 - reveal) * ~32.0
      str = cue[9].replace("¦", "|")
      TEXT.text(px, py, str, family: family, size: cue[5], weight: wt, anchor: cue[7], fill: cue[8], spacing: track, opacity: opacity)
  # Build the successive odd gnomons in the actual proof, one cell at a time.
  if t >= ~20.0 && t < ~25.0
    d = t - ~20.0
    u = ease((~5.0 - d) / ~0.42)
    i = 0
    while i < 81
      y = i / 9
      x = i % 9
      a = x > y ? x : y
      transit = x < y ? x : 2 * a - y
      grow = ease((d - a * ~0.341 - transit * ~0.015) / ~0.38)
      step = ~64.0 + ~2.0 * d
      x0 = ~1345.0 + (x - 4) * step
      y0 = ~541.0 + (y - 4) * step
      s = step * (~0.42 - ~0.01 * a) * grow
      if s > ~0.05
        col = a % 2 == 0 ? "#cdf4fc" : "#578dff"
        col = "#ff603f" if a == 8
        TEXT.rect(x0 - s, y0 - s, s * ~2.0, s * ~2.0, fill: col, opacity: grow * u, rx: 4)
      i += 1
  copy_ink(TYPE, TEXT.data_pointer, PIXELS * 4)

-> photograph(f)
  t = (f ## f64) / ~30.0
  layer(t)
  tank(f) if f >= 1050 && f < 1500
  if t >= ~15.0 && t < ~20.0
    orrery(t)
  short = BOOK[:seal] == 1 ? ~1.0 : ~0.0
  metal_buffer_write_f32(CONTROL, 4, short)
  metal_buffer_write_f32(CONTROL, 0, t)

  metal_buffer_write_f32(CONTROL, 1, f + ~0.0)
  metal_buffer_write_f32(CONTROL, 2, ease(t * ~2.0) * ease((~100.0 - t) * ~1.3))
  # Two independently timed cameras. The lens follows the closing orbit
  # during the final approach. A second path drives the liquid insert.
  metal_buffer_write_f32(CONTROL, 3, ease((t - ~1.0) / ~8.0))
  metal_buffer_write_f32(CONTROL, 5, ease((t - ~35.0) / ~9.8))
  metal_buffer_write_f32(CONTROL, 6, Math.exp(~-5.8 * ((t * ~2.4) % ~1.0)))
  project_tank() if f >= 1050 && f < 1500
  metal_dispatch_n(DESK, BOOK[:glass], [SCREEN, GLASS, CONTROL, LIGHTS, DECIMAL, FIELD, DIE_A, BUBBLES, TILES, AIR, WAVES], PIXELS)

-> main(args)
  project = ""
  ["lens","heavens","tool","flow","heat","wall","residue","impact","flake","fracture","burn","collision","steam","ingot","engine","resolve"].each ->(name)
    project += File.read(BASE + "scene/" + name + ".metal") + "\n"
  program = metal_compile_source(DEVICE, project)
  BOOK[:glass] = metal_pipeline(program, "expose")
  prepare_tank(program)
  start_heat = args[0] == "cold" ? ~37.0 : ~1000.0
  metal_buffer_write_f32(MOMENT, 1, start_heat)
  metal_buffer_write_f32(CONTROL, 7, start_heat)
  if args[0] == "follow"
    # A longer take of the same tank for landings after the trailer cuts.
    # Drain the trajectory buffer before continuing, preserving all bodies.
    tank(1499)
    save_bubbles("prefix")
    metal_buffer_write_i32(TOTAL,17,0)
    j = 0
    while j < 960
      integrate((8994+j) / ~180.0,j)
      j += 1
    save_bubbles("tail")
    return 0
  if args[0] == "inspect" || args[0] == "cold"

    i = 1
    while i < args.size
      f = (args[i].to_f * ~30.0).round.to_i
      photograph(f)
      Canvas.write_pixels(RGBA, WIDTH, HEIGHT, BASE + ".build/s" + args[i] + ".png")
      i += 1
    save_bubbles(args[0])
    return 0
  if args[0] != "print" && args[0] != "seal"
    return 1
  frames = args[1].to_i
  start = 0
  codec = :hevc10
  if args[0] == "seal"
    BOOK[:seal] = 1
    start = 1050
    codec = :h264

  movie = Mux.new(args[2], rate: [RATE,1], audio: args[3], frames: frames, audio_kbps: 256)
  f = 0
  began = clock
  while f < frames
    reels = VideoEncoder.new(WIDTH, HEIGHT, rate: [RATE,1], codec: codec, bitrate: 14000000, gop: 50)
    stop = f + 50
    stop = frames if stop > frames
    while f < stop
      photograph(start+f)
      reels.encode(RGBA, WIDTH*4)
      f += 1
    piece = reels.segment
    movie.append(piece)
    piece.release
    reels.close
    << "[f] of [frames]  [(clock-began).round(1)]s" if f % 300 == 0
  movie.close
  save_bubbles(args[0])
  << "[frames] frames in [(clock-began).round(2)]s"
  0

exit main(ARGV)
