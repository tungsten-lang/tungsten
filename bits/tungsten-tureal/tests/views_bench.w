# Run the release build. Compare the same animation with and without
# fine visibility. Each pair reverses order. Include HUD and completion.
use ../game/app
GC.enable

# --shading isolates both shadow indexing and shore lookup from culling.
# --sun and --water isolate one change. --soft compares the lighting
# filters with both optimizations on. --fence separates passes and
# includes their GPU wait. Measure normal frame times without --fence.
-> shading_test
  argv().include?("--shading") || argv().include?("--sun") || argv().include?("--water") || argv().include?("--soft")

-> route(players,label,rounds)
  shading = shading_test()
  soft = argv().include?("--soft")
  fenced = argv().include?("--fence")
  players.each ->(app)
    app.frame()
    app.coast.settle
    12.times -> app.frame()
  rounds.times ->(r)
    2.times ->(j)
      fine = (r+j)%2 == 1
      app = players[fine ? 1 : 0]
      coast = app.coast
      scene = coast.scene
      film = coast.film
      coast.overview.invalidate if !shading && fine && label == "overview"
      records = []
      18.times ->(i)
        film.timings = [] if fenced
        cpu = ccall("w_tu_thread_time")
        start = ccall("w_tu_time")
        app.frame()
        wall = (ccall("w_tu_time")-start)*1000
        work = (ccall("w_tu_thread_time")-cpu)*1000
        raise "Fallback" if coast.film_error != "" || coast.streamed != 0 || scene.irradiance.voxels != 0
        raise "Unexpected sun filter" if (scene.sun_radius > 0) != (soft && fine)
        if !shading && i == 0 && label == "overview"
          raise "Grouping" if coast.overview.active != fine
          records.push("First [r] [fine ? 1 : 0] [wall] [work] [coast.overview.bytes]")
        if i >= 2
          saved = scene.shadow_reused+film.mirror_reused+scene.reused
          draws = scene.shadow_calls+film.mirror_calls+scene.calls
          row = "View [label] [r] [fine ? 1 : 0] [wall] [work] [scene.casters] [film.reflected] [scene.submitted] [draws] [saved]"
          row += " [scene.solid_calls] [scene.shared_corners]" if shading
          if fenced
            ticks = film.timings
            row += " [(ticks[0]-start)*1000] [(ticks[1]-ticks[0])*1000] [(ticks[2]-ticks[1])*1000]"
          records.push(row)
      records.each ->(line) << line

raise "Window" if !ccall("w_tu_open","Coastal views",1440,900,true)
begin
  players = []
  [false,true].each ->(fine)
    app = Tidelight:App.new("assets","build/views-"+Random.uuid.to_s,true)
    app.act("map6")
    if argv().include?("--soft")
      app.coast.graphics.change(11) if fine
    elsif shading_test()
      app.coast.scene.solid_sun = fine || argv().include?("--water")
      app.coast.shore_lookup(fine || argv().include?("--sun"))
    else
      app.coast.scene.cell_culling = fine
    app.camera.reset(40,44,~12.5)
    players.push(app)
  only = argv().include?("--overview")
  route(players,"voyage",6) if !only
  players.each ->(app)
    app.act("edit")
    app.camera.reset(40,44,~12.5)
  route(players,"editor",6) if !only
  players.each ->(app) app.camera.reset(40,36,~85.0)
  route(players,"overview",only ? 12 : 6)
  if !only
    players.each ->(app)
      app.act("leave")
      app.act("map7")
      app.act("edit")
      app.camera.reset(10,9,~13.8)
    route(players,"market",6)
  players.each ->(app) app.coast.scene.close
ensure
  ccall("w_tu_close")
