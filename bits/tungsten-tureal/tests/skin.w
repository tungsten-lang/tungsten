use ../lib/tureal

-> render(s,name)
  file = "build/skin-" + name + ".png"
  ccall("w_tu_begin",0x000000ff)
  s.render(~0.0,0,0,~16.0)
  raise "capture" if !ccall("w_tu_capture",file)
  ccall("w_tu_end")
  File.binread(file)

-> red(bytes)
  img = png_decode(bytes)
  img.rgba[4*(img.width*(img.height / 2)+img.width / 2)]

raise "context" if !ccall("w_tu_open","Skeletal checks",800,600,true)
begin
  s = Tureal:Scene.new(800,600,"assets/shaders")
  s.camera.reset(0,0,4)
  s.camera.tilt(~1.5706)
  s.camera.turn(-s.camera.yaw)
  s.channel_view = 1
  rig = Tureal:Rig.new
  rig.joint(-1,0,0,0)
  3.times -> rig.joint(0,0,0,0)
  rig.bind
  m = s.mesh
  m.weights(0,2,1,1,2,2,3,3)
  m.quad([4,0,-1],[4,0,1],[5,0,1],[5,0,-1],0xe04632ff)
  m.upload(0,true)
  node = s.batch(0)
  node.instance(0,0,0)
  node.instance(0,0,~1.8)
  pose = Tureal:Pose.new(rig).update
  node.skin(pose)
  s.rays.add(node)
  raise "Ray missed rest pose" if !s.rays.occluded?([~4.25,4,0],[0,-1,0],5)
  rest_box = node.bounds(0)
  raise "offscreen" if red(render(s,"rest")) != 0 || s.submitted != 0
  ray = s.camera.sightline(420,300)
  raise "rest pick" if node.pick(ray,4,-1) != nil
  pose.local[1][0] = [-4,2,0]
  pose.local[2][0] = [-7,2,0]
  pose.local[3][0] = [-6,0,0]
  pose.update
  box = node.bounds(0)
  raise "Stale posed bounds" if rest_box == box || box[0] > 0 || box[3] < ~0.5
  raise "Instance offset" if (node.bounds(1)[2]-box[2]-~1.8).abs > ~0.0001
  visible = render(s,"posed")
  raise "weighted color [red(visible)]" if red(visible) != 224 || s.calls != 1 || s.casters != 4
  hit = node.pick(ray,4,-1)
  raise "posed pick [hit]" if hit == nil || hit[0] != 0 || (hit[1]-~0.75).abs > ~0.0001
  traced = s.rays.cast([~0.16,4,0],[0,-1,0])
  raise "Posed triangle refit" if traced == nil || traced.instance != 0 || (traced.point[1]-hit[1]).abs > ~0.0001
  raise "Ghost rest pose" if s.rays.occluded?([~4.25,4,0],[0,-1,0],5) || s.rays.refits < 1
  s.rays.clear
  << "PASS skinned ray refit and rest pose removal"
  solo = s.add(0).skin(pose)
  solo.y = ~0.5
  hit = solo.pick(ray,4,-1)
  raise "single pick" if hit == nil || hit[0] != 0 || (hit[1]-~1.25).abs > ~0.0001
  solo.visible = false
  s.culling = false
  s.instancing = false
  raise "individual draws" if render(s,"reference") != visible
  # A white floor receives a displaced shadow from the deformed quad.
  # With the rest pose fully outside the camera, a stale shadow matrix
  # cannot darken the sample at x=1.125 on the ground.
  m.quad([-4,0,-4],[-4,0,4],[4,0,4],[4,0,-4],0xffffffff)
  m.upload(1)
  ground = s.add(1)
  ground.casts = false
  s.channel_view = 0
  s.sun = [-~1.5,~1.0,~0.0]
  shadow = png_decode(render(s,"shadow"))
  node.casts = false
  lit = png_decode(render(s,"unshadowed"))
  ix = 4*((shadow.height / 2)*shadow.width+(shadow.width*91 / 128))
  raise "shadow missed receiver" if lit.rgba[ix]-shadow.rgba[ix] < 20
  node.casts = true
  ground.visible = false
  s.channel_view = 1
  node.coverage("blend")
  node.opacity = ~0.5
  raise "alpha" if (red(render(s,"alpha"))-112).abs > 1 || s.transparent != 2 || s.casters != 0
  # More palettes than the initial allocation. Every queued primitive
  # must still use its original palette when the queue finally drains.
  9.times ->(i)
    next_pose = Tureal:Pose.new(rig)
    next_pose.local[1][0] = [i*2,0,0]
    s.add(0).skin(next_pose.update).coverage("blend")
  raise "palette reuse" if (red(render(s,"queue"))-112).abs > 1 || s.transparent != 11
  s.close
  << "PASS four-weight layout, animated bounds, exact picking, instancing, shadow submission and queued poses"
ensure
  ccall("w_tu_close")
