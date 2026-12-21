# Small deterministic coverage checks independent of the demo assets.
use ../lib/tureal
GC.enable

-> frame(rt,lens)
  pixels = u8[320*240*4]
  ccall("w_tu_begin",0x000000ff)
  rt.render(lens)
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

-> red(p,x)
  i = (120*320+x)*4
  p[i]-p[i+2]

-> same(a,b) (u8[] u8[]) bool
  i = 0 ## i64
  while i < a.size
    return false if a[i] != b[i]
    i += 1
  true

-> run(scene)
  rt = scene.hardware
  if !rt.available?()
    << "SKIP hardware requires an Apple9 GPU with ray tracing"
    return
  lens = Tureal:Lens.new(0,0,3,0,0,0,50)
  scene.sun = [~0.45,~0.55,~0.8]
  plane = scene.model(1,"tests/pane.gltf")
  plane.replace_material = true
  plane.coverage("opaque")
  colors = u8[8]
  colors[0] = 255
  colors[3] = 255
  colors[6] = 255
  colors[7] = 255
  scene.pixels(3,2,1,colors,0,false)
  plane.texture = 3
  a = frame(rt,lens)
  raise "Indexed mesh" if rt.stats[2] != 2 || rt.stats[3] != 1 || rt.stats[5] != 1
  raise "Opaque reference" if rt.stats[18] != 1 || rt.stats[19] != 1
  raise "Missing shadow queue" if rt.stats[20] != 320*240
  rt.shadow_limit = 0
  raise "Inline shadow change" if !same(a,frame(rt,lens)) || rt.stats[12] == 2 || rt.stats[20] != 0
  rt.shadow_limit = 2097152
  raise "Stale inline frame" if !same(a,frame(rt,lens)) || rt.stats[12] == 2 || rt.stats[20] == 0
  rt.samples = 4
  frame(rt,lens)
  raise "Four-sample shader" if rt.stats[18] != 0 || rt.stats[19] != 4 || rt.stats[20] != 0
  rt.samples = 1
  plane.coverage("blend",~0.5,true)
  frame(rt,lens)
  raise "Blended shadow shader" if rt.stats[18] != 0 || rt.stats[20] != 0
  plane.casts = false
  plane.glass(1,1,1,~1.5,~0.15)
  frame(rt,lens)
  raise "Thin sheet shader" if rt.stats[18] != 0 || rt.stats[20] != 0
  plane.clear_glass
  plane.casts = true
  plane.coverage("opaque")
  raise "Opaque after glass" if !same(a,frame(rt,lens)) || rt.stats[18] != 1
  << "PASS reference specialization, four samples, blended casters and thin sheet fallback"
  raise "UVs" if red(a,118) < 80 || red(a,202) > -80
  # Offset UVs by one texel on the indexed pane, then refit the
  # original vertex data. The intersection shader must see both edits.
  plane.metal_deform("tests/warp.metal",[0,0,0,-~0.5])
  shifted = frame(rt,lens)
  raise "Shader UVs" if red(shifted,118) > -80 || red(shifted,202) < 80
  plane.metal_controls([0,0,0,0])
  raise "Restore shader UVs" if !same(a,frame(rt,lens)) || rt.stats[9] != 1
  plane.metal_deform(nil)
  raise "Restore indexed geometry" if !same(a,frame(rt,lens))
  << "PASS indexed deformation, UV edits and refit"
  rt.textured = false
  flat = frame(rt,lens)
  raise "Albedo" if same(a,flat) || rt.stats[3] != 0 || rt.stats[4] != 0
  rt.textured = true
  plane.x = ~0.35
  b = frame(rt,lens)
  raise "Refit" if same(a,b) || rt.stats[4] != 1 || rt.stats[3] != 0
  plane.x = 0
  raise "Restoration" if !same(a,frame(rt,lens))
  colors[0] = 0
  colors[2] = 255
  scene.update_pixels(3,0,0,2,1,colors)
  updated = frame(rt,lens)
  raise "Stale texture" if red(updated,118) > -80 || rt.stats[3] != 0
  colors[3] = 0
  scene.update_pixels(3,0,0,2,1,colors)
  plane.coverage("mask",~0.5)
  hole = frame(rt,lens)
  raise "Cutout specialization" if rt.stats[18] != 0
  raise "Alpha test" if red(hole,118) < -70 || red(hole,202) > -80
  << "PASS indexed glTF, interpolated UVs, alpha, texture replacement, TLAS reuse and refit"
  # Unretained procedural mesh. Only its reflection in the black
  # mirror can see the textured card behind the camera.
  plane.place(0,0,4)
  plane.primary_visible = false
  plane.casts = false
  plane.scale = ~2.34
  plane.coverage("opaque")
  plane.ray_material(0,~2.0)
  mesh = scene.mesh
  mesh.quad([-2,-2,0],[2,-2,0],[2,2,0],[-2,2,0],0x010101ff)
  mesh.upload(1,false)
  mirror = scene.batch(1)
  mirror.instance(0,0,0)
  mirror.instance(12,0,0)
  mirror.ray_material(1,0)
  reflected = frame(rt,lens)
  raise "Instance sharing" if rt.stats[0] != 2 || rt.stats[1] != 3 || rt.stats[2] != 6
  raise "Reflected color" if red(reflected,160) > -80
  plane.visible = false
  sky = frame(rt,lens)
  raise "Off-camera reflection" if same(reflected,sky) || rt.stats[1] != 2
  plane.visible = true
  rt.pipeline = true
  raise "Priming" if !same(frame(rt,lens),reflected)
  plane.visible = false
  raise "Frame ownership" if !same(frame(rt,lens),reflected)
  raise "Previous frame" if !same(frame(rt,lens),sky)
  rt.pipeline = false
  plane.visible = true
  raise "Drain" if !same(frame(rt,lens),reflected)
  # An adaptive scale change must neither discard a queued pose nor
  # return the new pose twice. Use different content at both sizes.
  rt.percent = 60
  plane.visible = false
  small = frame(rt,lens)
  raise "Unscaled reference" if same(small,sky)
  rt.percent = 100
  rt.pipeline = true
  plane.visible = true
  raise "Prime for scale" if !same(frame(rt,lens),reflected)
  plane.visible = false
  rt.percent = 60
  raise "Lost full-size pose" if !same(frame(rt,lens),reflected)
  plane.visible = true
  rt.percent = 100
  raise "Lost scaled pose" if !same(frame(rt,lens),small)
  plane.visible = false
  raise "Repeated scaled pose" if !same(frame(rt,lens),reflected)
  rt.pipeline = false
  plane.visible = true
  raise "Stale paused pose" if !same(frame(rt,lens),reflected)
  << "PASS ordered poses across live scale changes and synchronous pause"
  rt.interactive = true
  quick = frame(rt,lens)
  raise "Wrong live surface" if rt.stats[15] != 320 || rt.stats[16] != 240 || rt.stats[17] != 1 || rt.stats[12] != 1
  raise "Lost reflected card" if red(quick,160) > -80
  raise "Live cache" if !same(quick,frame(rt,lens)) || rt.stats[12] != 2
  rt.interactive = false
  raise "Stale live shading" if !same(reflected,frame(rt,lens)) || rt.stats[12] != 1 || rt.stats[17] != 0
  rt.pipeline = true
  frame(rt,lens)
  rt.interactive = true
  raise "Queued quality" if !same(reflected,frame(rt,lens)) || rt.stats[17] != 0 || rt.stats[18] != 1
  raise "Live quality" if !same(quick,frame(rt,lens)) || rt.stats[17] != 1 || rt.stats[18] != 0
  rt.pipeline = false
  rt.interactive = false
  raise "Quality drain" if !same(reflected,frame(rt,lens))
  << "PASS live reflection, preset invalidation, frame dimensions and queued shading"
  mesh.block(0,-1,0,2,2,1,0xff1010ff)
  mesh.upload(1,false)
  mirror.ray_material(0,1)
  fresh = frame(rt,lens)
  raise "Replacement" if red(fresh,160) < 80 || rt.stats[3] != 1 || rt.stats[2] != 26
  mirror.visible = false
  plane.visible = false
  empty = frame(rt,lens)
  raise "Empty scene" if rt.stats[1] != 0 || same(empty,fresh)
  << "PASS reflection-only geometry, shared instances, ordered completion and mesh replacement"
  rig = Tureal:Rig.new
  rig.joint(-1,0,0,0)
  rig.bind
  mesh.weights(0,1)
  mesh.quad([-1,-1,0],[1,-1,0],[1,1,0],[-1,1,0],0xffffffff)
  mesh.upload(2,false)
  cloth = scene.add(2)
  pose = Tureal:Pose.new(rig).update
  cloth.skin(pose)
  rest = frame(rt,lens)
  pose.local[0][0] = [5,0,0]
  pose.update
  raised = frame(rt,lens)
  raise "Posed mesh" if same(rest,raised) || !same(raised,empty)
  pose.local[0][0] = [0,0,0]
  pose.update
  lamp = Tureal:Light.new(4,[50,0,0]).place(0,0,1)
  scene.lights.push(lamp)
  lit = frame(rt,lens)
  raise "Lamp" if same(lit,rest)
  scene.lights.clear
  scene.stationary([lamp])
  raise "Stationary" if !same(lit,frame(rt,lens))
  mesh.quad([-1,-1,~0.5],[1,-1,~0.5],[1,1,~0.5],[-1,1,~0.5],0xffffffff)
  mesh.upload(3)
  blocker = scene.add(3)
  blocker.primary_visible = false
  shadow = frame(rt,lens)
  blocker.casts = false
  raise "Shadow visibility" if same(lit,shadow) || !same(lit,frame(rt,lens))
  << "PASS empty scene, skin deformation, point and stationary lighting, shadow masks"

raise "Window" if !ccall("w_tu_open","Hardware tests",320,240,true)
begin
  scene = Tureal:Scene.new(320,240,"assets/shaders")
  begin
    run(scene)
  ensure
    scene.close
ensure
  ccall("w_tu_close")
