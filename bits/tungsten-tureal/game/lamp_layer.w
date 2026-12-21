use lamp
in Tidelight

# The layer has one retained mesh. Rebuild it and the light index only
# when a visible placement, its foundation or its on/off state changes.
+ LampLayer
  ro :preview, :rebuilds, :size_edits, :grid_edits

  -> new(@scene)
    @node = nil
    @preview = nil
    @last = []
    @channels = {}
    @rebuilds = 0
    @size_edits = 0
    @grid_edits = 0

  # The active light list skips hidden and switched-off placements.
  # Keep the chart identity when that filtering changes the GPU index.
  -> channel(cell)
    @channels[cell] || 0

  # Request a complete fixture and index upload on the next sync.
  -> invalidate
    @last = nil

  # Validate the whole set before publishing changes. Moving, hiding,
  # resizing the chart or relighting a source may change packed indices.
  -> changes(visible)
    return "fixtures" if @last == nil || @last.size != visible.size
    kind = "sizes"
    visible.each_with_index ->(row,i)
      old = @last[i]
      return "fixtures" if row[0] != old[0] || row[1] != old[1] || row[2] != old[2] || row[4] != old[4] || row[5] != old[5]
      a = row[3]
      b = old[3]
      return "fixtures" if a.hue != b.hue || a.height != b.height || a.mount != b.mount
      kind = "grid" if a.power != b.power || a.radius != b.radius || a.aim != b.aim
    kind

  -> sync(coast,level,voyage,editing,phase)
    @preview = nil
    visible = []
    if level != nil && level.lamps.size > 0
      g = level.grid
      night = editing ? phase == 2 : (level.moonlit || voyage.ap <= 1)
      level.lamps.keys.sort.each ->(i)
        if editing || voyage.seen[i]
          item = level.lamps[i]
          visible.push([i%g.width,i / g.width,coast.altitude(g,i),item,item.enabled?(night,coast.high),i])
    return if @last == visible
    kind = changes(visible)
    if kind == "sizes"
      visible.each_with_index ->(row,i)
        if row[4] && row[3].size != @last[i][3].size
          @scene.source_size(channel(row[5])-16,row[3].spread)
          @size_edits += 1
      @last = visible
      return
    mesh = @scene.mesh
    lamps = []
    channels = {}
    visible.each ->(row)
      p = row[3]
      source = p.light(row[0],row[2],row[1])
      if row[4]
        channels[row[5]] = 16+lamps.size
        lamps.push(source)
      fixture(mesh,source,row[2],row[4] ? p.color-6 : 0x526578ff) if kind == "fixtures" && p.mount != 0
    @scene.stationary(lamps)
    if kind == "fixtures"
      @rebuilds += 1
      if @node == nil
        @node = @scene.add(148)
        @node.vertex_tags = true
        @node.local_caster = false
      @node.visible = mesh.upload(148) > 0
    else
      @grid_edits += 1
    @channels = channels
    @last = visible

  -> hover(coast,editor,i)
    @preview = nil
    return if i < 0 || editor == nil || !["lamp_place","lamp_move"].include?(editor.tool)
    return if editor.level.lamps[i] != nil
    lamp = editor.lamp
    return if !lamp.enabled?(coast.lighting.preview == 2,coast.high)
    g = editor.level.grid
    @preview = lamp.light(i%g.width,coast.altitude(g,i),i / g.width)

  -> fixture(m,source,base,glass)
    x = source.x
    z = source.z
    y = source.y
    iron = 0x193246ff
    brass = 0xd79a4eff
    m.taper(x,base,z,~0.087,~0.068,~0.080,8,iron)
    m.taper(x,base+~0.055,z,~0.035,~0.023,y-base-~0.125,8,0x5c4035ff)
    m.taper(x,y-~0.12,z,~0.053,~0.103,~0.047,8,brass)
    m.taper(x,y-~0.073,z,~0.076,~0.095,~0.165,8,glass)
    m.taper(x,y+~0.09,z,~0.132,~0.033,~0.078,8,iron)
    m.taper(x,y+~0.165,z,~0.028,~0.011,~0.048,6,brass)
    4.times ->(k)
      a = k*~1.57079633
      m.taper(x+~0.09*Math.sin(a),y-~0.078,z+~0.09*Math.cos(a),~0.011,~0.011,~0.17,4,iron)
