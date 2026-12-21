# Follow three continuous excerpts of the Windward camera in two independent
# players. Skip the readbacks for release timing. Include both simulation
# ticks per video frame and warm each new view over a full jitter cycle.
use ../game/tour
use velocity_error
GC.enable

# Track display quantization separately from pre-resolve differences.
-> changed_channels(a,b,n,errors) (u8[] u8[] i64 i64[]) i64
  total = 0
  square = 0
  i = 0
  while i < n
    d = (a[i]-b[i]).abs
    if d != 0
      raise "Alpha" if i%4 == 3
      errors[0] = d if d > errors[0]
      errors[1] += 1 if d > 1
      square += d*d
      total += 1
    i += 1
  errors[2] = square if square > errors[2]
  errors[3] = total if total > errors[3]
  total

+ MeadowTrial
  -> new(@velocity,@passes)
    @name = @passes ? "VelocityPass" : @velocity ? "Velocity" : "Meadow"

  -> player(root,cache)
    tour = Tidelight:CoastalTour.new("assets",root,true,nil,"windward")
    tour.toggle(72)
    tour.toggle(258) if !cache && !@velocity
    tour.study.game.record_audio(root+".wav")
    tour

  -> sample(tour,index,measure)
    study = tour.study
    coast = study.game.coast
    scene = coast.scene
    film = coast.film
    film.motion_timings = [] if @passes
    thread = ccall("w_tu_thread_time")
    start = ccall("w_tu_time")
    tour.step
    tour.step
    tour.draw(true)
    ccall("w_tu_end")
    elapsed = (ccall("w_tu_time")-start)*1000
    cpu = (ccall("w_tu_thread_time")-thread)*1000
    raise "Fallback" if coast.film_error != "" || tour.tick != 2*(index+1)
    counts = [scene.submitted,scene.casters,scene.calls,scene.shadow_calls,coast.film.moving]
    if measure
      if @velocity
        times = @passes ? film.motion_timings[0] : [film.motion_calls,0,0]
        return [counts,"[elapsed] [cpu] [ccall("w_tu_last_wait")] [times.join(" ")] [counts.join(" ")]"]
      return [counts,"[elapsed] [cpu] [ccall("w_tu_last_wait")] [study.hits] [study.writes] [counts.join(" ")]"]
    rgba = u8[1440*900*4]
    raise "Readback" if !ccall("w_tu_read_rgba",rgba)
    [counts,rgba,coast.film.view_snapshot]

  -> compare(bench,first)
    root = "build/meadow-"+Random.uuid.to_s
    players = [player(root+"-base",false),player(root+"-cached",true)]
    log = []
    changed = 0
    channels = 0
    hdr = 0
    peaks = i64[4]
    errors = i64[4]
    differences = 0
    begin
      [224,391,593].each_with_index ->(cut,clip)
        players.each_with_index ->(tour,side)
          while tour.tick < (cut-9)*2
            tour.step
          9.times ->(j)
            tour.step
            tour.step
            tour.draw(true)
            ccall("w_tu_end")
            tour.study.game.coast.film.batch_velocity = side == 1 if @velocity
        48.times ->(j)
          i = cut+j
          pair = [nil,nil]
          2.times ->(k)
            side = (first+j+k)%2
            pair[side] = sample(players[side],i,bench)
            log.push("[@name] [clip] [i] [side] [pair[side][1]]") if bench
          raise "Submissions [i]" if pair[0][0] != pair[1][0]
          if !bench
            raise "Missing plane" if pair[0][2].include?(nil) || pair[0][2].size != pair[1][2].size
            pair[0][2].each_with_index ->(data,id)
              if data != pair[1][2][id]
                if @velocity && id == 3
                  before = peaks[3]
                  differences += velocity_diff(data,pair[1][2][id],1440,900,peaks)
                  if before != peaks[3]
                    << "Windward coverage frame [i]"
                else
                  raise "Layer [i] [id]" if @velocity || id != 2
                  hdr += 1
            a = pair[0][1]
            b = pair[1][1]
            if a != b
              count = changed_channels(a,b,a.size,errors)
              changed += 1
              channels += count
      players.each ->(tour)
        raise "No strokes" if tour.study.commits != 3 || tour.study.game.scenery.foliage.plants != 1092
    ensure
      players.each ->(tour) tour.close
    raise "Audio" if File.binread(root+"-base.wav") != File.binread(root+"-cached.wav")
    if !bench
      rms = Math.sqrt(errors[2] / ~3888000.0)
      << "Windward [channels] changed RGB components, [errors[1]] above one step, peak [errors[0]], max per frame [errors[3]], max RMS [rms]"
      check_velocity(peaks,differences) if @velocity
      raise "Color" if !@velocity && (errors[0] > 1 || errors[3]*10000 >= 1440*900*3)
      raise "Resolve" if @velocity && (rms > ~0.05 || errors[3]*10000 >= 1440*900*3 || errors[0] > 64)
    log.each ->(line) << line
    << "PASS Windward, [144-changed] exact frames, [channels] RGB differences, [hdr] HDR frames changed" if !bench
    << "PASS Windward, 144 paired frames through planting, breeze and dusk with equal geometry and stereo mix"

raise "Window" if !ccall("w_tu_open","Meadow",1440,900,true)
begin
  passes = argv().include?("--passes")
  MeadowTrial.new(argv().include?("--velocity") || passes,passes).compare(argv().include?("--bench") || passes,argv().include?("--reverse") ? 1 : 0)
ensure
  ccall("w_tu_close")
