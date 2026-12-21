use ../game/tour
GC.enable

-> shot(tour,key,name)
  tour.toggle(key)
  tour.draw(true)
  pixels = ByteArray.new(1440*900*4)
  raise "Capture [name]" if !ccall("w_tu_read_rgba",pixels) || !ccall("w_tu_capture","build/sunlight-[name].png")
  ccall("w_tu_end")
  pixels

# Screen-space effects can spread across the divider. Compare the two
# complete views against the split well outside the bloom kernel.
-> compare(a,b,c,d) (u8[] u8[] u8[] i64) i64
  i = 0
  matched = 0
  wrong = 0
  while i < 1440*900*4
    x = (i / 4)%1440
    if (x < d-100 || x > d+100) && (a[i]-b[i]).abs > 4
      expected = x < d ? a[i] : b[i]
      if (expected-c[i]).abs <= 1
        matched += 1
      else
        wrong += 1
    i += 4
  raise "Split mismatch [matched] [wrong]" if matched < 5000 || wrong*100 > matched
  matched

raise "Window" if !ccall("w_tu_open","Sunlight",1440,900,true)
begin
  root = "build/sunlight-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"sunlight")
  study = tour.study
  begin
    Tidelight:Sunlight.frames.times ->(i)
      tour.step
      tour.step
      if i%180 == 90
        tour.toggle(32)
        tour.step
        raise "Pause" if !tour.paused || tour.tick != 2*(i+1)
        tour.toggle(72)
        fixed = shot(tour,50,"fixed-[i]")
        soft = shot(tour,49,"soft-[i]")
        split = shot(tour,48,"clean-[i]")
        n = compare(fixed,soft,split,study.divider)
        mask = shot(tour,86,"visibility-[i]")
        raise "Diagnostic" if !study.mask || mask == split
        tour.toggle(86)
        tour.toggle(72)
        tour.toggle(32)
        << "Compared [n] changed channels in shot [i]"
      tour.draw(true)
      raise "Indexing [i]" if study.shared == 0 || study.draws == 0
      raise "Invalid divider" if study.mode != 0 || study.divider <= 0 || study.divider >= 1440
      if [0,90,174,190,270,359,390,450,500].include?(i)
        raise "Screenshot" if !ccall("w_tu_capture","build/sunlight-[i].png")
      ccall("w_tu_end")
    tour.toggle(258)
    raise "Tab" if study.mode != 1 || study.divider != 0
    raise "Player data" if File.directory?(root)
    << "PASS Sunlight 540 frames, soft, fixed, split, mask and pause"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
