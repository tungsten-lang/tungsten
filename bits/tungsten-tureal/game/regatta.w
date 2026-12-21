in Tidelight

# A fly-through of the actual object brush. The same four gestures can
# be played through the editor or exported as a normal Windward variant.
+ Regatta
  ro :game, :full, :edits, :added, :writes, :moved

  -> .frames
    540

  -> .editor(game,assets)
    game.play_chart(assets+"/levels/windward.isle")
    game.act("edit")
    game.act("objects")
    game.act("Row")
    game.act("spacing")
    game.camera.reset(9,7,~11.0)

  -> new(@game,assets)
    Regatta.editor(@game,assets)
    @editor = @game.session.editor
    @camera = @game.camera
    @hud = @game.hud
    @ui = @hud.ui
    @scenery = @game.scenery
    @coast = @game.coast
    [7,8,9,11,12].each ->(row) @coast.graphics.change(row)
    @full = false
    @edits = 0
    @added = 0
    @moved = 0
    @writes = 0
    @ink = 0x051e2df5
    @gold = 0xffd37bff
    @mint = 0x85eddaff
    @white = 0xfff8eaff
    @strokes = [
      ["Row","mill",6,6,14,6,0,90,"Windmills on the ridge"],
      ["Grid","cutter",7,13,11,15,3,115,"The racing fleet"],
      ["Ring","pennant",4,6,8,10,1,88,"Flags around the beacon"]]

  -> toggle
    @full = !@full
    @game.local_scenery = !@full

  -> ease(t)
    v = [[t,~0.0].max,~1.0].min
    v*v*(3-2*v)

  -> gesture(g,phase)
    grid = @editor.level.grid
    if phase == 0
      @title = g[8]
      @editor.choose(g[1])
      @editor.transform(g[6],g[7]-100,0,0,g[1] == "cutter" ? -7 : 0)
      @editor.layout(g[0],2)
      @game.rebuild
      @editor.begin_layout(grid.index(g[2],g[3]))
    if phase < 70
      t = ease((phase-6) / ~48.0)
      @hover = grid.index(g[2]+((g[4]-g[2])*t).round,g[3]+((g[5]-g[3])*t).round)
      plan = @editor.layout_at(@hover)
      @scenery.preview_layout(@coast,@editor.object,plan)
      @count = plan.cells.size
      @skipped = plan.occupied.size
    elsif phase == 70
      placed = @game.commit_layout(grid.index(g[4],g[5]))
      raise "Layout changed at release" if placed.size != @count || @count == 0
      @added += @count
      @edits += 1

  -> lift(phase)
    if phase == 0
      @game.act("terrain")
      @editor.brush = "+"
      @editor.start
      @title = "Raise the ridge"
    if phase < 81
      @hover = @editor.level.grid.index(6+phase / 9,6)
      if phase%9 == 5
        delta = @game.stroke(-1,@hover)
        raise "Missing terrain edit" if delta.size != 1
        @writes += @scenery.updated
        @moved += 1 if @editor.level.props[@hover] != nil
        @game.sound.click if @game.sound != nil
    elsif phase == 81
      @editor.finish
      @edits += 1

  -> view(x,y,z,span,yaw,pitch)
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,y,z)
    @camera.pan(0,~0.035*@ui.h)

  -> cue(i)
    @frame = i
    @hover = -1
    @shot = i / 100
    phase = i%100
    u = ease(phase / ~99.0)
    if @shot < 3
      gesture(@strokes[@shot],phase)
    elsif @shot == 3
      lift(phase)
    else
      @title = "Windward at dusk"
      @game.act("lighting") if i == 400 || i == 455
    if @shot == 0
      view(10,~0.85,~6.5,~11.5-~4.4*u,~0.69-~0.40*u,~0.85-~0.24*u)
    elsif @shot == 1
      view(~9.3,~0.43,~13.5,~7.5-~1.6*u,~0.79-~0.41*u,~0.85-~0.41*u)
    elsif @shot == 2
      view(~6.1,~0.59,~8.0,~7.25+u,~0.19+~0.43*u,~1.07-~0.39*u)
    elsif @shot == 3
      view(~8.5+~3.0*u,~0.82,~6.2,~6.8-~1.42*u,~0.1-~0.34*u,~0.58-~0.18*u)
    else
      t = ease((i-400) / ~117.0)
      view(~9.4+~2.0*t,~0.56,~14.1-~5.3*t,~3.7+~11.7*t,~0.11+~0.57*t,~0.31+~0.32*t)
    @coast.film.reset_history if phase == 0 && i <= 400 && @coast.film != nil
    ~0.14+~0.37*ease(i / ~385.0)+~0.45*ease((i-394) / ~103.0)

  -> sample
    @total = @scenery.visible

  -> draw
    w = @ui.w
    y = @ui.h-101
    if @hover >= 0
      if @shot < 3
        @hud.layout_markers(@editor,@hover)
      else
        @ui.diamond(@hud.sx(@hover),@hud.sy(@hover),13,@gold)
    @ui.box(26,24,229,42,@ink)
    @ui.box(26,24,3,42,@gold)
    @ui.cap(42,37,"REGATTA    /    TUREAL",@gold)
    @ui.box(w-309,24,283,42,@ink)
    @ui.cap(w-292,37,@full ? "TAB    /    FULL REBUILD" : "TAB    /    LOCAL UPDATES",@mint)
    @ui.box(0,y,w,101,@ink)
    @ui.box(0,y,(@frame+1)*w / Regatta.frames,3,@mint)
    kind = @shot < 3 ? @editor.pattern.upcase+"    /    STEP 2" : (@shot == 3 ? "TERRAIN    /    RAISE" : "CHART    /    WINDWARD")
    @ui.cap(28,y+19,kind,@gold)
    @ui.text(26,y+43,@title,w < 1200 ? 26 : 33,@white,2)
    x = w*37 / 100
    if @shot < 3
      @ui.cap(x,y+19,@hover < 0 ? "PLACED" : "PREVIEW",@mint)
      @ui.text(x,y+48,"+[@count]    /    [@skipped] skipped",21,@white,1)
    else
      @ui.cap(x,y+19,"RIDGE EDIT",@mint)
      @ui.text(x,y+48,"[@moved] moved    /    [@writes] written",20,@white,1)
    x = w*62 / 100
    @ui.cap(x,y+19,"OBJECTS",@mint)
    @ui.text(x,y+48,"[@total]    /    +[@added]",21,@white,1)
    @ui.cap(w-192,y+19,"UNDO STEPS",@mint)
    @ui.text(w-192,y+48,"[@edits] of 4",21,@white,1)
