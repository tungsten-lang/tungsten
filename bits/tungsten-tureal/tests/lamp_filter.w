# Compare two shader directories in one process with independent
# render targets, animations, exposure, audio and temporal histories.
# The reference asset root must share the candidate's charts and maps.
use ../game/tour
GC.enable

-> pixel_error(a,b,n,peak) (u8[] u8[] i64 i64[]) i64
  i = 0
  total = 0
  while i < n
    d = (a[i]-b[i]).abs
    if d != 0
      raise "Alpha" if i%4 == 3
      peak[0] = d if peak[0] < d
      peak[1] += 1
      total += d*d
    i += 1
  total

+ LampFilterTrial
  -> new
    @bench = argv().include?("--bench")
    @present = argv().include?("--present")
    @stages = argv().include?("--stages")
    @reverse = argv().include?("--reverse")
    @coverage = argv().include?("--coverage")
    @blocks = argv().include?("--blocks")
    raise "Blocks require --bench --present --coverage" if @blocks && !(@bench && @present && @coverage)
    @reference = @coverage ? "assets" : Env.get("TUREAL_REFERENCE")
    raise "Set TUREAL_REFERENCE to the previous asset directory" if @reference == nil
    raise "Separate readback, stage and presentation runs" if (@present && !@bench) || (@stages && (@bench || @present))
    @log = []
    @count = argv().include?("--quick") ? 12 : 48

  -> player(root,side)
    tour = Tidelight:CoastalTour.new(root,@root+"-[side]",true,nil,"windward")
    tour.study.game.coast.scene.solid_camera = side == 1 if @coverage
    tour.toggle(72)
    tour.study.game.record_audio(@root+"-[side].wav")
    tour

  -> frame(tour,clip,i)
    app = tour.study.game
    coast = app.coast
    scene = coast.scene
    lamp = scene.local_shadows
    film = coast.film
    film.timings = [] if @stages && film != nil
    thread = ccall("w_tu_thread_time")
    start = ccall("w_tu_time")
    tour.step
    tour.step
    if clip == "Mill"
      app.camera.reset(~9.52,~7.50,~3.65)
      app.camera.turn(~0.20+~0.007*(i-593)-app.camera.yaw)
      app.camera.tilt(~0.55)
      app.camera.focus(~9.52,~0.86,~7.50)
    tour.draw(true)
    submitted = ccall("w_tu_time")
    ccall("w_tu_end")
    wall = (ccall("w_tu_time")-start)*1000
    thread = (ccall("w_tu_thread_time")-thread)*1000
    raise "Fallback" if coast.film_error != "" || tour.tick != (i+1)*2
    counts = [scene.submitted,scene.calls,coast.film.moving,lamp.faces,lamp.triangles]
    if @coverage
      if scene.solid_camera
        raise "Missing specialization" if scene.solid_triangles <= 0 || scene.solid_triangles > scene.submitted
      else
        raise "Coverage switch" if scene.solid_triangles != 0
    if @bench || @stages
      timing = [wall,thread,(submitted-start)*1000,ccall("w_tu_last_wait")]
      if @stages && film != nil
        clock = film.timings
        raise "Stage count" if clock.size != 5
        timing = [(clock[1]-clock[0])*1000,(clock[2]-clock[1])*1000]
      return [counts,timing,scene.solid_draws,scene.solid_triangles]
    rgba = u8[1440*900*4]
    raise "Readback" if !ccall("w_tu_read_rgba",rgba)
    [counts,rgba,coast.film.view_snapshot]

  # A window can return while the GPU is still drawing. Time a group of
  # consecutive frames together and drain it before changing players.
  -> blocks(players,clip)
    (@count / 12).times ->(block)
      first = players[0].tick / 2
      counts = [[],[]]
      2.times ->(k)
        side = (block+k+(@reverse ? 1 : 0))%2
        start = ccall("w_tu_fence_time")
        12.times ->(i)
          result = frame(players[side],clip,first+i)
          counts[side].push(result[0])
        finish = ccall("w_tu_fence_time")
        @log.push("Block [clip] [first] [side] [(finish-start)*1000]")
      raise "Block geometry [first]" if counts[0] != counts[1]

  -> run
    ["Fixed","Dusk","Mill"].each ->(clip)
      @root = "build/lamps-"+Random.uuid.to_s
      players = [player(@reference,0),player("assets",1)]
      begin
        players.each ->(tour)
          tour.study.game.coast.graphics.change(12) if clip != "Fixed"
          while tour.tick < 2*(593-10)
            tour.step
        peaks = i64[2]
        square = 0
        mismatch = [0,0,0,0]
        frames = @blocks ? 10 : @count+10
        frames.times ->(j)
          pair = [nil,nil]
          i = players[0].tick / 2
          2.times ->(k)
            side = (j+k+(@reverse ? 1 : 0))%2
            pair[side] = frame(players[side],clip,i)
            if j >= 10 && (@bench || @stages)
              suffix = @coverage ? " [pair[side][2]] [pair[side][3]]" : ""
              @log.push("[clip] [i] [side] [pair[side][1].join(" ")] [pair[side][0].join(" ")]"+suffix)
          raise "Geometry [i]" if pair[0][0] != pair[1][0]
          next if j < 10 || @bench || @stages
          a = pair[0][1]
          b = pair[1][1]
          square += pixel_error(a,b,a.size,peaks) if a != b
          planes = pair[0][2]
          raise "Planes" if planes.size != 4 || planes.include?(nil) || pair[1][2].include?(nil)
          planes.each_with_index ->(p,k)
            mismatch[k] += 1 if p != pair[1][2][k]
        blocks(players,clip) if @blocks
        if !@bench && !@stages
          rms = Math.sqrt(square / (~3888000.0*@count))
          << "[clip] [@count] frames, changed sun/mirror/HDR/motion [mismatch], [peaks[1]] changed channels, peak [peaks[0]], RMS [rms]"
          raise "Coverage mismatch" if @coverage && (mismatch.sum > 0 || peaks[1] != 0)
          raise "Image mismatch" if mismatch[0] > 0 || mismatch[3] > 0 || rms > ~0.025 || peaks[0] > 4
      ensure
        players.each ->(tour) tour.close
      raise "Audio" if File.binread(@root+"-0.wav") != File.binread(@root+"-1.wav")
    @log.each ->(line) << line
    << "PASS [3*@count] paired filter frames with identical geometry and audio"

raise "Device" if !ccall("w_tu_open","Tureal • Lamp filter",1440,900,!argv().include?("--present"))
begin
  LampFilterTrial.new.run
ensure
  ccall("w_tu_close")
