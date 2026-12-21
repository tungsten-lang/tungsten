in Tureal

# A moving window of the world lattice. Only the lighting and its
# coverage are view-dependent in extent. Cell centers never rotate.
+ WorldAir
  ro :region, :solves, :reused, :revision
  ro :lead, :shifts, :bakes, :updates
  ro :directions, :footprint
  rw :cached, :padded, :selective_shadows, :gpu_skins

  -> new(@scene,@handle,directory)
    @directory = directory
    @gpu_skins = true
    @gpu_active = false
    @initialized = false
    source = @scene.fragment_text(directory+"/air_world.fs")
    @slice_path = directory+"/air_slice.fs"
    @rgb_ready = false
    @rgb_source = source.split("// TUREAL_FILTERS").join("#define TUREAL_FILTERS 1")
    raise "Cannot load world transport" if !ccall("w_tu_world_program",@handle,source,false)
    [14,15,16].each ->(id)
      raise "Cannot allocate world volume" if !ccall("w_tu_target",@handle,id,512,256)
    @cached = true
    @directions = 6
    @footprint = false
    @selective_shadows = true
    @boxes = []
    @time = ~0.0
    @padded = true
    @lead = nil
    @shifts = 0
    @bakes = 0
    @updates = 0
    @mask = u8[64*32*64*6]
    @scratch = u8[64*32*64*6]
    @solves = 0
    @revision = 0
    @reused = false
    @key = nil

  -> angular_samples(count,spread = true)
    raise "Choose 6 or 26 transport directions" if type(count) != "Int" || (count != 6 && count != 26)
    if count == 26 && !ccall("w_tu_target",@handle,17,512,256)
      raise "Cannot allocate diagonal connections"
    if count == 26 && spread
      [18,19].each ->(id)
        raise "Cannot allocate angular footprint" if !ccall("w_tu_target",@handle,id,512,256)
    @footprint = count == 26 && spread
    @directions = count

  -> configure(x,y,z,pitch,blockers,moving)
    raise "Invalid world air pitch" if !(pitch >= ~0.001 && pitch <= 1024)
    @home = [x,y,z,pitch]
    @static = []
    @moving = moving.dup
    # An alpha map can change while the mesh stays still.
    blockers.each ->(node)
      if node.gpu_coverage?(true)
        @moving.push(node)
      else
        @static.push(node)
    @gpu_active = false
    @rigid = nil
    @lead = nil
    @offset = nil
    @base = nil
    @previous = nil
    @poses = nil
    @prepared = nil
    update(nil)

  # Lead is a distance along the view ray, in world units. A nil lead
  # restores the configured bounds. Always derive from the original
  # lattice to avoid drift after a round trip or a long camera flight.
  -> follow(lead = ~12.0)
    raise "Invalid world air lead" if lead != nil && !(lead >= 0 && lead <= @home[3]*32)
    return if @lead == lead
    @lead = lead
    @offset = nil
    @base = nil

  -> window(lens)
    return [0,0,0] if @lead == nil
    x = lens.tx-lens.x
    y = lens.ty-lens.y
    z = lens.tz-lens.z
    k = @lead / Math.sqrt(x*x+y*y+z*z)
    pitch = @home[3]
    [((lens.x+x*k-@home[0]) / pitch).round-32,
      ((lens.y+y*k-@home[1]) / pitch).round-16,
      ((lens.z+z*k-@home[2]) / pitch).round-32]

  -> bounds(offset)
    p = @home[3]
    [@home[0]+offset[0]*p,@home[1]+offset[1]*p,@home[2]+offset[2]*p,p]

  # The direct shadow pass runs before the volume solve. Invalidate it
  # on both ends of a move, even in a camera-only comparison. A blocker
  # used exclusively for transport leaves the shadow caches intact.
  -> prepare_shadows(time)
    @time = time
    @prepared = @moving.map ->(node) node.air_pose(time)
    casters = []
    @moving.each_with_index ->(node,i)
      casters.push([node,@prepared[i],node.local_caster]) if @prepared[i] != nil && node.casts
    if @casters != casters
      boxes = @selective_shadows ? [] : nil
      casters.each ->(item)
        # The sun also sees casters that are excluded from lamp faces.
        if boxes != nil
          parts = item[0].air_boxes
          boxes = parts == nil || boxes.size+parts.size > 32 ? nil : boxes+parts
      @scene.invalidate_casters(@boxes,boxes) if @casters != nil || casters.size > 0
      @boxes = boxes
      @casters = casters

  # Explicit diagnostic only. Rendering never asks the GPU for a count.
  -> blocked
    @gpu_active ? ccall("w_tu_air_blocked",@handle) : @blocked

  -> gpu_draws
    ccall("w_tu_air_draws",@handle)

  -> mask_uploads
    ccall("w_tu_air_uploads",@handle)

  -> rasterize(nodes,region,upload)
    if !@initialized
      @initialized = ccall("w_tu_coverage_init",@handle,@scene.air_vertex(nil),File.read(@directory+"/air_pose.fs"),
        File.read(@directory+"/air_cover.vs"),File.read(@directory+"/air_cover.fs"),File.read(@directory+"/air_resolve.fs"))
      raise "Cannot initialize GPU fog coverage" if !@initialized
    colored = nodes.any?(->(node) node.transmission && node.optics != nil)
    if colored && !@rgb_ready
      @rgb_ready = ccall("w_tu_world_program",@handle,@rgb_source,true)
      raise "Cannot load RGB transport" if !@rgb_ready
    raise "Cannot start GPU coverage" if !ccall("w_tu_coverage_begin",@handle,upload ? @mask : nil,colored)
    begin
      nodes.each ->(node) node.block_air(@scene,nil,region,@time)
    ensure
      raise "Cannot resolve GPU coverage" if !ccall("w_tu_coverage_end",@handle)

  # Start from the same immutable coverage each frame. A moving object
  # can uncover a second object or leave the box altogether.
  -> update(lens)
    offset = window(lens)
    poses = @prepared
    poses = @moving.map(->(node) node.air_pose(@time)) if poses == nil
    pad = @lead == nil || !@padded ? 0 : 8
    return if offset == @offset && poses == @poses && @pad == pad && @last_skins == @gpu_skins
    region = bounds(offset)
    rebuild = @base == nil || @pad != pad
    if !rebuild
      3.times ->(i)
        rebuild = true if (offset[i]-@center[i]).abs > pad
    if rebuild
      base = pad == 0 ? u8[64*32*64*6] : u8[80*48*80*6]
      start = bounds([offset[0]-pad,offset[1]-pad,offset[2]-pad])
      @static.each ->(node) node.block_air(@scene,base,start)
      @base = base
      @pad = pad
      @center = offset
      @bakes += 1
    gpu = []
    rigid = []
    @moving.each_with_index ->(node,i)
      if poses[i] != nil
        if node.gpu_coverage?(@gpu_skins)
          gpu.push(node)
        else
          rigid.push([node,poses[i]])
    active = gpu.size > 0
    upload = rebuild || offset != @offset || rigid != @rigid || active != @gpu_active
    blocked = -2
    if upload
      ok = ccall("w_tu_air_window",@base,@scratch,offset[0]-@center[0]+pad,offset[1]-@center[1]+pad,offset[2]-@center[2]+pad)
      raise "Cannot crop static air coverage" if !ok
      rigid.each ->(item) item[0].block_air(@scene,@scratch,region)
      # A GPU union overwrites the output atlas. Restore all CPU rows
      # when the last GPU object leaves, even if the bake is unchanged.
      prior = @gpu_active && !active ? nil : @previous
      blocked = ccall("w_tu_publish_air",@handle,@scratch,prior,region[0],region[1],region[2],region[3],active)
      raise "Cannot publish air connections" if blocked == -1
      old = @mask
      @mask = @scratch
      @previous = @mask
      @scratch = old
      @blocked = blocked if blocked >= 0
    rasterize(gpu,region,upload) if active
    @gpu_active = active
    @rigid = rigid
    @last_skins = @gpu_skins
    @shifts += 1 if @region != nil && region != @region
    @region = region
    @offset = offset
    @poses = poses
    @updates += 1
    return if !active && blocked == -2
    @key = nil
    @revision += 1

  # Copy numeric values from moving emitters. Both color and aim are
  # mutable without a new shadow map. A stationary grid is a snapshot.
  -> solve(fog,gain,shadowed,orders,albedo,walls)
    local = @scene.local_shadows
    covered = walls && (@gpu_active || @blocked > 0) ? 1 : 0
    key = [@scene.light_grid,@scene.night,gain,fog,orders,albedo,covered,@directions,@footprint,local.revision,local.pixels,
      shadowed ? ccall("w_tu_sun_serial") : nil]
    @scene.lights.each ->(lamp)
      d = lamp.direction
      c = lamp.color
      key.push([lamp.x,lamp.y,lamp.z,lamp.range,d[0],d[1],d[2],lamp.inner,lamp.outer,c[0],c[1],c[2]])
    @reused = @cached && key == @key
    return if @reused
    ok = ccall("w_tu_world_solve",@handle,@scene.lights.size,@scene.night,shadowed,gain,fog[0],fog[1],fog[2],orders,albedo,covered,@directions,@footprint)
    raise "Cannot solve world fog" if !ok
    @solves += 1
    @key = key

  -> cell(x,y,z)
    ccall("w_tu_world_cell",@handle,x,y,z)

  -> slice(x,y,size,left,height,back,span)
    ccall("w_tu_air_slice",@handle,@slice_path,x,y,size,left,height,back,span,0)

  # Inspect raw sub-rays along Z without reading back the GPU atlas.
  -> front(x,y,size,left,top,back,span,depth)
    return false if !@gpu_active || depth <= 0
    ccall("w_tu_air_slice",@handle,@slice_path,x,y,size,left,top,back,span,depth)
