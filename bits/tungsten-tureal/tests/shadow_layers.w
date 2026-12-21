# Same animated Windward dusk, independent engines and histories. Time
# normal end-to-end frames separately from the exact GPU readback run.
use ../game/tour
GC.enable

# Only allocated faces have meaning when a lamp is removed without
# shrinking the underlying square texture. Compare the last partial row
# too. Restoration must be exact again when a retired slot is reused.
-> live_tiles_equal(a,b,faces,columns,tile) (u8[] u8[] i64 i64 i64) i64
  y = 0
  while y*columns < faces
    n = faces-y*columns
    n = columns if n > columns
    line = 0
    while line < tile
      p = (y*tile+line)*tile*columns*4
      stop = p+n*tile*4
      while p < stop
        return 0 if a[p] != b[p]
        p += 1
      line += 1
    y += 1
  1

+ ShadowTrial
  -> new(@mode)
    @root = "build/shadow-trial-"+Random.uuid.to_s

  -> player(side)
    tour = Tidelight:CoastalTour.new("assets",@root+"-[side]",true,nil,"windward")
    tour.toggle(72)
    game = tour.study.game
    game.record_audio(@root+"-[side].wav")
    atlas = game.coast.scene.local_shadows
    atlas.auto_layers = side == 1 || @mode != "Layers"
    atlas.coalesce = side == 1 || @mode != "Copies"
    game.coast.graphics.change(12) if side == 1 && @mode == "Disk"
    tour

  -> frame(tour,i,measure)
    coast = tour.study.game.coast
    scene = coast.scene
    a = scene.local_shadows
    thread = ccall("w_tu_thread_time")
    start = ccall("w_tu_time")
    tour.step
    tour.step
    tour.draw(true)
    ccall("w_tu_end")
    elapsed = (ccall("w_tu_time")-start)*1000
    cpu = (ccall("w_tu_thread_time")-thread)*1000
    raise "Fallback" if coast.film_error != "" || tour.tick != 2*(i+1)
    counts = [a.faces,scene.submitted,scene.casters,scene.calls,scene.shadow_calls,coast.film.moving]
    if measure
      return [counts,"[elapsed] [cpu] [ccall("w_tu_last_wait")] [a.ms] [a.calls] [a.triangles] [a.copies] [a.copy_pixels] [counts.join(" ")]"]
    rgba = u8[1440*900*4]
    raise "Readback" if !ccall("w_tu_read_rgba",rgba)
    [counts,rgba,coast.film.view_snapshot,a.snapshot]

  # Move a skinned actor and the light attached to its hand across
  # the static edit boundary. Force a fresh reference at every pose.
  -> crew(players)
    12.times ->(i)
      pair = players.map ->(tour)
        app = tour.study.game
        app.act("undo") if i == 4
        app.act("redo") if i == 7
        coast = app.coast
        atlas = coast.scene.local_shadows
        atlas.invalidate if tour == players[0]
        coast.courier.visible = i < 8 || i >= 10
        coast.courier.place(~11.4+i*~0.22,~0.23,~9.6)
        t = ~24.0+i*~0.12
        coast.keeper.move(t,i*~0.13,~1.0)
        app.scenery.animate(t)
        ccall("w_tu_begin",0xff)
        coast.draw(t)
        ccall("w_tu_end")
        raise "Crew lost" if !coast.courier.moving_caster
        atlas.snapshot
      a = players[0].study.game.coast.scene.local_shadows
      b = players[1].study.game.coast.scene.local_shadows
      count = i == 8 || i == 9 ? 22 : 23
      raise "Crew topology" if a.masks.size != count || b.masks.size != count || a.columns != b.columns || a.pixels != b.pixels
      raise "Crew shadow [i]" if pair.include?(nil) || live_tiles_equal(pair[0],pair[1],count*6,a.columns,a.pixels) == 0
    << "PASS all active tiles at 12 crew poses including undo, redo, departure and return"

  -> compare(bench,first)
    players = [player(0),player(1)]
    log = []
    changed = 0
    last = nil
    begin
      cut = 593
      players.each ->(tour)
        while tour.tick < (cut-9)*2
          tour.step
        9.times ->(j)
          tour.step
          tour.step
          tour.draw(true)
          ccall("w_tu_end")
      48.times ->(j)
        i = cut+j
        pair = [nil,nil]
        2.times ->(k)
          side = (first+j+k)%2
          pair[side] = frame(players[side],i,bench)
          log.push("[@mode] [i] [side] [pair[side][1]]") if bench
        raise "Submissions [i]" if pair[0][0] != pair[1][0]
        if !bench
          a = pair[0][3]
          b = pair[1][3]
          raise "Missing atlas" if a == nil || b == nil
          if a != b
            File.binwrite("build/shadow-old.bin",a)
            File.binwrite("build/shadow-new.bin",b)
            raise "Atlas [i]"
          changed += 1 if last != nil && a != last
          last = a
          raise "Missing plane" if pair[0][2].include?(nil) || pair[0][2].size != 4
          pair[0][2].each_with_index ->(data,id)
            raise "Layer [i] [id]" if data != pair[1][2][id]
          raise "Resolve [i]" if pair[0][1] != pair[1][1]
      atlas = players[1].study.game.coast.scene.local_shadows
      raise "Missing cache" if !atlas.using_layers || atlas.copies == 0 || atlas.faces <= atlas.copies
      raise "No wind" if !bench && changed == 0
      crew(players) if !bench && @mode == "Layers"
    ensure
      players.each ->(tour) tour.close
    raise "Audio" if File.binread(@root+"-0.wav") != File.binread(@root+"-1.wav")
    log.each ->(line) << line
    << "PASS [changed] shadow transitions, 48 exact atlases, sun, mirror, HDR, motion, display" if !bench
    << "PASS [@mode] 48 pairs of Windward dusk frames with identical submissions outside the atlas and identical audio"

raise "Window" if !ccall("w_tu_open","Shadow layers",1440,900,true)
begin
  mode = argv().include?("--copies") ? "Copies" : argv().include?("--disk") ? "Disk" : "Layers"
  ShadowTrial.new(mode).compare(argv().include?("--bench") || mode == "Disk",argv().include?("--reverse") ? 1 : 0)
ensure
  ccall("w_tu_close")
