use ../game/session

-> clean_crossing(path)
  if File.directory?(path)
    File.children(path).each ->(file)
      clean_crossing(File.join(path,file)) if file != "." && file != ".."
    File.rmdir(path)
  elsif File.file?(path)
    File.delete(path)

# Check that a mixed tide and wave chart can travel with its winning
# playtest. An editor change must never attach a stale solution.
root = File.join(Env.get("TMPDIR") || "/tmp","breakers-" + Random.uuid.to_s)
assets = File.join(__DIR__,"../assets")
begin
  a = Tidelight:Session.new(assets,root+"/one")
  a.embark(10)
  original = a.level.encode
  a.edit
  a.editor.water(Tidelight:SeaState.preset(3))
  modified = a.level.encode
  raise "Sea unchanged" if original == modified
  raise "Chart errors" if !a.test
  File.read(File.join(__DIR__,"../tests/breakers.route")).strip.split(" ").each ->(i)
    raise "Order [i]" if !a.order(i.to_i)
  raise "No proof" if a.voyage.status != "won" || a.proof == nil || a.records[10] != nil
  a.edit
  bundle = a.export_chart
  raise "Chart" if File.read(bundle+"/chart.isle") != modified
  raise "Solution" if !File.file?(bundle+"/solution.sav")
  a.editor.undo
  raise "Stale" if a.level.encode != original || File.file?(a.export_chart+"/solution.sav")
  a.editor.redo
  raise "Redo" if a.check_proof == nil
  a.leave
  raise "Campaign" if a.level.encode != original
  b = Tidelight:Session.new(assets,root+"/two")
  b.edit
  b.import_chart(bundle+"/chart.isle")
  b.watch(-1)
  raise "Import" if b.mode != "replay" || b.voyage.chart != modified
  b.seek(24)
  raise "End" if b.voyage.status != "won" || b.voyage.day != 6
  b.seek(6)
  raise "Rewind" if b.level.sea.encode != "7 6 5 6 2" || !b.voyage.high?
  b.stop_replay
  raise "Editor" if b.level.encode != modified || b.level.tides != "LHHHL"
  << "PASS Breakers custom sea, playtest proof, undo, export and playback in a clean library"
ensure
  clean_crossing(root)
