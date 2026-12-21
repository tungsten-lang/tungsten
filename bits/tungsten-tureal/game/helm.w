use ../lib/gamepad
in Tidelight

# The D-pad holds a chart cell independently of the camera and geometry.
# The left stick releases that lock and points at the same UI as a mouse.
+ Helm
  ro :pad, :cell, :screen, :tools

  -> new(@session,@hud,@camera)
    @ui = @hud.ui
    @pad = Tureal:Gamepad.new
    @cell = -1
    @screen = ""
    @tools = false
    @controls = nil

  -> sample(raw,dt,desktop,screen)
    @pad.sample(raw,dt,@ui.w,@ui.h,desktop)
    @entered = @screen != screen
    @screen = screen
    if !@pad.active
      @cell = -1
      @controls = nil
      @screen = ""
      return
    @entered = true if @grid != @session.level.grid
    @grid = @session.level.grid
    if @entered
      @cell = -1
      @controls = nil
      @tools = false
    @pointing = @pad.lx != 0 || @pad.ly != 0
    @back_to_grid = false
    if screen == "editor"
      if @tools && (@pad.tap?("b") || @pad.tap?("rs") || @pad.tap?("ls"))
        @tools = false
        @back_to_grid = true
        @cell = @saved_cell
      elsif @pad.tap?("ls") && !@pad.held?("a")
        @tools = true
        @saved_cell = @cell >= 0 ? @cell : origin()
        @cell = -1
        @find_tools = true
      @tools = false if @pointing
    if @tools
      @pad.focus(@controls)
    elsif screen == "board" || screen == "editor"
      chart(dt)
    elsif screen != "audio" && screen != "graphics" && screen != "replay"
      @pad.focus(@controls)
    @ui.point(@pad.x.round,@pad.y.round,@pad.tap?("a") && !@pad.tap?("b"),@pad.held?("a"))

  -> origin
    return @session.voyage.pos if @screen == "board"
    e = @session.editor
    return e.selected if e.selected >= 0
    i = @camera.plane_cell(@grid,@ui.w / 2,@ui.h / 2,~0.0)
    i < 0 ? @grid.index(@grid.width / 2,@grid.depth / 2) : i

  -> chart(dt)
    if @entered || (@pad.tap?("rs") && !@back_to_grid)
      @cell = origin()
    @camera.turn(-~1.570796327) if @pad.tap?("lb")
    @camera.turn(~1.570796327) if @pad.tap?("rb")
    if @pad.held?("rt") != @pad.held?("lt")
      @camera.zoom(~1.0+(@pad.held?("rt") ? -1 : 1)*dt*~1.75,~2.5)
    if @pad.rx != 0 || @pad.ry != 0
      @camera.pan(@pad.rx*dt*@ui.h,@pad.ry*dt*@ui.h)
      @cell = -1
    @cell = -1 if @pointing
    if @pad.direction != ""
      if @cell < 0
        @cell = @camera.plane_cell(@grid,@pad.x,@pad.y,~0.0)
        @cell = origin() if @cell < 0
      @cell = @pad.step(@grid,@cell,@camera.yaw)
    return if @cell < 0
    # Keep the cursor outside the palette, status bar and chart inset.
    x = @hud.sx(@cell)
    y = @hud.sy(@cell)
    left = @screen == "editor" ? 312 : 44
    right = @ui.w-(@grid.count > 3000 ? 252 : 46)
    if @screen == "editor" && (@hud.calendar || @hud.surface_open || @hud.detail_panel.active || @session.editor.report != nil)
      right = @ui.w-375
    a = [[x,left].max,right].min
    b = [[y,195].max,@ui.h-165].min
    @camera.pan(x-a,y-b) if x != a || y != b
    @pad.point(a,b)

  -> action
    return "" if !@pad.active
    back = @pad.tap?("b") || @pad.tap?("menu")
    d = @pad.direction
    case @screen
    when "audio","graphics"
      return "back" if back
      return d if d == "up" || d == "down"
      return @screen == "audio" ? "louder" : "higher" if d == "right"
      return @screen == "audio" ? "softer" : "lower" if d == "left"
      return "mute" if @screen == "audio" && @pad.tap?("x")
    when "review"
      return "back" if back
      return "previous_shader" if @pad.tap?("lb")
      return "next_shader" if @pad.tap?("rb")
    when "inspect"
      return "close" if back
    when "menu"
      return "menu" if back
    when "atlas"
      return "atlas" if back
    when "outcome"
      return "menu" if back
    when "replay"
      return "stop_replay" if back
      return "pause" if @pad.tap?("x")
      return "prev" if d == "left"
      return "step" if d == "right"
      return "first" if @pad.tap?("lb")
      return "finish" if @pad.tap?("rb")
    when "editor"
      return "menu" if @pad.tap?("menu")
      if @pad.tap?("b") && !@back_to_grid
        return "lod_panel" if @hud.detail_panel.active
        return "surface" if @hud.surface_open
        return "calendar" if @hud.calendar
        return "check" if @session.editor.report != nil
        return "menu"
      return "test" if @pad.tap?("view")
      return "undo" if @pad.tap?("x")
      return "redo" if @pad.tap?("y")
    when "board"
      return "menu" if @pad.tap?("menu")
      return "plan" if @pad.tap?("view") || (@pad.tap?("b") && @hud.planner.active)
      return @session.mode == "test" ? "edit" : "menu" if @pad.tap?("b")
      if @pad.tap?("x")
        return @hud.planner.active && @hud.planner.next_order != nil ? "advance_course" : "survey"
      return "rest" if @pad.tap?("y")
      return "atlas" if @pad.tap?("ls") && @session.mode == "play"
    ""

  -> draw
    return if !@pad.active
    @controls = @ui.controls
    if @tools && @find_tools
      @controls.each ->(entry)
        @pad.point(entry[0],entry[1]) if entry[2] == "Terrain"
      @find_tools = false
    if @entered && !@pointing && ["menu","atlas","outcome"].include?(@screen)
      # The last highlighted action on the pause and outcome panels is
      # Continue or the next chart. Prefer the current tab in the atlas.
      @controls.each ->(entry)
        if entry[3]
          @pad.point(entry[0],entry[1])
          break if @screen == "atlas"
    x = @pad.x.round
    y = @pad.y.round
    ink = 0x041c28ff
    light = @pad.held?("a") ? 0xffca62ff : 0x99ffe5ff
    if @cell >= 0
      @ui.diamond(x,y,16,ink)
      @ui.diamond(x,y,14,light)
    else
      # A focused button gets an outer frame so the pointer does not
      # cover the label. Retain the small reticle for analog pointing.
      @controls.each ->(entry)
        if x == entry[0] && y == entry[1]
          l = entry[4]-2
          t = entry[5]-2
          w = entry[6]+4
          h = entry[7]+4
          @ui.box(l,t,w,2,light)
          @ui.box(l,t+h-2,w,2,light)
          @ui.box(l,t,2,h,light)
          @ui.box(l+w-2,t,2,h,light)
          return
      @ui.disk(x,y,10,ink)
      @ui.disk(x,y,8,light)
      @ui.disk(x,y,5,ink)
    @ui.disk(x,y,~2.5,0xfff6deff)
