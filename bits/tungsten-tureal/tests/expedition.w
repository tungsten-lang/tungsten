use ../game/app

# Exercise every transition, through actual rendered motion and a second
# uninterrupted watch of the winning recording. Keep it opt-in for CI.
GC.enable
raise "window" if !ccall("w_tu_open","Glass Strait endurance",1280,800,true)

+ VoyageRun
  -> new(@app)
    @coast = @app.coast
    @session = @app.session
    @orders = File.read("tests/strait.route").strip.split(" ").map ->(i) i.to_i
    @frames = 0
    @peak = 0
    @voices = 0
    @audible = 0
    @built = 0
    @samples = []
    @commands = []

  -> frame
    @app.frame
    now = ccall("w_tu_time")
    @samples.push((now-@last)*1000) if @frames > 5
    @last = now
    @frames += 1
    @peak = [@peak,@coast.stream.resident.size].max
    @built += @coast.streamed
    raise "Stream budget" if @coast.streamed > @coast.stream_budget
    if @app.sound != nil
      @voices = [@voices,@app.sound.mix.voices.size].max
      @audible = [@audible,@app.sound.ambience.field.active.size].max

  -> play
    @app.act("map6")
    @app.follow
    frame()
    @orders.each_with_index ->(i,j)
      start = ccall("w_tu_time")
      @app.order(i)
      @commands.push((ccall("w_tu_time")-start)*1000)
      v = @session.voyage
      raise "Lost order [j]" if v.log.size != j+1
      ticks = (v.trail.size*60 / ~2.65).floor+2
      [ticks,8].max.times -> frame()
    raise "Incomplete" if @session.voyage.status != "won" || @session.voyage.rescued != 2
    << "PASS [@frames] follow frames through [@orders.size] commands"
    summary("Order including rebuild",@commands)

  -> watch
    @app.act("watch6")
    # Orbit above a wider area than the follow run, with no camera cuts.
    c = @app.camera
    c.reset(40,36,~34.0)
    count = 0
    while @session.replay.running
      c.turn(~0.001)
      frame()
      count += 1
      raise "Replay stalled" if count > 16000
    45.times -> frame()
    raise "Replay mismatch" if @session.voyage.status != "won" || @session.voyage.log != @orders
    @app.act("stop_replay")
    raise "Resume" if @session.mode != "play" || @session.voyage.status != "won"
    raise "Streaming inactive" if @built < @coast.sectors.size
    << "PASS [count] continuous replay frames, [@frames] total, [@peak] peak full chunks, [@built] chunks generated"
    summary("Frame including orders",@samples)
    if @app.sound != nil
      m = @app.sound.mix
      raise "Drift" if m.clock != @frames*800
      raise "Mix failed" if m.dropped > 0 || @audible < 2 || @audible > 8
      << "PASS [m.clock] stereo frames, [@voices] peak voices, [@audible] active point sources, no voice drops"
      @app.finish_audio

  -> summary(label,samples)
    sorted = samples.sort
    n = sorted.size
    slow = samples.count ->(t) t > ~16.66666667
    << "[label] in ms, p50 [sorted[(n-1) / 2]], p95 [sorted[(95*n+99) / 100-1]], p99 [sorted[(99*n+99) / 100-1]], [slow] of [n] above 16.67 ms"

begin
  app = Tidelight:App.new(Env.get("TUREAL_ASSETS") || "assets","build/soak-" + Random.uuid.to_s,true)
  if argv().size == 2 && argv()[0] == "--mix"
    path = argv()[1]
    raise "Choose a new WAV path" if File.exist?(path)
    app.record_audio(path)
  voyage = VoyageRun.new(app)
  voyage.play
  voyage.watch
  app.coast.scene.close
ensure
  ccall("w_tu_close")
