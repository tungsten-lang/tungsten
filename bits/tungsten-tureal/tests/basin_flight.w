# Reproducible 1080p flight. Keep one completion fence at the end of
# each frame, then time just the selector on the identical poses.
use ../lib/tureal
use ../demo/rift
use ../demo/tour
GC.enable

-> report(label,samples)
  sorted = samples.sort
  n = sorted.size
  << "[label] [n] median [sorted[(n-1) / 2]] p95 [sorted[(n*95-1) / 100]] max [sorted.last]"

raise "Window" if !ccall("w_tu_open","Basin flight",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  rift = Meridian:Rift.new("assets","demo/shaders",lens)
  rift.alpenglow(true)
  pages = rift.pages
  begin
    tour.cue(~0.0)
    rift.stream(321)
    update = []
    total = []
    trace = []
    372.times ->(i)
      tour.cue([0,i-12].max / ~12.0)
      ccall("w_tu_begin",0x020912ff)
      a = ccall("w_tu_time")
      rift.stream(12)
      b = ccall("w_tu_time")
      rift.render(tour.time,tour.darkness)
      ccall("w_tu_end")
      c = ccall("w_tu_fence_time")
      if i >= 12
        raise "Incomplete cut" if pages.area != 4096 || pages.uploads > 12
        trace.push([i-12,pages.drawn,pages.uploads,pages.pending,pages.evictions,rift.scene.casters,rift.film.reflected,rift.scene.submitted])
        update.push((b-a)*1000)
        total.push((c-a)*1000)
    select = []
    360.times ->(i)
      tour.cue(i / ~12.0)
      a = ccall("w_tu_time")
      pages.select_pages(lens,1920,1080,~1.5)
      select.push((ccall("w_tu_time")-a)*1000)
    trace.each ->(row) << "Cut [row.join(" ")]"
    report("Selection",select)
    report("Streaming",update)
    report("Frame",total)
  ensure
    rift.close
ensure
  ccall("w_tu_close")
