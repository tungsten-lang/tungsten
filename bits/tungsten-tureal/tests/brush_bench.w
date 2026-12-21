# Paired strokes between two players. Measure the change and the
# complete frame with interface, submission and GPU completion.
use ../game/app
GC.enable

-> run(players,span,label)
  players.each ->(app)
    app.camera.reset(40,44,span)
    app.coast.settle
    6.times -> app.frame()
  4.times ->(r)
    ["f",".","g"].each ->(brush)
      2.times ->(j)
        local = (j+r)%2 == 1
        app = players[local ? 1 : 0]
        coast = app.coast
        editor = app.session.editor
        g = editor.level.grid
        editor.brush = brush
        editor.start
        prev = -1
        records = []
        16.times ->(k)
          i = g.index(32+k,44)
          mapped = coast.scene.mesh.mapped_bytes
          cpu = ccall("w_tu_thread_time")
          start = ccall("w_tu_time")
          if local
            changed = app.stroke(prev,i)
          else
            changed = editor.stroke(prev,i)
            app.rebuild
          mid = ccall("w_tu_time")
          app.frame()
          wall = (ccall("w_tu_time")-start)*1000
          work = (ccall("w_tu_thread_time")-cpu)*1000
          raise "Render fallback" if coast.film_error != "" || coast.streamed != 0
          prev = i
          if r > 0
            raise "Brush missed" if changed.size != 1
            records.push("Brush [label] [r] [brush] [local ? 1 : 0] [k] [wall] [(mid-start)*1000] [work] [coast.uploaded] [coast.copied] [coast.shore_bytes] [app.navigator.updated_rows] [coast.scene.casters] [coast.scene.submitted] [coast.scene.mesh.mapped_bytes-mapped] [coast.scene.mesh.mirror_bytes] [coast.overview.refreshed] [coast.scene.calls]")
        editor.finish
        records.each ->(record) << record

raise "Window" if !ccall("w_tu_open","Brush benchmark",1440,900,true)
begin
  players = []
  2.times ->(k)
    app = Tidelight:App.new("assets","build/brush-"+Random.uuid.to_s,true)
    app.coast.cache_edits = k == 1
    app.hud.clip_grid = k == 1
    app.act("map6")
    app.act("edit")
    players.push(app)
  run(players,~12.5,"close")
  run(players,~85.0,"wide")
  players.each ->(app) app.coast.scene.close
ensure
  ccall("w_tu_close")
