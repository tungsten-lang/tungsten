use ../game/session

# Use separate roots to catch accidental references to the source folder.
root = File.join(Env.get("TMPDIR") || "/tmp","tureal-models-" + Random.uuid.to_s)
assets = File.join(__DIR__,"../assets")

-> clean_fixture(path)
  if File.directory?(path)
    File.children(path).each ->(file)
      clean_fixture(File.join(path,file)) if file != "." && file != ".."
    File.rmdir(path)
  elsif File.file?(path)
    File.delete(path)

begin
  a = Tidelight:Session.new(assets,root + "/a")
  a.edit
  a.import_model(assets + "/models/cutter.obj")
  a.import_model(assets + "/models/cutter.obj")
  key = a.editor.object.key
  raise "duplicate" if a.models != Tidelight:Prop.builtins + [key] || a.library.keys != [key]
  raise "OBJ sidecars" if a.library.checked(key).files.size != 3 || a.model_name(key) != "cutter.obj"
  a.editor.target(1)
  a.editor.transform(4,25,5,-5,10)
  a.editor.target(3)
  a.store
  a.editor.undo
  a.restore
  raise "slot" if a.level.props[1].key != key || a.level.props[3].turn != 4
  bundle = a.export_chart
  expected = a.level.encode
  clean_fixture(root + "/a/library")
  b = Tidelight:Session.new(assets,root + "/b")
  b.edit
  before = b.level.encode
  b.import_chart(bundle + "/chart.isle")
  raise "portable project" if b.level.encode != expected || b.library.checked(key).files.size != 3
  raise "exposed source" if expected.include?(root) || expected.include?("cutter.obj")
  b.editor.undo
  raise "undo import" if b.level.encode != before
  b.editor.redo
  b.backup
  b.copy_campaign
  b.recover
  raise "recovery" if b.level.encode != expected
  raise "playtest" if !b.test || b.level.encode != expected
  b.edit
  b.copy_campaign
  player = Tidelight:Session.new(assets,root + "/player")
  player.play_chart(bundle + "/chart.isle")
  raise "custom play" if !player.custom || player.level.encode != expected || !player.order(143)
  player.store
  player.embark(2)
  player.restore
  raise "custom replay" if !player.custom || player.level.encode != expected || player.voyage.pos != 143
  File.write(root + "/empty.isle","TIDELIGHT 1 3\n....\n0000\n")
  rejected = false
  begin
    player.play_chart(root + "/empty.isle")
  rescue error
    rejected = true
  raise "bad chart replaced game" if !rejected || player.voyage.pos != 143
  File.write(bundle + "/library/" + key + "/cutter.mtl","newmtl Changed\n")
  failed = false
  begin
    b.import_chart(bundle + "/chart.isle")
  rescue error
    failed = true
  raise "changed dependency accepted" if !failed || b.level.encode != before
  << "PASS portable OBJ, deduplication, export, restore, playtest, tamper detection"
  File.mkdir_p(root + "/gltf/maps")
  File.write(root + "/gltf/maps/base.png","texture fixture")
  File.write(root + "/gltf/data.bin","geometry fixture")
  File.write(root + "/gltf/scene.gltf",JSON.encode({"asset": {"version": "2.0"}, "images": [{"uri": "maps/base.png"}], "buffers": [{"uri": "data.bin"}]}))
  id = b.library.add(root + "/gltf/scene.gltf")
  raise "glTF files" if b.library.checked(id).files.size != 3
  ["../data.bin","/etc/hosts","file://path","./../data.bin","%2e%2e/data.bin","missing.bin"].each ->(uri)
    File.write(root + "/gltf/model.gltf",JSON.encode({"asset": {"version": "2.0"}, "buffers": [{"uri": uri}]}))
    failed = false
    begin
      b.library.add(root + "/gltf/model.gltf")
    rescue error
      failed = true
    raise "unsafe URI [uri]" if !failed
  << "PASS nested glTF dependencies and invalid asset references"

  a.editor.replace(Tidelight:Island.load_text("TIDELIGHT 1 3\nHssR\n0000\n"))
  raise "no playtest" if !a.test
  [3,0].each ->(i) a.order(i)
  raise "unproven" if a.proof == nil || a.records[0] != nil
  a.edit
  certified = a.export_chart
  a.editor.deadline(1)
  changed = a.export_chart
  raise "stale proof" if File.file?(changed + "/solution.sav")
  a.editor.undo
  raise "proof after undo" if a.check_proof == nil
  b.import_chart(certified + "/chart.isle")
  b.watch(-1)
  raise "missing playback" if b.mode != "replay"
  b.seek(1)
  raise "escort missing" if !b.voyage.escort
  b.seek(2)
  raise "incomplete replay" if b.voyage.status != "won"
  b.stop_replay
  raise "wrong mode" if b.mode != "edit" || b.level.grid.tiles[1] != "s"
  File.write(changed + "/solution.sav",File.read(certified + "/solution.sav"))
  b.import_chart(changed + "/chart.isle")
  raise "wrong chart accepted" if b.check_proof != nil
  File.write(changed + "/solution.sav","broken replay")
  b.import_chart(changed + "/chart.isle")
  raise "broken replay accepted" if b.check_proof != nil
  player.play_chart(assets + "/levels/drift.isle")
  player.order(94)
  player.order(92)
  player.order(-1)
  player.store
  player.embark(0)
  player.restore
  raise "custom provenance" if !player.custom || !player.voyage.high? || !player.voyage.escort
  << "PASS transferable solutions, stale or broken replays, custom expedition identity"
ensure
  clean_fixture(root)
