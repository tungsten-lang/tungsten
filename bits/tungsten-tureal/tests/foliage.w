use ../game/app
GC.enable

-> snap(app,name)
  app.frame("build/field-[name].png")
  raise "Fallback" if app.coast.film_error != ""
  app.coast.film.view_snapshot

-> capture(game)
  coast = game.coast
  ccall("w_tu_begin",0x0d3444ff)
  game.scenery.animate(~1.27)
  coast.draw(~1.27)
  ccall("w_tu_end")
  coast.film.view_snapshot

-> compare_planes(a,b)
  raise "Missing planes" if a.include?(nil) || a.size != b.size
  a.each_with_index ->(data,j)
    raise "Plane mismatch [j]" if data != b[j]

-> victory(app)
  v = app.session.voyage
  route = File.read("tests/windward.route").strip.split(" ").map ->(s) s.to_i
  route.each_with_index ->(n,j)
    app.order(n)
    raise "Move [j]" if v.log.size != j+1
    app.animate(~2.0)
    app.frame()
    shown = 0
    v.level.flora.each ->(cell,field)
      shown += field[1] if v.seen[cell]
    raise "Plant in fog [j]" if app.scenery.foliage.plants != shown
  raise "Return" if v.status != "won" || v.day != 6
  << "PASS Windward, 19 orders, changing visibility, both beacons and escort home on day six"

width = argv().include?("--small") ? 1024 : 1440
height = width == 1024 ? 680 : 900
raise "Window" if !ccall("w_tu_open","Foliage",width,height,true)
begin
  root = "build/field-"+Random.uuid.to_s
  game = Tidelight:App.new("assets",root,true)
  file = "assets/levels/windward.isle"
  game.play_chart(file)
  source = game.session.level
  raise "Noncanonical chart" if File.read(file) != source.encode
  plants = game.scenery.foliage
  total = 0
  source.flora.values.each ->(p) total += p[1]
  raise "Fog" if plants.plants <= 0 || plants.plants >= total
  snap(game,"departure")
  game.act("edit")
  game.act("foliage")
  ed = game.session.editor
  raise "Brush" if !ed.foliage?() || plants.plants != total
  game.camera.reset(10,8,~11.0)
  snap(game,"palette")
  game.act("plant_1")
  game.act("density_2")
  2.times -> game.act("shape")
  raise "Settings" if ed.plant != 1 || ed.density != 10 || ed.shape != "Box"
  initial = ed.level.encode
  ed.begin_shape(207)
  preview = ed.preview(210)
  raise "Preview" if preview.size != 4 || initial != ed.level.encode
  changed = game.shape(210)
  raise "Painting" if changed.size != 4 || plants.plants != total+40 || plants.rebuilt != 2
  raise "Changed terrain" if game.coast.rebuilt != 0
  snap(game,"paint")
  game.act("undo")
  raise "Undo" if plants.plants != total || ed.level.encode != initial
  game.act("redo")
  raise "Redo" if plants.plants != total+40
  game.act("clear_flora")
  ed.begin_shape(210)
  game.shape(210)
  raise "Single page" if plants.rebuilt != 1 || plants.plants != total+30
  game.act("undo")
  game.act("save")
  game.act("undo")
  game.act("open")
  raise "Saved field" if plants.plants != total+40 || game.session.editor.level.flora[208] != [1,10]
  game.camera.reset(10,8,~65.0)
  snap(game,"overview")
  raise "Missing proxy" if !plants.far || plants.drawn != source.flora.size+4
  game.camera.reset(10,8,~6.0)
  snap(game,"detail")
  raise "Detail" if plants.far || plants.drawn != plants.plants
  near = capture(game)
  game.coast.scene.reserve_instances(0)
  compare_planes(near,capture(game))
  game.coast.scene.reserve_instances(8192)
  game.act("test")
  raise "Playtest" if game.session.mode != "test" || plants.plants >= total
  victory(game)
  game.act("edit")
  game.act("leave")
  game.act("map0")
  raise "Unloaded" if plants.groups.size != 0 || plants.plants != 0
  game.coast.scene.close
  << "PASS [width] species palette, density, sparse pages, undo, redo, save, overview, playtest and unload"
ensure
  ccall("w_tu_close")
