# One real trajectory, then paired impacts on the same recorded surface.
use core/metal
use ../../apps/studio/lib/audio
use music/bubbles
use music/films
use music/residue
use scene/microscope

BASE = __DIR__+"/"
FILE = File.mmap(BASE+".build/stain.bin")
N = File.size(BASE+".build/stain.bin") / 128
EVENTS = FILE.view_at(0,-32,N*32)
STAIN = metal_buffer_for_mmap(DEVICE,FILE,0,N*128)
MAP_FILE = File.mmap(BASE+".build/stain_damage.bin")
MAPS = metal_buffer_for_mmap(DEVICE,MAP_FILE,0,N*16)
CELLS = File.size(BASE+".build/stain_mesh.bin") / 112
HISTORY = File.mmap(BASE+".build/stain_mesh.bin")
SNAP = File.mmap(BASE+".build/stain_probe.bin")
FACETS = metal_buffer_for_mmap(DEVICE,HISTORY,0,CELLS*112)
PATCH = metal_buffer_for_mmap(DEVICE,SNAP,0,CELLS*112)
LOOKUP = metal_buffer(DEVICE,1024*1024*16)
PROBE = metal_buffer(DEVICE,256)
BARRIER = metal_buffer(DEVICE,32)
SPEEDS = [150,15,8000]
SIZES = [180,240,180]
TITLES = ["Charring","Burn-off","A second impact"]

-> compare(lib)
  rows = metal_buffer(DEVICE,160*4)
  gas = metal_buffer(DEVICE,(26880*16+4)*64)
  counts = metal_buffer(DEVICE,60)
  solid = metal_buffer(DEVICE,26880*16)
  debit = metal_buffer(DEVICE,26880*4)
  cloud = metal_buffer(DEVICE,(26880*32+2)*48)
  patch = metal_buffer(DEVICE,80)
  cover = metal_buffer(DEVICE,4)
  metal_dispatch_n(DESK,metal_pipeline(lib,"restrike"),[STAIN,rows,gas,counts,solid,debit,cloud,PROBE,patch,cover,BARRIER,MAPS,PATCH,STATE],1)
  raise "Missing probe" unless metal_buffer_read_i32(counts,10) == 2
  raise "Bare metal did not rebound" unless metal_buffer_read_f32(PROBE,15) > ~0.0
  raise "Unbroken cushion" unless metal_buffer_read_f32(PROBE,42) == ~0.0 && metal_buffer_read_f32(PROBE,47) == ~0.0
  File.binwrite(BASE+".build/restrike.bin",metal_buffer_view(PROBE,8,256))
  File.binwrite(BASE+".build/barrier.bin",metal_buffer_view(BARRIER,8,32))
  j = 0
  while j < 2
    f = 32*j
    c = 4*j
    << "probe [j] [metal_buffer_read_f32(PROBE,f+7)] [metal_buffer_read_f32(BARRIER,c+1)] [metal_buffer_read_f32(BARRIER,c+2)] [metal_buffer_read_f32(PROBE,f+10)] [metal_buffer_read_f32(PROBE,f+15)] [metal_buffer_read_f32(PROBE,f+17)]"
    j += 1

-> mix_part(bus, part, offset)
  speed = SPEEDS[part]
  n = SIZES[part]*1600
  clip = f32[n*2]
  totals = i64[3]
  j = 0
  if part < 2
    origin = EVENTS[0]+(part == 0 ? ~0.0 : ~72.0)
    while j < N
      residue_voice(EVENTS,j*32,clip,n,origin,speed,totals)
      j += 1
    flake_mix(clip,n,origin,speed,EVENTS[1].to_i)
  else
    trial = f32[64]
    while j < 64
      trial[j] = metal_buffer_read_f32(PROBE,j)
      j += 1
    # The two controlled trials occur simultaneously on opposite sides.
    trial[4] = ~-0.71
    trial[36] = ~0.71
    origin = (trial[0] ## f64)-~0.3675
    film_voice(trial,0,clip,n,origin,speed,totals)
    film_voice(trial,32,clip,n,origin,speed,totals)
  chamber(clip,n)
  soften(clip,n)
  peak = bus_peak(clip,n*2)
  raise "Silent shot" if peak <= ~0.0
  << "audio [part] [speed] [totals[0]] [totals[1]] [totals[2]] [peak]"
  spread(clip,bus,n,offset,peak)

-> trial_titles(elapsed)
  line(480,252,"CLEAN TUNGSTEN",27,600,"#f4f5fb","middle",4)
  line(1440,252,"CHARRED SURFACE",27,600,"#f4f5fb","middle",4)
  CARD.rect(959,228,2,650,fill: "#696268")
  j = 0
  while j < 2
    k = 32*j
    t = (metal_buffer_read_f32(PROBE,k+1)-metal_buffer_read_f32(PROBE,k)) / ~1.8
    take = elapsed / t
    take = ~0.0 if take < ~0.0
    take = ~1.0 if take > ~1.0
    q = (metal_buffer_read_f32(PROBE,k+17)*take / ~1000.0).round(2)
    status = "Approach"
    if elapsed >= ~0.0
      status = j == 0 ? "Vapor film" : "Wetting"
      status = "Rebound" if j == 0 && elapsed > t
    value_at(76+960*j,"CONTACT MODE",status,j == 0 ? "#abe1ff" : "#ffac7c")
    value_at(565+960*j,"HEAT TO DROP","[q] µJ","#f4f5fb")
    j += 1

-> capture(kernel, part, frame)
  speed = SPEEDS[part]
  step = (part == 0 ? ~0.0 : ~72.0)+frame*~60.0 / speed
  elapsed = step / ~1.8
  id = EVENTS[1].to_i
  CARD.clear
  line(76,66,"TUNGSTEN",36,700,"#f5f6fa","start",6)
  line(375,66,"RESIDUE",33,500,"#ff966d","start",6)
  line(1840,65,"[speed]× SLOW MOTION",25,600,"#e5e6f0","end",3)
  line(77,181,TITLES[part],62,600,"#fff1e8","start",0)
  if part == 2
    elapsed = (frame-49)*~1000.0 / (~30.0*speed)
    line(960,65,"PAIRED TEST   /   80 µm   ·   0.46 m/s",25,600,"#f5f6fa","middle",3)
    trial_titles(elapsed)
  else
    k = step.round.to_i*32
    line(960,65,"QUENCH   /   DROP [id]",25,600,"#f5f6fa","middle",4)
    temp = EVENTS[k+2].round.to_i
    carbon = (EVENTS[k+9]*~1000.0).round(1)
    organic = (EVENTS[k+8]*~1000.0).round(1)
    mineral = (EVENTS[k+10]*~1000.0).round(1)
    value_at(76,"DEPOSIT","[temp] °C","#ffa17b")
    value_at(568,"ORGANIC MATTER","[organic] ng","#f4f5fb")
    value_at(1054,"CHAR","[carbon] ng","#f4f5fb")
    value_at(1500,"MINERAL ASH","[mineral] ng","#dfddce")
  ms = elapsed.round(3)
  line(1840,171,"[ms] ms",35,500,"#ffd1b5","end",1)
  CARD.rect(0,878,1920,3,fill: "#333844")
  CARD.rect(0,878,1920*(frame+1) / SIZES[part],3,fill: "#ff875e")
  copy_card(INK,CARD.data_pointer)
  metal_buffer_write_f32(STATE,0,step)
  metal_buffer_write_f32(STATE,1,elapsed)
  metal_buffer_write_f32(STATE,2,part+~0.0)
  metal_buffer_write_f32(STATE,3,frame+~0.0)
  metal_buffer_write_f32(STATE,4,SIZES[part]+~0.0)
  metal_dispatch_n(DESK,kernel,[SCREEN,GLASS,STATE,STAIN,PROBE,BARRIER,LOOKUP],PIXELS)

-> main()
  source = ""
  ["lens","tool","flow","heat","wall","residue","impact","hot","restrike","mesh_lens","residue_lens"].each ->(name)
    source += File.read(BASE+"scene/"+name+".metal")+"\n"
  lib = metal_compile_source(DEVICE,source)
  kernel = metal_pipeline(lib,"ashPlate")
  metal_buffer_write_f32(STATE,4,CELLS+~0.0)
  metal_dispatch_n(DESK,metal_pipeline(lib,"mapCrust"),[FACETS,LOOKUP,STATE],1024*1024)
  compare(lib)
  bus = f32[1920000]
  mix_part(bus,0,0)
  mix_part(bus,1,576000)
  mix_part(bus,2,1344000)
  audio = BASE+"release/Residue-Sound.wav"
  write_wav_s24(audio,bus,960000,48000)
  out = Mux.new(BASE+"release/Residue.mp4",rate: [30,1],audio: audio,frames: 600,audio_kbps: 320)
  part = 0
  while part < 3
    i = 0
    while i < SIZES[part]
      reel = VideoEncoder.new(1920,1080,rate: [30,1],codec: :h264,bitrate: 14000000,gop: 30)
      stop = i+30
      while i < stop
        capture(kernel,part,i)
        reel.encode(RGBA,7680)
        if i == 20 || i == 54 || i == 96 || i == 145 || i == 210
          Canvas.write_pixels(RGBA,1920,1080,BASE+".build/ash[part]-[i].png")
        i += 1
      piece = reel.segment
      out.append(piece)
      piece.release
      reel.close
    part += 1
  out.close
  SNAP.close
  HISTORY.close
  MAP_FILE.close
  FILE.close
  0

exit main()
