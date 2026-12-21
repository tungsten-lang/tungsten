in Tidelight

# One animated texture feeds every balloon and all three detail levels.
# Keep the GLB's metal, roughness and occlusion maps on each level.
+ Loom
  ro :live, :map, :count

  -> .frames
    540

  -> .editor(game,assets)
    game.act("map13")
    game.act("edit")
    game.act("select")
    game.place(356)
    c = game.camera
    c.reset(11,15,~4.1)
    c.turn(~0.56-c.yaw)
    c.tilt(~0.35)
    c.focus(11,~1.96,15)
    game.drop(assets+"/shaders/Loom.glsl")

  -> new(@game,assets)
    @game.act("map13")
    @game.act("edit")
    @camera = @game.camera
    @ui = @game.hud.ui
    @scene = @game.coast.scene
    @map = @scene.pattern(assets+"/shaders/Loom.glsl",1024,66,66)
    @key = @game.session.level.details.keys.first
    @balloons = []
    @count = 0
    @game.scenery.groups.values.each ->(group)
      if group.key == @key
        @balloons.push(group.node)
        @count += group.cells.size
    raise "Missing Crown Inlet models" if @count == 0 || @game.scenery.missing > 0
    @override = false
    @live = false
    @last = nil
    @frame = 0
    @ink = 0x031a2df5
    @gold = 0xffcb6aff
    @white = 0xfff6dcff
    @mint = 0x81edd6ff
    [7,8,9,11,12].each ->(row) @game.coast.graphics.change(row)

  -> toggle
    @override = true
    @live = !@live

  -> ease(t)
    u = [[t,~0.0].max,~1.0].min
    u*u*(3-2*u)

  -> cue(i)
    @frame = i
    @live = i >= 48 if !@override
    near = ease(i / ~189.0)
    out = ease((i-126) / ~156.0)
    home = ease((i-303) / ~165.0)
    x = 11+~0.35*near-~0.35*out+~4.3*home
    z = 15-~6.1*out+~5.05*home
    @camera.reset(x,z,~3.25-~0.85*near+~14.8*out-~14.55*home)
    @camera.turn(~0.87-~1.2*near+~0.98*out-~1.46*home-@camera.yaw)
    @camera.tilt(~0.23+~0.55*out-~0.54*home)
    @camera.focus(x,~2.04-~1.45*out+~0.98*home,z)
    @camera.pan(0,~0.023*@ui.h)
    ~0.18+~0.26*out+~0.26*home

  -> prepare(paused)
    film = @game.coast.film
    if film != nil
      # A new base color has no compatible history, even on a stationary mesh.
      film.reset_history if @last != @live
      return true if paused && @last == @live && @shown == @frame && film.redisplay
    @shown = @frame
    @last = @live
    if @live && @map.frame != @frame
      @map.render(@frame / ~30.0,~1.0 / 30,@frame)
    @balloons.each ->(node) node.texture = @live ? @map.slot : -1
    false

  -> sample
    @counts = @game.scenery.detail_counts(@key)

  -> draw
    w = @ui.w
    y = @ui.h-100
    @ui.box(26,24,216,42,@ink)
    @ui.box(26,24,3,42,@gold)
    @ui.cap(43,37,"LOOM    /    TUREAL",@gold)
    @ui.box(w-292,24,266,42,@ink)
    @ui.cap(w-274,37,@live ? "TAB    /    LIVE SILK" : "TAB    /    GLB SILK",@mint)
    @ui.box(0,y,w,100,@ink)
    @ui.box(0,y,(@frame+1)*w / Loom.frames,3,@gold)
    @ui.cap(28,y+20,"CROWN INLET",@gold)
    @ui.text(26,y+43,"Night navigator",w < 1200 ? 26 : 33,@white,2)
    info(28,"BASE COLOR",@live ? "Loom.glsl" : "Original")
    info(47,"TEXTURE",@live ? "1024 x 1024" : "Embedded")
    info(65,"BALLOONS",@count.to_s)
    info(80,"NEAR   /   MID   /   FAR","[@counts[0]]   /   [@counts[1]]   /   [@counts[2]]")
    if @live && @frame >= 190 && @frame < 366
      side = @ui.h / 4
      @ui.box(w-48-side,y-66-side,22+side,56+side,@ink)
      @map.draw(w-37-side,y-54-side,side)
      @ui.cap(w-37-side,y-38,"LIVE TEXTURE",@gold)

  -> info(percent,title,value)
    x = @ui.w*percent / 100
    @ui.cap(x,@ui.h-80,title,@mint)
    @ui.text(x,@ui.h-51,value,22,@white,1)
