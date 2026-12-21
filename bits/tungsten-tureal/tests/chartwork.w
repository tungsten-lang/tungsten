use ../game/tour
GC.enable

-> sample(tour,i,save)
  tour.draw(false)
  if save
    raise "Capture [i]" if !ccall("w_tu_capture","build/chartwork-[i].png")
  frames = tour.study.game.coast.film.view_snapshot
  raise "Missing render [i]" if frames.include?(nil)
  ccall("w_tu_end")
  frames

raise "Window" if !ccall("w_tu_open","Chartwork",1440,900,true)
begin
  root = "build/chartwork-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"chartwork")
  reference = Tidelight:CoastalTour.new("assets",root,true,nil,"chartwork")
  reference.toggle(258)
  study = tour.study
  e = study.game.session.editor
  begin
    raise "Modes" if study.full || !reference.study.full
    commits = 0
    board = ""
    Tidelight:Chartwork.frames.times ->(i)
      2.times ->(k)
        tour.step
        reference.step
      if i == 28
        tour.toggle(32)
        tour.step
        raise "Pause" if !tour.paused || tour.tick != 2*(i+1)
        tour.toggle(32)
      event = commits != study.commits
      if event
        commits = study.commits
        raise "Geometry" if e.level.encode != reference.study.game.session.level.encode
        raise "Partial map" if commits <= 5 && study.rows >= reference.study.rows
        raise "Upload" if study.water > 0 && study.water >= reference.study.water
        board = e.level.encode if commits == 5
        raise "Undo" if commits == 6 && board == e.level.encode
        raise "Redo" if commits == 7 && board != e.level.encode
        << "Edit [commits] tiles [study.changes] rows [study.rows] coast [study.water] of [reference.study.water]"
      if event || [0,40,51,74,135,162,225,251,310,351,391,428,465,500,539].include?(i)
        a = sample(tour,i,true)
        b = sample(reference,i,false)
        a.each_with_index ->(plane,j)
          raise "Render mismatch [i] plane [j]" if plane != b[j]
    raise "Missing edit" if commits != 7 || e.past.size != 5 || e.future.size != 0
    raise "Player data" if File.directory?(root)
    << "PASS preview, five strokes, undo, redo and matching HDR, motion and resolved samples"
  ensure
    tour.close
    reference.close
ensure
  ccall("w_tu_close")
