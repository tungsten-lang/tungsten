use ../lib/chunks
in Tidelight

# Compare with the last uploaded state, including fog and consumed items.
# This also handles wholesale replacement by undo, load and playtest.
+ ChartCache
  ro :edit_cells, :water_bounds, :water_cells, :lights_changed, :tide_only
  ro :chunks, :shoreline, :water_changed, :streaming

  -> new(grid)
    @chunks = Tureal:Chunks.new(grid)
    @streaming = @chunks.parts.size >= 64
    @shoreline = ByteArray.new(grid.count)
    @tiles = Array.new(grid.count, "")
    @heights = Array.new(grid.count, -1)
    @discovered = Array.new(grid.count, false)
    @spent = Array.new(grid.count, false)
    @high = false

  -> sync(grid, voyage, editing, high = false, preview_lights = false,cells = nil)
    @chunks.reset_changes
    @tide_only = high != @high && grid == @grid && editing == @editing && preview_lights == @preview_lights
    @water_changed = @tiles[0] == ""
    # An order covers one transition, including all remaining sandbars at
    # dawn. A new voyage, a multi-command seek or an editor tide change
    # needs a full scan. Never consume a delta from a different chart.
    @edit_cells = nil
    if editing && @editing && grid == @grid && high == @high && preview_lights == @preview_lights
      @edit_cells = cells
    if !editing && !@editing && voyage == @voyage && grid == @grid && cells != nil
      @edit_cells = cells if voyage.log.size == @turn+1 && cells == voyage.changes && high == voyage.high?
    @voyage = voyage
    @turn = editing ? 0 : voyage.log.size
    @grid = grid
    @editing = editing
    @preview_lights = preview_lights
    @lights_changed = @edit_cells == nil
    @water_bounds = nil
    @water_cells = []
    limit = @edit_cells == nil ? grid.count : @edit_cells.size
    j = 0
    while j < limit
      i = @edit_cells == nil ? j : @edit_cells[j]
      tile = grid.tiles[i]
      elevation = grid.heights[i]
      seen = editing || voyage.seen[i]
      used = editing ? preview_lights && tile == "B" : voyage.used[i]
      tide_changed = tile == "s" && high != @high
      changed = tile != @tiles[i] || elevation != @heights[i] || seen != @discovered[i] || used != @spent[i]
      @tide_only = false if changed
      if tide_changed || changed
        # The overview removes buried cliff faces. Their visible height
        # also depends on the elevation across the chunk boundary.
        @lights_changed = true if tile == "B" || tile == "H" || @tiles[i] == "B" || @tiles[i] == "H"
        wet = ".~s".include?(tile)
        was_wet = @tiles[i] != "" && ".~s".include?(@tiles[i])
        # The water shader uses one sample per cell. Geometry on top of
        # shallow water (a refuge post or bridge) is not solid shore.
        sample = 255
        sample = 0 if tile == "."
        sample = 112 if tile == "~" || tile == "=" || (high && tile == "s")
        if @shoreline[i] != sample
          @shoreline[i] = sample
          @water_changed = true
          if @edit_cells != nil
            @water_cells.push(i)
            water_cell(i%grid.width,i / grid.width)
        relief = @streaming && (elevation != @heights[i] || (tile == "=") != (@tiles[i] == "="))
        @chunks.invalidate(i, wet != was_wet || relief)
        @tiles[i] = tile
        @heights[i] = elevation
        @discovered[i] = seen
        @spent[i] = used
      j += 1
    @high = high

  # A sample at (x,z) contributes to the 5 by 5 rectangle starting at
  # (x,z) in the padded lookup. Keep the bounds half open.
  -> water_cell(x,z)
    if @water_bounds == nil
      @water_bounds = [x,z,x+5,z+5]
    else
      @water_bounds[0] = x if x < @water_bounds[0]
      @water_bounds[1] = z if z < @water_bounds[1]
      @water_bounds[2] = x+5 if x+5 > @water_bounds[2]
      @water_bounds[3] = z+5 if z+5 > @water_bounds[3]
