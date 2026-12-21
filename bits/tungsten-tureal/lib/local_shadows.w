use light_grid
in Tureal

# Six adjacent tile numbers per light. Tile numbers wrap at the right
# edge of the atlas. One extra pixel around each face holds the neighboring
# directions sampled by the filter at the edges of the cube.
+ LocalShadows
  ro :quality, :pixels, :columns, :rendered, :calls, :triangles, :ms, :faces
  ro :masks, :copies, :copy_pixels
  rw :coalesce, :auto_layers
  ro :using_layers, :soft_radius, :boundary
  rw :cached, :layered, :segment_culling, :batched
  rw :indexed, :range_culling, :track_poses
  ro :indexed_calls, :shared_corners
  ro :revision

  -> new(@handle)
    @revision = 0
    @cached = false
    @layered = false
    @coalesce = true
    @auto_layers = false
    @allocation_failed = 0
    @using_layers = false
    filter(0)
    @copies = 0
    @copy_pixels = 0
    @segment_culling = true
    @batched = true
    @indexed = false
    @range_culling = false
    @track_poses = false
    @indexed_calls = 0
    @shared_corners = 0
    @was_layered = false
    @quality = 0
    @columns = 0
    @pixels = 0
    @rendered = 0
    @calls = 0
    @triangles = 0
    @ms = ~0.0
    @moving = []
    @last = []
    @faces = 0
    @masks = []
    @was_cached = false
    invalidate()

  -> resolution(size)
    raise "Invalid local shadow size" if ![0,64,128,256].include?(size)
    @quality = size

  # Apparent source radius in world units for the receiver filter.
  # The optional comparison divider uses the current raster's x axis.
  -> filter(radius,boundary = 0)
    raise "Invalid lamp filter" if !(radius >= 0 && radius <= 1048576 && boundary >= 0)
    @soft_radius = radius
    @boundary = boundary

  # Diagnostic readback of the distance atlas, including off-camera lamps.
  -> snapshot
    ccall("w_tu_local_snapshot",@handle)

  -> invalidate
    @previous = []
    @previous_masks = []
    @edits = []

  -> invalidate_bounds(box)
    return if @previous.size == 0
    @edits.push(box)
    invalidate() if @edits.size > 128

  # A cube face can see an AABB if its farthest point along the
  # face normal reaches both transverse intervals. Include the border
  # texel and a small tolerance for the device's single precision.
  -> faces_for(p,b)
    a = [b[0]-p[0],b[1]-p[1],b[2]-p[2]]
    h = [b[3]-p[0],b[4]-p[1],b[5]-p[2]]
    x = [a[0],-h[0],0].max
    y = [a[1],-h[1],0].max
    z = [a[2],-h[2],0].max
    reach = p[3]+~0.001
    return 0 if x*x+y*y+z*z > reach*reach
    slope = 1-~2.0 / @pixels
    mask = 0
    [[y,z].max,[x,z].max,[x,y].max].each_with_index ->(d,i)
      limit = d*slope-~0.001
      mask = mask | (1 << (2*i)) if h[i] >= limit
      mask = mask | (2 << (2*i)) if -a[i] >= limit
    mask

  # Register a sphere enclosing a moving caster before each depth pass.
  # Both the previous and current footprint are redrawn, including the
  # last footprint of a caster that just disappeared.
  -> track(x,y,z,radius)
    raise "Invalid caster radius" if radius <= 0
    @moving.push([x,y,z,radius])

  # Keep the narrow axes of a transformed mesh envelope. An enclosing
  # sphere for a tall flag can touch a lamp on the far side of the path.
  -> track_box(box)
    raise "Expected a caster box" if box.size != 6
    @moving.push(box)

  -> affected(p,b)
    dx = b[0]-p[0]
    dy = b[1]-p[1]
    dz = b[2]-p[2]
    r = b[3]
    reach = p[3]+r
    d2 = dx*dx+dy*dy+dz*dz
    return 0 if d2 > reach*reach
    return 63 if d2 <= r*r
    # Test the facing half-space and four side planes of each frustum.
    # The projected bound on a side plane uses only the two transverse
    # axes. Include the guard texel in the slope of that plane.
    slope = 1-~2.0 / @pixels
    margin = r*Math.sqrt(1+slope*slope)
    x = dx.abs
    y = dy.abs
    z = dz.abs
    sides = [[y,z].max,[x,z].max,[x,y].max]
    mask = 0
    [dx,dy,dz].each_with_index ->(v,i)
      limit = [sides[i]*slope-margin,-r].max
      mask = mask | (1 << (2*i)) if v >= limit
      mask = mask | (2 << (2*i)) if -v >= limit
    mask

  -> moving_faces(volume,regions)
    bits = 0
    regions.each ->(b)
      bits = bits | (b.size == 6 ? faces_for(volume,b) : affected(volume,b))
      return 63 if bits == 63
    bits

  # A spotlight can swivel or change color without moving the lamp.
  # The cache key only needs its position, reach and emitter radius.
  -> plan(grid,lights,enabled)
    @volumes = grid.volumes + lights.map(->(p) p.volume)
    count = enabled && @quality > 0 ? @volumes.size : 0
    cols = 0
    cols += 1 while cols*cols < count*6
    size = cols == 0 ? 0 : @quality
    size = size / 2 while size*cols > 4096
    # A second depth and color atlas costs about eight bytes per pixel.
    # Limit automatic use to 32 MiB and scenes with animated mesh bounds.
    animated = @auto_layers && @cached && count > 0 && size*cols <= 2048 && size*cols != @allocation_failed && @moving.any?(->(b) b.size == 6)
    @using_layers = @layered || animated
    invalidate() if !@cached || !@was_cached || @using_layers != @was_layered || cols != @columns || size != @pixels
    @columns = cols
    @pixels = size
    @fresh = @previous.size == 0
    @pending = []
    @bake = []
    @bake_masks = []
    @masks = []
    # A pennant moves every frame inside the same envelope. Cache the
    # light/region overlap, never its depth. Keep departed regions out of
    # the next frame's mask so they are restored exactly once.
    same = @moving == @last
    @current_masks = []
    count.times ->(i)
      mask = 63
      if i < @previous.size && @volumes[i] == @previous[i]
        mask = 0
        @edits.each ->(box)
          mask = mask | faces_for(@volumes[i],box)
      if @using_layers
        @bake_masks.push(mask)
        @bake.push(i) if mask != 0
      current = nil
      if mask != 63
        prior = @previous_masks[i]
        current = same && prior != nil ? prior : moving_faces(@volumes[i],@moving)
        mask = mask | current
        if !same && mask != 63
          mask = mask | (prior == nil ? moving_faces(@volumes[i],@last) : prior)
      @current_masks.push(current)
      @masks.push(mask)
      @pending.push(i) if mask != 0
    @pending

  -> publish
    @edits = []
    @previous = @pixels == 0 ? [] : @volumes
    @previous_masks = @current_masks
    @last = @moving
    @moving = []
    @was_cached = @cached
    @was_layered = @using_layers

  -> render(scene,enabled,time)
    @indexed_calls = 0
    @shared_corners = 0
    @copies = 0
    @copy_pixels = 0
    @rendered = 0
    @faces = 0
    @calls = 0
    @triangles = 0
    @ms = ~0.0
    if @quality == 0 && @pixels == 0
      @moving.clear
      return
    start = ccall("w_tu_time")
    plan(scene.light_grid,scene.lights,enabled)
    ccall("w_tu_local_filter",@handle,@soft_radius,@boundary)
    allocated = ccall("w_tu_local_map",@handle,@pixels,@columns,scene.light_grid.count,@using_layers)
    if !allocated && @using_layers && !@layered
      @allocation_failed = @pixels*@columns
      invalidate()
      plan(scene.light_grid,scene.lights,enabled)
      allocated = ccall("w_tu_local_map",@handle,@pixels,@columns,scene.light_grid.count,false)
    if !allocated
      invalidate()
      ccall("w_tu_local_map",@handle,0,0,0,false)
      @pixels = 0
      raise "Could not allocate local shadow atlas"
    @allocation_failed = 0 if @pixels*@columns != @allocation_failed
    if @pending.size > 0
      @revision += 1
      invalidate()
      casters = scene.nodes.select ->(n) n.local_caster && n.visible && n.casts
      if @using_layers
        if @bake.size > 0
          draw(scene,casters.select(->(n) !n.animated_caster?()),@bake,true,~0.0)
        casters = casters.select ->(n) n.animated_caster?()
      draw(scene,casters,@pending,false,@cached && !@using_layers ? ~0.0 : time)
      @rendered = @pending.size
    publish()
    @ms = (ccall("w_tu_time")-start)*1000

  # The mask includes the old and current footprints of every moving
  # caster. Every gap between selected faces is static on both frames.
  # For sparse work, bound the extra copied area by splitting row bands.
  -> regions
    key = [@pixels,@columns,@masks]
    return @regions if key == @copy_key
    boxes = []
    selected = 0
    @pending.each ->(i)
      6.times ->(face)
        if (@masks[i] & (1 << face)) != 0
          tile = i*6+face
          x = tile%@columns
          y = tile / @columns
          if selected > 0
            prev = boxes.last
            left = [prev[0],x].min
            right = [prev[2],x+1].max
            area = (right-left)*(y+1-prev[1])
            if area <= 4*(selected+1)
              prev[0] = left
              prev[2] = right
              prev[3] = y+1
            else
              selected = 0
          boxes.push([x,y,x+1,y+1]) if selected == 0
          selected += 1
    @copy_key = key
    @regions = boxes

  -> draw(scene,casters,indices,bake,time)
    masks = bake ? @bake_masks : @masks
    record = @batched && @cached
    clear_all = @batched && @fresh
    ccall("w_tu_local_begin",@handle,scene.instancing,bake,@segment_culling,record,clear_all,@indexed,@range_culling,time)
    begin
      overlay = @using_layers && !bake
      together = overlay && @coalesce
      if together
        regions().each ->(b)
          s = @pixels
          raise "Cannot restore shadow region" if !ccall("w_tu_local_restore",@handle,b[0]*s,b[1]*s,b[2]*s,b[3]*s)
          @copies += 1
          @copy_pixels += (b[2]-b[0])*(b[3]-b[1])*s*s
      scene.uniform(0,"time",[time])
      # The full-detail list is fixed for this pass. Uncached nodes can
      # instead select different LODs within the same instance group.
      if record
        casters.each ->(node) node.local_depth(true)
      indices.each ->(i)
        p = @volumes[i]
        6.times ->(face)
          if (masks[i] & (1 << face)) != 0
            @triangles += ccall("w_tu_local_face",@handle,i,face,p[0],p[1],p[2],p[3],p[4],overlay && !together,together)
            if overlay && !together
              @copies += 1
              @copy_pixels += @pixels*@pixels
            @faces += 1 if !bake
            if !record
              casters.each ->(node)
                @triangles += node.local_depth(@cached)
      @calls += ccall("w_tu_calls",@handle)
      @indexed_calls += ccall("w_tu_solid_calls",@handle)
      @shared_corners += ccall("w_tu_shared_corners",@handle)
    ensure
      ccall("w_tu_local_end",@handle)
