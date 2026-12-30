# Two 12 s macro takes. Select complete trees in the prepass, then track
# their actual live slots in the replay. Slot order can change between runs.
use ../../../apps/studio/lib/audio
use ../music/bubbles
use ../music/impacts

ORIGINS = [7950,8364]
SHOTS = []
FINDERS = metal_buffer(DEVICE,LANES*16)

-> select_splash(rows, count, start, part) (f32[] i64 i64 i64) i64
  best = -1 ## i64
  score = ~0.0 ## f64
  i = 0 ## i64
  while i < count
    k = 40*i
    x = rows[k+12] ## f64
    z = rows[k+14] ## f64
    onset = (rows[k+15] ## f64) - (start ## f64)
    eligible = rows[k+3] < start && onset > ~30.0 && onset < ~54.0
    if part == 0
      eligible = eligible && x > ~0.24 && x < ~0.69 && z > ~0.35 && z < ~0.78
    # The sorted trace keeps every descendant next to its root.
    depth = ~0.0 ## f64
    j = i+1
    while j < count && rows[j*40+32] >= ~0.0
      hit = rows[j*40+15] ## f64
      eligible = false if hit <= ~0.0 || hit >= start+335
      level = rows[j*40+2] ## f64
      depth = level if level > depth
      j += 1
    rank = rows[k+34] ## f64
    rank = depth if part == 0
    value = rank + (rows[k+23] ## f64)*~1000.0
    if eligible && rank > ~1.0 && value > score
      best = i
      score = value
    i = j
  best

# Stereo-linked gain for listening to quiet late returns. Only the isolated
# study uses this compressor. The full film keeps the physical mix.
-> solo_mix(clip, bus, part, peak) (f32[] f32[] i64 f64) i64
  i = 0 ## i64
  envelope = ~0.0 ## f64
  while i < 1152000
    l = (clip[i] ## f64) / peak
    r = (clip[i+1] ## f64) / peak
    envelope *= ~0.9995
    envelope = l*l if l*l > envelope
    envelope = r*r if r*r > envelope
    gain = ~0.7 / Math.sqrt(Math.sqrt(~0.000001+envelope))
    bus[1152000*part+i] = (l*gain) ## f32
    bus[1152000*part+i+1] = (r*gain) ## f32
    i += 2
  i

-> prepare_cascade(path)
  file = BASE+".build/flights.bin"
  count = File.size(file) / FLIGHT_BYTES
  trace = File.mmap(file)
  rows = trace.view_at(0,-32,count*40)
  bus = f32[2304000]
  part = 0
  while part < 2
    origin = ORIGINS[part]
    index = select_splash(rows,count,origin,part)
    raise "No complete splash in tracking window" if index < 0
    stop = index+1
    while stop < count && rows[stop*40+32] >= ~0.0
      stop += 1
    n = stop-index
    tree = trace.view_at(index*FLIGHT_BYTES,-32,n*40)
    site = tree[0].to_i
    birth = tree[1].to_i
    stamps = []
    j = 0
    while j < n
      stamps.push(tree[j*40+15])
      j += 1
    SHOTS.push([site,birth,stamps])
    clip = f32[1152000]
    hits = i64[4]
    returns_audio(tree,n,clip,576000,origin,60,hits)
    raise "Incomplete splash sound" if hits[0] != n || hits[1] != n-1
    chamber(clip,576000)
    solo_mix(clip,bus,part,bus_peak(clip,1152000))
    << "cascade [origin] [site] [birth] [tree[15]] [hits[0]] [hits[1]] [hits[2]] [hits[3]]"
    part += 1
  trace.close
  write_wav_s24(path,bus,1152000,48000)

# Parents always precede their children, even in the un-ordered live buffer.
# Follow the central jet while also counting every rim drop and landing.
-> follow_tree(rows, count, site, birth, tick, stats, marks) (f32[] i64 i64 i64 i64 i64[] f32[]) i64
  focus = -1 ## i64
  i = 0 ## i64
  while i < count
    k = i*40
    if (rows[k] ## i64) == site && (rows[k+1] ## i64) == birth
      if (rows[k+32] ## i64) == focus && rows[k+33] == ~0.0 && rows[k+3] <= tick
        focus = i
      hit = rows[k+15] ## f64
      age = ~-1.0 ## f64
      age = (tick ## f64)-hit if hit > ~0.0
      if rows[k+3] <= tick && age < ~15.0
        cursor = stats[3]*4
        loc = k+12
        loc = k+4 if rows[k+3] == tick
        marks[cursor] = rows[loc]
        marks[cursor+1] = rows[loc+1]
        marks[cursor+2] = rows[loc+2]
        marks[cursor+3] = age ## f32
        stats[3] += 1
      if hit > ~0.0
        stats[0] += 1
        children = rows[k+34] ## i64
        stats[1] += children
      stats[2] = k if rows[k+2] == ~0.0
    i += 1
  focus*40

-> frame_cascade(tick)
  part = tick >= ORIGINS[1] ? 1 : 0
  shot = SHOTS[part]
  stamps = shot[2]
  stats = i64[4]
  marks = metal_buffer_view(FINDERS,-32,LANES*4)
  live = metal_buffer_view(FLIGHTS,-32,LANES*40)
  k = follow_tree(live,metal_buffer_read_i32(TOTAL,6),shot[0],shot[1],tick,stats,marks)
  metal_buffer_write_f32(CONTROL,11,stats[3]+~0.0)
  raise "Lost splash" if k < 0
  pos = k+12
  pos = k+4 if tick == live[k+3]
  # Pull back for the expanding rim, then ease back onto the column.
  weight = ~0.0
  elapsed = tick-stamps[0]
  if part == 1 && elapsed > ~0.0
    u = elapsed / ~40.0
    u = (~150.0-elapsed) / ~39.0 if elapsed > ~111.0
    u = ~1.0 if u > ~1.0
    u = ~0.0 if u < ~0.0
    weight = ~0.89*u*u*(~3.0-~2.0*u)
  j = 0
  while j < 3
    target = live[pos+j]*(~1.0-weight)+live[stats[2]+12+j]*weight
    metal_buffer_write_f32(CONTROL,8+j,target)
    j += 1
  title = part == 0 ? "CAPILLARY CASCADE" : "RIM BREAKUP"
  LABELS.text(960,59,title,family: "Helvetica Neue",size: 25,weight: 600,anchor: "middle",spacing: 4,fill: "#edeef4")
  LABELS.text(1840,59,"60× SLOW MOTION",family: "Helvetica Neue",size: 25,weight: 600,anchor: "end",spacing: 3,fill: "#edeef4")
  stamps.each ->(stamp)
    x = (stamp-ORIGINS[part])*~1920.0 / ~359.0
    LABELS.rect(x-2,863,4,23,fill: tick >= stamp ? "#ffb08a" : "#8a939e")
  ms = (elapsed / ~1.8).round(1)
  rad = (live[k+23]*~1000000.0).round(1)
  gen = live[k+2].to_i
  metric(76,"FROM FIRST IMPACT","[ms] ms","#ffa17b")
  metric(532,"TRACKED RADIUS","[rad] µm","#ffffff")
  if part == 0
    metric(988,"GENERATION","[gen]","#ffffff")
  else
    metric(988,"DROPS PRODUCED","[stats[1]]","#ffffff")
  metric(1444,"IMPACTS","[stats[0]]","#abe1ff")
  if (tick-ORIGINS[part]) % 15 == 0 || tick == ORIGINS[part]+359
    << "tracking [tick] [gen] [stats[0]] [stats[1]] [rad]"
