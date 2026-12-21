use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Windward",1440,900,true)
begin
  root = "build/windward-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"windward")
  study = tour.study
  plants = study.game.scenery.foliage
  start = plants.plants
  quick = argv().include?("--quick")
  hits = 0
  writes = 0
  selected = [0,52,74,144,188,251,282,330,380,410,456,496,530,577,608,660,686]
  begin
    Tidelight:Windward.frames.times ->(i)
      tour.step
      tour.step
      if i == 297 || i == 317
        tour.toggle(258)
        raise "Buffer toggle" if study.cached != (i == 317)
      if i == 502
        tour.toggle(32)
        tour.step
        tour.toggle(32)
        raise "Pause" if tour.tick != 1006
      if !quick || selected.include?(i) || i == 301
        tour.draw(false)
        hits += study.hits
        writes += study.writes
        if selected.include?(i)
          raise "Capture" if !ccall("w_tu_capture","build/windward-[i].png")
        ccall("w_tu_end")
    raise "History" if study.commits != 3 || study.game.session.editor.past.size != 3
    raise "No planting" if plants.plants <= start || hits == 0 || writes == 0
    raise "Storage" if File.directory?(root)
    << "PASS Windward, [start] to [plants.plants] plants, three strokes, [hits] reuses and [writes] writes"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
