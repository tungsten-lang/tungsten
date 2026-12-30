# Shared 1080p macro camera, typography and close microphone.
DEVICE = metal_device()
DESK = metal_queue(DEVICE)
PIXELS = 1920*1080
SCREEN = metal_buffer(DEVICE,PIXELS*4)
RGBA = metal_buffer_view(SCREEN,8,PIXELS*4)
GLASS = metal_buffer(DEVICE,PIXELS*4)
INK = metal_buffer_view(GLASS,8,PIXELS*4)
STATE = metal_buffer(DEVICE,32)
CARD = Canvas.new(1920,1080)

-> copy_card(view, ptr) (u8[] i64) i64
  dest = ccall_nobox("w_u8_live_data_ptr", view) ## i64
  raw_memcpy(dest,ptr,8294400)
  dest


# A centered three-tap low-pass tames the brittle top octave of the
# close microphone without shifting the crackles relative to the picture.
-> soften(clip, frames) (f32[] i64) i64
  side = 0 ## i64
  while side < 2
    last = clip[side] ## f64
    j = side+2
    while j < 2*(frames-1)
      x = clip[j] ## f64
      clip[j] = (~0.25*(last+~2.0*x+(clip[j+2] ## f64))) ## f32
      last = x
      j += 2
    side += 1
  side


-> spread(clip, bus, n, offset, peak) (f32[] f32[] i64 i64 f64) i64
  # Lift the quiet grains between fractures in this isolated mix.
  j = 0 ## i64
  level = ~0.0 ## f64
  while j < n
    a = (clip[2*j] ## f64) / peak
    b = (clip[2*j+1] ## f64) / peak
    level *= ~0.99968
    level = a*a if a*a > level
    level = b*b if b*b > level
    gain = ~0.68 / Math.sqrt(Math.sqrt(~0.00004+level))
    gain *= (j ## f64) / ~3200.0 if j < 3200
    gain *= ((n-j) ## f64) / ~9600.0 if j > n-9600
    bus[offset+2*j] = (a*gain) ## f32
    bus[offset+2*j+1] = (b*gain) ## f32
    j += 1
  j

-> line(x,y,title,size,weight,color,anchor,space)
  CARD.text(x,y,title,family: "Helvetica Neue",size: size,weight: weight,fill: color,anchor: anchor,spacing: space)

-> value_at(x, label, value, accent)
  line(x,950,label,22,600,"#adb2bc","start",3)
  CARD.text(x,1030,value,family: "DIN Condensed",size: 69,weight: 700,fill: accent)
