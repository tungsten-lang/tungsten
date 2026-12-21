use foundry
use standards
use beacon
use veil
use prism
in Meridian

+ FirGrove
  -> new(@mesh)
    shape(false)

  -> shape(detailed)
    mesh = @mesh
    mesh.taper(0,-~0.38,0,~0.078,~0.051,~1.03,5,0x4c2d1aff)
    if detailed
      mesh.taper(0,~0.62,0,~0.052,0,~1.53,6,0x392d23ff)
      # Overlapping whorls of drooping branches. Fold both sides of the
      # blade around the ridge so adjacent needles catch different light.
      7.times ->(layer)
        y = ~0.32+layer*~0.25
        7.times ->(i)
          a = i*~0.897598+layer*~2.39996
          x = Math.cos(a)
          z = Math.sin(a)
          length = (~0.54-layer*~0.061)*(~0.84+~0.17*Math.cos(17*a))
          reach = length*~0.52
          w = length*~0.37
          root = [0,y+~0.47,0]
          ridge = [reach*x,y+~0.29,reach*z]
          left = [reach*x-w*z,y+~0.016,reach*z+w*x]
          right = [reach*x+w*z,y-~0.024,reach*z-w*x]
          tip = [x*length,y+~0.073*Math.sin(7*a),z*length]
          base = [0,y-~0.12,0]
          green = [0x143b30ff,0x245437ff,0x355d3dff,0x436e43ff][(layer+i*3)%4]
          mesh.tri(root,left,ridge,green)
          mesh.tri(root,ridge,right,green)
          mesh.tri(ridge,left,tip,green)
          mesh.tri(ridge,tip,right,green)
          mesh.tri(base,tip,left,0x143229ff)
          mesh.tri(base,right,tip,0x183928ff)
      mesh.taper(0,~1.81,0,~0.135,0,~0.51,7,0x62834cff)
      mesh.upload(25)
      return
    [0x12352aff,0x184336ff,0x245939ff,0x386845ff].each_with_index ->(color,i)
      mesh.taper(0,~0.23+i*~0.32,0,~0.42-i*~0.062,0,~0.88,7,color)
    mesh.upload(25)

  -> batch(scene)
    trees = scene.batch(25)
    trees.shader = 3
    trees.texture = 1
    trees.local_caster = false
    trees.coverage("opaque")
    trees

  -> populate(trees,p,data,height)
    trees.clear_instances
    cells = [32,(p[3] / ~2.0).round].min
    step = p[3] / cells
    cells.times ->(j)
      cells.times ->(i)
        x = p[1]+i*step
        z = p[2]+j*step
        seed = ((x+128)*263+(z+128)*371+11).round
        seed = (seed*48271)%2147483647
        seed = (seed*48271)%2147483647
        if seed%100 < 69 && Math.sin(x*~0.17+z*~0.22)+Math.cos(z*~0.46-x*~0.39) < ~1.2
          u = i*(32 / cells)+(seed%17)*(32 / cells) / 18
          v = j*(32 / cells)+(seed%29)*(32 / cells) / 30
          k = ((v+1)*35+u+1)*2
          y = (data.byte_at(k)+256*data.byte_at(k+1))*height / ~65535.0
          if y > ~6.6 && y < ~22.0 && (z < -24 || z >= -16)
            trees.instance(p[1]+u*p[3] / ~32.0,y,p[2]+v*p[3] / ~32.0,~0.45+seed%93 / ~100.0,seed%77 / ~13.0)

# The suspended astrolabe and causeway use ordinary static meshes. Only
# the alpine basin is paged, so the masonry provides a stable comparison.
+ Rift
  ro :scene, :lens, :film, :pages
  ro :enhanced, :haze, :contacts
  ro :wind, :beacon
  ro :dense, :redisplayed
  ro :signal_lit, :gate_closed, :closure
  ro :prism
  rw :mist_shift
  ro :cloth_time, :pierced, :silk_opacity
  rw :lock_aim, :paced
  rw :coarse, :colors, :reuse_sun

  -> new(assets,dir,@lens,combine = true,batched = true)
    @scene = Tureal:Scene.new(ccall("w_tu_width"),ccall("w_tu_height"),assets+"/shaders")
    @scene.shadow_quality(4096)
    @mist_shift = ~0.0
    @scene.hardware.medium([-37,1,-34],[-1,33,0],~0.026,~0.89,3,40)
    @scene.sun = [~0.88,~0.79,~0.31]
    @scene.sea_level = ~6.0
    @scene.fragment(3,dir+"/causeway.fs")
    @scene.fragment(4,dir+"/vault.fs")
    @scene.fragment(5,dir+"/basin.fs")
    @scene.fragment(6,dir+"/alpine.fs")
    @dir = dir
    @standards = nil
    @beacon = false
    @dense = false
    @signal_lit = false
    @gate_closed = false
    @closure = ~0.0
    @lock_aim = false
    @paced = false
    @held = nil
    @settled = 0
    @redisplayed = false
    @reuse_sun = true
    @rig = nil
    @cloth_time = nil
    @pierced = false
    @silk_opacity = nil
    @wind = true
    @scene.material(1,assets+"/materials/rocky_terrain_02")
    @film = @scene.film(assets+"/shaders")
    @film.reflections = true
    @film.exposure = ~0.82
    @film.antialias(true)
    @coarse = false
    @colors = false
    path = assets+"/basin.tvg"
    path = assets+"/../build/basin.tvg" if !File.file?(path)
    @pages = @scene.terrain_pages(path,32,321,6,256,60,1)
    @pages.batch if batched
    @m = @scene.mesh
    @grove = FirGrove.new(@m)
    @pages.scatter(@grove,combine)
    @enhanced = false
    @haze = false
    @contacts = false
    @builder = Foundry.new(@scene)
    @tau = ~6.28318530718
    bridge()
    @m.block(0,-300,0,600,600,600,0xffffffff)
    sky = @builder.finish(4,false)
    sky.casts = false
    sky.trace_visible = false
    sky.coverage("opaque",~0.5,true)
    @m.quad([-128,6,-128],[-128,6,128],[128,6,128],[128,6,-128],0x1e666fff)
    river = @builder.finish(5,false)
    river.ray_material(~0.68,~0.04)
    river.casts = false
    river.reflects = false

  -> bridge
    stone = 0xbbaa96ff
    gold = 0xfec368fe
    dark = 0x285763fe
    11.times ->(j)
      x = (j-5)*10-14
      28.times ->(k)
        a = @tau*k / 56
        b = a+@tau / 56
        @builder.wedge(x,14,-20,~4.36,~5.0,a,b-~0.002,~3.35,stone)
        @builder.wedge(x,14,-~18.31,~4.54,~4.66,a,b,~0.18,gold)
      @m.block(x,~18.94,-20,10,~1.05,~3.6,stone)
      @m.block(x,~19.73,-20,10,~0.13,~3.77,gold)
      @m.block(x-5,-1,-20,~1.35,20,~3.42,stone)
      @m.block(x-5,0,-20,~2.01,13,~3.92,stone)
      @m.block(x-5,~12.8,-20,~2.23,~0.55,~4.12,gold)
      @m.block(x-5,~13.35,-20,~2.05,~0.58,~3.86,dark)
      @m.block(x-5,7,-~18.04,~0.21,~5.75,~0.15,gold)
      @m.block(x-5,~19.85,-20,~0.84,~2.6,~3.6,stone)
      @m.block(x-5,~22.42,-20,~1.1,~0.2,~3.84,gold)
      @m.taper(x-5,~22.62,-~18.65,~0.27,~0.048,~1.84,12,0xff9833fd)
      [-1,1].each ->(s)
        z = -20+s*~1.6
        @m.block(x,~21.12,z,10,~0.11,~0.11,gold)
        32.times ->(i)
          @m.block(x-5+i*~0.3125,20,z,~0.048,~1.17,~0.048,dark)
    3.times ->(r)
      160.times ->(i)
        a = @tau*i / 160
        radius = ~3.51+r*~0.61
        @builder.wedge(-14,~24.88,-20,radius,radius+~0.18,a,a+@tau / 160,~0.36,r == 1 ? dark : gold)
        if r == 2
          @builder.wedge(-14,~24.88,-20,~4.24,i%5 == 0 ? ~5.25 : ~4.89,a,a+~0.008,~0.22,gold)
    @builder.sphere(-14,~24.88,-20,~1.11,0xff8833fa,28)
    @bridge = @builder.finish(3,false,true)
    @bridge.ray_material(~0.07,~0.11,[~2.8,~2.45,~2.2],2,1,~0.39)

  -> beacons(enabled)
    return if enabled == @beacon
    @beacon = enabled
    if enabled
      alpenglow(true)
      @rig = Beacon.new(@scene,@film,@builder) if @rig == nil
      @veil = Veil.new(@scene,@builder,@dir) if @veil == nil
      if @prism == nil
        @prism = Prism.new(@scene,@builder,@dir)
        @scene.hardware.density(Beacon.fog(40),40) if @scene.hardware.available?()
      @rig.enable
      @film.world_volume(-49,~3.5,-49,~1.125,[@bridge],[@rig.gate,@veil.cloth]+@prism.panes) if @film.world_air == nil
      @film.world_air.follow(~14.0)
      @film.world_air.angular_samples(26)
      @film.world_split = ~0.0
      @film.air_walls = true
      @dense = true
      atmosphere(true,true)
    else
      signal(false,false)
      filters(0)
      cloth(nil)
      @rig.disable
      @film.world_split = ~1.0
      @dense = false
      atmosphere(@enhanced,@enhanced)
      @film.exposure = @enhanced ? ~0.94 : ~0.82
    @film.reset_history

  -> filters(mode)
    return if @prism.mode == mode
    cloth(nil) if mode != 0
    @prism.select(mode)
    @rig.white_beams(mode != 0)
    fog_bank(mode == 0)
    @film.reset_history

  -> cutout(enabled)
    return if enabled == @pierced && @silk_opacity == nil
    @silk_opacity = nil
    @veil.cutout(enabled)
    @pierced = enabled
    @film.reset_history

  -> sheer(opacity)
    return if @silk_opacity == opacity
    @silk_opacity = opacity
    @pierced = false
    @veil.sheer(opacity)
    @film.reset_history

  -> cloth(time)
    return if time == @cloth_time
    @film.reset_history if time == nil || @cloth_time == nil
    @cloth_time = time
    @veil.wave(time)

  -> signal(lit,closed)
    closed = false if !lit
    amount = closed ? ~1.0 : ~0.0
    return if @signal_lit == lit && @closure == amount
    @signal_lit = lit
    @rig.signal(lit)
    shutter(amount)
    @film.reset_history

  -> shutter(amount)
    @closure = @signal_lit ? [[amount,~1.0].min,~0.0].max : ~0.0
    @gate_closed = @closure == 1
    @rig.shutter(@closure)

  -> banners(enabled)
    if enabled && @standards == nil
      @standards = Standards.new(@scene,@builder,@dir)
      gust(true)
    @standards.show(enabled) if @standards != nil
    @film.reset_history

  -> gust(@wind)
    @scene.deform_controls(7,@wind ? ~1.0 : ~0.0)

  -> fog_bank(@dense)
    atmosphere(true,@contacts)

  -> atmosphere(@haze,@contacts)
    if @beacon
      @film.mist(@haze ? (@dense ? ~0.062 : ~0.026) : 0,~8.0,~20.0,~90.0)
    else
      @film.mist(@haze ? ~0.019 : 0,~7.0,~8.5,~175.0)
    @film.occlusion(~1.65,@contacts ? ~2.65 : 0)

  -> alpenglow(enabled)
    if @enhanced != enabled
      @enhanced = enabled
      @grove.shape(enabled)
      @scene.sun = enabled ? [-~0.86,~0.46,-~0.38] : [~0.88,~0.79,~0.31]
      @film.exposure = enabled ? ~0.94 : ~0.82
      @film.reset_history
    atmosphere(enabled,enabled)

  -> stream(budget)
    # Full preloads and offline captures use deterministic page counts.
    ms = @paced && @beacon && budget < @pages.capacity ? ~2.0 : 0
    @pages.update(@lens,ccall("w_tu_width"),ccall("w_tu_height"),@coarse ? ~100000.0 : ~1.5,budget,ms)

  # Only Beacon has a closed set of inputs at a fixed time. Let the
  # streamer drain and the full jitter sequence finish before reuse.
  -> draw(t,dark,paused = false)
    stream(12)
    @redisplayed = false
    if paused && @beacon && @prism.mode < 12 && @reuse_sun && @pages.pending == 0
      state = [t,dark,@lens.x,@lens.y,@lens.z,@lens.tx,@lens.ty,@lens.tz,@lens.fov,
        @pages.cut_revision,@pages.multidraw,@colors,@enhanced,@haze,@contacts,@dense,
        @scene.channel_view,@scene.local_shadows.quality,@film.shadows,@film.shafts,
        @film.temporal,@film.grid,@film.motion,@film.percent,@film.reflections,@film.bloom,
        @film.air_orders,@film.air_albedo,@film.air_split,@film.scatter_split,@film.scatter_only,
        @film.world_split,@film.air_walls,@film.world_air.lead,@film.world_air.directions,@film.world_air.footprint,
        @prism.mode,@cloth_time,@pierced,@silk_opacity,@closure,@signal_lit,@lock_aim]
      if state != @held
        @held = state
        @settled = 0
        @film.reset_history
      target = @film.temporal && @film.grid == 1 ? 9 : 1
      if @settled >= target && @film.redisplay
        @redisplayed = true
        return
      @settled = 0 if @settled >= target
      @settled += 1
    else
      @held = nil
      @settled = 0
    render(t,dark)

  -> render(t,dark)
    # WorldAir tracks the banners separately from terrain cut changes.
    # The lamp cages do not cast. Beams use separate radial maps.
    @scene.sun_revision = @beacon && @reuse_sun ? @pages.cut_revision : nil
    if @beacon
      @prism.turn(t) if @prism.mode != 0
      @rig.aim(@lock_aim ? ~12.0 : t)
      # Only amplify the isolated indirect-light inspection. Leave
      # the comparison and the ordinary surface views at matched gain.
      @film.exposure = @film.scatter_only && @haze && @scene.channel_view == 0 ? ~6.18 : ~1.03
    if @beacon && @prism.mode >= 12
      phase = t+@mist_shift
      @scene.hardware.drift(phase / ~30.0,0,phase / ~15.0)
      @scene.hardware.textured = @prism.mode != 13
      return @scene.hardware.render(@lens,t)
    @scene.night = dark
    [3,4,6].each ->(id) @scene.uniform(id,"alpenglow",[@enhanced ? 1 : 0],true)
    @scene.uniform(6,"pageColors",[@colors ? 1 : 0],true)
    @scene.uniform(5,"resolution",@film.viewport)
    @scene.uniform(5,"mirrored",[@film.reflections ? 1 : 0],true)
    @film.render(t,@lens,0,0,~242.0)

  -> close
    @scene.close
