use ../game/app

# Three materials share their filename and two share exact shader text.
# Each has a different content ID, so a choice must never travel by name,
# shader digest alone, or a reused renderer slot.
-> review_at(app,key)
  app.act("review")
  3.times ->
    app.act("next_shader") if app.review.key != key
  raise "missing material" if app.review.key != key

raise "window" if !ccall("w_tu_open","Shared shaders",1024,680,true)
begin
  root = "build/shader-profile-" + Random.uuid.to_s
  creator = Tidelight:Session.new("assets",root + "/artist")
  creator.edit
  base = "build/shader-samples-" + Random.uuid.to_s
  File.mkdir_p(base)
  file = base + "/Sea glass.png"
  shader = base + "/glow.fs"
  # Exercise the in-memory path with a source longer than the device's
  # file name and HUD buffers.
  doc = "#version 330\n"
  90.times ->(i)
    doc += "// Material review [i]   .......................................................................................\n"
  doc += "out vec4 finalColor;\nvoid main(){finalColor=vec4(1.,0.,1.,1.);}\n"
  File.write(shader,doc)
  Raster.new(8,8,0x67ada6).write_png(file)
  a = creator.library.add_material(file,shader)
  Raster.new(8,8,0xff9640).write_png(file)
  b = creator.library.add_material(file,shader)
  File.write(shader,"#version 330\ninvalid glsl for the recovery test\n")
  bad = creator.library.add_material(file,shader)
  level = Tidelight:Island.load_text("TIDELIGHT 1 3\nHggB\ngggg\n0000\n0000\n")
  level.ground = Tidelight:Surface.new(a)
  level.props[1] = Tidelight:Prop.new("mill",0,100,0,0,0,Tidelight:Surface.new(b))
  level.props[2] = Tidelight:Prop.new("camp",0,100,0,0,0,Tidelight:Surface.new(bad))
  creator.editor.replace(level)
  path = creator.export_chart + "/chart.isle"
  player = root + "/player"
  app = Tidelight:App.new("assets",player,true)
  # Verify literal fragment output before the display pass processes it.
  app.coast.graphics.change(0)
  app.play_chart(path)
  app.frame("build/shared-stock.png")
  s = app.scenery.surfaces
  raise "fallback" if s.missing != 0 || s.programs.size != 3 || s.enabled?(a) || s.enabled?(b) || s.enabled?(bad)
  app.act("menu")
  app.frame("build/shared-menu.png")
  review_at(app,a)
  app.act("up")
  app.frame("build/shared-review.png")
  app.act("down")
  raise "source paging" if app.review.offset != 12
  app.act("enable")
  raise "mixed identities" if !s.enabled?(a) || s.enabled?(b) || s.enabled?(bad)
  app.act("back")
  app.act("menu")
  app.frame("build/shared-enabled.png")
  # Probe bare ground between the two props. The source emits solid magenta.
  offset = 4*(425*1024+500)
  initial = png_decode(File.binread("build/shared-stock.png")).rgba
  active = png_decode(File.binread("build/shared-enabled.png")).rgba
  raise "ignored shader" if initial[offset+1] < 50 || active[offset] != 255 || active[offset+1] != 0 || active[offset+2] != 255
  app.coast.graphics.change(0)
  app.frame("build/shared-enhanced.png")
  graded = png_decode(File.binread("build/shared-enhanced.png")).rgba
  # The display curve maps 1.0 to 0.934 at the center of the screen.
  raise "wrong display curve" if (graded[offset]-238).abs > 2 || graded[offset+1] > 1 || graded[offset+2] != graded[offset]
  review_at(app,bad)
  app.act("enable")
  raise "bad shader" if app.review.error == "" || !s.enabled?(a) || s.enabled?(bad) || s.missing != 0
  app.frame("build/shared-error.png")
  app.act("back")
  << "PASS named materials remain independent, long source review and invalid GLSL fallback"
  app.order(1)
  app.act("save")
  app.act("edit")
  app.act("test")
  app.frame()
  raise "playtest" if app.session.mode != "test" || !s.enabled?(a) || s.enabled?(b)
  app.act("edit")
  app.act("save")
  app.act("new")
  raise "stale programs" if s.programs.size != 0
  app.act("open")
  raise "slot" if !s.enabled?(a) || s.enabled?(b) || app.session.level.encode != level.encode
  review_at(app,a)
  app.act("disable")
  app.act("back")
  app.act("new")
  app.act("undo")
  raise "revoked on undo" if s.enabled?(a) || s.programs.size != 3
  review_at(app,b)
  app.act("enable")
  app.act("back")
  app.act("leave")
  raise "active chart" if !s.enabled?(b) || s.enabled?(a)
  app.coast.scene.close
  fresh = Tidelight:App.new("assets",player,true)
  fresh.act("open")
  fresh.frame()
  t = fresh.scenery.surfaces
  raise "voyage restore" if !fresh.session.custom || fresh.session.voyage.pos != 1 || t.programs.size != 3 || t.enabled?(b)
  fresh.act("edit")
  fresh.act("open")
  fresh.frame()
  raise "editor restore" if t.enabled?(a) || t.enabled?(b) || t.enabled?(bad) || fresh.session.level.encode != level.encode
  << "PASS session choices across playtest, slot, undo, revocation and fresh-profile voyage restore"
ensure
  ccall("w_tu_close")
