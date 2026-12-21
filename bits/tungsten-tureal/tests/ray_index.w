use ../lib/tureal
GC.enable

-> frame(scene)
  pixels = u8[320*200*4]
  ccall("w_tu_begin",0x000000ff)
  scene.depth(0,0,~10.0,true,false)
  scene.view(~0.0,Tureal:Lens.new(0,0,5,0,0,0,42))
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  k = (100*320+160)*4
  [pixels[k],pixels[k+1],pixels[k+2]]

raise "Window" if !ccall("w_tu_open","Ray queries",320,200,true)
begin
  scene = Tureal:Scene.new(320,200,"assets/shaders")
  scene.shadow_quality(512)
  scene.fragment(3,"tests/ray_index.fs")
  m = scene.mesh
  m.quad([-5,-5,2],[5,-5,2],[5,5,2],[-5,5,2],0xffffffff)
  m.upload(0)
  display = scene.add(0,3)
  display.coverage("opaque",~0.5,true)
  m.quad([-1,-1,0],[1,-1,0],[1,1,0],[-1,1,0],0xffffffff)
  m.upload(1,true)
  node = scene.batch(1)
  node.instance(0,0,-1)
  node.instance(0,0,1)
  64.times ->(i) node.instance(i*3+4,0,0)
  rays = scene.rays
  rays.add(node,[1,0,0],0,~0.8)
  eye = [0,0,3]
  aim = [0,0,-2]
  hit = rays.cast(eye,aim)
  raise "Nearest hit" if hit == nil || hit.node != node || hit.instance != 1 || hit.distance != 2 || hit.normal[2] != 1
  raise "Barycentrics" if (hit.barycentric.sum-1).abs > ~0.0001
  raise "Segment bounds" if rays.occluded?(eye,aim,~1.95) || !rays.occluded?(eye,aim,~2.1)
  raise "Minimum" if rays.cast(eye,aim,10,~2.1).instance != 0
  raise "Parallel" if rays.cast(eye,[1,0,0]) != nil
  raise "Unseen" if rays.cast([154,0,5],aim).instance != 52
  a = frame(scene)
  << "Near [a]"
  raise "GPU distance and shadow" if (a[0]-204).abs > 1 || (a[1]-102).abs > 1 || a[2] != 255
  raise "Static cache" if rays.triangles != 132 || rays.builds != 1 || rays.refits != 0
  node.replace_instance(1,-7,0,1)
  b = frame(scene)
  << "Far [b]"
  raise "GPU refit" if rays.refits != 1 || (b[1]-204).abs > 1 || b[2] != 0
  raise "CPU refit" if rays.cast(eye,aim).instance != 0
  rays.invalidate
  raise "Rebuild" if frame(scene) != b || rays.builds != 2
  node.visible = false
  raise "Hidden" if frame(scene) != [0,0,0] || rays.cast(eye,aim) != nil
  node.visible = true
  rays.clear
  raise "Removed" if rays.occluded?(eye,aim,10) || frame(scene) != [0,0,0]
  << "PASS CPU and GPU nearest hits, segment occlusion, retained instances, refit, rebuild and hide"
  # Primary rays start at z=3 toward a mirror at z=0. The only
  # emitter lies behind their origin, outside the primary draw list.
  mirror = scene.add(1)
  lamp = scene.model(0,"tests/pane.gltf")
  lamp.z = ~4.0
  lamp.primary_visible = false
  rays.add(mirror,[1,1,1],1)
  rays.add(lamp,[1,0,0],0,~0.64)
  bounced = frame(scene)
  << "Two-hit return [bounced]"
  raise "Indexed secondary hit" if (bounced[0]-163).abs > 1 || (bounced[1]-153).abs > 1 || bounced[2] != 0
  raise "Indexed CPU hit" if rays.cast(eye,[0,0,1]).node != lamp
  lamp.primary_visible = true
  raise "Hidden from all passes" if frame(scene) == bounced
  lamp.primary_visible = false
  lamp.x = ~2.1
  raise "Stale secondary ray" if frame(scene)[0] != 0
  lamp.x = ~0.0
  raise "Restored reflected lamp" if frame(scene) != bounced
  mirror.yaw = ~0.62
  raise "Bent ray" if frame(scene)[0] != 0
  rays.clear
  scene.remove_group(node.group)
  << "PASS indexed glTF, moving emitter behind ray origin, mirror rotation and second hit"
  scene.close
ensure
  ccall("w_tu_close")
