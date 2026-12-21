use district
GC.enable

raise "Window" if !ccall("w_tu_open","Transform and recovery timings",1440,900,true)
begin
  root = "build/nudge-"+Random.uuid.to_s
  app = district(true,root)
  app.local_scenery = !argv().include?("--full")
  trace = argv().include?("--trace")
  level = app.session.level
  app.act("select")
  app.place(level.grid.index(38,44))
  editor = app.session.editor
  raise "No mill" if editor.object.key != "mill" || editor.selected < 0
  6.times -> app.frame()
  rounds = trace ? 21 : 4
  rounds.times ->(trial)
    ["turn+","size+","west","lift+","north","east","lift-","south","size-","turn-"].each ->(action)
      if trace
        runs = GC.count
        cpu = ccall("w_tu_thread_time")
      start = ccall("w_tu_time")
      app.act(action)
      middle = ccall("w_tu_time")
      edit = ccall("w_tu_thread_time") if trace
      app.frame()
      finish = ccall("w_tu_time")
      if trace
        spent = ccall("w_tu_thread_time")
        collections = GC.count-runs
        wait = ccall("w_tu_last_wait")
        scene = app.coast.scene
        film = app.coast.film
        if trial > 0
          << "Trace [trial] [action] [(middle-start)*1000] [(finish-start)*1000] [(edit-cpu)*1000] [(spent-cpu)*1000] [wait] [collections] [scene.shadow_ms] [film.mirror_ms] [scene.color_ms] [film.post_ms]"
      else
        encoded = level.encode
        total = ccall("w_tu_time")
        raise "Stale data" if File.read(root+"/recovery.isle") != encoded
        << "Nudge [trial] [action] [(middle-start)*1000] [(finish-start)*1000] [(total-finish)*1000] [app.scenery.updated]" if trial > 0
      raise "Fallback" if app.coast.film_error != ""
      raise "Wrong writes" if app.scenery.updated != (app.local_scenery ? 1 : 2880)
    # Keep the full verification encode outside each ten-frame trace.
    raise "Stale trace" if trace && File.read(root+"/recovery.isle") != level.encode
  app.coast.scene.close
ensure
  ccall("w_tu_close")
