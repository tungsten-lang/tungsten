# Release-mode Constellation replay. Readback and profiling use separate
# runs. Keep identical page budgets, source data, pass order and timing.
use ../lib/tureal
use ../demo/orrery
use ../demo/tour
GC.enable

-> rig(lens)
  tower = Meridian:Orrery.new("assets","demo/shaders",lens)
  tower.satellites(true)
  tower.pendants(true)
  tower

-> capture(tower,tour)
  ccall("w_tu_begin",0x020912ff)
  tower.draw(tour.time,tour.darkness,true)
  p = tower.pages
  s = tower.scene
  film = tower.film
  pixels = u8[film.width*film.height*4]
  raise "Cannot read screen" if !ccall("w_tu_read_rgba",pixels)
  views = film.view_snapshot
  ccall("w_tu_end")
  [p.placed_triangles,p.pending,p.reads,s.casters,s.submitted,film.reflected,film.moving,views[0],views[1],views[2],views[3],pixels]

# Some drivers round a shaded sample differently after primitive
# regrouping. Count the differing channels and reject a change larger
# than one stored unit, even if it affects just a single channel.
-> rounding_units(a,b,step) (u8[] u8[] i64) i64
  i = 0 ## i64
  n = 0 ## i64
  while i < a.size
    x = a[i] ## i64
    y = b[i] ## i64
    if step == 2
      x += a[i+1]*256
      y += b[i+1]*256
    if x != y
      return -1 if (x-y).abs > 1
      n += 1
    i += step
  n

-> verify(lens,tour)
  reference = rig(lens)
  cached = rig(lens)
  begin
    p = cached.pages
    control = argv().include?("--control")
    hdr = 0
    display = 0
    [~0.0,~4.2,~7.1,~13.0].each_with_index ->(t,k)
      tour.cue(t)
      [reference,cached].each ->(tower)
        tower.film.reset_history
        tower.pose(t,tower.pages.capacity)
      # Allocate on an already populated mesh. Exercise a tight cache
      # that repeatedly rolls over within a single pass.
      p.index_cache(1048576) if k == 0 && !control
      12.times ->(i)
        tour.cue(t+i / ~30.0)
        [reference,cached].each ->(tower)
          tower.pages.colors = i == 5
          tower.pages.multi_draw(i != 6)
          tower.pages.detail_limit(i == 8 ? 63 : tower.pages.capacity)
          tower.pendants(i != 7)
        if !control
          p.pack_indices(i != 4)
          p.audit_indices(i == 1)
        a = capture(reference,tour)
        b = capture(cached,tour)
        a.each_with_index ->(value,j)
          next if value == b[j]
          raise "Changed view [k] frame [i] field [j]" if control || (j != 9 && j != 11) || value.size != b[j].size
          step = j == 9 ? 2 : 1
          changed = rounding_units(value,b[j],step)
          raise "Large shading difference [k] [i] [j]" if changed < 0 || changed*100000*step > value.size
          hdr += changed if j == 9
          display += changed if j == 11
    << "48 frames, single-unit changes HDR [hdr] display [display]"
    return if control
    checked = p.audit_indices(false)
    raise "No GPU verification" if checked < 1000000
    << "Verified [checked] effective vertex indices on GPU readback"
    stats = p.index_stats
    << "Stress [stats]"
    raise "Expected packing, reuse, rollover and single-placement fallback" if stats[0] <= stats[1] || stats[2] == 0 || stats[5] == 0 || stats[6] == 0
    << "PASS exact shadows, mirror, motion and stream counters, bounded color rounding"
  ensure
    reference.close
    cached.close

-> flight(lens,tour,mode,bytes)
  tower = rig(lens)
  begin
    p = tower.pages
    p.index_cache(bytes) if mode == 1
    scene = tower.scene
    film = tower.film
    tour.cue(~0.0)
    tower.pose(tour.time,p.capacity)
    rows = []
    540.times ->(i)
      thread = ccall("w_tu_thread_time")
      start = ccall("w_tu_time")
      tour.cue(i / ~30.0)
      ccall("w_tu_begin",0x020912ff)
      tower.draw(tour.time,tour.darkness,true)
      ccall("w_tu_end")
      elapsed = (ccall("w_tu_time")-start)*1000
      cpu = (ccall("w_tu_thread_time")-thread)*1000
      rows.push([i,elapsed,cpu,scene.shadow_ms,film.mirror_ms,scene.color_ms,film.post_ms,ccall("w_tu_last_wait"),p.placed_triangles,scene.submitted,scene.casters,film.reflected,film.moving,p.uploads+p.hits,p.pending])
    << "Flight [mode] [p.index_bytes] [p.index_stats]"
    rows.each ->(row) << row.join(" ")
  ensure
    tower.close

raise "Device" if !ccall("w_tu_open","Index flight",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,false,true,true)
  tour.satellites
  if argv().size == 0 || argv().include?("--control")
    verify(lens,tour)
  else
    modes = argv().include?("--reverse") ? [1,0] : [0,1]
    modes.each ->(mode) flight(lens,tour,mode,argv()[0].to_i*1048576)
ensure
  ccall("w_tu_close")
