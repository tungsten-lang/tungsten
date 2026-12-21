use grid_view
in Tidelight

# An orbit around the actual surface and probe buffers. Only the inspection
# camera moves through the volume. The renderer still completes the whole
# scene, including shadow maps, streaming and both diffuse bounces.
+ Strata
  ro :view, :grid, :calls, :fast, :frame, :manual

  -> .frames
    540

  -> new(@game)
    @game.act("map6")
    @game.act("edit")
    @game.act("lighting")
    @coast = @game.coast
    @scene = @coast.scene
    @field = @scene.irradiance
    @coast.graphics.change(9)
    @coast.graphics.change(7)
    @grid = GridView.new(@scene)
    @ui = @game.hud.ui
    @manual = false
    @view = 0
    @calls = 0
    @fast = 0
    @span = ~100.0
    @tilt = ~0.63
    @gold = 0xffc475ff
    @teal = 0x79e6d2ff
    @white = 0xfff6dfff
    @muted = 0xa3bebfff

  -> toggle
    @calls = 0
    @fast = 0
    @field.specialize = !@field.specialize
    @field.invalidate

  -> key(k)
    if k == 48
      @manual = false
    elsif k >= 49 && k <= 53
      @manual = true
      @view = k-49
      @grid.select(@view-1,24,@grid.angle) if @view > 0
    elsif k == 291
      key(49+(@view+1)%5)
    elsif @view > 0
      @manual = true
      @grid.adjust(k)

  -> ease(t)
    v = [[~0.0,t].max,~1.0].min
    v*v*(3-2*v)

  -> cue(i)
    @frame = i
    orbit = ~0.31 + i*~0.0023
    camera = @game.camera
    camera.reset(21,39,~8.5+~11.5*ease(i / ~94.0)-~12.0*ease((i-452) / ~86.0))
    camera.turn(orbit-camera.yaw)
    camera.tilt(~0.57)
    camera.focus(21,~0.8,39)
    if !@manual
      @view = i < 85 || i >= 455 ? 0 : (i < 212 ? 1 : (i < 277 ? 2 : (i < 374 ? 3 : 4)))
      layers = 24-(18*ease((i-117) / ~43.0)).round+(18*ease((i-172) / ~37.0)).round
      @grid.select([0,@view-1].max,layers,orbit)
      @span = ~97.0+~14.0*Math.sin((i-85)*~0.0085)
      @tilt = ~0.52+~0.17*ease((i-85) / ~156.0)
    ~0.46+~0.54*ease((i-237) / ~181.0)

  -> sample(controls)
    if @field.voxels > 0
      @calls += @field.calls
      @fast += @field.specialized
    if @view > 0
      top = controls ? 65 : 0
      height = controls ? @ui.h-200 : @ui.h
      span = [@span,~143.0*height / @ui.w].max
      shown = @grid.render(0,top,@ui.w,height,@tilt,span)
      raise "Grid inspection unavailable" if !shown

  -> datum(x,y,label,value)
    @ui.cap(x,y,label,@muted)
    @ui.text(x,y+25,value,25,@white,1)

  -> draw
    w = @ui.w
    h = @ui.h
    y = h-135
    @ui.box(0,0,w,65,0x061820ff)
    3.times ->(j)
      tint = j == 0 ? @gold : @teal
      @ui.line(34,20+j*8,48,26+j*8,2,tint)
      @ui.line(48,26+j*8,62,20+j*8,2,tint)
    @ui.text(80,20,"STRATA",23,@white,1,3)
    @ui.cap(235,25,"GLASS STRAIT    /    WESTERN BEACON",@teal)
    @ui.cap(w-242,25,@manual ? "MANUAL     /     0 AUTO" : "TUREAL     /     GI",@gold)
    @ui.box(0,y,w,135,0x061820ff)
    @ui.box(0,y,w,2,0x335560ff)
    @ui.box(0,y,w*(@frame+1) / Strata.frames,3,@gold)
    @ui.cap(37,y+23,"0[@view+1]   /   05      TWO BOUNCES",@gold)
    name = @view == 0 ? "Final scene" : @grid.title
    @ui.text(35,y+51,name,39,@white,2)
    if @view == 0
      datum(391,y+25,"RAY PATHS",@ui.grouped(@field.path_count))
    else
      @ui.cap(391,y+25,"LAYERS     [@grid.layers] / 24",@muted)
      @grid.scale(@ui,391,y+62,208)
    x = w-375
    if w >= 1220
      datum(664,y+25,"PROBES","48 x 12 x 48")
    datum(x,y+25,"STATIC / TOTAL","[@ui.grouped(@fast)] / [@ui.grouped(@calls)]")
    @ui.text(x+213,y+26,@field.specialize ? "Optimized" : "General",18,@teal,1)
    @ui.text(x+213,y+54,"Tab   Switch",16,@muted)
    @ui.text(37,y+103,"1 - 5   View      0   Auto      , .   Orbit      \[ \]   Layers      Space   Pause      H   Hide controls      Esc   Exit",16,@muted,1)
