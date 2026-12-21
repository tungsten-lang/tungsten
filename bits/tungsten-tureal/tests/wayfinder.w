use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Wayfinder",1440,900,true)
begin
  root = "build/wayfinder-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"wayfinder")
  w = tour.study
  begin
    tour.toggle(258)
    raise "Preview switch" if w.full
    tour.toggle(258)
    frames = {}
    Tidelight:Wayfinder.frames.times ->(i)
      tour.step
      tour.step
      second = i >= 270
      frame = i%90
      clean = [0,20,34,35,45,66].include?(frame) && i%270 < 240
      tour.toggle(72) if clean
      tour.draw(true)
      raise "Wrong lap" if w.full == second
      if frame == 33
        raise "Not prepared [i]" if w.ready != second
      if frame == 34
        << "Cut [i] ready [w.ready] hit [w.hit] built [w.built] staged [w.prepared] cells [w.voxels] rays [w.rays]"
        raise "Wrong mode" if !w.arrival || w.hit != second
        if second
          raise "Unexpected rebuild" if w.voxels > 0 || w.rays > 0
        else
          raise "No work" if w.voxels == 0 || w.rays == 0
      if clean
        pixels = ByteArray.new(1440*900*4)
        raise "Readback" if !ccall("w_tu_read_rgba",pixels)
        if second
          raise "Different frame [i]" if frames[i-270] != pixels
        else
          frames[i] = pixels
      if [10,20,34,36,64].include?(frame)
        raise "Screenshot" if !ccall("w_tu_capture","build/wayfinder-[i].png")
      ccall("w_tu_end")
      tour.toggle(72) if clean
      if i == 25
        tour.toggle(32)
        tour.step
        raise "Pause" if tour.tick != 52 || !tour.paused
        tour.toggle(32)
    raise "Wrote player data" if File.directory?(root)
    << "PASS Wayfinder 540 frames, six cuts, controls and identical clean views across laps"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
