use ../game/tour
GC.enable

-> shot(tour,i,save)
  tour.draw(false)
  if save
    raise "Capture" if !ccall("w_tu_capture","build/regatta-[i].png")
  planes = tour.study.game.coast.film.view_snapshot
  raise "Missing planes" if planes.include?(nil)
  ccall("w_tu_end")
  planes

raise "Window" if !ccall("w_tu_open","Regatta",1440,900,true)
begin
  root = "build/regatta-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"regatta")
  other = Tidelight:CoastalTour.new("assets",root,true,nil,"regatta")
  other.toggle(258)
  begin
    study = tour.study
    session = study.game.session
    ed = session.editor
    previous = ed.level.encode
    checks = 0
    Tidelight:Regatta.frames.times ->(i)
      2.times ->(k)
        tour.step
        other.step
      if i == 28
        tour.toggle(32)
        tour.step
        raise "Pause" if tour.tick != 58
        tour.toggle(32)
      if [0,36,62,70,94,136,160,170,192,250,265,270,290,300,384,401,444,480,507,539].include?(i) || (i >= 300 && i < 381 && i%9 == 8)
        a = shot(tour,i,true)
        b = shot(other,i,false)
        a.each_with_index ->(plane,j)
          raise "Difference [i] plane [j]" if plane != b[j]
        raise "Chart [i]" if ed.level.encode != other.study.game.session.editor.level.encode || ed.past.size != study.edits
        checks += 1
    raise "Unwanted save" if File.directory?(root)
    raise "Unexpected layout" if study.edits != 4 || study.added <= 10 || ed.level.props.size != 30+study.added
    raise "Writes" if study.moved != 5 || study.writes != 5 || other.study.writes != 9*ed.level.props.size
    << "PASS [checks] matching frames, [study.added] new objects, [study.writes] vs [other.study.writes] terrain placement updates"
    saved = ed.level.encode
    4.times -> ed.undo
    raise "History" if ed.level.encode != previous
    4.times -> ed.redo
    raise "Redo" if ed.level.encode != saved
    raise "Playtest" if !session.test
    File.read("tests/windward.route").strip.split(" ").each ->(order)
      raise "Move [order]" if !session.order(order.to_i)
    raise "Unwinnable" if session.voyage.status != "won"
    path = session.export_chart
    raise "Replay" if Tidelight:Replay.win(path+"/solution.sav",saved) == nil || File.read(path+"/chart.isle") != saved
    << "PASS undo, redo, victory, chart and solution export"
    << "Export [path]"
  ensure
    tour.close
    other.close
ensure
  ccall("w_tu_close")
