use ../game/tour
GC.enable

-> shot(tour,name)
  tour.draw(true)
  frame = ByteArray.new(1440*900*4)
  raise "Read" if !ccall("w_tu_read_rgba",frame)
  raise "Capture" if !ccall("w_tu_capture","build/stillwater-[name].png")
  ccall("w_tu_end")
  frame

# Short, optionally fenced run for platform bring-up. Use the same route
# and editor assertions as the full graphics test. Only skip idle draws.
-> profile_water(game)
  game.frame()
  game.coast.settle
  film = game.coast.film
  raise "Film unavailable" if film == nil || game.coast.film_error != ""
  fenced = argv().include?("--fence")
  scene = game.coast.scene
  header = "Water sample wall_ms render_thread_ms"
  header += " setup_ms prepare_local_ms sun_ms indirect_ms reflection_ms scene_ms air_ms temporal_ms finish_ms" if fenced
  << header
  48.times ->(i)
    scene.depth_timings = [] if fenced
    film.timings = [] if fenced
    cpu = ccall("w_tu_thread_time")
    start = ccall("w_tu_fence_time")
    game.frame()
    done = ccall("w_tu_fence_time")
    work = (ccall("w_tu_thread_time")-cpu)*1000
    row = "Water [i] [(done-start)*1000] [work]"
    if fenced
      prior = start
      scene.depth_timings.each ->(tick)
        row += " [(tick-prior)*1000]"
        prior = tick
      film.timings.each ->(tick)
        row += " [(tick-prior)*1000]"
        prior = tick
      row += " [(done-prior)*1000]"
    << row
  film.timings = nil
  scene.depth_timings = nil

raise "Device" if !ccall("w_tu_open","Stillwater",1440,900,true)
begin
  root = "build/stillwater-"+Random.uuid.to_s
  compact = argv().include?("--portable")
  if !compact
    tour = Tidelight:CoastalTour.new("assets",root,true,nil,"stillwater")
    study = tour.study
    app = study.game
    quick = argv().include?("--quick")
    selected = [18,84,156,199,268,332,392,455,520,558,627,671]
    begin
      Tidelight:Stillwater.frames.times ->(i)
        tour.step
        tour.step
        next if quick && !selected.include?(i)
        if selected.include?(i)
          shown = shot(tour,i)
          f = app.coast.film
          d = [2,1,4,2][i / 180]
          raise "Finish" if study.finish != [1,2,3,1][i / 180] || study.split != (i / 180 == 1)
          raise "Size" if f.mirror_width != 1440 / d || f.mirror_height != 900 / d || f.raster_width != 1440
          raise "History" if !f.temporal || f.reflected == 0 || (!quick && f.samples != 9)
          << "Frame [i] finish [study.finish] mirror [f.mirror_width] [f.mirror_height] triangles [f.reflected] draws [f.mirror_calls]"
        else
          tour.draw(false)
          ccall("w_tu_end")
        raise "Graphics" if app.coast.film_error != ""
        if i == 671
          tour.toggle(32)
          tour.step
          n = f.samples
          raise "Pause" if !tour.paused || tour.tick != 1344 || shot(tour,"held") != shown || f.samples != n
          tour.toggle(86)
          raise "Source" if shot(tour,"source") == shown || f.samples != n
          tour.toggle(86)
          raise "History changed" if shot(tour,"restored") != shown
          tour.toggle(258)
          raise "Split" if shot(tour,"split") == shown || !study.split
          tour.toggle(258)
          [1,4,2].each ->(divisor)
            tour.toggle(82)
            shot(tour,"scale-[divisor]")
            raise "Scale" if f.mirror_divisor != divisor || f.mirror_width != 1440 / divisor
          prior = nil
          4.times ->(k)
            tour.toggle(49+k)
            pixels = shot(tour,"finish-[k]")
            raise "Unchanged water" if prior == pixels || study.finish != k
            prior = pixels
          tour.toggle(48)
          shot(tour,"auto")
          raise "Reset" if study.finish != 1 || study.split || study.source || f.mirror_divisor != 2
          tour.toggle(32)
      raise "Draft" if app.session.editor.dirty?
    ensure
      tour.close
    raise "Storage" if File.directory?(root)
    << "PASS Stillwater four finishes, source view, pause, restore, split and three reflection sizes"
  game = Tidelight:App.new("assets",root,true)
  game.act("map12")
  game.act("atlas")
  game.frame("build/stillwater-atlas.png")
  game.act("atlas")
  game.frame("build/stillwater-play.png")
  raise "Renderer fallback" if game.coast.film_error != ""
  profile_water(game) if argv().include?("--profile")
  File.read("tests/stillwater.route").strip.split(" ").each_with_index ->(n,j)
    game.order(n.to_i)
    game.animate(~2.0)
    raise "Order [j]" if game.session.voyage.log.size != j+1
    game.frame() if !compact
  raise "Victory" if game.session.voyage.status != "won" || game.session.records[12] == nil
  game.frame("build/stillwater-win.png")
  game.act("watch12")
  game.act("seek17")
  raise "Replay" if game.session.level.sea.finish != 1 || game.session.level.weather == nil
  game.act("stop_replay")
  Tidelight:Stillwater.editor(game)
  scene = game.coast.scene
  e = game.session.editor
  game.frame("build/stillwater-editor.png")
  raise "Panel" if !game.hud.waves || game.hud.clouds
  state = e.level.encode
  writes = scene.mesh.patch_stats
  game.act("swell+5")
  raise "Finish" if e.level.sea.finish != 2 || scene.mesh.patch_stats != writes
  game.act("undo")
  raise "Undo" if e.level.encode != state
  game.act("redo")
  raise "Redo" if e.level.sea.finish != 2
  game.act("swell-5")
  game.act("save")
  game.act("preset3")
  game.act("recover")
  raise "Recovery" if e.level.sea.finish != 0
  game.act("open")
  raise "Open" if e.level.encode != state
  game.act("test")
  raise "Playtest" if game.session.mode != "test" || game.session.level.encode != state
  game.frame()
  scene.close
  << "PASS Stillwater atlas, victory, replay, finish controls, undo, redo, save, recovery and playtest"
ensure
  ccall("w_tu_close")
