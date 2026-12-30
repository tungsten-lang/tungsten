# Slow-motion companions. Two substeps per Boiling frame and one per Return frame.
use core/metal
CASCADE = ARGV[0] == "cascade"
RETURNS = ARGV[0] == "return" || CASCADE

BASE = __DIR__ + "/"
DEVICE = metal_device()
DESK = metal_queue(DEVICE)
CONTROL = metal_buffer(DEVICE, 512)
use scene/tank

PIXELS = 1920 * 1080
SCREEN = metal_buffer(DEVICE, PIXELS * 4)
RGBA = metal_buffer_view(SCREEN, 8, PIXELS * 4)
GLASS = metal_buffer(DEVICE, PIXELS * 4)
INK = metal_buffer_view(GLASS, 8, PIXELS * 4)
LABELS = Canvas.new(1920,1080)

-> copy_titles(view, ptr) (u8[] i64) i64
  dest = ccall_nobox("w_u8_live_data_ptr", view) ## i64
  raw_memcpy(dest,ptr,8294400)
  dest

-> read_sum(col)
  result = ~0.0
  i = col
  while i < 5120
    result += metal_buffer_read_f32(BALANCE,i)
    i += 20
  if col == 6
    metal_dispatch_n(DESK,PUMPS["weighRain"],[FLIGHTS,TOTAL,RAIN_STATS,BUBBLES,FILMS],256)
    vapor = 0
    i = 2
    while i < 1024
      vapor += metal_buffer_read_i32(RAIN_STATS,i)
      i += 4
    result += vapor / ~10000.0
  result

-> metric(x, name, value, accent)
  LABELS.text(x,942,name,family: "Helvetica Neue",size: 25,weight: 600,spacing: 4,fill: "#b7bec6")
  LABELS.text(x,1030,value,family: "DIN Condensed",size: 80,weight: 700,fill: accent)

use scene/cascade

-> information(t)
  LABELS.clear
  LABELS.text(76,61,"TUNGSTEN",family: "Helvetica Neue",size: 37,weight: 700,spacing: 6,fill: "#ffffff")
  LABELS.text(380,61,"QUENCH",family: "Helvetica Neue",size: 33,weight: 500,spacing: 6,fill: "#f08763")
  if CASCADE
    frame_cascade((t*~180.0).round.to_i)
    copy_titles(INK,LABELS.data_pointer)
    return
  if RETURNS
    LABELS.text(960,59,"DROPLET RETURN",family: "Helvetica Neue",size: 25,weight: 600,anchor: "middle",spacing: 4,fill: "#edeef4")
    LABELS.text(1840,59,"60× SLOW MOTION",family: "Helvetica Neue",size: 25,weight: 600,anchor: "end",spacing: 3,fill: "#edeef4")
    metric(76,"JET DROPS","[metal_buffer_read_i32(TOTAL,1)]","#ffa17b")
    metric(532,"IMPACTS","[metal_buffer_read_i32(TOTAL,2)]","#ffffff")
    metric(988,"DESCENDANT DROPS","[metal_buffer_read_i32(TOTAL,3)]","#ffffff")
    metric(1444,"AIR POCKETS","[metal_buffer_read_i32(TOTAL,4)]","#abe1ff")
    copy_titles(INK,LABELS.data_pointer)
    return
  name = "IMMERSION"
  name = "SUBSURFACE CUTAWAY" if t >= ~40.0
  name = "SURFACE RUPTURE" if t >= ~41.23333
  name = "VAPOR PLUME" if t >= ~42.16667
  LABELS.text(960,59,name,family: "Helvetica Neue",size: 25,weight: 600,anchor: "middle",spacing: 4,fill: "#edeef4")
  LABELS.text(1840,59,"30× SLOW MOTION",family: "Helvetica Neue",size: 25,weight: 600,anchor: "end",spacing: 3,fill: "#edeef4")
  q = (read_sum(2) + ~0.5).floor.to_i
  b = read_sum(8).to_i
  n = read_sum(11).to_i
  mg = (read_sum(6) / ~1000.0).round(2)
  metric(76, "HEAT TO BATH", "[q] J", "#ffa17b")
  metric(532, "VAPOR BUBBLES", "[b]", "#ffffff")
  metric(988, "BURSTS", "[n]", "#ffffff")
  if t < ~41.23333
    metric(1444, "VENTED WATER", "[mg] mg", "#abe1ff")
  else
    hits = metal_buffer_read_i32(TOTAL,2)
    metric(1444, "DROP IMPACTS", "[hits]", "#abe1ff")
  copy_titles(INK,LABELS.data_pointer)

-> capture(i)
  tick = RETURNS ? 7830 + i : 6960 + i * 2
  if CASCADE
    tick = ORIGINS[i / 360]+i%360
    # Continue the same simulation across the cut, including unfilmed steps.
    if i == 360
      skip = ORIGINS[0]+359
      while skip < tick-1
        integrate(skip / ~180.0,skip%2)
        skip += 1
  if i > 0
    if RETURNS
      integrate((tick-1) / ~180.0,(i-1)%2)
    else
      integrate((tick-2) / ~180.0,0)
      integrate((tick-1) / ~180.0,1)
  t = tick / ~180.0
  u = (t - ~35.0) / ~9.8
  u = ~1.0 if u > ~1.0
  metal_buffer_write_f32(MOMENT,0,t)
  metal_buffer_write_f32(CONTROL,0,t)
  metal_buffer_write_f32(CONTROL,1,i+~0.0)
  ride = RETURNS ? ~-1.0 - i / ~359.0 : u*u*(~3.0-~2.0*u)
  if CASCADE
    ride = (i < 360 ? ~-4.0 : ~-6.0) - (i%360) / ~359.0
    metal_buffer_write_f32(CONTROL,1,(i%360)+~0.0)
  metal_buffer_write_f32(CONTROL,5,ride)
  die = tick % 2 == 0 ? DIE_A : DIE_B
  metal_batch_begin(DESK)
  transfer()
  metal_dispatch_n(DESK,PUMPS["reconstruct"],[GRID,FIELD],CELLS)
  metal_dispatch_n(DESK,PUMPS["weigh"],[die,LEDGER,BUBBLES,CLOUD,MOMENTUM,BALANCE],256)
  metal_batch_commit(DESK)
  information(t)
  project_tank()
  metal_dispatch_n(DESK,PUMPS["study"],[SCREEN,GLASS,CONTROL,FIELD,die,BUBBLES,TILES,AIR,WAVES,FINDERS],PIXELS)
  if RETURNS
    if i % 30 == 0 || i == 359
      << "return [tick] [metal_buffer_read_i32(TOTAL,1)] [metal_buffer_read_i32(TOTAL,2)] [metal_buffer_read_i32(TOTAL,3)] [metal_buffer_read_i32(TOTAL,4)]"
  elsif i % 45 == 30
    << "study [i] [read_sum(2)] [read_sum(8)] [read_sum(11)] [read_sum(6)]"

-> main()
  program = ""
  ["lens","tool","flow","heat","wall","residue","impact","flake","fracture","burn","collision","steam","ingot","study"].each ->(name)
    program += File.read(BASE+"scene/"+name+".metal")+"\n"
  fixture = ARGV[0] == "fixture"
  program += File.read(BASE+"scene/collision_fixture.metal") if fixture
  lib = metal_compile_source(DEVICE,program)
  prepare_tank(lib)
  if fixture
    metal_buffer_write_f32(MOMENT,0,~7800.0 / ~180.0)
    metal_dispatch_n(DESK,metal_pipeline(lib,"sprayFixture"),[TOTAL,FLIGHTS,BUBBLES,GRID],CELLS)
    collide_spray()
    save_bubbles("fixture")
    return 0
  PUMPS["study"] = metal_pipeline(lib,"observe")
  metal_buffer_write_f32(MOMENT,1,~1000.0)
  metal_buffer_write_f32(CONTROL,7,~1000.0)
  name = RETURNS ? "Return" : "Boiling"
  name = "Cascade" if CASCADE
  audio = BASE+"release/"+name+"-Sound.wav"
  frames = RETURNS ? 360 : 600
  frames = 720 if CASCADE
  start = RETURNS ? 1305 : 1160
  start = ORIGINS[0] / 6 if CASCADE
  prepare_cascade(audio) if CASCADE
  tank(start)
  out = Mux.new(BASE+"release/"+name+".mp4", rate: [30,1], audio: audio, frames: frames, audio_kbps: 256)
  i = 0
  while i < frames
    reel = VideoEncoder.new(1920,1080,rate: [30,1],codec: :h264,bitrate: 14000000,gop: 30)
    stop = i + 30
    while i < stop
      capture(i)
      reel.encode(RGBA,7680)
      if CASCADE && (i == 30 || i == 44 || i == 106 || i == 170 || i == 278 || i == 405 || i == 410 || i == 458 || i == 511 || i == 620)
        Canvas.write_pixels(RGBA,1920,1080,BASE+".build/cascade[i].png")
      elsif RETURNS && !CASCADE && (i == 76 || i == 149 || i == 204 || i == 290)
        Canvas.write_pixels(RGBA,1920,1080,BASE+".build/return[i].png")
      elsif !RETURNS && (i == 86 || i == 210 || i == 337 || i == 430)
        Canvas.write_pixels(RGBA,1920,1080,BASE+".build/study[i].png")
      i += 1
    piece = reel.segment
    out.append(piece)
    piece.release
    reel.close
  out.close
  save_bubbles(CASCADE ? "cascade" : (RETURNS ? "return" : "study"))
  0

exit main()
