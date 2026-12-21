# Keep synchronization for pass attribution separate from the wall-time
# trials. Default offscreen runs wait for completion. On Mac, setting
# TUREAL_WINDOWED_CAPTURE uses the hidden 60 Hz window and its actual
# frame intervals, including the swap and frame limiter.
use ../game/app
use ../demo/orrery
use ../demo/tour
GC.enable

-> profile_frames(name,film,modes,&)
  all = {}
  dynamic = modes.include?(0)
  window = Env.get("TUREAL_WINDOWED_CAPTURE") != nil
  raise "Use --auto for the paced window trial" if window && !dynamic
  steps = dynamic ? 324 : 104
  sizes = {}
  modes.each ->(mode)
    film.render_scale(100)
    film.reset_history
    all[mode] = [] if all[mode] == nil
    sizes[mode] = {} if sizes[mode] == nil
    steps.times ->(i)
      j = i < 24 ? 0 : i-24
      ticks = !dynamic && i >= 8 && i < 20 ? [] : nil
      film.timings = ticks
      cpu = ccall("w_tu_thread_time")
      start = ccall("w_tu_time")
      yield mode,j
      sent = ccall("w_tu_time")
      ccall("w_tu_end")
      finish = ccall("w_tu_time")
      busy = ccall("w_tu_thread_time")-cpu
      if ticks != nil
        raise "Missing passes" if ticks.size != 5
        all[mode].push([ticks[0]-start,ticks[1]-ticks[0],ticks[2]-ticks[1],ticks[3]-ticks[2],ticks[4]-ticks[3],finish-ticks[4]])
      if i >= 24
        interval = window ? ccall("w_tu_dt") : finish-start
        raise "Missing frame duration" if interval <= 0
        all[mode].push([interval,busy,sent-start,finish-sent])
        sizes[mode][film.percent] = (sizes[mode][film.percent] || 0)+1
        film.frame_time(1000*interval,ccall("w_tu_backlog")) if dynamic
  all.keys.sort.each ->(mode)
    stages = all[mode].select ->(r) r.size == 6
    frames = all[mode].select ->(r) r.size == 4
    stage = []
    if dynamic
      sizes[mode].keys.sort.each ->(pct)
        << "[name] [mode] [sizes[mode][pct]] frames at [pct] percent"
    else
      6.times ->(i)
        a = stages.map(->(r) r[i]).sort
        stage.push((a[(a.size-1) / 2]*1000000).round / ~1000.0)
      << "[name] [mode] synchronized setup+lighting, mirror, camera, air, temporal, display [stage] ms"
    # Under the cap even an on-time frame may slightly exceed 16.67 ms.
    threshold = window ? ~0.0185 : ~0.01666667
    late = frames.select(->(r) r[0] > threshold)
    peak = frames.sort_by(->(r) r[0]).last
    limit = window ? "over 18.5 ms" : "over budget"
    << "[name] [mode] [frames.size] frames, [late.size] [limit]"
    if window
      elapsed = ~0.0
      frames.each ->(r) elapsed += r[0]
      << "[name] [mode] mean [elapsed*1000 / frames.size] ms, [frames.size / elapsed] intervals per second"
    ["frame","thread","submission",window ? "present+cap" : "completion"].each_with_index ->(label,i)
      a = frames.map(->(row) row[i]*1000).sort
      << "[name] [mode] [label] median [a[(a.size-1) / 2]] p95 [a[(a.size*95-1) / 100]] worst frame [1000*peak[i]] ms"

market = argv().include?("--market")
w = market ? 1440 : 1920
h = market ? 900 : 1080
raise "Window" if !ccall("w_tu_open","Frame pacing",w,h,true)
begin
  modes = argv().include?("--full") ? [100,75,67,67,75,100] : [100,67,67,100]
  modes = [100,0,0,100] if argv().include?("--auto")
  if market
    app = Tidelight:App.new("assets","build/pacing-"+Random.uuid.to_s,true)
    app.act("map7")
    app.act("edit")
    coast = app.coast
    coast.graphics.change(8)
    app.camera.reset(10,9,~13.8)
    app.camera.tilt(~0.58)
    app.frame()
    coast.settle
    profile_frames("Market",coast.film,modes) ->(mode,j)
      while coast.graphics.percent != mode
        coast.graphics.change(10,-1)
      app.camera.turn(~0.72+~0.005*j-app.camera.yaw)
      t = ~1.75+j / ~60.0
      app.scenery.animate(t)
      ccall("w_tu_begin",0x082236ff)
      coast.draw(t)
      raise "Graphics fallback" if coast.film_error != ""
    coast.scene.close
  else
    lens = Tureal:Lens.new(0,0,1,0,0,0,60)
    tour = Meridian:Tour.new(lens)
    tour.room(false,false,false,true,true)
    tower = Meridian:Orrery.new("assets","demo/shaders",lens)
    tour.cue(~0.0)
    tower.pose(~0.0,tower.pages.capacity)
    profile_frames("Eclipse",tower.film,modes) ->(mode,j)
      tower.film.render_scale(mode)
      tour.cue(j / ~30.0)
      ccall("w_tu_begin",0x020912ff)
      tower.draw(tour.time,tour.darkness,true)
    tower.close
ensure
  ccall("w_tu_close")
