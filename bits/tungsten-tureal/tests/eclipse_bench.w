# Moving full-scene accuracy and frame-time comparison. Image readback
# and reference integration are excluded from the separate timing pass.
use ../lib/tureal
use ../demo/orrery
use ../demo/tour
GC.enable

use quality

-> draw_orbit(tower,tour,t)
  tour.cue(t)
  ccall("w_tu_begin",0x020912ff)
  tower.draw(tour.time,tour.darkness,true)

-> timing(tower,tour)
  film = tower.film
  frames = [[],[]]
  stamps = [[],[]]
  [0,1,1,0].each ->(mode)
    film.antialias(true)
    film.reconstruct(mode == 1)
    film.reset_history
    tour.cue(~0.0)
    tower.pose(tour.time,tower.pages.capacity)
    88.times ->(i)
      ticks = i >= 4 && i < 16 ? [] : nil
      film.timings = ticks
      start = ccall("w_tu_time")
      draw_orbit(tower,tour,i / ~30.0)
      ccall("w_tu_end")
      elapsed = (ccall("w_tu_time")-start)*1000
      frames[mode].push(elapsed) if i >= 24
      if ticks != nil
        raise "Missing timestamps" if ticks.size != 5
        stamps[mode].push((ticks[4]-ticks[3])*1000)
  ["Previous","Reconstructed"].each_with_index ->(mode,k)
    values = frames[k].sort
    << "[mode] [film.width]x[film.height] 128 frames p50 [values[63]] ms p95 [values[121]] ms, synchronized vectors and resolve [stamps[k].sort[11]] ms"

# Replay an identical camera move in both directions of the comparison.
# Fence just the velocity pass in the first part of each block. Keep the
# whole-frame measurements free of readbacks and extra synchronization.
-> motion_bench(tower,tour,w,h)
  film = tower.film
  film.antialias(true)
  profile = [[],[]]
  frames = [[],[]]
  reference = []
  [0,1,1,0].each ->(mode)
    film.direct_velocity = mode == 1
    tour.cue(~0.0)
    tower.pose(tour.time,tower.pages.capacity)
    film.reset_history
    96.times ->(i)
      film.motion_timings = i >= 8 && i < 40 ? profile[mode] : nil
      start = ccall("w_tu_time")
      draw_orbit(tower,tour,i / ~30.0)
      if i >= 8 && i < 16
        pix = u8[w*h*4]
        raise "No frame" if !ccall("w_tu_read_rgba",pix)
        if reference.size < 8
          reference.push(pix)
        else
          ref = reference[i-8]
          raise "Velocity changed frame [i]" if residual(pix,ref,pix,ref,w*h*4,0) != 0
      ccall("w_tu_end")
      frames[mode].push((ccall("w_tu_time")-start)*1000) if i >= 48
  ["Material","Direct"].each_with_index ->(label,k)
    draws = profile[k].map(->(row) row[0]).sort
    submit = profile[k].map(->(row) row[1]).sort
    total = profile[k].map(->(row) row[2]).sort
    all = frames[k].sort
    raise "Missing geometry" if draws.size != 64 || draws[31] < 50
    << "[label] 64 samples, median [draws[31]] draws, submit [submit[31]] ms, fenced [total[31]] ms"
    << "[label] [w]x[h] 96 frames p50 [all[47]] ms p95 [all[91]] ms"
  << "PASS exact RGB over a complete jitter cycle in four blocks"

# Full-size scene, same cuts, camera and shutter state. Compare the old
# mesh-per-node path, a shared pool with individual index draws, and a
# shared pool with multi-draw. Reverse the order for the second sample.
-> page_bench(lens,tour,w,h)
  reference = []
  cuts = []
  stats = [[],[],[]]
  sizes = []
  flights = [[],[],[]]
  [0,1,2,2,1,0].each_with_index ->(mode,block)
    tower = Meridian:Orrery.new("assets","demo/shaders",lens,mode != 0)
    begin
      film = tower.film
      p = tower.pages
      s = tower.scene
      p.multi_draw(false) if mode == 1
      tour.cue(~0.0)
      tower.pose(tour.time,p.capacity)
      sizes.push(p.buffer_bytes)
      96.times ->(i)
        sample = []
        film.motion_timings = i >= 8 && i < 40 ? sample : nil
        start = ccall("w_tu_time")
        draw_orbit(tower,tour,i / ~30.0)
        if i >= 8 && i < 16
          pix = u8[w*h*4]
          raise "No frame" if !ccall("w_tu_read_rgba",pix)
          if block == 0
            reference.push(pix)
          else
            ref = reference[i-8]
            error = residual(pix,ref,pix,ref,w*h*4,0)
            raise "Changed frame [i] in block [block] SSE [error]" if error != 0
        ccall("w_tu_end")
        elapsed = (ccall("w_tu_time")-start)*1000
        cut = [p.drawn,p.uploads,p.pending,p.triangles,s.casters,s.submitted,film.reflected]
        if block == 0
          cuts.push(cut)
        else
          raise "Changed cut at [i]" if cuts[i] != cut
        raise "Coverage" if p.covered != p.tree.triangles || p.resident_bytes > p.buffer_bytes && mode != 0
        if sample.size > 0
          draw = s.calls+s.shadow_calls+film.mirror_calls
          stats[mode].push([draw,s.shadow_ms+s.color_ms+film.mirror_ms,sample[0][0],sample[0][1],sample[0][2]])
        elsif i >= 48
          stats[mode].push([elapsed])
          flights[mode].push([tower.page_ms,p.uploads,elapsed,s.shadow_ms,s.color_ms,film.mirror_ms,film.post_ms])
    ensure
      tower.close
  ["Independent","Shared","Multi"].each_with_index ->(label,k)
    values = stats[k].select ->(r) r.size > 1
    frames = stats[k].select(->(r) r.size == 1).map(->(r) r[0]).sort
    mid = []
    5.times ->(j) mid.push(values.map(->(r) r[j]).sort[31])
    raise "Incorrect counters" if values.size != 64 || frames.size != 96 || (k == 2 ? mid[2] > 8 || mid[0] > 40 : mid[2] < 50 || mid[0] < 100)
    << "[label] pool [sizes[k]] bytes, scene [mid[0]] draws [mid[1]] ms, velocity [mid[2]] draws [mid[3]] ms fenced [mid[4]] ms"
    << "[label] [w]x[h] 96 frames p50 [frames[47]] ms p95 [frames[91]] ms"
    fly = flights[k]
    peak = fly.sort_by(->(r) r[2]).last
    selection = fly.map(->(r) r[0]).sort
    incoming = fly.map(->(r) r[1]).sum
    << "[label] stream p50 [selection[47]] ms p95 [selection[91]] ms, [incoming] uploads. Slowest [peak[2]] ms incl [peak[0]] stream ([peak[1]] uploads), [peak[3]] sun, [peak[4]] main, [peak[5]] mirror, [peak[6]] post"
  << "PASS exact RGB over eight jitter positions and identical pass triangles across 6 x 96 frames"

args = argv()
timed = args.include?("--time")
motion = args.include?("--motion")
pages = args.include?("--pages")
wide = pages || timed || motion || args.include?("--full")
w = wide ? 1920 : 960
h = wide ? 1080 : 540
raise "Window" if !ccall("w_tu_open","Eclipse accuracy",w,h,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,false,true,true)
  if pages
    page_bench(lens,tour,w,h)
  else
    tower = Meridian:Orrery.new("assets","demo/shaders",lens,!motion)
    if motion
      motion_bench(tower,tour,w,h)
    elsif timed
      timing(tower,tour)
    else
      accuracy(tower.film,"orbit",w,h) ->(k,t,i,index)
        if i == 0
          tour.cue(t)
          tower.pose(tour.time,tower.pages.capacity)
        draw_orbit(tower,tour,t)
    tower.close
ensure
  ccall("w_tu_close")
