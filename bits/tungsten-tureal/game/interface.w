use coast
use session
use atlas
use course_panel
use detail_panel
in Tidelight

+ Interface
  ro :ui, :atlas, :planner, :lamp_solo, :lamp_split, :lamp_depth
  ro :detail_panel
  rw :corner, :surface_open, :clip_grid
  rw :calendar, :tide_day, :waves, :clouds

  -> new(@session, @coast, scenery)
    @surfaces = scenery.surfaces
    @corner = -1
    @lamp_solo = false
    @lamp_depth = false
    @lamp_split = false
    @surface_open = false
    @calendar = false
    @waves = false
    @clouds = false
    @tide_day = 1
    @clip_grid = true
    @ui = Tureal:Hud.new
    @planner = CoursePanel.new(@ui,self)
    @detail_panel = DetailPanel.new(@session,@ui,self,scenery)
    @atlas = Atlas.new(@session,@ui)
    @camera = @coast.scene.camera
    @gold = 0xffcf70ff
    @white = 0xfff7dfff
    @aqua = 0x79e6d2ff
    @slate = 0x0a2534ff
    @kinds = ["g","f","^","~",".","H","B","P","+","-","s","R","level","smooth","M"]
    @labels = ["Meadow","Grove","Peak","Shoal","Ocean","Harbor","Beacon","Prism","Raise","Lower","Sandbar","Rescue","Level","Smooth","Market"]
    @colors = [0xb4cf76ff,0x399c67ff,0xc8d1dbff,0x66d2c8ff,0x14728aff,0xffbd58ff,0xef6649ff,0x5bfffaff,0xf4d29bff,0x95acbeff,0xeeba6dff,0xff594aff,0x56ddccff,0xceaeffff,0xf986ccff]

  # Commands change reachability, fog or geometry. Project just the
  # resulting destinations and landmarks on intervening camera frames.
  -> sync(cells = nil)
    @planner.sync(@session)
    @detail_panel.sync
    @grid = @session.level.grid
    @v = @session.voyage
    @editing = @session.mode == "edit"
    @calendar = false if !@editing
    sync_lamp_preview()
    @landmarks = []
    @moves = []
    @crossings = []
    return if @editing
    if cells == nil || @pins == nil
      @pins = {}
      i = 0
      while i < @grid.count
        @pins[i] = true if landmark?(i)
        @moves.push(i) if @v.routes.distance[i] > 0
        @crossings.push(i) if @v.bridge?(i)
        i += 1
    else
      cells.each ->(i)
        if landmark?(i)
          @pins[i] = true
        else
          @pins.delete(i)
      # Terrain is persistent. Moves expire on every order, even one
      # which changes no tiles. Preserve row order for overlapping dots.
      @moves = @v.routes.reached.sort
      @grid.neighbors(@v.pos).sort.each ->(i) @crossings.push(i) if @v.bridge?(i)
    @landmarks = @pins.keys.sort

  -> selected_channel
    return 0 if !@editing || !@session.editor.lighting?()
    @coast.lighting.layer.channel(@session.editor.selected)

  -> sync_lamp_preview
    @lamp_solo = false if @coast.graphics.local == 0 || selected_channel() == 0
    @lamp_depth = false if @coast.graphics.local == 0 || selected_channel() == 0
    @lamp_split = false if !@editing || !@session.editor.lighting?() || !@coast.graphics.enhanced || @coast.graphics.local == 0

  -> light_toggle(action)
    return if !@editing || !@session.editor.lighting?()
    if @coast.graphics.local == 0
      @session.notify("Enable lamp shadows")
    elsif action == "lamp_solo" || action == "lamp_depth"
      if selected_channel() == 0
        @session.notify(@session.editor.selected < 0 ? "Select a lamp first" : "Lamp is off at this time")
      else
        @lamp_solo = !@lamp_solo if action == "lamp_solo"
        @lamp_depth = !@lamp_depth if action == "lamp_depth"
        @session.notify("")
    elsif !@coast.graphics.enhanced
      @session.notify("Enable Enhanced rendering")
    else
      @lamp_split = !@lamp_split
      @session.notify("")

  -> landmark?(i)
    k = @grid.tiles[i]
    (k == "B" || ("RPM".include?(k) && @v.seen[i])) && !@v.used[i]

  -> lamp_depth_controls?
    @editing && @session.editor.lighting?() && !@calendar && !@surface_open && @session.editor.report == nil

  -> over_lamp_depth?
    return false if !lamp_depth_controls?()
    @ui.inside(@ui.w-217,@ui.h-105,195,36) || (@lamp_depth && @ui.inside(@ui.w-358,@ui.h-340,336,228))

  # Read the current cube even on paused tour frames. Gold is close
  # to the bulb. Dark blue means the ray reached the end of its range.
  -> panorama(index,x,y)
    s = @coast.scene
    return false if index < 0 || index >= s.light_grid.count
    @ui.box(x,y,336,228,0x051d2bfa)
    @ui.box(x,y,336,3,@aqua)
    @ui.cap(x+13,y+14,"LAMP [index+1]   /   DEPTH",@white)
    @ui.text(x+236,y+12,"6 x [s.local_shadows.pixels] px",16,@aqua,1)
    if !s.lamp_panorama(index,x+8,y+38,320,160)
      @ui.text(x+65,y+102,"Lamp view unavailable",18,@gold)
      return false
    ["N","E","S","W"].each_with_index ->(label,i)
      @ui.box(x+38+i*80,y+39,20,20,0x041824d9)
      @ui.text(x+42+i*80,y+41,label,15,@white,1)
    reach = s.light_grid.volumes[index][3]
    @ui.disk(x+18,y+212,4,0xffb04aff)
    @ui.text(x+29,y+204,"Near",15,@white)
    @ui.disk(x+91,y+212,4,@aqua)
    @ui.text(x+102,y+204,"Mid",15,@white)
    @ui.disk(x+155,y+212,4,0x2074a0ff)
    @ui.text(x+166,y+204,"Far",15,@white)
    @ui.text(x+218,y+204,"[reach] tile range",15,@aqua,1)
    true

  -> command(hover, time, menu, mute, browsing = false)
    @action = ""
    @playing_back = @session.mode == "replay"
    @w = @ui.w
    @h = @ui.h
    @hover = hover
    @time = time
    return @atlas.command if browsing
    if @editing
      if @lamp_split && !menu
        center = @w / 2
        @ui.box(center-1,0,3,@h,0x03202c88)
        @ui.box(center,0,1,@h,@white)
        @ui.disk(center,@h / 2,4,@gold)
        @ui.box(center-103,83,92,30,@slate)
        @ui.box(center+11,83,110,30,@slate)
        @ui.cap(center-87,91,"FIXED",@gold)
        @ui.cap(center+26,91,"FILTERED",@aqua)
      chart_grid() if !@lamp_solo && !@lamp_split
    markers() if !@editing
    @planner.trace if @planner.active
    if @hover >= 0 && !menu
      outline()
    if @editing
      tools()
      if !menu && lamp_depth_controls?()
        panorama(selected_channel()-16,@w-358,@h-340) if @lamp_depth
        button(@w-217,@h-105,195,36,@lamp_depth ? "Close depth    P" : "Lamp depth    P","lamp_depth",@lamp_depth,16)
    else
      expedition()
    if menu
      @action = ""
      @ui.modal
      pause(mute)
    elsif !@editing && !@playing_back && @v.status != "sailing"
      @action = ""
      @ui.modal
      outcome()
    @action

  -> button(x,y,w,h,label,action,selected = false,size = 18)
    @action = action if @ui.button(x,y,w,h,label,selected,size)

  -> sx(i)
    @camera.project_x(i % @grid.width, i / @grid.width)

  -> pixels_per_tile
    @camera.height / @camera.span

  -> sy(i, lift = ~0.0)
    @camera.project_y(i % @grid.width, @coast.altitude(@grid,i) + lift, i / @grid.width)

  -> chart_grid
    w = @grid.width
    d = @grid.depth
    x = -~0.5
    while x < w
      a = -~0.5
      b = d - ~0.5
      @ui.line(@camera.project_x(x,a),@camera.project_y(x,0,a),@camera.project_x(x,b),@camera.project_y(x,0,b),1,0x9be0d934)
      x += 1
    z = -~0.5
    while z < d
      a = -~0.5
      b = w - ~0.5
      @ui.line(@camera.project_x(a,z),@camera.project_y(a,0,z),@camera.project_x(b,z),@camera.project_y(b,0,z),1,0x9be0d934)
      z += 1
    if @corner >= 0
      @ui.diamond(sx(@corner),sy(@corner),9,@gold)
    e = @session.editor
    if e.audio?
      sound_overlay(e)
      return
    elsif e.lighting?
      lamp_overlay(e)
      return
    elsif e.tool == "terrain" && @hover >= 0 && @corner < 0
      footprint(e,@hover)
    elsif e.tool != "terrain"
      object_markers(e)
      layout_markers(e,@hover) if e.tool == "layout" && @hover >= 0
    return if @camera.height / @camera.span < 13
    if !@clip_grid
      terrain_points(0,@grid.count)
      return
    rect = @camera.cell_bounds(@grid,@coast.surfaces.last,2)
    # The grid lines above start at fractional tile edges. Marker
    # indices must stay integral for row division in sy().
    row = rect[1]
    while row < rect[3]
      terrain_points(row*w+rect[0],row*w+rect[2])
      row += 1

  -> object_markers(e)
    props = e.level.props
    bounds = @camera.cell_bounds(@grid,@coast.surfaces.last,14)
    if (bounds[2]-bounds[0])*(bounds[3]-bounds[1]) < props.size
      row = bounds[1]
      while row < bounds[3]
        i = row*@grid.width+bounds[0]
        while i < row*@grid.width+bounds[2]
          object_marker(i,e.selected) if props[i] != nil
          i += 1
        row += 1
    else
      props.keys.each ->(i) object_marker(i,e.selected)

  -> object_marker(i,selected)
    x = sx(i)
    return if x < -14 || x > @ui.w+14
    y = sy(i)
    return if y < -14 || y > @ui.h+14
    @ui.diamond(x,y,i == selected ? 11 : 6,i == selected ? @gold : @aqua)

  -> layout_markers(e,i)
    plan = e.layout_at(i)
    plan.cells.each ->(n)
      x = sx(n)
      if x >= -9 && x <= @ui.w+9
        y = sy(n)
        if y >= -9 && y <= @ui.h+9
          @ui.disk(x,y,6,@slate)
          @ui.disk(x,y,4,@gold)
    plan.occupied.each ->(n) @ui.diamond(sx(n),sy(n),10,0xff846aff)
    @ui.diamond(sx(e.anchor),sy(e.anchor),13,@gold) if e.anchor >= 0
    @ui.diamond(sx(i),sy(i),13,@white)

  -> terrain_points(i,last)
    while i < last
      if @grid.tiles[i] != "." && @grid.tiles[i] != "~"
        a = sx(i)
        if a >= -2 && a < @w+2
          b = sy(i)
          @ui.disk(a,b,2,0xfff3d075) if b >= -2 && b < @h+2
      i += 1

  -> footprint(e,i)
    @w = @ui.w
    @h = @ui.h
    @ui.diamond(sx(e.anchor),sy(e.anchor),9,@gold) if e.anchor >= 0
    changes = e.preview(i)
    return if changes.size == 0
    cx = @camera.project_x(0,0)
    cy = @camera.project_y(0,0,0)
    ux = @camera.project_x(0,~0.94)-cx
    uy = @camera.project_y(0,0,~0.94)-cy
    vx = @camera.project_x(~0.94,0)-cx
    vy = @camera.project_y(~0.94,0,0)-cy
    margin = @camera.height / @camera.span
    changes.each ->(change)
      n = change[0]
      a = sx(n)
      if a >= -margin && a < @w+margin
        k = change[1]
        h = change[2]
        height = @coast.surfaces[h]
        height = ~0.0 if ".~".include?(k)
        height = ~0.12 if k == "s"
        b = @camera.project_y(n % @grid.width,height,n / @grid.width)
        if b >= -margin && b < @h+margin
          old = sy(n)
          shade = b < old ? 0x4affdaa0 : 0xf49065b0
          shade = 0xffda6e9c if k != @grid.tiles[n]
          if e.foliage?()
            shade = e.brush == "clear_flora" ? 0xeaffff88 : [0xff705caa,0xb69affaa,0xffcd60aa][e.plant]
          ccall("w_tu_tile",a-(ux+vx)*~0.5,b-(uy+vy)*~0.5,ux,uy,vx,vy,shade)
          if (old-b).abs > 3 && margin > 18
            @ui.line(a,old,a,b,~1.8,0xfff7dfff)
            @ui.disk(a,b,~2.7,0xfff7dfff)

  -> landmark_y(i)
    k = @grid.tiles[i]
    return sy(i,~2.22)-13 if k == "B"
    return sy(i,~1.05)-8 if k == "M"
    return sy(i,~1.67)-8 if k == "R"
    sy(i,~0.7)

  -> lamp_marker(i,item)
    p = item.offset
    x = i%@grid.width+p[0]
    z = i / @grid.width+p[1]
    y = @coast.altitude(@grid,i)+item.height*~0.25
    [@camera.project_x(x,z),@camera.project_y(x,y,z)]

  -> lamp_pick(x,y,hit)
    distance = 13
    @session.level.lamps.each ->(i,item)
      p = lamp_marker(i,item)
      d = Math.hypot(p[0]-x,p[1]-y)
      if d < distance
        hit = i
        distance = d
    hit

  -> lamp_overlay(e)
    index = (e.tool == "lamp_place" || e.tool == "lamp_move") && @hover >= 0 ? @hover : e.selected
    if index >= 0
      p = e.lamp
      ground = @coast.altitude(@grid,index)
      light = p.light(index%@grid.width,ground,index / @grid.width)
      tip = lamp_marker(index,p)
      foot = @camera.project_y(light.x,ground,light.z)
      @ui.line(tip[0],tip[1],tip[0],foot,~1.6,@white)
      # Cross-section of the light sphere at the placement's base height.
      r = Math.sqrt([p.radius*p.radius-(light.y-ground)*(light.y-ground),~0.0].max)
      a = @camera.project_x(light.x+r,light.z)
      b = @camera.project_y(light.x+r,ground,light.z)
      64.times ->(j)
        angle = (j+1)*~0.09817477042
        x = light.x+r*Math.cos(angle)
        z = light.z+r*Math.sin(angle)
        c = @camera.project_x(x,z)
        d = @camera.project_y(x,ground,z)
        @ui.line(a,b,c,d,~1.8,p.color)
        a = c
        b = d
      if p.aim > 0
        axis = light.direction
        reach = [p.radius,(ground-light.y) / axis[1]].min
        x = light.x+axis[0]*reach
        z = light.z+axis[2]*reach
        a = @camera.project_x(x,z)
        b = @camera.project_y(x,light.y+axis[1]*reach,z)
        @ui.line(tip[0],tip[1],a,b,3,@white)
        @ui.diamond(a,b,6,p.color)
      @ui.disk(tip[0],tip[1],5,p.color)
    e.level.lamps.each ->(i,item)
      point = lamp_marker(i,item)
      active = item.enabled?(@coast.lighting.preview == 2,@coast.high)
      a = point[0]
      b = point[1]
      @ui.disk(a,b,12,@white) if i == e.selected
      @ui.disk(a,b,10,@slate)
      @ui.diamond(a,b,7,active ? item.color : 0x8196a0ff)
      @ui.disk(a,b,3,@slate) if !active

  -> sound_pick(x,y,hit)
    limit = 11
    @session.level.sounds.keys.each ->(i)
      distance = Math.hypot(sx(i)-x,sy(i)-y)
      if distance < limit
        limit = distance
        hit = i
    hit

  -> sound_overlay(e)
    point = e.emitter
    ghost = e.tool == "sound_place" || e.tool == "sound_move"
    index = ghost && @hover >= 0 ? @hover : e.selected
    if index >= 0
      x = index%@grid.width
      z = index / @grid.width
      y = @coast.altitude(@grid,index)
      a = @camera.project_x(x+point.radius,z)
      b = @camera.project_y(x+point.radius,y,z)
      80.times ->(j)
        angle = (j+1)*~0.07853981634
        u = x+point.radius*Math.cos(angle)
        v = z+point.radius*Math.sin(angle)
        c = @camera.project_x(u,v)
        d = @camera.project_y(u,y,v)
        @ui.line(a,b,c,d,4,0x06162699)
        @ui.line(a,b,c,d,2,@gold)
        a = c
        b = d
    e.level.sounds.each ->(i,item)
      active = item.enabled?(@coast.lighting.preview == 2,@coast.high)
      tint = i == e.selected ? @gold : (active ? @aqua : 0x81a0a8ff)
      x = sx(i)
      y = sy(i)
      @ui.disk(x,y,11,@slate)
      @ui.line(x-4,y-2,x-4,y+3,2,tint)
      @ui.line(x,y-6,x,y+6,2,tint)
      @ui.line(x+4,y-4,x+4,y+4,2,tint)

  # A hill may be closer to the camera than a reachable dot. Honor the
  # point the player actually clicked before falling back to a terrain hit.
  -> target(mx,my,hit)
    best = [~9.0,@camera.height / @camera.span*~0.30].min
    @moves.each ->(i)
      p = marker(i)
      distance = Math.hypot(p[0]-mx,p[1]-my)
      if distance < best
        best = distance
        hit = i
    @crossings.each ->(i)
      p = marker(i)
      distance = Math.hypot(p[0]-mx,p[1]-my)
      if distance < best
        best = distance
        hit = i
    if @camera.height / @camera.span >= 18
      @landmarks.each ->(i)
        if @planner.active || @v.routes.distance[i] > 0 || @grid.tiles[i] == "M"
          distance = Math.hypot(sx(i)-mx,landmark_y(i)-my)
          if distance < best
            best = distance
            hit = i
    hit

  # In close views a center dot on the far side of a crew member can
  # land on their face. Try alternate positions on the same tile, using
  # the identical projection for drawing, route previews and click tests.
  -> covers?(actor,a,b,pixels)
    return false if actor == nil || !actor.visible
    dx = a-@camera.project_x(actor.x,actor.z)
    return false if dx.abs > pixels*actor.scale*~0.33+5
    top = @camera.project_y(actor.x,actor.y+actor.scale*~0.93,actor.z)
    bottom = @camera.project_y(actor.x,actor.y,actor.z)
    b >= top-~0.13*pixels && b <= bottom+~0.1*pixels

  -> marker(i)
    a = sx(i)
    b = sy(i)
    px = @camera.height / @camera.span
    return [a,b] if px < 78 || a < 0 || a > @camera.width || b < 0 || b > @camera.height
    return [a,b] if !covers?(@coast.courier,a,b,px) && !covers?(@coast.companion,a,b,px)
    x = i % @grid.width
    z = i / @grid.width
    y = @coast.altitude(@grid,i)
    [~0.24,~0.39].each ->(d)
      [[d,0],[-d,0],[0,d],[0,-d],[d,-d],[-d,d],[d,d],[-d,-d]].each ->(shift)
        u = @camera.project_x(x+shift[0],z+shift[1])
        v = @camera.project_y(x+shift[0],y,z+shift[1])
        return [u,v] if !covers?(@coast.courier,u,v,px) && !covers?(@coast.companion,u,v,px)
    [a,b]

  -> markers
    pixels = @camera.height / @camera.span
    @landmarks.each ->(i)
      k = @grid.tiles[i]
      a = sx(i)
      b = landmark_y(i)
      if k == "B"
        @ui.disk(a,b,11,@slate)
        @ui.diamond(a,b,6,@gold)
      elsif k == "P"
        ccall("w_tu_halo",a,b,[32,pixels].min,0x48fff1ae,0x48fff100)
      elsif k == "M"
        @ui.disk(a,b,12,@slate)
        @ui.diamond(a,b,9,0xf986ccff)
        @ui.diamond(a,b,4,@v.trade?(i) ? @white : @slate)
      else
        @ui.disk(a,b,13,@slate)
        @ui.disk(a,b,10,0xff5c40ff)
        @ui.line(a-9,b,a+9,b,5,@white)
        @ui.line(a,b-9,a,b+9,5,@white)
        @ui.disk(a,b,5,@slate)
    @crossings.each ->(i)
      p = marker(i)
      a = p[0]
      b = p[1]
      r = [~10.0,pixels*~0.42].min
      @ui.disk(a,b,r,@slate)
      @ui.line(a-r/2,b,a+r/2,b,2,@aqua)
      @ui.line(a,b-r/2,a,b+r/2,2,@aqua)
    radius = [~4.4,pixels*~0.18].min
    @moves.each ->(i)
      p = marker(i)
      a = p[0]
      b = p[1]
      @ui.disk(a,b,radius,0x103032ce)
      @ui.disk(a,b,radius*~0.61,0xfffbd5ff)
    tip = @coast.courier.socket(@coast.keeper.head,0,~0.39,0)
    a = @camera.project_x(tip[0],tip[2])
    b = @camera.project_y(tip[0],tip[1],tip[2]) - 9 + Math.sin(@time*3)*3
    @ui.disk(a,b,11,@slate)
    @ui.diamond(a,b,7,@gold)
    @ui.disk(a,b,3,@gold)
    @ui.line(a,b+7,a,b+14,2,@gold)

  -> outline
    i = @hover
    x = i % @grid.width
    z = i / @grid.width
    y = @coast.altitude(@grid,i)
    color = @gold
    if !@editing && !@planner.active && @v.routes.distance[i] > 0
      prev = [sx(@v.pos),sy(@v.pos)]
      @v.routes.path(i).each ->(n)
        p = marker(n)
        @ui.line(prev[0],prev[1],p[0],p[1],6,0x00243399)
        @ui.line(prev[0],prev[1],p[0],p[1],3,@gold)
        @ui.disk(p[0],p[1],5,@gold)
        prev = p
    points = [[-~0.49,-~0.49],[~0.49,-~0.49],[~0.49,~0.49],[-~0.49,~0.49],[-~0.49,-~0.49]]
    px = ~0.0
    py = ~0.0
    points.each_with_index ->(d, j)
      ax = @camera.project_x(x + d[0],z + d[1])
      ay = @camera.project_y(x + d[0],y,z + d[1])
      @ui.line(px,py,ax,ay,~2.5,color) if j > 0
      px = ax
      py = ay
    k = @grid.tiles[i]
    return if !@editing && k == "."
    name = k == "=" ? "Bridge" : @labels[@kinds.index(k)]
    if @planner.active
      info = @v.seen[i] ? "Pin   [x+1], [z+1]" : "Scout   [x+1], [z+1]"
    elsif @editing
      e = @session.editor
      info = "[name]   [x+1], [z+1]   h [@grid.heights[i]]"
      if e.tool == "terrain" && @corner < 0 && e.brush != "?"
        changed = e.preview(i).size
        info = "[x+1], [z+1]   h[@grid.heights[i]]     [changed] edits" if changed > 0
      p = @session.level.props[i]
      if e.audio?
        point = @session.level.sounds[i]
        info = point == nil ? "Sound   [x+1], [z+1]" : @session.sound_name(point.key).slice(0,14)+"   [point.volume]%"
      elsif e.lighting?
        lamp = e.level.lamps[i]
        info = lamp == nil ? "Light   [x+1], [z+1]" : Lamp.palette[lamp.hue]+"   /   "+lamp.direction
      elsif e.tool == "layout"
        plan = e.layout_at(i)
        info = "[e.pattern]   +[plan.cells.size]   /   [plan.occupied.size] skipped"
      elsif e.tool != "terrain" && p != nil
        info = @session.model_name(p.key).slice(0,17) + "  [p.size]%"
    elsif !@v.seen[i]
      info = "Uncharted"
    elsif k == "M"
      info = @v.trade?(i) ? "Prism   1 wood + 1 AP" : "Trade from next tile"
      info = "Stall sold out" if @v.used[i]
    elsif @v.bridge?(i)
      info = "Build   1 wood + 2 AP"
    elsif k == "s" && @v.high?
      info = i == @v.pos ? "Refuge post" : "Flooded until dawn"
    elsif k == "~"
      info = "Build from next tile"
    elsif i == @v.pos
      info = "Current position"
    elsif @v.routes.distance[i] > 0
      name = "Empty camp" if k == "R" && @v.used[i]
      name = "Port first" if k == "R" && !@v.used[i] && @v.escort
      info = "[name]   [@v.routes.distance[i]] AP"
    else
      info = k == "^" ? "Impassable" : "Out of range"
    a = @ui.mx + 17
    a = @ui.mx - 213 if a + 196 > @w
    @ui.box(a,@ui.my + 14,196,32,0x081f2eee)
    @ui.text(a+10,@ui.my+21,info,17,@white,1)

  -> logo(x,y)
    @ui.diamond(x,y,18,@gold)
    @ui.diamond(x,y,8,@gold)
    @ui.line(x,y-24,x,y+24,2,@gold)
    @ui.line(x-12,y,x+12,y,1,@gold)

  -> expedition
    @ui.panel(22,22,304,81)
    logo(59,63)
    @ui.cap(96,36,@playing_back ? "REPLAY" : (@session.mode == "test" ? "PLAYTEST" : "T I D E L I G H T"),@gold)
    @ui.text(94,53,@session.title,32,@white,2)
    if @v.tidal || @v.crews > 0
      @ui.panel(22,103,304,64)
      if @v.tidal
        @ui.cap(39,114,@v.high? ? "HIGH TIDE" : "LOW TIDE",@v.high? ? 0x8fdcffff : @gold)
      if @v.crews > 0
        @ui.cap(183,114,"SAFE  [@v.rescued]/[@v.crews]",@aqua)
      hint = @v.tidal ? (@v.high? ? "Bars closed until tomorrow" : "Bars flood at dawn") : "Survey locates a rescue camp"
      if @v.tidal && @v.level.tides != "LH"
        change = @v.level.next_change(@v.day)
        hint = @v.high? ? "Bars reopen on day [change]" : "Bars flood on day [change]"
        hint = @v.high? ? "Bars closed until the storm" : "Bars open until the storm" if change > @v.level.days
        hint = "Escort   /   "+hint if @v.escort
        hint = "Escort home before the storm" if @v.escort && change > @v.level.days
      elsif @v.escort
        hint = "Crew in tow. Return to port."
      @ui.text(39,137,hint,17,@white)
    x = @w / 2 - 148
    @ui.panel(x,22,296,81)
    @ui.cap(x+18,37,"DAY  [@v.day] / [@v.level.days]",@v.day == @v.level.days ? 0xff8065ff : @gold)
    @ui.cap(x+152,37,"ACTIONS  [@v.ap]")
    8.times ->(j)
      @ui.box(x+18+33*j,65,28,12,j < @v.ap ? @gold : 0x33525cff)
    if @playing_back
      button(@w-186,22,164,44,"Leave replay","stop_replay")
    else
      button(@w-338,22,88,44,"Atlas","atlas") if @session.mode == "play"
      button(@w-242,22,129,44,@session.mode == "test" ? "Back to edit" : "Chart editor","edit")
      button(@w-105,22,83,44,"Menu","menu")
    y = @h - 110
    if @planner.active
      command = @planner.panel(@w,y)
      @action = command if command != ""
      return
    @ui.panel(22,y,465,88)
    if @v.total == 0
      @ui.cap(40,y+17,"RESCUE     /     [@v.rescued] OF [@v.crews] HOME",@aqua)
    else
      @ui.cap(40,y+17,"BEACONS  [@v.lit]/[@v.total]",@gold)
      @ui.cap(202,y+17,"PRISMS  [@v.prisms]",@aqua)
    @ui.cap(345,y+17,"WOOD  [@v.wood]")
    note = @session.notice == "" ? @v.note : @session.notice
    note = "Out of actions. End the day to continue." if !@playing_back && @v.ap == 0 && @session.notice == ""
    @ui.text(40,y+46,note,19,@white)
    if @playing_back
      playback(y)
      return
    @ui.panel(@w-399,y,377,88)
    if @ui.gamepad
      button(@w-384,y+14,80,39,"Plan","plan",false,16)
      button(@w-297,y+14,112,39,"X  Survey  2 AP","survey",false,14)
      button(@w-178,y+14,141,39,"Y    End day","rest",true,16)
      @ui.text(@w-382,y+60,"A   Move     /     View   Plan     /     Menu   Controls",16,@aqua,1)
    else
      button(@w-384,y+14,80,39,"Plan   P","plan",false,16)
      button(@w-297,y+14,112,39,"Survey  2 AP","survey",false,16)
      button(@w-178,y+14,141,39,"End day   Space","rest",true,16)
      @ui.text(@w-382,y+60,"Click to move    /    Q E rotate    /    G follow crew",16,0xb7d5d4ff)

  -> playback(y)
    r = @session.replay
    x = @w - 493
    @ui.panel(x,y,471,88)
    button(x+14,y+12,62,34,"Start","first")
    button(x+84,y+12,78,34,"Back","prev")
    label = r.cursor == r.length ? "Replay" : (r.running ? "Pause" : "Play")
    button(x+170,y+12,87,34,label,"pause",true)
    button(x+265,y+12,80,34,"Step","step")
    button(x+353,y+12,104,34,"Finish","finish")
    @ui.text(x+14,y+57,"[r.cursor] / [r.length]",16,@white,1)
    @ui.box(x+111,y+63,345,4,0x4d6a78ff)
    a = r.position(345)
    @ui.box(x+111,y+63,a,4,@gold)
    @ui.disk(x+111+a,y+65,6,@gold)
    if @ui.inside(x+110,y+51,348,28) && @ui.click
      @action = "seek" + r.target(@ui.mx-x-111,345).to_s

  -> planting_tools(e)
    @ui.cap(30,184,"MEADOW PLANTS",@gold)
    Island.plants.each_with_index ->(name,i)
      x = 30+i%2*120
      y = 207+i / 2*35
      button(x,y,112,30,name,"plant_[i]",e.brush == "flora" && e.plant == i,16)
      @ui.box(x,y,5,30,[0xff705cff,0xb69affff,0xffcd60ff][i])
    button(150,242,112,30,"Erase","clear_flora",e.brush == "clear_flora",16)
    @ui.cap(30,281,"PLANTS PER TILE",@aqua)
    Island.densities.each_with_index ->(n,i)
      button(30+i*79,304,74,27,"[n]","density_[i]",e.density == n && e.brush == "flora",16)
    button(30,337,232,24,"Back to terrain     J","foliage",false,15)

  -> tools
    e = @session.editor
    @ui.panel(12,12,268,@h-24)
    @ui.cap(30,30,"T U R E A L   /   SLOT [@session.slot]",@gold)
    @ui.text(28,48,"Chart editor",32,@white,2)
    button(30,93,112,35,"Playtest","test",true)
    button(150,93,112,35,"Resume","leave")
    button(26,138,56,32,"Terrain","terrain",e.tool == "terrain",14)
    button(85,138,62,32,"Objects","objects",e.objects?(),14)
    button(150,138,56,32,"Sound","sounds",e.audio?(),14)
    button(209,138,56,32,"Lights","lamps",e.lighting?(),14)
    if e.tool == "terrain"
      if e.foliage?()
        planting_tools(e)
      else
        @kinds.each_with_index ->(k,i)
          x = 30 + (i % 2) * 120
          y = 176 + (i / 2) * 24
          button(x,y,112,22,@labels[i],"brush[i]",e.brush == k,15)
          @ui.box(x,y,5,22,@colors[i])
        button(150,344,112,22,"Foliage   J","foliage",false,15)
        @ui.box(150,344,5,22,0xb69affff)
      button(30,368,46,34,"R [e.radius]","radius",false,16)
      button(82,368,62,34,e.shape,"shape",e.shaped?(),16)
      button(150,368,50,34,"Fill","fill",e.fill,16)
      button(206,368,56,34,"Pick","pick",e.brush == "?",16)
    elsif e.audio?
      audio_tools(e)
    elsif e.lighting?
      lamp_tools(e)
    else
      objects(e)
    button(30,410,112,34,"Undo [e.past.size]","undo")
    button(150,410,112,34,"Redo [e.future.size]","redo")
    @ui.cap(30,465,"DAYS   [e.level.days]")
    button(172,455,42,34,"-","less")
    button(220,455,42,34,"+","more")
    button(30,503,112,34,"Slot  [@session.slot]","slot")
    button(150,503,112,34,"New","new")
    button(30,545,112,34,"Open","open")
    button(150,545,112,34,"Save","save",true)
    @ui.text(30,592,@session.notice,15,@gold)
    @ui.text(30,623,"[e.level.grid.width] x [e.level.grid.depth] tiles",17,@white)
    button(172,613,42,34,"-","shrink")
    button(220,613,42,34,"+","grow")
    if @h >= 790 && e.audio?
      @ui.cap(30,680,"SOUND LAYER",@gold)
      @ui.text(30,707,"Drop a PCM16 WAV loop",17,@white)
      @ui.text(30,730,"30 seconds   /   4 MiB max",17,@white)
      @ui.text(30,754,"[e.level.sounds.size] placed   /   [e.level.waves.size] custom clips",17,@aqua)
    elsif @h >= 790 && e.lighting?
      @ui.cap(30,680,"LIGHT LAYER",@gold)
      @ui.text(30,707,"[e.level.lamps.size] / 256 lights",17,@white)
      @ui.text(30,730,"Size shapes the shadow.",16,@white)
      @ui.text(30,754,@lamp_split ? "Split shows a live preview" : "L cycles the time of day",16,@aqua)
    elsif @h >= 790 && e.tool == "layout"
      @ui.cap(30,680,"OBJECT LAYOUT",@gold)
      @ui.text(30,707,"Drag between two tiles",17,@white)
      @ui.text(30,730,"Step sets tile spacing",17,@white)
      @ui.text(30,754,"[e.level.props.size] placed   /   Z to undo",17,@aqua)
    elsif @h >= 790 && e.tool != "terrain"
      @ui.cap(30,680,"OBJECT LAYER",@gold)
      @ui.text(30,707,"Drop a model or chart",17,@white)
      @ui.text(30,730,"Arrow keys nudge   /   R turns",17,@white)
      @ui.text(30,754,"[e.level.props.size] placed   /   [@session.models.size] models",17,@aqua)
    elsif @h >= 790 && e.foliage?()
      @ui.cap(30,680,"FOLIAGE    /    J",@gold)
      @ui.text(30,707,"Paint on meadow tiles.",17,@white)
      @ui.text(30,730,"B changes the brush shape.",17,@white)
      @ui.text(30,754,"[e.level.flora.size] tiles planted",17,@aqua)
    elsif @h >= 790 && e.shaped?()
      @ui.cap(30,680,"PRECISION BRUSH   /   B",@gold)
      hint = e.shape == "Line" ? "R sets the line radius." : "Drag between two corners."
      @ui.text(30,707,e.brush == "level" ? "Start at the target height." : hint,17,@white)
      @ui.text(30,730,"Release to apply the preview.",17,@white)
      @ui.text(30,754,"Release off chart to cancel.",17,@aqua)
    elsif @h >= 790 && (e.brush == "level" || e.brush == "smooth")
      @ui.cap(30,680,"SCULPT TERRAIN",@gold)
      if e.brush == "level"
        @ui.text(30,707,"Start on the desired height.",17,@white)
        @ui.text(30,730,"Drag to level nearby land.",17,@white)
      else
        @ui.text(30,707,"Soften steep changes by",17,@white)
        @ui.text(30,730,"one step per stroke.",17,@white)
      @ui.text(30,754,"Mint rises. Orange falls.",17,@aqua)
    elsif @h >= 790
      @ui.cap(30,680,"COPY A REGION",@gold)
      @ui.text(30,707,"C at each corner to copy",17,@white)
      @ui.text(30,730,"X to rotate    /    V to paste",17,@white)
      if e.stamp != nil
        @ui.text(30,754,"Stamp   [e.stamp.width] x [e.stamp.depth]",17,@aqua)
    if e.audio?
      button(@w-722,22,107,44,"Listen","audition",true)
    elsif e.lighting?
      button(@w-722,22,107,44,e.lamp.mounting,"lamp+6",e.lamp.mount > 0,16)
    else
      button(@w-722,22,107,44,"Surface","surface",@surface_open)
    button(@w-607,22,105,44,"Tides    T","calendar",@calendar)
    button(@w-494,22,93,44,"Export","export")
    object = e.objects?() && e.object.key.size > 64
    if e.audio?
      @ui.panel(@w-393,22,137,44)
      @ui.text(@w-379,35,"[e.level.sounds.size] / 128 sounds",16,@aqua,1)
    elsif e.lighting?
      button(@w-393,22,137,44,e.level.moonlit ? "Night only" : "Day cycle","clock",e.level.moonlit,17)
    elsif object
      button(@w-393,22,65,44,"View","inspect",false,16)
      button(@w-321,22,65,44,"LOD","lod_panel",@detail_panel.active,16)
    else
      button(@w-393,22,137,44,"Inspect asset","inspect")
    button(@w-248,22,135,44,e.report == nil ? "Check chart" : "Close report","check")
    button(@w-105,22,83,44,"Menu","menu")
    report(e.report) if e.report != nil
    surface_panel(e) if @surface_open && e.report == nil
    tide_panel(e) if @calendar
    @detail_panel.draw((pixels_per_tile()*e.object.size*~0.01).round,@coast.scene.lod_enabled) if @detail_panel.active
    phase = ["Day","Dusk","Night"][@coast.lighting.preview]
    button(@w-761,@h-62,131,40,"Photo   F10","photo") if @w >= 1060
    button(@w-622,@h-62,161,40,"Light   [phase]    L","lighting",@coast.lighting.preview > 0)
    if e.lighting?()
      button(@w-453,@h-62,200,40,@lamp_solo ? "All lamps     O" : "Solo selected     O","lamp_solo",@lamp_solo,16)
      button(@w-245,@h-62,223,40,@lamp_split ? "Close split     I" : "Compare shadows     I","lamp_split",@lamp_split,16)
      return
    @ui.panel(@w-453,@h-62,431,40)
    hint = "Arrows nudge   /   R turns   /   Drop a model or chart"
    hint = "B   Layout     /     Gold adds     /     Red skips occupied tiles" if e.tool == "layout"
    hint = "Drag to pan   /   Drop PCM16 WAV   /   L changes light" if e.audio?
    hint = "B   Brush shape    /    Q E rotate    /    F center    /    Z Y undo redo" if e.tool == "terrain"
    hint = "LS   Tools     /     Hold A   Paint     /     X   Undo     /     Y   Redo" if @ui.gamepad
    @ui.text(@w-439,@h-50,hint,16,@white)

  -> lamp_tools(e)
    p = e.lamp
    ["Place","Select","Move","Erase"].each_with_index ->(label,i)
      action = "lamp_"+label.downcase
      button(30+59*i,177,55,30,label,action,action == e.tool,14)
    modes = {"always":"Always","night":"Night","day":"Day","high":"High tide","low":"Low tide"}
    labels = [Lamp.palette[p.hue],"Power   [p.power]","Range   [p.radius]","Height   [p.height*~0.25]",p.direction,modes[p.when_active]]
    labels.push("Size   "+p.size_name)
    labels.each_with_index ->(label,i)
      top = 212+i*28
      field = i == 6 ? 7 : i
      @ui.text(i == 0 ? 52 : 30,top+6,label,16,@white,1)
      @ui.disk(37,top+14,7,p.color) if i == 0
      button(172,top,42,26,"<","lamp-[field]")
      button(220,top,42,26,">","lamp+[field]")

  -> weather_panel(state,x,y)
    names = @clouds ? Weather.names : SeaState.names
    pick = @clouds ? "sky" : "preset"
    edit = @clouds ? "cloud" : "swell"
    selected = state == nil ? 0 : -1
    4.times ->(i)
      preset = @clouds ? Weather.preset(i+1) : SeaState.preset(i+1)
      selected = i+1 if state != nil && preset.values == state.values
    @ui.cap(x+18,y+57,@clouds ? "CLOUD LAYER" : "SEA STATE",@gold)
    button(x+189,y+47,123,32,names[0],pick+"0",selected == 0,16)
    4.times ->(i)
      a = x+17+i%2*150
      b = y+87+i / 2*40
      button(a,b,145,34,names[i+1],pick+"[i+1]",selected == i+1,16)
    @ui.box(x+18,y+174,293,1,0x315062ff)
    if @clouds
      current = state || Weather.preset(2)
      labels = ["Travel","Speed","Size","Cover","Opacity"]
      data = [SeaState.directions[current.heading],current.speed.to_s,current.scale.to_s,current.cover.to_s,current.opacity.to_s]
    else
      current = state || SeaState.preset(2)
      labels = ["Travel","Swell","Speed","Foam","Color","Finish"]
      data = [SeaState.directions[current.heading],current.height.to_s,current.speed.to_s,current.foam.to_s,SeaState.colors[current.tint],SeaState.finishes[current.finish]]
    labels.each_with_index ->(label,j)
      b = @clouds ? y+186+39*j : y+180+34*j
      @ui.text(x+18,b+7,label,17,@white)
      @ui.text(x+107,b+7,state == nil ? "-" : data[j],17,@aqua,1)
      button(x+222,b,42,32,"<",edit+"-[j]",false,16)
      button(x+270,b,42,32,">",edit+"+[j]",false,16)
    @ui.box(x+18,y+386,293,1,0x315062ff)
    hint = state == nil ? "Choose a preset or adjust a control." : "Z   Undo      Y   Redo      T   Close"
    @ui.text(x+18,y+401,hint,16,@aqua)

  -> tide_panel(e)
    level = e.level
    cycle = level.tides
    x = @w-351
    y = 74
    @ui.panel(x,y,329,437)
    @ui.text(x+17,y+12,@clouds ? "Clouds" : (@waves ? "Waves" : "Tide table"),26,@white,2)
    button(x+120,y+10,65,30,@waves ? "Tides" : "Waves","waves",false,15)
    button(x+190,y+10,69,30,@clouds ? "Tides" : "Clouds","clouds",false,15)
    button(x+264,y+10,48,30,"X","calendar",false,16)
    if @clouds || @waves
      weather_panel(@clouds ? level.weather : level.sea,x,y)
      return
    @ui.cap(x+18,y+60,"REPEAT   /   [cycle.size] DAYS",@gold)
    button(x+222,y+48,42,34,"-","short_tide")
    button(x+270,y+48,42,34,"+","long_tide")
    8.times ->(i)
      a = x+17+i%4*75
      b = y+93+i / 4*51
      if i < cycle.size
        high = cycle[i] == "H"
        label = high ? "High" : "Low"
        button(a,b,69,45,"[i+1]   [label]","phase[i+1]",false,15)
        @ui.box(a,b+41,69,4,high ? 0x70d8ffff : @gold)
      else
        @ui.box(a,b,69,45,0x081b25aa)
    @ui.text(x+18,y+200,"Click a day to change its tide.",16,@white)
    button(x+17,y+229,145,33,"Alternating","alternating",cycle == "LH",16)
    button(x+168,y+229,144,33,"Reverse tides","invert_tides",false,16)
    @ui.cap(x+18,y+288,"PREVIEW   /   DAY [@tide_day]",@aqua)
    button(x+222,y+276,42,34,"<","prev_tide")
    button(x+270,y+276,42,34,">","next_tide")
    # Each bar is one day of this chart, ending at the storm deadline.
    30.times ->(j)
      left = x+18+j*10
      if j < level.days
        flood = level.high_on?(j+1)
        rise = flood ? 26 : 11
        @ui.box(left,y+352-rise,8,rise,flood ? 0x70d8ffff : @gold)
        @ui.box(left,y+358,8,4,@white) if j+1 == @tide_day
        @action = "dawn[j+1]" if @ui.click && @ui.inside(left,y+318,10,50)
      else
        @ui.box(left,y+349,8,3,0x315062ff)
    @ui.text(x+18,y+377,@coast.high ? "High water   /   Sandbars closed" : "Low water   /   Sandbars open",17,@white,1)
    @ui.text(x+18,y+403,"Click the forecast to preview any day.",16,@aqua)

  -> audio_tools(e)
    sound = e.emitter
    button(30,178,32,31,"<","prev_sound",false,16)
    button(230,178,32,31,">","next_sound",false,16)
    @ui.text(70,185,@session.sound_name(sound.key).slice(0,16),17,@white,1)
    button(30,216,112,31,"Place","sound_place",e.tool == "sound_place")
    button(150,216,112,31,"Select","sound_select",e.tool == "sound_select")
    button(30,253,112,31,"Move","sound_move",e.tool == "sound_move")
    button(150,253,112,31,"Erase","sound_erase",e.tool == "sound_erase")
    @ui.text(30,297,"Volume   [sound.volume]%",16,@aqua,1)
    button(172,290,42,29,"-","quieter")
    button(220,290,42,29,"+","louder")
    @ui.text(30,333,"Range   [sound.radius] tiles",16,@aqua,1)
    button(172,326,42,29,"-","nearer")
    button(220,326,42,29,"+","further")
    names = {"always":"Always","day":"Daylight","night":"Night","high":"High tide","low":"Low tide"}
    button(30,364,232,32,"When     /     "+names[sound.when_active],"condition")

  -> objects(e)
    model = @session.model_name(e.object.key)
    model = model.slice(0,13) + "..." if model.size > 15
    button(30,180,36,32,"<","prev_model")
    @ui.text(78,187,model,17,@aqua,1)
    button(226,180,36,32,">","next_model")
    button(30,217,112,27,"Place","place",e.tool == "place",16)
    button(150,217,112,27,"Select","select",e.tool == "select",16)
    button(30,249,112,27,"Move","move",e.tool == "move",16)
    button(150,249,112,27,"Erase","erase",e.tool == "erase",16)
    ObjectLayout.modes.each_with_index ->(mode,i)
      button(30+i*56,282,51,27,mode,mode,e.tool == "layout" && e.pattern == mode,15)
    button(198,282,64,27,"Step [e.spacing]","spacing",false,15)
    p = e.object
    ["Turn    [p.turn*15] deg","Size     [p.size]%","Lift       [p.lift]"].each_with_index ->(text,i)
      y = 315 + 31*i
      action = ["turn","size","lift"][i]
      @ui.text(30,y+5,text,17,@white)
      button(172,y,42,26,"-",action + "-")
      button(220,y,42,26,"+",action + "+")

  -> surface_height
    @session.editor.surface == nil ? 326 : 450

  -> surface_panel(e)
    x = @w - 351
    @ui.panel(x,74,329,surface_height())
    target = e.tool == "terrain" ? "TERRAIN" : (e.selected < 0 ? "OBJECT BRUSH" : "SELECTED OBJECT")
    @ui.cap(x+18,93,target,@gold)
    button(x+259,84,52,30,"X","surface")
    style = e.surface
    name = style == nil ? "Original" : @session.model_name(style.key)
    name = name.slice(0,16) + "..." if name.size > 18
    @ui.text(x+68,137,name,17,@white,1)
    button(x+18,128,37,34,"<","surface_prev")
    button(x+274,128,37,34,">","surface_next")
    availability = @session.materials.size
    if style == nil
      @ui.text(x+18,191,"Drop a texture or material folder.",18,@white)
      @ui.text(x+18,221,"Apply it in the asset inspector.",18,@white)
      @ui.text(x+18,254,"[availability] saved in this library",17,@aqua)
      button(x+18,338,293,40,"Inspect asset","inspect",true)
    else
      @ui.text(x+18,188,"Tiling    [style.tile]%",18,@white)
      @ui.text(x+18,231,"Strength    [style.strength]%",18,@white)
      button(x+218,180,42,34,"-","tile-")
      button(x+269,180,42,34,"+","tile+")
      button(x+218,223,42,34,"-","blend-")
      button(x+269,223,42,34,"+","blend+")
      button(x+18,270,141,35,"Mesh UVs","uv",style.projection == "uv")
      button(x+168,270,143,35,"Triplanar","box",style.projection == "box")
      button(x+18,320,93,34,"Opaque","opaque",style.mode == "opaque")
      button(x+118,320,93,34,"Mask","mask",style.mode == "mask")
      button(x+218,320,93,34,"Blend","blend",style.mode == "blend")
      if style.mode == "opaque"
        @ui.text(x+18,371,"Texture alpha ignored",17,@aqua)
      else
        label = style.mode == "mask" ? "Cutoff" : "Opacity"
        @ui.text(x+18,371,"[label]    [style.amount]%",18,@white)
        button(x+218,363,42,34,"-","alpha-")
        button(x+269,363,42,34,"+","alpha+")
      button(x+18,406,141,34,"Two-sided","sides",style.two_sided)
      if @surfaces.programs[style.key] != nil
        label = @surfaces.enabled?(style.key) ? "Shader on" : "Shader off"
        button(x+168,406,143,34,label,"review_surface")
      else
        faces = style.two_sided ? "Both faces" : "Front only"
        @ui.text(x+183,414,faces,17,@aqua)
      @ui.box(x+18,451,293,1,0x355665ff)
      button(x+18,464,141,40,"Inspect","inspect_surface")
      button(x+168,464,143,40,"Reset","original")

  -> report(result)
    x = @w - 351
    @ui.panel(x,74,329,326)
    @ui.cap(x+18,92,"CHART CHECK",@gold)
    @ui.text(x+18,120,"Minimum actions",18,@white)
    @ui.text(x+218,120,"[result.min_actions] / [@session.level.days * 8]",18,@aqua,1)
    @ui.text(x+18,148,"Bridges / trades",18,@white)
    @ui.text(x+218,148,"[result.min_bridges] / [result.min_trades]",18,@aqua,1)
    @ui.text(x+18,176,"Potential timber",18,@white)
    @ui.text(x+218,176,result.timber.to_s,18,@aqua,1)
    @ui.box(x+18,207,293,1,0x355665ff)
    if result.issues.size == 0
      if @session.proof == nil
        @ui.text(x+18,221,"No obvious blockers",19,@aqua,1)
        @ui.text(x+18,249,"These are optimistic estimates.",17,@white)
        @ui.text(x+18,273,"Win a playtest to record a solution.",17,@white)
      else
        @ui.text(x+18,221,"Verified on day [@session.proof.day]",19,@aqua,1)
        button(x+18,252,293,37,"Watch solution","solution",true)
    else
      summary = result.issues.size == 1 ? "1 issue found" : "[result.issues.size] issues found"
      @ui.text(x+18,220,summary,18,0xff997fff,1)
      @ui.text(x+18,248,result.issues[0],17,@white)
      @ui.text(x+18,273,result.issues[1],17,@white) if result.issues.size > 1
    @ui.box(x+18,305,293,1,0x355665ff)
    @ui.text(x+18,320,"[result.lights] beacons     [result.rescues] crews",18,@white)
    tide = @session.level.tides == "LH" ? "Low on odd days" : "Cycle   [@session.level.tides]"
    @ui.text(x+18,349,"[result.flats] sandbars    /    [tide]",17,@gold)

  -> brush(index)
    @kinds[index]

  -> pause(mute)
    x = @w / 2 - 290
    y = @h / 2 - 296
    @ui.box(0,0,@w,@h,0x00132196)
    @ui.panel(x,y,580,592)
    logo(x+49,y+51)
    @ui.text(x+84,y+27,"Tidelight",42,@white,2)
    @ui.cap(x+30,y+96,@ui.gamepad ? "GAMEPAD    /    CONTROLS" : "THE LIGHTKEEPER'S LOG",@gold)
    lines = ["Light every beacon, then return to the flag at the harbor.",
      "Click a white dot to travel. Hover to see the route and cost.",
      "Groves yield wood. Ruins hold prisms to power the lights.",
      "Stand beside a shoal (+) and click to build a crossing.",
      "Survey to lift the mist. Get home before the final night.",
      "WASD or right drag to pan. F centers the chart. Tab edits."]
    if @v.crews > 0 || @v.tidal
      lines = ["Bring every crew home and light any beacons on the chart.",
        "Survey finds a distant camp. Visit a ring to collect a crew.",
        "Return to the harbor before picking up the next crew.",
        "Sandbars open at low tide. At high tide wait on a post,",
        "step ashore or build a permanent crossing on the next tile.",
        "Groves yield wood. Ruins hold prisms to power the lights."]
    if @grid.tiles.include?("M")
      lines[2] = "Click an adjacent pink stall. One prism costs 1 wood + 1 AP."
      lines[5] = "Harvest groves. Keep timber for crossings and trades."
    if @ui.gamepad
      lines = ["D-pad     Step one tile or move between menu items",
        "Left stick     Point freely      /      Right stick     Pan",
        "LB   RB     Rotate      /      LT   RT     Zoom out or in",
        "A     Select or drag      /      B     Back or cancel a drag",
        "X     Survey      /      Y     End day      /      View     Plot course",
        "Press left stick for the atlas, right stick for the crew."]
      if @session.mode == "edit"
        lines[4] = "X     Undo      /      Y     Redo      /      View     Playtest"
        lines[5] = "Press left stick for tools. Hold A and use D-pad to paint."
    lines.each_with_index ->(s,i)
      @ui.text(x+30,y+124+i*28,s,19,@white)
    if @session.mode == "play"
      @ui.cap(x+30,y+312,"NEW EXPEDITION   /   OR DROP A .ISLE HERE",@gold)
      button(x+30,y+340,256,40,"Choose expedition","atlas")
      button(x+294,y+340,256,40,"Watch tour","tour")
      button(x+30,y+394,256,40,"Save expedition","save")
      button(x+294,y+394,256,40,"Load expedition","open")
    else
      @ui.text(x+30,y+320,"Build one harbor and at least one beacon or rescue camp.",19,@white)
      @ui.text(x+30,y+351,"Add a prism or stall for each extra beacon.",19,@white)
      if @session.mode == "edit"
        button(x+30,y+387,256,42,"Recover last draft","recover")
        button(x+294,y+387,256,42,"Copy expedition chart","copy")
      else
        @ui.text(x+30,y+382,"Playtesting keeps campaign progress and edits separate.",19,@white)
    button(x+30,y+446,128,40,mute ? "Audio   Off" : "Audio","audio")
    button(x+166,y+446,158,40,"Graphics","graphics")
    button(x+332,y+446,126,40,"Fullscreen","full")
    button(x+466,y+446,84,40,"Quit","quit")
    count = @surfaces.programs.size
    if count > 0
      button(x+30,y+508,256,48,"Review shaders   [count]","review")
      button(x+294,y+508,256,48,@ui.gamepad ? "Continue       B" : "Continue       Esc","menu",true)
    else
      button(x+30,y+508,520,48,@ui.gamepad ? "Continue       B" : "Continue       Esc","menu",true)

  -> outcome
    x = @w / 2 - 225
    y = @h / 2 - 118
    success = @v.status == "won"
    @ui.box(0,0,@w,@h,0x00162480)
    @ui.panel(x,y,450,236)
    summary = @v.crews > 0 ? "[@v.rescued] OF [@v.crews] CREWS SAFE" : "[@v.lit] OF [@v.total] LIGHTS"
    @ui.cap(x+26,y+24,"DAY [@v.day]    /    [summary]",@gold)
    @ui.text(x+25,y+55,success ? "The fleet is home" : "Stormfall",38,@white,2)
    message = @v.crews == 0 ? "The channel is safe once more." : "All [@v.crews] crews made it safely to port."
    message = "Replay saved for this chart." if @session.mode == "test"
    message = @session.notice if @session.notice != ""
    @ui.text(x+26,y+110,success ? message : "The last ships disappeared into the mist.",20,@white)
    button(x+26,y+162,188,46,"Try again","restart")
    if @session.mode == "test"
      button(x+222,y+162,202,46,"Back to editor","edit",true)
    elsif success && !@session.custom && @session.index < @session.names.size - 1
      button(x+222,y+162,202,46,"Next island","next",true)
    else
      button(x+222,y+162,202,46,"Expeditions","atlas",true)
