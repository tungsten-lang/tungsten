in Tidelight

# Two laps of one chart. Start each with an empty reserve, the same
# settled harbor geometry and the same orbit. All counts come from the
# actual rendered arrival, including partial repairs on a late jump.
+ Wayfinder
  ro :full, :step_index, :arrival, :ready, :layers, :built, :prepared, :voxels, :rays, :hit

  -> .frames
    540

  -> new(@game)
    @game.act("map6")
    @game.act("edit")
    @game.act("lighting")
    @coast = @game.coast
    @nav = @game.navigator
    @field = @coast.scene.irradiance
    @camera = @game.camera
    @ui = @game.hud.ui
    @coast.graphics.change(9)
    @coast.graphics.change(7)
    @limit = @coast.stream.reserve.limit
    @positions = [[21,39],[61,53],[35,21]]
    @names = ["Western beacon","South channel","North headland"]
    @gold = 0xffc475ff
    @teal = 0x78e5d6ff
    @mist = 0xa7c7d4ff
    @paper = 0xfff6dfff
    @full = true

  -> reset
    @nav.cancel_hint
    @coast.reserve_detail(0)
    @field.reserve_regions(0)
    @camera.reset(40,44,~85.0)
    @coast.update_detail(0)
    @coast.reserve_detail(@limit)
    @field.reserve_regions(3)
    @camera.reset(40,44,~8.3)
    @camera.tilt(~0.59)
    @camera.focus(40,~0.66,44)
    @game.daylight(~0.45)
    @coast.settle
    @coast.film.reset_history if @coast.film != nil
    @coast.scene.invalidate_geometry

  -> toggle
    @full = !@full
    @nav.cancel_hint
    if @full && !@arrival
      @coast.reserve_detail(0)
      @coast.reserve_detail(@limit)
      @field.reserve_regions(0)
      @field.reserve_regions(3)
      @ready = false
      @layers = 0

  -> cue(i)
    @lap = i / 270
    @step_index = i%270 / 90
    @frame = i%90
    if i%270 == 0
      @full = i == 0
      reset()
    if @frame == 0
      @arrival = false
      @counted = false
      @layers = 0
      @ready = false
      @hit = false
      @built = 0
      @prepared = 0
      @voxels = 0
      @rays = 0
      @nav.cancel_hint
      @yaw = @camera.yaw
    @nav.layout(true,false,true)
    p = @positions[@step_index]
    @x = @nav.view.sx(p[0])
    @y = @nav.view.sy(p[1])
    if @frame < 34
      @nav.hover(@x,@y,~1.0 / 30,false) if !@full
    elsif @frame == 34
      @arrival = true
      raise "Missed chart" if !@nav.point(@x,@y,true,true)
    else
      @nav.point(@x,@y,false,false) if @frame == 35
      t = (@frame-34) / ~55.0
      angle = @step_index == 1 ? ~0.95 : -~0.57
      @camera.turn(@yaw+angle*t*t*(3-2*t)-@camera.yaw)
    [~0.45,~0.75,~0.94][@step_index]

  -> sample
    if !@arrival
      @nav.prepare
      a = @nav.hint
      @ready = a != nil && a.ready
      @layers = a == nil ? 0 : a.layers
    elsif !@counted
      @counted = true
      @hit = @field.predicted
      @built = @coast.streamed
      @prepared = @coast.prepared
      @voxels = @field.voxels
      @rays = @field.updated_paths

  -> metric(x,y,label,value)
    @ui.cap(x,y,label,@mist)
    @ui.text(x,y+26,value,29,@paper,1)

  -> draw
    w = @ui.w
    h = @ui.h
    @nav.draw
    @ui.disk(@x,@y,9,0x06212aff)
    @ui.disk(@x,@y,6,@ready ? @teal : @gold)
    @ui.disk(@x,@y,3,0x06212aff)
    @ui.panel(w-327,29,295,92)
    @ui.cap(w-307,44,"WAYFINDER    /    LAP 0[@lap+1] OF 02",@gold)
    @ui.text(w-307,73,@full ? "On demand" : "Chart preview",27,@paper,2)
    y = h-156
    @ui.box(0,y,w,156,0x061a24fb)
    @ui.box(0,y,w,2,0x305562ff)
    @ui.box(0,y,w*(@step_index*90+@frame+1) / 270,3,@gold)
    @ui.cap(34,y+24,"0[@step_index+1]    /    "+(@arrival ? "ARRIVAL" : "DESTINATION"),@gold)
    @ui.text(32,y+52,@names[@step_index],34,@paper,2)
    col = (w-351) / 3
    if @arrival
      metric(336,y+27,"MESH BUILDS",@built.to_s)
      metric(336+col,y+27,"GRID CELLS",@voxels.to_s)
      metric(336+2*col,y+27,"RAYS TRACED",@rays.to_s)
      detail = @hit ? "Prepared grid    /    [@prepared] staged chunks" : "Computed on arrival"
      @ui.text(336,y+104,detail,18,@hit ? @teal : @mist,1)
    else
      state = @full ? "Waiting for the click" : (@ready ? "Ready to jump" : "Preparing the next view")
      @ui.text(336,y+32,state,21,@ready ? @teal : @paper,1)
      step = (w-385) / 24
      24.times ->(j)
        color = j < @layers ? @teal : 0x254755ff
        @ui.box(336+step*j,y+73,step-4,13,color)
      @ui.text(336,y+104,"[@layers] / 24 layers    /    64 rays per probe    /    Two bounces",17,@mist)
    @ui.text(34,y+109,"Tab  Switch    Space  Pause    H  Hide",15,@mist)
