in Tidelight

# Three continuous shots of Windward's finished meadow. Hold the camera
# during each wipe so a viewer can distinguish wind from camera motion.
+ Breeze
  ro :game, :fraction, :batched, :moving, :calls

  -> .frames
    540

  -> new(@game,assets)
    @field = Windward.new(@game,assets)
    @field.plant_all
    @ui = @game.hud.ui
    @camera = @game.camera
    @view = 0
    @manual = nil
    @batched = false
    @ink = 0x041b29f4
    @gold = 0xffca78ff
    @mint = 0x72efe4ff
    @white = 0xfff6e3ff
    @orange = 0xff8855ff

  -> toggle
    @manual = @manual == nil ? !@batched : !@manual

  -> key(k)
    @view = (@view+1)%4 if k == 86
    if k == 48
      @view = 0
      @manual = nil

  -> ease(i,start,length)
    @field.ease((i-start) / length.to_f)

  -> cue(i)
    @frame = i
    @game.act("lighting") if i == 350 || i == 392
    approach = ease(i,0,42)
    zoom = ease(i,171,61)
    turn = ease(i,313,91)
    retreat = ease(i,343,88)
    finish = ease(i,486,53)
    x = ~10.26-~0.71*zoom+~1.69*retreat
    y = ~0.78+~0.31*zoom-~0.47*retreat
    z = ~8.12-~0.48*zoom+~1.93*retreat
    span = ~11.1-~2.3*approach-~6.49*zoom+~10.81*retreat+~2.4*finish
    yaw = ~0.52-~0.24*approach-~0.29*zoom+~0.85*turn+~0.13*finish
    pitch = ~0.69-~0.32*zoom+~0.24*turn
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,y,z)
    @camera.pan(0,~0.04*@ui.h)
    @wipe = ~0.53*(ease(i,43,35)-ease(i,142,29))
    @wipe += ~0.61*(ease(i,232,29)-ease(i,300,22))
    @wipe += ~0.46*(ease(i,431,17)-ease(i,468,18))
    ~0.23+~0.23*ease(i,164,152)+~0.49*ease(i,336,96)

  -> prepare(paused)
    @next = @manual == nil ? @frame >= 103 : @manual
    film = @game.coast.film
    return true if paused && film != nil && film.redisplay
    @batched = @next
    film.batch_velocity = @batched if film != nil
    false

  -> sample
    film = @game.coast.film
    raise "Breeze needs temporal rendering" if film == nil || !film.temporal
    @moving = film.moving
    @calls = film.motion_calls
    @fraction = [@wipe,~0.0,~0.5,~1.0][@view]
    if @fraction > 0
      raise "Motion view unavailable" if !film.flow_view(@fraction,~2.0)
      @ui.box((@ui.w*@fraction).round,0,2,@ui.h,@mint) if @fraction < 1

  -> draw
    w = @ui.w
    y = @ui.h-99
    @ui.box(24,24,230,42,@ink)
    @ui.box(24,24,3,42,@gold)
    @ui.cap(41,37,"BREEZE    /    TUREAL",@gold)
    if @fraction > ~0.27
      @ui.box(24,71,230,41,@ink)
      @ui.disk(44,91,5,@orange)
      @ui.text(57,82,"Left",17,@white,1)
      @ui.disk(133,91,5,@mint)
      @ui.text(147,82,"Right",17,@white,1)
    @ui.box(w-335,24,311,42,@ink)
    mode = @next ? "BATCHED DRAWS" : "SINGLE DRAWS"
    @ui.cap(w-316,37,(@next == @batched ? "TAB" : "NEXT")+"    /    "+mode,@mint)
    @ui.box(0,y,w,99,@ink)
    @ui.box(0,y,w*(@frame+1) / Breeze.frames,3,@mint)
    chapter = @frame < 193 ? "Windward" : @frame < 364 ? "At the mill" : "Lantern light"
    @ui.cap(27,y+19,@fraction > 0 ? "MOTION VECTORS" : "TEMPORAL AA",@gold)
    @ui.text(26,y+43,chapter,w < 1150 ? 25 : 32,@white,2)
    x = w*29 / 100
    @ui.cap(x,y+19,"MOTION DRAWS",@gold)
    @ui.text(x,y+43,"[@ui.grouped(@calls)] of [@ui.grouped(@moving)]",28,@white,1)
    x = w*53 / 100
    @ui.cap(x,y+19,"DRAWS SAVED",@gold)
    @ui.text(x,y+43,@moving > 0 ? "[((@moving-@calls)*100) / @moving]%" : "-",28,@mint,1)
    x = w*72 / 100
    @ui.text(x,y+20,"V    View     /     0    Auto",17,@white,1)
    @ui.text(x,y+53,"Space    Pause      H    Hide",17,@white)
