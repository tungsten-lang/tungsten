# Hold camera, logic, animation ticks and light placements constant.
# Readback and synchronous samples stay out of performance runs.
use ../game/tour
GC.enable

+ BackdropTrial
  -> new
    args = argv()
    @bench = args.include?("--bench")
    @present = args.include?("--present")
    @stages = args.include?("--stages")
    @reverse = args.include?("--reverse")
    @mode = args.include?("--lamps") ? "Lamps" : (args.include?("--sun") ? "Sun" : "Sea")
    @mode = "Swell" if args.include?("--swell")
    @disk = args.include?("--disk")
    @mode = "Disk" if @disk
    @mirror = args.include?("--mirror")
    @mode = "Mirror" if @mirror
    @reuse = args.include?("--reuse")
    @mode = "Reuse" if @reuse
    @verify = @disk || @mirror || @reuse
    @step = [83,67,58,50,58,67,83,100]
    @peak = 0
    @clouds = args.include?("--clouds")
    raise "Use --disk --stages for cloud timings" if @clouds && (!@disk || !@stages)
    @diagnose = args.include?("--diagnose")
    @different = 0
    @compare = !@bench && !@stages
    raise "Use --bench for presentation" if (@present && !@bench) || (@stages && @bench)
    raise "Use --diagnose with --disk or --reuse and readback" if @diagnose && (!@verify || !@compare)
    raise "Measure --mirror using --bench or --stages" if @mirror && @compare
    raise "Compare filters with --stages or --bench" if @compare && !@verify && @mode != "Sea"
    @root = "build/backdrop-"+Random.uuid.to_s
    @length = args.include?("--quick") ? 6 : 24
    @rows = []

  -> player(side)
    assets = "assets"
    if @disk
      assets = Env.get(side == 0 ? "TUREAL_LEFT_ASSETS" : "TUREAL_RIGHT_ASSETS")
      raise "Missing test assets for player [side]" if assets == nil
    tour = Tidelight:CoastalTour.new(assets,@root+"-[side]",true,nil,"tides")
    app = tour.study.game
    scene = app.coast.scene
    scene.late_backdrop = @verify || @mode == "Swell" || (@mode == "Sea" && side == 1)
    app.coast.graphics.change(13,-1) if @mirror && side == 1
    app.coast.graphics.change(10,2) if @reuse
    if @clouds && side == 1
      app.session.level.weather = Tidelight:Weather.preset(3)
      app.coast.sky(app.session.level.weather)
    if @mode == "Swell" && side == 1
      app.session.level.sea = Tidelight:SeaState.preset(3)
      app.coast.water(app.session.level.sea)
    scene.measure_backdrop = @compare && !@verify
    if side == 0
      app.coast.graphics.change(11) if @mode == "Sun"
      app.coast.graphics.change(12) if @mode == "Lamps"
    app.record_audio(@root+"-[side].wav")
    tour

  -> frame(tour,i,side,record)
    app = tour.study.game
    coast = app.coast
    scene = coast.scene
    film = coast.film
    # Force repeated pressure and recovery on the normal Fast policy.
    # Advance only its controller between frames, outside the clocks.
    if @reuse && film != nil
      film.reserve_targets(0) if side == 0 && film.target_budget > 0
      target = @step[(i / 4)%8]
      attempts = 0
      while film.percent != target
        slow = film.percent > target
        film.frame_time(slow ? ~40.0 : ~12.0,slow ? 2 : 0)
        attempts += 1
        raise "Unreachable pressure step" if attempts > 2000
    film.timings = [] if @stages && film != nil
    start = ccall("w_tu_time")
    cpu = ccall("w_tu_thread_time")
    tour.step
    tour.step
    tour.draw(false)
    submitted = ccall("w_tu_time")
    if @compare && record
      color = ByteArray.new(1440*900*4)
      raise "Readback" if !ccall("w_tu_read_rgba",color)
      planes = coast.film.view_snapshot
      # A camera cut can leave the first warm-up without any history.
      planes.push(ByteArray.new(0)) if @diagnose && planes.size == 3 && coast.film.moving == 0
      raise "Planes" if planes.size != 4 || planes.include?(nil)
      planes.push(color)
    ccall("w_tu_end")
    finish = ccall("w_tu_time")
    work = (ccall("w_tu_thread_time")-cpu)*1000
    raise "Draw [i]" if coast.film_error != "" || tour.tick != (i+1)*2
    return nil if !record
    if @reuse
      film = coast.film
      raise "Target reserve exceeded" if film.reserved_bytes > film.target_budget
      @peak = film.reserved_bytes if film.reserved_bytes > @peak
    if @mirror
      raise "Wrong reflection scale" if coast.film.mirror_width != (side == 0 ? 720 : 360)
    count = [scene.calls,scene.submitted,scene.solid_triangles,scene.local_shadows.faces,coast.film.moving]
    stats = [(finish-start)*1000,work,(submitted-start)*1000,ccall("w_tu_last_wait")]
    if @stages
      t = film.timings
      raise "Clock [i]" if t.size != 5
      stats = [(t[2]-t[1])*1000,(t[1]-t[0])*1000,(t[0]-start)*1000,(finish-t[2])*1000]
    if @compare
      stats = [scene.backdrop_samples]
    @rows.push("[@mode] [i] [side] [stats.join(" ")] [count.join(" ")]")
    [count,@compare ? planes : nil,scene.backdrop_samples,coast.film.reflected]

  # Count changed channels as ULPs for half floats, steps for RGBA8.
  # Save the first mismatched pair of each attachment for inspection.
  -> difference(a,b,stride,frame,k) (u8[] u8[] i64 i64 i64) i64
    changed = 0
    largest = 0
    offset = 0
    i = 0
    while i < a.size
      delta = a[i]-b[i]
      delta += 256*(a[i+1]-b[i+1]) if stride == 2
      if delta != 0
        changed += 1
        if delta.abs > largest
          largest = delta.abs
          offset = i
      i += stride
    << "Delta [frame] [k] [changed] [largest] [offset]"
    changed

  -> run
    players = [player(0),player(1)]
    saved = 0
    dumped = []
    begin
      [156,229,343,630,841].each ->(first)
        players.each ->(tour)
          while tour.tick < (first-6)*2
            tour.step
        (@length+6).times ->(j)
          i = first-6+j
          pair = [nil,nil]
          2.times ->(k)
            side = (i+k+(@reverse ? 1 : 0))%2
            pair[side] = frame(players[side],i,side,@diagnose || j >= 6)
          next if !@diagnose && j < 6
          a = pair[0]
          b = pair[1]
          raise "Counts [i]" if a[0] != b[0] || a[3] != b[3]
          if @compare && !@verify
            raise "Water [i] [a[2]] [b[2]]" if a[2] != 1440*900 || b[2] < 0 || b[2] > a[2]
            saved += a[2]-b[2]
          if @compare
            a[1].each_with_index ->(plane,k)
              other = b[1][k]
              raise "Different attachment sizes" if plane.size != other.size
              if plane != other
                raise "Mismatch [i] buffer [k]" if !@diagnose
                @different += difference(plane,other,(k == 0 || k == 4) ? 1 : 2,i,k)
                if !dumped.include?(k)
                  File.binwrite(@root+"-left-[k].bin",plane)
                  File.binwrite(@root+"-right-[k].bin",other)
                  << "Saved [@root] buffer [k]"
                  dumped.push(k)
      if @reuse
        a = players[0].study.game.coast.film
        b = players[1].study.game.coast.film
        raise "Reuse" if a.target_hits != 0 || b.target_hits == 0 || a.target_allocations != b.target_allocations+b.target_hits
        << "Reserve [a.target_allocations] [b.target_allocations] [b.target_hits] [@peak]"
        b.render_scale(100)
        raise "Retained after disabling" if b.reserved_bytes != 0
      players.each ->(tour)
        while tour.tick < Tidelight:Tides.frames*2
          tour.step
        raise "Rescue" if tour.study.voyage.status != "won"
    ensure
      players.each ->(tour) tour.close
    raise "Audio" if File.binread(@root+"-0.wav") != File.binread(@root+"-1.wav")
    raise "No savings" if @compare && !@verify && saved == 0
    raise "Different channels [@different]" if @different != 0
    @rows.each ->(line) << line
    total = (@length+(@diagnose ? 6 : 0))*5
    << "PASS [@mode] [total] matched frames, equal submissions, route and audio"
    << "PASS Sun, mirror, HDR, motion and final color. [saved] water samples rejected" if @compare && !@verify
    << "PASS Sun, mirror, HDR, motion and final color" if @compare && @verify

raise "Device" if !ccall("w_tu_open","Saltglass lighting",1440,900,!argv().include?("--present"))
begin
  BackdropTrial.new.run
ensure
  ccall("w_tu_close")
