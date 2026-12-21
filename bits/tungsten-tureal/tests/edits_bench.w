# Run alone in release mode. Each sample includes a one-cell terrain edit,
# mesh upload, light updates, scene rendering and offscreen GPU completion.
use ../game/app
GC.enable

-> refresh(app,i,height,full,capture)
  app.session.level.grid.heights[i] = height
  app.rebuild
  coast = app.coast
  coast.scene.invalidate_geometry if full
  app.scenery.animate(~1.75)
  ccall("w_tu_begin",0x082236ff)
  coast.draw(~1.75)
  raise "Lighting fallback" if coast.film_error != ""
  if capture != ""
    raise "Capture failed" if !ccall("w_tu_capture",capture)
  ccall("w_tu_end")

raise "window" if !ccall("w_tu_open","Terrain editing benchmark",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/edits-"+Random.uuid.to_s,true)
  app.act("map7")
  app.act("edit")
  app.frame()
  app.camera.reset(10,9,~13.8)
  app.camera.tilt(~0.58)
  app.coast.settle
  scene = app.coast.scene
  g = app.session.level.grid
  i = g.width*9+10
  raise "Unexpected chart" if g.tiles[i] != "g" || scene.light_grid.count != 40
  base = g.heights[i]
  atlas = scene.local_shadows
  field = scene.irradiance
  refresh(app,i,base,true,"build/edit-base.png")
  [false,true].each ->(full)
    refresh(app,i,base+2,full,"build/edit-up-[full].png")
    << "Full [full], [atlas.faces] faces, [atlas.calls] depth calls, [field.calls] volume calls, [field.voxels] voxels on [field.slices] layers"
    raise "No local update" if !full && (atlas.faces == 0 || atlas.faces >= 264 || field.voxels == 0 || field.voxels >= 96*96*24)
    refresh(app,i,base,full,"build/edit-down-[full].png")
    raise "Stale terrain" if File.binread("build/edit-base.png") != File.binread("build/edit-down-[full].png")
  raise "Stale lighting" if File.binread("build/edit-up-true.png") != File.binread("build/edit-up-false.png")
  raise "Invisible edit" if File.binread("build/edit-base.png") == File.binread("build/edit-up-true.png")
  times = [[],[]]
  [0,1,1,0].each ->(k)
    54.times ->(j)
      start = ccall("w_tu_time")
      refresh(app,i,base+2*(1-j%2),k == 1,"")
      ms = (ccall("w_tu_time")-start)*1000
      times[k].push(ms) if j >= 4
  times.each_with_index ->(samples,k)
    t = samples.sort
    late = t.select(->(s) s > ~16.67).size
    << "Full [k == 1], [t.size] frames, p50 [t[49]] ms, p95 [t[94]] ms, p99 [t[98]] ms, [late] over 16.67 ms"
  scene.close
ensure
  ccall("w_tu_close")
