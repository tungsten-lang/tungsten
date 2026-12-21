in Tidelight

# One contiguous range of sectors, with a separate batch per material.
+ OverviewRange
  ro :ground, :props, :bytes, :slots
  rw :dirty

  -> new(scene,@slot,@slots)
    @mesh = scene.mesh
    @ground = Tureal:Node.new(scene,@mesh.handle,@slot,1,false)
    @ground.tiling = ~0.275
    @ground.strength = ~0.28
    @props = Tureal:Node.new(scene,@mesh.handle,@slot+1,1,false)
    @props.vertex_tags = true
    @bytes = 0
    @dirty = true

  -> release
    if @bytes > 0
      @mesh.pack(@slot,[],0)
      @mesh.pack(@slot+1,[],0)
    @bytes = 0
    @dirty = true

  -> refresh(limit)
    ground = @mesh.pack(@slot,@slots,limit)
    return false if ground == nil
    props = @slots.map ->(slot) slot+1
    extra = @mesh.pack(@slot+1,props,limit-ground)
    if extra == nil
      @mesh.pack(@slot,[],0)
      return false
    @ground.visible = ground > 0
    @props.visible = extra > 0
    @bytes = ground+extra
    @dirty = false
    true

# The ordinary chart uses two draws. While painting, allow up to eight
# ranges in slots 240..255. Never duplicate the individual sectors used
# by simulation, editing, light captures and streaming in the scene list.
+ Overview
  ro :active, :bytes, :refreshed
  rw :enabled

  -> new(@scene)
    @mesh = @scene.mesh
    @enabled = true
    @ranges = []
    @refreshed = 0
    invalidate()

  -> invalidate
    @ranges.each ->(range) range.release
    @ranges = []
    @active = false
    @bytes = 0
    @failed = false
    @split = false
    @parts = nil
    @first = nil

  -> revise(slots)
    if !@split
      invalidate()
      @split = true
      return
    @ranges.each ->(range)
      slots.each ->(slot)
        if !range.dirty && range.slots.include?(slot)
          @bytes -= range.bytes
          range.release
    @active = false

  -> assemble(sectors,nodes)
    # Chart changes can insert scenery between old and new sectors.
    # Merge only an uninterrupted run. Leave every other node in place.
    longest = 0
    start = 0
    count = 0
    i = 0
    j = 0
    while i+1 < nodes.size && j < sectors.size
      if nodes[i] == sectors[j].ground && nodes[i+1] == sectors[j].props
        count += 1
        if count > longest
          longest = count
          start = j+1-count
        i += 2
        j += 1
      else
        count = 0
        i += 1
    if longest < 8
      @failed = true
      return
    @parts = sectors.drop(start).take(longest)
    @first = @parts[0].ground
    size = @split ? (longest+7) / 8 : longest
    size = 12 if size < 12
    offset = 0
    while offset < longest
      slots = @parts.drop(offset).take(size).map ->(sector) sector.slot
      @ranges.push(OverviewRange.new(@scene,240+2*@ranges.size,slots))
      offset += size

  -> select(stream,sectors,custom)
    @active = false
    @refreshed = 0
    return nil if !@enabled || @failed || stream == nil || stream.detailed || custom
    return nil if !@scene.cell_culling || !@scene.culling || sectors.size == 0 || @mesh.recorder != nil
    nodes = @scene.nodes
    assemble(sectors,nodes) if @parts == nil
    return nil if @failed
    first = nodes.index(@first)
    return nil if first == nil
    i = first
    @parts.each ->(sector)
      return nil if nodes[i] != sector.ground || nodes[i+1] != sector.props
      i += 2
    layers = []
    @ranges.each ->(range)
      if range.dirty
        if !range.refresh(8*1024*1024-@bytes)
          invalidate()
          @failed = true
          return nil
        @bytes += range.bytes
        @refreshed += range.bytes
      range.ground.texture = @first.texture
      layers.push(range.ground)
    # Preserve the unsplit pass order even for overlapping geometry.
    @ranges.each ->(range) layers.push(range.props)
    @active = true
    nodes.take(first)+layers+nodes.drop(i)
