# A candidate draw may skip discard only if the stock camera shader
# would cover every fragment. Check both routing and exact color.
use ../lib/tureal
GC.enable

-> image(s,enabled,mirror)
  s.solid_camera = enabled
  ccall("w_tu_begin",0x102231ff)
  s.depth(0,0,~8.0)
  s.view(~0.0,s.camera,mirror)
  pixels = u8[640*400*4]
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

-> compare(s,expected,label,mirror = false)
  reference = image(s,false,mirror)
  raise "Active with switch off" if s.solid_draws != 0 || s.solid_triangles != 0
  candidate = image(s,true,mirror)
  raise "Color [label]" if reference != candidate
  raise "Path [label] [s.solid_draws]" if s.solid_draws != expected || s.solid_triangles != (expected == 0 ? 0 : s.submitted)
  candidate

-> part(m,x,a)
  m.block(x,-~0.5,0,~0.78,~1.0,~0.38,0xf46c3600+a)
  m.segment_bounds()

raise "Device" if !ccall("w_tu_open","Camera coverage",640,400,true)
begin
  s = Tureal:Scene.new(640,400,"assets/shaders")
  s.shadow_quality(512)
  s.camera.reset(0,0,~3.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~0.12)
  m = s.mesh
  part(m,-~0.5,255)
  part(m,~0.5,255)
  m.upload(0,false,65536,true)
  p = s.add(0)
  all = compare(s,1,"solid")
  s.cell_culling = true
  compare(s,1,"cells")
  compare(s,0,"mirror",true)
  s.uniform(1,"subjectA",[0,0,0,1])
  compare(s,0,"character")
  p.subject = true
  compare(s,1,"character itself")
  p.subject = false
  s.uniform(1,"subjectA",[10,0,0,1])
  compare(s,1,"away from crew")
  s.uniform(1,"subjectB",[0,0,0,1])
  compare(s,0,"second character")
  s.uniform(1,"subjectB",[0,0,0,0])
  s.uniform(1,"subjectA",[0,0,0,0])
  m.retain_segment(0,0)
  part(m,~0.5,12)
  m.upload(0,false,65536)
  cut = compare(s,0,"transparent patch")
  raise "Rejected nothing" if cut == all
  s.cell_culling = false
  compare(s,0,"whole cutout")
  p.coverage("opaque")
  raise "Opaque override" if compare(s,1,"forced") != all
  p.coverage("mask",~0.05)
  compare(s,0,"threshold")
  p.coverage("auto")
  m.retain_segment(0,0)
  part(m,~0.5,255)
  m.upload(0,false,65536)
  raise "Restore" if compare(s,1,"repaired") != all
  s.fragment(1,"tests/temporal.fs")
  compare(s,0,"replacement")
  s.fragment(1,"assets/shaders/land.fs")
  raise "Stock reload" if compare(s,1,"reload") != all
  s.close
  << "PASS camera coverage, mask, visible cells, mirror, crew fade, patched alpha and material replacement"
ensure
  ccall("w_tu_close")
