in Tidelight

# Hold the same source over the causeway throughout the study. Compare
# widths on the receiver without changing light power, range or exposure.
+ Optics
  ro :game, :atlas, :isolated, :fraction, :size

  -> .frames
    540

  # Start with clean undo history and the player's normal graphics settings.
  -> .editor(app,assets)
    app.play_chart(assets+"/levels/causeway.isle")
    app.act("edit")
    app.act("lamps")
    app.act("lamp_select")
    app.session.editor.target(215)
    2.times -> app.act("lighting")
    app.camera.reset(~15.13,~9.38,~3.5)
    app.camera.turn(~0.12-app.camera.yaw)
    app.camera.tilt(~0.97)
    app.camera.focus(~15.13,~0.40,~9.38)
    app.act("lamp_solo")
    app.act("lamp_split")

  -> new(@game,assets)
    @rig = Lanterns.new(@game,assets)
    @atlas = @rig.atlas
    @coast = @game.coast
    @editor = @game.session.editor
    @game.act("lamps")
    @game.act("lamp_select")
    @editor.target(215)
    @ui = @game.hud.ui
    @ink = 0x041925f5
    @gold = 0xffca78ff
    @mint = 0x72efe4ff
    @white = 0xfff6e3ff
    @names = ["The pennant","Across the path","Windward"]
    @size = @editor.lamp.size
    @fraction = ~0.0
    @isolated = false
    reset()

  -> reset
    @manual = nil
    @solo = nil
    @split = nil

  -> toggle
    @split = @fraction == 0 ? ~0.5 : ~0.0

  -> key(k)
    @manual = k-49 if k >= 49 && k <= 53
    @solo = !@isolated if k == 85
    reset() if k == 48

  -> cue(i)
    @frame = i
    @shot = i / 180
    t = (i%180) / ~179.0
    u = t*t*(3-2*t)
    @wipe = ~0.0
    if @shot == 0
      @rig.view(~15.30-~0.18*u,~0.54,~9.35,~4.85-~1.97*u,~0.87-~0.57*u,~0.60+~0.34*u)
      @preset = i < 72 ? 0 : i < 128 ? 2 : 4
    elsif @shot == 1
      @rig.view(~15.15,~0.40,~9.37,~2.52,~0.25-~0.47*u,~1.00)
      @preset = (i-180) / 36
      @wipe = ~0.5
    else
      @rig.view(~15.26-~4.45*u,~0.53,~9.26-~1.24*u,~3.9+~9.8*u,-~0.21+~1.05*u,~0.50+~0.14*u)
      @preset = 4
    ~0.97

  -> prepare(paused)
    preset = @manual == nil ? @preset : @manual
    fraction = @split == nil ? @wipe : @split
    solo = @solo == nil ? @shot == 1 : @solo
    film = @coast.film
    if film != nil
      return true if paused && solo == @isolated && fraction == @fraction && preset == @size && film.redisplay
      film.reset_history if paused || @frame%180 == 0 || @fraction != fraction
    @isolated = solo
    @fraction = fraction
    @coast.lamp_boundary = (@ui.w*fraction).round
    if preset != @size
      @game.tune_lamp(7,preset-@size)
      @size = @editor.lamp.size
    @coast.scene.channel_view = solo ? @coast.lighting.layer.channel(215) : 0
    false

  -> sample
    @power = @editor.lamp.power
    @range = @editor.lamp.radius

  -> draw
    w = @ui.w
    y = @ui.h-108
    if @fraction > 0
      x = @coast.lamp_boundary
      @ui.box(x-1,0,3,y,0x03202c77)
      @ui.box(x,0,1,y,0xfff9eae0)
      @ui.disk(x,y / 2,5,@white)
      @rig.legend(24,161,"FIXED FILTER",@gold)
      @rig.legend(w-211,187,"SOURCE SIZE",@mint)
    @ui.box(0,y,w,108,@ink)
    @ui.box(0,y,w*(@frame+1) / Optics.frames,3,@mint)
    @ui.cap(25,y+21,"OPTICS    /    0[@shot+1]",@gold)
    @ui.text(24,y+46,@names[@shot],w < 1200 ? 24 : 31,@white,2)
    x = w*24 / 100
    @ui.cap(x,y+21,"SOURCE SIZE",@mint)
    @ui.text(x,y+50,@editor.lamp.size_name,24,@white,1)
    5.times ->(i)
      px = x+123+i*26
      r = 2+i*2
      @ui.disk(px,y+64,r+3,0xffcb7944) if i == @size
      @ui.disk(px,y+64,r,i == @size ? @gold : 0x477084ff)
    x = w*51 / 100
    @ui.cap(x,y+21,@isolated ? "SOLO LAMP" : "ALL LIGHTS",@gold)
    @ui.text(x,y+53,"Power  [@power]    /    Range  [@range]",18,@white,1)
    x = w*73 / 100
    @ui.text(x,y+17,"1 - 5   Size      Tab   Split",18,@mint,1)
    @ui.text(x,y+45,"U   Solo lamp      0   Auto",16,@white)
    @ui.text(x,y+70,"Space    Pause     H    Hide",16,@white)
