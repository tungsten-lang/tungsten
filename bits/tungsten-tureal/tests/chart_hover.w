# Feed the actual plan view and normal application frame, including its
# HUD. Ignore pointer crossings, release while hidden and re-aim on drag.
use ../game/app
GC.enable

-> aim(app,x,z,frames,shot = "")
  n = app.navigator
  c = app.camera
  old = [c.x,c.z,c.span]
  frames.times ->(i)
    n.hover(n.view.sx(x),n.view.sy(z),~1.0 / 60,false)
    app.frame(i == frames-1 ? shot : "")
    raise "Hover moved camera" if [c.x,c.z,c.span] != old
  n.hint

-> click(app,x,z)
  n = app.navigator
  destination = n.destination
  raise "Missed point" if !n.point(n.view.sx(x),n.view.sy(z),true,true)
  raise "Click state" if n.hint != nil || !n.view.dragging
  c = app.camera
  raise "Wrong focus" if destination != nil && [c.x,c.z,c.span] != [destination.x,destination.z,destination.span]
  app.frame()
  n.point(0,0,false,false)

raise "Window" if !ccall("w_tu_open","Chart hover",1440,900,true)
begin
  root = "build/hover-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  app.act("map6")
  app.act("edit")
  c = app.coast
  n = app.navigator
  f = c.scene.irradiance
  app.camera.reset(40,36,~85.0)
  3.times -> app.frame()
  raise "Hidden chart" if !n.visible
  raise "Too early" if aim(app,61,53,5) != nil
  a = aim(app,61,53,7,"build/chart-building.png")
  raise "Expected partial" if a == nil || a.ready || a.layers == 0
  n.hover(0,0,~0.1,false)
  raise "Leaked partial" if n.hint != nil || f.history.staging != nil
  raise "Pointer crossing" if aim(app,21,39,2) != nil
  a = aim(app,21,39,18,"build/chart-ready.png")
  raise "No prediction" if !a.ready
  click(app,21,39)
  raise "Arrival" if !f.predicted || f.updated_paths > 0 || f.voxels > 0 || c.prepared != 2
  c.settle
  app.frame()
  app.act("profile")
  app.frame()
  a = aim(app,61,53,20,"build/chart-profile.png")
  raise "No second preview" if !a.ready
  n.layout(false)
  raise "Hidden hint" if n.hint != nil || n.destination != nil
  app.frame()
  click(app,35,21)
  raise "Unannounced jump" if f.predicted || f.voxels == 0
  app.act("profile")
  app.act("leave")
  app.camera.reset(40,36,~85.0)
  3.times -> app.frame()
  raise "Play mode" if app.session.mode != "play" || !n.visible
  a = aim(app,61,53,20,"build/chart-play.png")
  raise "Play preview" if !a.ready
  click(app,61,53)
  raise "Play arrival" if !f.predicted || f.updated_paths > 0
  raise "No drag" if !n.point(n.view.sx(18),n.view.sy(30),true,true)
  old = app.camera.x
  raise "Drag lost" if !n.point(-15,-30,false,true) || old == app.camera.x
  n.point(0,0,false,false)
  raise "Stuck capture" if n.view.dragging
  raise "Unexpected player data" if File.directory?(root)
  << "PASS chart dwell, miss, hover, cancel, editor, play, immediate click, profile layout and drag"
  c.scene.close
ensure
  ccall("w_tu_close")
