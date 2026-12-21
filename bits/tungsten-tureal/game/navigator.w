use ../lib/plan_view
in Tidelight

# An edit or a game command invalidates the chart. Moving the camera only
# changes the outline and the player marker, so cache the colored strips.
+ Navigator
  ro :updated_rows
  ro :view, :markers, :visible, :hint, :destination
  rw :enabled

  -> new(@ui,@coast)
    @camera = @coast.scene.camera
    @enabled = true
    @visible = false
    @ink = 0x082633ff
    @gold = 0xffcf70ff
    @white = 0xfff7dfff
    @aqua = 0x78e5d6ff
    @colors = {"^": 0xd7d5c3ff,"f": 0x458564ff,"~": 0x55aaaaff,"s": 0xedbb6eff,"=": 0xb5814aff}
    @view = nil
    @hover = -1
    @hint = nil
    @destination = nil

  -> sync(session,high,cells = nil)
    @updated_rows = 0
    cancel_hint()
    if @coast.stream == nil
      @view = nil
      @visible = false
      return
    grid = session.level.grid
    @editing = session.mode == "edit"
    @voyage = session.voyage
    if @view == nil || @w != grid.width || @h != grid.depth
      cells = nil
      @view = Tureal:PlanView.new(grid,176)
      @w = grid.width
      @h = grid.depth
    @grid = grid
    if cells == nil
      @bands = Array.new(@h,nil)
      @row_marks = Array.new(@h,nil)
      @h.times ->(z) scan_row(z,high)
    else
      rows = {}
      cells.each ->(i) rows[i / @w] = true
      rows.keys.each ->(z) scan_row(z,high)
    # Adjacent symbols can overlap. Keep the same row-major drawing order
    # after moving a harbor or adding a beacon in the middle of the map.
    @markers = {}
    @row_marks.each ->(marks)
      marks.each ->(i,value) @markers[i] = value

  -> scan_row(z,high)
    @updated_rows += 1
    step = @view.scale
    bands = []
    marks = {}
    x = 0
    first = 0
    last = nil
    while x <= @w
      color = nil
      if x < @w
        i = x+z*@w
        k = @grid.tiles[i]
        known = @editing || @voyage.seen[i]
        spent = !@editing && @voyage.used[i]
        if k != "."
          color = known ? (@colors[k] || 0x98bd76ff) : 0x547b84ff
          color = 0x96b773ff if k == "f" && spent
          color = 0x55aaaaff if k == "s" && known && high
          if k == "B" || k == "H" || (known && !spent && (k == "R" || k == "P" || k == "M"))
            marks[i] = spent ? "lit" : k
      if color != last
        if last != nil
          a = (first*step).round
          b = (z*step).round
          bands.push([a,b,(x*step).round-a,((z+1)*step).round-b,last])
        first = x
        last = color
      x += 1
    @bands[z] = bands
    @row_marks[z] = marks

  -> layout(allowed,detail = false,tour = false)
    @detail = detail
    @tour = tour
    @height = detail ? (tour ? 336 : 359) : 246
    @visible = allowed && @enabled && @view != nil
    if @visible
      @x = tour ? 32 : @ui.w-222
      @y = tour ? 30 : 84
      @view.center(@x+100,@y+123)
    elsif @view != nil
      cancel_hint()
      @view.pointer(0,0,false,false)

  -> inside?
    @visible && (@view.dragging || @ui.inside(@x,@y,200,@height))

  -> point(x,y,pressed,held)
    return false if !@visible
    i = @view.pointer(x,y,pressed,held)
    return false if i < 0
    cancel_hint()
    jump(i)
    true

  -> jump(i)
    focus(@camera,i)

  -> focus(camera,i)
    camera.zoom(~14.0 / camera.span) if camera.span > 25 || camera.span < 4
    camera.focus(i%@w,@coast.altitude(@grid,i),i / @w)

  -> cancel_hint
    @coast.stop_approach if @hint != nil
    @hint = nil
    @destination = nil
    @hover = -1
    @dwell = ~0.0

  # Ignore transient pointer crossings. A click never waits for the hint.
  -> hover(x,y,dt,held)
    i = @visible && !held ? @view.cell(x,y) : -1
    if i != @hover
      cancel_hint()
      @hover = i
    return if i < 0
    @dwell += dt
    return if @dwell < ~0.10
    c = @camera
    @destination = Tureal:Orbit.new(c.width,c.height) if @destination == nil
    @destination.width = c.width
    @destination.height = c.height
    @destination.reset(c.x,c.z,c.span)
    @destination.tilt(c.pitch)
    @destination.turn(c.yaw-@destination.yaw)
    focus(@destination,i)

  -> prepare
    @hint = @coast.look_ahead(@destination) if @destination != nil

  # Draw the same active, retired and waiting sets used by the scheduler.
  # Cell indices include the short last row and column of uneven charts.
  -> residency
    stream = @coast.stream
    reserve = stream.reserve
    scale = @view.scale
    palette = [0x7ce6d9ff,0xffc475ff,0xf19fceff]
    stream.parts.each ->(part)
      id = part.id
      x = part.cells.first%@w
      z = part.cells.first / @w
      left = @view.left+(x*scale).round
      top = @view.top+(z*scale).round
      width = ((part.cells.last%@w+1)*scale).round-(x*scale).round
      height = ((part.cells.last / @w+1)*scale).round-(z*scale).round
      state = stream.resident[id] ? 0 : (reserve.includes?(id) ? 1 : (stream.wanted[id] ? 2 : -1))
      if state >= 0
        @ui.box(left,top,width-1,height-1,palette[state]-105) if width > 1 && height > 1
      else
        @ui.box(left,top,width,height,0x061f379a)
    y = @y+217
    counts = [stream.resident.size,reserve.size,stream.pending.size]
    ["Active","Stored","Queued"].each_with_index ->(label,i)
      @ui.box(@x+13,y+6,8,8,palette[i])
      @ui.text(@x+29,y,label,16,0xe0eeebff)
      @ui.text(@x+151,y,"[counts[i]]",16,palette[i],1)
      y += 23
    @ui.box(@x+13,y+3,174,4,0x245360ff)
    amount = (reserve.bytes*~10.0 / 1048576).round
    memory = reserve.limit == 0 ? "Storage off" : "[amount / 10].[amount%10] / [reserve.limit / 1048576] MiB"
    @ui.box(@x+13,y+3,174*reserve.bytes / reserve.limit,4,@gold) if reserve.limit > 0
    @ui.text(@x+13,y+14,memory,15,@gold,1)

  -> draw(planner = nil)
    return if !@visible
    @ui.panel(@x,@y,200,@height)
    @ui.cap(@x+13,@y+11,@detail ? "DETAIL" : "CHART",@gold)
    @ui.text(@x+115,@y+10,"N   Hide",15,@aqua,1) if !@tour
    @ui.box(@x+12,@y+35,176,176,0x0a4254ff)
    5.times ->(j)
      d = 24+38*j
      @ui.line(@x+d,@y+35,@x+d,@y+211,1,0x76d0d523)
      @ui.line(@x+12,@y+d+23,@x+188,@y+d+23,1,0x76d0d523)
    @bands.each ->(row)
      row.each ->(b) @ui.box(@view.left+b[0],@view.top+b[1],b[2],b[3],b[4])
    residency() if @detail
    @markers.each ->(i,k)
      a = @view.sx(i%@w).round
      b = @view.sy(i / @w).round
      @ui.disk(a,b,5,@ink)
      if k == "B" || k == "lit"
        @ui.diamond(a,b,3,k == "B" ? @gold : @aqua)
        @ui.disk(a,b,2,@aqua) if k == "lit"
      elsif k == "H"
        @ui.box(a-2,b-2,5,5,@white)
      elsif k == "P"
        @ui.disk(a,b,3,@aqua)
      elsif k == "M"
        @ui.box(a-3,b-3,6,6,0xf986ccff)
      else
        @ui.disk(a,b,4,0xff563aff)
        @ui.disk(a,b,2,@white)
    planner.inset(@view) if planner != nil && planner.active
    @view.footprint(@camera).each ->(edge)
      @ui.line(edge[0],edge[1],edge[2],edge[3],3,0x061b2999)
      @ui.line(edge[0],edge[1],edge[2],edge[3],~1.5,@white)
    if !@editing
      a = @view.sx(@coast.courier.x)
      b = @view.sy(@coast.courier.z)
      @ui.disk(a,b,5,@ink)
      @ui.disk(a,b,~3.5,@gold)
    if @hint != nil && !@tour
      a = @view.sx(@hover%@w)
      b = @view.sy(@hover / @w)
      color = @hint.ready ? @aqua : @gold
      @ui.disk(a,b,6,@ink)
      @ui.diamond(a,b,4,color)
      label = @hint.ready ? "Ready    /    Click to jump" : "Preparing    /    [@hint.layers] of 24"
      @ui.text(@x+13,@y+@height-27,label,15,color,1)
    elsif !@tour
      @ui.text(@x+13,@y+@height-27,"Drag to pan     /     F fit",15,@white)
