use dockyard
use prop
use surfaces
use foliage
use ../lib/texture_report
in Tidelight

# One GPU model per source, independent of how many finishes use it.
+ PropAsset
  ro :mesh, :model, :unit, :cx, :cy, :cz, :missing, :slot, :imported, :triangles

  -> new(@scene, library, @slot, key)
    @missing = false
    @triangles = 0
    @imported = key.size > 64
    @mesh = 140 + @slot
    # 145–148 hold the mill rotor, companion, beams and lamp previews.
    @mesh = 149 if key == "pennant"
    @model = @imported || key == "cutter"
    @unit = ~1.0
    @cx = ~0.0
    @cy = ~0.0
    @cz = ~0.0
    if @model
      @mesh = @imported ? @slot : 0
      begin
        if @imported
          library.checked(key)
          @scene.load_model(@slot,library.path(key))
        b = @scene.model_bounds(@mesh)
        extent = [b[3]-b[0],b[4]-b[1],b[5]-b[2]].max
        raise "Empty model" if extent <= 0
        @triangles = @scene.model_triangles(@mesh)
        @unit = ~1.0 / extent
        @cx = (b[0]+b[3])*~0.5
        @cy = b[1]
        @cz = (b[2]+b[5])*~0.5
      rescue error
        << error
        @model = false
        @missing = true
        @mesh = 144

+ PropGroup
  ro :node, :cells, :key

  -> new(@scene,asset,prop,@levels)
    @mesh = asset.mesh
    @model = asset.model
    @unit = asset.unit
    @cx = asset.cx
    @cy = asset.cy
    @cz = asset.cz
    @key = prop.key
    @node = @scene.batch(@mesh,@model)
    @clip = prop.clip
    @hold = prop.hold
    @animated = @node.rig != nil && @clip < @node.rig.clips.size
    @node.animate(@clip,@hold / ~1000.0,false) if @animated && @hold >= 0
    @rotor = @key == "mill" ? @scene.batch(145) : nil
    @rotor.local_caster = false if @rotor != nil
    @node.local_caster = false if (@animated && @hold < 0) || ["buoy","cutter"].include?(@key)
    configure(@node)
    Dockyard.detail(@rotor,@key,true) if @rotor != nil
    @style = asset.missing ? nil : prop.surface
    @cursor = nil
    @sails = nil
    @cells = []

  -> configure(node)
    Dockyard.detail(node,@key)
    # All files use the primary's pivot and units. Express the cutoffs
    # in projected pixels across its largest dimension at this scale.
    @levels.each ->(row) node.lod(row[1],row[0]*@unit)

  -> bind(@surfaces)
    finish(@node)
    @surfaces.bind(@rotor,@style) if @rotor != nil

  -> transient
    [@node,@rotor].each ->(part)
      if part != nil
        part.casts = false
        part.local_caster = false
        part.probe_visible = false

  # Retain authored textures and coverage. A reviewed custom program
  # takes precedence over the built-in cloth material.
  -> finish(node)
    @surfaces.bind(node,@style)
    node.shader = 65 if @key == "pennant" && node.shader == 1

  -> position(prop,x,y,z,preview = false,index = -1,insert = false)
    yaw = -~0.2617993877991494*prop.turn
    scale = @unit*prop.size*~0.01
    co = Math.cos(yaw)
    si = Math.sin(yaw)
    px = x + prop.dx*~0.01 - (@cx*co+@cz*si)*scale
    py = y + prop.lift*~0.01 - @cy*scale
    pz = z + prop.dz*~0.01 - (@cz*co-@cx*si)*scale
    if preview
      if @cursor == nil
        @cursor = @scene.add(@mesh,1,@model)
        configure(@cursor)
        @cursor.skin(@node.pose) if @animated
        @cursor.casts = false
        if @rotor != nil
          @sails = @scene.add(145)
          Dockyard.detail(@sails,@key,true)
          @sails.casts = false
      @cursor.visible = true
      finish(@cursor)
      @cursor.place(px,py,pz)
      @cursor.scale = scale
      @cursor.yaw = yaw
      if @sails != nil
        @surfaces.bind(@sails,@style)
        @sails.visible = true
        @sails.place(px,py,pz)
        @sails.scale = scale
        @sails.yaw = yaw
    elsif insert
      @node.insert_instance(index,px,py,pz,scale,yaw)
      @rotor.insert_instance(index,px,py,pz,scale,yaw) if @rotor != nil
    elsif index >= 0
      @node.replace_instance(index,px,py,pz,scale,yaw)
      @rotor.replace_instance(index,px,py,pz,scale,yaw) if @rotor != nil
    else
      @node.instance(px,py,pz,scale,yaw)
      @rotor.instance(px,py,pz,scale,yaw) if @rotor != nil

  -> animate(time)
    if @animated
      @node.animate(@clip,time) if @hold < 0
      @cursor.skin(@node.pose) if @cursor != nil
    elsif @rotor != nil
      @rotor.pivot(0,~0.92,0,0,0,1,-time*~1.35)
    elsif @key == "buoy" || @key == "cutter"
      phase = time*~1.65 + (@key == "buoy" ? ~3.3 : ~4.4)
      @node.y = ~0.022*Math.sin(phase)
      @node.pivot(0,0,0,0,0,1,~0.055*Math.cos(phase))

  -> pick(ray,closest)
    hit = @node.pick(ray,~6.0,closest)
    if @rotor != nil
      rotor_hit = @rotor.pick(ray,~6.0,hit == nil ? closest : hit[1])
      return rotor_hit if rotor_hit != nil
    hit

  -> reset
    hide()
    @cells.clear
    @node.clear_instances
    @rotor.clear_instances if @rotor != nil

  -> hide
    @cursor.visible = false if @cursor != nil
    @sails.visible = false if @sails != nil

  -> close
    @scene.nodes.delete(@cursor) if @cursor != nil
    @scene.nodes.delete(@sails) if @sails != nil
    @scene.remove_group(@rotor.group) if @rotor != nil
    @scene.remove_group(@node.group)

+ Scenery
  ro :missing, :visible, :surfaces, :groups, :assets, :foliage
  ro :updated, :patched
  ro :ghost

  -> new(@scene,@library)
    @scene.share_maps = true
    Dockyard.new(@scene.mesh).build
    @surfaces = Surfaces.new(@scene,@library)
    @groups = {}
    @details = {}
    @assets = {}
    @storage = {}
    @slots = Array.new(64,false)
    @cursor = nil
    @casters = {}
    @ground = nil

  -> allocate(key)
    if key == "pennant"
      dir = @scene.shader_dir
      @scene.deform(65,dir+"/pennant.glsl",dir+"/land.fs",~0.15)
    i = Prop.builtins.index(key)
    if i == nil
      i = 1
      while i < 64 && @slots[i]
        i += 1
      @slots[i] = true if i < 64
    raise "No free scenery slots" if i >= 64
    @assets[key] = PropAsset.new(@scene,@library,i,key)

  # ChartCache certifies deltas for terrain strokes, transforms and orders.
  # A discovery can insert a prop before an existing one in draw order.
  # Check membership before any writes, then update matrices in place.
  -> adjust(coast,level,voyage,editing,cells)
    cells.each ->(i)
      p = level.props[i]
      prior = @placed[i]
      if p == nil || (!editing && !voyage.seen[i])
        return false if prior != nil
      elsif prior == nil
        return false if editing || @rank == nil || @rank[i] == nil || @groups[p.batch] == nil
      elsif prior.batch != p.batch
        return false
    cells.each ->(i)
      if @placed[i] == nil
        if !editing && level.props[i] != nil && voyage.seen[i]
          discover(coast,i,level.props[i])
      else
        y = coast.altitude(@grid,i)
        p = level.props[i]
        if y != @altitudes[i] || @placed[i] != p
          index = @indices[i]
          group = @groups[p.batch]
          x = i%@grid.width
          z = i / @grid.width
          group.position(p,x,y,z,false,index)
          if group.node.local_caster
            update_caster(@casters,i,group,index,p,x,y,z)
          @altitudes[i] = y
          @placed[i] = p
          @updated += 1
    true

  # Visibility grows monotonically during an expedition. Insert in the
  # chart's original order even when a survey reveals cells out of order.
  # Existing casters keep their world bounds, independent of batch index.
  -> discover(coast,i,p)
    group = @groups[p.batch]
    cells = group.cells
    lo = 0
    hi = cells.size
    while lo < hi
      mid = (lo+hi) / 2
      if @rank[cells[mid]] < @rank[i]
        lo = mid+1
      else
        hi = mid
    x = i%@grid.width
    z = i / @grid.width
    y = coast.altitude(@grid,i)
    group.position(p,x,y,z,false,lo,true)
    cells.insert(lo,i)
    j = lo
    while j < cells.size
      @indices[cells[j]] = j
      j += 1
    @placed[i] = p
    @altitudes[i] = y
    update_caster(@casters,i,group,lo,p,x,y,z) if group.node.local_caster
    @updated += 1
    @visible += 1

  -> update_caster(casters,i,group,index,p,x,y,z)
    # Undo parses new objects. Compare their authored values so unchanged
    # placements keep their cached footprint.
    old = @casters[i]
    if old != nil && old[0].same_placement?(p) && old[1] == x && old[2] == y && old[3] == z
      casters[i] = old
    else
      box = group.node.bounds(index)
      casters[i] = [p,x,y,z,box]
      @scene.invalidate_bounds(box)
      @scene.invalidate_bounds(old[4]) if old != nil

  -> sync(coast,level,voyage,editing,preview,cells = nil)
    clear_layout()
    @cursor.hide if @cursor != nil
    @cursor = nil
    @updated = 0
    batch = preview == nil ? nil : preview.batch
    @patched = cells != nil && @grid == level.grid && @preview == batch && @details == level.details && @missing == 0 && @surfaces.missing == 0 && adjust(coast,level,voyage,editing,cells)
    if !@patched
      @preview = batch
      rebuild(coast,level,voyage,editing,preview)
      @updated = @visible
    @foliage = Foliage.new(@scene) if @foliage == nil && level.flora.size > 0
    @foliage.sync(coast,level,voyage,editing) if @foliage != nil

  -> rebuild(coast,level,voyage,editing,preview)
    @grid = level.grid
    # A nil placement is the only invalid slot marker. Reuse the parallel
    # arrays for batch offsets and elevations across undo and brush changes.
    @placed = Array.new(@grid.count,nil)
    if @indices == nil || @indices.size != @grid.count
      @indices = Array.new(@grid.count,0)
      @altitudes = Array.new(@grid.count,~0.0)
    active = {}
    level.props.values.each ->(p) active[p.batch] = p
    active[preview.batch] = preview if preview != nil
    @groups.keys.each ->(key)
      group = @groups[key]
      p = active[key]
      if p == nil || @details[p.key] != level.details[p.key]
        group.close
        @groups.delete(key)
      else
        group.reset
    @details = level.details
    @storage = {}
    models = {}
    active.values.each ->(p) models[p.key] = true
    # Expand only the original set. Retire stale groups before releasing
    # slots so a newly loaded model cannot inherit an old binding.
    models.keys.each ->(key)
      if @details[key] != nil
        @details[key].each ->(row) models[row[1]] = true
    @assets.keys.each ->(key)
      if models[key] == nil
        asset = @assets.delete(key)
        @scene.release_shader(65) if key == "pennant"
        if asset.imported
          @scene.release_model(asset.slot)
          @slots[asset.slot] = false
    @surfaces.sync(level,preview)
    coast.bind_ground(@surfaces,level.ground)
    @missing = 0
    models.keys.each ->(key)
      allocate(key) if @assets[key] == nil
      @missing += 1 if @assets[key].missing
    active.values.each ->(p)
      if @groups[p.batch] == nil
        @groups[p.batch] = make_group(p)
      @groups[p.batch].bind(@surfaces)
    @scene.receiver_height = level.props.size == 0 ? ~4.0 : ~5.5
    @visible = 0
    # The cursor and animated parts never enter the cached depth. Avoid
    # drawing again when merely selecting a brush or tuning a light.
    ground = level.ground == nil ? nil : level.ground.signature
    @scene.invalidate_geometry if ground != @ground
    @ground = ground
    casters = {}
    @rank = editing ? nil : Array.new(@grid.count,nil)
    level.props.keys.each_with_index ->(i,ordinal)
      @rank[i] = ordinal if !editing
      if editing || voyage.seen[i]
        p = level.props[i]
        group = @groups[p.batch]
        x = i%@grid.width
        y = coast.altitude(@grid,i)
        z = i / @grid.width
        index = group.cells.size
        @placed[i] = p
        @indices[i] = index
        @altitudes[i] = y
        group.cells.push(i)
        group.position(p,x,y,z)
        update_caster(casters,i,group,index,p,x,y,z) if group.node.local_caster
        @visible += 1
    @casters.keys.each ->(i)
      @scene.invalidate_bounds(@casters[i][4]) if casters[i] == nil
    @casters = casters

  -> make_group(prop)
    asset = @assets[prop.key]
    levels = []
    if @details[prop.key] != nil && !asset.missing && @scene.rigs[asset.slot] == nil
      @details[prop.key].each ->(row)
        other = @assets[row[1]]
        if other.missing || @scene.rigs[other.slot] != nil
          levels = []
          break
        levels.push([row[0],other.slot])
    PropGroup.new(@scene,asset,prop,levels)

  # Change just one alternate. The primary stays resident as the donor,
  # and the existing instance batches keep their original model slots.
  -> reload_detail_level(key,index,share)
    candidate = @details[key][index][1]
    asset = @assets[candidate]
    raise "Expected imported model" if asset == nil || !asset.imported || !asset.model
    previous = @scene.share_maps
    begin
      @scene.share_maps = share
      @scene.load_model(asset.slot,@library.path(candidate))
    ensure
      @storage = {}
      @scene.share_maps = previous

  # Driver queries are deliberately outside the frame loop. The next
  # change to the set of active assets will invalidate the report.
  -> model_storage(key)
    if @storage[key] == nil
      keys = [key]
      (@details[key] || []).each ->(row) keys.push(row[1])
      slots = []
      keys.each ->(candidate)
        asset = @assets[candidate]
        slots.push(asset.mesh) if asset != nil && asset.model
      @storage[key] = Tureal:ModelStorage.new(@scene,slots)
    @storage[key]

  # Called only while displaying detail statistics. Count every placed
  # instance once, across all materials, excluding both preview types.
  -> detail_counts(key)
    counts = Array.new(1+(@details[key] || []).size,0)
    @groups.values.each ->(group)
      if group.key == key
        detail = group.node.detail
        if detail == nil || detail.choices == nil
          counts[0] += group.cells.size
        else
          group.cells.size.times ->(i)
            index = detail.choices[i]
            counts[index] += 1
    counts

  -> animate(time)
    @time = time
    @ghost.animate(time) if @ghost != nil
    @foliage.update if @foliage != nil
    @groups.values.each ->(g) g.animate(time)

  -> pick(ray,ground)
    closest = ray.height
    hit = ground
    @groups.values.each ->(g)
      result = g.pick(ray,closest)
      if result != nil
        hit = g.cells[result[0]]
        closest = result[1]
    hit

  -> preview(coast,prop,i)
    clear_layout()
    @cursor.hide if @cursor != nil
    @cursor = nil
    if i >= 0 && @groups[prop.batch] != nil
      @cursor = @groups[prop.batch]
      @cursor.position(prop,i%@grid.width,coast.altitude(@grid,i),i/@grid.width,true)

  -> clear_layout
    @ghost.close if @ghost != nil
    @ghost = nil
    @plan = nil

  # Never put previews in the pick list or the static lighting cache.
  # They use the loaded asset, material, clip, pivot and LOD of the brush.
  -> preview_layout(coast,prop,plan)
    @cursor.hide if @cursor != nil
    @cursor = nil
    if @ghost_prop != prop
      clear_layout()
      @ghost_prop = prop
    return if @plan == plan
    @plan = plan
    @ghost.reset if @ghost != nil
    return if plan.cells.size == 0
    if @ghost == nil
      @ghost = make_group(prop)
      @ghost.bind(@surfaces)
      @ghost.transient
    plan.cells.each ->(i)
      @ghost.position(prop,i%@grid.width,coast.altitude(@grid,i),i/@grid.width)
      @ghost.cells.push(i)
    @ghost.animate(@time)
