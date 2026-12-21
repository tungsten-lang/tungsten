use lens
use dynamic_resolution
use world_air
in Tureal

# One shared sun pass, an optional mirrored view, then an HDR color pass.
# Perspective fragments return linear radiance. Orbit keeps the chart's
# display RGB convention. The display pass adapts its transfer function to
# the projection. Slots 122, 126 and 127 belong to this effect.
+ Film
  rw :reflections, :bloom, :shafts, :shadows, :exposure, :contact
  ro :reflected, :mirror_calls, :mirror_reused, :width, :height
  ro :mirror_ms, :post_ms
  ro :samples, :temporal
  rw :air_split
  ro :air_tile, :air_gain, :air_width, :air_height
  ro :air_orders, :air_albedo, :scatter_width, :scatter_height
  rw :scatter_split, :scatter_only
  ro :world_air
  rw :world_split, :air_walls
  ro :percent, :raster_width, :raster_height
  ro :mirror_divisor, :mirror_width, :mirror_height, :target_budget
  ro :grid, :reconstruction, :surface_history, :weighted_history
  # moving counts submissions before grouping, motion_calls after it.
  ro :motion, :moving, :motion_calls
  rw :reactive
  # Optional list of synchronized pass boundaries for offline profiling.
  rw :timings
  # Optional upload and completion measurements for velocity replay.
  rw :direct_velocity, :batch_velocity, :motion_timings
  rw :aligned_history, :reuse_velocity

  -> new(@scene,@handle,dir)
    @directory = dir
    @timings = nil
    @direct_velocity = true
    @batch_velocity = true
    @motion_calls = 0
    @motion_timings = nil
    @air_ready = false
    @volume_ready = false
    @transport_ready = false
    @air_orders = 1
    @air_albedo = ~0.9
    @scatter_split = ~0.0
    @scatter_only = false
    @world_air = nil
    @world_split = ~1.0
    @air_walls = true
    @scatter_width = 0
    @scatter_height = 0
    @air_split = ~0.0
    @air_tile = 0
    @air_gain = ~1.0
    @air_width = 0
    @air_height = 0
    @fog = [0,0,1,1]
    @occlusion = [1,0]
    @temporal = false
    @grid = 1
    @reconstruction = true
    @surface_history = true
    @weighted_history = true
    @aligned_history = true
    @reuse_velocity = true
    @motion = 1
    @reactive = true
    @moving = 0
    reset_history()
    @reflections = false
    @bloom = true
    @shafts = true
    @contact = ~0.0
    @mirror_ms = ~0.0
    @post_ms = ~0.0
    @shadows = true
    @exposure = ~1.0
    @reflected = 0
    @mirror_calls = 0
    @mirror_reused = 0
    @width = 0
    @height = 0
    @percent = 100
    @mirror_divisor = 2
    @target_budget = 64*1024*1024
    @adaptive = nil
    @rescale = false
    @raster_width = 0
    @raster_height = 0
    raise "Cannot load bloom shader" if !ccall("w_tu_screen_shader",@handle,126,dir+"/bloom.fs")
    raise "Cannot load display shader" if !ccall("w_tu_screen_shader",@handle,127,dir+"/display.fs")

  -> reset_history
    @display_source = nil
    @samples = 0
    @phase = 0
    @previous = nil

  # Extinction per world unit at the base, then an exponential falloff.
  -> mist(density,base = ~0.0,falloff = ~10.0,reach = ~120.0)
    raise "Invalid mist" if !(density >= 0 && falloff > 0 && reach > 0)
    next_fog = [density,base,falloff,reach]
    reset_history() if @fog != next_fog
    @fog = next_fog

  # Camera froxels integrate all the way to the mist limit. A zero
  # tile size restores the full-resolution directional ray march.
  -> volumetrics(tile = 12,gain = ~1.0)
    raise "Invalid volume tile" if type(tile) != "Int" || (tile != 0 && (tile < 8 || tile > 64))
    raise "Invalid volume gain" if !(gain >= 0 && gain <= 64)
    return if @air_tile == tile && @air_gain == gain
    @air_tile = tile
    @air_gain = gain
    reset_history()

  # Order one is the directional single-scattering solution. Each
  # subsequent order returns a fraction of the incident diffuse flux.
  -> scattering(orders = 3,albedo = ~0.9)
    raise "Expected 1 to 6 scattering orders" if type(orders) != "Int" || orders < 1 || orders > 6
    raise "Expected scattering albedo from 0 to 1" if !(albedo >= 0 && albedo <= 1)
    return if @air_orders == orders && @air_albedo == albedo
    @air_orders = orders
    @air_albedo = albedo
    reset_history()

  # Origin is the lower XYZ corner of a 64 x 32 x 64 world volume.
  # The first order stays on the high-resolution camera grid.
  -> world_volume(x,y,z,pitch,blockers = [],moving = [])
    volume = @world_air == nil ? WorldAir.new(@scene,@handle,@directory) : @world_air
    volume.configure(x,y,z,pitch,blockers,moving)
    @world_air = volume
    @world_split = ~0.0
    reset_history()

  -> inject_air(lens,orders,world)
    if !@volume_ready
      source = @scene.fragment_text(@directory+"/air_inject.fs")
      raise "Cannot compile volumetric lighting" if !ccall("w_tu_air_programs",@handle,source,@directory+"/air_scan.fs")
      @volume_ready = true
    # Cap the two RGBA16F atlases at 240 x 135 x 64 cells each.
    step = [@air_tile,(@raster_width+239) / 240,(@raster_height+134) / 135].max
    @air_width = (@raster_width+step-1) / step
    @air_height = (@raster_height+step-1) / step
    [9,10].each ->(id)
      raise "Cannot allocate air volume" if !ccall("w_tu_target",@handle,id,@air_width*8,@air_height*8)
    if world < 1
      @world_air.update(lens)
      @world_air.solve(@fog,@air_gain,@shadows && @shafts,orders,@air_albedo,@air_walls)
      orders = 1 if world <= @scatter_split
    if orders > 1
      if !@transport_ready
        raise "Cannot compile atmospheric transport" if !ccall("w_tu_air_transport",@handle,@directory+"/air_transport.fs")
        @transport_ready = true
      @scatter_width = (@air_width+2) / 3
      @scatter_height = (@air_height+2) / 3
      [11,12,13].each ->(id)
        raise "Cannot allocate scattering volume" if !ccall("w_tu_target",@handle,id,@scatter_width*8,@scatter_height*4)
    sun = @scene.sun
    raise "Cannot integrate air volume" if !ccall("w_tu_air_grid",@handle,@scene.lights.size,sun[0],sun[1],sun[2],@scene.night,@shadows && @shafts,@fog[0],@fog[1],@fog[2],@fog[3],@air_gain,
      orders,@air_albedo,Math.tan(lens.fov*~0.00872664626),world,@scatter_only,@air_walls)

  -> occlusion(radius,strength)
    raise "Invalid occlusion" if !(radius > 0 && strength >= 0)
    next_ao = [radius,strength]
    reset_history() if @occlusion != next_ao
    @occlusion = next_ao

  # Perspective only. Resolve in HDR before temporal accumulation so the
  # camera and object vectors also stabilize the rotating sample pattern.
  -> aerial(lens)
    if !@air_ready
      raise "Cannot load aerial shader" if !ccall("w_tu_screen_shader",@handle,122,@directory+"/aerial.fs")
      @air_ready = true
    raise "Cannot allocate aerial surface" if !ccall("w_tu_target",@handle,8,@raster_width,@raster_height)
    volume = @air_tile > 0 && @fog[0] > 0 && @air_split < 1
    multiple = volume && @air_orders > 1 && @air_albedo > 0 && @scatter_split < 1
    world = multiple && @world_air != nil ? [@world_split,@scatter_split].max : ~1.0
    inject_air(lens,multiple ? @air_orders : 1,world) if volume
    @scene.uniform(122,"worldStart",[world])
    @scene.uniform(122,"scatterSplit",[multiple ? @scatter_split : ~1.0])
    @scene.uniform(122,"scatterOnly",[@scatter_only ? 1 : 0],true)
    @scene.uniform(122,"airSplit",[@air_split])
    @scene.uniform(122,"useAirGrid",[volume ? 1 : 0],true)
    @scene.uniform(122,"fog",@fog)
    pixels = @raster_height / (2*Math.tan(lens.fov*~0.00872664626))
    @scene.uniform(122,"contact",[@occlusion[0],@occlusion[1],pixels,@temporal ? @phase : 0])
    @scene.uniform(122,"sun",@scene.sun)
    @scene.uniform(122,"light",[@scene.night,@shadows && @shafts ? 1 : 0])
    ccall("w_tu_target_begin",@handle,8,@width,@height)
    begin
      ccall("w_tu_blit",@handle,122,1,@raster_width,@raster_height)
      @scene.finish_layers(@fog[3])
    ensure
      ccall("w_tu_target_end")
    8

  # 0 camera only, 1 object motion, 2 velocity view, 3 reactive mask.
  -> velocity(mode)
    raise "Unknown velocity mode" if ![0,1,2,3].include?(mode)
    return if mode == @motion
    @motion = mode
    reset_history()

  -> antialias(enabled)
    return if @temporal == enabled
    if enabled
      vertex = @scene.vertex_source(@directory+"/velocity.vs")
      raise "Cannot load motion shaders" if !ccall("w_tu_motion_shader",@handle,vertex,@directory+"/velocity.fs")
      raise "Cannot load temporal shader" if !ccall("w_tu_temporal_shader",@handle,@directory+"/temporal.fs",false)
    @temporal = enabled
    reset_history()
    @width = 0

  -> reconstruct(enabled)
    return if @reconstruction == enabled
    @reconstruction = enabled
    reset_history()

  # Limit reuse to the previous samples belonging to the visible surface.
  -> history_filter(enabled,weighted = true)
    return if @surface_history == enabled && @weighted_history == weighted
    @surface_history = enabled
    @weighted_history = weighted
    reset_history()

  # Offline main-camera integration. An odd grid leaves the final depth
  # and projection at the center for display effects and picking.
  -> supersample(side)
    raise "Expected a 1, 3, 5 or 7 wide sampling grid" if type(side) != "Int" || ![1,3,5,7].include?(side)
    return if side == @grid
    if side > 1
      raise "Cannot load integration shader" if !ccall("w_tu_temporal_shader",@handle,@directory+"/temporal.fs",false)
    @grid = side
    reset_history()
    @width = 0

  # Display, HUD, photo export and temporal history keep their full
  # dimensions. The raster percentage applies to the scene and its
  # dependent buffers. A scale change starts a fresh motion sequence.
  -> automatic?
    @adaptive != nil

  -> scale_mode
    return @percent if @adaptive == nil
    @adaptive.fast ? -1 : 0

  # Automatic resolution revisits a handful of sizes. Keep the reserve
  # local to this scene and release it when returning to a fixed size.
  -> reserve_targets(bytes)
    raise "Invalid target reserve" if type(bytes) != "Int" || bytes < 0 || bytes > 1073741824
    @target_budget = bytes
    ccall("w_tu_target_limit",@handle,automatic?() ? bytes : 0)

  -> reserved_bytes
    ccall("w_tu_target_bytes",@handle)

  -> target_hits
    ccall("w_tu_target_hits",@handle)

  -> target_allocations
    ccall("w_tu_target_allocations",@handle)

  -> mirror_scale(divisor)
    raise "Expected mirror divisor 1, 2 or 4" if type(divisor) != "Int" || ![1,2,4].include?(divisor)
    return if divisor == @mirror_divisor
    @mirror_divisor = divisor
    @rescale = true
    reset_history()

  -> render_scale(percent)
    raise "Expected Fast (-1), Auto (0) or 50 to 100 percent" if type(percent) != "Int" || (percent != 0 && percent != -1 && (percent < 50 || percent > 100))
    if percent <= 0
      return if @adaptive != nil && @adaptive.fast == (percent == -1)
      @adaptive = DynamicResolution.new(percent == -1)
      ccall("w_tu_target_limit",@handle,@target_budget)
      percent = @adaptive.percent
    else
      ccall("w_tu_target_limit",@handle,0) if @adaptive != nil
      @adaptive = nil
    return if percent == @percent
    @percent = percent
    @rescale = false
    @width = 0
    reset_history()

  # Only the internal raster changes. History, motion transforms and
  # reprojection coordinates remain on the same output pixel lattice.
  -> frame_time(ms,pending = -1)
    return if @adaptive == nil || @grid > 1
    @adaptive.observe(ms,pending)
    if @percent != @adaptive.percent
      @percent = @adaptive.percent
      @rescale = true

  # For materials which use fragment coordinates to read the mirror.
  -> viewport
    resize(ccall("w_tu_width"),ccall("w_tu_height"))
    [@raster_width,@raster_height]

  -> resize(w,h)
    same_output = @width == w && @height == h
    return if same_output && !@rescale
    raise "Invalid display size" if w < 1 || h < 1
    pct = @grid == 1 ? @percent : 100
    rwid = [1,(w*pct+50) / 100].max
    rht = [1,(h*pct+50) / 100].max
    if @temporal && pct < 100
      raise "Cannot load upscaling shader" if !ccall("w_tu_temporal_shader",@handle,@directory+"/temporal.fs",true)
    [@mirror_divisor,1,4,4].each_with_index ->(d,index)
      x = index < 2 ? rwid : w
      y = index < 2 ? rht : h
      raise "Cannot allocate HDR surface [index]" if !ccall("w_tu_target",@handle,index,(x+d-1) / d,(y+d-1) / d)
    if @temporal || @grid > 1
      [4,5].each ->(index)
        raise "Cannot allocate temporal surface" if !ccall("w_tu_target",@handle,index,w,h)
      if @temporal && @grid == 1
        raise "Cannot allocate velocity surface" if !ccall("w_tu_target",@handle,6,rwid,rht)
    reset_history() if !same_output
    @rescale = false
    @raster_width = rwid
    @raster_height = rht
    @mirror_width = (rwid+@mirror_divisor-1) / @mirror_divisor
    @mirror_height = (rht+@mirror_divisor-1) / @mirror_divisor
    @width = w
    @height = h

  -> expose(index,time,lens)
    ccall("w_tu_target_begin",@handle,index,@width,@height)
    begin
      # Resolve each transmitting surface at its own depth when the
      # full frame shares one integrated camera volume. Comparison
      # wipes and the separate camera scatter pass keep their own path.
      layers = index == 1 && lens != @scene.camera && @scene.channel_view == 0 &&
        @air_tile > 0 && @fog[0] > 0 && @air_split == 0 && !@scatter_only &&
        (@air_orders == 1 || @air_albedo == 0 || @scatter_split == 1 ||
          (@world_air != nil && @world_split == 0 && @scatter_split == 0))
      @scene.view(time,lens,index == 0,layers)
    ensure
      ccall("w_tu_target_end")

  -> vector(x,y)
    return nil if !@temporal || @motion == 0 || @samples == 0 || @moving == 0
    ccall("w_tu_flow",@handle,x,y,@width,@height)

  # Repeat the display pass while the scene is paused. Preserve the
  # resolved HDR frame, jitter, bloom and the last measured velocity.
  -> redisplay
    return false if @display_source == nil
    return false if @width != ccall("w_tu_width") || @height != ccall("w_tu_height")
    ccall("w_tu_blit",@handle,127,@display_source,@width,@height)
    true

  # Examine orthographic color before display effects. Coordinates
  # refer to the same display rectangle at every raster scale.
  -> loupe(resolved,sx,sy,w,h,x,y,zoom)
    return false if !@chart_view || !@temporal || @samples == 0 || @grid != 1
    return false if @width != ccall("w_tu_width") || @height != ccall("w_tu_height")
    raise "Invalid loupe" if sx < 0 || sy < 0 || w <= 0 || h <= 0 || sx+w > @width || sy+h > @height || zoom < 1
    ccall("w_tu_loupe",@handle,@directory+"/loupe.fs",resolved ? @display_source : 1,sx,sy,w,h,x,y,zoom,@width,@height)

  # Show the HDR reflection camera upright before wave distortion.
  -> mirror_view(fraction = ~0.5)
    return false if !@reflections || !@chart_view || @display_source == nil
    return false if @width != ccall("w_tu_width") || @height != ccall("w_tu_height")
    raise "Invalid mirror fraction" if !(fraction > 0 && fraction <= 1)
    ccall("w_tu_loupe",@handle,@directory+"/loupe.fs",0,0,0,(@width*fraction).round,@height,0,0,1,@width,@height)

  # Inspect the left fraction of the completed frame without switching
  # the temporal pass into diagnostic mode or resetting history.
  -> flow_view(fraction = ~0.5,gain = ~1.0)
    return false if !@temporal || @grid != 1 || @motion == 0 || @samples == 0 || fraction == 0
    raise "Invalid motion view" if !(fraction > 0 && fraction <= 1 && gain > 0 && gain <= 100)
    ccall("w_tu_flow_view",@handle,@directory+"/flow.fs",@width,@height,fraction,gain)

  # Replay the resolve into the display only, with weight in false color.
  -> history_view(fraction = ~0.5)
    return false if !@temporal || @grid != 1 || @motion > 1 || @samples == 0 || fraction == 0
    return false if @width != ccall("w_tu_width") || @height != ccall("w_tu_height")
    raise "Invalid history view" if !(fraction > 0 && fraction <= 1)
    ccall("w_tu_history_view",@handle,fraction)

  -> history_snapshot
    return nil if !@temporal || @grid != 1 || @samples < 2
    [4,5].map ->(id) ccall("w_tu_view_snapshot",@handle,id)

  # Read these immediately after the frame. The window shares one sun
  # target between scenes. No readbacks are part of normal rendering.
  -> view_snapshot
    planes = [-1,0,1]
    planes.push(6) if @temporal && @moving > 0
    planes.map ->(id) ccall("w_tu_view_snapshot",@handle,id)

  -> filter(src,dest,axis)
    @scene.uniform(126,"axis",axis)
    ccall("w_tu_target_begin",@handle,dest,@width,@height)
    begin
      ccall("w_tu_blit",@handle,126,src,(@width+3) / 4,(@height+3) / 4)
    ensure
      ccall("w_tu_target_end")

  # Eight centered Halton (2,3) samples. A cut starts from an unjittered
  # reference. Never shift the sun, probe or planar reflection cameras.
  -> sample_camera(lens,ortho)
    pose = ortho ? [lens.x,0,lens.z,lens.yaw,lens.pitch,0,lens.span] : [lens.x,lens.y,lens.z,lens.tx,lens.ty,lens.tz,lens.fov]
    if @previous != nil
      delta = 0
      7.times ->(i) delta += (pose[i]-@previous[i]).abs
      reset_history() if delta > ~3.0 || @ortho != ortho || @channel != @scene.channel_view
    @previous = pose
    @ortho = ortho
    @channel = @scene.channel_view
    if @samples > 0
      x = [1,-7,9,-11,5,-3,13,-13][@phase] / ~32.0
      y = [-3,3,-7,-1,5,-5,1,7][@phase] / ~18.0
      ccall("w_tu_jitter",@handle,2*x / @raster_width,2*y / @raster_height)

  # The scene, time, mesh selection, lights and reflections are shared.
  # Accumulate the HDR color samples in alternating history targets. The
  # first weight is zero, so no previous view can enter the reference.
  -> integrate(time,lens,air)
    n = @grid*@grid
    dest = 4
    n.times ->(i)
      k = (i+n / 2+1)%n
      x = (k%@grid-@grid / 2) / @grid.to_f
      y = (k / @grid-@grid / 2) / @grid.to_f
      ccall("w_tu_jitter",@handle,2*x / @width,2*y / @height)
      expose(1,time,lens)
      src = air ? aerial(lens) : 1
      dest = 4+i%2
      ccall("w_tu_temporal",@handle,dest,i / (i+~1.0),-1,src,0)
    dest

  -> render(time,lens,cx,cz,span)
    resize(ccall("w_tu_width"),ccall("w_tu_height"))
    ortho = lens == @scene.camera
    @world_air.prepare_shadows(time) if @world_air != nil
    @scene.depth(cx,cz,span,!ortho,@shadows,time)
    @timings.push(ccall("w_tu_fence_time")) if @timings != nil
    @reflected = 0
    @mirror_calls = 0
    @mirror_reused = 0
    @mirror_ms = ~0.0
    if @reflections
      expose(0,time,lens.reflected(@scene.sea_level))
      @reflected = @scene.submitted
      @mirror_calls = @scene.calls
      @mirror_reused = @scene.reused
      @mirror_ms = @scene.color_ms
    @timings.push(ccall("w_tu_fence_time")) if @timings != nil
    if @temporal && @grid == 1
      sample_camera(lens,ortho)
      ccall("w_tu_motion_begin",@handle,@samples == 0,time,@reactive || @motion == 3) if @motion > 0
    expose(1,time,lens) if @grid == 1
    @timings.push(ccall("w_tu_fence_time")) if @timings != nil
    started = ccall("w_tu_time")
    air = !ortho && (@fog[0] > 0 || @occlusion[1] > 0) && @scene.channel_view == 0
    src = @grid > 1 ? integrate(time,lens,air) : (air ? aerial(lens) : 1)
    @timings.push(ccall("w_tu_fence_time")) if @timings != nil
    @moving = 0
    @motion_calls = 0
    if @temporal && @grid == 1
      if @motion > 0
        start = ccall("w_tu_fence_time") if @motion_timings != nil
        @moving = ccall("w_tu_motion_end",@handle,@direct_velocity,@batch_velocity,@reuse_velocity)
        @motion_calls = ccall("w_tu_motion_calls",@handle)
        if @motion_timings != nil
          cpu = ccall("w_tu_time")
          finish = ccall("w_tu_fence_time")
          @motion_timings.push([@motion_calls,(cpu-start)*1000,(finish-start)*1000])
      dest = @samples == 0 ? 4 : 5-@phase%2
      filter_mode = @reconstruction ? (@surface_history ? 2 : 1) : 0
      if filter_mode == 2 && @weighted_history && @percent == 100
        filter_mode = @aligned_history ? 4 : 3
      ccall("w_tu_temporal",@handle,dest,@samples / (@samples+~1.0),@motion,src,filter_mode)
      src = dest
      @phase = (@phase+1)%8 if @samples > 0
      @samples += 1 if @samples < 9
    @timings.push(ccall("w_tu_fence_time")) if @timings != nil
    if @bloom
      filter(src,2,[0,0])
      filter(2,3,[1,0])
      filter(3,2,[0,1])
    shafts = @shafts && @shadows && !(air && @fog[0] > 0)
    @scene.uniform(127,"settings",[@exposure,@bloom ? 1 : 0,shafts ? 1 : 0,@scene.night])
    @scene.uniform(127,"sun",@scene.sun)
    @scene.uniform(127,"chart",[ortho ? @scene.camera.span : 0,@contact])
    @display_source = src
    @chart_view = ortho
    ccall("w_tu_blit",@handle,127,src,@width,@height)
    @post_ms = (ccall("w_tu_time")-started)*1000
