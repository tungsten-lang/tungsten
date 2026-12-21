in Tidelight

# A single continuous crossing. The game owns movement, discoveries,
# lighting changes on the islands, the surf and the rescue conditions.
+ Tides
  ro :game, :voyage, :wide, :hits, :restored

  -> .frames
    900

  -> .editor(app)
    app.act("map9")
    app.act("edit")
    app.act("calendar")
    app.camera.reset(11,8,~18.5)
    app.camera.turn(~0.18)
    app.camera.pan(30,-80)
    app.coast.settle

  -> new(@game,assets)
    @game.play_chart(assets+"/levels/saltglass.isle")
    @voyage = @game.session.voyage
    @camera = @game.camera
    @coast = @game.coast
    @ui = @game.hud.ui
    [7,8,9,11,12].each ->(row) @coast.graphics.change(row)
    @orders = [-2,239,-2,241,-1,236,234,211,-1,241,-1,172,149,103,-1,80,241,-1,246,248,225,-1,241]
    @times = [20,50,85,110,150,195,230,255,290,322,379,410,440,468,502,528,558,615,657,698,728,767,799]
    @titles = ["Survey the strait","The western light","Escort the first crew","Bridge the shoal","The prism garden","The eastern light","The last crossing"]
    @order = 0
    @hits = 0
    @restored = 0
    @wide = false
    @blend = ~0.0
    @x = ~11.0
    @z = ~10.0
    @sun = ~0.45
    @white = 0xfff7e4ff
    @gold = 0xffca73ff
    @aqua = 0x7ce8d7ff
    @muted = 0xb0c9ceff

  -> toggle
    @wide = !@wide

  -> ease(value)
    t = [[value,~0.0].max,~1.0].min
    t*t*(3-2*t)

  -> cue(i)
    @frame = i
    if @order < @orders.size && i == @times[@order]
      @game.order(@orders[@order])
      @order += 1
      raise "Saltglass order [@order] at [i]" if @voyage.log.size != @order
      @hits += @coast.tides.hits
      @restored += @coast.tides.restored
    # Widen the view before the tide changes to reveal both shores.
    water = ~0.0
    [150,379,615].each ->(dawn)
      water += ease((i-dawn+45) / ~40.0)-ease((i-dawn-24) / ~46.0)
    home = ease((i-823) / ~45.0)
    party = @coast.courier
    if i > 0
      @x += (party.x-@x)*~0.24
      @z += (party.z-@z)*~0.24
    @blend += ((@wide ? ~1.0 : ~0.0)-@blend)*~0.18
    x = @x+(~11.0-@x)*@blend
    z = @z+(~8.0-@z)*@blend
    span = ~5.95+~6.3*(1-ease(i / ~72.0))+~5.3*water-~1.5*home
    yaw = ~0.62+~0.46*Math.sin(i*~0.008)-~0.24*home
    pitch = ~0.66+~0.25*water-~0.22*home
    @camera.reset(x,z,span+(~19.0-span)*@blend)
    @camera.turn(yaw*(1-@blend)-@camera.yaw)
    @camera.tilt(pitch+(~1.22-pitch)*@blend)
    @camera.focus(x,~0.62,z)
    @camera.pan(0,~0.025*@ui.h)
    @sun += (~0.17+~0.78*(8-@voyage.ap) / 8-@sun)*~0.082
    @sun

  -> sample
    @done = @voyage.status == "won" && !@game.moving?()

  -> draw
    w = @ui.w
    y = @ui.h-101
    @ui.box(25,24,204,42,0x041c29ed)
    @ui.box(25,24,3,42,@gold)
    @ui.cap(42,37,"SALTGLASS    /    10",@gold)
    if @hits > 0
      @ui.box(w-353,24,328,42,0x041c29ed)
      @ui.cap(w-339,37,"TERRAIN    /    [@restored] TRIANGLES REUSED",@aqua)
    @ui.box(0,y,w,101,0x041c29f6)
    @ui.box(0,y,(@frame+1)*w / Tides.frames,3,@aqua)
    @ui.cap(29,y+19,"LIGHTS   [@voyage.lit] / 2     SAFE   [@voyage.rescued] / 2",@gold)
    title = @done ? "All hands ashore" : @titles[@voyage.day-1]
    @ui.text(28,y+42,title,w < 1200 ? 26 : 33,@white,2)
    x = w*36 / 100
    tide = @voyage.high? ? "HIGH WATER" : "LOW WATER"
    @ui.cap(x,y+19,"DAY   [@voyage.day] / 7      [tide]",@white)
    7.times ->(j)
      current = j+1 == @voyage.day
      high = @voyage.level.high_on?(j+1)
      rise = high ? 26 : 12
      tone = high ? 0x70d8ffff : @gold
      @ui.box(x+41*j,y+71-rise,36,rise,tone)
      @ui.box(x+41*j,y+77,36,4,@white) if current
    @ui.text(w-262,y+25,@wide ? "Tab    Follow the crew" : "Tab    Show the chart",17,@white,1)
    @ui.text(w-262,y+56,"Space   Pause       H   Hide",16,@muted)
