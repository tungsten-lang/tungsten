in Tidelight

# Both loupes read the same frame before bloom and display filtering.
# Camera cuts, time and wind are independent of the selected filter.
+ Focus
  ro :game, :zoom, :sx, :sy, :sw, :sh, :inspecting

  -> .frames
    540

  -> new(@game,assets)
    @field = Lanterns.new(@game,assets)
    @ui = @game.hud.ui
    @camera = @game.camera
    @coast = @game.coast
    @scene = @coast.scene
    @ink = 0x041925f5
    @gold = 0xffca78ff
    @mint = 0x72efe4ff
    @white = 0xfff6e3ff
    @names = ["Canvas sails","Signal flag","Harbor lights"]
    @last = -1
    key(48)

  -> toggle
    @solid = !@solid

  -> key(k)
    if k >= 49 && k <= 51
      @surface = k != 49
      @weighted = k == 51
    @inspect = !inspect_now() if k == 82
    @zoom = @zoom == 4 ? 2 : @zoom == 2 ? 0 : 4 if k == 86
    if k == 48
      @solid = true
      @surface = true
      @weighted = true
      @inspect = nil
      @zoom = 4
      @aim = nil

  # Shared with the supersampled error measurement. The first second
  # leads into the measured portion of each orbit.
  -> shot(k,t)
    if k == 0
      @field.view(~9.52,~0.86,~7.50,~3.65,~0.27+~0.22*t,~0.55)
    elsif k == 1
      @field.view(~15.13,~0.49,~9.38,~2.85,~0.31-~0.34*t,~0.81)
    else
      @field.view(~11.0+~0.3*t,~0.65,~9.0,~11.5,~0.82+~0.12*t,~0.66)

  -> cue(i)
    @frame = i
    @part = i / 180
    shot(@part,(i%180-30) / ~30.0)
    ~0.92

  -> prepare(paused)
    film = @coast.film
    if film != nil
      return true if paused && film.redisplay
      film.history_filter(@surface,@weighted)
      film.reset_history if @last != @part
    @scene.solid_camera = @solid
    @last = @part
    false

  -> sample
    @aim = [@ui.mx / @ui.w.to_f,@ui.my / @ui.h.to_f] if @ui.held && @ui.my < @ui.h-104

  -> locate
    @sw = @ui.w / (4*@zoom)
    @sh = @ui.h / (5*@zoom)
    if @aim == nil
      # Rotor hub, stitched diamond and the roof above the landing.
      target = [[~9.72,~1.66,~7.49],[~15.24,~1.29,~9.0],[~12.0,~0.93,~11.0]][@part]
      x = @camera.project_x(target[0],target[2])
      y = @camera.project_y(target[0],target[1],target[2])
    else
      x = @aim[0]*@ui.w
      y = @aim[1]*@ui.h
    @sx = [[x.round-@sw / 2,0].max,@ui.w-@sw].min
    @sy = [[y.round-@sh / 2,0].max,@ui.h-@sh].min
    # Thin registration marks leave the inspected pixels uncovered.
    [@sx-3,@sx+@sw+2].each_with_index ->(a,i)
      [@sy-3,@sy+@sh+2].each_with_index ->(b,j)
        @ui.line(a,b,a+(1-i*2)*11,b,4,@ink)
        @ui.line(a,b,a,b+(1-j*2)*11,4,@ink)
        @ui.line(a,b,a+(1-i*2)*11,b,2,@white)
        @ui.line(a,b,a,b+(1-j*2)*11,2,@white)

  -> inset(resolved,label,color)
    w = @sw*@zoom
    h = @sh*@zoom
    x = resolved ? @ui.w-26-w : 26
    y = @ui.h-130-h
    @ui.box(x-3,y-35,w+6,h+38,@ink)
    @ui.box(x-3,y-35,3,35,color)
    @ui.cap(x+12,y-25,label,color)
    @ui.cap(x+w-43,y-25,"[@zoom]X",@white)
    raise "Camera loupe unavailable" if !@coast.film.loupe(resolved,@sx,@sy,@sw,@sh,x,y,@zoom)

  -> inspect_now
    return @inspect if @inspect != nil
    @part == 1 && @frame >= 204 && @frame < 336

  -> history_key
    x = @ui.w / 2
    @ui.box(x-1,0,2,@ui.h-104,@mint)
    @ui.box(23,23,344,42,@ink)
    @ui.cap(37,37,"HISTORY",@white)
    ["NEW","LOW","HIGH"].each_with_index ->(word,i)
      a = 133+78*i
      @ui.box(a,38,12,12,[0xff4814ff,0x416995ff,@mint][i])
      @ui.cap(a+19,37,word,@white)
    @ui.box(x+23,23,124,42,@ink)
    @ui.cap(x+38,37,"RESOLVED",@mint)

  -> draw
    w = @ui.w
    y = @ui.h-104
    film = @coast.film
    @inspecting = inspect_now() && film != nil && @coast.film_error == "" && film.history_view()
    history_key() if @inspecting
    if @zoom > 0 && film != nil && @coast.film_error == ""
      locate()
      inset(false,"SINGLE SAMPLE",@gold)
      inset(true,!film.surface_history ? "DEPTH CUTOFF" : film.weighted_history ? "WEIGHTED" : "SURFACE",@mint)
    @ui.box(0,y,w,104,@ink)
    @ui.box(0,y,w*(@frame+1) / Focus.frames,3,@mint)
    @ui.cap(26,y+21,"FOCUS    /    0[@part+1]",@gold)
    @ui.text(25,y+44,@names[@part],w < 1200 ? 24 : 32,@white,2)
    x = w*24 / 100
    @ui.cap(x,y+21,"OPAQUE PATH",@gold)
    @ui.text(x,y+46,@ui.grouped(@scene.solid_triangles)+" / "+@ui.grouped(@scene.submitted),w < 1200 ? 19 : 25,@mint,1)
    x = w*47 / 100
    @ui.cap(x,y+21,"TRIANGLE SHARE",@gold)
    percent = 100*@scene.solid_triangles / [@scene.submitted,1].max
    @ui.text(x,y+46,"[percent]%",25,@white,1)
    @ui.box(x+75,y+56,w / 12,6,0x254457ff)
    @ui.box(x+75,y+56,w / 12*percent / 100,6,@mint)
    x = w*68 / 100
    pending = @solid != @scene.solid_camera || (film != nil && (@surface != film.surface_history || @weighted != film.weighted_history))
    @ui.text(x,y+15,pending ? "Change on resume" : "1   Cutoff     2   Surface     3   Weighted",16,@mint,1)
    @ui.text(x,y+42,"R   History     V   Zoom     Drag   Aim     0   Reset",16,@white)
    @ui.text(x,y+68,"Tab   Opaque     Space   Pause     H   Hide     Esc   Exit",16,@white)
