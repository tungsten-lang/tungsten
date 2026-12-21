use ../lib/tureal
GC.enable

-> row(s)
  ccall("w_tu_begin",0x000000ff)
  s.render(~0.0,0,0,~12.0)
  pixels = u8[640*480*4]
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  values = []
  640.times ->(x) values.push(pixels[(640*240+x)*4])
  values

-> width(line)
  line.select(->(v) v > 12 && v < 243).size

raise "Device" if !ccall("w_tu_open","Soft lamps",640,480,true)
begin
  s = Tureal:Scene.new(640,480,"assets/shaders")
  s.camera.reset(0,0,~4.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~0.0001)
  s.fragment(3,"tests/lamp_probe.fs")
  s.mesh.quad([-3,-3,0],[3,-3,0],[3,3,0],[-3,3,0],0xffffffff)
  s.mesh.upload(0)
  plane = s.add(0,3)
  plane.casts = false
  atlas = s.local_shadows
  atlas.resolution(256)
  atlas.cached = true
  light = Tureal:Light.new(8,[1,1,1]).place(0,0,-5)
  s.stationary([light])
  # A half plane behind the visible quad. Probe its shadow on a virtual
  # receiver two units from the lamp. Vary only the blocker distance.
  s.mesh.block(-1,-2,0,2,4,~0.01,0xffffffff)
  s.mesh.upload(1)
  edge = s.add(1).place(0,0,-6)
  hard = row(s)
  atlas.filter(~0.20)
  soft = row(s)
  raise "Rebaked" if atlas.faces != 0
  raise "Endpoints" if soft[240] != 0 || soft[400] != 255
  50.times ->(i)
    raise "Asymmetric [i]" if (soft[319-i]+soft[320+i]-255).abs > 4
    raise "Reversed [i]" if soft[320+i] > soft[321+i]+1
  atlas.filter(~0.20,320)
  split = row(s)
  640.times ->(x) raise "Split at [x]" if split[x] != (x < 320 ? hard[x] : soft[x])
  atlas.filter(0)
  raise "Default" if row(s) != hard
  atlas.filter(~0.10)
  small = row(s)
  s.stationary([light.source_size(2)])
  raise "Size edit" if row(s) != soft || atlas.faces != 0
  light.source_size(0)
  raise "Stationary snapshot" if row(s) != soft
  s.stationary([light])
  raise "Pinpoint" if row(s) != hard || atlas.faces != 0
  s.stationary([])
  s.lights.push(light)
  raise "Moving pinpoint" if row(s) != hard
  light.source_size(2)
  raise "Moving size" if row(s) != soft || atlas.faces != 0
  s.lights.clear
  s.stationary([light.source_size(1)])
  raise "Restore" if row(s) != small
  s.stationary([light,light,light,light,light])
  s.lights.push(Tureal:Light.new(8,[1,1,1]).place(0,0,-5).source_size(0))
  s.source_size(4,2)
  s.uniform(3,"probeIndex",[4],true)
  raise "Second register" if row(s) != soft
  s.uniform(3,"probeIndex",[5],true)
  raise "Moving after fixed" if row(s) != hard
  s.uniform(3,"probeIndex",[0],true)
  raise "Changed another source" if row(s) != small
  s.lights.clear
  s.stationary([light])
  << "PASS source size, snapshot isolation, moving light changes and map reuse"
  edge.z = -~6.9
  atlas.invalidate
  atlas.filter(~0.20)
  near = row(s)
  << "Edge pixels, fixed [width(hard)] contact [width(near)] small [width(small)] wide [width(soft)]"
  raise "No penumbra" if width(soft) < 24 || width(near)*4 >= width(soft) || (width(small)*2-width(soft)).abs > 5
  edge.visible = false
  # A thin strip fits between the outer blocker taps. A broad source
  # should be mostly visible behind it, even on the center line.
  s.mesh.block(0,-2,0,~0.024,4,~0.01,0xffffffff)
  s.mesh.upload(3)
  strip = s.add(3).place(0,0,-6)
  atlas.invalidate
  atlas.filter(0)
  sharp = row(s)
  atlas.filter(~0.35)
  broad = row(s)
  << "Thin blocker center, fixed [sharp[320]] wide [broad[320]]"
  raise "Thin occluder" if sharp[320] > 12 || broad[320] < 165
  strip.visible = false
  atlas.filter(~0.20)
  s.mesh.block(0,-~0.35,0,~0.7,~0.7,~0.7,0xffffffff)
  s.mesh.upload(2)
  block = s.add(2)
  [[2,2,2],[-2,-2,-2],[2,0,-2],[-2,2,0],[0,-2,-2]].each ->(r)
    s.uniform(3,"ray",r)
    block.place(r[0]*~0.5,r[1]*~0.5,r[2]*~0.5-5)
    atlas.invalidate
    raise "Blocked seam [r]" if row(s)[320] != 0
    block.place(r[0]*~1.2,r[1]*~1.2,r[2]*~1.2-5)
    atlas.invalidate
    raise "Free seam [r]" if row(s)[320] != 255
  s.close
  << "PASS lamp disk symmetry, contact hardening, source size, split, seams and corners"
ensure
  ccall("w_tu_close")
