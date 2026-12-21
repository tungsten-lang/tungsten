use app
use lighting_study
use crossing
use landfall
use strata
use wayfinder
use headlands
use sunlight
use chartwork
use regatta
use flotilla
use skylark
use loom
use passage
use windward
use breeze
use lanterns
use optics
use focus
use tides
use breakers
use sunbreak
use pulse
use stillwater
in Tidelight

# The camera is scripted. Orders, terrain changes and sound use the same
# code as a live session. Two simulation ticks feed each 30 Hz video frame.
+ CoastalTour
  ro :paused, :tick, :study

  -> .frames
    1200

  -> new(assets,storage,hidden,settings = nil,mode = "")
    # Independent scene and session. Never load player charts, local shader
    # approvals or camera preferences. Copy only the player's audio mix.
    @game = App.new(assets,storage+"/tour-"+Random.uuid.to_s,hidden)
    if settings != nil
      settings.levels.each_with_index ->(n,i)
        @game.settings.adjust(i,n-@game.settings.levels[i])
      @game.settings.toggle if settings.muted
    @volume = @game.settings.levels[0]
    @tick = 0
    @time = ~0.0
    @paused = false
    @controls = true
    @camera = @game.camera
    @ui = @game.hud.ui
    @crossing = mode == "crossing"
    @landfall = mode == "landfall"
    @wayfinder = mode == "wayfinder"
    @headlands = mode == "headlands"
    @sunlight = mode == "sunlight"
    @breeze = mode == "breeze"
    @lanterns = mode == "lanterns"
    @optics = mode == "optics"
    @focus = mode == "focus"
    @breakers = mode == "breakers"
    @sunbreak = mode == "sunbreak"
    @pulse = mode == "pulse"
    @stillwater = mode == "stillwater"
    @compare = @stillwater || @pulse || @sunbreak || @breakers || @focus || @breeze || @lanterns || @optics
    @tides = mode == "tides"
    @windward = mode == "windward" || @compare || @tides
    @passage = mode == "passage"
    @loom = mode == "loom"
    @chartwork = @loom || ["chartwork","regatta","flotilla","shipwright","skylark"].include?(mode)
    @flight = @headlands || @sunlight
    @strata = mode == "strata"
    @study = nil
    @length = CoastalTour.frames
    if @stillwater
      @study = Stillwater.new(@game)
      @length = Stillwater.frames
    elsif @pulse
      @study = Pulse.new(@game)
      @length = Pulse.frames
    elsif @sunbreak
      @study = Sunbreak.new(@game)
      @length = Sunbreak.frames
    elsif @breakers
      @study = Breakers.new(@game,assets)
      @length = Breakers.frames
    elsif @tides
      @study = Tides.new(@game,assets)
      @length = Tides.frames
    elsif @focus
      @study = Focus.new(@game,assets)
      @length = Focus.frames
    elsif @optics
      @study = Optics.new(@game,assets)
      @length = Optics.frames
    elsif @lanterns
      @study = Lanterns.new(@game,assets)
      @length = Lanterns.frames
    elsif @breeze
      @study = Breeze.new(@game,assets)
      @length = Breeze.frames
    elsif @windward
      @study = Windward.new(@game,assets)
      @length = Windward.frames
    elsif @passage
      @study = Passage.new(@game,assets)
      @length = Passage.frames
    elsif @loom
      @study = Loom.new(@game,assets)
      @length = Loom.frames
    elsif mode == "skylark"
      @study = Skylark.new(@game)
      @length = Skylark.frames
    elsif mode == "flotilla" || mode == "shipwright"
      @study = Flotilla.new(@game,assets,mode == "shipwright")
      @length = Flotilla.frames
    elsif mode == "regatta"
      @study = Regatta.new(@game,assets)
      @length = Regatta.frames
    elsif @chartwork
      @study = Chartwork.new(@game)
      @length = Chartwork.frames
    elsif @sunlight
      @study = Sunlight.new(@game)
      @length = Sunlight.frames
    elsif @headlands
      @study = Headlands.new(@game)
      @length = Headlands.frames
    elsif @wayfinder
      @study = Wayfinder.new(@game)
      @length = Wayfinder.frames
    elsif @strata
      @study = Strata.new(@game)
      @length = Strata.frames
    elsif @landfall
      @study = Landfall.new(@game)
      @length = Landfall.frames
    elsif @crossing
      @study = Crossing.new(@game)
      @length = Crossing.frames
    elsif mode == "edits"
      @study = LightingStudy.new(@game)
      @length = LightingStudy.frames
    else
      @game.act("edit")

  -> view(x,y,z,yaw,pitch,span)
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,y,z)

  -> ease(t)
    u = [[t,~0.0].max,~1.0].min
    u*u*(3-2*u)

  -> paint
    editor = @game.session.editor
    raise "No terrain under brush" if editor.preview(@hover).size == 0
    editor.start
    editor.paint(@hover)
    editor.finish
    @game.rebuild
    @game.sound.click if @game.sound != nil
    @hover = -1

  -> cue(i)
    @hover = -1
    @hud = false
    if @crossing || @landfall || @strata || @wayfinder || @flight || @chartwork || @passage || @windward
      @sun = @study.cue(i)
      return
    if @study != nil
      @sun = ~1.0
      @study.cue(i)
      close = ease(i / ~110.0)-ease((i-433) / ~86.0)
      # Orbit the edited square and pull out after undo.
      lift = ease((i-326) / ~70.0)-ease((i-433) / ~86.0)
      view(~10.2,~0.25+~0.26*close,9,~0.34+i*~0.0017,~0.60+~0.04*close+~0.44*lift,~14.5-~9.8*close)
      return
    @sun = ~0.0
    if i < 120
      t = i / ~120.0
      view(~7.4,~0.2,~7.6,~0.52+~0.39*t,~0.55-~0.12*t,~11.4-~2.6*t)
    elsif i < 198
      if i == 120
        @game.act("leave")
        @game.animate(~0.0)
      t = (i-120) / ~78.0
      hero = @game.coast.courier
      view(hero.x,hero.y+~0.48,hero.z,~0.92-~0.69*t,~0.32+~0.12*t,~1.84+~0.65*t)
    elsif i < 345
      @hud = true
      if i == 198
        @game.follow
        @camera.zoom(~2.1)
        @camera.tilt(~0.61)
        @camera.turn(-~0.38-@camera.yaw)
        @game.track(~1.0)
      # The start reveals four cells. Each step reveals three beyond it.
      @hover = 112 if i < 224
      if i == 224
        @game.order(112)
        raise "Route from the harbor changed" if @game.session.voyage.pos != 112
      @hover = 81 if i >= 272 && i < 287
      if i == 287
        @game.order(81)
        raise "Route to the headland changed" if @game.session.voyage.pos != 81
      @sun = (8-@game.session.voyage.ap)*~0.125
    elsif i < 495
      @hud = true
      if i == 345
        @game.act("edit")
        @game.act("brush13")
        3.times -> @game.act("radius")
      t = ease((i-345) / ~150.0)
      view(~4.3,~0.62,~3.1,~0.52+~0.31*t,~0.64,~7.4-~1.35*t)
      @camera.pan(-149,0)
      @hover = 49 if i <= 388
      paint() if i == 388
      if i == 407
        @game.act("brush8")
        3.times -> @game.act("radius")
      @hover = 52 if i >= 407 && i <= 449
      paint() if i == 449
      # Undo in the private editor without writing a recovery chart.
      if i == 476 || i == 488
        @game.session.editor.undo
        @game.rebuild
        @game.sound.click if @game.sound != nil
    elsif i < 690
      t = (i-495) / ~224.0
      @game.act("lighting") if i == 495 || i == 600
      @sun = ~0.45+~0.55*ease(t*~1.65)
      view(13,~0.92,4,~1.05-~0.84*t,~0.54-~0.19*t,~6.9-~2.9*t)
    else
      market(i-690)

  -> market(i)
    @sun = ~1.0
    if i == 0
      @game.act("leave")
      @game.act("map7")
      @game.act("edit")
      @game.session.copy_campaign
      @game.preview_clock
      @game.session.notify("")
      @game.rebuild
    if i < 147
      t = i / ~147.0
      view(10,~0.24,9,~0.37+~0.48*t,~0.61-~0.13*t,~15.6-~4.2*t)
    elsif i < 260
      @hud = true
      @game.act("leave") if i == 147
      t = (i-147) / ~113.0
      view(10,~0.62,10,~0.35+~0.23*t,~0.59,~6.4-~1.28*t)
      @hover = 221 if i < 197
      if i == 197
        @game.order(221)
        raise "Market trade failed" if @game.session.voyage.prisms != 2
      @game.order(218) if i == 233
    elsif i < 375
      @hud = true
      editor = @game.session.editor
      if i == 260
        @game.act("edit")
        @game.act("lamps")
        @game.act("lamp_select")
        editor.target(221)
      if i == 293 || i == 319 || i == 346
        editor.adjust_lamp(i == 293 ? 0 : 4,i == 293 ? 4 : 1)
        @game.rebuild
        @game.sound.click if @game.sound != nil
      view(11,~0.6,10,~0.72,~0.55,~7.2)
      @camera.pan(-143,0)
    else
      t = (i-375) / ~135.0
      view(10,~0.69,~10.8,~0.17+~0.48*t,~0.35+~0.15*t,~5.1+~3.0*t)

  -> title(i)
    if i < 120 || (i >= 690 && i < 817) || i >= 1100
      alpha = i < 120 ? ease((115-i) / ~19.0) : ease((i-1100) / ~22.0)
      alpha = ease((i-690) / ~19.0)*ease((816-i) / ~19.0) if i >= 690 && i < 817
      168.times ->(j)
        @ui.box(0,@ui.h-168+j,@ui.w,1,0x051a2900+(alpha*j*~1.25).round)
      @ui.text(61,@ui.h-134,"Tidelight",66,0xfff4d700+(alpha*255).round,2)
      line = i < 120 ? "LANTERN BAY" : "BUILT IN TUNGSTEN    /    TUREAL"
      line = "NIGHT MARKET" if i >= 690 && i < 817
      @ui.text(65,@ui.h-56,line,17,0x9de9d800+(alpha*255).round,1,3)

  -> step
    return if @paused || @tick >= @length*2
    if @tick % 2 == 0
      @frame = @tick / 2
      cue(@frame)
      @game.daylight(@sun)
      if @frame >= @length-30
        target = @volume*(@length-1-@frame) / 30
        @game.settings.adjust(0,target-@game.settings.levels[0])
    @time = @game.advance(~1.0 / 60)
    @game.animate(~1.0 / 60)
    @game.mix_audio(false)
    @tick += 1

  -> toggle(key)
    if key == 301
      @game.act(ccall("w_tu_down",340) || ccall("w_tu_down",344) ? "hold_time" : "timing")
      return
    if (@strata || @flight || @compare) && ![32,72,258].include?(key)
      @study.key(key)
      return
    case key
    when 32
      @paused = !@paused
    when 72
      @controls = !@controls
    when 258
      @study.toggle if @study != nil
    when 292
      @game.act("profile")
    when 293
      @game.act("detail")
    when 73
      @game.coast.graphics.change(6)
      @game.profiler.reset if @game.profiler != nil
    when 76
      @game.coast.graphics.change(5,2)
      @game.profiler.reset if @game.profiler != nil
    when 86,82,67,66
      row = [86,82,67,66].index(key)
      @game.coast.graphics.change(row)
      @game.profiler.reset if @game.profiler != nil

  -> guide
    g = @game.coast.graphics
    x = @ui.w-413
    y = @hud ? @ui.h-214 : 25
    @ui.panel(x,y,391,136)
    @ui.cap(x+16,y+15,@paused ? "PAUSED" : "TOUR",0xffcc70ff)
    @ui.text(x+121,y+13,g.enhanced ? "V   Enhanced" : "V   Standard",17,0xfff4d7ff,1)
    @ui.text(x+286,y+13,"F3   Stats",17,0xfff4d7ff)
    @ui.text(x+16,y+43,"R   Sea",17,g.enhanced && g.reflections ? 0x77e6d2ff : 0x93a5aaff,1)
    @ui.text(x+121,y+43,"C   Contact",17,g.enhanced && g.contact ? 0x77e6d2ff : 0x93a5aaff,1)
    @ui.text(x+286,y+43,"B   Bloom",17,g.enhanced && g.bloom ? 0x77e6d2ff : 0x93a5aaff,1)
    @ui.text(x+16,y+72,"L   Lamp shadows",17,g.local > 0 ? 0x77e6d2ff : 0x93a5aaff,1)
    @ui.text(x+170,y+72,"I   Bounce",17,g.enhanced && g.indirect ? 0x77e6d2ff : 0x93a5aaff,1)
    @ui.text(x+286,y+72,"F4   Detail",17,0xfff4d7ff)
    @ui.text(x+16,y+105,@paused ? "Space   Resume" : "Space   Pause",16,0xfff4d7ff)
    @ui.text(x+171,y+105,"H   Hide           Esc   Exit tour",16,0xfff4d7ff)
    if @study != nil
      @ui.box(x,y+136,391,36,0x0b2532f5)
      mode = @study.full ? "Full rebuild" : "Local update"
      event = @crossing ? "Next move" : "Next edit"
      if @landfall
        mode = @study.full ? "Off" : "On"
        event = "Grouping + storage"
      @ui.text(x+16,y+143,"Tab    [event]     /     [mode]",17,0xffcc70ff,1)

  -> draw(interactive)
    stats = @game.profiler
    stats.start(@game.session.mode == "edit") if stats != nil
    ccall("w_tu_begin",0x0d3444ff)
    t = @crossing && @frame < 360 ? (@frame%180) / ~30.0 : @time
    t = (@frame%270) / ~30.0 if @landfall || @wayfinder || @flight
    @game.scenery.animate(t) if @crossing || @landfall || @wayfinder || @flight
    frozen = (@compare || @loom) && @study.prepare(@paused)
    @game.coast.draw(t) if !frozen
    stats.motion_view if stats != nil
    raise "Graphics fallback" if !interactive && @game.coast.film_error != ""
    @game.hud.command(@hover,@time,false,false) if @hud && (!interactive || @controls)
    if @study == nil
      title(@frame)
    else
      if @strata
        @study.sample(!interactive || @controls)
      else
        @study.sample
      @study.draw if !interactive || @controls
    fade = @frame-(@length-30)
    @ui.box(0,0,@ui.w,@ui.h,(fade*255) / 29) if fade > 0
    guide() if interactive && @controls && fade < 0 && !@strata && !@wayfinder && !@flight && !@chartwork && !@passage && !@windward
    stats.draw if stats != nil

  -> play
    begin
      playback()
    ensure
      close()

  -> playback
    elapsed = ~0.0
    pad = Tureal:Gamepad.new
    step()
    while @tick < @length*2
      return false if ccall("w_tu_quit")
      return true if ccall("w_tu_key",256)
      @ui.read
      pad.sample(ccall("w_tu_gamepad",pad.device),ccall("w_tu_dt"),@ui.w,@ui.h)
      return true if pad.tap?("b")
      toggle(32) if pad.tap?("a") || pad.tap?("menu")
      toggle(72) if pad.tap?("x")
      toggle(258) if pad.tap?("y")
      @camera.width = @ui.w
      @camera.height = @ui.h
      keys = @sunbreak ? [32,72,258,48,49,50,51,52,67,86] : @breakers ? [32,72,258,48,49,50,51,52,68] : @focus ? [32,72,258,48,49,50,51,82,86] : @optics ? [32,72,258,48,49,50,51,52,53,85] : @lanterns ? [32,72,258,86,48,85,71,80] : @breeze ? [32,72,258,86,48] : @sunlight ? [32,72,258,48,49,50,86] : @headlands ? [32,72,258,48,49,50,51] : (@wayfinder || @chartwork || @passage || @windward) ? [32,72,258] : @strata ? [32,72,258,48,49,50,51,52,53,91,93,44,46,291] : [32,72,258,292,293,86,82,67,66,76,73]
      keys = [32,72,258,48,49,50,51,52,65,70,86] if @pulse
      keys = [32,72,258,48,49,50,51,52,86,82] if @stillwater
      toggle(301) if ccall("w_tu_key",301)
      keys.each ->(k)
        toggle(k) if ccall("w_tu_key",k)
      elapsed += [ccall("w_tu_dt"),~0.2].min if !@paused
      while elapsed >= ~1.0 / 60
        elapsed -= ~1.0 / 60
        step()
      @game.mix_audio(true) if @paused
      draw(true)
      ccall("w_tu_end")
    true

  -> record(video,sound)
    buffer = u8[1440*900*4]
    @game.record_audio(sound)
    file = File.open(video,"wb")
    begin
      @length.times ->(i)
        step()
        step()
        draw(false)
        raise "Readback failed" if !ccall("w_tu_read_rgba",buffer)
        ccall("w_tu_end")
        raise "Frame [i] truncated" if file.write(buffer) != buffer.size
    ensure
      file.close
      close()

  -> close
    @game.finish_audio
    @game.coast.scene.close
