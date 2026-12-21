in Tidelight

# One editable Windward variant for the live flight, the editor shortcut
# and the portable chart test. Only the imported fleet uses these levels.
+ Flotilla
  -> .frames
    540

  -> .editor(game,assets,generated = false)
    game.play_chart(assets+"/levels/windward.isle")
    game.act("edit")
    s = game.session
    e = s.editor
    source = s.add_model(assets+"/models/flagship.obj")
    proxy = s.add_model(assets+"/models/cutter.obj")
    level = s.voyage.restart.level
    g = level.grid
    # The starting line follows the open water south of the harbour.
    4.times ->(row)
      16.times ->(col)
        x = 4+col
        z = 12+row
        i = g.index(x,z)
        if g.tiles[i] == "." && level.props[i] == nil && (x+z)%2 == 0 && (z != 15 || (x-11).abs > 1)
          size = 76+(13*col+23*row)%47
          level.props[i] = Prop.new(source,(7+col+2*row)%5+2,size,0,0,-(size*12 / 100))
    level.props[g.index(11,16)] = Prop.new(source,3,166,0,0,-20)
    levels = {}
    if generated
      middle = Tureal:ReducedModel.from_library(s.library,source,25)
      raise "Flagship did not reduce" if middle.key == nil
      levels[source] = [[208,s.register_model(middle.key)],[72,proxy]]
    else
      levels[source] = [[112,proxy]]
    level.set_details(levels)
    e.replace(level)
    e.choose(source)
    game.rebuild
    game.camera.reset(11,13,generated ? ~12.6 : ~9.3)
    game.act("lod_panel")
    source

  -> new(@game,assets,@generated = false)
    @source = Flotilla.editor(@game,assets,@generated)
    @game.act("lod_panel")
    @ui = @game.hud.ui
    @scene = @game.coast.scene
    @camera = @game.camera
    @fleet = @game.scenery.groups[@source]
    raise "Missing fleet" if @fleet == nil || @fleet.node.detail == nil || @game.scenery.missing > 0
    @caption = "WINDWARD    /    SOUTH SOUND"
    if @generated
      models = @game.scenery.assets
      middle = @game.session.editor.level.details[@source][0][1]
      @caption = "[models[@source].triangles] TO [models[middle].triangles] TRIANGLES PER BOAT"
    @ink = 0x041d2bf4
    @gold = 0xffce76ff
    @mint = 0x83ebd4ff
    @white = 0xfff9eaff
    @override = false
    [7,8,9,11,12].each ->(row) @game.coast.graphics.change(row)

  -> toggle
    @override = true
    @scene.lod_enabled = !@scene.lod_enabled

  -> ease(t)
    u = [[t,~0.0].max,~1.0].min
    u*u*(3-2*u)

  -> cue(i)
    @frame = i
    # Hold the camera through the full-detail comparison. A manual
    # toggle owns the setting for the rest of the flight.
    @scene.lod_enabled = i < 240 || i >= 300 if !@override
    opening = ease(i / ~115.0)
    out = ease((i-70) / ~151.0)
    home = ease((i-337) / ~177.0)
    if @generated
      # Pull back through all three levels, then hold the middle
      # distance through both switches before sailing home.
      out = ease((i-40) / ~103.0)-~0.63*ease((i-145) / ~73.0)
      out += ~0.63*ease((i-333) / ~94.0)
      home = ease((i-419) / ~107.0)
    span = ~2.44+out*~15.9-home*~14.45
    x = 11+out*~0.8-home*~1.4
    z = 16-out*~7.1+home*~6.3
    @camera.reset(x,z,span)
    @camera.turn(~1.18-opening*~0.92+out*~0.46-home*~0.88-@camera.yaw)
    @camera.tilt(~0.35+out*~0.41-home*~0.44)
    @camera.focus(x,~0.61,z)
    @camera.pan(0,~0.033*@ui.h)
    ~0.20+~0.38*out+~0.27*home

  -> sample
    counts = @game.scenery.detail_counts(@source)
    @fine = counts[0]
    @middle = counts[1]
    @coarse = counts.last
    @submitted = @scene.submitted

  -> draw
    w = @ui.w
    y = @ui.h-101
    @ui.box(26,24,@generated ? 276 : 246,42,@ink)
    @ui.box(26,24,3,42,@gold)
    @ui.cap(42,37,@generated ? "SHIPWRIGHT    /    TUREAL" : "FLOTILLA    /    TUREAL",@gold)
    @ui.box(w-292,24,266,42,@ink)
    @ui.cap(w-275,37,@scene.lod_enabled ? "TAB    /    AUTOMATIC" : "TAB    /    FULL MESH",@mint)
    @ui.box(0,y,w,101,@ink)
    @ui.box(0,y,(@frame+1)*w / Flotilla.frames,3,@mint)
    @ui.cap(28,y+19,@caption,@gold)
    title = @frame < 89 ? "A closer look" : (@frame < 220 ? "The starting line" : (@frame < 340 ? "The same view" : "Evening tide"))
    @ui.text(26,y+43,title,w < 1200 ? 26 : 33,@white,2)
    if @generated
      boats(31,"ORIGINAL",@fine)
      boats(44,"GENERATED   /   25%",@middle)
      boats(62,"DISTANT",@coarse)
    else
      boats(32,"FLEET    /    FINE",@fine)
      boats(52,"FLEET    /    DISTANT",@coarse)
    x = w*75 / 100
    @ui.cap(x,y+19,"CAMERA TRIANGLES",@mint)
    @ui.text(x,y+48,"[@submitted]",21,@white,1)

  -> boats(percent,label,count)
    x = @ui.w*percent / 100
    @ui.cap(x,@ui.h-82,label,@mint)
    @ui.text(x,@ui.h-53,count == 1 ? "1 boat" : "[count] boats",21,@white,1)
