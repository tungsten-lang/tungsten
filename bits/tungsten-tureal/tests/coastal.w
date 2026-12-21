use ../game/tour
GC.enable

-> view(app,label)
  coast = app.coast
  app.scenery.animate(~1.8)
  ccall("w_tu_begin",0x0d3444ff)
  coast.draw(~1.8)
  raise "Unexpected renderer fallback" if coast.film_error != ""
  path = "build/coastal-"+label+".png"
  raise "capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  File.binread(path)

-> shot(tour,label)
  path = "build/coastal-tour-"+label+".png"
  tour.draw(true)
  raise "tour capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  File.binread(path)

raise "window" if !ccall("w_tu_open","Coastal rendering",1440,900,true)
begin
  root = "build/coastal-profile-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  app.frame("build/coastal-voyage.png")
  app.follow
  app.frame("build/coastal-keeper.png")
  grid = app.session.level.grid
  moved = 0
  app.session.voyage.routes.distance.each_with_index ->(d,i)
    if d > 0
      marker = app.hud.marker(i)
      x = app.camera.project_x(i % grid.width,i / grid.width)
      if (marker[0]-x).abs > ~0.5
        moved += 1
        raise "shifted marker lost target" if app.pick(marker[0],marker[1]) != i
  raise "no overlapping destination tested" if moved == 0
  << "PASS [moved] displaced movement markers still select the destination"
  app.follow
  app.act("edit")
  app.frame("build/coastal-editor.png")
  original = app.session.level.encode
  app.act("brush13")
  3.times -> app.act("radius")
  editor = app.session.editor
  index = editor.level.grid.index(4,3)
  changes = editor.preview(index)
  raise "sculpt palette" if editor.brush != "smooth" || changes.size == 0
  ccall("w_tu_begin",0x0d3444ff)
  app.coast.draw(~1.8)
  app.hud.command(index,~1.8,false,false)
  raise "preview" if !ccall("w_tu_capture","build/coastal-sculpt.png")
  ccall("w_tu_end")
  editor.start
  editor.paint(index)
  editor.finish
  app.rebuild
  app.frame("build/coastal-painted.png")
  changes.each ->(entry)
    raise "sculpt mismatch" if editor.level.grid.heights[entry[0]] != entry[2]
  app.act("undo")
  app.frame()
  raise "sculpt undo" if editor.level.encode != original
  << "PASS editor sculpt preview, application, terrain rebuild and undo"
  c = app.camera
  c.reset(13,4,~4.9)
  c.tilt(~0.42)
  c.focus(13,~0.92,4)
  first = view(app,"point")
  film = app.coast.film
  raise "mirror pass" if film.reflected <= 0 || film.mirror_calls <= 0
  app.act("lighting")
  app.frame()
  view(app,"sunset")
  app.act("lighting")
  app.frame()
  night = view(app,"night")
  raise "night" if first == night
  grid = app.session.level.grid
  mx = c.project_x(13,4)
  my = c.project_y(13,app.coast.altitude(grid,73),4)
  hit = app.coast.pick(grid,mx,my)
  raise "wrong tile [hit]" if hit != 73
  [1,2,3,6,11,0].each ->(i)
    app.coast.graphics.change(i)
    raise "effect [i]" if view(app,"without-[i]") == night
    raise "picking" if app.coast.pick(grid,mx,my) != hit
    raise "stale reflection" if i == 1 && film.reflected != 0
    app.coast.graphics.change(i)
  raise "restoration" if night != view(app,"restored")
  << "PASS orthographic mirror, shading, bloom, standard bypass and picking"
  app.act("menu")
  app.act("graphics")
  app.act("down")
  app.act("higher")
  app.frame("build/coastal-settings.png")
  app.act("down")
  app.act("down")
  app.act("down")
  app.act("lower")
  app.act("down")
  app.act("lower")
  app.frame("build/coastal-lamp-settings.png")
  app.act("down")
  app.act("higher")
  app.frame("build/coastal-bounce-settings.png")
  app.act("back")
  saved = Tidelight:GraphicsSettings.new(root)
  raise "Indirect light persistence" if saved.indirect || app.coast.scene.irradiance.strength > 0
  raise "local persistence" if saved.local != 64 || app.coast.scene.local_shadows.pixels != 64
  raise "persistence" if saved.reflections || saved.shadow != 1024 || app.coast.scene.shadow_size != 1024
  app.act("graphics")
  app.act("defaults")
  app.act("back")
  app.act("menu")
  app.act("lighting")
  app.frame()
  raise "changed editor" if app.session.level.encode != original || app.session.editor.past.size != 0
  raise "default" if view(app,"day") != first
  c.reset(7,7,~9.5)
  c.tilt(~0.51)
  view(app,"inlet")
  app.act("test")
  app.frame("build/coastal-playtest.png")
  app.act("edit")
  app.frame()
  raise "editor return" if app.session.level.encode != original
  << "PASS graphics preferences, editor isolation and playtest"
  app.act("brush13")
  editor = app.session.editor
  editor.start
  editor.paint(index)
  editor.finish
  draft = editor.level.encode
  raise "no unsaved draft" if draft == original
  app.act("leave")
  app.order(143)
  app.act("menu")
  app.act("tour")
  root2 = root+"/screening"
  app.run ->(settings)
    tour = Tidelight:CoastalTour.new("assets",root2,true,settings)
    begin
      120.times -> tour.step
      tour.toggle(32)
      tour.step
      raise "pause advanced" if tour.tick != 120 || !tour.paused
      shot(tour,"help")
      tour.toggle(72)
      full = shot(tour,"full")
      [86,82,67,66,73].each ->(key)
        tour.toggle(key)
        raise "missing tour effect [key]" if shot(tour,"toggle-[key]") == full
        tour.toggle(key)
        raise "tour restore" if shot(tour,"restored") != full
      tour.toggle(32)
      tour.toggle(72)
      628.times -> tour.step
      shot(tour,"editor")
      tour.toggle(292)
      tour.toggle(293)
      559.times -> tour.step
      shot(tour,"profile")
      tour.toggle(293)
      685.times -> tour.step
      shot(tour,"night-market")
      tour.toggle(292)
      tour.toggle(72)
      night = shot(tour,"lanterns")
      tour.toggle(76)
      raise "missing lamp toggle" if shot(tour,"no-lanterns") == night
      tour.toggle(76)
      raise "lamp restore" if shot(tour,"lanterns-return") != night
      440.times -> tour.step
      raise "tour end" if tour.tick != Tidelight:CoastalTour.frames*2
    ensure
      tour.close
    false
  raise "tour wrote player data" if File.directory?(root2)
  raise "changed voyage" if app.session.voyage.log != [143] || app.session.editor.level.encode != draft
  app.frame("build/coastal-tour-return.png")
  << "PASS live tour, pause, effects, editor, profiler, end and return to unchanged voyage and draft"
  study = Tidelight:CoastalTour.new("assets",root2,true,nil,"edits")
  begin
    study.step
    shot(study,"study-cold")
    180.times -> study.step
    shot(study,"study-raised")
    study.toggle(258)
    150.times -> study.step
    shot(study,"study-full")
    study.toggle(258)
    150.times -> study.step
    shot(study,"study-move")
    300.times -> study.step
    shot(study,"study-pond")
    300.times -> study.step
    raise "Study end" if study.tick != Tidelight:LightingStudy.frames*2
    raise "Study wrote player data" if File.directory?(root2)
    << "PASS interactive editor study, forced lighting, model movement and private history"
  ensure
    study.close
ensure
  ccall("w_tu_close")
