# Revisit the indirect and direct paths on independent scene handles.
# Capture the first frame before any warm-up to exercise cold resources.
use ../lib/tureal
use ../demo/gallery
use ../demo/tour
GC.enable

-> view(room,tour,gain,layers = nil,expected = nil,reference = nil)
  room.scene.irradiance.gain(gain)
  tour.cue(~0.0)
  ccall("w_tu_begin",0x020912ff)
  room.draw(tour.time,tour.darkness)
  frame = ByteArray.new(1920*1080*4)
  raise "Readback" if !ccall("w_tu_read_rgba",frame)
  # Read the failing frame before the opposite lighting pass can
  # overwrite it. Passing frames keep the usual readback schedule.
  failed = expected != nil && frame != expected
  layers = [] if failed && reference != nil && layers == nil
  if layers != nil
    views = room.film.view_snapshot
    # Gallery has no mirror. Its unused surface is uninitialized.
    layers.push(views[0])
    layers.push(room.scene.local_shadows.snapshot)
    layers.push(room.scene.irradiance.surface_snapshot)
    layers.push(views[2])
  ccall("w_tu_end")
  if failed
    << "Gallery gain [gain]"
    if reference != nil && reference.size == 5
      compare_planes(reference,layers+[frame])
    else
      compare_planes([expected],[frame])
  frame

-> compare_planes(before,after)
  names = before.size == 1 ? ["Output"] : ["Sun","Lamps","Surface","HDR","Output"]
  names.each_with_index ->(name,i)
    raise "Missing [name]" if before[i] == nil || after[i] == nil
    if before[i] != after[i]
      a = before[i]
      b = after[i]
      raise "[name] extent" if a.size != b.size
      j = 0
      count = 0
      first = -1
      while j < a.size
        if a[j] != b[j]
          first = j if first < 0
          count += 1
        j += 1
      << "[name] [count] differing bytes, first [first] from [a[first]] to [b[first]]"
      if name == "Output"
        << "Top-left coordinates [(first / 4)%1920], [first / (1920*4)], channel [first%4]"
      if name == "HDR"
        << "Top-left coordinates [(first / 8)%1920], [1079-first / (1920*8)], channel [(first / 2)%4]"
    else
      << "[name] matched [before[i].size] bytes"
  raise "Gallery layers" if before != after

raise "Window" if !ccall("w_tu_open","Meridian",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,~2.6,~19.2,0,~4.75,0,~45.0)
  tour = Meridian:Tour.new(lens)
  tour.room(true)
  lit = nil
  direct = nil
  diagnose = argv().include?("--layers")
  cycles = argv().include?("--stress") ? 50 : 5
  3.times ->(i)
    room = Meridian:Gallery.new("assets","demo/shaders",lens)
    base = diagnose ? [] : nil
    cycles.times ->(j)
      first = view(room,tour,~1.0,j == 0 ? base : nil,lit,base)
      base.push(first) if diagnose && j == 0
      second = view(room,tour,~0.0,nil,direct)
      raise "No lighting change" if first == second
      if lit == nil
        lit = first
        direct = second
      raise "Indirect mismatch [i] [j]" if lit != first
      raise "Direct mismatch [i] [j]" if direct != second
    restored = diagnose ? [] : nil
    final = view(room,tour,~1.0,restored,lit,base)
    if diagnose
      restored.push(final)
      compare_planes(base,restored)
    raise "Final restoration [i]" if lit != final
    room.close
  << "PASS [3*cycles] gallery restorations across three scene handles at 1920 x 1080"
ensure
  ccall("w_tu_close")
