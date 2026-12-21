in Tidelight

# A single frame with two lighting filters. The divider is part of
# shading, so weather, movement, camera, geometry and depth coincide.
+ Sunlight
  ro :mode, :divider, :shared, :draws, :mask

  -> .frames
    540

  -> new(@game)
    @game.act("map6")
    @game.act("edit")
    @game.act("lighting")
    @coast = @game.coast
    @scene = @coast.scene
    @camera = @game.camera
    @ui = @game.hud.ui
    @coast.graphics.change(11)
    @coast.graphics.change(7)
    @coast.graphics.change(9)
    @mode = 0
    @mask = false
    @fraction = ~0.5
    @paper = 0xfffaeaff
    @aqua = 0x8be8ddff
    @gold = 0xffc575ff
    @muted = 0xb7d2d9ff
    @names = ["West light","Pine ridge","South channel"]

  -> toggle
    @mode = (@mode+1)%3
    split()

  -> key(k)
    if k == 86
      @mask = !@mask
      @scene.channel_view = @mask ? 8 : 0
    if k >= 48 && k <= 50
      @mode = k-48
      split()

  -> split
    @divider = (@ui.w*@fraction).round
    @divider = 0 if @mode == 1
    @divider = @ui.w if @mode == 2
    @scene.sun_boundary = @divider

  -> cue(frame)
    @frame = frame
    @shot = frame / 180
    phase = (frame%180) / ~179.0
    u = phase*phase*(3-2*phase)
    @fraction = ~0.50+~0.345*Math.cos(phase*~3.14159265359)
    split()
    if @shot == 0
      view(~21.65,~0.83,~38.95,~5.75-~0.8*u,~0.5-~0.4*u,~0.51+~0.26*u)
    elsif @shot == 1
      view(~42.55,~0.67,~41.3,~3.65+~1.45*u,~0.25+~0.76*u,~0.89-~0.34*u)
    else
      view(~61.3,~0.88,~53.0,~5.4+~3.6*u,~0.87-~0.51*u,~0.72-~0.32*u)
    level = [~0.29,~0.12,~0.48][@shot]
    @game.daylight(level)
    @coast.settle
    level

  -> view(x,y,z,span,yaw,pitch)
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,y,z)
    @camera.pan(0,@ui.h*~0.04)

  -> sample
    @shared = @scene.shared_corners
    @draws = @scene.solid_calls

  -> legend(x,w,caption,color)
    @ui.box(x,25,w,37,0x041c29ec)
    @ui.box(x,25,3,37,color)
    @ui.cap(x+16,35,caption,color)

  -> draw
    w = @ui.w
    y = @ui.h-113
    if @mode == 0
      @ui.box(@divider-1,0,3,y,0x03202c77)
      @ui.box(@divider,0,1,y,0xfff9eae0)
      @ui.disk(@divider,y / 2,5,@paper)
    legend(25,159,"FIXED FILTER",@gold) if @mode != 1
    legend(w-226,201,"CONTACT HARDENING",@aqua) if @mode != 2
    @ui.box(0,y,w,113,0x041c29f9)
    @ui.box(0,y,w*(@frame+1) / Sunlight.frames,3,@aqua)
    @ui.cap(32,y+22,"SUNLIGHT   /   0[@shot+1]",@gold)
    @ui.text(30,y+46,@names[@shot],35,@paper,2)
    x = w*32 / 100
    @ui.cap(x,y+22,"SHARED SUN VERTICES",@muted)
    @ui.text(x,y+47,@ui.grouped(@shared),30,@paper,1)
    @ui.text(x+148,y+56,"[@draws] draws",17,@aqua,1)
    x = w-375
    @ui.text(x,y+27,"Tab   Compare        V   Shadow view",18,@paper,1)
    @ui.text(x,y+58,"Space   Pause          H   Hide controls",17,@muted)
