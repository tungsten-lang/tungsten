use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Passage",1440,900,true)
begin
  root = "build/passage-tour-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"passage")
  s = tour.study
  v = s.voyage
  begin
    Tidelight:Passage.frames.times ->(i)
      tour.step
      tour.step
      if i == 313
        tour.toggle(32)
        tour.step
        raise "Pause" if tour.tick != (i+1)*2
        tour.toggle(32)
        tour.toggle(258)
        raise "Map" if !s.wide
      tour.toggle(258) if i == 406
      tour.draw(false)
      if [0,36,90,143,172,201,273,325,405,471,691,739,804,929,991,1129,1164].include?(i)
        raise "Screenshot" if !ccall("w_tu_capture","build/passage-[i].png")
      ccall("w_tu_end")
    raise "Proof" if v.log.join(" ") != File.read("tests/bell.route").strip
    raise "Crew" if v.status != "won" || v.rescued != 1 || v.lit != 2 || v.day != 7
    raise "Storage" if File.directory?(root)
    << "PASS Passage, 1200 frames, chart and crew cameras, pause, private session and winning course"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
