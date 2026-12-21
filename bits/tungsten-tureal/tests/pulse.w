use ../game/tour
GC.enable

-> pulse_frame(tour,name)
  tour.draw(true)
  pixels = ByteArray.new(1440*900*4)
  raise "Pixels" if !ccall("w_tu_read_rgba",pixels)
  raise "Capture" if !ccall("w_tu_capture","build/pulse-[name].png")
  ccall("w_tu_end")
  pixels

-> check_pulse(tour,root)
  p = tour.study
  game = p.game
  quick = argv().include?("--quick")
  selected = [22,87,157,204,267,339,388,449,516,561,623,680]
  begin
    Tidelight:Pulse.frames.times ->(i)
      tour.step
      tour.step
      next if quick && !selected.include?(i)
      if selected.include?(i)
        pixels = pulse_frame(tour,i)
        f = game.coast.film
        scale = [100,67,75,83][i / 180]
        raise "Scale [i]" if !f.temporal || f.percent != scale || f.raster_width != (1440*scale+50) / 100 || f.raster_height != 9*scale
        raise "Display [i]" if f.width != 1440 || f.height != 900 || p.shot != i / 180 || p.lenses != (p.shot == 1 || p.shot == 2)
        raise "History [i]" if !quick && f.samples != 9
        << "Frame [i] scale [scale] raster [f.raster_width] [f.raster_height] samples [f.samples] objects [f.moving] draws [f.motion_calls]"
      else
        tour.draw(false)
        ccall("w_tu_end")
      raise "Graphics" if game.coast.film_error != ""
      if i == 680
        tour.toggle(32)
        tour.step
        n = f.samples
        raise "Hold" if tour.tick != 1362 || pixels != pulse_frame(tour,"still") || f.samples != n
        tour.toggle(258)
        detail = pulse_frame(tour,"detail")
        raise "Detail" if !p.lenses || detail == pixels || f.samples != n
        tour.toggle(86)
        raise "Velocity" if detail == pulse_frame(tour,"flow") || !p.flow || f.samples != n
        [49,50,51,52,65,70,48].each_with_index ->(k,j)
          tour.toggle(k)
          pulse_frame(tour,"scale-[j]")
          raise "Override" if f.percent != [100,83,75,67,100,100,83][j] || f.scale_mode != [100,83,75,67,0,-1,83][j]
        raise "Restore" if p.lenses || p.flow
        tour.toggle(32)
    raise "Draft" if game.session.editor.dirty?
    << "PASS Pulse four scales, full output, pause, scaled loupes, motion, manual and Auto"
    game.act("timing")
    125.times ->(i) game.frame()
    trace = game.profiler.timeline.trace
    raise "History rollover" if trace.frames.size != 120 || !trace.peak.offscreen || trace.peak.pending != -1
    game.act("hold_time")
    index = trace.frames.last.index
    game.frame("build/pulse-editor.png")
    raise "Hold" if !trace.held || trace.frames.last.index != index
    game.act("hold_time")
    game.frame()
    raise "Resume" if trace.held || trace.frames.last.index != index+1
    game.act("profile")
    game.frame()
    raise "Stats" if game.profiler.timeline != nil
    game.act("timing")
    game.act("grid")
    game.frame()
    raise "Grid" if game.profiler.grid == nil || game.profiler.timeline != nil
    game.act("timing")
    game.act("timing")
    raise "Close" if game.profiler != nil
    << "PASS live timeline, hold, resume, peak, grid and stats"
  ensure
    tour.close
  raise "Storage" if File.directory?(root)

window = argv().include?("--window")
raise "Device" if !ccall("w_tu_open","Pulse",1440,900,!window)
begin
  root = "build/pulse-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"pulse")
  p = tour.study
  game = p.game
  if window
    begin
      tour.toggle(301)
      tour.toggle(70)
      155.times ->(i)
        tour.step
        tour.step
        tour.draw(true)
        if i == 154
          trace = game.profiler.timeline.trace
          raise "Window history" if trace.frames.size != 120 || trace.peak.offscreen || game.coast.film.scale_mode != -1
          raise "Timeline" if !ccall("w_tu_capture","build/pulse-window.png")
          << "PASS Window [trace.frames.size] recorded, [trace.queued] pending, [trace.misses] late, [game.coast.film.percent]%"
        ccall("w_tu_end")
    ensure
      tour.close
  else
    check_pulse(tour,root)
ensure
  ccall("w_tu_close")
