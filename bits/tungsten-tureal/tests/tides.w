use ../game/tour
GC.enable

present = argv().include?("--present")
stages = argv().include?("--stages")
trace = argv().include?("--trace")
queues = argv().include?("--queues")
adaptive = argv().include?("--adaptive")
legacy = argv().include?("--legacy")
fast = argv().include?("--fast")
automatic = adaptive || legacy || fast
raise "Select a single resolution policy with --queues" if automatic && (!queues || (adaptive && legacy) || (fast && (adaptive || legacy)))
raise "Use --queues with --trace" if queues && !trace
raise "Measure the complete crossing" if (present || stages) && argv().include?("--quick")
raise "Separate presentation and stage clocks" if (stages && present) || (trace && !present)
timed = present || stages
raise "Device" if !ccall("w_tu_open","Tides",1440,900,!present)
begin
  root = "build/tides-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"tides")
  study = tour.study
  v = study.voyage
  coast = study.game.coast
  coast.graphics.change(10,fast ? 2 : 1) if automatic
  quick = argv().include?("--quick")
  clocks = []
  study.game.record_audio(root+".wav") if timed
  selected = [30,114,176,230,269,351,404,458,541,589,631,717,754,822,863]
  begin
    Tidelight:Tides.frames.times ->(i)
      if timed
        film = coast.film
        if film != nil && automatic
          film.frame_time(legacy ? ccall("w_tu_dt")*1000 : ccall("w_tu_interval_ms"),legacy ? -1 : ccall("w_tu_backlog"))
        film.timings = [] if stages && film != nil
        start = ccall("w_tu_time")
        cpu = ccall("w_tu_thread_time")
      tour.step
      tour.step
      next if quick && !selected.include?(i)
      stepped = ccall("w_tu_time") if stages || trace
      tour.draw(false)
      submitted = ccall("w_tu_time") if trace
      raise "Memory limit" if coast.tides.reserve.bytes > coast.tides.reserve.limit
      if !timed && selected.include?(i)
        raise "Capture" if !ccall("w_tu_capture","build/tides-[i].png")
        << "Frame [i] day [v.day] high [v.high?()] AP [v.ap] lit [v.lit] rescued [v.rescued] hits [study.hits] restored [study.restored] bytes [coast.tides.reserve.bytes]"
      ccall("w_tu_end")
      if timed
        finish = ccall("w_tu_time")
        work = (ccall("w_tu_thread_time")-cpu)*1000
        row = [i,v.day,(finish-start)*1000,work,coast.tides.reserve.bytes]
        if trace
          row.push((stepped-start)*1000)
          row.push((submitted-stepped)*1000)
          row.push((finish-submitted)*1000)
          if queues
            row.push(ccall("w_tu_flush_ms"))
            row.push(ccall("w_tu_throttle_ms"))
            row.push(ccall("w_tu_present_ms"))
            row.push(ccall("w_tu_backlog"))
            row.push(coast.film.percent)
            raise "Incomplete renderer" if coast.film_error != "" || !coast.film.temporal
        if stages
          # The first draw creates the film. No per-pass fences yet.
          next if film == nil
          raise "Missing pass" if film.timings.size != 5
          prior = start
          ([stepped]+film.timings+[finish]).each ->(mark)
            row.push((mark-prior)*1000)
            prior = mark
        clocks.push(row)
      elsif i == 351
        tour.toggle(32)
        tour.toggle(258)
        tour.step
        raise "Pause" if tour.tick != 704 || !study.wide || !tour.paused
        tour.toggle(258)
        tour.toggle(32)
    raise "Expedition" if v.status != "won" || v.rescued != 2 || v.lit != 2 || v.day != 7
    raise "Script" if v.log.join(" ") != File.read("tests/saltglass.route").strip
    raise "No terrain reuse" if study.hits == 0 || study.restored == 0
    kind = trace ? "Window" : (stages ? "Stage" : "Sail")
    clocks.each ->(entry) << "[kind] [entry.join(" ")]"
    << "PASS Tides 23 orders, both crews home, [study.hits] uploads reused, [study.restored] triangles"
  ensure
    tour.close
  raise "Tour wrote player files" if File.directory?(root)
ensure
  ccall("w_tu_close")
