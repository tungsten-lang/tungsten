in Tidelight

# Use the actual campaign chart and model slots. At the overview a
# second load compares private and shared image storage in a fixed view.
+ Skylark
  ro :memory

  -> .frames
    540

  -> .editor(app)
    app.act("map13")
    app.act("edit")
    e = app.session.editor
    key = e.level.details.keys.first
    e.choose(key)
    app.rebuild
    c = app.camera
    c.reset(11,12,~9.7)
    c.turn(~0.26-c.yaw)
    c.tilt(~0.51)
    c.focus(11,~0.9,12)
    app.act("lod_panel")
    key

  -> new(@game)
    @source = Skylark.editor(@game)
    @game.act("lod_panel")
    @ui = @game.hud.ui
    @camera = @game.camera
    @scenery = @game.scenery
    @share = true
    @alternates = @game.session.level.details[@source].size
    @private_count = 0
    @override = false
    @memory = @scenery.model_storage(@source)
    raise "Missing balloons" if @scenery.missing > 0 || @memory.count == 0
    @ink = 0x031a2df2
    @gold = 0xffcb6aff
    @white = 0xfff6dcff
    @mint = 0x81edd6ff
    [7,8,9,11,12].each ->(row) @game.coast.graphics.change(row)

  -> toggle
    @override = true
    @share = !@share

  -> ease(t)
    u = [[t,~0.0].max,~1.0].min
    u*u*(3-2*u)

  -> cue(i)
    @frame = i
    @share = i < 220 || i >= 300 if !@override
    near = ease(i / ~119.0)
    out = ease((i-80) / ~122.0)
    home = ease((i-339) / ~172.0)
    x = 11+~1.3*near-~1.3*out+~4.6*home
    z = 15-~6.1*out+~4.95*home
    @camera.reset(x,z,~2.92+~15.6*out-~14.5*home)
    @camera.turn(~0.64-~0.98*near+~0.77*out-~1.08*home-@camera.yaw)
    @camera.tilt(~0.29+~0.46*out-~0.44*home)
    @camera.focus(x,~2.02-~1.42*out+~0.87*home,z)
    @camera.pan(0,~0.027*@ui.h)
    ~0.21+~0.31*out+~0.39*home

  -> sample
    # Service at most one request per rendered frame, even if the clock
    # catches up several ticks, or the viewer toggles while paused. The
    # private levels always form a prefix, so reversing is a single step.
    target = @share ? 0 : @alternates
    if @private_count != target
      index = @share ? @private_count-1 : @private_count
      @scenery.reload_detail_level(@source,index,@share)
      @private_count += @share ? -1 : 1
      @memory = @scenery.model_storage(@source)
    @counts = @scenery.detail_counts(@source)

  -> draw
    w = @ui.w
    y = @ui.h-102
    @ui.box(26,24,246,42,@ink)
    @ui.box(26,24,3,42,@gold)
    @ui.cap(43,37,"SKYLARK    /    TUREAL",@gold)
    @ui.box(w-313,24,287,42,@ink)
    policy = @share ? "SHARED MAPS" : "PRIVATE MAPS"
    policy = "SWITCHING" if @private_count > 0 && @private_count < @alternates
    @ui.cap(w-294,37,"TAB    /    [policy]",@mint)
    @ui.box(0,y,w,102,@ink)
    @ui.box(0,y,(@frame+1)*w / Skylark.frames,3,@gold)
    @ui.cap(28,y+20,"EXPEDITION    /    14",@gold)
    @ui.text(26,y+43,"Crown Inlet",w < 1200 ? 27 : 34,@white,2)
    info(26,"NEAR    /    MID    /    FAR","[@counts[0]]     /     [@counts[1]]     /     [@counts[2]]")
    info(49,"GPU TEXTURES","[@memory.count] maps")
    info(67,"MAP STORAGE",@memory.storage)
    info(85,"SAVED",@memory.savings)

  -> info(percent,title,value)
    x = @ui.w*percent / 100
    @ui.cap(x,@ui.h-82,title,@mint)
    @ui.text(x,@ui.h-54,value,22,@white,1)
