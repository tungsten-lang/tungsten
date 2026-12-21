# Compare an advected cloud with an equivalent camera displacement.
# No post processing, sky tint or material response in channel 9.
use ../lib/tureal
GC.enable

-> sky_frame(s,t)
  ccall("w_tu_begin",0x102231ff)
  s.render(t,0,0,~6.0)
  pixels = u8[640*512*4]
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

-> check_sky(a,b,c) (u8[] u8[] u8[]) i64
  i = 0
  moving = 0
  while i < 640*512*4
    raise "Projection drift" if (a[i]-c[i]).abs > 1
    moving += 1 if (a[i]-b[i]).abs > 50
    if (i / 4)%640 >= 64
      raise "Travel" if (a[i-64*4]-b[i]).abs > 1
    i += 4
  moving

-> soft_cells(pixels) (u8[]) i64
  n = 0
  i = 0
  while i < 640*512*4
    n += 1 if pixels[i] > 0 && pixels[i] < 255
    i += 4
  n

-> footprints(s,caster,size,phase,body)
  s.shadow_quality(size)
  s.sun_radius = ~0.09
  s.fragment_source(1,body)
  caster.visible = true
  caster.x = phase
  ccall("w_tu_begin",0xffffffff)
  s.depth(0,0,~5.1,false,true,~0.4)
  caster.visible = false
  s.view(~0.4,s.camera)
  pixels = u8[640*512*4]
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

raise "Device" if !ccall("w_tu_open","Cloud projection",640,512,true)
begin
  s = Tureal:Scene.new(640,512,"assets/shaders")
  s.camera.reset(0,0,~8.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~1.5706)
  s.sun = [~0.46,~1.0,~0.1]
  s.shadow_quality(512)
  mesh = s.mesh
  mesh.block(0,-1,0,30,1,30,0xffffffff)
  mesh.upload(0)
  floor = s.add(0)
  floor.casts = false
  s.channel_view = 9
  clear = sky_frame(s,~0.0)
  s.clouds = Tureal:CloudLayer.new(6,3,1,0,~0.52,~0.9)
  a = sky_frame(s,~0.0)
  b = sky_frame(s,~1.0)
  s.camera.pan(64,0)
  c = sky_frame(s,~1.0)
  moving = check_sky(a,b,c)
  raise "Insufficient movement" if moving < 10000
  s.camera.pan(-64,0)
  raise "Phase wrap" if a != sky_frame(s,~384.0)
  s.clouds = nil
  raise "Clear sky" if clear != sky_frame(s,~1.0)
  << "PASS Cloud advection, world alignment, wrap and clearing, [moving] moving pixels"

  # A sloped receiver extends past all four sides of a small shadow map.
  # Strips cross the borders at different angles, with gaps in between.
  floor.visible = false
  mesh.quad([-10,-2,-10],[-10,-2,10],[10,2,10],[10,2,-10],0xffffffff)
  mesh.upload(1)
  slope = s.add(1)
  slope.casts = false
  9.times ->(i)
    mesh.block((i-4)*~0.82,~1.6,0,~0.32,~0.24,12,0xffffffff)
  mesh.upload(2)
  caster = s.add(2)
  caster.yaw = ~0.62
  s.channel_view = 8
  body = s.fragment_text("assets/shaders/land.fs")
  reference = body.replace("#version 330","#version 330\n#define TUREAL_CHECK_EACH_TEXEL 1")
  raise "Reference switch" if reference == body
  [512,1024,2048,4096].each ->(size)
    [~0.0,~0.163].each ->(phase)
      a = footprints(s,caster,size,phase,reference)
      b = footprints(s,caster,size,phase,body)
      n = soft_cells(a)
      raise "Missing edge [size] [n]" if n < 500
      raise "Footprint [size] [phase]" if a != b
      << "Shadow [size] [phase] [n] partial pixels"
  << "PASS Exact moving strip shadows on inclined receiver across all four map sizes"
  s.close
ensure
  ccall("w_tu_close")
