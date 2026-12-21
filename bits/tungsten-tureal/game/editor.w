use island
use layout

in Tidelight

# Only the editor retains rows between serializations. The grid arrays
# are mutable, so compare their contents. Props are immutable, but their
# cell numbers and material IDs can change even on an equal-size chart.
+ ChartRows
  -> new
    @width = 0
    @cells = nil

  -> terrain(level)
    g = level.grid
    if @width != g.width || @tiles != g.tiles || @heights != g.heights
      @width = g.width
      @tiles = g.tiles.dup
      @heights = g.heights.dup
      @terrain = level.terrain_rows
    @terrain

  -> order(cells,materials)
    if @cells != cells || @materials != materials
      @cells = cells
      @materials = materials
      @sorted = cells.sort
      @props = Array.new(cells.size,nil)
      @lines = Array.new(cells.size,nil)
    @sorted

  -> placement(j,i,p,ids)
    if @props[j] != p
      @props[j] = p
      @lines[j] = Island.placement_row(i,p,ids)
    @lines[j]

+ Editor
  ro :level, :past, :future, :stamp, :report, :object, :selected, :tool
  ro :emitter, :lamp
  rw :brush, :radius, :fill
  ro :shape, :anchor
  ro :plant, :density
  ro :pattern, :spacing

  -> new(@level)
    @past = []
    @future = []
    @brush = "g"
    @plant = 0
    @density = 6
    @radius = 0
    @fill = false
    @shape = "Free"
    @anchor = -1
    @spacing = 1
    @pattern = "Row"
    @plan = nil
    @before = ""
    @rows = ChartRows.new
    @saved = snapshot()
    @report = nil
    @stamp = nil
    @touched = []
    @grade = nil
    @heights = nil
    @preview_key = nil
    @object = Prop.new("mill")
    @emitter = Emitter.new
    @lamp = Lamp.new
    @selected = -1
    @tool = "terrain"

  -> choose(key)
    @object = Prop.new(key)
    use_tool(@tool == "layout" ? "layout" : "place")

  -> placing?
    @tool == "place" || @tool == "move" || @tool == "layout"

  -> layout(mode,spacing)
    raise "Invalid object layout" if !ObjectLayout.modes.include?(mode) || spacing < 1 || spacing > 4
    finish()
    @pattern = mode
    @spacing = spacing
    use_tool("layout")

  -> begin_layout(i)
    return false if @tool != "layout" || i < 0 || i >= @level.grid.count
    finish()
    dismiss()
    @anchor = i
    true

  -> layout_at(i)
    if @plan == nil || @plan.last != i
      @plan = ObjectLayout.new(@level,@pattern,@spacing,@anchor,i)
    @plan

  -> end_layout(i)
    return [] if @anchor < 0 || @tool != "layout"
    cells = layout_at(i).cells
    finish()
    return [] if cells.size == 0
    # Every new placement shares this immutable prop. A single empty
    # destination exercises all model and material limits before commit.
    check_capacity(cells[0],@object)
    start()
    cells.each ->(n) @level.props[n] = @object
    finish()
    cells

  -> foliage?
    @brush == "flora" || @brush == "clear_flora"

  -> planting(species,count)
    raise "Unknown foliage" if species < 0 || species >= Island.plants.size || !Island.densities.include?(count)
    @brush = "flora"
    @plant = species
    @density = count

  -> use_tool(name)
    finish() if @anchor >= 0
    @plan = nil
    @selected = -1 if name != "move" && name != "sound_move" && name != "lamp_move"
    @tool = name

  -> audio?
    @tool.starts_with?("sound_")

  -> lighting?
    @tool.starts_with?("lamp_")

  -> objects?
    @tool != "terrain" && !audio?() && !lighting?()

  -> adjust_lamp(field,delta)
    @lamp = @lamp.adjust(field,delta)
    if lighting?() && @selected >= 0
      start()
      @level.lamps[@selected] = @lamp
      finish()

  -> clock
    start()
    @level.moonlit = !@level.moonlit
    finish()

  -> choose_sound(key)
    @emitter = Emitter.new(key,@emitter.volume,@emitter.radius,@emitter.when_active)
    use_tool("sound_place")

  -> tune(gain,range,condition)
    @emitter = @emitter.adjust(gain,range,condition)
    if audio?() && @selected >= 0
      start()
      @level.sounds[@selected] = @emitter
      finish()

  -> target(i)
    raise "Outside chart" if i < 0 || i >= @level.grid.count
    sound = audio?()
    light = lighting?()
    layer = light ? @level.lamps : (sound ? @level.sounds : @level.props)
    prefix = light ? "lamp_" : (sound ? "sound_" : "")
    action = @tool.slice(prefix.size,@tool.size-prefix.size)
    current = layer[i]
    if action == "select"
      @selected = current == nil ? -1 : i
      @object = current if objects?() && current != nil
      @emitter = current if sound && current != nil
      @lamp = current if light && current != nil
      return
    return if @tool == "terrain" || @tool == "layout"
    if action == "move"
      raise "Select a placement first" if @selected < 0
      raise "Cell already occupied" if current != nil && @selected != i
    if action == "place" && light && current == nil && layer.size >= Tureal:LightGrid.limit
      raise "Limit 256 lights"
    if action == "place" && objects?()
      check_capacity(i,@object)
    start()
    if action == "erase"
      layer.delete(i)
      @selected = -1
    else
      if action == "move"
        layer.delete(@selected)
        @tool = prefix+"select"
      layer[i] = light ? @lamp : (sound ? @emitter : @object)
      if sound && !@level.sound_capacity?
        if current == nil
          layer.delete(i)
        else
          layer[i] = current
        finish()
        raise "Limit 128 sources or 8 WAVs"
      @selected = i
    finish()

  -> check_capacity(i,prop)
    check_playback(prop)
    old = @level.props[i]
    @level.props[i] = prop
    begin
      raise "59 imported models per chart" if prop.key.size > 64 && @level.imports.size > 59
      raise "60 materials per chart" if prop.surface != nil && @level.materials.size > 60
    ensure
      if old == nil
        @level.props.delete(i)
      else
        @level.props[i] = old

  -> surface
    @tool == "terrain" ? @level.ground : @object.surface

  -> set_surface(style)
    if @tool == "terrain"
      start()
      old = @level.ground
      @level.ground = style
      if @level.materials.size > 60
        @level.ground = old
        finish()
        raise "60 materials per chart"
      finish()
    else
      candidate = @object.with_surface(style)
      if @selected >= 0
        check_capacity(@selected,candidate)
        start()
        @level.props[@selected] = candidate
        finish()
      @object = candidate
      @tool = "place" if @selected < 0 && @tool != "layout"

  -> transform(turn, size, dx, dz, lift)
    update_object(@object.adjust(turn,size,dx,dz,lift))

  -> animation(clip,hold)
    candidate = @object.with_animation(clip,hold)
    check_playback(candidate)
    update_object(candidate)

  -> check_playback(prop)
    raise "Use static models for detail" if prop.playback? && @level.detail_keys.has_key?(prop.key)

  -> assign_detail(key,rows)
    finish()
    return if (@level.details[key] || []) == rows
    table = {}
    @level.details.keys.each ->(k) table[k] = @level.details[k] if k != key
    table[key] = rows if rows.size > 0
    before = snapshot()
    @level.set_details(table)
    dismiss()
    remember(before)

  -> update_object(@object)
    if @selected >= 0
      # An immutable placement tells us whether anything changed. The
      # history still gets a complete snapshot, just as for a stroke.
      finish()
      return if @level.props[@selected].same_placement?(@object)
      dismiss()
      remember(snapshot())
      @level.props[@selected] = @object

  -> deselect
    @selected = -1
    @tool = "select" if @tool == "move"
    @tool = "sound_select" if @tool == "sound_move"
    @tool = "lamp_select" if @tool == "lamp_move"

  -> inspect_chart
    finish()
    @report = @level.survey

  -> dismiss
    @report = nil
    @preview_key = nil

  -> dirty?
    unsaved_chart() != nil

  -> snapshot
    @level.encode(true,true,@rows)

  -> unsaved_chart
    text = snapshot()
    text == @saved ? nil : text

  -> save(path)
    finish()
    text = snapshot()
    File.atomic_write(path, text)
    @saved = text

  -> start
    finish()
    dismiss()
    @before = snapshot()
    @touched = Array.new(@level.grid.count, false)
    @grade = nil
    @heights = nil
    @heights = @level.grid.heights.dup if @brush == "smooth"

  -> cycle_shape
    finish()
    modes = ["Free","Line","Box","Oval"]
    @shape = modes[(modes.index(@shape)+1)%modes.size]
    @fill = false

  -> shaped?
    @shape != "Free" && !@fill && @brush != "H" && @brush != "?"

  # A shape has no effect on the chart until release. That keeps a
  # shrinking preview reversible even on sloped terrain or over water.
  -> begin_shape(i)
    g = @level.grid
    return false if !shaped?() || i < 0 || i >= g.count
    return false if @brush == "level" && ".~s".include?(g.tiles[i])
    start()
    @anchor = i
    @grade = g.heights[i] if @brush == "level"
    true

  -> end_shape(i)
    changed = []
    if @anchor >= 0
      paint(i,changed)
      finish()
    changed

  -> footprint(g,i)
    return g.region(i) if @fill
    return g.around(i,@radius) if @anchor < 0
    cells = []
    if @shape == "Line"
      seen = {}
      trace(@anchor,i) ->(center)
        g.around(center,@radius).each ->(n)
          if !seen[n]
            seen[n] = true
            cells.push(n)
      return cells
    left = [@anchor%g.width,i%g.width].min
    top = [@anchor / g.width,i / g.width].min
    width = (@anchor%g.width-i%g.width).abs+1
    depth = (@anchor / g.width-i / g.width).abs+1
    # Test the centers against the ellipse inscribed in the outer
    # tile edges. Doubled coordinates keep even and odd sizes symmetric.
    depth.times ->(z)
      dz = (2*z+1-depth)*width
      width.times ->(x)
        dx = (2*x+1-width)*depth
        if @shape == "Box" || dx*dx+dz*dz <= width*width*depth*depth
          cells.push((z+top)*g.width+x+left)
    cells

  # Each footprint is a list of [cell, new terrain, new elevation]. Both
  # preview and painting use this calculation. A stroke samples the original
  # heights so moving the pointer in reverse gives the same smoothing.
  -> preview(i)
    g = @level.grid
    return [] if i < 0 || i >= g.count || @brush == "?"
    key = [i,@brush,@radius,@fill,@shape,@anchor,@plant,@density]
    return @changes if key == @preview_key
    @preview_key = key
    @changes = []
    if @brush == "H"
      old = g.tiles.index("H")
      if old != i
        @changes.push([old,"g",g.heights[old]]) if old != nil
        @changes.push([i,"H",g.heights[i]])
      return @changes
    return @changes if @brush == "level" && @grade == nil && ".~s".include?(g.tiles[i])
    cells = footprint(g,i)
    source = @heights == nil ? g.heights : @heights
    cells.each ->(n)
      if @before == "" || !@touched[n]
        k = g.tiles[n]
        h = g.heights[n]
        case @brush
        when "flora","clear_flora"
          field = @brush == "flora" ? [@plant,@density] : nil
          if k == "g" && field != @level.flora[n]
            @changes.push([n,k,h,field])
        when "+","-","level","smooth"
          if !".~s".include?(k)
            if @brush == "smooth"
              total = source[n]
              samples = 1
              g.neighbors(n).each ->(adjacent)
                if !".~s".include?(g.tiles[adjacent])
                  total += source[adjacent]
                  samples += 1
              target = (total*~1.0 / samples).round
              h += 1 if target > h
              h -= 1 if target < h
            elsif @brush == "level"
              h = @grade == nil ? g.heights[i] : @grade
            else
              h += @brush == "+" ? 1 : -1
        else
          k = @brush
          h = 0 if ".~s".include?(k)
        if h >= 0 && h <= 3 && (h != g.heights[n] || k != g.tiles[n])
          @changes.push([n,k,h])
    @changes

  -> paint(i,changed = nil)
    g = @level.grid
    return if i < 0 || i >= g.count || @before == ""
    if @brush == "level" && @grade == nil && !".~s".include?(g.tiles[i])
      @grade = g.heights[i]
    preview(i).each ->(change)
      n = change[0]
      @touched[n] = true
      g.tiles[n] = change[1]
      g.heights[n] = change[2]
      if change[1] != "g" || @brush == "clear_flora"
        @level.flora.delete(n)
      elsif @brush == "flora"
        @level.flora[n] = change[3]
      changed.push(n) if changed != nil
    @preview_key = nil
    finish() if @fill

  # Traverse the cell boundaries between pointer samples. A path drawn at
  # speed stays connected under the game's four-way movement rules.
  # Return exactly the cells changed by this pointer sample. One undo
  # transaction can span many samples, including empty ones.
  -> stroke(first, last)
    changed = []
    g = @level.grid
    return changed if last < 0 || last >= g.count
    if first < 0 || first >= g.count || @fill || @brush == "H"
      paint(last,changed)
      return changed
    trace(first,last) ->(i) paint(i,changed)
    changed

  -> trace(first,last,&)
    g = @level.grid
    dx = last % g.width - first % g.width
    dz = last / g.width - first / g.width
    sx = dx < 0 ? -1 : 1
    sz = dz < 0 ? -g.width : g.width
    dx = dx.abs
    dz = dz.abs
    col = 0
    row = 0
    index = first
    yield index
    while index != last
      cross_x = (2 * col + 1) * dz
      cross_z = (2 * row + 1) * dx
      if cross_x < cross_z || (cross_x == cross_z && sx > 0)
        index += sx
        col += 1
      else
        index += sz
        row += 1
      yield index

  -> deadline(delta)
    start()
    d = @level.days + delta
    @level.days = d if d >= 1 && d <= 30
    finish()

  -> water(state)
    prior = @level.sea
    return false if prior == state || (state != nil && prior != nil && prior.values == state.values)
    start()
    @level.sea = state
    finish()
    true

  -> sky(state)
    prior = @level.weather
    return false if prior == state || (state != nil && prior != nil && prior.values == state.values)
    start()
    @level.weather = state
    finish()
    true

  -> tides(pattern)
    return false if pattern == @level.tides || !pattern.include?("L") || !pattern.include?("H")
    start()
    @level.schedule(pattern)
    finish()
    true

  -> flip_tide(day)
    cycle = @level.tides
    return false if day < 1 || day > cycle.size
    opposite = cycle[day-1] == "H" ? "L" : "H"
    tides(cycle.slice(0,day-1)+opposite+cycle.slice(day,cycle.size-day))

  -> extend_tides(delta)
    cycle = @level.tides
    if delta == -1 && cycle.size > 2
      return tides(cycle.slice(0,cycle.size-1))
    if delta == 1 && cycle.size < 8
      return tides(cycle+(cycle[cycle.size-1] == "L" ? "H" : "L"))
    false

  -> replace(level)
    start()
    deselect()
    @level = level
    finish()

  -> finish
    @anchor = -1
    @plan = nil
    return if @before == ""
    remember(@before) if @before != snapshot()
    @before = ""
    @grade = nil
    @heights = nil
    @preview_key = nil

  # A gamepad can disappear while a button is down. Restore the original
  # terrain directly, preserving undo, redo and the last saved chart.
  -> cancel_stroke
    changed = @before != "" && @before != snapshot()
    @level = Island.load_text(@before) if changed
    @before = ""
    @grade = nil
    @heights = nil
    @preview_key = nil
    finish()
    changed

  -> remember(text)
    @past.push(text)
    @past.shift if @past.size > 100
    @future = []

  -> undo
    finish()
    return if @past.size == 0
    dismiss()
    deselect()
    @future.push(snapshot())
    @level = Island.load_text(@past.pop)

  -> redo
    finish()
    return if @future.size == 0
    dismiss()
    deselect()
    @past.push(snapshot())
    @level = Island.load_text(@future.pop)

  # The clipboard holds values, so undo or opening another chart cannot
  # change a copied stamp. Pasting clips at the map boundary.
  -> copy_rect(first, last)
    g = @level.grid
    return if first < 0 || last < 0 || first >= g.count || last >= g.count
    ax = first % g.width
    az = first / g.width
    bx = last % g.width
    bz = last / g.width
    left = ax < bx ? ax : bx
    top = az < bz ? az : bz
    @stamp = Tureal:Grid.new((bx-ax).abs + 1,(bz-az).abs + 1)
    @stamp_props = {}
    @stamp_sounds = {}
    @stamp_lamps = {}
    @stamp_flora = {}
    j = 0
    while j < @stamp.count
      i = g.index(left + j % @stamp.width, top + j / @stamp.width)
      @stamp.tiles[j] = g.tiles[i]
      @stamp.heights[j] = g.heights[i]
      @stamp_props[j] = @level.props[i] if @level.props[i] != nil
      @stamp_sounds[j] = @level.sounds[i] if @level.sounds[i] != nil
      @stamp_lamps[j] = @level.lamps[i] if @level.lamps[i] != nil
      @stamp_flora[j] = @level.flora[i] if @level.flora[i] != nil
      j += 1

  -> rotate_stamp
    return if @stamp == nil
    rotated = Tureal:Grid.new(@stamp.depth, @stamp.width)
    props = {}
    sounds = {}
    lamps = {}
    flora = {}
    i = 0
    while i < @stamp.count
      j = rotated.index(@stamp.depth - 1 - i / @stamp.width, i % @stamp.width)
      rotated.tiles[j] = @stamp.tiles[i]
      rotated.heights[j] = @stamp.heights[i]
      props[j] = @stamp_props[i].rotate if @stamp_props[i] != nil
      sounds[j] = @stamp_sounds[i] if @stamp_sounds[i] != nil
      lamps[j] = @stamp_lamps[i].rotate if @stamp_lamps[i] != nil
      flora[j] = @stamp_flora[i] if @stamp_flora[i] != nil
      i += 1
    @stamp = rotated
    @stamp_props = props
    @stamp_sounds = sounds
    @stamp_lamps = lamps
    @stamp_flora = flora

  -> paste(anchor)
    g = @level.grid
    return if @stamp == nil || anchor < 0 || anchor >= g.count
    deselect()
    start()
    j = 0
    while j < @stamp.count
      i = g.index(anchor % g.width + j % @stamp.width,anchor / g.width + j / @stamp.width)
      if i >= 0
        if @stamp.tiles[j] == "H"
          old = g.tiles.index("H")
          g.tiles[old] = "g" if old != nil
        g.tiles[i] = @stamp.tiles[j]
        g.heights[i] = @stamp.heights[j]
        if @stamp_flora[j] == nil
          @level.flora.delete(i)
        else
          @level.flora[i] = @stamp_flora[j]
        if @stamp_props[j] == nil
          @level.props.delete(i)
        else
          @level.props[i] = @stamp_props[j]
        if @stamp_sounds[j] == nil
          @level.sounds.delete(i)
        else
          @level.sounds[i] = @stamp_sounds[j]
        if @stamp_lamps[j] == nil
          @level.lamps.delete(i)
        else
          @level.lamps[i] = @stamp_lamps[j]
      j += 1
    if @level.imports.size > 59 || !@level.static_placements? || @level.materials.size > 60 || !@level.sound_capacity? || @level.lamps.size > Tureal:LightGrid.limit
      @level = Island.load_text(@before)
      @before = ""
      return false
    finish()
    true

  -> resize(delta)
    g = @level.grid
    w = g.width + 2 * delta
    d = g.depth + 2 * delta
    return if w < 3 || w > Tureal:Grid.limit || d < 3 || d > Tureal:Grid.limit
    next_level = Island.new(w, d, @level.days)
    next_level.ground = @level.ground
    next_level.moonlit = @level.moonlit
    next_level.schedule(@level.tides)
    next_level.sea = @level.sea
    next_level.weather = @level.weather
    next_level.set_details(@level.details)
    i = 0
    while i < g.count
      j = next_level.grid.index(i % g.width + delta, i / g.width + delta)
      if j >= 0
        next_level.grid.tiles[j] = g.tiles[i]
        next_level.grid.heights[j] = g.heights[i]
        next_level.props[j] = @level.props[i] if @level.props[i] != nil
        next_level.sounds[j] = @level.sounds[i] if @level.sounds[i] != nil
        next_level.lamps[j] = @level.lamps[i] if @level.lamps[i] != nil
        next_level.flora[j] = @level.flora[i] if @level.flora[i] != nil
      i += 1
    replace(next_level)
