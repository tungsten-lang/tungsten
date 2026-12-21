use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Headlands",1440,900,true)
begin
  root = "build/headlands-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"headlands")
  h = tour.study
  begin
    tour.toggle(258)
    raise "Mode" if h.full
    tour.toggle(258)
    frames = {}
    costs = {}
    traces = {}
    Tidelight:Headlands.frames.times ->(i)
      f = i%270
      second = i >= 270
      clean = [0,30,65,89,90,132,156,179,180,197,237].include?(f)
      tour.step
      tour.step
      tour.toggle(72) if clean
      tour.toggle(48+f-9) if f >= 10 && f <= 12
      tour.toggle(48) if f == 13
      tour.draw(true)
      raise "Wrong lap" if h.full == second
      raise "No grouping [i]" if h.packed != (second && f < 90)
      raise "Channel" if f >= 10 && f <= 12 && h.channel != f-9
      counts = [h.camera_tris,h.mirror_tris,h.sun_tris,h.draws]
      if second
        counts.each_with_index ->(v,k)
          raise "Unexpected increase [i] [v]" if v > costs[f][k]
        raise "Too many draws" if f < 90 && h.draws*3 > costs[f][3]
      else
        costs[f] = counts
      if clean
        pixels = ByteArray.new(1440*900*4)
        raise "Capture" if !ccall("w_tu_read_rgba",pixels)
        if second
          raise "Frame mismatch [i]" if frames[f] != pixels
          changed = 0
          h.trace.size.times ->(id)
            a = traces[f][id]
            b = h.trace[id]
            raise "Added cell [id]" if (b & a) != b
            changed += 1 if a != b
          raise "No change [i]" if f >= 90 && changed == 0
        else
          frames[f] = pixels
          traces[f] = h.trace
      if [27,75,94,136,163,191,224,239].include?(f)
        << "Shot [i] [h.camera_tris] [h.mirror_tris] [h.sun_tris] [h.draws]"
        raise "Screenshot" if !ccall("w_tu_capture","build/headlands-[i].png")
      ccall("w_tu_end")
      tour.toggle(72) if clean
      if i == 25
        tour.toggle(32)
        tour.step
        raise "Pause" if tour.tick != 52 || !tour.paused
        tour.toggle(32)
    raise "Player data" if File.directory?(root)
    << "PASS Headlands 540 frames, 270 submission comparisons, 11 matched clean images and traced cell sets"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
