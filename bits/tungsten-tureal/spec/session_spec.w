use ../game/session

# Exercise both saves through public session actions, with a private test directory.
root = File.join(Env.get("TMPDIR") || "/tmp", "tidelight-" + Random.uuid.to_s)
s = Tidelight:Session.new(File.join(__DIR__, "../assets"),root)
begin
  s.store
  s.restore
  raise "fresh save" if s.voyage.log.size != 0
  s.order(143)
  s.order(-2)
  s.store
  s.restart
  s.restore
  raise "restore" if s.voyage.log != [143,-2] || s.voyage.ap != 5 || s.custom
  s.edit
  s.editor.deadline(1)
  s.store
  raise "dirty" if s.editor.dirty?
  s.backup
  raise "Clean draft" if File.file?(root+"/recovery.isle")
  s.editor.deadline(-2)
  s.backup
  raise "Recovery bytes" if File.read(root+"/recovery.isle") != s.editor.level.encode
  s.copy_campaign
  raise "copy expedition" if s.level.days != 7
  s.recover
  raise "recover" if s.level.days != 6
  s.editor.undo
  raise "undo recover" if s.level.days != 7
  s.restore
  raise "chart save" if s.level.days != 8
  raise "test" if !s.test || s.level.days != 8 || s.voyage.pos != 144
  s.order(143)
  s.edit
  raise "test leaked" if s.level.days != 8 || s.editor.level.grid.tiles[143] != "g"
  s.leave
  raise "lost campaign" if s.voyage.log != [143,-2] || s.voyage.level.days != 7
  File.write(root + "/expedition.sav", s.level.encode + "VOYAGE 1\n999999\n")
  failed = false
  begin
    s.restore
  rescue error
    failed = true
  raise "corrupt replay" if !failed || s.voyage.pos != 143
  << "PASS atomic saves, campaign resume, editor and playtest isolation"
ensure
  ["chart-1.isle","expedition.sav","recovery.isle"].each ->(file)
    path = File.join(root,file)
    File.delete(path) if File.file?(path)
  File.rmdir(root) if File.directory?(root)
