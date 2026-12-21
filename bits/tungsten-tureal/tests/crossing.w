use ../game/tour
GC.enable

-> shot(tour,label,controls)
  tour.toggle(72) if !controls
  tour.draw(true)
  path = "build/crossing-"+label+".png"
  raise "Capture failed" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  tour.toggle(72) if !controls
  File.binread(path)

raise "Window" if !ccall("w_tu_open","Glass Strait lighting study",1440,900,true)
begin
  root = "build/crossing-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"crossing")
  field = tour.study.field
  frames = {}
  updates = 0
  begin
    Tidelight:Crossing.frames.times ->(i)
      tour.step
      tour.step
      if i < 360 && i%15 == 0
        key = i%180
        pixels = shot(tour,"clean-[i]",false)
        if i < 180
          frames[key] = pixels
          raise "Reference mode" if !tour.study.full || field.scrolled
        else
          raise "Wrong policy" if tour.study.full
          raise "Mismatched camera move at [key]" if frames[key] != pixels
          updates += 1 if field.scrolled && field.updated_paths < field.path_count()
        shot(tour,"controls-[i]",true) if key == 90
      if [360,418,465,498].include?(i)
        shot(tour,"controls-[i]",true)
        raise "Expected skylight" if !field.extended || field.passes != 2
      if i == 325
        tour.toggle(258)
        raise "Toggle full" if !tour.study.full || field.scrolling
        tour.toggle(258)
        raise "Toggle scroll" if tour.study.full || !field.scrolling
    raise "No overlapping windows" if updates < 3
    raise "Tour end" if tour.tick != 1080
    raise "Study changed player data" if File.directory?(root)
    << "PASS Crossing [updates] grid moves, [frames.size] matched frames, controls, harbor skylight and private storage"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
