use ../game/editor
use ../game/voyage
use ../game/replay

plain = "TIDELIGHT 1 6\nHssR\n0000\n"
isle = Tidelight:Island.load_text(plain)
e = Tidelight:Editor.new(isle)
raise "Legacy" if e.water(nil) || isle.encode != plain
sea = Tidelight:SeaState.preset(3)
raise "Changed" if !e.water(sea) || e.water(Tidelight:SeaState.preset(3))
text = "TIDELIGHT 11 6 1\nHssR\n0000\nW 7 6 5 6 2\n"
raise "Encoding" if isle.encode != text || isle.encode(false) != plain
raise "Decode" if Tidelight:Island.load_text(text).encode != text
raise "Limits" if e.water(sea.adjust(1,1)) || e.water(sea.adjust(2,1)) || e.water(sea.adjust(3,1))
raise "Wrapped" if sea.adjust(0,1).heading != 0 || sea.adjust(4,1).adjust(4,1).tint != 0
raise "Immutable" if sea.encode != "7 6 5 6 2"
north = sea.adjust(0,1).wind
raise "Heading" if (north[1]+~1.0).abs > ~0.000001 || north[0].abs > ~0.000001
e.undo
raise "Undo" if e.level.encode != plain
e.redo
raise "Redo" if e.level.encode != text
e.tides("HHLL")
e.resize(1)
raise "Resize" if e.level.sea.encode != sea.encode || e.level.tides != "HHLL"
e.undo
raise "Bad default" if !e.water(nil) || e.level.encode != text.replace("11 6 1","10 6 1").replace("W 7 6 5 6 2","D HHLL")
["","W 7 6 5 6","W 8 6 5 6 2","W 2 7 5 6 2","W 7 1 0 6 2","W 7 2 1 -1 2","W 1 2 3 4 4","W 01 1 1 1 1","W 0 1 1 0 0\nW 2 3 2 1 1"].each ->(bad)
  rejected = false
  begin
    Tidelight:Island.load_text(text.replace("W 7 6 5 6 2",bad))
  rescue error
    rejected = true
  raise "Invalid state accepted [bad]" if !rejected
<< "PASS wave presets, limits, encoding, malformed records, resize, undo and legacy data"

level = Tidelight:Island.load_text(File.read(File.join(__DIR__,"../assets/levels/saltglass.isle")))
level.sea = Tidelight:SeaState.preset(4)
chart = level.encode
raise "Lost combined layers" if Tidelight:Island.load_text(chart).encode != chart
v = Tidelight:Voyage.new(level,true)
File.read(File.join(__DIR__,"../tests/saltglass.route")).strip.split(" ").each ->(cmd)
  raise "Expedition order" if !v.command(cmd.to_i)
raise "Return" if v.status != "won"
path = File.join(Env.get("TMPDIR") || "/tmp", "waves-"+Random.uuid.to_s)
begin
  v.save(path)
  loaded = Tidelight:Voyage.load(path)
  raise "Save" if loaded.level.sea.encode != "4 2 2 4 3" || loaded.chart != chart
  replay = Tidelight:Replay.new(Tidelight:Replay.win(path,chart),"Waves")
  replay.seek(14)
  raise "Replay" if replay.voyage.level.sea.values != level.sea.values || replay.voyage.level.tides != "HLLH"
ensure
  File.delete(path) if File.file?(path)
<< "PASS sea state with lighting, foliage, tides, rescue, saved expedition and replay"

glass = Tidelight:SeaState.preset(1).adjust(5,1)
chart13 = "TIDELIGHT 13 6 1\nHssR\n0000\nW 5 1 2 2 1 1\n"
e = Tidelight:Editor.new(Tidelight:Island.load_text(plain))
raise "Finish" if !e.water(glass) || e.level.encode != chart13 || Tidelight:Island.load_text(chart13).encode != chart13
raise "Finish wrap" if glass.adjust(5,-1).adjust(5,-1).finish != 3
raise "Lost finish" if glass.adjust(0,1).finish != 1
e.undo
raise "Water undo" if e.level.encode != plain
e.redo
raise "Water redo" if e.level.encode != chart13
e.water(glass.adjust(5,-1))
raise "Legacy sea encoding" if e.level.encode != "TIDELIGHT 11 6 1\nHssR\n0000\nW 5 1 2 2 1\n"
[chart13.replace("13 6","12 6"),chart13.replace("2 1 1","2 1 0"),chart13.replace("2 1 1","2 1 -1"),chart13.replace("2 1 1","2 1 4"),chart13.replace("2 1 1","2 1 01")].each ->(bad)
  rejected = false
  begin
    Tidelight:Island.load_text(bad)
  rescue error
    rejected = true
  raise "Invalid finish" if !rejected
<< "PASS authored water finish, round trip, fallback, history and input validation"
