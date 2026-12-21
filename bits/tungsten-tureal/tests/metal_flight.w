# Release hardware study. Use TUREAL_WINDOWED_CAPTURE=1 to include swaps.
use ../lib/tureal
use ../demo/rift
use ../demo/tour
GC.enable

-> report(label,rows)
  late = rows.select(->(r) r[0] > ~18.5).size
  << "[label] [rows.size] frames [late] late"
  duration = ~0.0
  over = 0
  rows.each ->(r)
    duration += r[0]
    over += 1 if r[1] > ~1000.0 / 60
  << "[label] mean fps [(rows.size*100000 / duration).round / ~100.0] GPU over 60 Hz budget [over]"
  ["frame","gpu","wait","stream","thread","end","flush","throttle","swap","submit","swapInterval","requestInterval"].each_with_index ->(key,i)
    a = rows.map(->(r) (r[i]*1000).round / ~1000.0).sort
    n = a.size
    << "[label] [key] median [a[(n-1) / 2]] p95 [a[(n*95-1) / 100]] max [a.last]"

raise "Window" if !ccall("w_tu_open_metal","Beacon Metal",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  tour.beacons
  tour.filters = true
  bridge = Meridian:Rift.new("assets","demo/shaders",lens)
  begin
    rt = bridge.scene.hardware
    raise "No hardware" if !rt.available?()
    bridge.beacons(true)
    bridge.filters(12)
    rt.interactive = !argv().include?("--reference")
    rt.transport = !argv().include?("--dry")
    rt.heterogeneous = !argv().include?("--uniform")
    bridge.prism.solid_lenses(!argv().include?("--sheet"))
    rt.caustics = !argv().include?("--no-focus")
    rt.refraction = !argv().include?("--straight")
    bridge.prism.flex(false) if argv().include?("--rigid")
    bridge.paced = true
    tour.cue(~0.0)
    bridge.stream(321)
    if argv().include?("--drawable")
      rt.interactive = false
      rt.pipeline = true
      # Hold one pose through two transitions in each direction. The
      # queued frame still belongs to the previous display request.
      10.times ->(i)
        if i < 4 || i >= 6 && i < 9
          ccall("w_tu_begin_film")
        else
          ccall("w_tu_begin",0x020912ff)
        bridge.render(~0.0,tour.darkness)
        direct = ccall("w_tu_direct")
        raise "Unexpected presentation [i]" if direct != [2,3,7,8].include?(i)
        raise "Capture [i]" if !ccall("w_tu_capture","build/display-[i].png")
        ccall("w_tu_end")
        raise "Frame changed [i]" if i > 0 && File.binread("build/display-[i].png") != File.binread("build/display-0.png")
      << "PASS ten exact frames across startup, Metal, GL and overlay transitions"
    elsif argv().include?("--overflow")
      rt.interactive = false
      rt.pipeline = false
      baseline = u8[1920*1080*4]
      [0,1,65,rt.shadow_limit].each ->(limit)
        rt.shadow_limit = limit
        ccall("w_tu_begin",0x020912ff)
        bridge.render(~0.0,tour.darkness)
        pixels = u8[1920*1080*4]
        raise "Readback" if !ccall("w_tu_read_rgba",pixels)
        ccall("w_tu_end")
        s = rt.stats
        raise "Shadow mode" if s[12] == 2 || s[20] != [limit,1920*1080].min
        if limit == 0
          baseline = pixels
        else
          raise "Missing inline fallback [s]" if limit <= 65 && (s[21] != limit || s[22] < 1)
          raise "Unexpected overflow [s]" if limit > 65 && (s[21] == 0 || s[22] != 0)
          changed = 0
          k = 0
          while k < pixels.size
            delta = pixels[k]-baseline[k]
            raise "Visibility changed at [k], [delta]" if delta < -1 || delta > 1
            changed += 1 if delta != 0
            k += 1
          raise "Excessive rounding" if changed*100000 >= 1920*1080*3
          << "PASS limit [limit], [s[21]] batched, [s[22]] inline spills, [changed] channels changed one level"
    elsif argv().include?("--compare") || argv().include?("--paired")
      paired = argv().include?("--paired")
      [~0.0,~1.5,~4.0,~8.0,~15.0,~23.0,~27.5,~29.0].each_with_index ->(t,i)
        tour.cue(t)
        bridge.stream(321)
        # Use identical geometry for each pair. Independent builds can
        # select either lens where two surfaces tie at the same distance.
        initial = Env.get("TUREAL_GENERAL_TRACE") == nil ? "specialized" : "general"
        modes = paired ? ["general","specialized"] : [initial]
        modes.each ->(mode)
          dir = paired ? "build/[mode]" : "build"
          if paired
            if mode == "general"
              Env.set("TUREAL_GENERAL_TRACE","1")
            else
              Env.delete("TUREAL_GENERAL_TRACE")
          ["reference","live","restored"].each ->(name)
            rt.interactive = name == "live"
            ccall("w_tu_begin",0x020912ff)
            bridge.render(t,tour.darkness)
            raise "Write" if !ccall("w_tu_capture","[dir]/[name]-[i].png")
            ccall("w_tu_end")
            s = rt.stats
            raise "Presented quality" if s[15] != 1920 || s[16] != 1080 || s[17] != (rt.interactive ? 1 : 0)
            specialized = !rt.interactive && mode == "specialized"
            raise "Wrong reference pipeline [s]" if s[18] != (specialized ? 1 : 0) || s[19] != 1
            raise "Missing batch [s]" if specialized && (s[20] == 0 || s[21] == 0 || s[22] != 0)
            raise "Unexpected batch [s]" if !specialized && s[20] != 0
            if name != "reference" || (paired && mode == "specialized")
              raise "Acceleration structure changed [s]" if s[3] != 0 || s[4] != 0 || s[9] != 0
              # Recompute photons and fog on the first specialized pass.
              # The live and restored views can share that fresh lighting.
              refresh = paired && mode == "specialized" && name == "reference" && Env.get("TUREAL_SERIAL_TRANSPORT") == nil
              raise "Stale shading [s]" if s[12] != (refresh ? 0 : 1)
          raise "Reference changed" if File.binread("[dir]/reference-[i].png") != File.binread("[dir]/restored-[i].png")
      << "PASS eight native preset changes and exact reference restoration"
    elsif argv().include?("--effects")
      Meridian:Beacon.flute_camera(lens)
      bridge.stream(321)
      ["wet","dry","unfocused","straight","rigid","drift","sheet","again"].each ->(name)
        rt.transport = name != "dry"
        rt.caustics = name != "unfocused"
        rt.refraction = name != "straight"
        bridge.prism.flex(name != "rigid")
        bridge.prism.solid_lenses(name != "sheet")
        ccall("w_tu_begin",0x020912ff)
        bridge.render(name == "drift" ? ~1.0 : ~0.0,tour.darkness)
        raise "Capture" if !ccall("w_tu_capture","build/"+name+".png")
        ccall("w_tu_end")
        << "[name] [rt.stats]"
        if name == "wet"
          sharing = Env.get("TUREAL_COPY_TRACE") == nil
          raise "Wrong presentation path" if (rt.stats[13] == 1) != sharing
          raise "Missing density upload" if rt.stats[14] != 64000
        raise "Unexpected density refresh" if name != "wet" && rt.stats[14] != 0
        raise "Wrong deformation count" if name == "drift" && (rt.stats[8] < 32000 || rt.stats[9] != 3)
        raise "No volume" if name == "wet" && rt.stats[10] == 0
        raise "No photons" if name == "wet" && rt.stats[11] == 0
        if name != "wet"
          same = File.binread("build/wet.png") == File.binread("build/"+name+".png")
          raise "Effect [name]" if same != (name == "again")
      start = ccall("w_tu_time")
      60.times ->(i)
        ccall("w_tu_begin",0x020912ff)
        bridge.render(~0.0,tour.darkness)
        ccall("w_tu_end")
        raise "Redundant dispatch [rt.stats]" if rt.stats[12] != 2
      held = (ccall("w_tu_time")-start)*1000/60
      << "Held frame ms [held]"
      Meridian:Beacon.shaft_camera(lens)
      bridge.stream(321)
      ["medium","uniform","clear-air"].each ->(name)
        rt.transport = name != "clear-air"
        rt.heterogeneous = name != "uniform"
        ccall("w_tu_begin",0x020912ff)
        bridge.render(~0.0,tour.darkness)
        raise "Capture" if !ccall("w_tu_capture","build/"+name+".png")
        ccall("w_tu_end")
      raise "No mist" if File.binread("build/medium.png") == File.binread("build/clear-air.png")
      raise "Uniform fog" if File.binread("build/medium.png") == File.binread("build/uniform.png")
      << "PASS solid glass, variable medium, caustics, refraction, animation, mesh refits and restoration"
    elsif argv().include?("--bench")
      rt.percent = argv().include?("--native") ? 100 : 60
      # Repeat the same scale changes independent of measured GPU load.
      steps = argv().include?("--steps")
      sequence = argv().include?("--pair") ? [false,true] : [false,true,true,false]
      sustain = argv().include?("--sustain")
      sequence = [true] if steps || sustain || argv().include?("--one")
      frames = sustain ? 1830 : 270
      sequence.each ->(pipeline)
        rt.pipeline = pipeline
        auto_scale = !steps && argv().include?("--auto") ? Tureal:TraceScale.new(80) : nil
        scales = [0,0,0,0,0]
        rows = []
        changes = []
        swap_clock = Tureal:SwapClock.new
        window = Env.get("TUREAL_WINDOWED_CAPTURE") != nil
        refits = 0
        builds = 0
        frames.times ->(i)
          t = i / ~60.0
          tour.cue(t)
          start = ccall("w_tu_time")
          thread = ccall("w_tu_thread_time")
          ccall("w_tu_begin",0x020912ff)
          bridge.stream(12)
          ready = ccall("w_tu_time")
          previous_percent = rt.percent
          rt.percent = auto_scale.percent if auto_scale != nil
          rt.percent = (i / 12)%2 == 0 ? 60 : 70 if steps
          bridge.render(t,tour.darkness)
          sent = ccall("w_tu_time")
          ccall("w_tu_end")
          stop = ccall("w_tu_time")
          busy = ccall("w_tu_thread_time")-thread
          stats = rt.stats
          if rt.percent == 100 && auto_scale == nil && !steps
            raise "Non-native surface on frame [i] [stats]" if stats[15] != 1920 || stats[16] != 1080
          raise "Wrong shader" if stats[17] != (rt.interactive ? 1 : 0)
          auto_scale.sample(stats[6],stats[7]) if auto_scale != nil
          interval = window ? ccall("w_tu_interval_ms") : (stop-start)*1000
          request = swap_clock.step_ms(interval,ccall("w_tu_swap_tail_ms"),ccall("w_tu_backlog"))
          if i >= 30
            scales[(rt.percent-60) / 10] += 1
            refits += 1 if stats[4] == 1
            builds += stats[3]
            rows.push([interval,stats[6],stats[7],(ready-start)*1000,busy*1000,(stop-sent)*1000,
              ccall("w_tu_flush_ms"),ccall("w_tu_throttle_ms"),ccall("w_tu_present_ms"),(sent-ready)*1000,
              ccall("w_tu_swap_interval_ms"),request])
            changes.push(rows.last) if previous_percent != rt.percent
        << "Frames at 60 / 70 / 80 / 90 / 100 percent [scales]" if auto_scale != nil
        << "Scale [rt.percent] [rt.stats]  refits [refits] new meshes [builds]"
        raise "Missing refits" if refits == 0
        report(pipeline ? "Pipeline" : "Sync",rows)
        if sustain
          6.times ->(k)
            segment = rows.slice(k*300,300)
            report("Window [k+1]",segment)
        report("Scale change",changes) if changes.size > 0
    else
      ["metal","albedo","bronze","arcade","canyon","return"].each_with_index ->(name,j)
        bridge.filters(j == 1 ? 13 : 12)
        tour.cue(~0.0)
        Meridian:Beacon.planet_camera(lens) if j == 2
        lens.look(-~9.0,~20.0,~4.0,-~16.5,~19.3,-~19.0,~43.0) if j == 3
        lens.look(~15.0,~25.0,~40.0,-~18.0,~17.0,-~19.0,~48.0) if j == 4
        bridge.stream(321)
        ccall("w_tu_begin",0x020912ff)
        bridge.render(~0.0,tour.darkness)
        raise "Capture" if !ccall("w_tu_capture","build/"+name+".png")
        ccall("w_tu_end")
        << "[name] [rt.stats]"
        raise "Incomplete scene" if rt.stats[2] < 100000 || rt.stats[5] < 1
      raise "Texture has no effect" if File.binread("build/metal.png") == File.binread("build/albedo.png")
      raise "Return" if File.binread("build/metal.png") != File.binread("build/return.png")
      << "PASS full scene, textured hits and restoration"
  ensure
    bridge.close
ensure
  ccall("w_tu_close")
