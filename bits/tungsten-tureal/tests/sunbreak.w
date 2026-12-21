use ../game/tour
GC.enable

-> capture_sunbreak(tour,name)
  tour.draw(true)
  pixels = ByteArray.new(1440*900*4)
  raise "Read" if !ccall("w_tu_read_rgba",pixels)
  raise "Write" if !ccall("w_tu_capture","build/sunbreak-[name].png")
  ccall("w_tu_end")
  pixels

raise "Device" if !ccall("w_tu_open","Sunbreak",1440,900,true)
begin
  root = "build/sunbreak-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"sunbreak")
  study = tour.study
  app = study.game
  s = app.coast.scene
  quick = argv().include?("--quick")
  selected = [18,84,156,199,268,332,392,455,520,558,627,692]
  begin
    Tidelight:Sunbreak.frames.times ->(i)
      tour.step
      tour.step
      next if quick && !selected.include?(i)
      if selected.include?(i)
        shown = capture_sunbreak(tour,i)
        raise "Profile" if study.preset != [2,1,3,4][i / 180] || study.split != (i / 180 == 1)
        raise "Lighting" if s.irradiance.passes != 2 || s.sun_radius <= 0 || s.clouds == nil || !app.coast.film.temporal
        << "Frame [i] preset [study.preset] split [study.split] triangles [s.submitted] calls [s.calls] paths [s.irradiance.updated_paths]"
      else
        tour.draw(false)
        ccall("w_tu_end")
      if i == 455
        tour.toggle(32)
        tour.step
        n = app.coast.film.samples
        paused = capture_sunbreak(tour,"paused")
        raise "Pause" if !tour.paused || tour.tick != 912 || app.coast.film.samples != n || shown != paused
        tour.toggle(86)
        mask = capture_sunbreak(tour,"mask")
        raise "Mask" if mask == paused || s.channel_view != 9
        tour.toggle(86)
        tour.toggle(67)
        clear = capture_sunbreak(tour,"clear")
        raise "Clear" if s.clouds != nil || clear == paused
        tour.toggle(49)
        tour.toggle(258)
        capture_sunbreak(tour,"split")
        raise "Split" if !study.split || s.sun_boundary != 720 || study.preset != 1
        tour.toggle(48)
        capture_sunbreak(tour,"restore")
        raise "Auto" if study.preset != 3 || study.split || study.mask
        tour.toggle(32)
    raise "Tour changed the chart" if app.session.editor.dirty?
  ensure
    tour.close
  raise "Storage" if File.directory?(root)
  << "PASS Sunbreak 4 skies, shadow split, transmission view, pause, clear and restore"
  game = Tidelight:App.new("assets",root,true)
  game.act("map11")
  game.act("atlas")
  game.frame("build/sunbreak-atlas.png")
  game.act("atlas")
  game.frame("build/sunbreak-play.png")
  File.read("tests/sunbreak.route").strip.split(" ").each_with_index ->(n,j)
    game.order(n.to_i)
    game.animate(~2.0)
    raise "Order [j]" if game.session.voyage.log.size != j+1
    game.frame()
  raise "Mission" if game.session.voyage.status != "won" || game.session.records[11] == nil
  game.act("watch11")
  game.act("seek17")
  raise "Replay" if game.session.level.weather.encode != "2 3 3 3 5"
  game.act("stop_replay")
  Tidelight:Sunbreak.editor(game)
  coast = game.coast
  scene = coast.scene
  editor = game.session.editor
  game.frame("build/sunbreak-editor.png")
  raise "Panel" if !game.hud.clouds || game.hud.waves
  state = editor.level.encode
  writes = scene.mesh.patch_stats
  game.act("sky3")
  ["cloud+0","cloud-1","cloud+2","cloud-3","cloud-4"].each ->(action) game.act(action)
  raise "Fields" if editor.level.weather.values != [7,5,5,3,5]
  raise "Upload" if scene.mesh.patch_stats != writes
  game.act("sky0")
  raise "Clear" if scene.clouds != nil
  game.act("undo")
  raise "Undo" if scene.clouds == nil || editor.level.weather.values != [7,5,5,3,5]
  game.act("redo")
  raise "Redo" if editor.level.weather != nil
  game.act("sky2")
  raise "Reset" if editor.level.encode != state
  game.act("save")
  game.act("sky4")
  game.act("recover")
  raise "Recovery" if editor.level.weather.encode != "7 1 5 5 5"
  game.act("open")
  raise "Reopen" if editor.level.encode != state
  game.act("calendar")
  game.act("clouds")
  game.act("waves")
  raise "Waves" if !game.hud.waves || game.hud.clouds
  game.act("test")
  raise "Playtest" if game.session.mode != "test" || game.session.level.encode != state
  game.frame()
  scene.close
  << "PASS Sunbreak atlas, 31 orders, victory, replay, weather controls, chart history, recovery and playtest"
ensure
  ccall("w_tu_close")
