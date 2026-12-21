# Use the same time, full camera raster and first temporal sample.
# Only change the dimensions of the reflected camera. No overlays.
use ../game/tour
GC.enable

-> rms_error(reference,candidate) (u8[] u8[])
  sum = 0
  changed = 0
  peak = 0
  i = 0
  while i < reference.size
    d = reference[i]-candidate[i]
    if i%4 != 3
      sum += d*d
      peak = d.abs if d.abs > peak
      changed += 1 if d.abs > 8
    i += 1
  [Math.sqrt(sum / (1440*900*~3.0)),changed,peak]

-> capture(tour,slot,d)
  tour.draw(true)
  f = tour.study.game.coast.film
  pixels = ByteArray.new(1440*900*4)
  raise "Read" if !ccall("w_tu_read_rgba",pixels)
  raise "Capture" if !ccall("w_tu_capture","build/mirror-[slot]-[d].png")
  ccall("w_tu_end")
  raise "Moving reference" if !tour.paused || f.samples != 1 || f.mirror_width*d != 1440 || f.mirror_height*d != 900 || f.raster_width != 1440 || f.raster_height != 900
  pixels

raise "Device" if !ccall("w_tu_open","Mirror quality",1440,900,true)
begin
  root = "build/mirror-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"stillwater")
  tour.toggle(72)
  begin
    [156,268,455,627].each ->(i)
      while tour.tick < 2*(i+1)
        tour.step
      tour.toggle(32)
      tour.draw(true)
      ccall("w_tu_end")
      tour.toggle(258) if tour.study.split
      # Start each measurement from the same history state, including
      # when the scripted camera was already at full resolution.
      film = tour.study.game.coast.film
      while tour.study.divisor != 1
        tour.toggle(82)
        tour.draw(true)
        ccall("w_tu_end")
      film.reset_history
      reference = capture(tour,i,1)
      [4,2,1].each ->(d)
        tour.toggle(82)
        pixels = capture(tour,i,d)
        if d == 1
          raise "Full resolution did not restore" if pixels != reference
        else
          delta = rms_error(reference,pixels)
          << "Error [i] [d] [delta.join(" ")]"
      tour.toggle(48)
      tour.toggle(32)
    film = tour.study.game.coast.film
    raise "Resolution" if film.automatic? || film.reserved_bytes != 0
    # Odd dimensions must round up independently on both axes.
    film.mirror_scale(4)
    film.resize(721,451)
    raise "Rounded target" if film.mirror_width != 181 || film.mirror_height != 113
    film.render_scale(-1)
    film.reserve_targets(512)
    22.times -> film.frame_time(~45.0,2)
    film.resize(721,451)
    raise "Over budget" if film.reserved_bytes != 0 || film.target_hits != 0 || film.raster_width >= 721
    << "PASS Three reflection sizes, exact restoration, odd dimensions and tight reserve"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
