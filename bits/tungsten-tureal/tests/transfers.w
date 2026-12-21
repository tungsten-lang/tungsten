# Compare native instance and mesh uploads on identical streamed views.
# Keep the planner active and render the audio block for every measured
# frame. All commands come from the campaign proof, independent of the pin.
use ../game/app
GC.enable

-> player(root,stream,patch,versions)
  app = Tidelight:App.new("assets",root,true)
  scene = app.coast.scene
  scene.reserve_instances(stream ? 8192 : 0)
  scene.mesh.optimize_patches(patch)
  app.coast.tides.resize(0) if !versions
  app.act("map6")
  app.camera.reset(40,44,~12.5)
  app.coast.settle
  app.record_audio(root+".wav")
  app.act("plan")
  app.act("port_pin")
  6.times -> app.frame()
  app

-> planes(app)
  pixels = ByteArray.new(1440*900*4)
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  frames = app.coast.film.view_snapshot
  raise "Missing plane" if frames.include?(nil)
  frames.push(pixels)
  frames

-> check_frame(a,b,j)
  a.each_with_index ->(f,i)
    raise "Order [j], plane [i]" if f != b[i]

-> passage(bench,reverse,mode)
  root = "build/transfers-"+Random.uuid.to_s
  a = root+"-a"
  b = root+"-b"
  tides = mode == "tides"
  players = [player(a,tides,tides,false),player(b,mode != "terrain",mode != "instances",tides)]
  route = File.read("tests/strait.route").strip.split(" ").map ->(i) i.to_i
  records = []
  hits = 0
  route.each_with_index ->(i,j)
    frame = [nil,nil]
    counts = [nil,nil]
    2.times ->(k)
      side = (j+k+reverse)%2
      app = players[side]
      v = app.session.voyage
      coast = app.coast
      scene = coast.scene
      app.camera.reset(v.pos%80,v.pos / 80,~12.5)
      app.camera.turn((j / 21)*~1.570796327)
      prior = scene.instance_stats
      patch = scene.mesh.patch_stats
      cpu = ccall("w_tu_thread_time")
      start = ccall("w_tu_time")
      app.order(i)
      middle = ccall("w_tu_time")
      order_cpu = (ccall("w_tu_thread_time")-cpu)*1000
      app.frame()
      finish = ccall("w_tu_time")
      work = (ccall("w_tu_thread_time")-cpu)*1000
      wait = ccall("w_tu_last_wait")
      raise "Command [j]" if v.log.size != j+1 || coast.film_error != ""
      raise "Planner closed" if j+1 < route.size && !app.hud.planner.active
      counts[side] = [coast.rebuilt,coast.triangles,scene.casters,scene.submitted,scene.calls,scene.shadow_calls]
      tide = coast.tides
      raise "Inactive reserve" if (!tides || side == 0) && tide.reserve.bytes > 0
      raise "Budget" if tide.reserve.bytes > tide.reserve.limit
      hits += tide.hits
      if bench
        transfers = scene.instance_stats
        writes = scene.mesh.patch_stats
        values = [(finish-start)*1000,(middle-start)*1000,work,wait]
        4.times ->(t) values.push(transfers[t+2]-prior[t+2])
        4.times ->(t) values.push(writes[t]-patch[t])
        if tides
          counts[side].each ->(n) values.push(n)
          values.push(tide.hits)
          values.push(tide.misses)
          values.push(tide.restored)
          values.push(tide.reserve.bytes)
          values.push(coast.uploaded)
          values.push(coast.copied)
          values.push(order_cpu)
          records.push("Transfer [mode] [j] [i] [side] [values.join(" ")]")
        else
          records.push("Transfer [mode] [j] [i] [side] [values.join(" ")] [counts[side].join(" ")]")
      else
        frame[side] = planes(app)
      app.animate(~2.0)
    raise "Submission [j]" if counts[0] != counts[1]
    check_frame(frame[0],frame[1],j) if !bench
  players.each ->(app)
    raise "Victory" if app.session.voyage.status != "won"
    app.finish_audio
    app.coast.scene.close
  raise "Audio" if File.binread(a+".wav") != File.binread(b+".wav")
  raise "No tide hits" if tides && hits <= 0
  << "Restored [hits] terrain versions" if tides
  records.each ->(line) << line
  << "PASS [mode] [route.size] paired orders, active planner, streamed terrain, matching audio and safe return"

present = argv().include?("--present")
raise "Use --bench for presentation" if present && !argv().include?("--bench")
raise "Window" if !ccall("w_tu_open","Glass Strait transfers",1440,900,!present)
begin
  args = argv()
  mode = args.include?("--tides") ? "tides" : args.include?("--terrain") ? "terrain" : (args.include?("--instances") ? "instances" : "both")
  passage(args.include?("--bench"),args.include?("--reverse") ? 1 : 0,mode)
ensure
  ccall("w_tu_close")
