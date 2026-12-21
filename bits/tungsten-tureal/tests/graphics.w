# Compiled GUI integration check. Run from the bit directory with ./compile.
use ../game/app
raise "window" if !ccall("w_tu_open","Tidelight",1280,720,true)
begin
  app = Tidelight:App.new("assets", "build/testing-" + Random.uuid.to_s, true)
  app.frame()
  raise "fog leaked props" if app.scenery.visible <= 0 || app.scenery.visible >= app.session.level.props.size
  app.order(143)
  app.frame()
  app.act("edit")
  raise "editor fog" if app.scenery.visible != app.session.level.props.size
  original = app.session.level.encode
  app.act("objects")
  app.act("next_model")
  app.place(30)
  app.act("turn+")
  app.act("east")
  app.act("size+")
  app.act("lift-")
  app.act("move")
  app.place(31)
  prop = app.session.level.props[31]
  raise "transform UI" if prop == nil || prop.encode != "jetty 1 110 5 0 -5" || app.session.level.props[30] != nil
  app.act("undo")
  app.act("redo")
  app.act("erase")
  app.place(31)
  app.act("terrain")
  raise "object round trip" if app.session.level.encode != original
  << "PASS scenery fog, placement, transform controls, move and erase"
  app.act("check")
  raise "chart check" if app.session.editor.report.issues.size > 0
  app.frame("build/inspector.png")
  before = app.session.editor.level.encode
  app.act("inspect")
  preview = app.inspector
  raise "missing preview" if preview.kind != "MATERIAL"
  preview.scene.channel_view = 3
  app.frame("build/normal-view.png")
  preview.open("assets/models/cutter.obj")
  raise "model drop" if preview.kind != "MODEL"
  app.frame("build/obj-view.png")
  raise "OBJ triangles" if preview.scene.submitted != 516
  preview.open("assets/models/cutter.png")
  raise "texture drop" if preview.kind != "TEXTURE"
  preview.try_open("build/missing-model.glb")
  raise "lost texture" if preview.kind != "TEXTURE" || preview.notice == ""
  app.frame("build/texture-view.png")
  preview.open("assets/materials/rocky_terrain_02")
  app.inspection("apply")
  app.act("material")
  raise "terrain surface" if app.inspector != nil || app.session.level.ground == nil || app.scenery.surfaces.slots.size != 1
  app.act("tile+")
  app.act("blend+")
  app.act("box")
  style = app.session.level.ground
  raise "material settings" if style.projection != "box" || style.tile != 50 || style.strength != 40
  app.frame("build/surface-panel.png")
  app.act("original")
  raise "reset chart" if app.session.editor.level.encode != before || app.scenery.surfaces.slots.size != 0
  app.act("undo")
  raise "undo surface" if app.session.level.ground.signature != style.signature
  app.act("redo")
  app.act("surface")
  << "PASS asset inspector, chart material, terrain reload and chart restoration"
  app.act("brush7")
  raise "brush" if app.session.editor.brush != "P"
  app.act("grow")
  raise "stale report" if app.session.editor.report != nil
  app.act("undo")
  app.act("save")
  app.act("new")
  app.act("test")
  raise "invalid play" if app.session.mode != "edit"
  app.frame("build/issues.png")
  app.act("open")
  app.act("test")
  raise "playtest" if app.session.mode != "test"
  app.act("edit")
  app.act("leave")
  raise "resume" if app.session.voyage.pos != 143
  app.act("map2")
  raise "map" if app.session.index != 2
  app.act("shader")
  app.act("menu")
  app.act("shadows")
  app.frame("build/shadow-menu.png")
  3.times -> app.act("shadows")
  app.act("menu")
  app.act("survey")
  app.act("rest")
  raise "rest" if app.session.voyage.day != 2
  app.frame("build/reach.png")
  start = ccall("w_tu_time")
  120.times -> app.frame()
  elapsed = ccall("w_tu_time") - start
  << "120 frames in [elapsed] s"
  << "PASS in-game actions"
  app.act("atlas")
  raise "atlas" if !app.browsing
  app.frame("build/keepers.png")
  app.act("map3")
  raise "rescue" if app.browsing || app.session.voyage.crews != 2 || app.coast.high
  app.act("edit")
  app.act("copy")
  app.act("brush10")
  raise "sandbar" if app.session.editor.brush != "s"
  app.act("brush11")
  raise "camp" if app.session.editor.brush != "R"
  before = app.session.level.encode
  app.act("tide")
  app.frame("build/high-preview.png")
  raise "destructive preview" if !app.coast.high || app.session.level.encode != before
  app.act("test")
  raise "preview leaked" if app.coast.high
  win = [94,92,95,-1,99,100,100,-1,102,97]
  win.each ->(n)
    raise "test order [n]" if !app.session.order(n)
  raise "playtest proof" if app.session.proof == nil || app.session.records[3] != nil
  app.act("edit")
  app.act("check")
  app.frame("build/proof.png")
  app.act("solution")
  app.act("seek2")
  app.frame("build/follower.png")
  raise "crew model" if !app.coast.companion.visible || app.session.replay.cursor != 2
  app.act("prev")
  raise "rewind follower" if app.coast.companion.visible
  app.act("step")
  app.act("pause")
  app.playback(~1.0)
  raise "autoplay" if app.session.replay.cursor != 3
  app.act("finish")
  app.frame("build/replay-end.png")
  raise "win" if app.session.voyage.status != "won" || app.session.replay.running
  app.act("pause")
  raise "restart playback" if !app.session.replay.running || app.session.replay.cursor != 0
  app.act("stop_replay")
  raise "editor restore" if app.session.mode != "edit" || app.session.level.encode != before || !app.coast.high
  app.act("leave")
  win.each ->(n)
    raise "campaign order [n]" if !app.session.order(n)
  app.act("atlas")
  app.frame("build/islands.png")
  app.act("watch3")
  app.act("seek4")
  app.frame("build/playback.png")
  raise "high tide replay" if !app.coast.high || !app.session.voyage.escort
  app.act("stop_replay")
  raise "campaign restore" if app.session.mode != "play" || app.session.voyage.status != "won"
  # Run the same rescue via App movement, with fixed offscreen time steps.
  # The escort appears on pickup, not during the approach to the camp.
  app.act("restart")
  app.order(94)
  34.times -> app.frame()
  app.order(92)
  app.frame()
  raise "early crew" if app.coast.companion.visible
  22.times -> app.frame()
  raise "late crew" if !app.coast.companion.visible
  app.order(95)
  34.times -> app.frame()
  app.act("rest")
  app.order(99)
  app.frame()
  raise "early departure" if !app.coast.companion.visible
  22.times -> app.frame()
  raise "delayed departure" if app.coast.companion.visible || app.session.voyage.rescued != 1
  << "PASS atlas, sandbars, crew rendering, playtest and campaign replay controls"
ensure
  ccall("w_tu_close")
