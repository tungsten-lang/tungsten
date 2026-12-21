# Test actual intersections. A slab approximation cannot see the
# opaque insert or send an internally reflected ray through a side.
use ../lib/tureal
GC.enable

-> capture(rt,lens)
  image = u8[320*240*4]
  ccall("w_tu_begin",0x000000ff)
  rt.render(lens)
  raise "Readback" if !ccall("w_tu_read_rgba",image)
  ccall("w_tu_end")
  image

-> box(scene,id,w,h,d,color)
  mesh = scene.mesh
  mesh.block(0,-h*~0.5,0,w,h,d,color)
  mesh.upload(id,false)
  node = scene.add(id)
  node.casts = false
  node

-> run(scene)
  rt = scene.hardware
  if !rt.available?()
    << "SKIP solid glass requires Metal"
    return
  scene.sun = [~0.2,~0.7,-~0.8]
  lens = Tureal:Lens.new(0,0,5,0,0,0,42)
  k = (120*320+160)*4
  wall = box(scene,0,20,20,~0.1,0xbfbfbfff).place(0,0,-3)
  wall.ray_material(0,~0.5)
  bare = capture(rt,lens)
  tank = box(scene,1,6,6,2,0xffffffff).solid_glass(~0.25,1,1,1)
  thick = capture(rt,lens)
  tank.scale = ~0.5
  thin = capture(rt,lens)
  << "Center red through zero, one and two units [bare[k]], [thin[k]], [thick[k]]"
  raise "Optical distance" if thin[k] <= thick[k]+20 || bare[k] <= thin[k]+20
  raise "Clear channel" if (bare[k+1]-thick[k+1]).abs > 2
  tank.scale = 1
  bubble = box(scene,2,1,1,1,0xffffffff).solid_glass(1,1,1,1)
  nested = capture(rt,lens)
  raise "Nested media" if (nested[k]-thin[k]).abs > 2
  bubble.visible = false
  inset = box(scene,3,1,1,~0.1,0x00ff00ff)
  inset.ray_material(0,~1.0)
  inside = capture(rt,lens)
  raise "Skipped embedded object" if inside[k+1] < inside[k]+90
  inset.visible = false
  << "PASS path absorption, scale, nested cavity and an opaque object inside glass"

  # A ray tilted 56 degrees to the rear normal exceeds the critical
  # angle there. It reaches the right wall at 34 degrees and exits.
  tank.solid_glass(1,1,1,~1.5)
  lens.look(0,0,0,~1.5,0,-1,42)
  target = box(scene,4,~0.12,4,6,0xff0808ff).place(4,0,~2.25)
  target.ray_material(0,~1.0)
  reflected = capture(rt,lens)
  rt.refraction = false
  straight = capture(rt,lens)
  rt.refraction = true
  << "Internal reflection red [reflected[k]], blue [reflected[k+2]]"
  raise "Total internal reflection" if reflected[k] < reflected[k+2]+100 || straight[k] > straight[k+2]+30
  target.visible = false
  lens.look(0,0,5,0,0,0,42)
  edge = box(scene,5,4,4,~0.1,0xff0808ff).place(3,0,-2)
  edge.ray_material(0,~1.0)
  bent = capture(rt,lens)
  rt.refraction = false
  direct = capture(rt,lens)
  rt.refraction = true
  shifted = 0
  150.times ->(i)
    p = k+4*i
    shifted += 1 if direct[p] > direct[p+2]+100 && bent[p] < bent[p+2]+50
  raise "No exit displacement" if shifted < 2
  << "PASS internal reflection, start inside, straight bypass and [shifted] pixels of displacement"

  # The light can see the tank but the camera cannot. An opaque stop
  # fully inside the tank must cut the projector before its exit.
  edge.visible = false
  tank.primary_visible = false
  tank.solid_glass(1,~0.4,~0.2,~1.52)
  lamp = Tureal:Light.new(12,[~62.0,~62.0,~62.0],~12.0,~18.0).place(0,0,4).aim(0,0,-1)
  scene.caustics(lamp,[tank],~6.95,192,3,~0.15)
  focused = capture(rt,lens)
  inset.visible = true
  inset.primary_visible = false
  inset.casts = true
  blocked = capture(rt,lens)
  << "Projected red [focused[k]], stopped at [blocked[k]]"
  raise "Colored solid caustic" if focused[k] < blocked[k]+10 || focused[k] < focused[k+2]+10
  raise "Interior light leak" if blocked[k] != bare[k]
  << "PASS colored projector absorption and interior shadow"

  # An opaque white wall behind an invisible two-unit tank. A mask
  # that accepts every wall texel forces the general shadow path for
  # the same geometry. Reversing entry and exit gives a different dye.
  inset.visible = false
  rt.caustics = false
  scene.sun = [~0.0,~0.0,~1.0]
  tank.casts = true
  tank.solid_glass(~0.4,~0.8,1,~1.5)
  wall.ray_material(0,~0.0)
  wall.coverage("opaque")
  dyed = capture(rt,lens)
  raise "Expected specialized shadows" if rt.stats[18] != 1 || dyed[k]+12 >= dyed[k+2]
  wall.coverage("mask",~0.5)
  general = capture(rt,lens)
  raise "Expected general shadows" if rt.stats[18] != 0
  3.times ->(channel)
    raise "Reversed shadow interval" if dyed[k+channel] != general[k+channel]
  << "PASS matching colored shadow through both solid boundaries"

raise "Window" if !ccall("w_tu_open","Solid glass",320,240,true)
begin
  scene = Tureal:Scene.new(320,240,"assets/shaders")
  begin
    run(scene)
  ensure
    scene.close
ensure
  ccall("w_tu_close")
