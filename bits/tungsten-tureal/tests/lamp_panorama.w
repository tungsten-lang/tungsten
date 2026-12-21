# Aim a single blocker at every cube axis. Lamp two starts part way
# through a row, so the test also crosses the atlas row boundary.
use ../lib/tureal
GC.enable

-> preview(s,atlas,index)
  pixels = ByteArray.new(640*320*4)
  ccall("w_tu_begin",0x000000ff)
  begin
    atlas.render(s,true,~0.0)
    before = atlas.snapshot
    raise "Unavailable panorama" if !s.lamp_panorama(index,0,0,640,320)
    raise "Readback" if !ccall("w_tu_read_rgba",pixels)
    raise "Changed shadow atlas" if atlas.snapshot != before
  ensure
    ccall("w_tu_end")
  pixels

raise "Window" if !ccall("w_tu_open","Lamp panorama",640,320,true)
begin
  s = Tureal:Scene.new(640,320,"assets/shaders")
  lamps = [Tureal:Light.new(8,[1,1,1]).place(50,0,0),Tureal:Light.new(8,[1,1,1])]
  s.stationary(lamps)
  s.mesh.block(0,-~0.4,0,~0.8,~0.8,~0.8,0xffffffff)
  s.mesh.upload(0)
  node = s.add(0)
  atlas = s.local_shadows
  atlas.resolution(128)
  atlas.range_culling = true
  # Sample just off the HUD graticule, in N, E, S, W, up, down order.
  samples = [[85,165],[245,165],[405,165],[565,165],[85,5],[85,315]]
  points = [[0,0,-2],[2,0,0],[0,0,2],[-2,0,0],[0,2,0],[0,-2,0]]
  points.each_with_index ->(p,i)
    node.place(p[0],p[1],p[2])
    pixels = preview(s,atlas,1)
    samples.each_with_index ->(q,j)
      red = pixels[4*(q[0]+640*q[1])]
      raise "Face [i] sample [j] red [red]" if i == j ? red < 150 : red > 12
  other = preview(s,atlas,0)
  raise "Wrong lamp" if other[4*(85+640*315)] > 12
  atlas.resolution(0)
  atlas.render(s,true,~0.0)
  raise "Stale depth" if s.lamp_panorama(1,0,0,640,320)
  s.close
  << "PASS panorama six directions, row crossing, lamp selection, atlas preservation and release"
ensure
  ccall("w_tu_close")
