# Camera moves on Glass Strait. Extra fences used for pass attribution
# never enter the end-to-end samples.
use ../game/app
GC.enable

-> statistics(label,values)
  v = values.sort
  n = v.size
  << "[label] [n] frames, median [v[(n-1) / 2]] p95 [v[(n*95-1) / 100]] ms"

-> measure(app,sky)
  coast = app.coast
  field = coast.scene.irradiance
  results = []
  work = []
  stages = []
  modes = ["Full","Culled","Strips","Rebased"]
  modes.each ->(m)
    results.push([])
    work.push([])
    stages.push([[],[],[],[]])
  [0,1,2,3,3,2,1,0].each ->(policy)
    field.cell_culling = policy > 0
    field.scroll_paths = policy == 3
    48.times ->(j)
      # Two island crossings and their reversals. Detail stays resident.
      x = [36,40,44,40][j%4]
      app.camera.reset(x,12,~12.5)
      coast.settle
      app.scenery.animate(~1.75)
      field.invalidate if policy < 2
      ticks = j >= 3 && j < 12 ? [] : nil
      field.timings = ticks
      cpu = ccall("w_tu_thread_time")
      start = ccall("w_tu_time")
      ccall("w_tu_begin",0x082236ff)
      coast.draw(~1.75)
      ccall("w_tu_end")
      elapsed = (ccall("w_tu_time")-start)*1000
      busy = (ccall("w_tu_thread_time")-cpu)*1000
      raise "Lighting bypassed" if coast.film_error != "" || !field.using_paths || field.voxels == 0
      raise "Missing strip" if policy >= 2 && j > 0 && (!field.scrolled || field.voxels != 36864)
      raise "Wrong ray coverage" if j > 0 && (field.updated_paths < field.path_count()) != (policy == 3)
      if ticks != nil
        raise "Timing coverage" if ticks.size != 5
        4.times ->(i) stages[policy][i].push((ticks[i+1]-ticks[i])*1000)
      if j >= 16
        results[policy].push(elapsed)
        work[policy].push(busy)
      if j == 23
        << "[sky] [policy] [field.voxels] voxels [field.updated_paths] paths [field.triangles] triangles [field.calls] calls"
  modes.each_with_index ->(label,k)
    statistics("[sky] [label] wall",results[k])
    statistics("[sky] [label] thread",work[k])
    costs = stages[k].map ->(list) (list.sort[8]*1000).round / ~1000.0
    << "[sky] [label] fenced plan / surface / paths / transport [costs] ms"

raise "Window" if !ccall("w_tu_open","Moving indirect light",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/moving-"+Random.uuid.to_s,true)
  app.act("map6")
  app.act("edit")
  app.frame()
  app.camera.tilt(~0.58)
  measure(app,"Short")
  app.coast.graphics.change(9)
  app.coast.graphics.change(7)
  measure(app,"Sky")
  app.coast.scene.close
ensure
  ccall("w_tu_close")
