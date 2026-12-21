# Frame intervals include streaming, drawing and GPU completion on the
# offscreen Mac path. A hidden window includes swap, input and the limiter.
use ../lib/tureal
use ../demo/rift
use ../demo/tour
GC.enable

-> stats(label,rows,threshold)
  return if rows.size == 0
  late = rows.select(->(r) r[0] > threshold).size
  << "[label] [rows.size] frames [late] late"
  tags = ["frame","stream","send","wait","thread"]
  tags += ["flush","throttle","present","queue","raw_error","step_error","motion_error","balance","swap_interval"] if rows[0].size > 8
  tags.push("index")
  tags.each_with_index ->(tag,i)
    field = i < 5 ? i : i+2
    v = rows.map(->(r) (r[field]*~1000.0).round / ~1000.0).sort
    n = v.size
    << "[label] [tag] median [v[(n-1) / 2]] p95 [v[(n*95-1) / 100]] max [v.last]"

window = Env.get("TUREAL_WINDOWED_CAPTURE") != nil
limit = window ? ~18.5 : ~16.666667
raise "Window" if !ccall("w_tu_open","Beacon pacing",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  tour.beacons
  bridge = Meridian:Rift.new("assets","demo/shaders",lens)
  bridge.beacons(true)
  world = bridge.film.world_air
  world.gpu_skins = !argv().include?("--cpu-skins")
  world.angular_samples(6) if argv().include?("--six")
  world.angular_samples(26,false) if argv().include?("--pencil")
  world.selective_shadows = !argv().include?("--all-faces")
  world.follow(nil) if argv().include?("--fixed")
  world.padded = !argv().include?("--rebuild")
  bridge.pages.reuse_cut = !argv().include?("--rebuild")
  bridge.paced = !argv().include?("--unpaced")
  bridge.scene.partial_sun = !argv().include?("--full-sun")
  rate = argv().include?("--fast") ? ~10.0 : ~60.0
  moving = argv().include?("--shutter")
  fabric = argv().include?("--cloth")
  bridge.cutout(argv().include?("--cutout"))
  bridge.sheer(~0.85) if argv().include?("--damask")
  if argv().include?("--glass")
    # Match shadow refresh work between the two offscreen glass trials.
    bridge.paced = false if !window
    tour.filters = true
    bridge.filters(argv().include?("--rays") ? 11 : (argv().include?("--optics") ? 6 : 3))
    bridge.scene.rays.refit = !argv().include?("--rebuild-rays")
    if argv().include?("--peel")
      bridge.scene.weighted_transparency(false)
      bridge.scene.transparency_layers(4)
    bridge.scene.crop_glass = !argv().include?("--full-glass")
  bridge.signal(true,false) if moving
  rows = []
  clock = Tureal:SwapClock.new
  animation = Tureal:AnimationClock.new
  debt = 0
  streamed = 0
  peak = 0
  faces = 0
  peeled = 0
  copies = 0
  sun_pixels = 0
  cropped = 0
  begin
    2.times ->(run)
      t = moving || fabric ? ~19.0 : ~9.0
      t = ~28.0 if tour.filters
      tour.cue(t)
      bridge.stream(321)
      bridge.film.reset_history
      276.times ->(i)
        tour.cue(t+i / rate)
        start = ccall("w_tu_time")
        cpu = ccall("w_tu_thread_time")
        ccall("w_tu_begin",0x020912ff)
        bridge.shutter(~0.5-~0.5*Math.cos(i*~0.05235987756)) if moving
        bridge.cloth(i / rate) if fabric
        bridge.stream(12)
        ready = ccall("w_tu_time")
        bridge.render(tour.time,tour.darkness)
        sent = ccall("w_tu_time")
        ccall("w_tu_end")
        done = ccall("w_tu_time")
        busy = ccall("w_tu_thread_time")-cpu
        if window
          interval = ccall("w_tu_interval_ms")
          step = clock.step_ms(interval,ccall("w_tu_swap_tail_ms"),ccall("w_tu_backlog"))
          motion = animation.advance(step,ccall("w_tu_backlog"))
        if i >= 36
          debt += 1 if bridge.pages.pending > 0
          peak = bridge.pages.pending if bridge.pages.pending > peak
          streamed += bridge.pages.uploads
          faces += bridge.scene.local_shadows.faces
          peeled += bridge.scene.peel_pixels
          copies += bridge.scene.peel_pixels(true)
          pixels = bridge.scene.sun_pixels
          sun_pixels += pixels
          cropped += 1 if pixels > 0 && pixels < bridge.scene.shadow_size*bridge.scene.shadow_size
          frame = window ? interval : (done-start)*1000
          sample = [frame,(ready-start)*1000,(sent-ready)*1000,(done-sent)*1000,busy*1000,bridge.scene.sun_cached,bridge.pages.uploads]
          if window
            sample.push(ccall("w_tu_flush_ms"))
            sample.push(ccall("w_tu_throttle_ms"))
            sample.push(ccall("w_tu_present_ms"))
            sample.push(ccall("w_tu_backlog"))
            # Compare both animation steps on exactly the same frames.
            sample.push((ccall("w_tu_dt")*1000-~1000.0 / 60).abs)
            sample.push((step-~1000.0 / 60).abs)
            sample.push((motion-~1000.0 / 60).abs)
            sample.push(animation.balance.abs)
            sample.push(ccall("w_tu_swap_interval_ms"))
          sample.push(bridge.scene.rays.ms)
          rows.push(sample)
    << "Shifts [world.shifts] bakes [world.bakes] updates [world.updates] reused cuts [bridge.pages.reused_cuts]"
    rays = bridge.scene.rays
    << "Trace [rays.triangles] triangles, [rays.builds] builds, [rays.refits] refits, [bridge.scene.focus_updates] light passes"
    << "Coverage draws [world.gpu_draws], static mask uploads [world.mask_uploads] including warmup"
    << "Local shadow faces [faces] over [rows.size] measured frames"
    << "Peel pixels [peeled], copies [copies]"
    << "Sun pixels [sun_pixels], [cropped] partial refreshes"
    << "Deferred uploads on [bridge.pages.deferrals] frames including warmup"
    << "Uploaded [streamed] pages, [debt] frames with pending requests, peak [peak]"
    stats("All",rows,limit)
    stats("Late",rows.select(->(r) r[0] > limit),limit) if window
    stats("Reused",rows.select(->(r) r[5]),limit)
    stats("Refresh",rows.select(->(r) !r[5]),limit)
    stats("Upload",rows.select(->(r) r[6] > 0),limit)
  ensure
    bridge.close
ensure
  ccall("w_tu_close")
