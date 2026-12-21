in Tidelight

# Repeat a crossing with the same camera rail, then follow the lanterns
# into the harbor. Keep the counts of the last grid move on screen.
+ Crossing
  ro :full, :field

  -> .frames
    540

  -> new(@game)
    @ui = @game.hud.ui
    @game.act("map6")
    @game.act("edit")
    @field = @game.coast.scene.irradiance
    @full = true
    @last = nil
    @enabled = false
    @gold = 0xffc578ff
    @teal = 0x79e4ceff
    @white = 0xfff6dfff

  -> policy(full)
    @full = full
    @field.scrolling = !full
    @field.cell_culling = !full

  -> toggle
    policy(!@full)

  -> cue(i)
    @part = i / 180
    @t = (i%180) / ~179.0
    u = @t*@t*(3-2*@t)
    if i%180 == 0
      policy(i == 0)
      @last = nil
      @field.invalidate
      if i == 360
        2.times -> @game.act("lighting")
        @game.coast.graphics.change(9)
        @game.coast.graphics.change(7)
        @game.coast.graphics.change(8)
    camera = @game.camera
    if @part < 2
      camera.reset(~30.7+~12.1*u,~20.0,~9.5-~2.1*Math.sin(@t*~3.14159))
      camera.tilt(~0.51+~0.14*u)
      camera.turn(~0.22+~0.54*u-camera.yaw)
    else
      camera.reset(~33.5+~6.5*u,~43.7,~11.0-~5.7*u)
      camera.tilt(~0.62-~0.18*u)
      camera.turn(~1.03-~0.69*u-camera.yaw)
    @game.coast.settle
    @part < 2 ? ~0.45 : ~0.58+~0.42*u

  -> sample
    @enabled = @game.coast.graphics.enhanced && @field.strength > 0 && @field.using_paths
    if !@enabled
      @last = nil
      return
    return if @field.voxels == 0 || @last == @field.origin
    @last = @field.origin
    @move = @field.last_scroll
    @paths = @field.updated_paths
    @voxels = @field.voxels
    @total = @field.path_count()
    @triangles = @field.triangles
    @calls = @field.calls

  -> meter(x,y,label,n,total,width)
    @ui.cap(x,y,label,@teal)
    @ui.text(x,y+24,@ui.grouped(n),31,@white,1)
    @ui.box(x,y+70,width,5,0x2c615fff)
    @ui.box(x,y+70,(width*n / total.to_f).round,5,@gold)
    @ui.text(x,y+84,"of [@ui.grouped(total)]",16,0xb2d2d4ff)

  -> draw
    w = @ui.w
    y = @ui.h-163
    @ui.box(0,y,w,163,0x071b24f7)
    @ui.box(0,y,(w*@t).round,3,@gold)
    @ui.cap(39,y+31,"GLASS STRAIT    /    0[@part+1]   OF   03",@gold)
    label = @part == 2 ? "Harbor lights" : (@move == nil ? "Full rebuild" : "Moving grid")
    @ui.text(37,y+55,label,40,@white,2)
    if !@enabled || @last == nil
      @ui.text(39,y+111,"Indirect lighting off",17,@teal)
      return
    @ui.text(39,y+111,"[@ui.grouped(@triangles)] triangles    /    [@calls] calls",16,@teal,1)
    # One map coordinate is one horizontal voxel. Gold is new terrain.
    x = w-161
    @ui.box(x-1,y+33,98,98,@white)
    @ui.box(x,y+34,96,96,0x276a70ff)
    strips = @move == nil ? [[0,0,96,96]] : @move.strips
    strips.each ->(r)
      @ui.box(x+r[0],y+34+r[1],r[2]-r[0],r[3]-r[1],@gold)
    5.times ->(i)
      offset = 16+16*i
      @ui.line(x+offset,y+34,x+offset,y+130,1,0x0922316e)
      @ui.line(x,y+34+offset,x+96,y+34+offset,1,0x0922316e)
    width = (w-565) / 2
    meter(363,y+32,"VOXELS REDRAWN",@voxels,221184,width-42)
    meter(363+width,y+32,"PATHS TRACED",@paths,@total,width-42)
    if @game.profiler == nil && w >= 1160 && @ui.h >= 720
      @ui.path_panel(@field,32,30)
