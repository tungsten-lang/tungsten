in Tidelight

# A private Glass Strait chart. Each gesture previews through the editor,
# commits once, then holds the counters from the actual rebuild.
+ Chartwork
  ro :full, :changes, :rows, :water, :commits, :preview, :game

  -> .frames
    540

  -> new(@game)
    @game.act("map6")
    @game.act("edit")
    # Move the two channel markers and the bell clear of the new shore
    # on this private copy. Both new moorings stay in open water.
    island = @game.session.level
    g = island.grid
    [[40,46,43,47],[43,49,44,51]].each ->(p)
      a = g.index(p[0],p[1])
      b = g.index(p[2],p[3])
      island.props[b] = island.props.delete(a)
      island.sounds[b] = island.sounds.delete(a) if island.sounds[a] != nil
    @game.act("lighting")
    @editor = @game.session.editor
    @coast = @game.coast
    @camera = @game.camera
    @hud = @game.hud
    @ui = @hud.ui
    [7,8,9,11].each ->(row) @coast.graphics.change(row)
    @full = false
    @commits = 0
    @hover = -1
    @changes = 0
    @preview = 0
    @water = 0
    @rows = 0
    @parts = 0
    @gold = 0xffcc78ff
    @white = 0xfff7e6ff
    @aqua = 0x8be8ddff
    @muted = 0xbad0daff
    @gestures = [
      ["Oval","g",37,48,43,53,"Shape the island"],
      ["Box","+",38,49,42,52,"Raise a terrace"],
      ["Line","f",38,49,40,52,"Plant a windbreak"],
      ["Line","s",40,45,40,47,"Cross at low tide"],
      ["Free","B",41,50,41,50,"Light the strait"]]

  -> toggle
    @full = !@full

  -> ease(value)
    t = [[value,~0.0].max,~1.0].min
    t*t*(3-2*t)

  -> cue(i)
    @frame = i
    @shot = i / 90
    @hover = -1
    @preview = 0
    if @shot < @gestures.size
      gesture(@gestures[@shot],i%90)
    elsif i == 450 || i == 476
      if i == 450
        @editor.undo
        @title = "Undo the beacon"
      else
        @editor.redo
        @title = "Restore the light"
      @game.rebuild
      record(1)
    bridge = ease((i-232) / ~58.0)-ease((i-331) / ~64.0)
    close = ease((i-340) / ~101.0)
    arrive = ease(i / ~152.0)
    x = ~40.0+close*~0.82
    z = ~50.25-bridge*~3.1
    span = ~12.8-arrive*~3.5+bridge*~2.9-close*~4.25
    @camera.reset(x,z,span)
    @camera.turn(~0.95-~0.0012*i-@camera.yaw)
    @camera.tilt(~0.87+~0.065*arrive-~0.51*close)
    @camera.focus(x,~0.3+~0.93*close,z)
    @camera.pan(0,@ui.h*~0.045)
    progress = ~0.15+~0.75*ease((i-150) / ~342.0)
    @game.daylight(progress)
    @coast.settle
    progress

  -> gesture(g,phase)
    grid = @editor.level.grid
    if phase == 0
      @title = g[6]
      while @editor.shape != g[0]
        @editor.cycle_shape
      @editor.brush = g[1]
      if @editor.shaped?()
        raise "Invalid chartwork anchor" if !@editor.begin_shape(grid.index(g[2],g[3]))
      else
        @editor.start
    if phase < 55
      t = ease((phase-5) / ~41.0)
      @hover = grid.index(g[2]+((g[4]-g[2])*t).round,g[3]+((g[5]-g[3])*t).round)
      @preview = @editor.preview(@hover).size
    elsif phase == 55
      last = grid.index(g[4],g[5])
      if @full
        cells = @editor.shaped?() ? @editor.end_shape(last) : @editor.stroke(-1,last)
        @game.rebuild
      else
        cells = @editor.shaped?() ? @game.shape(last) : @game.stroke(-1,last)
      @editor.finish
      raise "Empty chartwork edit" if cells.size == 0
      record(cells.size)

  -> record(@changes)
    @commits += 1
    @water = @coast.shore_bytes
    @rows = @game.navigator.updated_rows
    @parts = @coast.rebuilt
    @game.sound.click if @game.sound != nil

  -> sample
    @history = @editor.past.size

  -> draw
    w = @ui.w
    y = @ui.h-107
    if @hover >= 0
      @hud.footprint(@editor,@hover)
      @ui.diamond(@hud.sx(@hover),@hud.sy(@hover),13,@white)
    @ui.box(26,24,266,42,0x061f2df2)
    @ui.box(26,24,3,42,@gold)
    @ui.cap(42,37,"CHARTWORK    /    0[@shot+1]  OF  06",@gold)
    @ui.box(w-292,24,266,42,0x061f2df2)
    @ui.cap(w-275,37,@full ? "TAB    /    FULL SCAN" : "TAB    /    LOCAL UPDATES",@aqua)
    @ui.box(0,y,w,107,0x041c29f7)
    @ui.box(0,y,(@frame+1)*w / Chartwork.frames,3,@aqua)
    kind = @hover >= 0 ? "[@editor.shape]    /    Preview   [@preview]" : "History    /    [@history] " + (@history == 1 ? "step" : "steps")
    @ui.cap(30,y+20,kind.upcase,@gold)
    @ui.text(28,y+45,@title,34,@white,2)
    x = w*38 / 100
    @ui.cap(x,y+20,"LAST EDIT",@muted)
    tiles = @changes == 1 ? "1 tile" : "[@changes] tiles"
    sectors = @parts == 1 ? "1 sector" : "[@parts] sectors"
    @ui.text(x,y+51,"[tiles]    /    [sectors]",21,@white,1)
    x = w*64 / 100
    @ui.cap(x,y+20,"MAP ROWS",@muted)
    @ui.text(x,y+51,"[@rows] of 72",21,@white,1)
    x = w*80 / 100
    @ui.cap(x,y+20,"SHORE UPLOAD",@muted)
    @ui.text(x,y+51,"[@ui.grouped(@water)] bytes",21,@aqua,1)
