in Tidelight

# A private flight over the two outer islands. Both laps start from an
# empty overview. Each draw uses the game's regular two-build budget.
+ Landfall
  ro :full, :ready, :built, :reused, :stream, :restored, :rays, :binds, :calls

  -> .frames
    540

  -> new(@game)
    @ui = @game.hud.ui
    @game.act("map6")
    @game.act("edit")
    @game.act("lighting")
    @coast = @game.coast
    @stream = @coast.stream
    @field = @coast.scene.irradiance
    @regions = @field.history.limit
    @limit = @stream.reserve.limit
    @full = true
    @gold = 0xffc475ff
    @teal = 0x7ce6d9ff
    @white = 0xfff6dfff

  -> policy(full)
    @full = full
    @coast.reserve_detail(full ? 0 : @limit)
    @field.reserve_regions(full ? 0 : @regions)
    @field.grouped = !full

  -> toggle
    policy(!@full)

  -> cue(i)
    @leg = i / 90
    @frame = i%90
    camera = @game.camera
    if i%270 == 0
      policy(true)
      camera.reset(40,36,~90.0)
      @coast.update_detail(0)
      policy(i == 0)
    if @frame == 0
      @built = 0
      @reused = 0
      @ready = 0
      @counts = []
      @draws = 0
      @coast.scene.invalidate_geometry if i%270 == 0
      @coast.film.reset_history if @coast.film != nil
    east = @leg%3 == 1
    # Begin each return on the final pose of the first approach.
    t = @frame / ~89.0
    t = t*t*(3-2*t)
    u = @leg%3 == 0 ? 1-t : t
    x = east ? ~70.0 : ~21.0
    z = east ? ~19.0 : ~39.0
    camera.reset(x,z,~11.8-~6.0*u)
    camera.turn((east ? ~1.19-~0.49*u : ~0.25+~0.64*u)-camera.yaw)
    camera.tilt(~0.61-~0.18*u)
    camera.focus(x,~0.93,z)
    ~0.81

  -> sample
    if @draws == 0
      @binds = @field.material_binds
      @calls = @field.calls
      @restored = @field.restored
      @repaired = @restored && @field.voxels > 0
      @rays = @field.using_paths ? @field.updated_paths : nil
    @built += @coast.streamed
    @reused += @stream.restored.size
    @counts.push(@stream.pending.size) if @counts.size < 40
    @draws += 1
    @ready = @draws if @ready == 0 && @stream.pending.size == 0

  -> draw
    w = @ui.w
    y = @ui.h-151
    @game.navigator.layout(true,true,true)
    @game.navigator.draw if @ui.h >= 540
    @ui.box(0,y,w,151,0x071b24f7)
    @ui.box(0,y,w*(@frame+1) / 90,3,@gold)
    @ui.cap(37,y+27,"GLASS STRAIT    /    0[@leg+1]   OF   06",@gold)
    name = ["Western beacon","East channel","Return west"][@leg%3]
    @ui.text(35,y+52,name,38,@white,2)
    @ui.text(37,y+106,@full ? "Release on departure" : "Keep terrain and light paths",18,@teal,1)
    columns = w >= 1330 ? 6 : (w >= 1170 ? 5 : 4)
    column = [(w-359) / columns,130].max
    ["BUILT","REUSED","FIRST READY"].each_with_index ->(label,i)
      x = 365+i*column
      @ui.cap(x,y+32,label,@teal)
      value = [@built.to_s,@reused.to_s,@ready == 0 ? "..." : @ready.to_s][i]
      @ui.text(x,y+56,value,38,@white,1)
      @ui.text(x,y+106,i == 2 ? "frame" : "chunks",16,0xb2d2d4ff)
    if w >= 1030
      x = 365+3*column
      @ui.cap(x,y+32,"RAYS TRACED",@teal)
      @ui.text(x,y+56,@rays == nil ? "Off" : @rays.to_s,36,@white,1)
      @ui.text(x,y+106,@repaired ? "Grid patched" : (@restored ? "Grid restored" : "On arrival"),16,@restored ? @gold : 0xb2d2d4ff)
    if columns == 6
      x = 365+4*column
      @ui.cap(x,y+32,"MATERIAL BINDS",@teal)
      @ui.text(x,y+56,@binds.to_s,36,@white,1)
      @ui.text(x,y+106,"[@calls] draws",16,0xb2d2d4ff)
    if w >= 1170
      x = 365+(columns-1)*column
      @ui.cap(x,y+32,"QUEUE",@teal)
      step = (w-x-36) / ~40.0
      @ui.box(x,y+99,w-x-36,1,0x517981ff)
      @counts.each_with_index ->(n,k)
        height = [1+n,47].min
        @ui.box(x+(step*k).round,y+99-height,[(step.round-1),1].max,height,n > 0 ? 0xf19fceff : @teal)
      @ui.text(x,y+106,"First 40 frames",16,0xb2d2d4ff)
