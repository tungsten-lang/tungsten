in Tureal

# A perspective presentation path. Scene nodes, placements and page
# cuts are the source of geometry. No separate ray registration list.
+ Hardware
  rw :percent, :pipeline, :samples, :textured, :interactive
  rw :shadow_limit, :transport, :caustics, :refraction

  -> new(@scene,@handle)
    @percent = 100
    @samples = 1
    @shadow_limit = 1048576
    @pipeline = false
    @interactive = false
    @textured = true
    @transport = true
    @caustics = true
    @refraction = true
    @volume = nil
    @density = nil
    @density_revision = 0
    @drift = [0,0,0]
    @heterogeneous = true
    @programs = {}
    @pending = []
    @source = nil
    @supported = nil

  -> available?()
    @supported = ccall("w_tu_metal_available") if @supported == nil
    @supported

  -> program(path)
    return 0 if !available?()
    return @programs[path] if @programs.has_key?(path)
    source = File.read(@scene.shader_dir+"/deform.metal").split("// TUREAL_METAL_HOOK").join(File.read(path))
    id = @programs.size+1
    @programs[path] = id
    @pending.push([id,path,source])
    id

  # Base extinction in inverse world units, single-scattering
  # albedo, order count and cells per axis of the world grid.
  -> medium(lo,hi,density,albedo = ~0.8,orders = 3,side = 32)
    raise "Invalid medium" if lo.size != 3 || hi.size != 3 || !(density >= 0 && albedo >= 0 && albedo <= 1)
    3.times ->(i) raise "Invalid volume bounds" if !(hi[i] > lo[i])
    raise "Invalid scattering grid" if type(side) != "Int" || side < 8 || side > 96
    raise "Invalid scattering order" if type(orders) != "Int" || orders < 1 || orders > 6
    @volume = density == 0 ? nil : [lo.dup,hi.dup,density,albedo,orders,side]

  # Unitless multipliers in x + side*(y + side*z) order. Snapshot
  # edits explicitly so the device can keep the volume between frames.
  rw :heterogeneous

  -> density(values,side = 0)
    if values != nil
      raise "Expected a cubic density grid" if type(side) != "Int" || side < 2 || side > 128 || values.size != side*side*side
      snapshot = f32[values.size]
      raise "Invalid density samples" if !ccall("w_tu_copy_density",values,snapshot)
      @density = snapshot
    else
      @density = nil
    @density_side = side
    @density_revision += 1

  # Normalized displacement in box lengths. The density lattice tiles.
  -> drift(x,y,z)
    @drift = [x,y,z].map(->(n) n-n.to_f.floor)

  -> projector(beam)
    light = beam.lamp
    d = light.direction
    c = light.color
    gain = beam.gain
    ok = ccall("w_tu_metal_beam",@handle,light.x,light.y,light.z,light.range,d[0],d[1],d[2],light.outer,
      c[0],c[1],c[2],light.inner,beam.distance,beam.tolerance,beam.size,gain)
    raise "Invalid Metal projector" if !ok

  -> render(lens,time = ~0.0)
    raise "Hardware ray tracing unavailable" if !available?()
    raise "Invalid tracing resolution" if @percent < 1 || @percent > 100
    raise "Invalid shadow queue limit" if @shadow_limit < 0 || @shadow_limit > 2097152
    raise "Expected one or four samples" if @samples != 1 && @samples != 4
    @source = File.read(@scene.shader_dir+"/hardware.metal") if @source == nil
    raise "Cannot initialize Metal ray tracing" if !ccall("w_tu_metal_begin",@handle,@source,time,@refraction,@caustics,@shadow_limit)
    @pending.each ->(entry)
      raise "Cannot compile [entry[1]]" if !ccall("w_tu_metal_shader",@handle,entry[0],entry[2])
    @pending.clear
    if @transport && @volume != nil
      v = @volume
      raise "Invalid volume" if !ccall("w_tu_metal_volume",@handle,v[0],v[1],v[2],v[3],v[4],v[5])
      if @heterogeneous && @density != nil
        raise "Cannot upload density" if !ccall("w_tu_metal_density",@handle,@density,@density_side,@density_revision,
          @drift[0],@drift[1],@drift[2])
    if @caustics || @transport
      @scene.beams.each ->(beam) projector(beam)
    @scene.nodes.each ->(node) node.trace_geometry
    sun = @scene.sun
    grid = @scene.light_grid
    radii = grid.volumes.map(->(v) v[4])
    @scene.lights.each_with_index ->(lamp,i)
      lamp.upload(@handle,i)
      radii.push(lamp.radius)
    ok = ccall("w_tu_metal_render",@handle,lens.x,lens.y,lens.z,lens.tx,lens.ty,lens.tz,lens.fov,
      sun[0],sun[1],sun[2],@percent,@textured,@samples,@pipeline,@scene.lights.size,grid.data,radii,@interactive)
    raise "Cannot trace scene" if !ok

  # Meshes, instances, placed triangles, new bottom-level structures,
  # top-level change (0 reuse, 1 refit, 2 build), maps, GPU ms, wait ms.
  # Then deformed vertices, mesh refits, volume cells and photon slots.
  # Reuse (0 regenerate, 1 retain world lighting, 2 retain image),
  # shared surface flag and density samples uploaded this frame.
  # Finally the presented pixel dimensions, live shading, specialized
  # reference pipeline and samples per pixel of the completed image,
  # followed by shadow queue capacity, rays dispatched and inline spills.
  -> stats
    ccall("w_tu_metal_stats",@handle)
