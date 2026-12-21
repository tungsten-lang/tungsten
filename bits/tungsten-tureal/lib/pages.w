use terrain_selection
in Tureal

# Page replacement is on the upload path. Scan only two packed arrays
# and the cut flags, keeping the lowest slot on equal ages.
-> tu_free_page(ids,ages,status) (i64[] i64[] u8[]) i64
  best = -1 ## i64
  i = 0 ## i64
  while i < ids.size
    if status[ids[i]] == 0 && (best < 0 || ages[i] < ages[best])
      best = i
    i += 1
  best

-> tu_touch_pages(ids,ages,status,n,tick) (i64[] i64[] u8[] i64 i64) i64
  i = 0 ## i64
  while i < n
    ages[i] = tick if status[ids[i]] != 0
    i += 1
  n

# Each split adds four entries. Equal lengths and the same set of
# internal pages imply identical leaves, even when priorities reorder.
-> tu_same_branches(saved,status,n) (i64[] u8[] i64) bool
  i = 0 ## i64
  while i < n
    return false if status[saved[i]] != 2
    i += 1
  true

-> tu_save_branches(saved,status,order,n) (i64[] u8[] i64[] i64) i64
  i = 0 ## i64
  count = 0 ## i64
  while i < n
    if status[order[i]] == 2
      saved[count] = order[i]
      count += 1
    i += 1
  count

# Static scatter providers can keep each page's placements here instead
# of creating a draw group per slot. Only a changed cut needs repacking.
+ PagePlacements
  -> new
    clear_instances()

  -> clear_instances
    @points = []
    @matrices = nil

  -> instance(x,y,z,scale = ~1.0,yaw = ~0.0)
    @matrices = nil
    @points.push([x,y,z,scale,yaw])
    @points.size

  -> append_to(batch)
    @points.each ->(p) batch.instance(p[0],p[1],p[2],p[3],p[4])

  # Convert on first display, then reuse until this page is repopulated.
  -> matrices
    @matrices = ccall("w_tu_pack_instances",@points) if @matrices == nil
    @matrices

# A bounded, view-dependent cut through a TVG1 heightfield. The directory
# contains conservative vertical bounds and displacement in sample units.
# Page requests are ordered parent first. A resident parent stays drawable
# until all four replacements are ready, even after a camera teleport.
+ TerrainPages
  ro :capacity, :resident, :drawn, :uploads, :evictions, :pending, :depth
  ro :count, :triangles, :finest, :reads, :area, :source_triangles
  ro :buffer_bytes, :multidraw, :cut_revision
  ro :reused_cuts, :deferrals
  rw :reuse_cut

  -> new(@scene,@mesh,@path,@slot,@capacity,@shader,@span,@height,@texture)
    raise "Invalid page budget" if @capacity < 1 || @capacity > 4096 || @slot < 0 || @slot+@capacity > 65536
    raise "Invalid terrain extent" if !(@span > 0 && @height > 0)
    File.open(@path,"rb") ->(file)
      h = file.read(8)
      raise "Invalid TVG header" if h == nil || h.size != 8 || h.slice(0,4) != "TVG1" || h.slice(5,3) != "000"
      @depth = h.byte_at(4)-48
      raise "Invalid TVG depth" if @depth < 0 || @depth > 8
      @count = ((1 << (2*@depth+2))-1) / 3
      @source_triangles = 2048*(1 << (2*@depth))
      raise "Truncated page set" if file.size != 8+2456*@count
      @cut = TerrainSelection.new(file.read(6*@count),@count,@capacity,@span,@height)
    @status = @cut.status
    @selection = nil
    @buffer_bytes = 0
    @multidraw = false
    @terrain = nil
    @entries = {}
    @ids = i64[@capacity]
    @ages = i64[@capacity]
    @gpu = []
    @resident = 0
    @reads = 0
    @evictions = 0
    @tick = 0
    @pending = 0
    @scatter = nil
    @combined = nil
    @previous = []
    @cut_revision = 0
    @reused_cuts = 0
    @deferrals = 0
    @reuse_cut = true
    @branches = i64[(@capacity+3) / 4]
    @saved = -1

  # Static world-space terrain. Commit a fixed vertex pool and one index
  # pattern before the first read. The byte ceiling can reduce capacity.
  -> batch(byte_limit = 0)
    raise "Configure terrain buffer before reading" if @reads != 0 || @buffer_bytes > 0
    raise "Invalid terrain buffer limit" if type(byte_limit) != "Int" || byte_limit < 0
    storage = @mesh.page_buffer(@slot,@capacity,byte_limit)
    raise "Cannot allocate terrain buffer" if storage == nil
    @capacity = storage[0]
    @ids = i64[@capacity]
    @ages = i64[@capacity]
    @buffer_bytes = storage[1]
    @multidraw = true
    self

  # Keep the cut, culling, buffers and materials fixed while comparing
  # one GL call per page with one multi-draw for the entire visible set.
  -> multi_draw(enabled)
    raise "Terrain is not batched" if @buffer_bytes == 0
    @mesh.page_multidraw(@slot,enabled)
    @multidraw = enabled

  # Combine only static placements of a shared mesh and material. The
  # default keeps independent transforms and materials for each page.
  -> scatter(provider,combine = false)
    raise "Configure scatter before the first read" if @reads != 0
    raise "Scatter already configured" if @scatter != nil
    @scatter = provider
    @combined = provider.batch(@scene) if combine

  -> select_pages(eye,width,height,threshold)
    @selection = nil
    @cut.select(eye,width,height,threshold,@capacity)

  -> available
    return @gpu.size if @gpu.size < @capacity
    best = tu_free_page(@ids,@ages,@status)
    raise "Page budget exhausted" if best < 0
    best

  -> upload(file,p)
    id = p[0]
    file.seek(8+@count*6+2450*id)
    bytes = file.read(2450)
    raise "Short terrain read" if bytes == nil || bytes.size != 2450
    i = available()
    packed = @buffer_bytes > 0
    slot = packed ? @slot : @slot+i
    @mesh.page(slot,bytes,p[1],p[2],p[3],@height,p[4],packed ? i : -1)
    node = @terrain
    if i == @gpu.size && node == nil
      node = @scene.add(slot,@shader)
      node.texture = @texture
      node.local_caster = false
      node.coverage("opaque")
      @terrain = node if packed
    if i == @gpu.size
      group = nil
      group = @combined == nil ? @scatter.batch(@scene) : PagePlacements.new if @scatter != nil
      @gpu.push([id,i,node,group])
    else
      @entries.delete(@gpu[i][0])
      @evictions += 1
      @gpu[i][0] = id
      @gpu[i][2].reset_motion if !packed
      @gpu[i][3].reset_motion if @scatter != nil && @combined == nil
    @ids[i] = id
    @entries[id] = @gpu[i]
    @scatter.populate(@gpu[i][3],p,bytes,@height) if @scatter != nil
    @uploads += 1
    @reads += 2450

  -> display(id,lod)
    branch = @status[id] == 2
    if branch
      4.times ->(j) branch = false if @entries[4*id+1+j] == nil
    if branch
      4.times ->(j) display(4*id+1+j,lod+1)
    else
      if @terrain != nil
        @draw_order.push(@entries[id][1])
      else
        @entries[id][2].visible = true
      @active.push(id)
      @entries[id][3].visible = true if @combined == nil && @scatter != nil
      @drawn += 1
      @area += 1 << (2*(@depth-lod))
      @finest = lod if lod > @finest

  # Independent meshes keep their own materials and motion IDs.
  # Replace only positions occupied by visible pages of this pool,
  # preserving the order of other scene nodes and scatter groups.
  -> order_independent
    nodes = @scene.nodes
    next_page = 0
    nodes.each_with_index ->(node,i)
      j = node.slot-@slot
      if node.visible && j >= 0 && j < @gpu.size && @gpu[j][2] == node
        nodes[i] = @entries[@active[next_page]][2]
        next_page += 1

  -> update(eye,width,height,threshold = ~2.0,budget = 12,upload_ms = 0)
    raise "Invalid page limits" if !(threshold >= 0) || budget < 1 || width < 1 || height < 1 || !(upload_ms >= 0)
    @uploads = 0
    # A mutable Lens is reused across frames. Cache its values, never its
    # identity. Keep draining uploads on a stationary, partially loaded view.
    pose = [eye.x,eye.y,eye.z,eye.tx,eye.ty,eye.tz,eye.fov,width,height,threshold]
    if pose == @selection
      return if @pending == 0
    else
      select_pages(eye,width,height,threshold)
    # Shared terrain and scatter have no per-page visibility flags to
    # reset. A hit also keeps the LRU ordering relative to idle pages.
    if @reuse_cut && @saved >= 0 && @cut.count == 4*@saved+1 && tu_same_branches(@branches,@status,@saved)
      @selection = pose
      @reused_cuts += 1
      return
    @saved = -1
    @selection = nil
    @tick += 1
    order = @cut.order
    missing = []
    @cut.count.times ->(i) missing.push(i) if @entries[order[i]] == nil
    if missing.size > 0
      # A single page is indivisible. Always make progress, then stop
      # between pages if uploads and foliage used their time allowance.
      deadline = upload_ms > 0 ? ccall("w_tu_time")+upload_ms*~0.001 : nil
      File.open(@path,"rb") ->(file)
        limit = [missing.size,budget].min
        while @uploads < limit
          if @uploads > 0 && deadline != nil && ccall("w_tu_time") >= deadline
            @deferrals += 1
            break
          upload(file,@cut.request(missing[@uploads]))
    @pending = missing.size-@uploads
    tu_touch_pages(@ids,@ages,@status,@gpu.size,@tick)
    if @terrain == nil || (@scatter != nil && @combined == nil)
      @gpu.each ->(entry)
        entry[2].visible = false if @terrain == nil
        entry[3].visible = false if @scatter != nil && @combined == nil
    @drawn = 0
    @area = 0
    @finest = 0
    @resident = @gpu.size
    @active = []
    # A recycled pool slot can move the draw order of overlapping
    # skirts. Submit them in quadtree order on every visit.
    @draw_order = [] if @terrain != nil
    display(0,0)
    @mesh.terrain_cut(@slot,@draw_order) if @terrain != nil
    changed = @active != @previous
    order_independent() if changed && @terrain == nil
    if @combined != nil && changed
      # Reordered instance indices must never inherit another tree's velocity.
      @combined.reset_motion
      if @combined.detail == nil
        parts = @active.map ->(id) @entries[id][3].matrices
        @combined.static_instances(parts)
      else
        # Per-instance LOD requires the original scale for each placement.
        @combined.clear_instances
        @active.each ->(id) @entries[id][3].append_to(@combined)
    if changed
      @previous = @active
      @cut_revision += 1
    @triangles = @drawn*2048
    raise "Incomplete terrain cut" if @area != 1 << (2*@depth)
    if @reuse_cut && @pending == 0 && @terrain != nil && (@scatter == nil || @combined != nil)
      @saved = tu_save_branches(@branches,@status,order,@cut.count)
    @selection = pose
