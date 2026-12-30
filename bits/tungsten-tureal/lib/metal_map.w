use scene
in Tureal

# Orthographic renderer for procedural meshes. Geometry stays in its
# upload slot. The device batches all subsequent HUD marks until finish.
+ MetalMap
  ro :camera, :mesh, :nodes, :stats, :sun_cached
  rw :sun, :sun_revision

  -> .available?()
    ccall("w_tu_map_available")

  -> new(w,h,dir,material)
    @camera = Orbit.new(w,h)
    @nodes = []
    @sun = [-~0.65,~0.9,~0.32]
    @sun_cached = false
    @sun_revision = 0
    shader = File.read(dir+"/map.metal").split("// TUREAL_MAP_MATERIAL").join(File.read(material))
    @handle = ccall("w_tu_scene")
    if !ccall("w_tu_map_new",@handle,shader)
      close()
      raise "Metal map initialization failed"
    @mesh = Mesh.new(@handle)

  -> next_motion_id
    @nodes.size+1

  -> add(slot,shader)
    node = Node.new(self,@handle,slot,shader,false)
    @nodes.push(node)
    node

  -> draw(time,width,span)
    c = @camera
    params = [c.width,c.height,width,c.x,c.z,c.span,c.yaw,c.pitch,time,@sun[0],@sun[1],@sun[2],span]
    raise "Invalid Metal frame" if !ccall("w_tu_map_begin",@handle,params)
    @nodes.each ->(n)
      ccall("w_tu_map_pose",n.slot,n.x,n.y,n.z,n.scale,n.yaw,n.casts) if n.visible

  -> finish
    @stats = ccall("w_tu_map_finish")
    raise "Metal render failed" if @stats == nil
    @sun_cached = @stats[4]

  -> close
    ccall("w_tu_release",@handle) if @handle != nil
    @handle = nil
