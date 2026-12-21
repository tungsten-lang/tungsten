# Match the nine samples surrounding Meridian's objects.png, including
# the camera-only and motion visualization detour between the two takes.
# --detail instead repeats the static cluster overlay and root-cut detour.
use ../lib/tureal
use ../demo/orrery
use ../demo/tour
GC.enable

-> take(room,tour,mode,planes,detail = false)
  film = room.film
  film.velocity(mode)
  film.reset_history
  sequence = []
  9.times ->(i)
    tour.cue(detail ? ~14.5 : ~2.0+(i-8) / ~30.0)
    room.pose(tour.time,383) if i == 0 || i == 8
    ccall("w_tu_begin",0x020912ff)
    room.draw(tour.time,tour.darkness)
    if planes || i == 8
      frame = ByteArray.new(1920*1080*4)
      raise "Read" if !ccall("w_tu_read_rgba",frame)
      row = planes ? film.view_snapshot : []
      row.push(frame)
      sequence.push(row)
    ccall("w_tu_end")
  raise "No motion" if !detail && mode == 1 && (film.motion_calls != 6 || film.samples != 9)
  if detail
    expected = room.coarse ? 1 : 192
    raise "Wrong page cut" if room.pages.drawn != expected || film.samples != 9
  sequence

-> check(reference,actual,planes)
  reference.each_with_index ->(row,i)
    raise "Missing attachment" if row.size != actual[i].size || row.include?(nil)
    row.each_with_index ->(bytes,j)
      next if bytes == actual[i][j]
      name = j == row.size-1 ? "display" : ["sun","mirror","camera","motion"][j]
      slot = planes ? i : 8
      prefix = "build/orrery-"+Random.uuid.to_s
      File.binwrite(prefix+"-before.bin",bytes)
      File.binwrite(prefix+"-after.bin",actual[i][j])
      raise "Different [name] at sample [slot], saved [prefix]"

raise "Window" if !ccall("w_tu_open","Orrery restoration",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,~2.6,~19.2,0,~4.75,0,~45.0)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,false,true,false)
  room = Meridian:Orrery.new("assets","demo/shaders",lens)
  begin
    planes = argv().include?("--layers")
    if argv().include?("--detail")
      reference = take(room,tour,1,planes,true)
      3.times ->(n)
        room.pages.colors = true
        clusters = take(room,tour,1,false,true)
        room.pages.colors = false
        room.coarse = true
        root = take(room,tour,1,false,true)
        room.coarse = false
        raise "Missing detail mode" if clusters.last.last == reference.last.last || root.last.last == reference.last.last
        check(reference,take(room,tour,1,planes,true),planes)
        << "PASS Orrery detail [n+1], restored 192 clusters from root, layers [planes]"
    else
      reference = take(room,tour,1,planes)
      3.times ->(n)
        still = take(room,tour,0,false)
        vectors = take(room,tour,2,false)
        raise "Missing mode" if still.last.last == vectors.last.last || vectors.last.last == reference.last.last
        check(reference,take(room,tour,1,planes),planes)
        << "PASS Orrery take [n+1], six moving draws, restored object motion, layers [planes]"
  ensure
    room.close
ensure
  ccall("w_tu_close")
