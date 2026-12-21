use ../game/session

base = "TIDELIGHT 1 3\nHggB\ngggg\ngggg\n0000\n0000\n0000\n"
e = Tidelight:Editor.new(Tidelight:Island.load_text(base))
raise "legacy changed" if e.level.encode != base
e.use_tool("lamp_place")
e.adjust_lamp(4,1)
e.target(0)
e.clock()
e.adjust_lamp(5,1)
e.adjust_lamp(0,3)
value = e.level.lamps[0]
raise "properties" if value.encode != "3 3 3 4 1 night 1"
raise "schedule" if !value.enabled?(true,false) || value.enabled?(false,true)
beam = value.light(0,0,0)
raise "axis" if beam.direction[2] >= 0 || beam.direction[1] >= 0 || beam.range != 3
raise "post" if (beam.x-~0.34).abs > ~0.0001 || beam.y != 1
e.use_tool("place")
e.target(0)
e.use_tool("sound_place")
e.target(0)
e.copy_rect(0,1)
e.rotate_stamp
e.paste(2)
v = e.level.lamps[2]
raise "clockwise" if v.aim != 3 || v.mount != 2 || v.light(0,0,0).direction[0] < ~0.7
raise "coexisting layers" if e.level.sounds[2] == nil || e.level.props[2] == nil
e.use_tool("lamp_select")
e.target(2)
e.use_tool("lamp_move")
e.target(3)
raise "independent move" if e.level.lamps[2] != nil || e.level.props[2] == nil || e.selected != 3
e.adjust_lamp(2,1)
stored = e.level.encode
raise "new format" if !stored.starts_with?("TIDELIGHT 7 3 3\n") || !stored.include?("\nN\n")
raise "round trip" if Tidelight:Island.load_text(stored).encode != stored
e.undo
raise "undo" if e.level.lamps[3].radius != 3
e.redo
raise "redo" if e.level.encode != stored
e.resize(1)
raise "resize" if !e.level.moonlit || e.level.lamps[10].radius != 4
e.resize(-1)
raise "shrink" if e.level.encode != stored
e.use_tool("lamp_erase")
e.target(3)
raise "erase" if e.level.lamps.size != 1
e.undo
raise "restore" if e.level.encode != stored
<< "PASS lamp schedule, cone, placement, independent layers, stamp rotation, resize, undo and redo"

header = "TIDELIGHT 7 3 2\nHggB\ngggg\n0000\n0000\n"
good = "L 3 0 2 4 4 0 always 0"
["","N\nN",good+"\n"+good,"L -1 0 2 4 4 0 always 0","L 8 0 2 4 4 0 always 0","L 2 0 0 4 4 0 always 0","L 1 0 2 4 4 9 always 0","L 1 0 2 4 4 0 bad 0","L 2 0 2 4 4 0 high 5","L 2 0 2 04 4 0 high 0"].each ->(record)
  failed = false
  begin
    Tidelight:Island.load_text(header+record+"\n")
  rescue error
    failed = true
  raise "malformed light accepted [record]" if !failed
dense = Tidelight:Island.new(17,16,3)
256.times ->(i) dense.lamps[i] = Tidelight:Lamp.new
full = Tidelight:Editor.new(dense)
saved = dense.encode
full.copy_rect(0,0)
raise "paste overflow" if full.paste(256) != false || full.level.encode != saved || full.past.size != 0
full.use_tool("lamp_place")
blocked = false
begin
  full.target(256)
rescue error
  blocked = true
raise "capacity" if !blocked || full.level.encode != saved
<< "PASS invalid and duplicate records and atomic light capacity"

# An explicit source size requires v9. Normal-sized lamps keep their
# original records, including the v7 and v8 headers and replay bytes.
sizes = Tidelight:Editor.new(Tidelight:Island.load_text(stored))
sizes.use_tool("lamp_select")
sizes.target(3)
raise "Default width" if sizes.lamp.size != 2 || sizes.lamp.light(0,0,0).spread != 1
sizes.adjust_lamp(7,2)
wide = sizes.level.encode
raise "Size version" if !wide.starts_with?("TIDELIGHT 9 ") || sizes.lamp.size_name != "Wide"
raise "Source radius" if sizes.lamp.light(0,0,0).spread != ~3.5 || sizes.lamp.rotate.size != 4
raise "Size round trip" if Tidelight:Island.load_text(wide).encode != wide
sizes.undo
raise "Size undo" if sizes.level.encode != stored
sizes.redo
raise "Size redo" if sizes.level.encode != wide
sizes.copy_rect(3,3)
sizes.rotate_stamp
sizes.paste(5)
raise "Size stamp" if sizes.level.lamps[5].size != 4
terrain = sizes.level.encode(false)
sizes.level.flora[6] = [0,10]
mixed = sizes.level.encode
raise "Mixed v9" if Tidelight:Island.load_text(mixed).encode != mixed || sizes.level.encode(false) != terrain
legacy = header.replace("TIDELIGHT 7","TIDELIGHT 9")
[header+good+" 1",legacy+good,legacy+good+" -1",legacy+good+" 5",legacy+good+" 02",legacy+good+" 2",legacy+good+" 4 0"].each ->(text)
  failed = false
  begin
    Tidelight:Island.load_text(text+"\n")
  rescue error
    failed = true
  raise "Accepted malformed lamp width" if !failed
<< "PASS mixed foliage, lamp sizes, legacy chart bytes, v9 validation, stamping and undo"

[stored,wide].each ->(chart)
  a = Tidelight:Session.new(File.join(__DIR__,"../assets"),"build/lamps-"+Random.uuid.to_s)
  a.edit
  a.editor.replace(Tidelight:Island.load_text(chart))
  a.store
  a.test
  raise "test" if a.mode != "test" || !a.voyage.level.moonlit
  [3,2].each ->(i)
    raise "order [i]" if !a.order(i)
  raise "win" if a.voyage.status != "won"
  a.edit
  bundle = a.export_chart
  b = Tidelight:Session.new(File.join(__DIR__,"../assets"),"build/receiver-"+Random.uuid.to_s)
  b.play_chart(bundle+"/chart.isle")
  b.edit
  b.import_chart(bundle+"/chart.isle")
  raise "portable" if b.voyage.chart != chart || b.proof == nil
  b.watch(-1)
  b.replay.seek(b.replay.length)
  raise "replay" if b.replay.voyage.status != "won" || b.replay.voyage.level.lamps[3].aim != 3
  raise "Replay size" if b.replay.voyage.level.lamps[3].size != (chart == wide ? 4 : 2)
  << "PASS lamp export, fresh profile and replay"
