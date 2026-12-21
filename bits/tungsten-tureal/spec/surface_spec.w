use ../game/session

-> clear_surface_fixture(dir)
  if File.directory?(dir)
    File.children(dir).each ->(name)
      clear_surface_fixture(dir + "/" + name) if name != "." && name != ".."
    File.rmdir(dir)
  elsif File.file?(dir)
    File.delete(dir)

root = File.join(Env.get("TMPDIR") || "/tmp","tidelight-surface-" + Random.uuid.to_s)
assets = File.join(__DIR__,"../assets")
begin
  a = Tidelight:Session.new(assets,root + "/author")
  source = root + "/slate"
  File.mkdir_p(source)
  File.write(source + "/Slate_ARM.jpg","channels")
  File.write(source + "/Slate_diff.jpg","color")
  File.write(source + "/Slate_normaldx.png","unused")
  File.write(source + "/Slate_normalgl.png","normal")
  File.write(source + "/notes.txt","not a map")
  File.write(source + "/surface.fs","unselected shader")
  File.write(root + "/custom.frag","selected shader")
  rock = a.library.add_material(source)
  effect = a.library.add_material(source,root + "/custom.frag")
  single = a.library.add_material(source + "/Slate_diff.jpg")
  raise "preview" if a.library.add_material(source,root + "/custom.frag","selected shader") != effect
  failed = false
  begin
    a.library.add_material(source,root + "/custom.frag","other shader")
  rescue error
    failed = true
  raise "stale preview" if !failed
  raise "deduplication" if rock == effect || a.library.add_material(source) != rock
  raise "material IDs" if a.library.keys(true) != [rock,effect,single].sort || a.library.keys.size != 0
  raise "selected maps" if a.library.checked(rock).files.keys.sort != ["Slate_ARM.jpg","Slate_diff.jpg","Slate_normalgl.png"]
  raise "single texture" if a.library.checked(single).files.keys != ["BaseColor.jpg"]
  raise "shader selection" if File.read(a.library.folder(effect) + "/surface.fs") != "selected shader"
  << "PASS material discovery, channel precedence, opt-in shader and content IDs"
  a.edit
  e = a.editor
  e.replace(Tidelight:Island.load_text("TIDELIGHT 1 3\nHggB\ngggg\n0000\n0000\n"))
  a.apply_surface(rock,2)
  raise "terrain" if e.surface.key != rock || e.surface.tile != 50
  e.choose("mill")
  e.target(1)
  e.target(2)
  a.apply_surface(effect,4)
  e.set_surface(e.surface.adjust(25,-15,true))
  e.transform(2,10,0,0,5)
  e.target(3)
  saved = e.level.encode
  raise "dictionary" if !saved.starts_with?("TIDELIGHT 3 3 2\n") || e.level.materials != [rock,effect].sort
  raise "per-object material" if e.level.props[1].surface != nil || e.level.props[2].surface.key != effect
  raise "batch identity" if e.level.props[1].batch == e.level.props[2].batch || e.level.props[2].batch != e.level.props[3].batch
  raise "round trip" if Tidelight:Island.load_text(saved).encode != saved
  e.set_surface(e.surface.coverage("blend",-5,true))
  extended = e.level.encode
  raise "opacity" if e.surface.amount != 55 || !e.surface.two_sided || !extended.starts_with?("TIDELIGHT 4 ")
  raise "coverage round trip" if Tidelight:Island.load_text(extended).encode != extended
  ["blend 55 0","blend 101 2","opaque 55 2","other 55 2","blend 55"].each ->(bad)
    failed = false
    begin
      Tidelight:Island.load_text(extended.replace("blend 55 2",bad))
    rescue error
      failed = true
    raise "accepted [bad]" if !failed
  e.undo
  e.use_tool("terrain")
  e.set_surface(e.surface.coverage("mask",15,false))
  ground = Tidelight:Island.load_text(e.level.encode).ground
  raise "terrain cutoff" if ground.amount != 35 || ground.mode != "mask"
  e.undo
  raise "compatible undo" if e.level.encode != saved
  << "PASS alpha modes, opacity, mask thresholds, sides and legacy chart identity"
  e.copy_rect(1,2)
  e.rotate_stamp
  e.paste(0)
  raise "stamp" if e.level.props[4].surface.signature != "[effect] 425 85 uv"
  e.undo
  e.resize(1)
  raise "resize" if e.level.ground.key != rock || e.level.props[9].surface.strength != 85
  e.undo
  raise "undo" if e.level.encode != saved
  e.use_tool("select")
  e.target(2)
  e.set_surface(nil)
  raise "clear" if e.level.props[2].surface != nil
  e.undo
  e.redo
  e.undo
  a.store
  e.deadline(1)
  a.backup
  a.restore
  raise "slot" if e.level.encode != saved
  a.recover
  raise "recovery" if e.level.days != 4 || e.level.ground.key != rock
  e.undo
  raise "playtest" if !a.test || a.level.encode != saved
  a.order(3)
  a.order(0)
  a.edit
  bundle = a.export_chart
  raise "unused material exported" if File.directory?(bundle + "/library/" + single)
  clear_surface_fixture(source)
  clear_surface_fixture(root + "/author/library")
  b = Tidelight:Session.new(assets,root + "/recipient")
  b.edit
  b.import_chart(bundle + "/chart.isle")
  raise "import" if b.level.encode != saved || b.materials != [effect,rock].sort || b.check_proof == nil
  b.leave
  b.play_chart(bundle + "/chart.isle")
  b.order(1)
  b.store
  b.embark(0)
  b.restore
  raise "voyage" if !b.custom || b.voyage.chart != saved || b.voyage.pos != 1
  << "PASS separate surfaces, stamps, undo, recovery, playtest, portable solution and voyage"
  File.write(bundle + "/library/" + effect + "/surface.fs","changed shader")
  failed = false
  begin
    b.play_chart(bundle + "/chart.isle")
  rescue error
    failed = true
  raise "corrupt material" if !failed || b.voyage.pos != 1
  invalid = ["T 0 100 100 uv","M [rock]","P 7 mill 0 100 0 0 0 2 100 99 uv","P 7 mill 0 100 0 0 0 0 801 50 box","P 7 mill 0 100 0 0 0 1 100 101 uv","P 7 mill 0 100 0 0 0 1 100 100 other","M ../foo.mat"]
  invalid.each ->(line)
    failed = false
    begin
      Tidelight:Island.load_text(saved + line + "\n")
    rescue error
      failed = true
    raise "accepted [line]" if !failed
  << "PASS changed fragment, malformed surface references and chart preservation"
ensure
  clear_surface_fixture(root)
