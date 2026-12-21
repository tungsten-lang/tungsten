use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Landfall",1440,900,true)
begin
  root = "build/landfall-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"landfall")
  study = tour.study
  s = study.stream
  begin
    tour.toggle(258)
    raise "Enable" if study.full || s.reserve.limit == 0
    tour.toggle(258)
    raise "Disable" if !study.full || s.reserve.limit != 0
    shots = {}
    Tidelight:Landfall.frames.times ->(i)
      tour.step
      tour.step
      clean = [0,38,58].include?(i%90)
      tour.toggle(72) if clean
      tour.draw(true)
      raise "Unexpected mode" if study.full != (i < 270)
      raise "Memory" if s.reserve.bytes > s.reserve.limit
      if clean || [1,124,181,193,271,336,451,511].include?(i)
        path = "build/landfall-[i].png"
        raise "Capture" if !ccall("w_tu_capture",path)
        if clean
          if i < 270
            shots[i] = File.binread(path)
          else
            same = shots[i-270] == File.binread(path)
            raise "Comparison [i]" if same != (i != 450)
      ccall("w_tu_end")
      tour.toggle(72) if clean
      if i%90 == 0
        << "[i] built [study.built] restored [study.reused] remaining [s.pending.size]"
        << "Arrival [i] restored [study.restored] traced [study.rays] binds [study.binds] draws [study.calls]"
        raise "Expected individual draws" if i < 270 && study.binds != study.calls
        raise "No material reuse" if [270,360].include?(i) && (study.binds <= 0 || study.binds >= study.calls)
        raise "Rebound on restore" if i == 450 && (study.binds != 0 || study.calls != 0)
        raise "Unexpected grid reuse" if study.restored != (i == 450)
        raise "Ray budget" if study.rays != (i == 450 ? 0 : 884736)
        raise "Cold arrival" if i == 180 && (s.pending.size == 0 || study.reused != 0)
        raise "Missed first frame" if i == 450 && (study.ready != 1 || study.reused == 0 || study.built > 0)
      if i%90 == 89
        << "[i] first ready frame [study.ready] built [study.built] restored [study.reused]"
        raise "Never ready" if study.ready == 0
    raise "Player data" if File.directory?(root)
    << "PASS two laps, arrival detail, identical settled pixels, storage control and private chart"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
