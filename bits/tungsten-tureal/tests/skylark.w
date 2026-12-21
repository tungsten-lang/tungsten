use ../game/app
use ../game/skylark
GC.enable

-> report(scenery,key,sets,saved,bytes)
  memory = scenery.model_storage(key)
  << "Maps [memory.count] storage [memory.bytes] saved [memory.saved]"
  raise "Wrong texture sharing" if memory.count != sets*4 || memory.saved != saved*bytes || memory.bytes != sets*bytes

raise "Window" if !ccall("w_tu_open","Crown Inlet",1440,900,true)
begin
  root = "build/skylark-"+Random.uuid.to_s
  portable = argv().include?("--portable")
  File.mkdir_p(root)
  << "Captures [root]"
  game = Tidelight:App.new("assets",root,true)
  s = game.session
  raise "Loaded too soon" if s.library.keys.size > 0
  game.act("map13")
  game.act("atlas")
  game.frame(root+"/atlas.png")
  game.act("atlas")
  route = File.read("tests/crown.route").strip.split(" ")
  chart = s.level.encode
  key = s.level.details.keys.first
  raise "Crown expedition" if s.title != "Crown Inlet" || s.custom || s.level.imports.size != 3
  raise "Stock model" if s.library.keys != s.level.imports || game.scenery.missing > 0
  route.each_with_index ->(word,i)
    game.order(word.to_i)
    game.animate(~2.0)
    game.frame() if !portable || i == 14 || i == route.size-1
    raise "Order [i]" if s.voyage.log.size != i+1
    game.act("save") if i == 14
  raise "Win" if s.records[13] == nil || s.voyage.status != "won" || s.voyage.rescued != 1 || s.voyage.lit != 2
  game.frame(root+"/victory.png")
  game.coast.scene.close

  # Simulate moving just the save and the winning route to another Mac.
  guest = root+"-guest"
  File.mkdir_p(guest+"/records")
  # TODO: File.cp calls the unimplemented file_cp builtin on WIRE.
  # Recreate the two text saves with the same atomic writer as the game.
  File.atomic_write(guest+"/expedition.sav",File.read(root+"/expedition.sav"))
  File.atomic_write(guest+"/records/crown.sav",File.read(s.record_path(13)))
  game = Tidelight:App.new("assets",guest,true)
  s = game.session
  game.act("open")
  game.frame()
  raise "Save transfer" if s.index != 13 || s.custom || s.voyage.chart != chart || s.voyage.log.size != 15 || game.scenery.missing > 0
  game.act("watch13")
  game.act("finish")
  raise "Best route" if s.mode != "replay" || s.voyage.status != "won"
  game.act("stop_replay")
  raise "Resume" if s.voyage.log.size != 15 || s.voyage.status != "sailing"
  game.coast.scene.close
  game = Tidelight:App.new("assets",root+"-author",true)
  raise "Source" if Tidelight:Skylark.editor(game) != key
  s = game.session
  fleet = game.scenery
  game.frame(root+"/detail.png")
  # RGB8 storage can vary by GL driver. Compare all observations with
  # the bytes reported for the primary mesh alone on the same device.
  single = Tureal:ModelStorage.new(game.coast.scene,[fleet.assets[key].mesh])
  bytes = single.bytes
  raise "Missing textures" if single.count != 4 || bytes < 6291456
  report(fleet,key,1,2,bytes)
  original = s.editor.snapshot
  raise "Changed stock" if original != chart
  levels = s.level.details[key]
  slots = [key,levels[0][1],levels[1][1]].map ->(id) fleet.assets[id].mesh
  scene = game.coast.scene
  counts = slots.map ->(id) scene.model_triangles(id)
  raise "Mesh order" if counts[0] != 18108 || counts[1] != 9054 || counts[2] >= 5000 || counts[2] <= 3542
  # Retain the silhouette of the envelope even when the small parts
  # impose a floor on how many triangles can be removed.
  bounds = scene.model_bounds(slots.first)
  [1,2].each ->(i)
    b = scene.model_bounds(slots[i])
    6.times ->(j) raise "Lost silhouette" if (b[j]-bounds[j]).abs > ~0.015
  game.act("lod_remove")
  game.frame()
  report(fleet,key,1,1,bytes)
  game.act("undo")
  game.frame()
  report(fleet,key,1,2,bytes)
  primary = scene.texture_maps(slots.first,true).map ->(row) row[1].id
  fleet.reload_detail_level(key,0,false)
  report(fleet,key,2,1,bytes)
  fleet.reload_detail_level(key,1,false)
  game.frame()
  report(fleet,key,3,0,bytes)
  fleet.reload_detail_level(key,1,true)
  report(fleet,key,2,1,bytes)
  fleet.reload_detail_level(key,0,true)
  game.frame()
  report(fleet,key,1,2,bytes)
  raise "Policy changed chart" if s.editor.snapshot != chart
  current = scene.texture_maps(slots.first,true).map ->(row) row[1].id
  raise "Reloaded primary" if current != primary
  game.act("test")
  route.each ->(word) raise "Playtest" if !s.order(word.to_i)
  game.act("edit")
  bundle = s.export_chart
  raise "Missing winning route" if !File.file?(bundle+"/solution.sav")
  << "Chart [bundle]"
  game.coast.scene.close
  game = Tidelight:App.new("assets",root+"-visitor",true)
  game.play_chart(bundle+"/chart.isle")
  game.frame()
  raise "Portable game" if !game.session.custom || game.scenery.missing > 0 || game.session.voyage.chart != chart
  game.act("edit")
  game.drop(bundle+"/chart.isle")
  game.act("check")
  game.act("solution")
  game.act("finish")
  raise "Portable replay" if game.session.mode != "replay" || game.session.voyage.status != "won"
  game.coast.scene.close
  << "PASS campaign, save transfer, replay, editor history, map storage, shape, portable solution"
ensure
  ccall("w_tu_close")
