use district
GC.enable

raise "Window" if !ccall("w_tu_open","District benchmark",1440,900,true)
begin
  [false,true].each ->(dense)
    players = [district(dense),district(dense)]
    players.each ->(player)
      10.times -> player.frame()
    4.times ->(trial)
      2.times ->(mode)
        local = (mode+trial)%2 == 1
        app = players[local ? 1 : 0]
        app.local_scenery = local
        level = app.session.level
        e = app.session.editor
        coast = app.coast
        scene = coast.scene
        ["+","-"].each ->(brush)
          e.brush = brush
          e.start
          records = []
          16.times ->(j)
            i = level.grid.index(32+j,44)
            cpu = ccall("w_tu_thread_time")
            start = ccall("w_tu_time")
            changed = app.stroke(-1,i)
            mid = ccall("w_tu_time")
            app.frame()
            ms = (ccall("w_tu_time")-start)*1000
            active = (ccall("w_tu_thread_time")-cpu)*1000
            raise "Fallback" if coast.film_error != "" || changed.size != 1 || coast.edit_cells != changed || coast.streamed > 0
            expected = level.props[i] == nil ? 0 : 1
            raise "Update count" if app.scenery.patched != local || app.scenery.updated != (local ? expected : level.props.size)
            records.push("Edit [level.props.size] [trial] [brush] [j] [local ? 1 : 0] [(mid-start)*1000] [active] [ms] [scene.casters] [scene.submitted] [app.scenery.updated]") if trial > 0
          e.finish
          records.each ->(record) << record
    players.each ->(player) player.coast.scene.close
ensure
  ccall("w_tu_close")
