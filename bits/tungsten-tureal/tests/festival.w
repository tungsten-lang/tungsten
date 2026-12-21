use ../game/app
GC.enable

raise "Window" if !ccall("w_tu_open","Festival",1440,900,true)
begin
  root = "build/festival-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  app.play_chart("demo/Festival.isle")
  app.frame("build/festival-voyage.png")
  app.act("edit")
  saved = app.session.level.encode
  raise "Wrong level" if saved != File.read("demo/Festival.isle")
  app.camera.reset(7,5,~6.3)
  app.act("objects")
  app.act("prev_model")
  raise "Palette" if app.session.editor.object.key != "pennant"
  scene = app.coast.scene
  group = app.scenery.groups["pennant"]
  raise "Material" if group.node.shader != 65 || !scene.deformed?(65)
  app.scenery.preview(app.coast,app.session.editor.object,67)
  app.frame()
  app.scenery.preview(app.coast,app.session.editor.object,-1)
  app.place(67)
  app.act("size+")
  app.act("turn+")
  app.coast.graphics.change(8)
  10.times -> app.frame()
  raise "Temporal motion" if app.coast.film_error != "" || app.coast.film.moving < group.cells.size
  app.frame("build/festival-editor.png")
  app.act("lighting")
  app.frame("","build/festival-dusk.png")
  app.act("lighting")
  app.frame("","build/festival-night.png")
  3.times -> app.act("undo")
  raise "Undo" if app.session.level.encode != saved
  app.act("test")
  app.frame()
  raise "Playtest changed chart" if app.session.mode != "test" || app.session.voyage.chart != saved
  app.act("edit")
  app.act("leave")
  app.act("map7")
  app.frame()
  raise "Material leaked" if scene.deformed?(65)
  app.play_chart("demo/Festival.isle")
  app.frame()
  raise "Activation" if !scene.deformed?(65)
  scene.close
  << "PASS Festival game, preview, placement, temporal replay, undo, playtest and material lifetime"
ensure
  ccall("w_tu_close")
