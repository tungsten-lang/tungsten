in Tidelight

# Film the actual chart. Preview weather directly on the coast so that
# experimenting with a paused frame never writes an editor transaction.
+ Sunbreak
  ro :game, :preset, :split, :mask, :shot

  -> .frames
    720

  -> .editor(app)
    app.act("map11")
    app.act("edit")
    app.act("calendar")
    app.act("clouds")
    app.camera.reset(~10.35,~9.25,~11.75)
    app.camera.turn(~0.40-app.camera.yaw)
    app.camera.tilt(~0.70)
    app.camera.focus(~10.35,~0.45,~9.25)

  -> new(@game)
    @game.act("map11")
    @game.act("edit")
    @coast = @game.coast
    @scene = @coast.scene
    @camera = @game.camera
    @ui = @game.hud.ui
    [7,8,9,11,12].each ->(row) @coast.graphics.change(row)
    @states = [nil]
    4.times ->(i) @states.push(Weather.preset(i+1))
    @ink = 0x041d2bf4
    @gold = 0xffc678ff
    @mint = 0x88eddbff
    @white = 0xfff5e3ff
    @muted = 0xb5ccd5ff
    @names = ["West flats","The windmill","High pass","Home waters"]
    @preset = -1
    @last_shot = -1
    @split = false
    @mask = false
    reset()

  -> reset
    @manual = nil
    @inspect = false
    @compare = nil

  -> toggle
    @compare = !@split

  -> key(k)
    @manual = k-48 if k >= 49 && k <= 52
    @manual = 0 if k == 67
    @inspect = !@inspect if k == 86
    reset() if k == 48

  -> view(x,y,z,span,yaw,pitch)
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,y,z)
    @camera.pan(0,@ui.h*~0.034)

  -> cue(i)
    @frame = i
    @shot = i / 180
    t = (i%180) / ~179.0
    u = t*t*(3-2*t)
    if @shot == 0
      view(~8.7-~3.9*u,~0.55,~9.4-~1.1*u,~15.8-~9.0*u,~0.84-~0.55*u,~0.74-~0.29*u)
      return ~0.17+~0.14*u
    if @shot == 1
      view(~10.26,~0.74,~7.65,~4.9-~1.78*u,~0.87-~0.81*u,~0.67+~0.39*u)
      return ~0.33+~0.16*u
    if @shot == 2
      @game.act("tide") if i == 360
      view(~16.38+~2.15*u,~0.73,~4.21+~3.26*u,~8.25+~2.35*u,-~0.18-~0.64*u,~0.58+~0.23*u)
      return ~0.29+~0.19*u
    @game.act("lighting") if i == 540
    view(~11.3,~0.65,~9.31,~6.7+~15.3*u,-~0.2+~0.92*u,~0.43+~0.35*u)
    ~0.54+~0.39*u

  -> prepare(paused)
    next_preset = @manual == nil ? [2,1,3,4][@shot] : @manual
    next_split = @compare == nil ? @shot == 1 : @compare
    changed = @last_shot != @shot || @preset != next_preset || @split != next_split || @mask != @inspect
    film = @coast.film
    if film != nil
      return true if paused && !changed && film.redisplay
      film.reset_history if changed
    @preset = next_preset
    @split = next_split
    @mask = @inspect
    @last_shot = @shot
    @scene.channel_view = @mask ? 9 : 0
    @scene.sun_boundary = @split ? @ui.w / 2 : 0
    @coast.sky(@states[@preset])
    false

  -> sample
    @bounces = @scene.irradiance.passes

  -> draw
    w = @ui.w
    y = @ui.h-102
    if @mask
      @ui.box(24,24,258,39,@ink)
      @ui.cap(39,36,"CLOUD TRANSMISSION",@mint)
    elsif @split
      @ui.box(w / 2-1,0,3,y,0x03142aaa)
      @ui.box(w / 2,0,1,y,@white)
      @ui.disk(w / 2,y / 2,5,@white)
      @ui.box(24,24,158,39,@ink)
      @ui.cap(40,36,"FIXED FILTER",@gold)
      @ui.box(w / 2+22,24,231,39,@ink)
      @ui.cap(w / 2+38,36,"CONTACT HARDENING",@mint)
    @ui.box(0,y,w,102,@ink)
    @ui.box(0,y,w*(@frame+1) / Sunbreak.frames,3,@gold)
    @ui.cap(29,y+20,"SUNBREAK   /   0[@shot+1]",@gold)
    @ui.text(28,y+45,@names[@shot],w < 1200 ? 29 : 35,@white,2)
    x = w*21 / 100
    @ui.cap(x,y+20,"CLOUDS",@mint)
    @ui.text(x,y+48,Weather.names[@preset],25,@white,1)
    x = w*38 / 100
    @ui.cap(x,y+20,"COVER",@muted)
    state = @states[@preset]
    bars = state == nil ? 0 : state.cover
    6.times ->(i) @ui.box(x+i*16,y+55,13,12,i < bars ? @mint : 0x345365ff)
    x = w*51 / 100
    @ui.cap(x,y+20,"LIGHT",@muted)
    @ui.text(x,y+49,"[@bounces] bounces",22,@white,1)
    x = w*66 / 100
    @ui.text(x,y+17,"1 - 4   Sky     C   Clear     0   Auto     V   Mask",16,@white,1)
    @ui.text(x,y+53,"Tab   Split     Space   Pause     H   Hide     Esc   Exit",15,@muted)
