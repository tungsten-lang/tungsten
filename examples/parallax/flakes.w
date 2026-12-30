# Macro film of one fracture, its dislodging drop, descent and bath contact.
use core/metal
use ../../apps/studio/lib/audio
use music/bubbles
use music/residue
use scene/microscope

BASE = __DIR__+"/"
RIM_FILE = File.mmap(BASE+".build/rim.bin")
COOL_FILE = File.mmap(BASE+".build/fall.bin")
SCORE = File.mmap(BASE+".build/peel.bin")
CUTS = File.mmap(BASE+".build/flake_cues.bin")
SELECTION = File.mmap(BASE+".build/selection.bin")
CHOICE = SELECTION.view_at(0,-32,2)
TIMES = CUTS.view_at(0,-32,20)
STEPS = File.size(BASE+".build/peel.bin") / 52
CLICKS = SCORE.view_at(0,-32,STEPS*13)
STRIDE = 72
RIM_SIZE = File.size(BASE+".build/rim.bin")
PLATE = RIM_FILE.view_at(0,-32,RIM_SIZE / 4)
BURN = metal_buffer_for_mmap(DEVICE,RIM_FILE,0,RIM_SIZE)
AIR_SIZE = File.size(BASE+".build/fall.bin")
COOL = COOL_FILE.view_at(0,-32,AIR_SIZE / 4)
FLIGHT = metal_buffer_for_mmap(DEVICE,COOL_FILE,0,AIR_SIZE)
PART_FILE = File.mmap(BASE+".build/parts.bin")
DETACHED = metal_buffer_for_mmap(DEVICE,PART_FILE,0,File.size(BASE+".build/parts.bin"))
SHAPE_FILE = File.mmap(BASE+".build/shapes.bin")
TILES = File.size(BASE+".build/shapes.bin") / 32
SHAPES = metal_buffer_for_mmap(DEVICE,SHAPE_FILE,0,TILES*32)
EDGE_FILE = File.mmap(BASE+".build/segments.bin")
EDGES = metal_buffer_for_mmap(DEVICE,EDGE_FILE,0,File.size(BASE+".build/segments.bin"))
ATLAS = metal_buffer(DEVICE,TILES*65536*4)
MAP_A = metal_buffer(DEVICE,1024*1024*16)
MAP_B = metal_buffer(DEVICE,1024*1024*16)
LABELS = ["The first cracks","A passing drop","Free fall","Return to blood","A second deposit"]

-> bake_plate(lib,index,output)
  path = BASE+".build/plate[index].bin"
  source = File.mmap(path)
  bytes = File.size(path)
  facets = metal_buffer_for_mmap(DEVICE,source,0,bytes)
  metal_buffer_write_f32(STATE,4,(bytes / 112)+~0.0)
  metal_dispatch_n(DESK,metal_pipeline(lib,"mapCrust"),[facets,output,STATE],1024*1024)
  source.close

# Continuous, filtered air noise. A tumbling face modulates cross section.
# Read the drag and spin of the actual body sample by sample.
-> friction(samples, clip, n, origin, speed, contact) (f32[] f32[] i64 f64 i64 f64) i64
  i = 0 ## i64
  state = 317839 ## i64
  low = ~0.0 ## f64
  high = ~0.0 ## f64
  while i < n
    tick = origin+(i ## f64)*~0.0375 / (speed ## f64)
    k = ((tick-(samples[0] ## f64)) ## i64)*32
    if tick < contact
      vx = samples[k+8] ## f64
      vy = samples[k+9] ## f64
      vz = samples[k+10] ## f64
      spin = (samples[k+27] ## f64)*(samples[k+7] ## f64)
      u = Math.sqrt(vx*vx+vy*vy+vz*vz+spin*spin)
      normal = vx*(samples[k+24] ## f64)+vy*(samples[k+25] ## f64)+vz*(samples[k+26] ## f64)
      level = ~0.018*Math.sqrt(u+normal.abs)
      if speed >= 1800
        level *= ~0.055*(~1.0-Math.exp(~-4.0*(contact-tick)))
      state = (state*48271) % 2147483647
      white = (state ## f64) / ~1073741824.0-~1.0
      high += (white-high)*(~0.034+~0.21*u)
      low += (high-low)*~0.012
      value = level*(high-low)
      clip[2*i] = ((clip[2*i] ## f64)+value) ## f32
      clip[2*i+1] = ((clip[2*i+1] ## f64)+value*~0.81) ## f32
    i += 1
  i

-> mix_take(bus, part)
  origin = TIMES[part*4]+~0.0
  slow = TIMES[part*4+1].to_i
  source = TIMES[part*4+2].to_i
  fragment = TIMES[part*4+3].to_i
  n = 288000
  clip = f32[n*2]
  totals = i64[4]
  j = 0
  while j < STEPS
    k = j*13
    if CLICKS[k+1].to_i == source && (fragment < 0 || CLICKS[k+2].to_i == fragment)
      flake_voice(CLICKS,k,clip,n,origin,slow,totals)
    j += 1
  if part < 2 || part == 4
    vents = i64[3]
    j = part == 4 ? CHOICE[0].to_i : 0
    stop = part == 4 ? PLATE.size / STRIDE : CHOICE[0].to_i
    while j < stop
      residue_voice(PLATE,j*STRIDE,clip,n,origin,slow,vents)
      j += 1
  else
    path = COOL
    friction(path,clip,n,origin,slow,path[path.size-13]+~0.0)
  chamber(clip,n)
  soften(clip,n)
  peak = bus_peak(clip,n*2)
  raise "Silent fracture view" if peak <= ~0.0
  << "take [part] [origin] [slow] [source] [fragment] [totals[0]] [totals[1]] [totals[2]] [totals[3]] [peak]"
  spread(clip,bus,n,part*576000,peak)
  # A sustained air bed sounds much louder than isolated peak-matched
  # cracks. Keep the brief launch, then ease it under the impact cues.
  if part == 2 || part == 4
    j = 0
    while j < n
      gain = part == 2 ? ~0.23+~0.42*Math.exp(~-0.000047*j) : ~0.68
      at = part*576000+j*2
      bus[at] = (bus[at]*gain) ## f32
      bus[at+1] = (bus[at+1]*gain) ## f32
      j += 1

-> expose_flake(kernel,part,i)
  slow = TIMES[part*4+1].to_i
  tick = TIMES[part*4]+i*~60.0 / slow
  source = TIMES[part*4+2].to_i
  fragment = TIMES[part*4+3].to_i
  CARD.clear
  line(76,66,"TUNGSTEN",36,700,"#f5f6fa","start",6)
  line(375,66,"FLAKES",33,500,"#ff966d","start",6)
  line(1840,65,"[slow]× SLOW MOTION",25,600,"#e5e6f0","end",3)
  line(77,181,LABELS[part],62,600,"#fff1e8","start",0)
  subtitle = "DEPOSIT [source]"
  subtitle += "   /   FRAGMENT [fragment]" if fragment >= 0
  if part < 2 || part == 4
    start = part == 4 ? CHOICE[0].to_i*STRIDE : 0
    k = start+(tick-PLATE[start]).floor.to_i*STRIDE
    ms = ((tick-PLATE[start]) / ~1.8).round(2)
    line(1840,171,"[ms] ms after drying",34,500,"#ffd1b5","end",1)
    value_at(76,"SURFACE","[PLATE[k+2].round.to_i] °C","#ffa17b")
    value_at(545,"BROKEN BONDS","[PLATE[k+36].to_i]","#f4f5fb")
    value_at(1064,"FLAKES RELEASED","[PLATE[k+37].to_i]","#f4f5fb")
    if part != 1
      energy = (PLATE[k+34]*~1000.0).round(1)
      value_at(1500,"STRAIN ENERGY","[energy] mJ/m²","#ffcf92")
    else
      actor = PLATE[k+42].to_i
      subtitle += "   /   DROP [actor]"
      gap = (PLATE[k+50]*~1000000.0).round(1)
      value_at(1500,"VAPOR GAP","[gap] µm","#abe1ff")
  else
    t = COOL
    k = (tick-t[0]).floor.to_i*32
    mass = t[12]+t[13]+t[14]
    temp = (~37.0+t[k+15] / (~3.594*mass)).round.to_i
    elapsed = ((tick-t[0]) / ~1.8).round(2)
    if part == 2
      height = (t[k+5]*~60.0).round(1)
      line(1840,171,"[elapsed] ms in flight",34,500,"#ffd1b5","end",1)
      value_at(76,"TEMPERATURE","[temp] °C","#ffa17b")
      value_at(545,"HEIGHT ABOVE DATUM","[height] mm","#f4f5fb")
      v = (t[k+9]*~1000.0).round(1)
      value_at(1064,"VERTICAL SPEED","[v] mm/s","#abe1ff")
    else
      at = t.size-32
      elapsed = ((tick-t[at+19]) / ~1.8).round(3)
      line(1840,171,"[elapsed] ms from contact",34,500,"#ffd1b5","end",1)
      value_at(76,"ARRIVAL","[t[at+30].round.to_i] °C","#ffa17b")
      duration = ((t[at+19]-t[0]) / ~1.8).round(2)
      value_at(545,"TIME IN FLIGHT","[duration] ms","#f4f5fb")
      amount = elapsed < ~0.0 ? ~0.0 : t[at+18].round(2)
      value_at(1064,"HEAT TO BATH","[amount] µJ","#abe1ff")
    value_at(1500,"FLAKE MASS","[(mass*~1000.0).round(1)] ng","#f4f5fb")
  line(960,65,subtitle,25,600,"#f5f6fa","middle",4)
  CARD.rect(0,878,1920,3,fill: "#333844")
  CARD.rect(0,878,1920*(i+1) / 180,3,fill: "#ff875e")
  copy_card(INK,CARD.data_pointer)
  metal_buffer_write_f32(STATE,0,tick)
  metal_buffer_write_f32(STATE,1,i+~0.0)
  metal_buffer_write_f32(STATE,2,part+~0.0)
  metal_buffer_write_f32(STATE,3,(AIR_SIZE / 128)-~1.0)
  metal_buffer_write_f32(STATE,5,CHOICE[1]+~0.0)
  metal_buffer_write_f32(STATE,6,part == 4 ? CHOICE[0]+~0.0 : ~0.0)
  metal_dispatch_n(DESK,kernel,[SCREEN,GLASS,STATE,BURN,FLIGHT,DETACHED,part == 4 ? MAP_B : MAP_A,SHAPES,ATLAS],PIXELS)

-> main()
  project = ""
  ["lens","tool","flow","heat","wall","residue","impact","flake","hot","mesh_lens","residue_lens","flake_lens"].each ->(name)
    project += File.read(BASE+"scene/"+name+".metal")+"\n"
  lib = metal_compile_source(DEVICE,project)
  kernel = metal_pipeline(lib,"peelPlate")
  bake_plate(lib,0,MAP_A)
  bake_plate(lib,1,MAP_B)
  metal_dispatch_n(DESK,metal_pipeline(lib,"bakeShapes"),[SHAPES,EDGES,ATLAS],TILES*65536)
  bus = f32[2880000]
  part = 0
  while part < 5
    mix_take(bus,part)
    part += 1
  audio = BASE+"release/Flakes-Sound.wav"
  write_wav_s24(audio,bus,1440000,48000)
  out = Mux.new(BASE+"release/Flakes.mp4",rate: [30,1],audio: audio,frames: 900,audio_kbps: 320)
  part = 0
  while part < 5
    i = 0
    while i < 180
      reel = VideoEncoder.new(1920,1080,rate: [30,1],codec: :h264,bitrate: 16000000,gop: 30)
      stop = i+30
      while i < stop
        expose_flake(kernel,part,i)
        reel.encode(RGBA,7680)
        if i == 45 || i == 78 || i == 96 || i == 135
          Canvas.write_pixels(RGBA,1920,1080,BASE+".build/peel[part]-[i].png")
        i += 1
      piece = reel.segment
      out.append(piece)
      piece.release
      reel.close
    part += 1
  out.close
  RIM_FILE.close
  COOL_FILE.close
  PART_FILE.close
  SHAPE_FILE.close
  EDGE_FILE.close
  SELECTION.close
  SCORE.close
  CUTS.close
  0

exit main()
