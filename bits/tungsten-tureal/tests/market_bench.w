# Use --release and run alone. Keep the fixtures, moonlight, sweeping
# beacons, sea and camera path identical while varying the light atlas.
use ../game/app
GC.enable

-> sources(coast,chart)
  list = []
  g = chart.grid
  chart.lamps.keys.sort.each ->(i)
    p = chart.lamps[i]
    if p.enabled?(true,false)
      list.push(p.light(i%g.width,coast.altitude(g,i),i / g.width))
  list

-> render_view(app,j,capture)
  t = ~1.75+j / ~60.0
  c = app.camera
  c.turn(~0.72+~0.005*j-c.yaw)
  app.scenery.animate(t)
  ccall("w_tu_begin",0x082236ff)
  app.coast.draw(t)
  raise "Fallback" if app.coast.film_error != ""
  if capture != ""
    raise "Capture failed" if !ccall("w_tu_capture",capture)
  ccall("w_tu_end")

# Force a new local shadow atlas at each sample. The light list, animated
# pose, warm voxel grid and camera are the same for both visibility tests.
-> measure_faces(app,count)
  atlas = app.coast.scene.local_shadows
  times = [[],[],[]]
  cpu = [[],[],[]]
  triangles = [0,0,0]
  modes = ["immediate","batched","filtered"]
  [0,1,2,2,1,0].each ->(k)
    atlas.batched = k != 0
    atlas.segment_culling = k == 2
    if times[k].size == 0
      atlas.invalidate
      render_view(app,0,"build/faces-[count]-[k].png")
      triangles[k] = atlas.triangles
      << "[count] lamps, [modes[k]], [atlas.faces] faces, [atlas.triangles] triangles, [atlas.calls] draws"
    12.times ->(j)
      atlas.invalidate
      start = ccall("w_tu_time")
      render_view(app,0,"")
      ms = (ccall("w_tu_time")-start)*1000
      if j >= 2
        times[k].push(ms)
        cpu[k].push(atlas.ms)
  [1,2].each ->(k)
    raise "Shadow path changed the frame" if File.binread("build/faces-[count]-0.png") != File.binread("build/faces-[count]-[k].png")
  raise "Changed draw list" if triangles[1] != triangles[0]
  raise "No triangle reduction" if triangles[2] >= triangles[1]
  times.each_with_index ->(samples,k)
    ordered = samples.sort
    << "[count] lamps, [modes[k]], [ordered.size] atlas rebuilds, p50 [ordered[9]] ms, p95 [ordered[18]] ms, shadow CPU p50 [cpu[k].sort[9]] ms"
  atlas.segment_culling = true
  atlas.batched = true

raise "window" if !ccall("w_tu_open","Night Market benchmark",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/market-bench-"+Random.uuid.to_s,true)
  app.act("map7")
  app.act("edit")
  app.frame()
  coast = app.coast
  scene = coast.scene
  app.camera.reset(10,9,~13.8)
  app.camera.tilt(~0.58)
  coast.settle
  authored = sources(coast,app.session.level)
  raise "Unexpected chart" if authored.size != 40 || scene.light_grid.count != authored.size
  # Distribute the extra lamps evenly, so this measures a dense harbor
  # and not the worst case of 256 coincident spheres.
  dense = authored.dup
  216.times ->(j)
    p = Tidelight:Lamp.new(j%8,1,2,4,j%9,"always",0)
    dense.push(p.light(1+j%18,~0.4,2+j / 18))
  sets = [[],authored,dense]
  times = [[],[],[]]
  # Reverse order on the second lap to reduce bias from warming up.
  [0,1,2,2,1,0].each ->(k)
    scene.stationary(sets[k])
    grid = scene.light_grid
    raise "Grid count" if grid.count != sets[k].size
    if times[k].size == 0
      start = ccall("w_tu_time")
      render_view(app,0,"")
      cold = (ccall("w_tu_time")-start)*1000
      atlas = scene.local_shadows
      << "[atlas.pixels] px, first frame [cold] ms, [atlas.faces] faces, [atlas.triangles] depth triangles"
      render_view(app,0,"build/harbor-[grid.count].png")
      if k == 1
        coast.graphics.change(6)
        render_view(app,0,"build/harbor-direct.png")
        coast.graphics.change(6)
        scene.irradiance.invalidate
        start = ccall("w_tu_time")
        render_view(app,0,"")
        << "Volume rebuild frame [(ccall("w_tu_time")-start)*1000] ms, [scene.irradiance.calls] geometry calls"
        render_view(app,0,"build/harbor-restored.png")
        raise "Stale field" if File.binread("build/harbor-40.png") != File.binread("build/harbor-restored.png")
        raise "Missing bounce" if File.binread("build/harbor-40.png") == File.binread("build/harbor-direct.png")
      raise "unexpected redraw" if scene.local_shadows.rendered != 0
      << "[grid.count] stationary, [grid.peak] maximum candidates per cell, [grid.references] references"
    10.times ->(j) render_view(app,j-10,"")
    90.times ->(j)
      start = ccall("w_tu_time")
      render_view(app,j,"")
      times[k].push((ccall("w_tu_time")-start)*1000)
  sets.each_with_index ->(set,k)
    ordered = times[k].sort
    n = ordered.size
    p50 = ordered[(n-1)*50 / 100]
    p95 = ordered[(n-1)*95 / 100]
    << "[set.size] stationary, [n] frames, p50 [p50] ms, p95 [p95] ms"
  raise "No lighting" if File.binread("build/harbor-0.png") == File.binread("build/harbor-40.png")
  raise "No stress lights" if File.binread("build/harbor-256.png") == File.binread("build/harbor-40.png")
  sets.each ->(lamps)
    scene.stationary(lamps)
    measure_faces(app,lamps.size)
  scene.close
ensure
  ccall("w_tu_close")
