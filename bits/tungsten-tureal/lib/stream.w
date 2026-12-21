use chunks
in Tureal

# Retain inactive mesh slots in order of last use. The active working set
# has its own lifetime. The caller releases each id returned by keep/resize.
+ DetailReserve
  ro :bytes, :limit

  -> new(limit)
    @bytes = 0
    @sizes = {}
    @staged = {}
    @order = []
    resize(limit)

  -> size
    @order.size

  -> includes?(id)
    @sizes.has_key?(id)

  -> take(id)
    size = @sizes.delete(id)
    return false if size == nil
    @staged.delete(id)
    @order.delete(id)
    @bytes -= size
    true

  -> resize(limit)
    raise "Expected a nonnegative detail budget" if type(limit) != "Int" || limit < 0
    @limit = limit
    trim()

  -> trim
    release = []
    while @order.size > 0 && (@bytes > @limit || @limit == 0)
      id = @order.shift
      @staged.delete(id)
      @bytes -= @sizes.delete(id)
      release.push(id)
    release

  # Unused work goes first under memory pressure. A speculative upload
  # cannot evict a previously visited chunk or change its admission order.
  -> stage(id,size)
    raise "Invalid detail size" if type(size) != "Int" || size < 0
    raise "Duplicate detail slot" if includes?(id)
    return false if @limit == 0 || @bytes+size > @limit
    @staged[id] = true
    @sizes[id] = size
    @order.unshift(id)
    @bytes += size
    true

  -> staged?(id)
    @staged.has_key?(id)

  -> keep(id,size)
    raise "Invalid detail size" if type(size) != "Int" || size < 0
    raise "Duplicate detail slot" if @sizes[id] != nil
    # A single oversized chunk must not displace smaller reusable ones.
    return [id] if @limit == 0 || size > @limit
    @order.push(id)
    @sizes[id] = size
    @bytes += size
    trim()

# Predict and execute with the very same footprint, hysteresis and tie
# ordering. Only plan() commits a demand to the live stream.
+ DetailDemand
  ro :detailed, :wanted, :pending, :restored, :retired

  -> new(stream,camera,automatic,padding)
    pixels = camera.height / camera.span
    @detailed = !automatic || pixels >= (stream.detailed ? 18 : 21)
    @wanted = {}
    @pending = []
    @retired = []
    @restored = []
    reserve = stream.reserve
    stream.parts.each ->(p)
      needed = false
      keep = false
      if @detailed
        dx = (camera.project_x(p.x,p.z)-camera.width*~0.5).abs-camera.width*~0.5
        dy = (camera.project_y(p.x,0,p.z)-camera.height*~0.5).abs-camera.height*~0.5
        border = (p.radius+padding)*pixels
        needed = !automatic || (dx <= border && dy <= border)
        keep = needed || (dx <= border+pixels*6 && dy <= border+pixels*6)
      if needed
        @wanted[p.id] = true
        if !stream.resident[p.id]
          if reserve.includes?(p.id) && !reserve.staged?(p.id)
            @restored.push(p.id)
          else
            @pending.push(p)
      @retired.push(p.id) if !keep && stream.resident[p.id]
    # Store the nearest at the end so each queued job is a constant-time pop.
    @pending = @pending.sort_by ->(p)
      x = p.x-camera.x
      z = p.z-camera.z
      -(x*x+z*z)

  -> changes(budget)
    levels = {}
    @retired.each ->(id) levels[id] = false
    @restored.each ->(id) levels[id] = true
    [budget,@pending.size].min.times ->(j) levels[@pending[@pending.size-1-j].id] = true
    levels

# A small, always-available representation covers every chunk. Demand for
# the second mesh depends on the camera's footprint, including light casters.
# Retain an outer ring while panning to avoid thrashing at chunk borders.
+ DetailStream
  ro :pending, :resident, :wanted, :detailed
  ro :reserve, :restored, :parts

  -> new(@parts,bytes = 0)
    @reserve = DetailReserve.new(bytes)
    @restored = []
    @resident = {}
    @wanted = {}
    @pending = []
    @detailed = false
    @view = nil

  -> plan(camera,automatic,padding)
    @restored.clear
    view = [camera.x,camera.z,camera.width,camera.height,camera.yaw,camera.pitch,camera.span,automatic,padding]
    return [] if view == @view
    @view = view
    demand = DetailDemand.new(self,camera,automatic,padding)
    @detailed = demand.detailed
    @wanted = demand.wanted
    @pending = demand.pending
    @restored = demand.restored
    # Reclaim before admitting any retired slots from this move.
    @restored.each ->(id)
      @reserve.take(id)
      @resident[id] = true
    demand.retired.each ->(id) @resident.delete(id)
    demand.retired

  -> next_chunk
    return nil if @pending.size == 0
    part = @pending.pop
    @resident[part.id] = true
    part
