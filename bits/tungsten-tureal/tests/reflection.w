use ../lib/tureal
GC.enable

-> frame(scene,expected)
  pixels = u8[600*200*4]
  ccall("w_tu_begin",0x000000ff)
  scene.depth(0,0,~10.0,true,false)
  scene.view(~0.0,Tureal:Lens.new(0,0,1,0,0,0,60))
  raise "Incomplete readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  raise "Unexpected cube work" if scene.reflection.faces != expected
  pixels

-> verify_walls(pixels)
  6.times ->(face)
    ray = [~0.75,-~0.5,~0.25]
    ray[face / 2] = face%2 == 0 ? ~2.0 : -~2.0
    length = Math.sqrt(ray[0]*ray[0]+ray[1]*ray[1]+ray[2]*ray[2])
    [50,150].each ->(y)
      3.times ->(k)
        want = ((1+ray[k] / length)*~127.5).round
        got = pixels[(y*600+100*face+50)*4+k]
        raise "Cube [face] y=[y] channel [k] expected [want], got [got]" if (got-want).abs > 3

-> chamber
  s = Tureal:Scene.new(600,200,"assets/shaders")
  s.shadow_quality(512)
  s.fragment(3,"tests/reflection.fs")
  s.mesh.block(0,-2,0,4,4,4,0xffffffff)
  s.mesh.upload(0)
  room = s.add(0)
  room.shader = 3
  room.coverage("opaque",~0.5,true)
  s

raise "window" if !ccall("w_tu_open","HDR cube",600,200,true)
begin
  a = chamber()
  b = chamber()
  p = a.reflection
  box = [-2,-2,-2,2,2,2]
  p.room([0,0,0],box,64)
  verify_walls(frame(a,6))
  p.cached = true
  verify_walls(frame(a,0))
  p.enabled = false
  frame(a,0)
  p.enabled = true
  verify_walls(frame(a,0))
  a.channel_view = 2
  frame(a,0)
  a.channel_view = 0
  a.invalidate_bounds([0,0,0,1,1,1])
  verify_walls(frame(a,6))
  a.nodes[0].probe_visible = false
  a.invalidate_geometry
  excluded = frame(a,6)
  raise "Hidden node still in cube" if excluded[(50*600+50)*4] > 1
  a.nodes[0].probe_visible = true
  p.room([0,0,0],box,128)
  verify_walls(frame(a,6))
  b.reflection.room([0,0,0],box,32)
  verify_walls(frame(b,6))
  b.close
  verify_walls(frame(a,0))
  a.close
  << "PASS six HDR faces, off-axis orientation, parallax, resize, exclusion, cache and scene lifetime"
ensure
  ccall("w_tu_close")
