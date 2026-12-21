use ../game/tour
GC.enable

-> shot(tour,tag)
  tour.draw(true)
  name = "build/strata-[tag].png"
  raise "Unable to capture" if !ccall("w_tu_capture",name)
  ccall("w_tu_end")
  File.binread(name)

raise "Window" if !ccall("w_tu_open","Strata",1440,900,true)
begin
  root = "build/strata-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"strata")
  s = tour.study
  begin
    views = []
    frames = [0,39,84,90,111,160,204,235,305,355,390,440,468,507]
    Tidelight:Strata.frames.times ->(i)
      tour.step
      tour.step
      if frames.include?(i)
        picture = shot(tour,i)
        views.push(s.view) if !views.include?(s.view)
        << "Frame [i] view [s.view] layers [s.grid.layers] static [s.fast] draws [s.calls]"
        raise "Wrong shader" if s.fast <= 0 || s.fast > s.calls
      else
        tour.draw(false)
        ccall("w_tu_end")
      if i == 111
        tour.toggle(32)
        tour.step
        raise "Not paused" if !tour.paused || tour.tick != (i+1)*2
        tour.toggle(72)
        original = shot(tour,"auto")
        tour.toggle(258)
        raise "General output" if shot(tour,"general") != original || s.fast != 0
        tour.toggle(258)
        raise "Static output" if shot(tour,"static") != original || s.fast <= 0
        tour.toggle(44)
        raise "Orbit control" if shot(tour,"yaw") == original || !s.manual
        tour.toggle(46)
        26.times -> tour.toggle(91)
        raise "Minimum layer" if s.grid.layers != 1 || shot(tour,"low") == original
        26.times -> tour.toggle(93)
        raise "Maximum layer" if s.grid.layers != 24 || shot(tour,"high") != original
        photos = []
        5.times ->(j)
          tour.toggle(49+j)
          raise "Channel [j]" if s.view != j
          photo = shot(tour,"view-[j]")
          raise "No change [j]" if photos.include?(photo)
          photos.push(photo)
        tour.toggle(48)
        tour.toggle(72)
        tour.toggle(32)
      raise "Stuck" if i > 111 && (s.manual || tour.paused)
    raise "Channels" if views != [0,1,2,3,4]
    raise "Player data" if File.directory?(root)
    << "PASS Strata 540 frames, orbit, layer limits, all views and matching general and static surfaces"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
