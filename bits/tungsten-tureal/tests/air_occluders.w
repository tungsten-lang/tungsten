use ../lib/tureal
GC.enable

-> draw(film,lens,t)
  ccall("w_tu_begin",0x000000ff)
  film.render(t,lens,0,0,~32.0)
  ccall("w_tu_end")

# Lamp radius below a single cell. Every nonzero increment six cells
# away at second order must have arrived on the tested ray.
-> samples(film,lens,lamp,t)
  world = film.world_air
  values = []
  [~0.0,~96.0].each ->(power)
    lamp.color[0] = power
    draw(film,lens,t)
    row = []
    [-1,0,1].each ->(x)
      [-1,0,1].each ->(y)
        [-1,0,1].each ->(z)
          row.push(world.cell(32+x*6,16+y*6,32+z*6)[0])
    values.push(row)
  values[1].each_with_index ->(v,i) values[1][i] = v-values[0][i]
  values[1]

-> bands(film,lens,lamp,x,y,z)
  values = []
  [~0.0,~96.0].each ->(power)
    3.times ->(i) lamp.color[i] = power
    draw(film,lens,1)
    values.push(film.world_air.cell(x,y,z))
  [0,1,2].map ->(i) values[1][i]-values[0][i]

-> occluded(row)
  9.times ->(i)
    raise "Light crossed sealed wall [i] = [row[i]]" if row[i] != 0
  raise "Wall blocked the near side" if row[26] <= 0

raise "Window" if !ccall("w_tu_open","Angular coverage",480,320,true)
begin
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  scene.shadow_quality(512)
  scene.night = ~1.0
  lens = Tureal:Lens.new(0,0,6,0,0,0,55)
  film = scene.film("assets/shaders")
  film.shadows = false
  film.shafts = false
  film.bloom = false
  film.mist(~0.12,20,~10.0,16)
  film.volumetrics(8,~2.0)
  film.scattering(2,~0.9)
  lamp = Tureal:Light.new(~0.34,[~0.0,~0.0,~0.0]).place(~0.25,~0.25,~0.25)
  scene.lights.push(lamp)
  film.world_volume(-16,-8,-16,~0.5)
  world = film.world_air
  axes = samples(film,lens,lamp,0)
  world.angular_samples(26,false)
  draw(film,lens,0)
  raise "Angular change reused" if world.reused
  clear = samples(film,lens,lamp,0)
  << "Six [axes[4]] [axes[1]] [axes[0]], 26 [clear[4]] [clear[1]] [clear[0]]"
  clear.each_with_index ->(value,i)
    n = ((i / 9)-1).abs+((i / 3)%3-1).abs+(i%3-1).abs
    next if n == 0
    raise "Axes reached a diagonal" if n > 1 && axes[i] != 0
    # Same density across all heights. Compare effective optical path
    # and normalized quadrature weights to the six-axis response.
    l = Math.sqrt(n)
    ratio = (1-Math.exp(-~0.06*l)) / (1-Math.exp(-~0.06))
    expect = axes[4]*6*[0,~1.0 / 21,~4.0 / 105,~9.0 / 280][n]*ratio*Math.exp(-~0.33*(l-1))
    raise "Unexpected direction [i] [value] / [expect]" if (value-expect).abs > expect*~0.006
  world.angular_samples(6)
  raise "Axis restoration" if samples(film,lens,lamp,0) != axes
  << "PASS 26 directions, weights, path lengths, symmetry and six-axis restoration"
  # A receiver between the sampled rays gets light only when directions
  # represent finite solid angles. Check a complete wall again below.
  world.angular_samples(26,false)
  lamp.color[0] = ~0.0
  draw(film,lens,0)
  dark = world.cell(38,16,35)[0]
  lamp.color[0] = ~96.0
  draw(film,lens,0)
  raise "Narrow rays reached between directions" if world.cell(38,16,35)[0] != dark
  world.angular_samples(26)
  wide = samples(film,lens,lamp,0)
  side = world.cell(38,16,35)[0]
  lamp.color[0] = ~0.0
  draw(film,lens,0)
  increment = side-world.cell(38,16,35)[0]
  << "Between directions [increment], on axis [wide[4]]"
  raise "Missing angular footprint" if increment <= 0 || wide[4] >= clear[4] || wide[4] <= 0
  clear = wide

  # Four normalized joint weights shared by two instances. Mutate a
  # pose in place, push one copy clear and then return to rest.
  rig = Tureal:Rig.new
  4.times -> rig.joint(-1,0,0,0)
  rig.bind
  pose = Tureal:Pose.new(rig).update
  scene.mesh.weights(0,1,1,2,2,3,3,4)
  scene.mesh.block(0,-9,0,~0.012,18,34,0xffffffff)
  scene.mesh.upload(0,true)
  wall = scene.batch(0)
  wall.instance(-1,0,0)
  wall.instance(60,0,0)
  wall.skin(pose)
  film.world_volume(-16,-8,-16,~0.5,[],[wall])
  closed = samples(film,lens,lamp,0)
  occluded(closed)
  baked = world.bakes
  pose.local[3][0] = [-100,0,0]
  pose.update
  shifted = samples(film,lens,lamp,0)
  << "Shifted [shifted[4]] vs [clear[4]], [world.blocked] occupied"
  raise "Stale weighted wall" if shifted != clear || world.blocked != 0
  draw(film,lens,1)
  raise "Settled pose" if !world.reused
  pose.local[3][0] = [0,0,0]
  pose.update
  raise "Pose return" if samples(film,lens,lamp,0) != closed || world.bakes != baked
  film.scattering(4)
  occluded(samples(film,lens,lamp,0))
  film.scattering(2)
  << "PASS weighted wall, instances, higher-order diagonal closure and pose return"

  # The shader translates in local space after skinning. Its x shift
  # cancels the bone displacement at t=1. Controls change at fixed time.
  scene.deform(3,"tests/translate.glsl","tests/temporal.fs",~45.0)
  wall.shader = 3
  scene.deform_controls(3,0,40)
  pose.local[3][0] = [-100,0,0]
  pose.update
  raise "GLSL rest" if samples(film,lens,lamp,0) != clear
  raise "Shader time" if samples(film,lens,lamp,1) != closed
  draw(film,lens,1)
  raise "Paused GPU coverage" if !world.reused
  scene.deform_controls(3,-40,40)
  raise "Shader controls" if samples(film,lens,lamp,1) != clear
  wall.visible = false
  draw(film,lens,1)
  raise "Stale hidden blocker" if world.blocked != 0
  << "PASS combined GLSL, skin, material controls and hidden instances"

  wall.shader = 1
  wall.visible = true
  wall.place(1,0,0)
  scene.fragment(3,"tests/temporal.fs")
  film.shafts = true
  film.shadows = true
  scene.sun_revision = 8
  scene.local_shadows.cached = true
  scene.local_shadows.resolution(64)
  draw(film,lens,1)
  draw(film,lens,1)
  raise "Unstable caster" if !scene.sun_cached || scene.local_shadows.faces != 0
  pose.local[3][0] = [0,0,0]
  pose.update
  draw(film,lens,1)
  raise "Stale skin shadows" if scene.sun_cached || scene.local_shadows.faces == 0 || world.reused
  << "PASS reposing a caster invalidates both shadow caches"

  # The built-in wind field uses vertex alpha as a tag. At 1 cm pitch
  # even this small bend crosses connections. Untagging at the same
  # time must switch the volume back to the original flat geometry.
  wall.visible = false
  film.shafts = false
  film.shadows = false
  scene.mesh.quad([-~0.12,-~0.1,0],[~0.12,-~0.1,0],[~0.12,~0.1,0],[-~0.12,~0.1,0],0xffff00fb)
  scene.mesh.upload(1,true)
  leaf = scene.add(1,3)
  film.world_volume(-~0.32,-~0.16,-~0.32,~0.01,[],[leaf])
  draw(film,lens,0)
  flat = world.blocked
  raise "Flat leaf footprint [flat]" if flat != 480
  leaf.vertex_tags = true
  draw(film,lens,0)
  changed = world.revision
  draw(film,lens,~0.8)
  raise "Stale wind" if world.revision == changed
  draw(film,lens,~0.8)
  raise "Paused wind" if !world.reused
  leaf.vertex_tags = false
  draw(film,lens,~0.8)
  raise "Wind tag removal" if world.blocked != flat || world.reused
  leaf.visible = false
  << "PASS tagged foliage bends, pauses and returns to flat coverage"

  # Non-retained procedural quad. Its generated UV is (z,-y), so a
  # two-texel repeat per cell blocks exactly eight of sixteen sub-rays.
  film.scattering(2,~0.9)
  world.angular_samples(6)
  scene.mesh.quad([-1,-9,-17],[-1,9,-17],[-1,9,17],[-1,-9,17],0xffffffff)
  scene.mesh.upload(2)
  screen = scene.batch(2)
  screen.instance(0,0,0)
  screen.instance(0,0,0)
  screen.coverage("mask",~0.5,true)
  screen.tiling = ~2.0
  screen.texture = 6
  pair = ByteArray.new(8)
  pair[3] = 255
  scene.pixels(6,1,2,pair,0,false)
  film.world_volume(-16,-8,-16,~0.5,[screen])
  uploads = world.mask_uploads
  half = samples(film,lens,lamp,0)[4] / axes[4]
  << "Two coincident cutouts, transmitted fraction [half]"
  raise "Duplicate cutout" if (half-~0.5).abs > ~0.01 || world.blocked != 2048
  calls = world.gpu_draws
  draw(film,lens,1)
  raise "Mask did not settle" if !world.reused || world.gpu_draws != calls
  pixel = ByteArray.new(4)
  pixel[3] = 128
  scene.update_pixels(6,0,1,1,1,pixel)
  raise "Texture update" if samples(film,lens,lamp,1)[4] != 0
  screen.coverage("mask",~0.51,true)
  raise "Cutoff" if samples(film,lens,lamp,1)[4] / axes[4] != half
  screen.triplanar = true
  raise "Triplanar mask" if samples(film,lens,lamp,1)[4] / axes[4] != half
  screen.triplanar = false
  screen.strength = ~0.1
  raise "Texture strength" if samples(film,lens,lamp,1)[4] != 0
  screen.strength = ~1.0
  scene.pixels(6,1,2,ByteArray.new(8),0,false)
  raise "Texture replacement" if samples(film,lens,lamp,1) != axes || world.blocked != 0
  raise "Re-uploaded unchanged static mask" if world.mask_uploads != uploads
  scene.pixels(6,1,2,pair,0,false)
  # An opaque rail covers the lower half. The screen covers the upper
  # half, then moves down half a pitch and duplicates the lower half.
  scene.mesh.block(-1,0,0,~0.012,~0.25,34,0xffffffff)
  scene.mesh.upload(4,true)
  rail = scene.add(4)
  film.world_volume(-16,-8,-16,~0.5,[rail],[screen])
  raise "Complementary static samples" if samples(film,lens,lamp,1)[4] != 0
  screen.place(0,-~0.25,0)
  raise "Overlapping static samples" if samples(film,lens,lamp,1)[4] / axes[4] != half
  screen.visible = false
  raise "Stale union" if samples(film,lens,lamp,1)[4] / axes[4] != half
  rail.visible = false
  << "PASS mask cutoff, upload, replacement, triplanar, duplicates, static union and removal"

  # Two copies fall on the same 16 rays. Multiply transmittance before
  # averaging. A half-clear map therefore gives (1 + .5*.5)/2.
  screen.place(0,0,0)
  screen.visible = true
  screen.coverage("blend",~0.5,true)
  screen.opacity = ~0.5
  film.world_volume(-16,-8,-16,~0.5,[],[screen])
  raise "Legacy transparent caster" if samples(film,lens,lamp,1) != axes
  screen.transmission = true
  striped = samples(film,lens,lamp,1)[4] / axes[4]
  raise "Layered texture [striped]" if (striped-~0.625).abs > ~0.008
  screen.texture = -1
  double = samples(film,lens,lamp,1)[4] / axes[4]
  raise "Stacked sheets [double]" if (double-~0.25).abs > ~0.008
  screen.opacity = ~0.75
  dim = samples(film,lens,lamp,1)[4] / axes[4]
  raise "Fractional resolve [dim]" if (dim-~0.0625).abs > ~0.006
  screen.opacity = ~0.39
  rail.visible = true
  film.world_volume(-16,-8,-16,~0.5,[rail],[screen])
  mixed = samples(film,lens,lamp,1)[4] / axes[4]
  raise "Baked rail [mixed]" if (mixed-~0.18605).abs > ~0.006
  screen.opacity = ~0.0
  raise "Transparent limit" if samples(film,lens,lamp,1)[4] / axes[4] != half
  screen.opacity = ~1.0
  raise "Opaque limit" if samples(film,lens,lamp,1)[4] != 0
  screen.coverage("add")
  raise "Additive shadow" if samples(film,lens,lamp,1)[4] / axes[4] != half
  rail.visible = false
  screen.visible = false
  << "PASS transmission through two sheets [double], patterned [striped], 75% opacity [dim], with rail [mixed]"

  # Two equal layers at 50% have aggregate optical density one.
  # Compare each increment to an unoccluded white impulse.
  screen.coverage("blend",~0.5,true)
  screen.opacity = ~0.5
  film.world_volume(-16,-8,-16,~0.5,[],[screen])
  screen.glass(~1.0,~0.5,~0.125)
  [6,26].each ->(count)
    world.angular_samples(count,false)
    screen.visible = false
    y = count == 6 ? 16 : 22
    open = bands(film,lens,lamp,26,y,32)
    screen.visible = true
    rgb = bands(film,lens,lamp,26,y,32)
    fractions = [0,1,2].map ->(i) rgb[i] / open[i]
    << "[count] directions, two glass sheets [fractions]"
    [~0.25,~0.125,~0.03125].each_with_index ->(expected,i)
      raise "RGB transport [count] [i]" if (fractions[i]-expected).abs > ~0.008
  screen.clear_glass
  screen.visible = false
  world.angular_samples(6)
  lamp.color[1] = ~0.0
  lamp.color[2] = ~0.0
  raise "RGB removal" if samples(film,lens,lamp,1) != axes
  << "PASS RGB axis, diagonal, layered absorption and scalar restoration"

  # Optional Khronos fixtures supplied by tests/fetch-imports. Exercise
  # imported skin arrays, inverse bind transforms, clips and seeking.
  if argv().include?("--imports")
    panels = scene.model(2,"build/imports/AlphaBlendModeTest.glb")
    panels.place(0,-~1.035,0)
    film.world_volume(-~3.2,-~1.6,-~3.2,~0.1,[panels])
    draw(film,lens,0)
    automatic = world.blocked
    panels.coverage("opaque")
    draw(film,lens,0)
    opaque = world.blocked
    panels.coverage("auto")
    draw(film,lens,0)
    << "Imported panels [automatic] connections, forced opaque [opaque]"
    raise "Material coverage" if automatic <= 0 || automatic >= opaque || world.blocked != automatic
    panels.transmission = true
    draw(film,lens,0)
    with_blends = world.blocked
    panels.opacity = ~0.0
    draw(film,lens,0)
    raise "Imported transmission [with_blends]" if with_blends <= automatic || with_blends > opaque || world.blocked != automatic
    << "PASS imported glTF blends [with_blends] connections and transparent limit"
    panels.visible = false
    << "PASS imported per-primitive alpha modes and opaque override"
    ["RiggedSimple","Fox"].each_with_index ->(name,clip)
      actor = scene.model(clip,"build/imports/[name].glb")
      actor.coverage("opaque")
      actor.animate(clip,0,false)
      box = actor.bounds
      s = ~10.0 / [box[3]-box[0],box[4]-box[1],box[5]-box[2]].max
      actor.scale = s
      actor.place(-(box[0]+box[3])*s*~0.5,-(box[1]+box[4])*s*~0.5,-(box[2]+box[5])*s*~0.5)
      film.world_volume(-16,-8,-16,~0.5,[],[actor])
      draw(film,lens,0)
      count = world.blocked
      rev = world.revision
      actor.animate(clip,actor.rig.clips[clip].duration*~0.42,false)
      draw(film,lens,0)
      bent = world.blocked
      raise "No animated coverage [name]" if count == 0 || bent == 0 || world.revision == rev
      actor.animate(clip,0,false)
      draw(film,lens,0)
      raise "Seek [name]" if world.blocked != count
      actor.animate(clip,0,false)
      draw(film,lens,0)
      raise "Same clip invalidated cache" if !world.reused
      actor.visible = false
      << "PASS imported [name] [count] to [bent] covered connections and repeatable seek"
  scene.close
ensure
  ccall("w_tu_close")
