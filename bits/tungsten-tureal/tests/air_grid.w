use ../lib/tureal
GC.enable

# The receiver has constant radiance, so a changing pixel is solely
# the result of participating media, never a surface lighting change.
-> sample_air(film,lens)
  frame = u8[480*320*4]
  ccall("w_tu_begin",0x000000ff)
  film.render(~0.0,lens,0,0,~24.0)
  raise "Readback" if !ccall("w_tu_read_rgba",frame)
  ccall("w_tu_end")
  frame

-> delta(a,b) (u8[] u8[]) i64
  sum = 0 ## i64
  i = 0 ## i64
  while i < a.size
    sum += (a[i]-b[i]).abs
    i += 1
  sum

# A narrow strip at the left of the view, well clear of the emitter.
-> edge_red(a,b) (u8[] u8[]) i64
  sum = 0 ## i64
  y = 120 ## i64
  while y < 200
    x = 20 ## i64
    while x < 60
      i = 4*(480*y+x) ## i64
      sum += a[i]-b[i]
      x += 1
    y += 1
  sum

raise "Window" if !ccall("w_tu_open","Air grid",480,320,true)
begin
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  scene.shadow_quality(512)
  scene.fragment_source(3,"#version 330\nout vec4 finalColor;\nvoid main(){finalColor=vec4(.024,.029,.039,1.);}")
  scene.mesh.block(0,-12,-~0.1,28,24,~0.1,0xffffffff)
  scene.mesh.upload(0)
  scene.add(0,3)
  film = scene.film("assets/shaders")
  film.shafts = false
  film.bloom = false
  film.mist(~0.08,10,~4.0,16)
  lens = Tureal:Lens.new(0,0,8,0,0,0,45)
  march = sample_air(film,lens)
  film.volumetrics(8,~3.0)
  grid = sample_air(film,lens)
  error = delta(march,grid) / ~460800.0
  << "Constant density mean absolute RGB error [error] levels"
  raise "Transmittance" if error > ~1.0
  # A source wholly behind the wall must not scatter toward the eye.
  point = Tureal:Light.new(2,[~48.0,~0.0,~0.0]).place(0,0,-5)
  scene.stationary([point])
  behind = sample_air(film,lens)
  raise "Leaked through receiver" if delta(behind,grid) != 0
  film.scattering(3)
  hidden = sample_air(film,lens)
  scene.stationary([])
  diffuse = sample_air(film,lens)
  raise "Indirect leak through receiver" if delta(hidden,diffuse) != 0
  raise "Missing diffuse skylight" if delta(diffuse,grid) < 10000
  # Check lateral transfer. None of the rays in this strip intersect
  # the point light's support even with the reconstruction footprint.
  small = Tureal:Light.new(~0.9,[~160.0,~0.0,~0.0]).place(0,0,4)
  scene.stationary([small])
  side = edge_red(sample_air(film,lens),diffuse)
  film.scattering(1)
  direct = edge_red(sample_air(film,lens),grid)
  << "Outside lamp radius, strip red change [direct] single / [side] multiple"
  raise "No transport across camera rays" if direct != 0 || side < 3200
  point.place(0,0,4)
  scene.stationary([point])
  fixed = sample_air(film,lens)
  raise "Missing stationary light" if delta(fixed,grid) < 100000
  scene.stationary([])
  scene.lights.push(point)
  moving = sample_air(film,lens)
  raise "Different lamp paths" if delta(moving,fixed) != 0
  film.scattering(3,0)
  raise "Zero albedo" if delta(sample_air(film,lens),fixed) != 0
  previous = moving
  cost = 2147483647
  [2,3,4,5,6].each ->(order)
    film.scattering(order,~0.9)
    current = sample_air(film,lens)
    step = delta(previous,current)
    << "Order [order] RGB change [step]"
    raise "Nonconverging scattering" if step == 0 || step >= cost
    cost = step
    previous = current
  film.scattering(3)
  full = sample_air(film,lens)
  scene.lights.clear
  scene.stationary([point])
  raise "Indirect lamp path" if delta(full,sample_air(film,lens)) != 0
  scene.stationary([])
  film.scattering(1)
  # The spot crosses the camera horizontally. A narrow blocker outside
  # the camera frustum intercepts its light before it enters the view.
  scene.lights.clear
  lamp = Tureal:Light.new(12,[~480.0,~40.0,~0.0],6,12).place(-5,0,4).aim(1,0,0)
  scene.lights.push(lamp)
  scene.local_shadows.resolution(128)
  bright = sample_air(film,lens)
  lamp.aim(-1,0,0)
  away = sample_air(film,lens)
  raise "Spot direction" if delta(away,grid) != 0 || delta(bright,grid) < 100000
  lamp.aim(1,0,0)
  scene.mesh.block(-~3.8,-1,4,~0.2,2,2,0xffffffff)
  scene.mesh.upload(1)
  scene.add(1,3)
  blocked = sample_air(film,lens)
  << "Blocked RGB difference [delta(blocked,grid)] vs [delta(bright,grid)] when lit"
  raise "Lamp shadow" if delta(blocked,grid)*8 >= delta(bright,grid)
  film.scattering(3)
  raise "Indirect beam leaked" if delta(sample_air(film,lens),diffuse) != 0
  scene.local_shadows.resolution(0)
  raise "Missing indirect beam" if delta(sample_air(film,lens),bright) < 10000
  film.scattering(1)
  raise "Shadow switch" if delta(bright,sample_air(film,lens)) != 0
  film.scattering(3)
  film.mist(0)
  dry = sample_air(film,lens)
  film.volumetrics(0)
  raise "Unwanted pass" if delta(dry,sample_air(film,lens)) != 0
  scene.close
  << "PASS clipping, fixed and moving lamps, cone shadows, scattering orders 1 to 6 and bypass"

  # A full-opacity layer should receive precisely the air in front of
  # it. Moving the opaque backing further away must not dim the layer.
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  scene.shadow_quality(512)
  scene.mesh.quad([-14,-12,0],[14,-12,0],[14,12,0],[-14,12,0],0xde3d2cff)
  scene.mesh.upload(0)
  sheet = scene.add(0)
  scene.mesh.quad([-14,-12,0],[14,-12,0],[14,12,0],[-14,12,0],0x237ecaff)
  scene.mesh.upload(1)
  back = scene.add(1).place(0,0,-1)
  film = scene.film("assets/shaders")
  film.shadows = false
  film.shafts = false
  film.bloom = false
  film.mist(~0.14,20,~10.0,28)
  film.volumetrics(8,~2.0)
  lens = Tureal:Lens.new(0,0,5,0,0,0,50)
  solid = sample_air(film,lens)
  sheet.coverage("blend",~0.5,true)
  sheet.transmission = true
  close = sample_air(film,lens)
  back.z = -11
  distant = sample_air(film,lens)
  error = delta(solid,close) / ~460800.0
  << "Layer air error [error] levels, moving backdrop delta [delta(close,distant)]"
  raise "Background fog leaked" if error > ~0.1 || delta(close,distant) != 0
  sheet.opacity = ~0.5
  middle = sample_air(film,lens)
  sheet.opacity = ~0.0
  clear = sample_air(film,lens)
  sheet.visible = false
  raise "Zero opacity layer" if delta(clear,sample_air(film,lens)) != 0
  raise "Missing alpha" if delta(middle,clear) < 10000 || delta(middle,solid) < 10000
  sheet.visible = true
  sheet.opacity = ~1.0
  back.z = 2
  hidden = sample_air(film,lens)
  sheet.visible = false
  raise "Layer ignored opaque depth" if delta(hidden,sample_air(film,lens)) != 0
  scene.close
  << "PASS transparent fog depth, backdrop independence, opacity and occlusion"
ensure
  ccall("w_tu_close")
