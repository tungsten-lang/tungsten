in Tidelight

# Paint using the real editor, then orbit through the new field.
# Changing the instance setting affects subsequent draws only.
+ Windward
  ro :game, :commits, :cached, :hits, :writes, :touched

  -> .frames
    720

  -> new(@game,assets)
    @game.play_chart(assets+"/levels/windward.isle")
    @game.act("edit")
    @editor = @game.session.editor
    @scene = @game.coast.scene
    @plants = @game.scenery.foliage
    @camera = @game.camera
    @ui = @game.hud.ui
    [7,8,9,11].each ->(row) @game.coast.graphics.change(row)
    @cached = true
    @commits = 0
    @touched = 0
    @old = @scene.instance_stats
    @ink = 0x062431ee
    @gold = 0xffcc77ff
    @mint = 0x85ecdbff
    @white = 0xfff7e9ff
    @strokes = [
      ["Oval",0,7,6,10,8,"Poppies on the terrace"],
      ["Line",1,8,8,12,7,"Lupines by the mill"],
      ["Box",2,11,9,13,10,"Sea oats above the harbor"]]

  # Recreate the finished meadow without playing through the editor tour.
  -> plant_all
    @strokes.each ->(g)
      stroke(g,0)
      stroke(g,64)
      stroke(g,65)

  -> toggle
    @cached = !@cached
    @scene.reserve_instances(@cached ? 8192 : 0)
    @old = @scene.instance_stats

  -> ease(t)
    v = [[t,~0.0].max,~1.0].min
    v*v*(3-2*v)

  -> stroke(g,phase)
    grid = @editor.level.grid
    if phase == 0
      @title = g[6]
      while @editor.shape != g[0]
        @editor.cycle_shape
      @editor.planting(g[1],10)
      raise "Missing anchor" if !@editor.begin_shape(grid.index(g[2],g[3]))
    if phase < 65
      f = ease((phase-9) / ~44.0)
      @hover = grid.index(g[2]+((g[4]-g[2])*f).round,g[3]+((g[5]-g[3])*f).round)
      @touched = @editor.preview(@hover).size
    elsif phase == 65
      cells = @game.shape(grid.index(g[4],g[5]))
      raise "Stroke mismatch" if cells.size != @touched || cells.size == 0
      @commits += 1
      @game.sound.click if @game.sound != nil

  -> cue(i)
    @frame = i
    @hover = -1
    if i < 300
      stroke(@strokes[i / 100],i%100)
    elsif i < 535
      @title = "Wind through the flowers"
    else
      @title = "Lanterns at dusk"
    @game.act("lighting") if i == 531 || i == 574
    intro = ease(i / ~104.0)
    close = ease((i-263) / ~127.0)
    drift = ease((i-358) / ~185.0)
    out = ease((i-490) / ~174.0)
    x = ~10.0-~1.1*close+~1.3*drift+~1.04*out
    z = ~8.0+~0.24*intro-~0.39*close+~0.38*drift+~1.44*out
    y = ~0.63+~0.36*close-~0.33*out
    span = ~16.2-~6.9*intro-~7.27*close+~10.8*out
    yaw = ~0.9-~0.53*intro-~0.46*close+~0.56*drift+~0.38*out
    pitch = ~0.88-~0.085*intro-~0.41*close+~0.22*out
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,y,z)
    @camera.pan(0,~0.04*@ui.h)
    ~0.17+~0.28*ease(i / ~420.0)+~0.47*ease((i-423) / ~227.0)

  -> sample
    now = @scene.instance_stats
    @hits = now[2]-@old[2]
    @writes = now[3]-@old[3]
    @old = now

  -> draw
    w = @ui.w
    y = @ui.h-98
    if @hover >= 0
      @game.hud.footprint(@editor,@hover)
      @ui.diamond(@game.hud.sx(@hover),@game.hud.sy(@hover),11,@white)
    @ui.box(24,24,241,42,@ink)
    @ui.box(24,24,3,42,@gold)
    @ui.cap(40,37,"WINDWARD    /    TUREAL",@gold)
    @ui.box(w-338,24,314,42,@ink)
    @ui.cap(w-320,37,@cached ? "TAB    /    REUSE TRANSFORMS" : "TAB    /    FRESH BUFFERS",@mint)
    @ui.box(0,y,w,98,0x041c29f7)
    @ui.box(0,y,w*(@frame+1) / Windward.frames,3,@mint)
    prompt = @hover >= 0 ? "[@editor.shape]   /   Preview   [@touched] tiles" : "Foliage    /    [@commits] of 3 strokes"
    @ui.cap(28,y+17,prompt.upcase,@gold)
    @ui.text(27,y+43,@title,w < 1220 ? 24 : 32,@white,2)
    x = w*40 / 100
    @ui.cap(x,y+17,"PLANTS",@gold)
    @ui.text(x,y+44,@ui.grouped(@plants.plants),25,@white,1)
    x = w*54 / 100
    @ui.cap(x,y+17,"TRANSFORM LISTS",@gold)
    info = @cached ? "[@hits] reused     [@writes] sent" : "Upload per draw"
    @ui.text(x,y+46,info,20,@mint,1)
    @ui.text(w-189,y+21,"Space    Pause",17,@white,1)
    @ui.text(w-189,y+51,"H            Hide",17,@white,1)
