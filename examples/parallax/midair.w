# A microscope view of the states on either side of a binary encounter.
# The first two plates come from the quench. The last is a chamber test.
use core/metal
use ../../apps/studio/lib/audio
use music/bubbles
use music/impacts

BASE = __DIR__+"/"
DEVICE = metal_device()
DESK = metal_queue(DEVICE)
PIXELS = 1920*1080
SCREEN = metal_buffer(DEVICE,PIXELS*4)
RGBA = metal_buffer_view(SCREEN,8,PIXELS*4)
GLASS = metal_buffer(DEVICE,PIXELS*4)
INK = metal_buffer_view(GLASS,8,PIXELS*4)
STATE = metal_buffer(DEVICE,1024)
ADJUST = metal_buffer(DEVICE,32)
CARD = Canvas.new(1920,1080)
NAMES = ["Coalescence","Rebound","Breakup"]
SPEEDS = [1200,1200,3600]
DETAIL = []

-> copy_card(view, ptr) (u8[] i64) i64
  dest = ccall_nobox("w_u8_live_data_ptr", view) ## i64
  raw_memcpy(dest,ptr,8294400)
  dest

-> listen()
  bus = f32[1728000]
  part = 0
  while part < 3
    mode = part+1
    file = File.mmap(BASE+".build/macro[mode].bin")
    e = file.view_at(0,-32,32)
    bodies = file.view_at(128,-32,200)
    speed = SPEEDS[part]
    clip = f32[576000]
    # The same contact and product oscillators used in the quench mix.
    energy = encounter_voice(e,0,bodies,clip,288000,115200,speed)
    raise "Silent encounter" if energy <= ~0.0
    chamber(clip,288000)
    peak = bus_peak(clip,576000)
    bus_scale(clip,576000,~0.68 / peak)
    j = 0
    while j < 576000
      bus[part*576000+j] = clip[j]
      j += 1
    angle = (Math.atan2(e[15],Math.sqrt(~1.0-e[15]*e[15]))*~57.295779513).round(1)
    ra = (e[20]*~1000000.0).round.to_i
    rb = (e[21]*~1000000.0).round.to_i
    velocity = e[11].round(3)
    we = e[16].round(2)
    DETAIL.push(["[ra] + [rb] µm","[velocity] m/s","[angle]°","[we]"])
    << "macro [mode] [e[0]] [e[1]] [speed] [ra] [rb] [velocity] [angle] [we] [peak]"
    file.close
    part += 1
  write_wav_s24(BASE+"release/Midair-Sound.wav",bus,864000,48000)

-> text_line(x,y,title,size,weight,color,anchor,space)
  CARD.text(x,y,title,family: "Helvetica Neue",size: size,weight: weight,fill: color,anchor: anchor,spacing: space)

-> value_at(x, label, value)
  text_line(x,950,label,22,600,"#adb2bc","start",3)
  CARD.text(x,1030,value,family: "DIN Condensed",size: 70,weight: 700,fill: "#f4f5fb")

-> capture(kernel, balance, part, frame)
  speed = SPEEDS[part]
  ms = (frame-72)*~1000.0 / (~30.0*speed)
  metal_buffer_write_f32(STATE,232,ms)
  metal_buffer_write_f32(STATE,233,frame+~0.0)
  data = DETAIL[part]
  CARD.clear
  text_line(76,66,"TUNGSTEN",36,700,"#f5f6fa","start",6)
  text_line(375,66,"MIDAIR",33,500,"#ff966d","start",6)
  text_line(1840,65,"[speed]× SLOW MOTION",25,600,"#e5e6f0","end",3)
  text_line(960,65,part == 2 ? "CONTROLLED TEST" : "QUENCH REPLAY",25,600,"#f5f6fa","middle",4)
  text_line(77,181,NAMES[part],62,600,"#fff1e8","start",0)
  elapsed = ms.round(3)
  text_line(1840,171,"[elapsed] ms",35,500,"#ffd1b5","end",1)
  value_at(76,"INCOMING RADII",data[0])
  value_at(568,"RELATIVE SPEED",data[1])
  value_at(1054,"IMPACT ANGLE",data[2])
  value_at(1500,"WEBER NUMBER",data[3])
  CARD.rect(0,878,1920,3,fill: "#333844")
  CARD.rect(0,878,1920*(frame+1) / 180,3,fill: "#ff875e")
  CARD.rect(766,867,4,25,fill: "#ffb28d")
  copy_card(INK,CARD.data_pointer)
  metal_dispatch_n(DESK,balance,[STATE,ADJUST],1)
  metal_dispatch_n(DESK,kernel,[SCREEN,GLASS,STATE,ADJUST],PIXELS)
  residual = metal_buffer_read_f32(ADJUST,7)
  raise "Invalid neck volume" unless residual >= ~0.0 && residual < ~0.003
  residual

-> main()
  src = File.read(BASE+"scene/lens.metal")+"\n"+File.read(BASE+"scene/midair.metal")
  program = metal_compile_source(DEVICE,src)
  kernel = metal_pipeline(program,"microscope")
  balance = metal_pipeline(program,"balanceMacro")
  listen()
  out = Mux.new(BASE+"release/Midair.mp4",rate: [30,1],audio: BASE+"release/Midair-Sound.wav",frames: 540,audio_kbps: 256)
  part = 0
  while part < 3
    mode = part+1
    file = File.mmap(BASE+".build/macro[mode].bin")
    data = file.view_at(0,-32,232)
    i = 0
    while i < 232
      metal_buffer_write_f32(STATE,i,data[i])
      i += 1
    file.close
    i = 0
    worst = ~0.0
    while i < 180
      reel = VideoEncoder.new(1920,1080,rate: [30,1],codec: :h264,bitrate: 14000000,gop: 30)
      stop = i+30
      while i < stop
        error = capture(kernel,balance,part,i)
        worst = error if error > worst
        reel.encode(RGBA,7680)
        if i == 50 || i == 79 || i == 98 || i == 136
          Canvas.write_pixels(RGBA,1920,1080,BASE+".build/macro[mode]-[i].png")
        i += 1
      piece = reel.segment
      out.append(piece)
      piece.release
      reel.close
    << "volume [mode] [worst]"
    part += 1
  out.close
  0

exit main()
