use ../game/app

# A repeatable input sequence for checking the moving game and editor.
# Record at 30 fps by sampling every other fixed 60 Hz game tick.
+ Crossing
  ro :frames

  -> new(@dir)
    @app = Tidelight:App.new(Env.get("TUREAL_ASSETS") || "assets",@dir + "/player",true)
    @app.record_audio(@dir + "/mix.wav")
    @frames = 0

  -> run_for(count,turn = ~0.0)
    count.times ->(i)
      # Ease a camera move in and out while the simulation advances.
      t = (i+~0.5) / count
      if turn != 0
        delta = turn * 6*t*(1-t) / count
        if @app.inspector != nil
          @app.inspector.orbit(delta)
        else
          @app.camera.turn(delta)
      @app.frame()
      @app.frame("[@dir]/[@frames].png")
      @frames += 1

  -> travel(index,count)
    v = @app.session.voyage
    n = v.log.size
    @app.order(index)
    raise "Order [index] failed on day [v.day]" if v.log.size != n+1
    run_for(count)

  # Keep zoom speed proportional to the current field of view. Move the
  # focus in world space so the harbor stays on screen for the whole shot.
  -> approach(x,z,span,turn,count)
    c = @app.camera
    a = c.x
    b = c.z
    start = c.span
    yaw = c.yaw
    count.times ->(j)
      t = (j+1).to_f / count
      u = t*t*(3-2*t)
      c.focus(a+(x-a)*u,0,b+(z-b)*u)
      c.zoom(start*Math.pow(span / start,u) / c.span)
      c.turn(yaw+turn*u-c.yaw)
      run_for(1)

  # Advance omitted days with the same validated commands as the replay.
  -> advance(orders,end_at)
    s = @app.session
    while s.voyage.log.size < end_at
      raise "Invalid route" if !s.order(orders[s.voyage.log.size])
    @app.rebuild

  -> strait
    orders = File.read("tests/strait.route").strip.split(" ").map ->(i) i.to_i
    c = @app.camera
    @app.act("map6")
    @app.act("atlas")
    run_for(54)
    @app.act("map6")
    @app.refocus
    run_for(22)
    approach(~39.4,~44.2,~9.0,-~0.38,79)
    run_for(25,~0.36)
    @app.follow
    c.turn(-~1.62)
    @app.track(~1.0)
    travel(3557,44)
    travel(3554,44)
    travel(-1,21)
    travel(3553,24)
    travel(3551,42)
    @app.follow
    advance(orders,11)
    c.reset(~21.2,~38.9,~8.3)
    travel(3142,24)
    travel(3139,26)
    travel(3138,10)
    raise "Beacon" if @app.session.voyage.lit != 1
    approach(~20.5,~38.3,~5.4,~0.96,66)
    advance(orders,19)
    @app.follow
    c.turn(~1.16-c.yaw)
    @app.track(~1.0)
    travel(2418,28)
    raise "Missing escort" if !@app.session.voyage.escort
    run_for(36,-~0.63)
    travel(2421,48)
    @app.act("edit")
    run_for(22)
    approach(~39.4,~44.8,~9.8,-~0.24,59)
    @app.act("objects")
    @app.place(3562+80)
    3.times ->
      @app.act("turn+")
      run_for(8)
    @app.act("lighting")
    run_for(38,~0.46)
    @app.act("lighting")
    run_for(51,~0.52)
    @app.act("sounds")
    @app.act("sound_select")
    @app.place(3720)
    @app.act("audition")
    run_for(26)
    4.times ->
      @app.act("nearer")
      run_for(8)
    @app.act("condition")
    run_for(21)
    @app.act("lighting")
    run_for(42,-~0.48)
    @app.act("leave")
    advance(orders,120)
    c.reset(~39.6,~43.1,~7.2)
    run_for(32)
    travel(-1,24)
    travel(3560,31)
    raise "Rescue incomplete" if @app.session.voyage.status != "won"
    run_for(58)
    finish()

  -> material
    @app.act("terrain")
    @app.drop("assets/materials/rocky_terrain_02")
    view = @app.inspector
    run_for(45,-~0.5)
    @app.inspection("cook")
    raise "Material export" if view.cookable || view.textures.levels != 11
    run_for(52,~0.52)
    view.scene.channel_view = 3
    view.textures.select(2)
    run_for(40,~0.42)
    view.scene.channel_view = 0
    view.textures.select(-1)
    view.cycle_repeat
    run_for(33,-~0.3)
    @app.inspection("apply")
    raise "Material application" if @app.session.level.ground == nil
    run_for(39)
    @app.act("undo")
    run_for(13)

  -> record
    run_for(39)
    @app.follow
    @app.camera.zoom(~0.75,~1.85)
    run_for(45,-~0.48)
    travel(143,23)
    travel(142,21)
    travel(127,21)
    @app.follow
    [112,111,96,81,66].each ->(i) travel(i,12)
    run_for(18)
    travel(-1,15)
    [51,52,37].each ->(i) travel(i,13)
    run_for(24)
    [52,51,66,81,80].each ->(i) travel(i,12)
    raise "Beacon missing" if @app.session.voyage.lit != 1
    run_for(105,~0.38)

    @app.act("edit")
    @app.act("objects")
    run_for(21)
    @app.place(69)
    run_for(12)
    3.times ->
      @app.act("size+")
      @app.act("turn+")
      run_for(7)
    @app.act("lighting")
    run_for(39)
    @app.act("lighting")
    run_for(78,-~0.34)
    material()
    @app.act("leave")

    @app.act("menu")
    @app.act("audio")
    run_for(26)
    @app.act("down")
    3.times ->
      @app.act("softer")
      run_for(6)
    @app.act("defaults")
    run_for(17)
    @app.act("back")
    @app.act("menu")

    @app.act("map3")
    @app.act("atlas")
    run_for(42)
    @app.act("map3")
    run_for(24)
    [94,92].each ->(i) travel(i,32)
    @app.follow
    @app.camera.turn(-~1.86)
    @app.track(~1.0)
    run_for(36,~0.64)
    travel(95,56)
    run_for(36,~1.3)
    @app.follow
    [-1,99,100,100,-1,102,97].each ->(i) travel(i,32)
    raise "Rescue incomplete" if @app.session.voyage.status != "won"
    run_for(83)
    finish()

  -> finish
    raise "audio drift" if @app.sound.mix.clock != @frames*1600
    raise "dropped voices" if @app.sound.mix.dropped > 0
    @app.finish_audio

GC.enable
dir = argv().first
raise "Pass a fresh directory for frames" if dir == nil || File.exist?(dir)
File.mkdir_p(dir)
raise "Graphics unavailable" if !ccall("w_tu_open","Tidelight",1280,800,true)
begin
  crossing = Crossing.new(dir)
  if argv().size == 2 && argv()[1] == "--strait"
    crossing.strait
  else
    crossing.record
  << "Recorded [crossing.frames] frames"
ensure
  ccall("w_tu_close")
