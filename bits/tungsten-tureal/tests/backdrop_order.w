# Coplanar ties must still belong to the later opaque draw. The glass
# must be composited after both surfaces, even when water moves last.
use ../lib/tureal
GC.enable

-> frame(s,nodes,late,mirror = false)
  s.view_nodes = nodes
  s.late_backdrop = late
  ccall("w_tu_begin",0x102231ff)
  s.depth(0,0,~8.0)
  s.view(~0.0,s.camera,mirror)
  pixels = u8[640*400*4]
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

raise "Device" if !ccall("w_tu_open","Opaque ordering",640,400,true)
begin
  s = Tureal:Scene.new(640,400,"assets/shaders")
  s.shadow_quality(512)
  s.camera.reset(0,0,~3.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~0.12)
  m = s.mesh
  [0x468ceaff,0xff6633ff,0xccee3388].each_with_index ->(color,i)
    m.block(0,-~0.5,0,~1.0,~1.0,~0.4,color)
    m.upload(i,false)
  water = s.add(0)
  land = s.add(1)
  glass = s.add(2).place(0,0,~0.5).coverage("blend")
  s.backdrop = water
  s.measure_backdrop = true
  clear = frame(s,[],true)
  raise "Empty" if s.backdrop_samples != -1
  sea = frame(s,[water],true)
  raise "Hidden" if sea == clear || s.backdrop_samples <= 0
  shore = frame(s,[land],true)
  raise "Filtered" if shore == sea || shore == clear || s.backdrop_samples != -1
  raise "Tie" if frame(s,[water,land],true) != shore || s.backdrop_samples != 0
  raise "Second" if frame(s,[land,water],true) != sea || s.backdrop_samples != -1
  layers = [water,land,glass]
  original = frame(s,layers,false)
  raise "Missing blend" if original == shore || s.transparent != 1
  raise "Order" if frame(s,layers,true) != original || s.transparent != 1
  mirror = frame(s,layers,false,true)
  raise "Mirror" if frame(s,layers,true,true) != mirror
  s.measure_backdrop = false
  raise "Counter" if frame(s,layers,true) != original || s.backdrop_samples != -1
  s.close
  << "PASS Backdrop depth ties, filtered nodes, glass, mirror and disabled counters"
ensure
  ccall("w_tu_close")
