use ../lib/light
in Meridian

# Meridian's causeway in cross light. Aim moves, but neither lamp origin
# nor caster geometry changes, so the scene can keep all six shadow faces.
+ Beacon
  # A tile of ground fog. Distort the height twice so eddies break
  # across the causeway as the wind carries the field down the valley.
  -> .fog(side)
    values = f32[side*side*side]
    step = ~6.28318530718 / side
    side.times ->(z)
      c = (z+~0.5)*step
      side.times ->(x)
        a = (x+~0.5)*step
        curl = Math.cos(3*a+2*c+Math.sin(4*c))
        wave = Math.sin(2*c-a+curl)+~0.43*Math.sin(5*a+6*c)
        crest = ~0.365+~0.075*wave+~0.052*curl
        body = ~2.7+~1.4*Math.sin(a+2*c)+~0.65*curl
        side.times ->(y)
          h = (y+~0.5) / side
          d = (h-crest)*~11.0
          w = (h-crest-~0.11-~0.03*Math.cos(6*c+3*a))*~30.0
          values[x+side*(y+side*z)] = ~0.07+body*Math.exp(-d*d)+~1.85*Math.exp(-w*w)
    values

  -> .camera(lens,t)
    a = t*~0.209439510239
    swing = Math.sin(a)
    far = (~1.0+Math.cos(a))*~0.5
    x = -15+~14.5*far+~12.4*swing
    y = ~12.6+~17.4*far+~2.5*swing
    z = -~7.9+~25.9*far
    lens.look(x,y,z,-~16.4+~3.2*swing,~16.1+~3.75*far,-20,~57.0-~13.0*far)

  -> .glass_camera(lens,t)
    phase = t*~0.209439510239
    far = 1-Math.cos(phase)
    lens.look(-19+~7.0*Math.sin(phase),~16.85+~7.5*far+~1.2*Math.sin(2*phase),
      -~4.05+~8.0*far,-19,~15.75+~1.65*far,-~15.7,~51.0)

  # Lower the film camera to follow reflections across the overlap
  # of the two lenses. The measured flight keeps its regular path.
  -> .crosslight(lens,t)
    Beacon.glass_camera(lens,t)
    lens.look(lens.x-~1.55,lens.y-~0.78,lens.z-~0.64,-~19.55,~15.65,-~15.5,~48.0)

  # A continuous tracking shot along the causeway, with a rising
  # return leg that puts the solar ring against the ridge.
  -> .valley_camera(lens,t)
    a = t*~0.209439510239
    rise = (~1.0-Math.cos(a))*~0.5
    x = -~18.0+~14.5*Math.sin(a)
    y = ~17.4+~10.8*rise+~1.6*Math.sin(2*a)
    lens.look(x,y,~8.0+~19.0*rise,-~19.0+~4.2*rise,~16.9+~3.9*rise,-~16.6,~49.0-~4.0*rise)

  -> .survey(lens,u)
    lens.look(15-24*u,25-~4.3*u,40-35*u,-18+~1.5*u,17+~2.65*u,-19,48-~4.0*u)

  -> .pullback(lens,u)
    lens.look(-19,~15.75+~1.1*u,-~6.8+~2.75*u,-19,~15.65+~0.1*u,-~13.15-~2.55*u,~31.5+~19.5*u)

  -> .planet_camera(lens)
    lens.look(-~19.0,~15.75,-~6.8,-~19.0,~15.65,-~13.15,~31.5)

  -> .flute_camera(lens)
    lens.look(-~22.9,~16.65,-~6.75,-~21.6,~15.65,-~16.9,~34.0)

  -> .shaft_camera(lens)
    lens.look(-~9.0,~16.0,-~10.0,-~19.0,~16.0,-~21.0,~52.0)

  -> .detail_camera(lens)
    lens.look(-~22.66,~15.65,-~6.8,-~22.66,~15.65,-~15.25,~6.8)

  -> new(@scene,@film,builder)
    m = @scene.mesh
    gold = 0xe9ad57fe
    bronze = 0x9c5736fe
    @white = false
    @points = []
    @cones = []
    [-1,1].each ->(side)
      rgb = side < 0 ? [~22.0,~228.0,~420.0] : [~490.0,~121.0,~27.0]
      x = -19+5*side
      @cones.push(Tureal:Light.new(44,rgb,~6.0,~10.5).place(x,~13.6,-~25.3).emitter(~0.4))
      builder.sphere(x,~13.6,-~25.3,~0.28,side < 0 ? 0x4deffffc : 0xff9833fd,12)
      # Counterweighted lamp cradles suspended behind the arch.
      m.block(x,~19.12,-~23.35,~0.25,~0.22,~4.4,bronze)
      m.taper(x,~14.21,-~25.3,~0.048,~0.048,~5.06,8,gold)
      m.taper(x,~14.12,-~25.3,~0.31,~0.094,~0.48,12,gold)
      m.taper(x,~12.55,-~25.3,~0.012,~0.16,~0.57,12,gold)
      48.times ->(i)
        a = i*~0.1308996939
        builder.wedge(x,~13.6,-~25.3,~0.57,~0.653,a,a+~0.1308996939,~0.147,gold)
        if i%4 == 0
          builder.wedge(x,~13.6,-~25.3,~0.63,~0.81,a,a+~0.06,~0.082,side < 0 ? 0x4deffffc : 0xff9833fd)
      x = -14+15*side
      @cones.push(Tureal:Light.new(48,rgb,~3.5,~6.0).place(x,~24.7,-~18.65).emitter(~0.37))
      builder.sphere(x,~24.7,-~18.65,~0.32,side < 0 ? 0x4deffffc : 0xff9833fd,12)
      [5,15,25,35].each ->(offset)
        @points.push(Tureal:Light.new(12,[~22.0,~6.2,~1.5]).place(-14+side*offset,~23.5,-~18.65).emitter(~0.42))
    @points.push(Tureal:Light.new(18,[~96.0,~27.0,~4.0]).place(-14,~24.88,-20).emitter(~1.3))
    @colors = @cones.map(->(lamp) lamp.color.dup)
    @nodes = builder.finish(3,false)
    @nodes.local_caster = false
    @nodes.casts = false
    @nodes.visible = false
    # At the comparison pose even the full radius of this jade lamp
    # lies beyond the right edge of the lens. The gate falls outside
    # its direct reach. Only diffuse light can continue into the shot.
    @signal = Tureal:Light.new(~3.25,[~3.0,~215.0,~102.0]).place(-~8.1,~15.3,-~4.45).emitter(~0.35)
    builder.sphere(-~8.1,~15.3,-~4.45,~0.33,0x52ffdffc,16)
    m.taper(-~8.1,~15.9,-~4.45,~0.54,~0.14,~0.45,16,gold)
    m.taper(-~8.1,6,-~4.45,~0.22,~0.08,~8.7,12,bronze)
    @fixture = builder.finish(3,false)
    m.block(-12,~10.0,-~4.45,~0.012,~10.5,~7.4,0x376a73ff)
    @gate = builder.finish(3,false,true)
    [@fixture,@gate].each ->(part)
      part.casts = false
      part.local_caster = false
      part.reflects = false
      part.visible = false

  ro :gate

  -> signal(active)
    if active != @fixture.visible
      @fixture.visible = active
      @scene.stationary(active ? @points+[@signal] : @points)

  -> shutter(amount)
    @gate.visible = @fixture.visible && amount > 0
    @gate.place(0,0,(1-amount)*~8.8)

  -> enable
    @nodes.visible = true
    @scene.stationary(@points)
    @cones.each ->(lamp) @scene.lights.push(lamp)
    @scene.local_shadows.cached = true
    @scene.local_shadows.resolution(256)
    @scene.local_shadows.invalidate
    @film.volumetrics(10,~3.5)
    @film.scattering(3)
    @film.scatter_split = ~0.0
    @film.scatter_only = false
    @film.air_split = ~0.0
    @film.exposure = ~1.03
    aim(~0.0)

  -> disable
    @nodes.visible = false
    @gate.visible = false
    @fixture.visible = false
    @scene.stationary([])
    @scene.lights.clear
    @scene.local_shadows.resolution(0)
    @film.volumetrics(0)
    @film.scattering(1)
    @film.scatter_split = ~0.0
    @film.scatter_only = false
    @film.air_split = ~0.0

  -> white_beams(enabled)
    @white = enabled
    [0,2].each ->(i)
      rgb = enabled ? [~235.0,~235.0,~235.0] : @colors[i]
      3.times ->(j) @cones[i].color[j] = rgb[j]

  -> aim(t)
    [-1,1].each_with_index ->(side,k)
      a = t*~0.62831853+side*~0.54
      @cones[2*k].aim(-side*~0.42*Math.sin(a),-~0.18+~0.17*Math.cos(a),1)
      @cones[2*k].aim(-side*~0.29,~0.18,1) if @white
      @cones[2*k+1].aim(-side*(~0.7+~0.57*Math.sin(a)),-~0.32+~0.4*Math.sin(2*a),1)
