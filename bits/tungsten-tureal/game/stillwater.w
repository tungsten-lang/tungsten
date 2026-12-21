in Tidelight

# Preview the chart in the private tour editor. The finish, scale and
# comparison controls affect only this coast and never enter the undo log.
+ Stillwater
  ro :game, :shot, :finish, :source, :split, :divisor

  -> .frames
    720

  -> .editor(app)
    app.act("map12")
    app.act("edit")
    app.act("calendar")
    app.act("waves")
    app.camera.reset(~11.6,~11.6,~8.8)
    app.camera.turn(~0.25-app.camera.yaw)
    app.camera.tilt(~0.43)
    app.camera.focus(~11.6,~0.27,~11.6)

  -> new(@game)
    @game.act("map12")
    @game.act("edit")
    @coast = @game.coast
    @camera = @game.camera
    @ui = @game.hud.ui
    [7,8,9,11,12].each ->(row) @coast.graphics.change(row)
    base = @game.session.level.sea
    @states = [base.adjust(5,-1),base,base.adjust(5,1),base.adjust(5,1).adjust(5,1)]
    @names = ["Harbor lights","North sound","East passage","Homecoming"]
    @white = 0xfff6dcff
    @blue = 0x88e9daff
    @gold = 0xffcb7bff
    @ink = 0x041b2af5
    @last = -1
    @finish = -1
    @split = false
    @divisor = 2
    @source = false
    reset()

  -> reset
    @manual = nil
    @cut = nil
    @scale = nil
    @source = false

  -> toggle
    @source = false
    @cut = !@split

  -> key(k)
    @manual = k-49 if k >= 49 && k <= 52
    @scale = @divisor == 1 ? 4 : @divisor / 2 if k == 82
    @source = !@source if k == 86
    reset() if k == 48

  -> view(x,z,span,yaw,pitch)
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,~0.31,z)
    @camera.pan(0,~0.05*@ui.h)

  -> cue(i)
    @frame = i
    @shot = i / 180
    t = (i%180) / ~179.0
    u = t*t*(3-2*t)
    if @shot == 0
      view(~12.4-~0.68*u,~11.85,~11.8-~6.95*u,~0.64-~0.52*u,~0.57-~0.27*u)
      return ~0.78+~0.22*u
    if @shot == 1
      view(~10.01+~1.33*u,~3.86,~4.73+~0.85*u,-~1.18-~0.62*u,~0.32+~0.12*u)
      return ~1.0-~0.12*u
    if @shot == 2
      @game.act("tide") if i == 360
      view(~18.05+~1.3*u,~10.71,~7.22-~2.38*u,~0.37-~0.88*u,~0.48-~0.14*u)
      return ~0.68+~0.18*u
    view(~4.59+~6.41*u,~10.87-~2.3*u,~4.76+~12.4*u,~0.23+~0.45*u,~0.28+~0.53*u)
    ~0.90+~0.10*u

  -> prepare(paused)
    finish = @manual == nil ? [1,2,3,1][@shot] : @manual
    divisor = @scale == nil ? [2,1,4,2][@shot] : @scale
    split = @cut == nil ? @shot == 1 : @cut
    changed = @last != @shot || finish != @finish || split != @split || divisor != @divisor
    film = @coast.film
    if film != nil
      return true if paused && !changed && film.redisplay
      film.reset_history if changed
    @last = @shot
    @finish = finish
    @divisor = divisor
    @split = split
    while @coast.graphics.mirror_divisor != divisor
      @coast.graphics.change(13)
    @coast.water(@states[finish],0,split)
    false

  -> sample
    raise "Missing reflection camera" if @source && !@coast.film.mirror_view

  -> draw
    w = @ui.w
    y = @ui.h-98
    name = SeaState.finishes[@finish]
    film = @coast.film
    if @source || @split
      mid = w / 2
      @ui.box(mid-1,0,3,y,0x081b2777)
      @ui.box(mid,0,1,y,0xfff7dfde)
      @ui.disk(mid,y / 2,5,@white)
      @ui.box(24,23,179,40,@ink)
      @ui.cap(40,36,@source ? "MIRROR SOURCE" : "CLASSIC",@gold)
      @ui.box(mid+23,23,149,40,@ink)
      @ui.cap(mid+39,36,name.upcase,@blue)
    @ui.box(0,y,w,98,@ink)
    @ui.box(0,y,w*(@frame+1) / Stillwater.frames,3,@blue)
    @ui.cap(25,y+19,"STILLWATER    /    0[@shot+1]",@gold)
    @ui.text(24,y+43,@names[@shot],w < 1200 ? 26 : 32,@white,2)
    x = w*27 / 100
    @ui.cap(x,y+19,"WATER",@blue)
    @ui.text(x,y+49,name,22,@white,1)
    x = w*42 / 100
    @ui.cap(x,y+19,"MIRROR    /    [100 / @divisor]%",@blue)
    @ui.text(x,y+49,"[film.mirror_width] x [film.mirror_height]",22,@white,1)
    x = w*63 / 100
    @ui.text(x,y+20,"1 - 4   Finish     R   Scale     Tab   Split",16,@white,1)
    @ui.text(x,y+51,"V   Source     0   Auto     Space   Pause     H   Hide",15,0xb9ced7ff)
