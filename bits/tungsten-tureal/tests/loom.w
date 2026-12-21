use ../game/tour
GC.enable

-> swatch(view,root,name)
  file = root+"/"+name+".png"
  view.pattern.map.bake(file)
  File.binread(file)

-> shot(tour)
  tour.draw(true)
  pixels = u8[1440*900*4]
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

raise "Device" if !ccall("w_tu_open","Loom editor",1440,900,true)
begin
  root = "build/loom-"+Random.uuid.to_s
  File.mkdir_p(root)
  << "Captures [root]"
  game = Tidelight:App.new("assets",root+"/artist",true)
  Tidelight:Loom.editor(game,"assets")
  s = game.session
  view = game.inspector
  raise "Wrong target" if s.editor.selected != 356 || view.kind != "PATTERN"
  original = s.editor.snapshot
  source = root+"/Custom.glsl"
  code = File.read("assets/shaders/Loom.glsl")
  File.write(source,code)
  view.open(source)
  view.pattern_action("size1024")
  view.pattern.seek(~2.25)
  view.frame(root+"/studio.png")
  first = swatch(view,root,"cloth")
  raise "Resize" if view.textures.levels != 11
  File.write(source,"void mainImage( BROKEN")
  view.reload
  raise "Lost preview" if view.notice == "" || first != swatch(view,root,"failed")
  File.write(source,code)
  view.reload
  raise "Reload reset clock" if view.notice != "" || view.pattern.playing || view.pattern.map.time != ~2.25 || first != swatch(view,root,"restored")
  view.pattern.seek(~4.0)
  raise "No animation" if first == swatch(view,root,"later")
  view.pattern.seek(~2.25)
  # Switch to the lit cube using the same button as the desktop inspector.
  game.hud.ui.point(1300,124,true,true)
  view.frame(root+"/button.png",game.helm)
  raise "View" if view.pattern.flat
  game.hud.ui.point(-1,-1,false,false)
  game.frame(root+"/cube.png")
  File.write(source,"unsaved edits")
  game.inspection("apply")
  raise "Apply" if game.inspector != nil || s.level.props[356].surface == nil
  key = s.level.props[356].surface.key
  baked = s.editor.snapshot
  raise "Changed other props" if s.level.props[338].surface != nil || s.level.ground != nil
  raise "Unexpected source" if game.scenery.surfaces.programs[key] != nil
  game.frame(root+"/applied.png")
  game.act("undo")
  raise "Undo" if s.editor.snapshot != original
  game.act("redo")
  raise "Redo" if s.editor.snapshot != baked
  game.act("test")
  route = File.read("tests/crown.route").strip.split(" ")
  route.each ->(word) raise "Order" if !s.order(word.to_i)
  raise "Lost route" if s.voyage.status != "won"
  game.act("edit")
  bundle = s.export_chart
  folder = bundle+"/library/"+key
  raise "Wrong portable material" if File.children(folder).sort != ["BaseColor.png","name.txt"] || File.binread(folder+"/BaseColor.png") != first
  << "Chart [bundle]"
  game.coast.scene.close

  visitor = Tidelight:App.new("assets",root+"/visitor",true)
  visitor.play_chart(bundle+"/chart.isle")
  visitor.frame(root+"/portable.png")
  raise "Export" if visitor.scenery.missing > 0 || visitor.session.voyage.chart != baked || visitor.scenery.surfaces.programs.size != 0
  visitor.act("edit")
  visitor.drop(bundle+"/chart.isle")
  visitor.act("check")
  visitor.act("solution")
  visitor.act("finish")
  raise "Portable solution" if visitor.session.mode != "replay" || visitor.session.voyage.status != "won"
  visitor.coast.scene.close
  << "PASS studio reload, exact PNG, selected object, undo, redo, playtest and portable solution"

  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"loom")
  201.times -> tour.step
  tour.toggle(32)
  tour.toggle(72)
  live = shot(tour)
  raise "Paused playback" if live != shot(tour)
  raise "Clock" if !tour.study.live || tour.study.map.frame != 100 || tour.study.count != 16
  tour.toggle(258)
  stock = shot(tour)
  raise "No comparison" if tour.study.live || stock == live
  tour.toggle(258)
  raise "Restore" if !tour.study.live || shot(tour) != live || tour.study.map.frame != 100
  tour.close
  << "PASS live material, paused comparison and exact restoration"
ensure
  ccall("w_tu_close")
