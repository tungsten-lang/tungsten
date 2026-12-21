in Tidelight

# Keep the restoration strategy and the receiver filter independent.
# Both halves of a wipe sample the same animated distance maps.
+ Lanterns
  ro :game, :fraction, :cached, :atlas, :panorama, :optimized

  -> .frames
    540

  -> new(@game,assets)
    @field = Windward.new(@game,assets)
    @field.plant_all
    # Aim a high, warm lamp past the pennant so its shadow falls across
    # the path. Make the change on this tour's private editor history.
    editor = @game.session.editor
    editor.use_tool("lamp_select")
    editor.target(239)
    editor.use_tool("lamp_move")
    editor.target(215)
    editor.adjust_lamp(1,6)
    editor.adjust_lamp(3,5)
    editor.adjust_lamp(6,-2)
    editor.use_tool("terrain")
    2.times ->(i) @game.act("lighting")
    @coast = @game.coast
    @atlas = @coast.scene.local_shadows
    @camera = @game.camera
    @ui = @game.hud.ui
    @view = 0
    @manual = nil
    @solo = nil
    @depth = nil
    @geometry = nil
    @panorama = false
    @optimized = false
    @cached = false
    @ink = 0x041925f5
    @gold = 0xffca78ff
    @mint = 0x72efe4ff
    @white = 0xfff6e3ff
    @coast.graphics.change(12)
    @names = ["West light","The causeway","Windward"]

  -> toggle
    @manual = @manual == nil ? !@cached : !@manual

  -> key(k)
    @depth = !@panorama if k == 80
    @geometry = @geometry == nil ? !@optimized : !@geometry if k == 71
    @solo = !@isolated if k == 85
    @view = (@view+1)%4 if k == 86
    if k == 48
      @view = 0
      @manual = nil
      @solo = nil
      @depth = nil
      @geometry = nil

  -> view(x,y,z,span,yaw,pitch)
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,y,z)
    @camera.pan(0,~0.04*@ui.h)

  -> cue(i)
    @frame = i
    @shot = i / 180
    t = (i%180) / ~179.0
    u = @field.ease(t)
    if @shot == 0
      view(~6.7+~0.23*u,~1.07,~7.62,~6.3-~2.55*u,~0.67-~0.41*u,~0.64-~0.17*u)
    elsif @shot == 1
      view(~15.13,~0.43,~9.38,~2.70-~0.36*u,~0.54-~0.73*u,~0.91+~0.09*u)
    else
      view(~13.78-~2.15*u,~0.70,~9.36,~6.4+~8.25*u,~0.35+~0.55*u,~0.49+~0.18*u)
    @wipe = @shot == 2 ? ~0.0 : ~1.0-@field.ease((t-~0.18) / ~0.64)
    ~0.97

  -> prepare(paused)
    @next = @manual == nil ? @frame >= 86 : @manual
    @panorama = @depth == nil ? @shot == 1 : @depth
    @next_geometry = @geometry == nil ? @frame >= 42 : @geometry
    split = [@wipe,~1.0,~0.5,~0.0][@view]
    isolated = @solo == nil ? @shot == 1 : @solo
    film = @coast.film
    if film != nil
      return true if paused && @isolated == isolated && @fraction == split && film.redisplay
      film.reset_history if paused || @frame%180 == 0
    @isolated = isolated
    @coast.scene.channel_view = isolated ? @coast.scene.light_grid.lamp_channel(@camera.x,@camera.z) : 0
    @fraction = split
    @coast.lamp_boundary = (@ui.w*@fraction).round
    @atlas.auto_layers = @next
    @atlas.range_culling = @next_geometry
    @atlas.indexed = @next_geometry
    false

  -> sample
    @cached = @atlas.using_layers
    @optimized = @atlas.indexed && @atlas.range_culling

  -> legend(x,w,title,color)
    @ui.box(x,24,w,40,@ink)
    @ui.box(x,24,3,40,color)
    @ui.cap(x+16,36,title,color)

  -> draw
    w = @ui.w
    y = @ui.h-105
    if @fraction > 0 && @fraction < 1
      x = @coast.lamp_boundary
      @ui.box(x-1,0,3,y,0x03202c77)
      @ui.box(x,0,1,y,0xfff9eae0)
      @ui.disk(x,y / 2,5,@white)
    legend(24,161,"FIXED FILTER",@gold) if @fraction > ~0.17
    legend(w-202,178,"SOFT SHADOWS",@mint) if @fraction < ~0.83
    if @panorama
      index = @coast.scene.light_grid.lamp_channel(@camera.x,@camera.z)-16
      @game.hud.panorama(index,24,78)
    @ui.box(0,y,w,105,@ink)
    @ui.box(0,y,w*(@frame+1) / Lanterns.frames,3,@mint)
    @ui.cap(26,y+20,@isolated ? "U    /    SOLO LAMP" : "LANTERNS    /    0[@shot+1]",@gold)
    @ui.text(25,y+45,@names[@shot],w < 1200 ? 24 : 31,@white,2)
    # Each square is a real cube face. Teal faces include the current
    # and previous caster footprints or a change to stationary geometry.
    x = w*22 / 100
    @atlas.masks.each_with_index ->(mask,i)
      6.times ->(j)
        id = i*6+j
        color = (mask & (1 << j)) != 0 ? @mint : 0x274456ff
        @ui.box(x+id%@atlas.columns*6,y+21+id / @atlas.columns*6,5,5,color)
    @ui.cap(x+86,y+20,"FACES",@gold)
    @ui.text(x+86,y+48,"[@atlas.faces] / [@atlas.masks.size*6]",21,@white,1)
    x = w*43 / 100
    @ui.cap(x,y+20,"LAMP DRAWS",@gold)
    @ui.text(x,y+41,"[@atlas.calls]",26,@mint,1)
    @ui.text(x,y+73,"[@atlas.indexed_calls] indexed",15,@white)
    x = w*58 / 100
    @ui.cap(x,y+20,"TRIANGLES",@gold)
    @ui.text(x,y+41,@ui.grouped(@atlas.triangles),26,@white,1)
    @ui.text(x,y+73,"G    "+(@next_geometry ? "Optimized" : "Original")+(@next_geometry == @optimized ? "" : " next"),15,@mint,1)
    x = w*74 / 100
    mode = @next ? "Cached base" : "Redraw"
    @ui.text(x,y+15,(@next == @cached ? "Tab     " : "Next    ")+mode,18,@mint,1)
    @ui.text(x,y+43,"V   Filter    U   Solo    P   Depth",16,@white)
    @ui.text(x,y+68,"Space   Pause    H   Hide    0   Auto",15,@white)
