in Tureal

# A capture refers to the geometry at the instant it was drawn. Lighting
# and the camera can change independently. A switch between two immutable
# variants is reversible, but a content edit expires the capture.
+ VolumeRecord
  ro :origin, :step, :changed
  rw :paths

  -> new(@origin,@step)
    @paths = nil
    @original = {}
    @changed = {}
    # Conservative padding for the two sheared projections.
    @low = @origin.map ->(p) p-@step
    @high = [@origin[0]+97*@step,@origin[1]+25*@step,@origin[2]+97*@step]

  -> matches(origin,step)
    @step == step && @origin == origin

  -> disjoint(origin,step)
    @step == step && @origin[1] == origin[1] && ((origin[0]-@origin[0]).abs >= 96*step || (origin[2]-@origin[2]).abs >= 96*step)

  -> overlaps(box)
    box[0] <= @high[0] && box[3] >= @low[0] && box[2] <= @high[2] && box[5] >= @low[2] && box[1] <= @high[1] && box[4] >= @low[1]

  # Both old and new bounds may be submitted for multiple meshes of
  # the same sector. Repeated reports of the same switch are idempotent.
  -> expires(box,id,full)
    return false if !overlaps(box)
    return true if id == nil
    @original[id] = !full if @original[id] == nil
    if @original[id] == full
      @changed.delete(id)
    else
      # An incomplete return only needs the sectors still at the other
      # level. Retain the old and new footprints for local repair.
      @changed[id] = [] if @changed[id] == nil
      @changed[id].push(box)
    false

# A partially drawn slot is never eligible for a cache hit. Interleave
# heights to spread the dense layers at sea level over multiple frames.
+ RegionBuild
  ro :slot, :record, :extended, :batch, :calls, :triangles
  -> new(@slot,origin,step,@extended)
    @record = VolumeRecord.new(origin,step)
    @batch = 0
    @calls = 0
    @triangles = 0

  -> layers
    raise "Surface capture finished" if @batch >= 8
    [@batch,@batch+8,@batch+16]

  -> advance(calls,triangles)
    @calls += calls
    @triangles += triangles
    @batch += 1

# The active ring is separate from the bounded set of inactive slots.
# Metadata follows framebuffer ownership, even across skipped renders.
+ VolumeHistory
  ro :limit, :current, :staging

  -> new(@limit)
    raise "Expected zero to three inactive regions" if type(@limit) != "Int" || @limit < 0 || @limit > 3
    clear()

  -> clear
    @current = nil
    @staging = nil
    @prepared = {}
    @slots = {}
    @order = []

  -> size
    @order.size

  -> forget_current
    @current = nil

  -> record(origin,step)
    @current = VolumeRecord.new(origin,step)

  -> invalidate_bounds(box,id = nil,full = false)
    @staging = nil if @staging != nil && @staging.record.overlaps(box)
    @current = nil if @current != nil && @current.expires(box,id,full)
    @limit.times ->(i)
      drop(i) if @slots[i] != nil && @slots[i].expires(box,id,full)

  -> drop(i)
    @staging = nil if @staging != nil && @staging.slot == i
    @prepared.delete(i)
    @order.delete(i)
    @slots.delete(i)

  -> cancel
    @staging = nil

  -> lookup(origin,step)
    @limit.times ->(i)
      return i if hit(i,origin,step)
    nil

  -> predicted(origin,step)
    return false if @prepared.size == 0
    @prepared.has_key?(lookup(origin,step))

  # Prefer this exact slot even if the jump could use the strip renderer.
  -> request(origin,step)
    i = lookup(origin,step)
    @prepared[i] = true if i != nil
    i != nil

  -> stage(origin,step,extended)
    return nil if @limit == 0 || (@current != nil && @current.matches(origin,step))
    return nil if lookup(origin,step) != nil
    if @staging != nil && @staging.record.matches(origin,step) && @staging.extended == extended
      return @staging
    i = candidate()
    drop(i)
    @staging = RegionBuild.new(i,origin,step,extended)
    @staging

  -> publish(paths)
    raise "Incomplete region" if @staging == nil || @staging.batch != 8
    i = @staging.slot
    @prepared[i] = true
    @staging.record.paths = paths
    @slots[i] = @staging.record
    # A misprediction is cheaper to evict than the last actual visit.
    @order.unshift(i)
    @staging = nil

  -> candidate
    @limit.times ->(i)
      return i if @slots[i] == nil
    @order[0]

  # Overlapping moves keep using the strip renderer. For a cut choose
  # the matching slot, an empty one, or the least recently used slot.
  -> select_slot(origin,step)
    return lookup(origin,step) if predicted(origin,step)
    return nil if @limit == 0 || (@current != nil && !@current.disjoint(origin,step))
    slot = lookup(origin,step)
    return slot if slot != nil || @current == nil
    candidate()

  -> hit(i,origin,step)
    @slots[i] != nil && @slots[i].matches(origin,step)

  -> exchange(i,restore,paths)
    incoming = restore ? @slots[i] : nil
    drop(i)
    if @current != nil
      @current.paths = paths
      @slots[i] = @current
      @order.push(i)
    @current = incoming
