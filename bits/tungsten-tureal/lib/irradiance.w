use path_updates
use volume_scroll
use volume_history
in Tureal

# Pack 24 horizontal slices into a six by four atlas. Probes live at
# half resolution on every axis. Fixed regions and camera-following windows share the solver.
+ Irradiance
  ro :history, :restored, :specialized, :predicted
  ro :origin, :pitch, :ms, :calls, :material_binds, :triangles, :strength, :voxels, :slices
  ro :layer_mask, :scrolled, :retained_voxels, :last_scroll
  rw :specialize, :grouped, :scrolling, :cell_culling, :scroll_paths
  ro :bounces, :passes
  rw :extended, :reuse_paths, :local_updates, :cell_visibility
  rw :timings, :cpu_timings
  ro :traces, :path_bytes, :updated_paths, :last_update, :last_change, :using_paths
  ro :zenith, :horizon
  rw :cached, :sunlight, :lamp_gain

  -> new(@handle)
    @history = VolumeHistory.new(0)
    @restored = false
    @predicted = false
    @ring = false
    @window = nil
    @grouped = true
    @specialize = true
    @scrolling = true
    @scroll_paths = true
    @cell_culling = true
    @scrolled = false
    @retained_voxels = 0
    @last_scroll = nil
    @extended = false
    @cell_visibility = true
    @reuse_paths = true
    @local_updates = true
    @timings = nil
    @cpu_timings = nil
    @updated_paths = 0
    @last_update = 0
    @last_change = nil
    @using_paths = false
    @path_style = nil
    @traces = 0
    @path_bytes = 0
    @last_style = nil
    @zenith = [~0.0,~0.0,~0.0]
    @horizon = [~0.0,~0.0,~0.0]
    @bounces = 1
    @passes = 0
    @cached = false
    @ready = false
    @active = false
    @viewer = false
    @strength = ~0.0
    @sunlight = [~1.38,~1.09,~0.72]
    @lamp_gain = ~1.0
    @triangles = 0
    @calls = 0
    @material_binds = 0
    @specialized = 0
    @voxels = 0
    @slices = 0
    @layer_mask = 0
    @ms = ~0.0
    region(0,0,0,~0.25)

  # Use exactly the same numeric representation for active and staged
  # origins. Integer and floating-point components are distinct cache keys.
  -> corner_for(x,y,z,step)
    raise "Invalid voxel spacing" if !(step >= ~0.001 && step <= 1024)
    [x-48*step,y-12*step,z-48*step]

  -> region(x,y,z,step,follow = false)
    corner = corner_for(x,y,z,step)
    return if @pitch == step && @origin == corner && follow == (@window != nil)
    window = follow ? VolumeWindow.new(corner,step) : nil
    move = nil
    if @scrolling && @cached && !@dirty && @window != nil && @pitch == step && @origin[1] == corner[1] && @patches.size == 0 && @move == nil
      move = @window.move(window)
    dirty_region() if move == nil
    @window = window
    @move = move
    @pitch = step
    @origin = corner

  -> reserve_regions(limit)
    return if @history.limit == limit
    next_history = VolumeHistory.new(limit)
    ccall("w_tu_release_regions",@handle) if @ready
    @history = next_history

  -> invalidate
    @history.clear
    dirty_region()

  -> dirty_region
    @move = nil
    @dirty = true
    @patches = {}

  # Each oblique projection moves the footprint by at most half a
  # texel. Cover both sides and include exact layer boundaries.
  -> footprint(box)
    x = [0,((box[0]-@origin[0]) / @pitch-~0.51).floor].max
    y = [0,((box[1]-@origin[1]) / @pitch-~0.01).floor].max
    z = [0,((box[2]-@origin[2]) / @pitch-~0.51).floor].max
    u = [96,((box[3]-@origin[0]) / @pitch+~0.51).floor+1].min
    v = [24,((box[4]-@origin[1]) / @pitch+~0.01).floor+1].min
    w = [96,((box[5]-@origin[2]) / @pitch+~0.51).floor+1].min
    return nil if x >= u || y >= v || z >= w
    [x,y,z,u,v,w]

  -> invalidate_bounds(box,id = nil,full = false)
    @history.invalidate_bounds(box,id,full) if @history.limit > 0
    queue_patch(box) if !@dirty

  -> queue_patch(box)
    area = footprint(box)
    return if area == nil
    # Pending edits and a simultaneous move require fresh coverage.
    if @move != nil
      dirty_region()
      return
    layer = area[1]
    while layer < area[4]
      old = @patches[layer]
      if old == nil
        @patches[layer] = [area[0],area[2],area[3],area[5]]
      else
        old[0] = [old[0],area[0]].min
        old[1] = [old[1],area[2]].min
        old[2] = [old[2],area[3]].max
        old[3] = [old[3],area[5]].max
      layer += 1

  -> gain(value)
    raise "Invalid indirect lighting gain" if !(value >= 0 && value <= 4)
    @strength = value

  -> iterations(count)
    raise "Expected one to four diffuse bounces" if type(count) != "Int" || count < 1 || count > 4
    @bounces = count

  # Radiance of the upper hemisphere, sampled only by unobstructed rays.
  -> sky(top,rim)
    [top,rim].each ->(rgb)
      raise "Expected sky RGB" if rgb.size != 3
      rgb.each ->(x) raise "Invalid sky radiance" if !(x >= 0 && x <= 32)
    @zenith = top.map ->(x) x.to_f
    @horizon = rim.map ->(x) x.to_f

  # Antipodal pairs balance the linear terms for a uniform light field.
  -> directions
    rays = []
    16.times ->(i)
      band = i / 4
      y = (band+~0.5) / 4
      r = Math.sqrt(1-y*y)
      a = (i%4)*~1.570796326795+band*~2.39996323+~0.3
      x = Math.cos(a)*r
      z = Math.sin(a)*r
      rays.push([x,y,z])
      rays.push([-x,-y,-z])
    rays

  -> all_directions
    rays = directions()
    32.times ->(i)
      y = (i+~0.5) / 16-1
      r = Math.sqrt(1-y*y)
      a = i*~2.39996323
      rays.push([Math.cos(a)*r,y,Math.sin(a)*r])
    rays

  -> path_count
    48*48*12*(@extended ? 64 : 32)

  # Render the current diffuse, normal, radiance or indirect grid.
  # A missing field is ordinary when the player disables indirect light.
  -> view(scene,x,y,width,height,channel,layers,yaw,tilt,span)
    raise "Invalid grid view" if type(channel) != "Int" || channel < 0 || channel > 3
    raise "Invalid layer count" if type(layers) != "Int" || layers < 1 || layers > 24
    raise "Invalid grid camera" if !(width >= 1 && height >= 1 && span > 0 && tilt > 0 && tilt < ~1.571)
    return false if !@active || @dirty || @move != nil || @patches.size > 0 || @strength == 0
    text = @viewer ? nil : scene.fragment_text(scene.shader_dir+"/grid.fs")
    @viewer = ccall("w_tu_grid_view",@handle,text,x,y,width,height,channel,layers,yaw,tilt,span)
    @viewer

  # Diagnostic readbacks include every surface and path outside the
  # camera. Neither belongs in the real-time render loop.
  -> surface_snapshot
    raise "No valid surface cache" if @dirty || @move != nil || @patches.size > 0
    ccall("w_tu_surface_snapshot",@handle)

  -> path_snapshot
    raise "No valid ray cache" if @path_style != @extended || @dirty || @move != nil || @patches.size > 0
    ccall("w_tu_path_snapshot",@handle)

  -> prepare(scene,dir)
    return if @ready
    scene.shader(123,nil,dir+"/trace.fs")
    scene.shader(124,nil,dir+"/radiance.fs")
    scene.shader(125,nil,dir+"/gather.fs")
    @rays = all_directions()
    @rays.each_with_index ->(d,i)
      [123,125].each ->(slot)
        scene.uniform(slot,"rays\[[i]\]",d)
    raise "Irradiance surfaces unavailable" if !ccall("w_tu_volume",@handle)
    @ready = true

  -> capture_strip(layer,r)
    @voxels += (r[2]-r[0])*(r[3]-r[1])
    [1,-1].each ->(side)
      @triangles += ccall("w_tu_slice",@handle,layer,side,r[0],r[1],r[2],r[3])

  -> exchange_region
    i = @history.select_slot(@origin,@pitch)
    return if i == nil
    hit = @history.hit(i,@origin,@pitch)
    ox = (@window.x%96+96)%96
    oz = (@window.z%96+96)%96
    if !ccall("w_tu_exchange_region",@handle,i,hit,ox,oz)
      @history.clear
      return
    @predicted = hit && @history.predicted(@origin,@pitch)
    @history.exchange(i,hit,@path_style)
    @path_style = nil
    return if !hit
    @ring = true
    @restored = true
    @move = nil
    @dirty = false
    @retained_voxels = 96*96*24
    @last_scroll = nil
    @last_change = nil
    @last_update = 0
    @history.current.changed.each ->(id,boxes)
      boxes.each ->(box) queue_patch(box)
    @path_style = @history.current.paths
    @path_bytes = @path_style == nil ? 0 : 48*48*12*(@path_style ? 64 : 32)*8

  -> record_sources(scene)
    scene.nodes.each ->(node)
      node.voxelize if node.visible && node.casts && node.local_caster && !node.animated_caster?() && node.pose == nil

  # Advance one batch between rendering the scene and drawing the HUD.
  # The caller can select alternate immutable meshes for the destination
  # while this runs. The live visit counters describe only the active view.
  -> prefetch(scene,job)
    return false if job == nil || job != @history.staging || job.extended != @extended
    return false if !@active || !@ring || !@cached || !@using_paths || @window == nil
    return false if @dirty || @move != nil || @patches.size > 0
    dest = job.record
    target = VolumeWindow.new(dest.origin,dest.step)
    return false if !target.aligned
    ox = (target.x%96+96)%96
    oz = (target.z%96+96)%96
    trace = job.batch == 8
    return false if !ccall("w_tu_exchange_region",@handle,job.slot,trace,ox,oz)
    complete = false
    begin
      if trace
        # Ray intersections depend on geometry. Sunlight and local lamps
        # stay live and all diffuse bounces run at the time of the cut.
        scene.uniform(123,"extended",[@extended ? 1 : 0],true)
        complete = ccall("w_tu_paths",@handle,true,true,nil)
      elsif ccall("w_tu_scroll",@handle,scene.shader_dir+"/scroll.fs")
        p = dest.origin
        ccall("w_tu_volume_region",@handle,p[0],p[1],p[2],dest.step,@strength)
        ccall("w_tu_slices",@handle,scene.instancing,false,true,ox,oz,@cell_culling,@grouped,@specialize,job.batch == 0)
        begin
          record_sources(scene)
          count = 0
          job.layers.each ->(layer)
            [1,-1].each ->(side)
              count += ccall("w_tu_slice",@handle,layer,side,0,0,96,96)
          count += ccall("w_tu_surface_flush",@handle) if @grouped
          job.advance(ccall("w_tu_calls",@handle),count)
          complete = true
        ensure
          ccall("w_tu_slices_end",@handle,false)
    ensure
      # Only tracing borrowed the shared logical atlas. Restore it from
      # the original ring before any debug view, readback or later pass.
      ccall("w_tu_volume_region",@handle,@origin[0],@origin[1],@origin[2],@pitch,@strength)
      ccall("w_tu_exchange_region",@handle,job.slot,trace,(@window.x%96+96)%96,(@window.z%96+96)%96)
      @history.cancel if !complete
    @history.publish(@extended) if trace && complete
    complete

  -> capture(scene,dir)
    @path_style = nil
    full = @dirty || !@cached
    # Leave the whole atlas dirty on a failed or interrupted capture.
    # Its ring must never be archived while the capture is incomplete.
    @history.forget_current
    @dirty = true
    ring = @window != nil && @window.aligned && ccall("w_tu_scroll",@handle,dir+"/scroll.fs")
    full = true if @ring != ring || (@move != nil && !ring)
    @ring = ring
    @scrolled = !full && @move != nil
    ox = ring ? (@window.x%96+96)%96 : 0
    oz = ring ? (@window.z%96+96)%96 : 0
    ccall("w_tu_slices",@handle,scene.instancing,!full,ring,ox,oz,@cell_culling,@grouped,@specialize,full)
    begin
      record_sources(scene)
      24.times ->(layer)
        r = full ? [0,0,96,96] : @patches[layer]
        if r != nil || @scrolled
          @slices += 1
          @layer_mask = @layer_mask | (1 << layer)
          if @scrolled
            @move.strips.each ->(strip) capture_strip(layer,strip)
          else
            capture_strip(layer,r)
      @triangles += ccall("w_tu_surface_flush",@handle) if @grouped
      @calls = ccall("w_tu_calls",@handle)
      @specialized = ccall("w_tu_specialized",@handle)
    ensure
      @material_binds = ccall("w_tu_slices_end",@handle,true)
    @retained_voxels = 96*96*24-@voxels if @scrolled || @restored
    @last_scroll = @scrolled ? @move : nil
    @move = nil
    @patches = {}
    @dirty = false
    if @history.limit > 0
      if @ring && @cached
        @history.record(@origin,@pitch)
      else
        @history.clear

  # Take CPU samples on both sides of a synchronization point. This
  # separates thread work in the pass from driver work inside glFinish.
  -> checkpoint
    @cpu_timings.push(ccall("w_tu_thread_time")) if @cpu_timings != nil
    @timings.push(ccall("w_tu_fence_time"))
    @cpu_timings.push(ccall("w_tu_thread_time")) if @cpu_timings != nil

  -> render(scene,dir,enabled)
    # A cached room capture includes the indirect term of its materials.
    # Changing the solver or its sky must refresh those six views too.
    if scene.reflection.enabled
      style = [enabled,@strength,@extended,@bounces,@zenith,@horizon,@cell_visibility]
      scene.reflection.invalidate if @last_style != style
      @last_style = style
    @restored = false
    @predicted = false
    @scrolled = false
    @retained_voxels = 0
    @passes = 0
    @traces = 0
    @updated_paths = 0
    @using_paths = false
    @triangles = 0
    @calls = 0
    @material_binds = 0
    @specialized = 0
    @voxels = 0
    @slices = 0
    @layer_mask = 0
    @ms = ~0.0
    if !enabled || @strength == 0 || scene.channel_view != 0
      ccall("w_tu_volume_region",@handle,0,0,0,0,0) if @active
      @active = false
      return
    start = ccall("w_tu_time")
    prepare(scene,dir)
    @active = true
    ccall("w_tu_volume_region",@handle,@origin[0],@origin[1],@origin[2],@pitch,@strength)
    ccall("w_tu_visibility",@handle,@extended,@cell_visibility)
    scene.uniform(125,"extended",[@extended ? 1 : 0],true)
    scene.uniform(125,"zenith",@zenith)
    scene.uniform(125,"horizon",@horizon)
    reuse = @reuse_paths && (@cached || @bounces > 1)
    # Project while the old cache and the exact scissor bounds are still
    # available. Capture invalidates the old paths until the update succeeds.
    checkpoint() if @timings != nil
    if @cached && @history.limit > 0 && @window != nil && @window.aligned
      exchange_region() if @dirty || (@move != nil && @history.predicted(@origin,@pitch))
    change = nil
    move = @move
    if reuse && @local_updates && @cached && !@dirty && @path_style == @extended
      if @patches.size > 0
        change = PathUpdates.new(@patches,@rays,@extended)
      elsif move != nil && @scroll_paths
        change = PathUpdates.new({},@rays,@extended,move)
    @timings.push(ccall("w_tu_time")) if @timings != nil
    capture(scene,dir) if @dirty || !@cached || @move != nil || @patches.size > 0
    checkpoint() if @timings != nil
    refresh = reuse && @path_style != @extended
    scene.uniform(123,"extended",[@extended ? 1 : 0],true) if refresh
    shifted = false
    # Allocation fallback can force a full capture even on a local edit.
    change = nil if @voxels == 96*96*24
    if change != nil && change.retained != nil
      shifted = @scrolled && ccall("w_tu_scroll_paths",@handle,move.dx,move.dz,change.retained)
      change = nil if !shifted
    rectangles = change == nil ? nil : change.rectangles
    if !ccall("w_tu_paths",@handle,reuse,refresh && !shifted,rectangles)
      reuse = false
      @path_style = nil
    @using_paths = reuse
    if reuse && refresh
      @path_style = @extended
      @path_bytes = path_count()*8
      @updated_paths = change == nil ? path_count() : change.entries
      @last_update = @updated_paths
      @last_change = change
    @traces = reuse ? (@updated_paths > 0 ? 1 : 0) : @bounces
    checkpoint() if @timings != nil
    scene.uniform(125,"reusePaths",[reuse ? 1 : 0],true)
    # Geometry is independent of daylight, colored lamps and the camera.
    # Start from direct light every frame, even when surfaces are cached.
    scene.uniform(124,"sunlight",@sunlight)
    scene.bind_clouds(124)
    scene.uniform(124,"lampGain",[@lamp_gain])
    s = scene.sun
    ccall("w_tu_bind",@handle,124,0,s[0],s[1],s[2],scene.sea_level,0,scene.night,scene.lights.size)
    @bounces.times ->(i)
      scene.uniform(124,"reuseField",[i == 0 ? 0 : 1],true)
      ccall("w_tu_transport",@handle)
      @passes += 1
    checkpoint() if @timings != nil
    @ms = (ccall("w_tu_time")-start)*1000
