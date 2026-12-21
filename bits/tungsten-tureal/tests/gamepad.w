use ../game/app
use ../game/regatta
GC.enable

# Drive the real frame loop, including the menu hit tests. No command
# outside the gamepad path is used to place a pin, order, or change maps.
+ PadRun
  ro :frames, :app

  -> new
    @app = Tidelight:App.new("assets","build/pad-"+Random.uuid.to_s,true)
    @pad = @app.helm.pad
    @frames = 0
    send_frame()
    press("rs")

  -> send_frame(bits = 0,shot = "",x = 0,y = 0)
    data = bits < 0 ? [] : [0,bits,x,y,0,0]
    @app.frame(shot == "" ? "" : "build/pad-[shot].png","",data)
    @frames += 1
    raise "Render fallback" if @app.coast.film_error != ""

  -> press(key,shot = "")
    send_frame(@pad.mask(key))
    send_frame(0,shot)

  -> aim(i)
    width = @app.session.level.grid.width
    tries = 0
    while @app.helm.cell != i
      a = @app.helm.cell
      raise "Lost focus [a] -> [i] [@app.helm.screen]" if a < 0 || tries > 256
      key = a%width == i%width ? (i < a ? "up" : "down") : (i%width < a%width ? "left" : "right")
      press(key)
      raise "Stuck on [a] -> [i]" if @app.helm.cell == a
      tries += 1

  -> sail
    names = ["haven","sound","reach","drift","split","last","strait","market","bell","saltglass","breakers","sunbreak","stillwater","crown"]
    session = @app.session
    total = 0
    names.each_with_index ->(name,index)
      raise "Map [index]" if session.index != index || @app.helm.screen != "board"
      orders = File.read("tests/[name].route").strip.split(" ").map ->(n) n.to_i
      orders.each_with_index ->(i,j)
        if i < 0
          press(i == -1 ? "y" : "x")
        else
          aim(i)
          press("a")
        raise "Order [name] [j] [i]" if session.voyage.log.size != j+1 || session.voyage.log.last != i
        @app.animate(~3.0)
      total += orders.size
      raise "Victory [name]" if session.voyage.status != "won" || session.records[index].log != orders
      << "PASS [name] [orders.size] orders via controller, day [session.voyage.day]"
      press("a") if index+1 < names.size
    send_frame(0,"victory")
    raise "Incomplete" if names.size != session.names.size
    << "PASS [total] orders over [@frames] sampled frames"
    @app.act("watch0")
    send_frame()
    replay = session.replay
    press("x")
    press("right")
    raise "Replay step" if replay.running || replay.cursor != 1
    press("rb")
    raise "Replay finish" if replay.cursor != replay.length || session.voyage.status != "won"
    press("left")
    raise "Rewind" if replay.cursor != replay.length-1
    press("lb")
    raise "Start" if replay.cursor != 0
    press("b")
    raise "Replay exit" if session.mode != "play" || session.index != names.size-1 || session.voyage.status != "won"
    << "PASS replay pause, seek, step and restore"

  -> panels
    press("menu")
    press("up")
    press("a")
    raise "Graphics" if @app.graphics_panel == nil
    reflected = @app.coast.graphics.reflections
    press("down")
    press("right")
    raise "Adjust graphics" if @app.graphics_panel.row != 1 || @app.coast.graphics.reflections == reflected
    press("left")
    press("b")
    press("up")
    press("left")
    press("a")
    raise "Audio" if @app.audio_panel == nil
    volume = @app.settings.levels[1]
    press("down")
    press("left")
    press("x")
    raise "Audio settings" if !@app.settings.muted || @app.settings.levels[1] != volume-5
    press("b")
    press("up")
    press("up")
    press("a")
    raise "Save" if @app.menu || @app.session.notice != "Expedition saved"
    press("y")
    raise "Day" if @app.session.voyage.day != 2
    press("menu")
    press("up")
    press("up")
    press("right")
    press("a")
    raise "Restore" if @app.menu || @app.session.voyage.day != 1
    << "PASS directional menu focus, graphics, audio, save and restore"

  -> quick
    s = @app.session
    origin = s.voyage.pos
    raise "Start" if @app.helm.cell != origin
    press("left","aim")
    raise "D-pad" if @app.helm.cell != origin-1
    press("a")
    raise "Order" if s.voyage.pos != origin-1
    @app.animate(~2.0)
    press("view")
    press("left")
    press("a","course")
    raise "Planner" if @app.hud.planner.next_order != origin-2
    press("x")
    @app.animate(~2.0)
    raise "Leg" if s.voyage.pos != origin-2
    press("b")
    press("menu","controls")
    raise "Menu" if !@app.menu
    press("b")
    press("ls","atlas")
    raise "Atlas" if !@app.browsing
    press("right")
    press("a")
    raise "Chapter" if @app.hud.atlas.chapter != 1
    press("b")
    raise "Back" if @app.browsing || s.voyage.log.size != 2
    press("rb")
    press("up")
    raise "Camera-relative" if @app.helm.cell != origin-3
    press("lb")
    press("x")
    press("y")
    raise "Day" if s.voyage.day != 2 || s.voyage.log != [origin-1,origin-2,-2,-1]
    << "PASS tile navigation, planner, atlas, menu, rotation, survey and end day"

  -> edit
    # Start on the same clean Windward chart as --regatta-editor.
    Tidelight:Regatta.editor(@app,"assets")
    send_frame()
    s = @app.session
    e = s.editor
    before = e.level.encode
    press("ls")
    press("right","tools")
    press("a")
    raise "Objects tab" if e.tool != "place" || !@app.helm.tools
    press("b")
    raise "Resume editing" if @app.menu || @app.helm.tools || @app.helm.cell < 0
    @app.act("Row")
    aim(156)
    drag = @pad.mask("a")
    send_frame(drag)
    4.times ->(i)
      send_frame(drag+@pad.mask("right"))
      send_frame(drag)
    raise "Anchor" if e.anchor != 156 || @app.helm.cell != 160
    send_frame(drag,"layout")
    send_frame(-1)
    raise "Disconnect committed" if e.anchor >= 0 || e.past.size > 0 || before != e.level.encode
    send_frame(drag)
    raise "Reconnect held" if @pad.active
    send_frame()
    press("rs")
    aim(156)
    send_frame(drag)
    4.times ->(i)
      send_frame(drag+@pad.mask("right"))
      send_frame(drag)
    send_frame()
    raise "Placement" if e.level.props.size != 33 || e.past.size != 1
    after = e.level.encode
    press("x")
    raise "Undo" if e.level.encode != before
    press("y")
    raise "Redo" if e.level.encode != after
    @app.act("terrain")
    e.brush = "+"
    aim(156)
    send_frame(drag)
    raise "No live terrain" if e.level.encode == after
    send_frame(drag+@pad.mask("b"))
    send_frame()
    raise "Cancel" if e.level.encode != after || e.past.size != 1 || @app.menu
    press("view")
    raise "Playtest" if s.mode != "test"
    press("b")
    raise "Return" if s.mode != "edit" || s.level.encode != after
    << "PASS toolbox, layout drag, disconnect, undo, redo, live stroke cancel and playtest"

raise "Window" if !ccall("w_tu_open","Gamepad",1280,800,true)
begin
  driver = PadRun.new
  if argv().include?("--campaign")
    driver.sail
  elsif argv().include?("--panels")
    driver.panels
  elsif argv().include?("--editor")
    driver.edit
  else
    driver.quick
  driver.app.coast.scene.close
ensure
  ccall("w_tu_close")
