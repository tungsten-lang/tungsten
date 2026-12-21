use ../game/scenery
use ../lib/tureal

-> photo(s,name)
  file = "build/detail-" + name + ".png"
  ccall("w_tu_begin",0x112534ff)
  s.render(0,0,0,~24.0)
  ok = ccall("w_tu_capture",file)
  ccall("w_tu_end")
  raise "image" if !ok
  File.binread(file)

-> verify(node,x,y,index)
  ray = Tureal:Sightline.new(x,~0.024,0,0)
  h = node.pick(ray,6,0)
  raise "no hit [x]" if h == nil
  raise "hit [h[0]] at [h[1]] expected [index] at [y]" if h[0] != index || (h[1]-y).abs > ~0.0001

raise "window" if !ccall("w_tu_open","Detail",900,600,true)
begin
  s = Tureal:Scene.new(900,600,"assets/shaders")
  s.camera.reset(0,0,~10.0)
  s.mesh.block(0,-~0.1,0,18,~0.1,18,0xb1ae9bff)
  s.mesh.upload(0)
  s.add(0)
  s.mesh.block(0,0,0,~1.0,~1.0,~1.0,0xbc7442ff)
  s.mesh.upload(1,true)
  s.mesh.taper(0,0,0,~0.4,~0.3,~0.5,6,0x74ceacff)
  s.mesh.upload(2,true)
  s.mesh.block(0,0,0,~0.9,~0.25,~0.9,0x70ace6ff)
  s.mesh.upload(3,true)
  group = s.batch(1).lod(2,50).lod(3,25)
  scales = [~1.0,~0.32,~0.6,~1.0]
  scales.each_with_index ->(v,i) group.instance(i*2-3,0,0,v)
  verify(group,-1,~0.08,1)
  verify(group,1,~0.3,2)
  verify(group,3,~1.0,3)
  s.instancing = false
  image = photo(s,"auto")
  raise "placement counts" if s.placements(0) != 2 || s.placements(1) != 1 || s.placements(2) != 1
  raise "passes [s.submitted] [s.casters]" if s.submitted != 66 || s.casters != s.submitted
  group.visible = false
  [1,3,2,1].each_with_index ->(id,i)
    node = s.add(id)
    node.scale = scales[i]
    node.place(i*2-3,0,0)
  raise "wrong color or shadow" if photo(s,"reference") != image
  4.times -> s.nodes.pop
  group.visible = true
  s.lod_enabled = false
  verify(group,-1,~0.32,1)
  raise "override" if photo(s,"full") == image || s.placements(0) != 4
  s.lod_enabled = true
  s.instancing = true
  s.camera.zoom(~0.4)
  verify(group,1,~0.6,2)
  group.clear_instances
  group.instance(0,0,0,~0.25)
  group.pivot(0,0,0,0,1,0,~0.47)
  verify(group,0,~0.125,0)
  photo(s,"zoom")
  raise "stale instance" if s.placements(0) != 0 || s.placements(1) != 1
  << "PASS three levels in one group, shadow and color reference, zoom, exact hits and pivot"
  s.remove_group(group.group)
  s.load_model(0,"assets/models/cutter.obj")
  s.load_model(1,"assets/models/cutter.obj")
  boats = s.batch(0,true).lod(1,160)
  boats.instance(0,0,0)
  photo(s,"boats")
  raise "static imported detail" if s.placements(1) != 1
  s.release_model(1)
  photo(s,"restored")
  raise "release" if boats.detail != nil || s.calls < 2
  << "PASS imported detail retirement resolves to original model"
  s.close
ensure
  ccall("w_tu_close")
