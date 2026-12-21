# Profile the same moving camera at wide, approach and close range.
# No screenshots or explicit GPU waits in the timed blocks.
use ../lib/tureal
use ../demo/orrery
use ../demo/tour
use quality
GC.enable

# Paired images include temporal history and shadows. Readbacks and
# screenshot writes are separate from the frame timing trials.
-> compare_views(tower,tour)
  p = tower.pages
  film = tower.film
  film.antialias(true)
  [~0.0,~3.8,~7.1].each_with_index ->(offset,k)
    reference = []
    cuts = []
    sse = 0
    change = 0
    previous = nil
    ["Shared","Local"].each_with_index ->(name,mode)
      p.per_instance = mode == 1
      tour.cue(offset)
      tower.pose(tour.time,p.capacity)
      film.reset_history
      24.times ->(i)
        tour.cue(offset+i / ~30.0)
        ccall("w_tu_begin",0x020912ff)
        tower.draw(tour.time,tour.darkness,true)
        j = i-16
        if j >= 0
          pixels = u8[1920*1080*4]
          raise "Readback" if !ccall("w_tu_read_rgba",pixels)
          if j == 7 && !argv().include?("--sweep")
            raise "Snapshot" if !ccall("w_tu_capture","build/placement-[k]-[name].png")
          if mode == 0
            reference.push(pixels)
            cuts.push([p.drawn,p.triangles,p.pending])
          else
            raise "Changed shared request" if cuts[j] != [p.drawn,p.triangles,p.pending]
            raise "Invalid placement cut" if p.placed_drawn > p.active_placements*p.drawn
            raise "Expected coarser cuts" if p.active_placements == 64 && p.placed_drawn == 64*p.drawn
            sse += residual(pixels,reference[j],pixels,reference[j],pixels.size,0)
            if j > 0
              change += residual(pixels,reference[j],previous,reference[j-1],pixels.size,1)
            previous = pixels
            << "Placed [p.placed_triangles]" if j == 7
        ccall("w_tu_end")
    error = Math.sqrt(sse / (~8.0*1920*1080*3))
    motion = Math.sqrt(change / (~7.0*1920*1080*3))
    if p.detail_guard == ~4.0
      raise "Large display difference" if error > ~5.0 || motion > ~6.0
    << "Leg [k] RGB RMSE [error] and frame difference RMSE [motion] over eight jitter positions"

-> profile(tower,tour)
  p = tower.pages
  scene = tower.scene
  film = tower.film
  film.antialias(true)
  [~0.0,~3.8,~7.1].each_with_index ->(offset,k)
    samples = [[],[]]
    requests = []
    modes = argv().include?("--reverse") ? [1,0,0,1] : [0,1,1,0]
    modes.each_with_index ->(mode,block)
      p.per_instance = mode == 1
      tour.cue(offset)
      tower.pose(tour.time,p.capacity)
      film.reset_history
      64.times ->(i)
        start = ccall("w_tu_time")
        tour.cue(offset+i / ~30.0)
        ccall("w_tu_begin",0x020912ff)
        tower.draw(tour.time,tour.darkness,true)
        ccall("w_tu_end")
        elapsed = (ccall("w_tu_time")-start)*1000
        raise "Missing coverage" if p.covered != p.tree.triangles || p.resident_bytes+p.retained_bytes > p.buffer_bytes
        key = [p.drawn,p.triangles,p.uploads+p.hits,p.uploaded_bytes+p.saved_bytes,p.pending,p.resident_bytes]
        if block == 0
          requests.push(key)
        else
          raise "Changed demand at [k] [block] [i]" if key != requests[i]
        if i >= 16
          samples[mode].push([elapsed,tower.page_ms,p.placed_triangles,scene.submitted,scene.casters,film.reflected,ccall("w_tu_last_wait"),p.primary_triangles])
    ["Shared","Local"].each_with_index ->(name,mode)
      rows = samples[mode]
      times = rows.map(->(row) row[0]).sort
      update = rows.map(->(row) row[1]).sort
      waits = rows.map(->(row) row[6]).sort
      means = []
      4.times ->(j) means.push(rows.map(->(row) row[j+2]).sum / rows.size)
      primary = rows.map(->(row) row[7]).sum / rows.size
      if argv().include?("--table")
        << "[k] [name] [times[47]] [times[91]] [update[47]] [waits[47]] [means[0]] [primary] [means[1]] [means[2]] [means[3]]"
      else
        << "Leg [k] [name] 96 frames p50 [times[47]] p95 [times[91]] ms, update [update[47]] ms, wait [waits[47]] ms. Placed [means[0]] primary [primary] main [means[1]] shadow [means[2]] mirror [means[3]]"

raise "Window" if !ccall("w_tu_open","Placement profile",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,false,true,true)
  tour.satellites
  tower = Meridian:Orrery.new("assets","demo/shaders",lens)
  begin
    tower.satellites(true)
    tower.pendants(true) if argv().include?("--chimes")
    tower.pages.detail_guard = ~2.0 if argv().include?("--medium")
    tower.pages.detail_guard = ~1.0 if argv().include?("--fast")
    << "[tower.pages.placements] placements, [tower.pages.buffer_bytes] bytes, margin [tower.pages.detail_guard]"
    if argv().include?("--sweep")
      [~1.0,~1.4,~2.0,~4.0].each ->(guard)
        << "Detail guard [guard]"
        tower.pages.detail_guard = guard
        compare_views(tower,tour)
    elsif argv().include?("--quality")
      compare_views(tower,tour)
    else
      profile(tower,tour)
  ensure
    tower.close
ensure
  ccall("w_tu_close")
