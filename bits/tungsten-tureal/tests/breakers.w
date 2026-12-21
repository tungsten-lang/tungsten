use ../game/tour
GC.enable

raise "Device" if !ccall("w_tu_open","Breakers",1440,900,true)
begin
  root = "build/breakers-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"breakers")
  study = tour.study
  app = study.game
  scene = app.coast.scene
  selected = [24,93,157,207,266,333,388,451,514,571,628,679]
  quick = argv().include?("--quick")
  begin
    Tidelight:Breakers.frames.times ->(i)
      tour.step
      tour.step
      next if quick && !selected.include?(i)
      tour.draw(false)
      if selected.include?(i)
        raise "Preset" if study.preset != [1,2,4,3][i / 180]
        raise "Counter" if study.hidden == nil || study.hidden <= 0 || study.hidden > 100
        raise "Capture" if !ccall("w_tu_capture","build/breakers-[i].png")
        << "Frame [i] preset [study.preset] split [study.fraction] hidden [study.hidden] triangles [scene.submitted] calls [scene.calls]"
      ccall("w_tu_end")
      if i == 451
        tour.toggle(32)
        tour.step
        raise "Pause" if tour.tick != 904 || !tour.paused
        n = app.coast.film.samples
        tour.draw(true)
        ccall("w_tu_end")
        raise "History" if n != app.coast.film.samples
        tour.toggle(258)
        tour.toggle(50)
        tour.toggle(68)
        tour.draw(true)
        ccall("w_tu_end")
        raise "Manual" if study.fraction > 0 || study.preset != 2 || study.hidden != 0 || scene.late_backdrop
        tour.toggle(48)
        tour.draw(true)
        ccall("w_tu_end")
        raise "Restore" if study.preset != 4 || study.fraction == 0 || !scene.late_backdrop
        tour.toggle(32)
    raise "Edited chart" if app.session.editor.dirty? || app.session.editor.past.size != 0
  ensure
    tour.close
  raise "Tour touched storage" if File.directory?(root)
  << "PASS Breakers four presets, split, live depth counter, pause and reset"
  game = Tidelight:App.new("assets",root,true)
  game.act("map10")
  game.act("atlas")
  game.frame("build/breakers-atlas.png")
  game.act("atlas")
  game.frame("build/breakers-play.png")
  File.read("tests/breakers.route").strip.split(" ").each_with_index ->(order,i)
    game.order(order.to_i)
    game.animate(~2.0)
    raise "Missed order [i]" if game.session.voyage.log.size != i+1
    game.frame()
  raise "Mission" if game.session.voyage.status != "won" || game.session.records[10] == nil
  game.act("watch10")
  game.act("seek14")
  raise "Playback" if game.session.level.sea.encode != "2 3 3 3 0"
  game.act("stop_replay")
  Tidelight:Breakers.editor(game)
  raise "Tide table" if !game.hud.calendar || !game.hud.waves
  game.frame("build/breakers-editor.png")
  game.coast.scene.close
  << "PASS Breakers atlas, 24 orders, saved victory, replay and wave editor"
ensure
  ccall("w_tu_close")
