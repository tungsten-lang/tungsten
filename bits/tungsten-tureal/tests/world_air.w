use ../lib/tureal
GC.enable

# No radiance from the surface shader. The source sphere at x=-4.25
# is wholly outside the receiver's frustum at every depth it occupies.
-> frame(film,lens)
  pixels = u8[480*320*4]
  ccall("w_tu_begin",0x000000ff)
  film.render(~0.0,lens,0,0,~32.0)
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

-> delta(a,b) (u8[] u8[]) i64
  sum = 0 ## i64
  i = 0 ## i64
  while i < a.size
    sum += (a[i]-b[i]).abs
    i += 1
  sum

-> response(film,lens,lamp)
  lamp.color[0] = ~0.0
  dark = frame(film,lens)
  base = film.world_air.cell(36,16,32)[0]
  lamp.color[0] = ~180.0
  lit = frame(film,lens)
  [film.world_air.cell(36,16,32)[0]-base,delta(dark,lit)]

raise "Window" if !ccall("w_tu_open","World air",480,320,true)
begin
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  scene.shadow_quality(512)
  scene.night = ~1.0
  scene.fragment_source(3,"#version 330\nout vec4 finalColor;\nvoid main(){finalColor=vec4(0.,0.,0.,1.);}")
  scene.mesh.block(0,-10,-~3.5,32,20,~0.1,0xffffffff)
  scene.mesh.upload(0)
  scene.add(0,3)
  film = scene.film("assets/shaders")
  film.shafts = false
  film.shadows = false
  film.bloom = false
  film.mist(~0.12,10,~10.0,16)
  lens = Tureal:Lens.new(~2.25,~0.25,~5.25,~2.25,~0.25,0,40)
  lamp = Tureal:Light.new(~1.3,[~0.0,~0.0,~0.0]).place(-~4.25,~0.25,~0.25)
  scene.lights.push(lamp)
  film.volumetrics(8,~2.0)
  film.scattering(2)
  camera = frame(film,lens)
  lamp.color[0] = ~180.0
  raise "Emitter visible" if delta(camera,frame(film,lens)) != 0
  film.world_volume(-16,-8,-16,~0.5)
  world = film.world_air
  clear = response(film,lens,lamp)
  << "Off-camera lamp, red response [clear[0]], image change [clear[1]]"
  raise "Missing off-camera energy" if clear[0] <= 0 || clear[1] < 1000
  original = world.cell(36,16,32)
  angled = Tureal:Lens.new(-3,2,4,1,1,0,65)
  frame(film,angled)
  raise "Camera invalidated the field" if !world.reused
  world.cached = false
  frame(film,angled)
  raise "Camera changed field" if world.reused || world.cell(36,16,32) != original
  world.cached = true
  scene.mesh.block(0,-9,0,~0.012,18,34,0xffffffff)
  scene.mesh.upload(1,true)
  wall = scene.add(1,3)
  film.world_volume(-16,-8,-16,~0.5,[wall])
  closed = response(film,lens,lamp)
  << "12 mm wall, [world.blocked] connections, red response [closed[0]]"
  raise "Thin wall leak" if closed[0] != 0
  film.scattering(4)
  raise "Higher-order leak" if response(film,lens,lamp)[0] != 0
  film.scattering(2)
  # Reversing the ray must read the same connection, even when
  # the negative and positive faces lie in different atlas tiles.
  wall.place(4,0,0)
  lamp.place(~6.75,~0.25,~0.25)
  film.world_volume(-16,-8,-16,~0.5,[wall])
  raise "Reverse wall leak" if response(film,lens,lamp)[0] != 0
  wall.visible = false
  scene.mesh.block(0,-~0.006,0,34,~0.012,34,0xffffffff)
  scene.mesh.upload(3,true)
  floor = scene.add(3,3)
  lamp.place(~2.25,-~4.25,~0.25)
  film.world_volume(-16,-8,-16,~0.5)
  raise "Missing vertical transport" if response(film,lens,lamp)[0] <= 0
  film.world_volume(-16,-8,-16,~0.5,[floor])
  raise "Vertical leak" if response(film,lens,lamp)[0] != 0
  floor.visible = false
  group = scene.batch(1)
  group.shader = 3
  group.instance(0,0,0,~1.0,~1.57079633)
  lamp.place(~2.25,~0.25,-~4.25)
  film.world_volume(-16,-8,-16,~0.5,[group])
  raise "Rotated instance leak" if response(film,lens,lamp)[0] != 0
  group.place(0,0,1)
  film.world_volume(-16,-8,-16,~0.5,[group])
  raise "Instance did not move" if response(film,lens,lamp)[0] <= 0
  group.visible = false
  wall.place(0,0,0)
  wall.visible = true
  lamp.place(-~4.25,~0.25,~0.25)
  film.world_volume(-16,-8,-16,~0.5,[wall])
  film.air_walls = false
  raise "Disabling coverage" if response(film,lens,lamp)[0] != clear[0]
  film.air_walls = true
  wall.visible = false
  # The rail covers exactly half the 0.5 m high transverse footprint.
  scene.mesh.block(0,0,0,~0.012,~0.25,34,0xffffffff)
  scene.mesh.upload(2,true)
  rail = scene.add(2,3)
  film.world_volume(-16,-8,-16,~0.5,[rail,rail])
  fraction = response(film,lens,lamp)[0] / clear[0]
  << "Half-covered link, transmitted fraction [fraction]"
  raise "Coverage union" if (fraction-~0.5).abs > ~0.015
  rail.place(0,1,0)
  film.world_volume(-16,-8,-16,~0.5,[rail])
  raise "Moved rail" if response(film,lens,lamp)[0] != clear[0]
  old = frame(film,lens)
  lamp.place(-~1.75,~0.25,~0.25)
  fresh = frame(film,lens)
  raise "Stale lamp" if world.reused || delta(old,fresh) < 100
  scene.lights.clear
  scene.stationary([lamp])
  raise "Fixed lamp path" if delta(fresh,frame(film,lens)) != 0
  film.render_scale(67)
  frame(film,lens)
  raise "Unnecessary resolve on resize" if !world.reused
  film.render_scale(100)
  raise "Resize return" if delta(fresh,frame(film,lens)) != 0
  film.world_split = ~1.0
  rail.visible = false
  scene.stationary([])
  raise "Camera restore" if delta(camera,frame(film,lens)) != 0
  << "PASS off-camera, camera independence, all axes, rotated instances, fine links, cached lighting, movement and scale"
  # Imported triangles must follow both transforms. A submesh outside
  # the grid must contribute nothing even if its local origin lies inside.
  scene.load_model(0,"assets/models/cutter.obj")
  boats = scene.batch(0,true)
  boats.instance(0,0,0,~2.0,~0.7)
  film.world_volume(-16,-8,-16,~0.5,[boats])
  covered = world.blocked
  raise "No imported coverage" if covered <= 0
  boats.place(100,0,0)
  film.world_volume(-16,-8,-16,~0.5,[boats])
  raise "Leaked imported transform" if world.blocked != 0
  boats.place(0,0,0)
  boats.instance(0,0,0,~2.0,~0.7)
  film.world_volume(-16,-8,-16,~0.5,[boats])
  raise "Duplicate imported instance" if world.blocked != covered
  << "PASS imported OBJ, [covered] covered links, translated parent, overlapping instances"
  boats.visible = false
  # One registration for the lifetime of the moving blockers. A full
  # wall can cover and uncover a half rail without erasing the rail.
  lamp.place(-~4.25,~0.25,~0.25)
  scene.lights.push(lamp)
  rail.place(0,0,0)
  rail.visible = true
  wall.visible = true
  group.clear_instances
  group.instance(100,0,0)
  group.visible = true
  group.place(0,0,0)
  film.world_volume(-16,-8,-16,~0.5,[rail],[wall,group])
  raise "Moving wall" if response(film,lens,lamp)[0] != 0
  baked = world.bakes
  wall.place(-100,0,0)
  half = response(film,lens,lamp)[0]
  raise "Static overlap lost" if (half / clear[0]-fraction).abs > ~0.001
  group.replace_instance(0,0,0,0)
  raise "Missed instance edit" if response(film,lens,lamp)[0] != 0
  group.pivot(0,0,0,0,1,0,~1.57079633)
  pivoted = response(film,lens,lamp)[0]
  << "After pivot [pivoted], rail alone [half]"
  # The rotated wall also changes the sky background. Compare the
  # red increment within one half-float ULP at this brightness.
  raise "Missed pivot" if (pivoted-half).abs > ~0.00049
  group.visible = false
  wall.place(0,0,0)
  raise "Returned wall" if response(film,lens,lamp)[0] != 0
  wall.place(~0.001,0,0)
  frame(film,lens)
  raise "Identical coverage invalidated cache" if !world.reused
  wall.visible = false
  raise "Visibility left a ghost" if response(film,lens,lamp)[0] != half
  raise "Static rebake on motion" if world.bakes != baked
  << "PASS dynamic wall, static overlap, instance replacement, pivot, disappearance and reuse"
  world.follow(~0.0)
  view = Tureal:Lens.new(0,0,0,0,0,-1,48)
  start = frame(film,view)
  original = world.region
  baked = world.bakes
  before = world.shifts
  view.look(~0.2,0,0,~0.2,0,-1,48)
  frame(film,view)
  raise "Subcell displacement" if world.region != original || !world.reused
  view.look(~0.7,-~1.1,~1.5,0,0,-1,48)
  shifted = frame(film,view)
  raise "Window mismatch" if world.region != [-~15.5,-~9.0,-~14.5,~0.5] || world.bakes != baked || world.shifts != before+1
  raise "Cropped rail" if (world.cell(35,18,29)[0]-half).abs > ~0.1
  view.look(300,0,0,300,0,-1,48)
  frame(film,view)
  raise "Stale teleport" if world.bakes != baked+1 || world.blocked != 0 || world.reused
  view.look(0,0,0,0,0,-1,48)
  raise "Return drift" if delta(start,frame(film,view)) != 0 || world.region != original
  view.look(~0.7,-~1.1,~1.5,0,0,-1,48)
  film.world_volume(-~15.5,-~9.0,-~14.5,~0.5,[rail])
  raise "Crop differs from full bake" if delta(shifted,frame(film,view)) != 0
  << "PASS world lattice, padded crop, three-axis motion, teleport and exact return"
  film.shadows = true
  film.shafts = true
  scene.sun_revision = 1
  scene.local_shadows.cached = true
  scene.local_shadows.resolution(64)
  film.world_volume(-16,-8,-16,~0.5,[],[wall])
  wall.visible = true
  frame(film,lens)
  frame(film,lens)
  raise "Static caster did not settle" if !scene.sun_cached || scene.local_shadows.faces != 0
  wall.place(1,0,0)
  frame(film,lens)
  raise "Unrelated lamp refreshed" if scene.sun_cached || scene.local_shadows.faces != 0 || world.reused
  wall.place(-4,0,0)
  frame(film,lens)
  raise "Missed moving shadow" if scene.sun_cached || scene.local_shadows.faces == 0 || world.reused
  wall.visible = false
  frame(film,lens)
  raise "Stale shadow" if scene.sun_cached || scene.local_shadows.faces == 0
  << "PASS shadow refresh on movement and removal"
  scene.close
ensure
  ccall("w_tu_close")
