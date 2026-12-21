use ../lib/tureal
GC.enable

-> frame(rt,lens,t = ~0.0)
  pixels = u8[320*240*4]
  ccall("w_tu_begin",0x000000ff)
  rt.render(lens,t)
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

-> energy(pixels) (u8[]) i64
  sum = 0 ## i64
  i = 0 ## i64
  while i < pixels.size
    sum += pixels[i]+pixels[i+1]+pixels[i+2]
    i += 4
  sum

-> delta(a,b) (u8[] u8[]) i64
  sum = 0 ## i64
  i = 0 ## i64
  while i < a.size
    sum += (a[i]-b[i]).abs
    i += 1
  sum

-> pane(scene,slot,r,z,color)
  mesh = scene.mesh
  mesh.quad([-r,-r,0],[r,-r,0],[r,r,0],[-r,r,0],color)
  mesh.upload(slot,false)
  scene.add(slot).place(0,0,z)

-> run(scene)
  rt = scene.hardware
  if !rt.available?()
    << "SKIP Metal transport"
    return
  lens = Tureal:Lens.new(0,0,4,0,0,0,42)
  scene.sun = [~0.7,~0.9,-~0.2]
  receiver = pane(scene,0,5,-2,0x858585ff)
  glass = pane(scene,1,~1.2,0,0xffffff24)
  glass.coverage("blend")
  glass.primary_visible = false
  glass.glass(~1.0,~0.1,~0.05,~1.55,~0.24)
  glass.metal_deform("tests/warp.metal",[0,~0.55,0,0])
  lamp = Tureal:Light.new(9,[34,~3.0,1],~16.0,~24.0).place(0,0,3).aim(0,0,-1)
  scene.caustics(lamp,[glass],5,128,1,~0.2)
  rt.caustics = false
  base = frame(rt,lens)
  rt.caustics = true
  focus = frame(rt,lens)
  k = 4*(120*320+160)
  << "Center red [base[k]] to [focus[k]], flux [energy(focus)-energy(base)]"
  raise "No concentrated light" if focus[k] <= base[k]+30 || focus[k] < focus[k+4*90]+20
  raise "Expected 128 square" if rt.stats[11] != 16384
  raise "Static hook dispatched" if rt.stats[8] != 0 || rt.stats[4] != 0
  lens.look(1,0,4,0,0,0,42)
  raise "Retained photons" if delta(frame(rt,lens),focus) == 0 || rt.stats[12] != 1
  lens.look(0,0,4,0,0,0,42)
  raise "Stale photon image" if delta(frame(rt,lens),focus) != 0 || rt.stats[12] != 1
  scene.caustics(lamp,[glass],5,128,0,~0.2)
  raise "Zero gain" if delta(frame(rt,lens),base) != 0 || rt.stats[12] != 0
  scene.caustics(lamp,[glass],5,128,1,~0.2)
  second = Tureal:Light.new(9,[1,5,36],~16.0,~24.0).place(0,0,3).aim(0,0,-1)
  scene.add_caustic(second,[glass],5,96,1,~0.2)
  both = frame(rt,lens)
  raise "Second light" if both[k+2] < focus[k+2]+20 || rt.stats[11] != 25600
  scene.caustics(lamp,[glass],5,128,1,~0.2)
  raise "Projector reset" if delta(frame(rt,lens),focus) != 0
  glass.glass(1,1,1,1,~0.24)
  raise "Unit IOR" if delta(frame(rt,lens),base) != 0
  glass.glass(~1.0,~0.1,~0.05,~1.55,~0.24)
  wall = pane(scene,2,2,~1.5,0xffffffff)
  wall.primary_visible = false
  wall.metal_deform("tests/warp.metal",[0,0,5,0])
  blocked = frame(rt,lens)
  raise "Blocked caustic" if delta(blocked,base) != 0
  open_frame = frame(rt,lens,1)
  raise "Time hook" if delta(open_frame,focus) != 0 || rt.stats[9] != 2 || rt.stats[4] != 1
  wall.metal_controls([0,0,0,0])
  raise "Control invalidation" if delta(frame(rt,lens,1),base) != 0 || rt.stats[9] != 1
  wall.visible = false
  receiver.z = -~2.8
  stray = frame(rt,lens)
  rt.caustics = false
  raise "Depth leak" if delta(stray,frame(rt,lens)) != 0
  << "PASS refractive concentration, two projectors, occlusion, unit IOR, receiver depth and refits"

  receiver.z = -2
  glass.visible = false
  scene.caustics(nil)
  lamp.place(0,0,~2.5)
  scene.lights.push(lamp)
  rt.medium([-2,-2,-~1.8],[2,2,~2.8],~0.44,~0.88,1,24)
  direct = frame(rt,lens)
  rt.medium([-2,-2,-~1.8],[2,2,~2.8],~0.44,~0.88,4,24)
  multi = frame(rt,lens)
  << "Order 1 [energy(direct)], order 4 [energy(multi)]"
  raise "Multiple scattering" if energy(multi) <= energy(direct)+1000 || rt.stats[10] != 13824
  raise "Retained frame" if delta(frame(rt,lens),multi) != 0 || rt.stats[12] != 2
  lens.look(1,0,4,0,0,0,42)
  raise "Retained field" if delta(frame(rt,lens),multi) == 0 || rt.stats[12] != 1
  lens.look(0,0,4,0,0,0,42)
  raise "Wrong Jacobi buffer" if delta(frame(rt,lens),multi) != 0 || rt.stats[12] != 1
  lamp.place(1,0,~2.5)
  raise "Stale lighting" if delta(frame(rt,lens),multi) == 0 || rt.stats[12] != 0
  lamp.place(0,0,~2.5)
  << "PASS held image, camera-only reuse and light invalidation"
  wall.visible = true
  fog_shadow = frame(rt,lens)
  raise "Volume shadow" if energy(fog_shadow) >= energy(multi)
  # Clear the swept sun path too. A wall just outside the box can
  # still shade cells inside it.
  wall.metal_controls([20,0,0,0])
  cleared = frame(rt,lens)
  << "Cleared shadow delta [delta(cleared,multi)]"
  raise "Moving volume shadow" if delta(cleared,multi) != 0
  rt.medium([6,4,2],[7,5,3],~0.44,~0.88,4,24)
  remote = frame(rt,lens)
  rt.transport = false
  raise "Ray-box clipping" if delta(remote,frame(rt,lens)) != 0 || rt.stats[10] != 0
  rt.transport = true
  rt.medium([-2,-2,-~1.8],[2,2,~2.8],~0.44,~0.88,4,24)
  raise "Volume restore" if delta(frame(rt,lens),multi) != 0
  << "PASS higher orders, volume shadow, bounds, disable and restoration"

  # Zero and uniform density are exact reference cases for the lattice.
  rt.medium([-2,-2,-~1.8],[2,2,~2.8],~0.5,~0.88,4,24)
  even = frame(rt,lens)
  rt.transport = false
  vacuum = frame(rt,lens)
  rt.transport = true
  samples = f32[8*8*8]
  rt.density(samples,8)
  raise "Vacuum" if delta(frame(rt,lens),vacuum) != 0 || rt.stats[14] != 512
  512.times ->(i) samples[i] = ~1.0
  rt.density(samples,8)
  raise "Uniform lattice" if delta(frame(rt,lens),even) != 0 || rt.stats[14] != 512
  512.times ->(i) samples[i] = i%8 < 4 ? ~3.25 : ~0.0
  rt.density(samples,8)
  left = frame(rt,lens)
  rt.drift(~0.5,0,0)
  right = frame(rt,lens)
  raise "Density advected" if delta(left,right) < 100000 || rt.stats[14] != 0 || rt.stats[12] != 0
  rt.drift(-1,0,0)
  raise "Wrapped density" if delta(frame(rt,lens),left) != 0
  rt.heterogeneous = false
  raise "Density bypass" if delta(frame(rt,lens),even) != 0
  rt.heterogeneous = true
  rt.density(nil)
  raise "Density removal" if delta(frame(rt,lens),even) != 0
  << "PASS vacuum, uniform equivalence, density replacement, advection and removal"

  rt.transport = false
  other = scene.add(2).place(0,0,1)
  other.metal_deform("tests/warp.metal",[0,0,0,1])
  painted = frame(rt,lens)
  raise "Aliased shader instances" if painted[k] <= painted[k+2]+50 || rt.stats[0] != 3
  other.metal_deform(nil)
  raise "Disable deformation" if delta(painted,frame(rt,lens)) == 0
  << "PASS independent node controls and shader removal"

raise "Window" if !ccall("w_tu_open","Metal transport",320,240,true)
begin
  scene = Tureal:Scene.new(320,240,"assets/shaders")
  begin
    run(scene)
  ensure
    scene.close
ensure
  ccall("w_tu_close")
