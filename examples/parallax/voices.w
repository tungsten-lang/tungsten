# A listening comparison. Solo three complete records from the full sound
# pass, using the same renderer and clock as the 30x study.
use ../../apps/studio/lib/audio
use music/bubbles

BASE = __DIR__ + "/"
CARD = Canvas.new(1920,1080)
ENVELOPES = []
LABELS = []
COLORS = ["#8fdaff","#ffbd73","#ff7354"]
TITLES = ["Collapse","Small burst","Large burst"]

# Require time between events so one can hear the individual components.
-> choose(e, count, part) (f32[] i64 i64) i64
  best = -1 ## i64
  largest = ~0.0 ## f64
  i = 0 ## i64
  while i < count
    k = i*24
    first = e[k] ## i64
    free = e[k+1] ## i64
    last = e[k+3] ## i64
    x = e[k+8] ## f64
    r = e[k+11] ## f64
    mass = e[k+16] ## f64
    v = e[k+23] ## f64
    if free-first >= 14 && last-free >= 17 && last-first >= 44 && last-first <= 72 && x > ~-0.52 && x < ~0.52
      pick = (part == 0 && mass == ~0.0) || (part == 1 && mass > ~0.0 && r < ~0.00059) || (part == 2 && v > ~0.0 && r > ~0.00142 && r < ~0.0016)
      if pick && r > largest
        best = i
        largest = r
    i += 1
  best

-> print_voice(src, dest, peaks, part) (f32[] f32[] f32[] i64) i64
  i = 0 ## i64
  while i < 192000
    s = src[i] ## f64
    dest[192000*part+i] = s ## f32
    s = -s if s < ~0.0
    j = i / 400
    peaks[j] = s ## f32 if s > peaks[j]
    i += 1
  i

-> isolate()
  path = BASE + ".build/lifetimes.bin"
  count = File.size(path) / 96
  source = File.mmap(path)
  events = source.view_at(0,-32,count*24)
  bus = f32[576000]
  # Zero input is digital silence, including the reflection stage.
  empty = f32[192000]
  sonify(events,0,empty,96000,6960,30)
  chamber(empty,96000)
  raise "unrelated signal" if bus_peak(empty,192000) != ~0.0
  part = 0
  while part < 3
    pick = choose(events,count,part)
    raise "missing example" if pick < 0
    e = source.view_at(pick*96,-32,24)
    id = e[6].to_i
    born = e[0].to_i
    leave = e[1].to_i
    last = e[3].to_i
    r = part == 0 ? e[15] : e[11]
    mm = (r*~1000.0).round(2)
    clip = f32[192000]
    n = sonify(e,1,clip,96000,born-18,30)
    raise "inaudible event" if n != 1
    chamber(clip,96000)
    peak = bus_peak(clip,192000)
    bus_scale(clip,192000,~0.72 / peak)
    env = f32[480]
    print_voice(clip,bus,env,part)
    ENVELOPES.push(env)
    info = part == 0 ? "[mm] mm at peak" : "[mm] mm at rupture"
    LABELS.push([info,(leave-born+18)*4,(last-born+18)*4])
    << "[TITLES[part]], site [id], ticks [born] [leave] [last], [info], original peak [peak]"
    part += 1
  source.close
  write_wav_s24(BASE + "release/Solos.wav",bus,288000,48000)

-> word(x,y,str,pt,wt,color,spacing)
  CARD.text(x,y,str,family: "Helvetica Neue",size: pt,weight: wt,fill: color,spacing: spacing)

-> draw(f)
  part = f / 60
  cursor = (f % 60)*8
  CARD.clear("#090c11")
  word(85,86,"TUNGSTEN",37,700,"#f6f6fa",6)
  word(392,85,"QUENCH",32,500,"#f58c64",6)
  word(1520,86,"30× SLOW MOTION",25,600,"#ecedf3",3)
  word(80,210,"One bubble at a time",98,600,"#f6f6fa",0)
  word(88,276,"Three individual voices from the simulation, matched in peak level.",36,400,"#b6bdc7",0)
  i = 0
  while i < 3
    y = 424+i*230
    c = COLORS[i]
    active = i == part
    label = LABELS[i]
    ink = active ? "#ffffff" : "#8e939e"
    CARD.rect(85,y-98,1744,1,fill: "#393e48")
    word(89,y+4,TITLES[i],52,600,ink,0)
    word(90,y+58,label[0],31,400,c,0)
    row = ENVELOPES[i]
    k = 0
    while k < 480
      v = row[k]
      h = ~1.0+~74.0*Math.sqrt(v)
      bright = i < part || (active && k <= cursor)
      CARD.rect(532+k*~2.68,y-h,~1.95,h*~2.0,fill: c,opacity: bright ? ~1.0 : ~0.36)
      k += 1
    if active
      x = 532+cursor*~2.68
      CARD.rect(x,y-72,3,144,fill: "#ffffff")
      CARD.circle(x+1,y-74,5,fill: "#ffffff")
    word(697,y+98,"Birth",25,500,ink,1)
    word(532+label[1]*~2.68-48,y+98,"Release",25,500,ink,1)
    ending = i == 0 ? "Collapse" : "Rupture"
    word(532+label[2]*~2.68-46,y+98,ending,25,500,ink,1)
    i += 1
  CARD.rect(85,1037,1744,2,fill: "#393e48")
  CARD.rect(85,1036,1744*(f+1) / 180,4,fill: COLORS[part])

-> print_clip()
  out = Mux.new(BASE+"release/Solos.mp4",rate: [30,1],audio: BASE+"release/Solos.wav",frames: 180,audio_kbps: 256)
  i = 0
  while i < 180
    reel = VideoEncoder.new(1920,1080,rate: [30,1],codec: :h264,bitrate: 6500000,gop: 60)
    stop = i+60
    while i < stop
      draw(i)
      CARD.write_png(BASE+".build/solo.png") if i == 94
      reel.encode(CARD.bytes(true),7680)
      i += 1
    piece = reel.segment
    out.append(piece)
    piece.release
    reel.close
  out.close

isolate()
print_clip()
