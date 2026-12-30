# Microscope reconstruction in the local normal frame. An insert on
# two timescales follows one contact all the way to the dry patch.
use core/metal
use ../../apps/studio/lib/audio
use music/bubbles
use music/films

BASE = __DIR__+"/"
DEVICE = metal_device()
DESK = metal_queue(DEVICE)
PIXELS = 1920*1080
SCREEN = metal_buffer(DEVICE,PIXELS*4)
RGBA = metal_buffer_view(SCREEN,8,PIXELS*4)
GLASS = metal_buffer(DEVICE,PIXELS*4)
INK = metal_buffer_view(GLASS,8,PIXELS*4)
STATE = metal_buffer(DEVICE,256)
CAP_FILE = File.mmap(BASE+".build/caps.bin")
CAP_COUNT = File.size(BASE+".build/caps.bin") / 16
CAPS = CAP_FILE.view_at(0,-32,CAP_COUNT*4)
CARD = Canvas.new(1920,1080)
NAMES = ["Contact boiling","Evaporation","Leidenfrost rebound"]
SPEEDS = [3600,180,2400]
LEADS = [~-0.6,~2.4,~-0.9]

-> copy_card(view, ptr) (u8[] i64) i64
  dest = ccall_nobox("w_u8_live_data_ptr", view) ## i64
  raw_memcpy(dest,ptr,8294400)
  dest

# Intermittent escape at the wet perimeter. Expand time for listening
# and compress the high capillary frequencies into the audible range.
-> vent_pulses(clip, caps, n, origin, speed) (f32[] f32[] i64 f64 i64) i64
  j = 0 ## i64
  count = 0 ## i64
  while j < n
    k = j*4
    onset = (((caps[k+1] ## f64)-origin)*(speed ## f64)*(~80.0 / ~3.0)+~0.5) ## i64
    if onset >= 0 && onset < 287999
      r = caps[k+2] ## f64
      tau = Math.sqrt(~1060.0*r*r*r / ~0.05589)
      hz = ~0.45016 / (tau*(~25.0+Math.sqrt(speed ## f64)))
      tone = hz / Math.sqrt(~1.0+hz*hz / ~169000000.0)
      gain = ~0.041*Math.sqrt((r*~125000.0)**3)
      decay = ~0.0005+tau*(speed ## f64)*~1.8
      pan = ~0.68*Math.cos(caps[k+3] ## f64)
      power = radiate(clip,288000,onset,pan,771+j*92473,gain,tone,~1.48,decay,~1.1,~11500.0,~2.0)
      count += 1 if power > ~0.0
    j += 1
  count

-> microcaps(tick, radius)
  active = 0
  j = 0
  while j < CAP_COUNT
    k = 4*j
    a = CAPS[k]
    b = CAPS[k+1]
    if a <= tick && tick < b
      u = (tick-a) / (b-a)
      size = CAPS[k+2] / radius * Math.pow(u,~0.333333333)
      angle = CAPS[k+3]
      metal_buffer_write_f32(STATE,12+4*active,Math.cos(angle))
      metal_buffer_write_f32(STATE,13+4*active,Math.sin(angle))
      metal_buffer_write_f32(STATE,14+4*active,size)
      metal_buffer_write_f32(STATE,15+4*active,u)
      active += 1
    j += 1
  raise "Cap pool" if active > 12
  metal_buffer_write_f32(STATE,11,active+~0.0)

-> listen(bus, part, data, count, origin, speed) (f32[] i64 f32[] i64 f64 i64) f64
  clip = f32[576000]
  totals = i64[3]
  j = 0 ## i64
  while j < count
    film_voice(data,32*j,clip,288000,origin,speed,totals)
    j += 1
  if part < 2
    bus_scale(clip,576000,~0.34)
    heard = vent_pulses(clip,CAPS,CAP_COUNT,origin,speed)
    << "pulses [part] [heard]"
  chamber(clip,288000)
  peak = bus_peak(clip,576000)
  raise "Silent film" if peak <= ~0.0
  bus_scale(clip,576000,~0.73 / peak)
  j = 0
  while j < 288000
    gain = ~1.0
    gain = (~288000.0-(j ## f64)) / ~16000.0 if j > 272000
    gain = (j ## f64) / ~3200.0 if j < 3200
    bus[part*576000+2*j] = ((clip[2*j] ## f64)*gain) ## f32
    bus[part*576000+2*j+1] = ((clip[2*j+1] ## f64)*gain) ## f32
    j += 1
  << "film [part] [origin] [speed] [totals[0]] [totals[1]] [totals[2]] [peak]"
  peak

-> text_line(x,y,title,size,weight,color,anchor,space)
  CARD.text(x,y,title,family: "Helvetica Neue",size: size,weight: weight,fill: color,anchor: anchor,spacing: space)

-> value_at(x, label, value)
  text_line(x,950,label,22,600,"#adb2bc","start",3)
  CARD.text(x,1030,value,family: "DIN Condensed",size: 70,weight: 700,fill: "#f4f5fb")

# Linear interpolation of the integrated fluxes. The GPU evaluates
# the faster capillary deformation at the shutter time within a step.
-> reading(e, count, tick, speed, frame) (f32[] i64 f64 i64 i64) f64
  j = 0 ## i64
  vapor = ~0.0 ## f64
  flux = ~0.0 ## f64
  r = e[11] ## f64
  gap = ~0.0 ## f64
  while j < count
    k = 32*j
    t = e[k] ## f64
    dt = (e[k+1] ## f64)-t
    if tick >= t
      u = (tick-t) / dt
      u = ~1.0 if u > ~1.0
      r += u*((e[k+8] ## f64)-r)
      vapor += u*(e[k+16] ## f64)
      gap = e[k+10] ## f64
      if tick <= (e[k+1] ## f64)
        flux = (e[k+16] ## f64) / dt
    j += 1
  last = 32*(count-1)
  stop = e[last+1] ## f64
  if tick > stop
    gap = ~0.0
  metal_buffer_write_f32(STATE,0,(tick-(e[0] ## f64)) / ~1.8)
  metal_buffer_write_f32(STATE,1,(stop-(e[0] ## f64)) / ~1.8)
  metal_buffer_write_f32(STATE,2,e[11])
  metal_buffer_write_f32(STATE,3,r)
  metal_buffer_write_f32(STATE,4,e[12])
  metal_buffer_write_f32(STATE,5,e[last+15])
  metal_buffer_write_f32(STATE,6,e[7])
  metal_buffer_write_f32(STATE,7,flux)
  metal_buffer_write_f32(STATE,8,frame ## f64)
  metal_buffer_write_f32(STATE,9,gap)
  metal_buffer_write_f32(STATE,10,vapor*~0.0001)
  vapor*~0.1

-> capture(kernel, part, frame, data, count)
  speed = SPEEDS[part]
  delta = LEADS[part]+frame*~60.0 / speed
  ms = (delta / ~1.8).round(3)
  ng = reading(data,count,data[0]+delta,speed,frame).round(2)
  metal_buffer_write_f32(STATE,11,~0.0)
  microcaps(data[0]+delta,data[11]) if part < 2
  microns = (data[11]*~1000000.0).round(1)
  gap = (metal_buffer_read_f32(STATE,9)*~1000000.0).round(1)
  degrees = data[7].round(1)
  id = data[2].to_i
  CARD.clear
  text_line(76,66,"TUNGSTEN",36,700,"#f5f6fa","start",6)
  text_line(375,66,"HOT METAL",33,500,"#ff966d","start",6)
  text_line(1840,65,"[speed]× SLOW MOTION",25,600,"#e5e6f0","end",3)
  text_line(960,65,"QUENCH   /   DROP [id]",25,600,"#f5f6fa","middle",4)
  text_line(77,181,NAMES[part],62,600,"#fff1e8","start",0)
  text_line(1840,171,"[ms] ms",35,500,"#ffd1b5","end",1)
  value_at(76,"METAL AT IMPACT","[degrees] °C")
  value_at(568,"INITIAL RADIUS","[microns] µm")
  value_at(1054,"EVAPORATED","[ng] ng")
  value_at(1500,"VAPOR FILM","[gap] µm")
  CARD.rect(0,878,1920,3,fill: "#333844")
  CARD.rect(0,878,1920*(frame+1) / 180,3,fill: "#ff875e")
  copy_card(INK,CARD.data_pointer)
  metal_dispatch_n(DESK,kernel,[SCREEN,GLASS,STATE],PIXELS)

-> main()
  source = ""
  ["lens","tool","flow","heat","wall","hot"].each ->(name)
    source += File.read(BASE+"scene/"+name+".metal")+"\n"
  kernel = metal_pipeline(metal_compile_source(DEVICE,source),"hotPlate")
  recordings = []
  bus = f32[1728000]
  part = 0
  while part < 3
    name = part == 2 ? "lift" : "boil"
    path = BASE+".build/"+name+".bin"
    count = File.size(path) / 128
    file = File.mmap(path)
    e = file.view_at(0,-32,count*32)
    listen(bus,part,e,count,e[0]+LEADS[part],SPEEDS[part])
    recordings.push(file)
    part += 1
  audio = BASE+"release/HotMetal-Sound.wav"
  write_wav_s24(audio,bus,864000,48000)
  out = Mux.new(BASE+"release/HotMetal.mp4",rate: [30,1],audio: audio,frames: 540,audio_kbps: 256)
  part = 0
  while part < 3
    file = recordings[part]
    name = part == 2 ? "lift" : "boil"
    count = File.size(BASE+".build/"+name+".bin") / 128
    data = file.view_at(0,-32,count*32)
    i = 0
    while i < 180
      reel = VideoEncoder.new(1920,1080,rate: [30,1],codec: :h264,bitrate: 14000000,gop: 30)
      stop = i+30
      while i < stop
        capture(kernel,part,i,data,count)
        reel.encode(RGBA,7680)
        if i == 25 || i == 65 || i == 103 || i == 151
          Canvas.write_pixels(RGBA,1920,1080,BASE+".build/hot[part]-[i].png")
        i += 1
      piece = reel.segment
      out.append(piece)
      piece.release
      reel.close
    file.close
    part += 1
  out.close
  0

exit main()
