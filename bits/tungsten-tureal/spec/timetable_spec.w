use ../game/editor
use ../game/course
use ../game/replay

text = "TIDELIGHT 1 6\nHssR\n0000\n"
level = Tidelight:Island.load_text(text)
raise "Default tide changed legacy data" if level.tides != "LH" || level.encode != text
editor = Tidelight:Editor.new(level)
raise "Illegal change" if editor.flip_tide(2) || editor.extend_tides(-1) || editor.past.size != 0
raise "Cycle length" if !editor.extend_tides(1) || level.tides != "LHL"
raise "First day" if !editor.flip_tide(1) || level.tides != "HHL"
editor.undo
raise "Undo" if editor.level.tides != "LHL"
editor.redo
raise "Redo" if editor.level.tides != "HHL"
editor.resize(1)
raise "Resize" if editor.level.tides != "HHL"
editor.undo
level = editor.level
custom = "TIDELIGHT 10 6 1\nHssR\n0000\nD HHL\n"
raise "Lost schedule" if level.encode != custom || level.encode(false) != custom
raise "Wrap" if level.next_change(3) != 4 || level.next_change(4) != 6
level.schedule("HLHH")
raise "Multi-day wrap" if level.next_change(3) != 6
level.schedule("LH")
raise "Default" if level.encode != text
level = Tidelight:Island.load_text(custom)
["","D HH","D LH","D H","D HLHHLHHLH","D LXH","D HHL\nD HHL","D L L H"].each ->(bad)
  rejected = false
  begin
    Tidelight:Island.load_text(custom.replace("D HHL",bad))
  rescue error
    rejected = true
  raise "Accepted [bad]" if !rejected
<< "PASS tide editing, history, resize, default encoding, wraparound and malformed schedules"

v = Tidelight:Voyage.new(level,true)
plan = Tidelight:Course.new(v,3)
raise "Two dawns" if !v.high? || plan.command != -1 || plan.day != 3 || plan.remaining != 5
raise "Flooded" if v.command(3) || !v.command(-1) || !v.high? || v.changes != []
raise "Ebb" if !v.command(-1) || v.high? || v.changes != [1,2]
raise "Collect crew" if !v.command(3) || !v.escort
raise "High again" if !v.command(-1) || !v.high? || v.command(0)
path = File.join(Env.get("TMPDIR") || "/tmp","narrows-"+Random.uuid.to_s)
begin
  v.save(path)
  v = Tidelight:Voyage.load(path)
  raise "Lost tide" if v.day != 4 || !v.high? || !v.escort || !v.custom
  raise "Return forecast" if Tidelight:Course.new(v,0).day != 6
  raise "Safe return" if !v.command(-1) || !v.command(-1) || !v.command(0) || v.status != "won"
  v.save(path)
  raise "Chart mismatch" if Tidelight:Replay.win(path,text) != nil
  replay = Tidelight:Replay.new(Tidelight:Replay.win(path,custom),"Test")
  replay.seek(3)
  raise "Seek" if replay.voyage.high? || !replay.voyage.escort
  replay.seek(1)
  raise "Rewind" if !replay.voyage.high? || replay.voyage.day != 2
ensure
  File.delete(path) if File.file?(path)
level.days = 2
late = Tidelight:Voyage.new(level)
raise "Forecast past storm" if Tidelight:Course.new(late,3).state != "blocked"
<< "PASS two-day closure, dawn deltas, forecasts, deadline, save, escort and replay"
