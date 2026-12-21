use foundry
use constellation
in Meridian

# An open lantern tower, lit by the roof aperture and two banks of
# emissive glass. The moving assembly stays out of the static room cube.
+ Orrery
  ro :scene, :film, :lens, :pages, :shutter, :page_ms
  rw :coarse, :trails
  ro :chimes, :source_ranges, :index_ranges, :index_upload

  -> new(assets,dir,@lens,packed = true)
    @scene = Tureal:Scene.new(ccall("w_tu_width"),ccall("w_tu_height"),assets+"/shaders")
    @scene.shadow_quality(2048)
    @scene.sun = [-~0.28,~1.0,~0.29]
    @scene.sea_level = ~0.0
    @scene.fragment(3,dir+"/orrery.fs")
    @scene.fragment(4,dir+"/onyx.fs")
    @scene.fragment(5,dir+"/orrery.fs")
    @scene.fragment(6,dir+"/rings.fs")
    @scene.material(1,assets+"/materials/rocky_terrain_02")
    @field = @scene.irradiance
    @field.region(0,~3.1,0,~0.32)
    @field.sunlight = [~1.27,~1.0,~0.69]
    @field.gain(~1.05)
    @field.iterations(2)
    @field.cached = true
    @field.extended = true
    @scene.reflection.room([0,~2.65,0],[-~5.4,0,-~4.6,~5.4,~6.3,~8.7],256)
    @scene.reflection.cached = true
    @film = @scene.film(assets+"/shaders")
    @film.shafts = false
    @film.reflections = true
    @film.exposure = ~1.05
    @film.antialias(true)
    @builder = Foundry.new(@scene)
    @m = @scene.mesh
    @tau = ~6.283185307179586
    @gold = 0xf3bd6afe
    @navy = 0x183449ff
    @pearl = 0xe7ddd1ff
    @light = 0xffc572fc
    @blue = 0x48bafffc
    @coarse = false
    chamber()
    clockwork()
    rings()
    path = assets+"/orrery.tmg"
    path = assets+"/../build/orrery.tmg" if !File.file?(path)
    @pages = @scene.mesh_pages(path,32,383,5,1)
    @pages.batch if packed
    @pages.place(0,~2.68,0)
    @cages = []
    @satellites = false
    @chimes = false
    @source_ranges = 0
    @index_ranges = 0
    @index_upload = 0
    @pendants = []
    @cables = nil

  -> chamber
    @m.block(0,-~0.12,0,12,~0.11,19,@navy)
    base = @builder.finish(3,false)
    base.reflects = false
    @m.quad([-6,0,-5],[-6,0,9],[6,0,9],[6,0,-5],@navy)
    floor = @builder.finish(4,false)
    floor.reflects = false
    floor.probe_visible = false
    floor.casts = false
    floor.texture = 1
    @m.block(0,0,-~4.78,12,7,~0.4,@navy)
    @m.block(0,0,~8.88,12,7,~0.4,@navy)
    @m.block(0,~6.2,-~3.8,12,~0.3,~2.2,@pearl)
    @m.block(0,~6.2,~5.85,12,~0.3,~6.3,@pearl)
    36.times ->(i)
      @m.block((i-~17.5)*~0.28,~0.35,~8.53,~0.12,~5.6,~0.2,i%4 == 0 ? @light : @blue)
    [-1,1].each ->(s)
      @m.block(s*~5.55,0,2,~0.34,7,14,@navy)
      @m.block(s*~4.26,~6.2,0,~3.5,~0.3,~5.4,@pearl)
      warm = s < 0 ? 0xff662bfc : 0x16c8fffc
      12.times ->(i)
        z = i-~4.0
        @m.block(s*~5.28,~0.45,z,~0.24,~5.5,~0.68,warm)
        @m.block(s*~5.12,~0.30,z+~0.42,~0.18,~5.8,~0.085,@gold)
        @m.block(s*~5.12,~0.30,z-~0.42,~0.18,~5.8,~0.085,@gold)
      7.times ->(i)
        z = i*~1.63-~3.56
        x = s*(~3.06+~0.26*i)
        @m.taper(x,0,z,~0.36,~0.26,~6.2,48,@pearl)
        @m.block(x,0,z,~0.94,~0.58,~0.94,@navy)
        @m.block(x,~0.58,z,~1.0,~0.068,~1.0,@gold)
        [~0.68,~0.87,~4.73,~5.68,~5.99].each ->(y)
          @m.taper(x,y,z,~0.41,~0.41,~0.105,40,@gold)
        14.times ->(k)
          a = @tau*k / 14
          @m.taper(x+~0.31*Math.cos(a),~0.95,z+~0.31*Math.sin(a),~0.036,~0.023,~3.8,6,@pearl)
        @m.taper(x-s*~0.39,~1.04,z+~0.28,~0.029,~0.029,~3.16,10,s < 0 ? @light : @blue)
      5.times ->(i)
        x = s*(~2.72+~0.43*i)
        @m.block(x,~0.2,-~4.47,~0.24,~5.93,~0.12,warm)
      4.times ->(i)
        z = -~3.1+i*~1.45
        x = s*~2.7
        @m.taper(x,0,z,~0.34,~0.22,~0.8,24,@navy)
        @m.taper(x,~0.8,z,~0.25,~0.27,~0.08,24,@gold)
        @builder.sphere(x,~1.02,z,~0.14,s < 0 ? @light : @blue,12)
    @builder.finish(3,false)
    5.times ->(j)
      r = ~2.3+j*~0.24
      @builder.band(r,r+~0.14,-~4.18+j*~0.16,~0.11,j%2 == 0 ? @gold : @navy)
    @builder.finish(3,false).place(0,~2.68,0)
    120.times ->(i)
      a = @tau*i / 120
      @builder.wedge(0,~2.68,-~4.37,~1.1,~3.4,a,a+~0.009,~0.1,i%5 == 0 ? @light : @gold)
    @builder.finish(3,false)
    # Shutter sits outside the shot and blocks both sun and sky.
    @m.block(0,~6.21,0,~5.2,~0.3,~5.6,@navy)
    @shutter = @builder.finish(3,false)
    @shutter.visible = false

  -> clockwork
    7.times ->(i)
      r = ~1.56-i*~0.105
      @m.taper(0,i*~0.069,0,r,r-~0.015,~0.07,128,i%2 == 0 ? @pearl : @gold)
    @m.taper(0,~0.48,0,~0.56,~0.28,~0.26,72,@navy)
    @m.taper(0,~0.74,0,~0.29,~0.29,~0.084,72,@light)
    @builder.finish(3,false)
    @builder.band(~2.08,~2.155,0,~0.12,@gold)
    @builder.band(~2.16,~2.181,0,~0.05,@light)
    @builder.band(~2.185,~2.20,0,~0.09,@gold)
    180.times ->(i)
      a = @tau*i / 180
      @builder.wedge(0,0,0,i%5 == 0 ? ~1.93 : ~2.02,~2.09,a,a+~0.009,~0.08,@gold)
    @dial = @builder.finish()
    @dial.instance(0,~2.68,0)
    @dial.moving_caster = true
    @dial.probe_visible = false
    @builder.sphere(0,0,0,~0.655,0x27c8fffb,56)
    @earth = @builder.finish(3,false)
    @earth.place(0,~2.68,0)
    @earth.moving_caster = true
    @earth.probe_visible = false
    @moons = []
    3.times ->(i)
      r = ~0.095+~0.055*i
      @builder.sphere(0,0,0,r,i == 2 ? 0xff6941fb : @blue,20)
      @builder.band(r*~1.21,r*~1.34,0,~0.027,@gold,48)
      n = @builder.finish(3,false)
      n.moving_caster = true
      n.probe_visible = false
      @moons.push(n)

  # A pair of inclined, intersecting annuli. Separate orbital planes
  # let the planet occlude the far arcs while the near arcs cross its face.
  -> orbit_point(r,a,plane)
    x = r*Math.cos(a)
    z = r*Math.sin(a)
    tilt = plane == 0 ? ~0.35 : -~0.44
    incline = plane == 0 ? ~0.34 : -~0.51
    y = z*Math.sin(incline)
    [x*Math.cos(tilt)-y*Math.sin(tilt),x*Math.sin(tilt)+y*Math.cos(tilt),z*Math.cos(incline)]

  -> rings
    @trails = true
    2.times ->(plane)
      color = plane == 0 ? 0xff0000ff : 0x0000ffff
      256.times ->(i)
        a = @tau*i / 256
        b = @tau*(i+1) / 256
        @m.quad(orbit_point(~0.72,a,plane),orbit_point(~1.47,a,plane),orbit_point(~1.47,b,plane),orbit_point(~0.72,b,plane),color)
    @rings = @builder.finish(6,false)
    @rings.coverage("add",~0.5,true)
    @rings.place(0,~2.68,0)
    @rings.casts = false
    @rings.probe_visible = false
    @rings.visible = false

  -> aperture(closed)
    return if @shutter.visible == closed
    @scene.invalidate_bounds(@shutter.bounds)
    @shutter.visible = closed
    @film.reset_history

  # Twelve hanging strings carry five spinning cages apiece. Build the
  # filaments and luminous cores once. Only the outer braids turn.
  -> hang_chimes
    [-1,1].each ->(side)
      6.times ->(column)
        x = side*(~2.68+~0.17*column)
        z = -~3.15+~1.28*column
        offset = ~0.24*Math.sin(column*~1.45)
        glow = side < 0 ? @light : @blue
        bottom = ~1.64+offset
        @m.taper(x,bottom,z,~0.005,~0.005,~6.2-bottom,5,@gold)
        5.times ->(j)
          y = bottom+~0.92*j
          k = (j+column*2)%5
          scale = ~0.056+~0.018*k
          @builder.sphere(x,y,z,~0.37*scale,glow,7)
          @m.taper(x,y+~1.86*scale,z,~0.021,~0.012,~0.055,8,@gold)
          @pendants.push(@pages.instance(x,y,z,scale))
    @cables = @builder.finish(3,false)
    @cables.probe_visible = false
    @cables.local_caster = false

  -> pendants(enabled)
    return if @chimes == enabled
    hang_chimes() if enabled && @cables == nil
    @chimes = enabled
    @cables.visible = enabled
    @pendants.each ->(node) node.visible = enabled
    @film.reset_history

  -> satellites(enabled)
    if enabled && @cages.size == 0
      3.times ->(i)
        @cages.push(@pages.instance(0,0,0,~0.16+~0.044*i))
    @cages.each ->(node) node.visible = enabled
    pendants(false) if !enabled
    @satellites = enabled
    # The small reflective inlays flicker when simplified too aggressively.
    @pages.detail_guard = enabled ? ~4.0 : ~1.0
    @pages.detail_limit(@pages.capacity)

  -> pose(t,budget)
    @pages.yaw = ~0.85*Math.sin(t*@tau / 10)
    if @satellites
      @cages.each_with_index ->(node,i)
        p = Constellation.moon(t,i)
        node.place(p[0],p[1],p[2])
        node.yaw = ~0.82*Math.sin(t*~1.23+i)
    if @chimes
      @pendants.each_with_index ->(node,i)
        node.yaw = i*~0.89+t*(i%2 == 0 ? ~0.61 : -~0.44)
    start = ccall("w_tu_time")
    @pages.update(@lens,ccall("w_tu_width"),ccall("w_tu_height"),@coarse ? ~1.0e9 : ~2.5,budget)
    @page_ms = (ccall("w_tu_time")-start)*1000
    @earth.yaw = -t*@tau / 6
    @dial.pivot(0,0,0,0,0,1,t*@tau / 15)
    @moons.each_with_index ->(n,i)
      if @satellites
        p = Constellation.moon(t,i)
        n.place(p[0],p[1],p[2])
        n.yaw = p[3]
      else
        a = t*@tau*(i+2) / 10+i*~2.0944
        n.place(~2.18*Math.cos(a),~2.68+~2.18*Math.sin(a),~0.45*Math.sin(2*a)+~0.24)
        n.yaw = a

  -> draw(t,dark,eclipse = false)
    pose(t,12)
    @rings.visible = eclipse && @trails
    @rings.yaw = ~0.26*Math.sin(t*@tau / 10)
    @scene.uniform(3,"eclipse",[eclipse ? 1 : 0],true)
    @scene.uniform(5,"eclipse",[eclipse ? 1 : 0],true)
    sky = 1-~0.92*dark
    @field.sky([~0.54*sky,~0.92*sky,~1.82*sky],[~0.74*sky,~0.57*sky,~0.38*sky])
    @field.sunlight = [~1.27*sky,sky,~0.69*sky]
    @scene.night = dark
    @scene.uniform(4,"resolution",@film.viewport)
    @scene.uniform(4,"mirrored",[@film.reflections ? 1 : 0],true)
    @scene.uniform(5,"clustered",[1],true)
    @scene.uniform(5,"showClusters",[@pages.colors ? 1 : 0],true)
    track = @satellites && @pages.index_bytes > 0
    before = @pages.index_stats if track
    @film.render(t,@lens,0,0,~13.0)
    if track
      after = @pages.index_stats
      @source_ranges = after[0]-before[0]
      @index_ranges = after[1]-before[1]
      @index_upload = after[4]-before[4]

  -> close
    @scene.close
