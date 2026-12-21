# Inspect a running editor, including the inactive state, without reading
# back lighting data inside the application.
use ../game/app
GC.enable

-> panel(app,name)
  app.frame("build/grid-[name].png")
  raise "Graphics" if app.coast.film_error != ""
  File.binread("build/grid-[name].png")

-> paint(app)
  edit = app.session.editor
  edit.use_tool("terrain")
  edit.brush = "^"
  i = edit.level.grid.index(21,39)
  edit.start
  edit.paint(i)
  edit.finish
  app.rebuild

raise "Window" if !ccall("w_tu_open","Editor grid",1440,900,true)
begin
  root = "build/grid-player-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  v = app.coast.scene.irradiance
  raise "Inactive grid" if v.view(nil,0,0,256,256,0,24,0,~0.6,100)
  [[4,1],[-1,24],[0,25],[0,0],[1,~1.5]].each ->(args)
    failed = false
    begin
      v.view(nil,0,0,256,256,args[0],args[1],0,~0.6,100)
    rescue error
      failed = true
    raise "Accepted invalid grid channel or layer count" if !failed
  app.act("map6")
  app.act("edit")
  app.camera.reset(21,39,~10.0)
  app.coast.settle
  app.frame()
  scene = app.coast.scene
  f = scene.irradiance
  surfaces = f.surface_snapshot
  paths = f.path_snapshot
  pics = []
  4.times ->(i)
    app.act("grid")
    g = app.profiler.grid
    raise "Invalid channel" if g.channel != i
    pic = panel(app,i)
    raise "Duplicate grid view [i]" if pics.include?(pic)
    pics.push(pic)
    raise "Grid changed" if f.voxels > 0 || f.surface_snapshot != surfaces || f.path_snapshot != paths
  app.act("grid")
  raise "Grid failed to close" if app.profiler != nil
  app.act("grid")
  paint(app)
  panel(app,"edit")
  raise "Edit did not reach grid" if f.voxels <= 0 || f.surface_snapshot == surfaces
  app.session.editor.undo
  app.rebuild
  panel(app,"undo")
  raise "Undo failed" if f.surface_snapshot != surfaces || f.path_snapshot != paths
  app.coast.graphics.change(6)
  panel(app,"off")
  raise "Displayed stale grid" if f.view(scene,0,0,50,50,1,24,0,~0.62,100)
  app.coast.graphics.change(6)
  panel(app,"on")
  raise "Grid not restored" if f.surface_snapshot != surfaces
  app.act("profile")
  raise "Stats hidden" if app.profiler == nil || app.profiler.grid != nil
  app.act("profile")
  raise "Stats did not close" if app.profiler != nil
  raise "Wrote player state" if File.directory?(root)
  << "PASS editor views, unmodified surfaces and paths, edit, undo, disabled lighting, restoration and F3"
  scene.close
ensure
  ccall("w_tu_close")
