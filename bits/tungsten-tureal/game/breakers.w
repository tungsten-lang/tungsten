in Tidelight

# Four bearings around the same playable reef. Use the chart editor for
# the camera tour so every island is revealed, even across the channel.
+ Breakers
  ro :game, :preset, :fraction, :hidden, :shot

  -> .frames
    720

  -> .editor(app)
    app.act("map10")
    app.act("edit")
    app.act("calendar")
    app.act("waves")
    app.camera.reset(~7.55,~10.90,~8.2)
    app.camera.turn(-~0.35)

  -> new(@game,assets)
    @game.play_chart(assets+"/levels/breakers.isle")
    @game.act("edit")
    @coast = @game.coast
    @scene = @coast.scene
    @ui = @game.hud.ui
    @camera = @game.camera
    [7,8,9,11,12].each ->(row) @coast.graphics.change(row)
    @states = [nil]
    4.times ->(i) @states.push(SeaState.preset(i+1))
    @gold = 0xffc779ff
    @mint = 0x77e5d6ff
    @white = 0xfff6e3ff
    @ink = 0x041c29f5
    @muted = 0xacc9d2ff
    @fraction = ~0.0
    @preset = 0
    @previous = -1
    @measured = -20
    @hidden = nil
    reset()

  -> reset
    @manual = nil
    @split = nil
    @late = true

  -> toggle
    @split = @fraction == 0 ? ~0.5 : ~0.0

  -> key(k)
    @manual = k-48 if k >= 49 && k <= 52
    @late = !@late if k == 68
    reset() if k == 48

  -> view(x,z,span,yaw,pitch)
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,~0.32,z)
    @camera.pan(0,~0.032*@ui.h)

  -> cue(i)
    @frame = i
    @shot = i / 180
    t = (i%180) / ~179.0
    u = t*t*(3-2*t)
    if @shot == 0
      view(~9.3-~1.95*u,~10.5,~13.1-~6.75*u,~0.78-~0.56*u,~0.81-~0.29*u)
      return ~0.18+~0.2*u
    if @shot == 1
      @game.act("lighting") if i == 180
      view(~4.25+~1.71*u,~5.36,~5.25+~1.2*u,~0.67-~0.88*u,~0.44+~0.16*u)
      return ~0.61+~0.25*u
    if @shot == 2
      @game.act("tide") if i == 360
      view(~12.41-~3.85*u,~12.0,~8.25-~2.6*u,-~0.96+~0.60*u,~0.69-~0.12*u)
      return ~0.38-~0.18*u
    @game.act("lighting") if i == 540
    view(~16.77-~6.17*u,~11.74-~2.15*u,~5.52+~12.6*u,~0.74-~0.32*u,~0.5+~0.28*u)
    ~0.76+~0.23*u

  -> prepare(paused)
    next_preset = @manual == nil ? [1,2,4,3][@shot] : @manual
    portion = @split == nil ? (@shot == 2 ? ~0.5 : ~0.0) : @split
    film = @coast.film
    changed = next_preset != @preset || portion != @fraction || @previous != @shot || @late != @scene.late_backdrop
    if film != nil
      return true if paused && !changed && film.redisplay
      film.reset_history if changed
    @previous = @shot
    @preset = next_preset
    @fraction = portion
    @scene.late_backdrop = @late
    # Sample the actual opaque target on demand. No diagnostic query
    # is issued in the game or editor, or during the timed comparison.
    @scene.measure_backdrop = changed || @frame-@measured >= 15
    @coast.water(@states[@preset],(@ui.w*@fraction).round)
    false

  -> sample
    if @scene.measure_backdrop && @scene.backdrop_samples >= 0
      @measured = @frame
      size = @coast.film.raster_width*@coast.film.raster_height
      @hidden = 100-(@scene.backdrop_samples*~100.0 / size).round
    @scene.measure_backdrop = false

  -> draw
    w = @ui.w
    y = @ui.h-103
    if @fraction > 0
      at = (w*@fraction).round
      @ui.box(at-1,0,3,y,0x081b2777)
      @ui.box(at,0,1,y,0xfff7dfde)
      @ui.disk(at,y / 2,5,@white)
      @ui.box(23,23,134,41,@ink)
      @ui.cap(41,36,"ORIGINAL",@gold)
      @ui.box(at+21,23,112,41,@ink)
      @ui.cap(at+36,36,"WAVES",@mint)
    if @hidden != nil
      @ui.box(w-310,23,287,41,@ink)
      @ui.cap(w-296,36,"WATER    /    [@hidden]% OCCLUDED",@mint)
    @ui.box(0,y,w,103,@ink)
    @ui.box(0,y,w*(@frame+1) / Breakers.frames,3,@mint)
    @ui.cap(26,y+20,"BREAKERS    /    0[@shot+1]",@gold)
    @ui.text(25,y+43,SeaState.names[@preset],w < 1200 ? 28 : 35,@white,2)
    state = @states[@preset]
    x = w*23 / 100
    @ui.cap(x,y+20,"SWELL   /   "+SeaState.directions[state.heading].upcase,@mint)
    6.times ->(i)
      rise = 8+i*4
      @ui.box(x+i*21,y+74-rise,16,rise,i < state.height ? @mint : 0x375667ff)
    x = w*42 / 100
    @ui.cap(x,y+20,@scene.late_backdrop ? "WATER LAST" : "WATER FIRST",@gold)
    @ui.text(x,y+51,"D    Change draw order",17,@white,1)
    x = w*67 / 100
    @ui.text(x,y+20,"1 - 4   Sea      0   Auto      Tab   Split",17,@white,1)
    @ui.text(x,y+53,"Space   Pause      H   Hide      Esc   Exit",16,@muted)
