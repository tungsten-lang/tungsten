use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Breeze",1440,900,true)
begin
  root = "build/breeze-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"breeze")
  study = tour.study
  quick = argv().include?("--quick")
  selected = [32,90,131,213,231,278,337,389,421,456,496]
  begin
    Tidelight:Breeze.frames.times ->(i)
      tour.step
      tour.step
      if !quick || selected.include?(i) || selected.include?(i+1) || (i >= 186 && i <= 190)
        tour.draw(false)
        if selected.include?(i)
          raise "Capture" if !ccall("w_tu_capture","build/breeze-[i].png")
          << "Frame [i] draws [study.calls] of [study.moving], wipe [study.fraction]"
          raise "Automatic" if (i >= 103) != study.batched
          raise "Batching" if study.moving == 0 || (i >= 103) != (study.calls < study.moving)
        ccall("w_tu_end")
      if i == 188
        film = study.game.coast.film
        plane = film.view_snapshot[3]
        rgba = u8[1440*900*4]
        raise "Readback" if !ccall("w_tu_read_rgba",rgba)
        tour.toggle(32)
        tour.draw(true)
        ccall("w_tu_end")
        still = u8[1440*900*4]
        raise "Pause image" if !ccall("w_tu_read_rgba",still) || still != rgba
        tour.toggle(72)
        tour.step
        raise "Pause" if tour.tick != 378
        tour.toggle(258)
        [~0.0,~0.5,~1.0].each ->(f)
          tour.toggle(86)
          tour.draw(true)
          ccall("w_tu_end")
          raise "Frozen" if study.fraction != f || !study.batched || film.view_snapshot[3] != plane
        tour.toggle(72)
        tour.toggle(32)
      if i == 189
        raise "Resume" if study.batched || study.calls != study.moving
        tour.toggle(48)
    raise "Edits" if study.game.session.editor.past.size != 3 || study.game.scenery.foliage.plants != 1092
    app = study.game
    app.act("profile")
    app.act("flow")
    app.frame()
    app.frame("build/breeze-editor.png")
    raise "Missing overlay" if !app.profiler.flow || app.coast.film.motion_calls <= 0
    app.act("flow")
    app.frame()
    raise "Sticky overlay" if app.profiler.flow
    raise "Storage" if File.directory?(root)
    << "PASS Breeze, scripted and manual motion views, single and grouped draws, pause, caption toggle and editor inspection"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
