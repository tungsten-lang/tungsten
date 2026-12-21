use cluster_selection
use cluster_residency
use cluster_tree
use cluster_storage
in Tureal

+ MeshPages
  ro :tree, :resident, :uploads, :evictions, :pending, :drawn, :triangles, :capacity, :reads, :covered
  ro :resident_bytes, :uploaded_bytes, :queued_bytes, :byte_limit, :discarded, :queued
  ro :buffer_bytes, :multidraw, :hits, :saved_bytes, :retained_bytes
  ro :index_bytes, :packed
  ro :limit, :placements, :restores, :avoided_bytes
  rw :reuse, :map_uploads, :per_instance, :detail_guard
  ro :placed_triangles, :placed_drawn, :active_placements, :primary_triangles
  rw :yaw, :scale, :colors
  # Optional render-thread timestamps. Disabled in regular playback.
  rw :timings
  ro :read_ms, :write_ms

  -> new(@scene,@handle,path,@slot,@capacity,@shader,@texture)
    raise "Invalid mesh slots" if @capacity < 1 || @capacity > 4096 || @slot < 0 || @slot+@capacity > 65536
    @tree = ClusterTree.new(path)
    @storage = nil
    @batch = nil
    @buffer_bytes = 0
    @index_bytes = 0
    @packed = false
    @multidraw = false
    @cut = ClusterSelection.new(@tree,@capacity)
    @status = @cut.status
    @slots = i32[@tree.count+1]
    @occupants = i32[@capacity]
    @used = i64[@capacity]
    @missing = i32[@capacity]
    @stack = i32[@capacity]
    @totals = i64[2]
    @mask = u8[@capacity]
    @nodes = []
    @copies = nil
    @placements = 1
    @per_instance = true
    @detail_guard = ~1.0
    @placed_triangles = 0
    @placed_drawn = 0
    @primary_triangles = 0
    @active_placements = 1
    @limit = @capacity
    @restores = 0
    @avoided_bytes = 0
    @reuse = true
    @map_uploads = true
    @retained = u8[@tree.count+1]
    @hits = 0
    @saved_bytes = 0
    @retained_bytes = 0
    @tick = 0
    @resident = 0
    @reads = 0
    @reader = nil
    @byte_limit = 0
    @queued_bytes = 0
    @queued = 0
    @discarded = 0
    @uploaded_bytes = 0
    @resident_bytes = 0
    @uploads = 0
    @evictions = 0
    @scale = ~1.0
    @yaw = ~0.0
    @colors = false
    @timings = nil
    @read_ms = ~0.0
    @write_ms = ~0.0
    place(0,0,0)

  -> batch(byte_limit = 0)
    raise "Configure mesh buffer before reading" if @reads != 0 || @storage != nil
    storage = ClusterStorage.new(@tree,@capacity,byte_limit)
    raise "Cannot allocate mesh buffer" if !ccall("w_tu_cluster_buffer",@handle,@slot,storage.capacity,storage.bytes,storage.dedicated)
    @storage = storage
    @capacity = storage.capacity
    @limit = @capacity
    @mask = u8[@capacity]
    @buffer_bytes = storage.bytes
    @multidraw = true
    self

  # Optional, separate GPU budget for recurring sets of page indices.
  # Capture the rebased source indices as each payload arrives.
  -> index_cache(bytes)
    raise "Configure index storage once on a pooled mesh" if @storage == nil || @index_bytes > 0
    raise "Invalid index budget" if type(bytes) != "Int" || bytes < 4 || bytes > 2147483644 || bytes%4 != 0
    raise "Cannot reserve index buffer" if !ccall("w_tu_index_cache",@handle,@slot,bytes)
    @index_bytes = bytes
    @packed = true
    self

  -> pack_indices(enabled)
    raise "Missing index storage" if !ccall("w_tu_index_mode",@handle,@slot,enabled)
    @packed = enabled

  -> index_stats
    ccall("w_tu_index_stats",@handle,@slot)

  # Synchronous GPU readback for diagnostics. Returns the count so far.
  -> audit_indices(enabled)
    raise "Missing index storage" if @index_bytes == 0
    ccall("w_tu_audit_indices",@handle,@slot,enabled)

  -> multi_draw(enabled)
    raise "Mesh is not batched" if @storage == nil
    @scene.mesh.page_multidraw(@slot,enabled)
    @multidraw = enabled

  -> place(@x,@y,@z)
    self

  # Set a smaller working set without reallocating or evicting warm
  # pages. The root and each sibling pair count against this limit.
  -> detail_limit(n)
    raise "Invalid mesh detail limit" if type(n) != "Int" || n < 1 || n > @capacity
    @limit = n

  -> mesh_node(idx)
    node = @scene.add(@slot+idx,@shader)
    node.texture = @texture
    node.local_caster = false
    node.probe_visible = false
    node.coverage("opaque")

  # Each placement has a distinct transform, visibility and motion ID.
  # All share the directory, worker, vertex/index buffer and request budget.
  -> instance(x,y,z,scale = ~1.0,yaw = ~0.0)
    raise "Instances require a pooled mesh" if @storage == nil
    raise "Invalid mesh placement" if !(scale > 0)
    @copies = [] if @copies == nil
    node = mesh_node(0).place(x,y,z)
    node.scale = scale
    node.yaw = yaw
    @copies.push(node)
    @placements += 1
    node

  # Pin the root before entering the frame loop. Only the root may
  # exceed the per-frame limit. All refinements are fetched on a worker.
  -> stream(limit = 524288)
    raise "Invalid byte budget" if type(limit) != "Int" || limit < 1 || limit < @tree.max_page
    raise "Already streaming" if @reader != nil
    if @resident == 0
      File.open(@tree.path,"rb") ->(file) load(file,@tree.count)
    @reader = ccall("w_tu_reader",@handle,@tree.path)
    raise "Cannot start mesh reader" if @reader == nil
    @byte_limit = limit
    @jobs = []
    @requested = {}
    self

  -> slot_index
    return @resident if @resident < @capacity
    best = tu_cluster_victim(@occupants,@used,@status,@resident)
    raise "No cluster slot" if best < 0
    best

  -> load(file,id)
    p = @tree.nodes[id]
    amount = @tree.bytes(id)
    started = ccall("w_tu_time") if @timings != nil
    file.seek(p[4])
    bytes = file.read(amount)
    @read_ms += (ccall("w_tu_time")-started)*1000 if @timings != nil
    idx = slot_index()
    raise "Truncated cluster" if bytes == nil || bytes.size != amount
    target = @storage == nil ? @slot+idx : @slot
    offset = @storage == nil ? -1 : @storage.destination(id,idx)
    started = ccall("w_tu_time") if @timings != nil
    raise "Invalid cluster payload" if !ccall("w_tu_cluster",@handle,target,bytes,p[2],p[3],idx,offset)
    @write_ms += (ccall("w_tu_time")-started)*1000 if @timings != nil
    install(id,idx,amount)

  -> install(id,idx,amount,restore = false)
    if @storage != nil
      block = @storage.backing(id)
      if block > 0
        offset = @storage.destination(id,idx)
        raise "Invalid retained page" if !ccall("w_tu_backing",@handle,@slot,idx,block,offset,restore)
        @retained_bytes -= amount if @retained[id] == 1
        @retained[id] = 1
      @storage.commit(id,idx)
    if idx == @resident
      if @batch == nil
        node = mesh_node(idx)
        if @storage != nil
          @batch = node
        else
          @nodes.push(node)
      @resident += 1
    else
      old = @occupants[idx]
      old_bytes = @tree.bytes(old)
      @resident_bytes -= old_bytes
      if @retained[old] == 1
        @retained_bytes += old_bytes
      @slots[old] = 0
      @nodes[idx].reset_motion if @batch == nil
      @evictions += 1
    @slots[id] = idx+1
    @occupants[idx] = id
    @used[idx] = @tick
    @resident_bytes += amount
    if restore
      @hits += 1
      @saved_bytes += amount
      @restores += 1
      @avoided_bytes += amount
    else
      @reads += amount
      @uploaded_bytes += amount
      @uploads += 1

  -> drain(budget)
    while @jobs.size > 0
      # Negative entries are GPU hits waiting their turn. Preserve
      # sibling priority and the physical draw order across both paths.
      entry = @jobs.first
      id = entry.abs
      amount = @tree.bytes(id)
      keep = @status[id] > 0
      break if keep && @uploads+@hits >= budget
      if entry < 0
        install(id,slot_index(),amount,true) if keep
        @jobs.shift
        @requested.delete(id)
        next
      break if keep && @uploaded_bytes+amount > @byte_limit
      idx = keep ? slot_index() : -1
      target = @storage == nil ? @slot+idx : @slot
      offset = !keep || @storage == nil ? -1 : @storage.destination(id,idx)
      result = ccall("w_tu_poll_page",@handle,@reader,id,keep ? target : -1,idx,offset)
      break if result == nil
      @jobs.shift
      @requested.delete(id)
      @queued_bytes -= amount
      raise "Cannot stream cluster [id]" if !result
      if keep
        install(id,idx,amount)
      else
        @discarded += 1

  -> request(budget)
    before = @hits
    # TODO: compiled Int.times continues after a block break. Keep the
    # worker limit in the loop condition and stop at the first byte miss.
    i = 0
    while i < @pending && @jobs.size < 32
      id = @missing[i]
      i += 1
      next if @requested[id]
      if @reuse && @retained[id] == 1
        if @jobs.size == 0 && @uploads+@hits < budget
          install(id,slot_index(),@tree.bytes(id),true)
        else
          @requested[id] = true
          @jobs.push(-id)
        next
      p = @tree.nodes[id]
      amount = @tree.bytes(id)
      break if @queued_bytes+amount > 2*@byte_limit
      raise "Cannot queue mesh page [id] ([@jobs.size] jobs, [@queued_bytes] bytes, [@resident] residents)" if !ccall("w_tu_request_page",@handle,@reader,id,p[4],p[2],p[3])
      @requested[id] = true
      @jobs.push(id)
      @queued_bytes += amount
    @queued = @jobs.size
    @pending -= @hits-before

  -> service(budget)
    file = nil
    begin
      [budget,@pending].min.times ->(i)
        id = @missing[i]
        if @reuse && @retained[id] == 1
          install(id,slot_index(),@tree.bytes(id),true)
        else
          file = File.open(@tree.path,"rb") if file == nil
          load(file,id)
    ensure
      file.close if file != nil
    @pending -= @uploads+@hits

  -> position(node)
    node.visible = true
    node.place(@x,@y,@z)
    node.scale = @scale
    node.yaw = @yaw

  -> draw_placement(node,row)
    local_cut = @cut.local(row,@detail_guard)
    n = tu_cluster_emit(@cut.links,@cut.info,local_cut,@slots,@resident,@tree.count,@stack,@mask,@colors ? 1 : 0,@totals)
    raise "Incomplete placement coverage" if n < 1 || @totals[1] != @tree.triangles
    @placed_triangles += @totals[0]
    @placed_drawn += n
    @primary_triangles = @totals[0] if row == 0
    node.page_row = row
    @scene.mesh.page_cut(@slot,@mask,row)

  -> update(eye,width,height,threshold = ~2.0,budget = 8)
    raise "Invalid cluster settings" if !(threshold >= 0 && @scale > 0 && @detail_guard >= 1) || width < 1 || height < 1 || budget < 1
    @cut.select(eye,width,height,threshold,@x,@y,@z,@scale,@yaw,@limit,@copies)
    @timings.push(ccall("w_tu_time")) if @timings != nil
    @tick += 1
    @uploads = 0
    @uploaded_bytes = 0
    @read_ms = ~0.0
    @write_ms = ~0.0
    @hits = 0
    @saved_bytes = 0
    map = @storage != nil && @map_uploads && budget > 1
    if @reader != nil
      map = map && @jobs.size > 1
    else
      @pending = tu_cluster_missing(@cut.order,@cut.count,@slots,@missing)
      map = map && @pending > 1
    if map
      raise "Cannot begin cluster writes" if !ccall("w_tu_cluster_writes",@handle,@slot,true)
    begin
      if @reader != nil
        drain(budget)
        @pending = tu_cluster_missing(@cut.order,@cut.count,@slots,@missing)
        request(budget)
      elsif @pending > 0
        service(budget)
    ensure
      if map
        raise "Lost mesh buffer" if !ccall("w_tu_cluster_writes",@handle,@slot,false)
    @timings.push(ccall("w_tu_time")) if @timings != nil
    @drawn = tu_cluster_draw(@cut.links,@cut.info,@status,@slots,@occupants,@used,@resident,@tick,@tree.count,@stack,@mask,@colors ? 1 : 0,@totals)
    @triangles = @totals[0]
    @covered = @totals[1]
    raise "Incomplete cluster coverage" if @drawn < 1 || @covered != @tree.triangles
    @active_placements = @cut.active
    @primary_triangles = @triangles
    @placed_triangles = @active_placements*@triangles
    @placed_drawn = @active_placements*@drawn
    if @batch != nil
      position(@batch)
      if @active_placements > 1 && @per_instance
        @placed_triangles = 0
        @placed_drawn = 0
        draw_placement(@batch,0)
        row = 1
        @copies.each ->(node)
          next if !node.visible
          draw_placement(node,row)
          row += 1
      else
        @scene.mesh.page_cut(@slot,@mask)
        if @active_placements > 1
          @copies.each ->(node) node.page_row = 0
    else
      @nodes.each_with_index ->(node,i)
        node.visible = @mask[i] != 0
        if node.visible
          position(node)
          node.strength = @colors ? (@mask[i]-1) / ~101.0 : ~1.0
