in Tureal

+ RayHit
  ro :node, :instance, :face, :distance, :point, :normal, :barycentric

  -> new(@node,data)
    @instance = data[1]
    @face = data[2]
    @distance = data[3]
    @point = [data[4],data[5],data[6]]
    @normal = [data[7],data[8],data[9]]
    @barycentric = [data[10],data[11],data[12]]

# Opt-in geometry set, independent of primary view frustum, draw order,
# LOD and lights. Procedural meshes must retain their CPU positions.
+ RayTracing
  ro :triangles, :builds, :refits, :ms
  rw :refit

  -> new(@scene,@handle)
    @entries = []
    @builds = 0
    @refits = 0
    @ms = ~0.0
    @triangles = 0
    @refit = true
    @key = []

  -> add(node,color = [1,1,1],mirror = ~0.0,emission = ~0.0)
    raise "Ray node belongs to another scene" if !@scene.nodes.include?(node)
    raise "Invalid ray material" if color.size != 3 || color.min < 0 || mirror < 0 || mirror > 1 || emission < 0
    raise "Duplicate ray node" if @entries.any?(->(entry) entry[0] == node)
    @entries.push([node,color.dup,mirror,emission])
    invalidate()
    self

  -> remove(node)
    @entries = @entries.select(->(entry) entry[0] != node)
    invalidate()

  -> clear
    return if @entries.size == 0
    @entries = []
    invalidate()
    update()

  -> invalidate
    @key = nil if @entries.size > 0 || @triangles > 0

  # A static view and repeated queries can share the same tree. Retain
  # the split topology for changes of pose, even on animated skeletons.
  -> update
    @ms = ~0.0
    return if @entries.size == 0 && @key != nil
    start = ccall("w_tu_time")
    key = @entries.map(->(entry) entry[0].air_pose(~0.0))
    return if key == @key
    reuse = @refit && @key != nil
    @key = nil
    ccall("w_tu_ray_begin",@handle,@entries.size)
    @entries.each_with_index ->(entry,i)
      if key[i] != nil
        ok = entry[0].ray_geometry(i,entry[1],entry[2],entry[3])
        raise "Need a retained mesh or a loaded model for ray tracing" if !ok
    count = ccall("w_tu_ray_commit",@handle,reuse)
    @triangles = count.abs
    @refits += 1 if count < 0
    @builds += 1 if count > 0
    @key = key
    @ms = (ccall("w_tu_time")-start)*1000

  -> query(origin,direction,limit,minimum,any)
    raise "Invalid ray interval" if minimum < 0 || limit <= minimum
    raise "Expected a ray" if origin.size != 3 || direction.size != 3 || direction.all?(->(v) v == 0)
    update()
    ccall("w_tu_ray_query",@handle,origin[0],origin[1],origin[2],direction[0],direction[1],direction[2],limit,minimum,any)

  -> cast(origin,direction,limit = ~1000000.0,minimum = ~0.0001)
    data = query(origin,direction,limit,minimum,false)
    data == nil ? nil : RayHit.new(@entries[data[0]][0],data)

  -> occluded?(origin,direction,limit,minimum = ~0.0001)
    query(origin,direction,limit,minimum,true) != nil
