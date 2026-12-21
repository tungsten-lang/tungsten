use interface
use helm
use scenery
use shader_review
use soundscape
use audio_panel
use graphics_panel
use profiler
use navigator
use ../lib/material_cook
in Tidelight

+ App
  rw :local_orders, :local_scenery
  ro :session, :inspector, :scenery, :camera, :browsing, :coast, :review, :tracking
  ro :sound, :settings, :audio_panel
  ro :profiler, :navigator, :graphics_panel, :hud
  ro :helm, :menu

  -> new(assets, storage, hidden)
    @local_orders = true
    @local_scenery = true
    @assets = assets
    @scene = Tureal:Scene.new(ccall("w_tu_width"),ccall("w_tu_height"),assets + "/shaders")
    @camera = @scene.camera
    @session = Session.new(assets,storage)
    @cooked = storage + "/cooked/"
    @photo_dir = storage + "/photos/"
    @photo = false
    @coast = Coast.new(@scene,assets,storage)
    @graphics_panel = nil
    @scenery = Scenery.new(@scene,@session.library)
    @hud = Interface.new(@session,@coast,@scenery)
    @review = nil
    @ui = @hud.ui
    @helm = Helm.new(@session,@hud,@camera)
    @profiler = nil
    @navigator = Navigator.new(@ui,@coast)
    @inspector = nil
    @menu = false
    @browsing = false
    @preview_high = false
    @preview_light = 0
    @delay = ~0.0
    @settings = AudioSettings.new(storage)
    @audio_panel = nil
    @sound = nil
    @quit = false
    @tour_requested = false
    @drag = false
    @last_x = 0
    @last_y = 0
    @last_cell = -1
    @time = ~0.0
    @heading = ~0.72
    @motion = []
    @step = ~0.0
    @hidden = hidden
    @swap_clock = Tureal:SwapClock.new
    @animation_clock = Tureal:AnimationClock.new
    connect_audio() if !hidden
    reload_shader() if Env.get("TUREAL_SHADER") != nil
    refocus()
    rebuild()

  -> reload_shader
    folder = Env.get("TUREAL_SHADER") || @assets + "/shaders"
    if File.file?(folder)
      @scene.fragment(1,folder)
    else
      @scene.shader(1,folder + "/world.vs",folder + "/land.fs")

  -> refocus
    @tracking = false
    @coast.focus(@session.level.grid,@session.mode == "edit" ? 278 : 0)

  -> follow
    return if @session.mode == "edit"
    if @tracking
      refocus()
      return
    @tracking = true
    yaw = @camera.yaw
    @camera.reset(0,0,~2.85)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(~0.415)
    animate(~0.0)
    track(~1.0)

  -> track(amount)
    a = @coast.courier
    b = @coast.companion
    b = a if b == nil || !b.visible
    @camera.focus((a.x+b.x)*~0.5,a.y+~0.47,(a.z+b.z)*~0.5,amount)

  -> rebuild(cells = nil)
    editing = @session.mode == "edit"
    if editing && @hud.calendar
      @hud.tide_day = [@hud.tide_day,@session.level.days].min
      @preview_high = @session.level.high_on?(@hud.tide_day)
    @coast.build(@session.level.grid,@session.voyage,editing,@preview_high,@preview_light,@session.level,cells)
    @hud.sync(@coast.edit_cells)
    @navigator.sync(@session,editing ? @preview_high : @session.voyage.high?,@coast.edit_cells)
    @sound.ambience.sync(@session,@coast) if @sound != nil
    e = @session.editor
    preview = editing && e.placing?() ? e.object : nil
    previous = @scenery.surfaces.programs.keys
    @scenery.sync(@coast,@session.level,@session.voyage,editing,preview,@local_scenery ? @coast.edit_cells : nil)
    @scenery.animate(@time)
    @scenery.surfaces.programs.keys.each ->(key)
      if !previous.include?(key) && !@scenery.surfaces.enabled?(key)
        @session.notify("Shader off. Review in Menu.")
    @session.notify("Missing model. Pink placeholder.") if @scenery.missing > 0
    @session.notify("Material unavailable. Using defaults.") if @scenery.surfaces.missing > 0
    @last_cell = -1

  -> connect_audio
    @sound = Soundscape.new(@settings) if @sound == nil && Tureal:Audio.connect

  -> record_audio(path)
    raise "Recording requires fixed-step capture" if !@hidden || @sound != nil
    @sound = Soundscape.new(@settings,path)
    @sound.ambience.sync(@session,@coast)

  -> finish_audio
    @sound.close if @sound != nil
    @sound = nil

  -> mix_audio(background)
    @sound.tick(@session,@camera,@scene.night,background) if @sound != nil

  -> order(i)
    return if @motion.size > 0
    v = @session.voyage
    start = v.pos
    if @session.order(i)
      if v.trail.size > 0
        @motion = [start] + v.trail
        @start_yaw = @heading
        @step = ~0.0
      @sound.command(v,i) if @sound != nil
      rebuild(@local_orders ? v.changes : nil)
    elsif v.trade?(i)
      @session.notify("A prism costs 1 wood and 1 action.")
    elsif v.bridge?(i)
      @session.notify("Building requires 1 wood and 2 actions.")
    elsif i == -2
      @session.notify("Survey requires 2 actions.")
    else
      @session.notify("Choose a white dot within reach.")

  -> moving?
    @motion.size > 0

  -> select_cell(i)
    if @hud.planner.active
      @hud.planner.pin(i)
    elsif i != @session.voyage.pos
      order(i)

  -> heading(grid,a,b)
    Math.atan2(b % grid.width - a % grid.width,b / grid.width - a / grid.width)

  -> anchor(grid,i)
    case grid.tiles[i]
      when "H"
        [~0.23,~0.345]
      when "B"
        [~0.372,~0.372]
      when "R","P"
        [~0.0,~0.285]
      else
        [~0.0,~0.0]

  -> animate(dt)
    return if @session.mode == "edit"
    v = @session.voyage
    g = v.level.grid
    a = v.pos
    b = a
    t = ~0.0
    pace = ~0.0
    following = v.escort
    if @motion.size > 0
      prior = @step
      @step += dt * (@tracking ? ~2.65 : ~6.0)
      @sound.journey(v,prior,@step,@tracking) if @sound != nil
      k = @step.floor
      if k + 1 < @motion.size
        a = @motion[k]
        b = @motion[k+1]
        t = @step - k
        following = v.convoy[k]
        # Turn along the short arc into the next segment of the route.
        target = heading(g,a,b)
        from = k == 0 ? @start_yaw : heading(g,@motion[k-1],a)
        turn = [t*~2.5,~1.0].min
        @heading = from + Math.atan2(Math.sin(target-from),Math.cos(target-from))*turn*turn*(3-2*turn)
        pace = [~1.0,@step*4,(@motion.size-1-@step)*4].min
      else
        @heading = heading(g,@motion[@motion.size-2],@motion.last)
        @motion = []
    start = anchor(g,a)
    finish = anchor(g,b)
    x = (a % g.width + start[0]) * (1 - t) + (b % g.width + finish[0]) * t
    z = (a / g.width + start[1]) * (1 - t) + (b / g.width + finish[1]) * t
    low = @coast.altitude(g,a)
    high = @coast.altitude(g,b)
    # Clear the vertical edge before crossing uphill, descend after it downhill.
    u = [[high > low ? t*~2.5 : (t-~0.60)*~2.5,~0.0].max,~1.0].min
    y = low + (high-low)*u*u*(3-2*u)
    offset = following ? ~0.187 : ~0.0
    @coast.courier.place(x+offset,y,z-offset)
    @coast.courier.yaw = @heading
    @coast.keeper.move(@time,t,pace)
    @coast.companion.visible = following if @coast.companion != nil
    if following
      sailor = @coast.companion
      sailor.place(x-offset,y,z+offset)
      sailor.yaw = @heading
      @coast.sailor.move(@time+~0.8,t+~0.42,pace)
    track(1-Math.exp(-dt*~14.0)) if @tracking

  -> key(k)
    !@hidden && ccall("w_tu_key",k)

  -> down(k)
    ccall("w_tu_down",k)

  -> shortcut
    if !@browsing && !@menu
      if @session.mode == "edit"
        return "lod_panel" if @hud.detail_panel.active && key(256)
        return "tide" if (down(340) || down(344)) && key(84)
        return "calendar" if key(84) || (@hud.calendar && key(256))
      return "grid" if key(291)
      if @profiler != nil && @profiler.grid != nil
        [91,93,44,46].each ->(k) @profiler.grid.adjust(k) if key(k)
      return "profile" if key(292)
      if key(301)
        return (down(340) || down(344)) ? "hold_time" : "timing"
      if @profiler != nil && @profiler.grid == nil && @profiler.timeline == nil
        return (down(340) || down(344)) ? "history_view" : "lamp_view" if key(85)
        return (down(340) || down(344)) ? "loupe" : "flow" if key(75)
      return "detail" if key(293)
      return "photo" if key(299)
      return "navigator" if key(78) && @navigator.view != nil
    if @browsing
      return "atlas" if key(256) || key(77)
      return ""
    if @session.mode == "replay"
      return "stop_replay" if key(256)
      return "pause" if key(32)
      return "prev" if key(263)
      return "step" if key(262)
      return ""
    if !@menu && @session.mode != "edit" && @session.voyage.status == "sailing"
      return "plan" if key(80) || (@hud.planner.active && key(256))
      return "advance_course" if @hud.planner.active && key(257)
    return "menu" if key(256)
    return "atlas" if key(77) && @session.mode == "play"
    return "full" if key(300)
    return "" if @menu
    return "edit" if key(258) && @session.mode != "edit"
    if @session.mode == "edit"
      return "leave" if key(258)
      return "lighting" if key(76)
      return "lamp_solo" if @session.editor.lighting?() && key(79)
      return "lamp_depth" if @hud.lamp_depth_controls?() && key(80)
      return "lamp_split" if @session.editor.lighting?() && key(73)
      return "foliage" if key(74) && @session.editor.tool == "terrain"
      return "shape" if key(66) && @session.editor.tool == "terrain"
      return "undo" if key(90)
      return "redo" if key(89)
      return "test" if key(257)
      if @session.editor.objects?()
        return "pattern" if key(66)
        return "turn+" if key(82)
        return "west" if key(263)
        return "east" if key(262)
        return "north" if key(265)
        return "south" if key(264)
    return "shader" if key(295)
    return "material" if key(296)
    return "save" if key(294)
    return "open" if key(298)
    return "rest" if key(32) && @session.mode != "edit"
    ""

  -> control(dt)
    return if @menu || @browsing
    @navigator.hover(@ui.mx,@ui.my,dt,@ui.held)
    if @navigator.point(@ui.mx,@ui.my,@ui.click,@ui.held)
      @tracking = false
      return
    @camera.turn(-~1.570796327) if key(81)
    @camera.turn(~1.570796327) if key(69)
    refocus() if key(70)
    follow() if key(71)
    track(~1.0) if @tracking && (key(81) || key(69))
    wheel = ccall("w_tu_wheel")
    minimum = @tracking ? ~1.85 : ~4.0
    @camera.zoom(~0.91,minimum) if wheel > 0
    @camera.zoom(~1.1,minimum) if wheel < 0
    speed = dt * 580
    @tracking = false if down(65) || down(68) || down(87) || down(83)
    @camera.pan(-speed,0) if down(65)
    @camera.pan(speed,0) if down(68)
    @camera.pan(0,-speed) if down(87)
    @camera.pan(0,speed) if down(83)
    if ccall("w_tu_held",1) && !ccall("w_tu_click",1)
      @tracking = false
      @camera.pan(@last_x-@ui.mx,@last_y-@ui.my)
    @last_x = @ui.mx
    @last_y = @ui.my

  -> cell
    return -1 if @menu || (@hidden && !@scripted) || @browsing || @session.mode == "replay"
    return @helm.cell if @helm.pad.active && @helm.cell >= 0
    return -1 if @navigator.inside?
    return -1 if @profiler != nil && @profiler.inside?()
    if @session.mode == "edit"
      return -1 if @ui.mx < 284 || @ui.inside(@ui.w-726,16,724,60) || @ui.my > @ui.h-65
      return -1 if @hud.over_lamp_depth?()
      return -1 if @hud.detail_panel.inside?
      return -1 if @hud.calendar && @ui.inside(@ui.w-351,74,329,437)
      if @session.editor.report != nil || @hud.surface_open
        height = @session.editor.report == nil ? @hud.surface_height : 326
        return -1 if @ui.inside(@ui.w-351,74,329,height)
    else
      return -1 if @ui.my < 110 || @ui.my > @ui.h-115 || @session.voyage.status != "sailing"
      return -1 if (@session.voyage.tidal || @session.voyage.crews > 0) && @ui.inside(22,103,304,64)
    pick(@ui.mx,@ui.my)

  -> pick(x,y)
    objects = @session.mode == "edit" && ["select","erase"].include?(@session.editor.tool)
    hit = @coast.pick(@session.level.grid,x,y,objects ? @scenery : nil)
    if @session.mode == "edit" && ["sound_select","sound_erase"].include?(@session.editor.tool)
      return @hud.sound_pick(x,y,hit)
    if @session.mode == "edit" && ["lamp_select","lamp_erase"].include?(@session.editor.tool)
      return @hud.lamp_pick(x,y,hit)
    @session.mode == "edit" ? hit : @hud.target(x,y,hit)

  -> paint(i)
    e = @session.editor
    if e.tool == "layout"
      if @ui.click && i >= 0
        e.begin_layout(i)
        @session.notify("")
      if !@ui.held && e.anchor >= 0
        begin
          cells = commit_layout(i)
          if cells.size > 0
            undo_key = @helm.pad.active ? "X" : "Z"
            @session.notify("Placed [cells.size]   /   [undo_key] to undo")
            backup()
          elsif i >= 0
            @session.notify("All tiles occupied")
        rescue error
          @session.notify(error.to_s)
      return
    if e.tool != "terrain"
      if @ui.click && i >= 0
        place(i)
      return
    if !@ui.held
      if e.anchor >= 0
        changed = shape(i)
        backup() if changed.size > 0
      elsif @drag
        e.finish
        backup()
      @drag = false
      @last_cell = -1
      return
    if i < 0 || @menu
      @last_cell = -1
      return
    if @ui.click
      if e.brush == "?"
        e.brush = e.level.grid.tiles[i]
        field = e.level.flora[i]
        e.planting(field[0],field[1]) if field != nil
        return
      if e.shaped?()
        ready = e.begin_shape(i)
        @session.notify(ready ? "" : "Start on dry land")
        return
      e.start
      @last_cell = -1
      @drag = true
      @session.notify("")
    if @drag && i != @last_cell
      stroke(@last_cell,i)
      if e.fill
        @drag = false
        backup()
      @last_cell = i

  -> stroke(first,last)
    changed = @session.editor.stroke(first,last)
    rebuild(changed) if changed.size > 0
    changed

  -> shape(last)
    changed = @session.editor.end_shape(last)
    rebuild(changed) if changed.size > 0
    changed

  -> commit_layout(last)
    changed = @session.editor.end_layout(last)
    @scenery.clear_layout
    if changed.size > 0
      rebuild()
      @sound.build if @sound != nil
    changed

  -> place(i)
    @session.notify("")
    begin
      @session.editor.target(i)
      @sound.build if @sound != nil && @session.editor.tool == "place"
      rebuild()
      backup()
    rescue error
      @session.notify(error.to_s)

  -> inspect_asset(path, key = nil)
    e = @session.editor
    target = !e.objects?() ? "terrain" : (e.selected < 0 ? "object brush" : "selected object")
    next_view = Tureal:Inspector.new(@ui,@assets,path,true,target,@cooked)
    if key != nil && @scenery.surfaces.programs[key] != nil
      if @scenery.surfaces.enabled?(key)
        begin
          next_view.preview_fragment(path + "/surface.fs",@scenery.surfaces.source(key))
        rescue error
          next_view.close
          raise error
      else
        next_view.notice = "Shader off. Review in Menu."
    @inspector = next_view

  -> drop(path)
    begin
      if File.extname(path).downcase == ".isle"
        if @session.mode == "play"
          play_chart(path)
        else
          @session.import_chart(path)
          @hud.detail_panel.close
          preview_clock()
          refocus()
          rebuild()
          backup()
      elsif @hud.detail_panel.active && [".obj",".gltf",".glb"].include?(File.extname(path).downcase)
        @hud.detail_panel.drop(path)
      elsif File.extname(path).downcase == ".wav" && @session.mode == "edit"
        @session.import_sound(path)
        @hud.surface_open = false
        rebuild()
      else
        @hud.detail_panel.close
        inspect_asset(path)
        @session.editor.use_tool("terrain") if @session.mode == "edit" && !@session.editor.objects?()
    rescue error
      @menu = false
      @browsing = false
      @session.notify("Import failed. Check files.")
      @session.notify("Use PCM16 WAV, up to 4 MiB") if File.extname(path).downcase == ".wav"
      << error

  -> preview_clock
    @preview_light = @session.level.moonlit ? 2 : 0

  -> tide_action(e,action)
    level = e.level
    if action == "calendar"
      e.dismiss
      @hud.surface_open = false
      @hud.waves = false
      @hud.clouds = false
      @hud.calendar = !@hud.calendar
      return if !@hud.calendar
    elsif action == "next_tide" || action == "prev_tide"
      delta = action == "next_tide" ? 1 : -1
      @hud.tide_day = (@hud.tide_day+level.days-1+delta)%level.days+1
    elsif action.starts_with?("dawn")
      @hud.tide_day = action.slice(4,action.size-4).to_i
    else
      if action == "alternating"
        changed = e.tides("LH")
        return if !changed
      elsif action == "invert_tides"
        changed = e.tides(level.tides.replace("L","a").replace("H","L").replace("a","H"))
      elsif action.starts_with?("phase")
        day = action.slice(5,1).to_i
        changed = e.flip_tide(day)
        @hud.tide_day = day if changed
      else
        changed = e.extend_tides(action == "long_tide" ? 1 : -1)
      if !changed
        @session.notify("2 to 8 days, both tides needed")
        return
      backup()
    rebuild()

  -> cloud_action(e,action)
    if action == "clouds"
      @hud.waves = false
      @hud.clouds = !@hud.clouds
      return
    if action.starts_with?("sky")
      state = Weather.preset(action.slice(3,1).to_i)
    else
      current = e.level.weather || Weather.preset(2)
      state = current.adjust(action.slice(6,1).to_i,action[5] == "+" ? 1 : -1)
    if e.sky(state)
      @coast.sky(state)
      backup()

  -> wave_action(e,action)
    if action == "waves"
      @hud.clouds = false
      @hud.waves = !@hud.waves
      return
    if action.starts_with?("preset")
      state = SeaState.preset(action.slice(6,1).to_i)
    else
      current = e.level.sea || SeaState.preset(2)
      state = current.adjust(action.slice(6,1).to_i,action[5] == "+" ? 1 : -1)
    if e.water(state)
      @coast.water(state)
      backup()

  -> play_chart(path)
    @session.play_chart(path)
    @heading = ~0.72
    @menu = false
    @browsing = false
    @motion = []
    refocus()
    rebuild()
    @navigator.jump(@session.voyage.pos) if @navigator.view != nil

  # Lamp controls only alter placements. The editor still records history
  # and writes recovery data, but terrain, scenery and routes stay valid.
  -> tune_lamp(field,delta)
    @session.editor.adjust_lamp(field,delta)
    @coast.lighting.layer.sync(@coast,@session.level,@session.voyage,true,@preview_light)
    @hud.sync_lamp_preview
    @coast.film.reset_history if @coast.film != nil

  -> act(action)
    return if action == ""
    if action == "navigator"
      @navigator.enabled = !@navigator.enabled
      return
    if action == "photo"
      @photo = true
      return
    if action == "lamp_solo" || action == "lamp_split" || action == "lamp_depth"
      @hud.light_toggle(action)
      return
    if action == "history_view" && @profiler != nil
      @profiler.toggle_history
      return
    if action == "lamp_view" && @profiler != nil
      @profiler.toggle_lamp
      return
    if action == "flow" && @profiler != nil
      @profiler.toggle_flow
      return
    if action == "loupe" && @profiler != nil
      @profiler.toggle_loupe
      return
    if action == "grid"
      if @profiler != nil && @profiler.grid != nil && @profiler.grid.channel == 3
        @profiler = nil
      else
        @profiler = Profiler.new(@ui,@coast) if @profiler == nil
        @profiler.inspect_grid
      return
    if action == "hold_time"
      @profiler.timeline.trace.toggle if @profiler != nil && @profiler.timeline != nil
      return
    if action == "timing"
      if @profiler != nil && @profiler.timeline != nil
        @profiler = nil
      else
        @profiler = Profiler.new(@ui,@coast)
        @profiler.inspect_time
      return
    if action == "profile"
      @profiler = @profiler == nil || @profiler.grid != nil || @profiler.timeline != nil ? Profiler.new(@ui,@coast) : nil
      return
    if action == "detail"
      @scene.lod_enabled = !@scene.lod_enabled
      @profiler.reset if @profiler != nil
      @session.notify(@scene.lod_enabled ? "Automatic detail" : "Full detail")
      return
    if @graphics_panel != nil && action != "mute"
      @graphics_panel = nil if @graphics_panel.act(action)
      @sound.click if @sound != nil
      return
    if @audio_panel != nil
      @audio_panel = nil if @audio_panel.act(action)
      @sound.click if @sound != nil && action != "mute"
      return
    if action == "mute"
      @settings.toggle
      @settings.save
      return
    if @review != nil
      if action == "back"
        @review = nil
      elsif @review.act(action)
        rebuild()
        @session.notify(@scenery.surfaces.enabled?(@review.key) ? "Custom shader on." : "Stock shader on.")
      return
    e = @session.editor
    @drag = false
    e.finish if @session.mode == "edit"
    @sound.click if @sound != nil
    if @session.mode == "replay"
      replay_action(action)
      return
    if ["plan","port_pin","advance_course"].include?(action)
      return if @session.mode == "edit" || @session.voyage.status != "sailing" || @menu || @browsing
      panel = @hud.planner
      if action == "plan"
        panel.toggle
      elsif action == "port_pin"
        panel.pin(@session.voyage.home)
      elsif panel.next_order != nil
        order(panel.next_order)
      return
    if action == "atlas"
      @menu = false
      @browsing = !@browsing
      @hud.atlas.chapter = @session.index >= 6 ? @session.index-4 : @session.index / 3 if @browsing
      return
    @browsing = false
    if action == "menu"
      @menu = !@menu
      return
    if action == "review" || action == "review_surface"
      key = action == "review_surface" ? e.surface.key : nil
      if @scenery.surfaces.programs.size > 0
        @review = ShaderReview.new(@ui,@session,@scenery.surfaces,key)
      return
    if action == "audio"
      @menu = true
      @audio_panel = AudioPanel.new(@ui,@settings)
      return
    if action == "graphics"
      @menu = true
      @graphics_panel = GraphicsPanel.new(@ui,@coast)
      return
    if action == "shadows"
      @coast.graphics.change(4)
      @scene.shadow_quality(@coast.graphics.shadow)
      @coast.graphics.save
      return
    if action == "full"
      ccall("w_tu_full")
      return
    if action == "quit"
      @quit = true
      return
    if action == "tour"
      @tour_requested = true
      return
    @menu = false
    if action == "survey" || action == "rest"
      order(action == "rest" ? -1 : -2)
      return
    @motion = []
    @session.notify("")
    @heading = ~0.72
    @hud.corner = -1
    if @session.mode == "edit"
      if action == "lod_panel"
        e.dismiss
        @hud.calendar = false
        @hud.surface_open = false
        @hud.detail_panel.toggle
        return
      if action.starts_with?("lod_")
        if @hud.detail_panel.act(action)
          rebuild()
          backup()
        return
      @hud.detail_panel.close if ["check","surface","calendar","inspect","new","copy","recover","open","test","leave"].include?(action)
      if @hud.calendar && (action == "clouds" || (@hud.clouds && (action.starts_with?("sky") || action.starts_with?("cloud"))))
        cloud_action(e,action)
        return
      if @hud.calendar && (action == "waves" || (@hud.waves && (action.starts_with?("preset") || action.starts_with?("swell"))))
        wave_action(e,action)
        return
      if action == "calendar" || (@hud.calendar && (["long_tide","short_tide","invert_tides","alternating","next_tide","prev_tide"].include?(action) || action.starts_with?("phase") || action.starts_with?("dawn")))
        tide_action(e,action)
        return
      if ["check","surface","new","copy","recover","open","test","leave","tide"].include?(action)
        @hud.calendar = false
        @hud.tide_day = 1 if ["new","copy","recover","open"].include?(action)
    case action
      when "tide"
        @preview_high = !@preview_high
      when "lighting"
        @preview_light = (@preview_light + 1) % 3
      when "solution"
        @session.watch(-1)
        @delay = ~0.55
        refocus()
      when "terrain"
        e.use_tool("terrain")
        e.brush = "g" if e.foliage?()
      when "foliage"
        if e.foliage?()
          e.brush = "g"
        else
          e.planting(e.plant,e.density)
      when "clear_flora"
        e.brush = "clear_flora"
      when "objects"
        e.use_tool("place")
        @session.notify("Click a tile or drop a model")
      when "Row","Grid","Ring","pattern","spacing"
        mode = action
        if action == "pattern"
          modes = ObjectLayout.modes
          mode = e.tool == "layout" ? modes[(modes.index(e.pattern)+1)%modes.size] : "Row"
        mode = e.pattern if action == "spacing"
        e.layout(mode,action == "spacing" ? e.spacing%4+1 : e.spacing)
        @session.notify("Drag to place on empty tiles")
      when "lamps"
        @hud.surface_open = false
        e.use_tool("lamp_place")
        @session.notify("Click a tile to add a light")
      when "lamp_place","lamp_select","lamp_move","lamp_erase"
        if action == "lamp_move" && e.selected < 0
          @session.notify("Select a light first")
        else
          e.use_tool(action)
          @session.notify("")
      when "clock"
        e.clock
        preview_clock()
        backup()
      when "sounds"
        @hud.surface_open = false
        e.use_tool("sound_place")
        @session.notify("Click a tile or drop a WAV")
      when "sound_place","sound_select","sound_erase","sound_move"
        if action == "sound_move" && e.selected < 0
          @session.notify("Select a sound first")
        else
          e.use_tool(action)
      when "prev_sound","next_sound"
        @session.cycle_sound(action == "next_sound" ? 1 : -1)
      when "louder","quieter","further","nearer","condition"
        gain = action == "louder" ? 5 : (action == "quieter" ? -5 : 0)
        reach = action == "further" ? 1 : (action == "nearer" ? -1 : 0)
        e.tune(gain,reach,action == "condition" ? 1 : 0)
        backup()
      when "audition"
        if @sound == nil
          @session.notify("No audio device")
        else
          begin
            @sound.ambience.listen(@session.library,e.emitter)
            @session.notify("Previewing for 3 seconds")
          rescue error
            @session.notify("Sound unavailable")
        return
      when "place","select","erase","move"
        if action == "move" && e.selected < 0
          @session.notify("Select an object first")
        else
          e.use_tool(action)
      when "prev_model","next_model"
        @session.cycle_model(action == "next_model" ? 1 : -1)
      when "turn+","turn-"
        e.transform(action == "turn+" ? 1 : -1,0,0,0,0)
      when "size+","size-"
        e.transform(0,action == "size+" ? 10 : -10,0,0,0)
      when "lift+","lift-"
        e.transform(0,0,0,0,action == "lift+" ? 5 : -5)
      when "west","east"
        e.transform(0,0,action == "east" ? 5 : -5,0,0)
      when "north","south"
        e.transform(0,0,0,action == "south" ? 5 : -5,0)
      when "export"
        begin
          << "Chart exported to [@session.export_chart]"
        rescue error
          @session.notify("Export failed. Check files.")
          << error
        return
      when "surface"
        e.dismiss
        @hud.surface_open = !@hud.surface_open
        return
      when "surface_next","surface_prev","tile-","tile+","blend-","blend+","box","uv","original","opaque","mask","blend","sides","alpha-","alpha+"
        change_surface(action)
        return
      when "inspect","inspect_surface"
        begin
          if action == "inspect_surface" && e.surface != nil
            key = e.surface.key
            folder = @session.library.folder(key)
            @session.library.checked(key)
            inspect_asset(folder,key)
          elsif action == "inspect" && e.objects?() && e.object.key.size > 64
            p = e.object
            @session.library.checked(p.key)
            inspect_asset(@session.library.path(p.key))
            @inspector.edit_model(p.clip,p.hold)
          else
            inspect_asset(@coast.material)
        rescue error
          @session.notify("Cannot open asset")
          << error
        return
      when "check"
        @hud.surface_open = false
        if e.report == nil
          e.inspect_chart
          @session.check_proof
        else
          e.dismiss
        return
      when "grow", "shrink"
        e.resize(action == "grow" ? 1 : -1)
        refocus()
      when "material"
        begin
          @coast.reload_material
          @session.notify("Ground textures reloaded.")
        rescue error
          @session.notify("Load failed. Previous textures retained.")
      when "shader"
        begin
          reload_shader()
          @session.notify("Land shader reloaded.")
        rescue error
          @session.notify("Shader failed. Previous shader retained.")
      when "edit"
        @session.edit
        preview_clock() if e == nil
      when "leave"
        @session.leave
      when "test"
        @session.test
      when "restart"
        @session.restart
      when "next"
        @session.embark(@session.index + 1)
      when "open", "save", "recover", "copy"
        begin
          if action == "recover"
            @session.recover
          elsif action == "copy"
            @session.copy_campaign
          elsif action == "open"
            @session.restore
          else
            @session.store
          preview_clock() if action != "save" && @session.mode == "edit"
        rescue error
          @session.notify("File error. Check your save.")
          << error
      when "slot"
        @session.cycle
      when "new"
        e.replace(Island.new(15,13,7))
        preview_clock()
      when "radius"
        e.radius = (e.radius + 1) % 4
      when "shape"
        e.cycle_shape
      when "pick"
        e.brush = "?"
      when "fill"
        e.fill = !e.fill
      when "undo", "redo"
        was_night = e.level.moonlit
        if action == "undo"
          e.undo
        else
          e.redo
        preview_clock() if e.level.moonlit != was_night
      when "less"
        e.deadline(-1)
      when "more"
        e.deadline(1)
      else
        if @session.mode == "edit" && (action.starts_with?("lamp+") || action.starts_with?("lamp-"))
          tune_lamp(action.slice(5,1).to_i,action.starts_with?("lamp+") ? 1 : -1)
          backup()
          return
        if action.starts_with?("brush")
          e.brush = @hud.brush(action.slice(5,action.size-5).to_i)
        if action.starts_with?("plant_")
          e.planting(action.slice(6,1).to_i,e.density)
        if action.starts_with?("density_")
          e.planting(e.plant,Island.densities[action.slice(8,1).to_i])
        if action.starts_with?("map")
          @session.embark(action.slice(3,action.size-3).to_i)
        if action.starts_with?("watch")
          @session.watch(action.slice(5,action.size-5).to_i)
          @delay = ~0.55
          refocus()
    refocus() if ["edit","test","leave","next","open","new","recover","copy"].include?(action) || action.starts_with?("map")
    transform = @session.mode == "edit" && e != nil && e.objects?() && ["turn+","turn-","size+","size-","lift+","lift-","west","east","north","south"].include?(action)
    cells = transform && @local_scenery ? (e.selected < 0 ? [] : [e.selected]) : nil
    rebuild(cells)
    if @navigator.view != nil && @session.mode != "edit" && (["next","open","test","leave","restart"].include?(action) || action.starts_with?("map"))
      @navigator.jump(@session.voyage.pos)
    if @session.mode == "edit"
      backup() if (transform && e.selected >= 0) || ["undo","redo","less","more","shrink","grow","copy","new"].include?(action)

  -> replay_action(action)
    r = @session.replay
    if action == "pause"
      if r.cursor != r.length
        r.running = !r.running
        return
      @session.seek(0)
      @delay = ~0.5
      r.running = true
    elsif action == "stop_replay"
      @session.stop_replay
      refocus()
    else
      r.running = false
      target = r.cursor
      target = 0 if action == "first"
      target = r.cursor - 1 if action == "prev"
      target = r.cursor + 1 if action == "step"
      target = r.length if action == "finish"
      target = action.slice(4,action.size-4).to_i if action.starts_with?("seek")
      @session.seek(target)
    @sound.mix.stop("effects") if @sound != nil
    @motion = []
    @heading = ~0.72
    rebuild()
    if @tracking
      animate(~0.0)
      track(~1.0)

  -> playback(dt)
    r = @session.replay
    return if !r.running || @motion.size > 0
    @delay -= dt
    return if @delay > 0
    start = @session.voyage.pos
    @session.seek(r.cursor+1)
    v = @session.voyage
    @sound.command(v,v.log.last) if @sound != nil
    if v.trail.size > 0
      @motion = [start] + v.trail
      @start_yaw = @heading
      @step = ~0.0
    @delay = v.trail.size == 0 ? ~0.76 : ~0.24
    rebuild(@local_orders ? v.changes : nil)

  -> change_surface(action)
    e = @session.editor
    begin
      if action == "surface_next" || action == "surface_prev"
        key = @session.next_surface(action == "surface_next" ? 1 : -1)
        return if key == nil
        @scenery.surfaces.load(key)
        @session.apply_surface(key)
      elsif action == "original"
        e.set_surface(nil)
      elsif e.surface != nil && ["opaque","mask","blend","sides","alpha-","alpha+"].include?(action)
        mode = ["opaque","mask","blend"].include?(action) ? action : e.surface.mode
        delta = action == "alpha+" ? 5 : (action == "alpha-" ? -5 : 0)
        e.set_surface(e.surface.coverage(mode,delta,action == "sides"))
      elsif e.surface != nil
        tile = action == "tile+" ? 25 : (action == "tile-" ? -25 : 0)
        strength = action == "blend+" ? 10 : (action == "blend-" ? -10 : 0)
        toggle = ["box","uv"].include?(action) && action != e.surface.projection
        e.set_surface(e.surface.adjust(tile,strength,toggle))
      rebuild()
      backup()
    rescue error
      rebuild()
      @session.notify(error.to_s)

  -> inspection(action)
    if action == "cook" && @inspector.cookable
      begin
        leaf = File.basename(@inspector.path)
        leaf = "material" if ["",".","..","/"].include?(leaf)
        folder = @cooked + Random.uuid.to_s.slice(0,8) + "/" + leaf
        Tureal:MaterialCook.new.build(@inspector.path,folder)
        @inspector.preview_export(folder)
      rescue error
        @inspector.notice = "DDS export failed"
        << error
      return
    elsif action == "place" && @inspector.kind == "MODEL"
      begin
        if @inspector.editing_model
          @session.editor.animation(@inspector.clip_index,@inspector.hold)
          backup()
        else
          @session.import_model(@inspector.path)
          @session.editor.animation(@inspector.clip_index,@inspector.hold)
        rebuild()
      rescue error
        @inspector.notice = "Model import failed"
        << error
        return
    elsif action == "apply" && @inspector.kind != "MODEL"
      begin
        current = @session.editor.surface
        library = @session.library
        # Inspecting a disabled shader shows the maps. Retiling those
        # maps keeps the original reference without approving its code.
        if current != nil && @inspector.path == library.folder(current.key) && @inspector.effect == nil
          library.checked(current.key)
          key = current.key
        else
          effect = @inspector.custom ? @inspector.effect : nil
          source = @inspector.custom ? @inspector.source : nil
          path = @inspector.pattern == nil ? @inspector.path : @inspector.bake()
          key = library.add_material(path,effect,source)
        @scenery.surfaces.load(key)
        @scenery.surfaces.enable(key,@inspector.source) if @inspector.custom
        if current == nil || current.key != key
          @session.apply_surface(key,@inspector.repeat)
        elsif @inspector.retiled
          tile = (@session.editor.tool == "terrain" ? 25 : 100) * @inspector.repeat
          @session.editor.set_surface(current.adjust(tile-current.tile,0,false))
        @session.editor.dismiss
        @hud.surface_open = true
        rebuild()
        backup()
      rescue error
        rebuild()
        @inspector.notice = @inspector.custom ? "Check shader. F6 reloads." : "Material could not be applied"
        << error
        return
    elsif action != "close"
      return
    @inspector.close
    @inspector = nil

  -> advance(dt)
    @time += dt
    @scenery.animate(@time)
    @time

  -> daylight(progress)
    @scene.sun = [-~0.65, ~0.95 - progress * ~0.55, ~0.32 - progress * ~0.72]
    @scene.night = [[(progress-~0.63)/~0.37,~0.0].max,~1.0].min

  # Capture before all interface drawing, including editor tools and
  # placement icons. Use a unique file for each manual exposure.
  -> photograph
    begin
      File.mkdir_p(@photo_dir)
      path = @photo_dir+Random.uuid.to_s+".png"
      raise "Cannot save [path]" if !ccall("w_tu_capture",path)
      @session.notify("PNG saved in photos")
      << "Saved [path]"
    rescue error
      @session.notify("Could not save photo")
      << error

  -> input_screen
    return "inspect" if @inspector != nil
    return "audio" if @audio_panel != nil
    return "graphics" if @graphics_panel != nil
    return "review" if @review != nil
    return "menu" if @menu
    return "atlas" if @browsing
    return "replay" if @session.mode == "replay"
    return "editor" if @session.mode == "edit"
    return "outcome" if @session.voyage.status != "sailing"
    "board"

  -> controller(sample,dt)
    pad = @helm.pad
    before = pad.active
    desktop = false
    if !@hidden
      sample = ccall("w_tu_gamepad",pad.device)
      desktop = ccall("w_tu_desktop_input") if sample != nil || before
    @helm.sample(sample,dt,desktop,input_screen())
    ccall("w_tu_cursor_hidden",pad.active) if !@hidden && before != pad.active
    @tracking = false if pad.active && @helm.screen == "board"
    if @session.mode == "edit" && (@drag || @session.editor.anchor >= 0) && (pad.lost || pad.tap?("b") || pad.tap?("menu"))
      @drag = false
      @last_cell = -1
      rebuild() if @session.editor.cancel_stroke
      @session.notify("Stroke cancelled")
      return "" if pad.tap?("b")
    @helm.action

  # Offscreen input tests supply sampled gamepad states. Normal captures
  # stay independent of hardware, pointer location and the display clock.
  -> frame(capture = "",still = "",sample = nil,overlay = nil)
    @hud.detail_panel.poll if @hud.detail_panel.job != nil
    if !@hidden && @coast.graphics.enhanced && @coast.film != nil && @inspector == nil
      @coast.film.frame_time(ccall("w_tu_interval_ms"),ccall("w_tu_backlog"))
    act("mute") if !@hidden && key(297)
    @scripted = @hidden && sample != nil
    @ui.read(@scripted)
    @camera.width = @ui.w
    @camera.height = @ui.h
    interactive = !@hidden || @scripted
    dt = @hidden ? ~0.016666666666666666 : ccall("w_tu_dt")
    if !@hidden
      queue = ccall("w_tu_backlog")
      step = @swap_clock.step_ms(ccall("w_tu_interval_ms"),ccall("w_tu_swap_tail_ms"),queue)
      dt = @animation_clock.advance(step,queue)*~0.001 if queue >= 0
    dt = ~0.05 if dt > ~0.05
    pad_action = interactive || @helm.pad.active ? controller(sample,dt) : ""
    if @inspector != nil
      mix_audio(true)
      result = @inspector.frame(capture,@helm)
      inspection(pad_action == "" ? result : pad_action)
      return
    profiling = @profiler != nil && !@browsing && !@menu && @review == nil && @audio_panel == nil
    @profiler.start(@session.mode == "edit") if profiling
    if @review != nil || @audio_panel != nil || @graphics_panel != nil
      mix_audio(@audio_panel == nil)
      ccall("w_tu_begin",0x0d3444ff)
      @coast.draw(@time)
      panel = @review || @audio_panel || @graphics_panel
      command = panel.command(!interactive)
      @helm.draw
      raise "Capture failed" if capture != "" && !ccall("w_tu_capture",capture)
      ccall("w_tu_end")
      act(pad_action == "" ? command : pad_action) if interactive
      return
    show_map = @session.mode == "edit" ? (@session.editor.report == nil && !@hud.surface_open && !@hud.calendar && !@hud.detail_panel.active) : (@session.mode == "replay" || @session.voyage.status == "sailing")
    crowded = @hud.lamp_depth && profiling && @ui.h < 790
    @navigator.layout(!@menu && !@browsing && show_map && !crowded,profiling)
    if @helm.pad.active
      if !@menu && !@browsing && @helm.cell < 0
        @navigator.hover(@ui.mx,@ui.my,dt,@ui.held)
        @navigator.point(@ui.mx,@ui.my,@ui.click,@ui.held)
    elsif !@hidden
      control(dt)
    if @session.mode == "replay"
      r = @session.replay
      dt = ~0.0 if !r.running && r.cursor < r.length
    advance(@menu || @browsing ? ~0.0 : dt)
    i = cell()
    if @session.mode == "edit" && interactive
      e = @session.editor
      file = @menu || @hidden ? nil : ccall("w_tu_drop")
      if file != nil
        drop(file)
        return
      elsif i >= 0 && key(67)
        if @hud.corner < 0
          @hud.corner = i
          @session.notify("Press C at the other corner")
        else
          e.copy_rect(@hud.corner,i)
          @hud.corner = -1
          @session.notify("Copied. X rotates and V pastes.")
      elsif i >= 0 && key(86) && e.stamp != nil
        @session.notify("Chart asset limit reached") if e.paste(i) == false
        rebuild()
        backup()
      elsif key(88) && e.stamp != nil
        e.rotate_stamp
        @session.notify("Stamp rotated clockwise")
      else
        paint(i)
      if e.tool == "layout"
        @scenery.preview_layout(@coast,e.object,e.layout_at(i))
      else
        preview = e.placing?() && e.level.props[i] == nil
        @scenery.preview(@coast,e.object,preview ? i : -1)
      @coast.lighting.layer.hover(@coast,e,i)
    elsif !@hidden
      file = ccall("w_tu_drop")
      if file != nil
        if (@menu || @browsing) && @session.mode == "play" && File.extname(file).downcase == ".isle"
          drop(file)
          return
        @session.notify("Open Menu to start a chart or the editor to import assets.")
    playback(dt) if @session.mode == "replay"
    animate(@menu || @browsing ? ~0.0 : dt)
    ccall("w_tu_begin",0x0d3444ff)
    progress = (8 - @session.voyage.ap) * ~0.125
    if @session.mode == "edit"
      progress = [~0.0,~0.73,~1.0][@preview_light]
    elsif @session.level.moonlit
      progress = ~1.0
    daylight(progress)
    mix_audio(@menu || @browsing)
    shooting = @photo || still != ""
    @coast.settle if capture != "" || shooting
    @hud.sync_lamp_preview
    preview = !shooting && !@menu && !@browsing
    channel = @scene.channel_view
    begin
      if preview && @hud.lamp_solo
        @scene.channel_view = @hud.selected_channel
      elsif profiling && !shooting && @profiler.lamp
        @scene.channel_view = @profiler.lamp_channel
      @coast.draw(@time,shooting ? 5 : 1,preview && @hud.lamp_split)
    ensure
      @scene.channel_view = channel
    @profiler.motion_view if profiling && !shooting
    @navigator.prepare if !shooting
    if shooting
      if still != ""
        raise "Photo failed" if !ccall("w_tu_capture",still)
      else
        photograph()
      @photo = false
    action = @hud.command(i,@time,@menu,@settings.muted,@browsing)
    @navigator.draw(@hud.planner)
    @profiler.draw if profiling
    @helm.draw
    overlay.draw(@ui) if overlay != nil
    action = pad_action if pad_action != ""
    if capture != ""
      raise "Capture failed" if !ccall("w_tu_capture",capture)
    unless @hidden
      key_action = shortcut()
      action = key_action if key_action != ""
    ccall("w_tu_end")
    return if !interactive
    if action != ""
      act(action)
    elsif @session.mode != "edit" && @ui.click && i >= 0
      select_cell(i)

  -> backup
    begin
      @session.backup
    rescue error
      @session.notify("Could not write recovery file")
      << error

  -> run
    while !@quit && !ccall("w_tu_quit")
      if @tour_requested
        @tour_requested = false
        resume = yield @settings
        @quit = !resume
        @profiler.reset if @profiler != nil
      else
        frame()
    @settings.save if @audio_panel != nil
    @hud.detail_panel.poll(true) if @hud.detail_panel.job != nil
    @coast.graphics.save if @graphics_panel != nil
    ccall("w_tu_cursor_hidden",false) if @helm.pad.active
    backup()
