in Tidelight

# A flight through the chart with a fixed output lattice. The recorded
# sequence sets explicit scales so its pixels are independent of the host.
# Live Auto reads the last completed frame, including the actual swap.
+ Pulse
  ro :game, :shot, :lenses, :flow, :scale, :aim

  -> .frames
    720

  -> new(@game)
    @island = Sunbreak.new(@game)
    @coast = @game.coast
    @camera = @game.camera
    @ui = @game.hud.ui
    @coast.sky(Weather.preset(2))
    @names = ["Dawn patrol","Rotor blades","Beacon hill","Last light"]
    grid = @game.session.editor.level.grid
    @beacon = [19,@coast.altitude(grid,grid.index(19,9))+~1.54,9]
    @scales = [100,83,75,67]
    @gold = 0xffcc7aff
    @mint = 0x7de8d6ff
    @white = 0xfff7e5ff
    @muted = 0xa8cbd5ff
    @ink = 0x031c2bf5
    @previous = -1
    @lenses = false
    @scale = 100
    key(48)

  -> toggle
    @detail = !@lenses

  -> key(k)
    if k == 48
      @manual = nil
      @detail = nil
      @flow = false
      @aim = nil
    @manual = @scales[k-49] if k >= 49 && k <= 52
    @manual = 0 if k == 65
    @manual = -1 if k == 70
    @flow = !@flow if k == 86

  -> cue(i)
    @frame = i
    @shot = i / 180
    t = (i%180) / ~179.0
    u = t*t*(3-2*t)
    if @shot == 0
      @island.view(~13.2-~3.1*u,~0.38,~9.1,~21.0-~12.9*u,-~0.78+~1.38*u,~0.83-~0.34*u)
      return ~0.09+~0.25*u
    if @shot == 1
      @island.view(~10.47,~0.94,~7.70,~5.3-~2.6*u,~0.35-~0.61*u,~0.51+~0.36*u)
      return ~0.34+~0.21*u
    if @shot == 2
      @game.act("lighting") if i == 360
      @island.view(~17.95,~1.02,~6.7,~8.7-~3.1*u,-~0.79+~1.45*u,~0.68-~0.17*u)
      return ~0.56+~0.28*u
    @game.act("lighting") if i == 540
    @island.view(~10.0+~1.4*u,~0.87,~9.7,~4.55+~15.35*u,~0.6-~1.33*u,~0.53+~0.18*u)
    ~0.86+~0.14*u

  -> prepare(paused)
    @scale = @manual == nil ? [100,67,75,83][@shot] : @manual
    @lenses = @detail == nil ? @shot == 1 || @shot == 2 : @detail
    g = @coast.graphics
    changed = @previous != @shot || @scale != g.percent
    while g.percent != @scale
      g.change(10)
    film = @coast.film
    if film != nil
      return true if paused && !changed && film.redisplay
      film.reset_history if @previous != @shot
      if !paused && !changed && @scale <= 0
        film.frame_time(ccall("w_tu_interval_ms"),ccall("w_tu_backlog"))
    @previous = @shot
    false

  -> sample
    if @ui.held && @ui.my < @ui.h-104 && @game.profiler == nil
      @aim = [@ui.mx / @ui.w.to_f,@ui.my / @ui.h.to_f]

  -> details(film)
    w = @ui.w / 16
    h = @ui.h / 19
    x = @ui.w-4*w-26
    target = [[~10.6,~0.85,~9.1],[~9.72,~1.66,~7.49],@beacon,[~11.2,~1.0,~9.2]][@shot]
    cx = @aim == nil ? @camera.project_x(target[0],target[2]) : @aim[0]*@ui.w
    cy = @aim == nil ? @camera.project_y(target[0],target[1],target[2]) : @aim[1]*@ui.h
    sx = [[cx.round-w / 2,0].max,@ui.w-w].min
    sy = [[cy.round-h / 2,0].max,@ui.h-h].min
    x = 26 if sx+w >= x-12
    [sx-3,sx+w+2].each_with_index ->(a,i)
      [sy-3,sy+h+2].each_with_index ->(b,j)
        @ui.line(a,b,a+(1-2*i)*13,b,5,@ink)
        @ui.line(a,b,a,b+(1-2*j)*13,5,@ink)
        @ui.line(a,b,a+(1-2*i)*13,b,2,@white)
        @ui.line(a,b,a,b+(1-2*j)*13,2,@white)
    2.times ->(i)
      y = 62+i*(4*h+52)
      color = i == 0 ? @gold : @mint
      @ui.box(x-3,y-36,4*w+6,4*h+39,@ink)
      @ui.box(x-3,y-36,3,36,color)
      @ui.cap(x+12,y-25,i == 0 ? "RASTER" : "TEMPORAL AA",color)
      @ui.cap(x+4*w-42,y-25,"4X",@white)
      raise "Missing magnification" if !film.loupe(i == 1,sx,sy,w,h,x,y,4)

  -> draw
    film = @coast.film
    return if film == nil || @coast.film_error != ""
    w = @ui.w
    y = @ui.h-104
    if @flow && film.flow_view(~0.48,~2.0)
      @ui.box(w*48 / 100,0,2,y,@mint)
      @ui.box(23,23,206,40,@ink)
      @ui.cap(36,36,"OBJECT MOTION",@mint)
    details(film) if @lenses
    @ui.box(0,y,w,104,@ink)
    @ui.box(0,y,w*(@frame+1) / Pulse.frames,3,@mint)
    @ui.cap(26,y+20,"PULSE   /   0[@shot+1]",@gold)
    @ui.text(25,y+44,@names[@shot],w >= 1200 ? 34 : 26,@white,2)
    x = w*22 / 100
    mode = @scale == -1 ? "FAST" : @scale == 0 ? "AUTO" : "RASTER"
    @ui.cap(x,y+20,"[mode]   [film.percent]%",@gold)
    @ui.text(x,y+48,"[film.raster_width] x [film.raster_height]",w >= 1200 ? 23 : 19,@white,1)
    x = w*40 / 100
    @ui.cap(x,y+20,"OUTPUT",@mint)
    @ui.text(x,y+48,"[film.width] x [film.height]",w >= 1200 ? 23 : 19,@white,1)
    x = w*57 / 100
    @ui.text(x,y+16,"1 - 4   Scale     A   Auto     F   Fast     0   Reset",16,@mint,1)
    @ui.text(x,y+43,"Tab   Detail     Drag   Aim     V   Motion     F12   Timing",16,@white)
    @ui.text(x,y+70,"Space   Pause       H   Hide       Esc   Exit",16,@muted)
