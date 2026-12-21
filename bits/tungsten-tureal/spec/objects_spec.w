use ../game/session

legacy = "TIDELIGHT 1 4\nHggB\ngggg\n0000\n0000\n"
chart = Tidelight:Island.load_text(legacy)
raise "v1 not preserved" if chart.encode != legacy
e = Tidelight:Editor.new(chart)
e.choose("mill")
e.target(1)
e.transform(1,25,15,-20,10)
e.target(2)
e.choose("camp")
e.target(4)
saved = e.level.encode
raise "version" if !saved.starts_with?("TIDELIGHT 2 4 2\n")
raise "round trip" if Tidelight:Island.load_text(saved).encode != saved
mill = e.level.props[1]
raise "restored placement" if !mill.same_placement?(Tidelight:Island.load_text(saved).props[1])
raise "changed placement" if mill.same_placement?(Tidelight:Prop.new("mill"))
raise "changed batch" if mill.same_placement?(e.level.props[4])
raise "legacy view" if e.level.encode(false) != legacy
e.use_tool("select")
e.target(1)
e.use_tool("move")
failed = false
begin
  e.target(2)
rescue error
  failed = true
raise "move overwrites" if !failed || e.level.encode != saved
e.target(6)
raise "move" if e.level.props[1] != nil || e.level.props[6].encode != "mill 1 125 15 -20 10"
e.undo
raise "undo move" if e.level.encode != saved || e.selected != -1
e.redo
raise "redo move" if e.level.props[6].key != "mill"
e.undo
e.copy_rect(0,1)
e.rotate_stamp
e.paste(2)
raise "stamp rotates offsets and facing" if e.level.props[6].encode != "mill 7 125 20 15 10"
raise "blank stamp clears" if e.level.props[2] != nil
e.undo
e.resize(1)
raise "grow" if e.level.props[8].key != "mill" || e.level.props.size != 3
e.undo
e.use_tool("erase")
e.target(4)
raise "erase" if e.level.props.size != 2
e.undo
raise "undo erase" if e.level.encode != saved
v = Tidelight:Voyage.new(e.level)
e.use_tool("select")
e.target(4)
e.transform(2,-10,0,0,0)
raise "shared playtest" if v.level.encode != saved || v.restart.level.encode != saved
raise "decoration affects movement" if !v.command(3) || !v.command(0) || v.status != "won"
<< "PASS object transforms, occupancy, stamps, history, v1/v2 and playtest isolation"

["P 0 ../escape.obj 0 100 0 0 0","P 0 mill 24 100 0 0 0","P 1 camp 2 100 0 0 0","P 8 mill 0 100 0 0 0","P 0 buoy 0 0 0 0 0","P 0 jetty 0 100 0 0 101","P 0 jetty 0 100 0.1 0 0","P 0"].each ->(record)
  failed = false
  begin
    Tidelight:Island.load_text(saved + record + "\n")
  rescue error
    failed = true
  raise "invalid record [record]" if !failed
<< "PASS invalid and duplicate object records"

key = ("a" * 64) + ".glb"
e.choose(key)
e.target(3)
plain = e.level.encode
e.animation(2,375)
held = e.level.encode
raise "playback format" if !held.starts_with?("TIDELIGHT 5 ") || !held.include?("A 3 2 375")
raise "round trip" if Tidelight:Island.load_text(held).encode != held
e.undo
raise "undo pose" if e.level.encode != plain
e.redo
e.copy_rect(3,3)
e.rotate_stamp
e.paste(7)
raise "lost pose" if e.level.props[7].hold != 375 || e.level.props[7].clip != 2
e.use_tool("select")
e.target(3)
e.animation(1,-1)
e.transform(1,25,0,0,0)
raise "separate poses" if e.level.props[3].batch == e.level.props[7].batch || e.level.props[3].clip != 1
["A 3 0 1","A 6 1 -1","A 3 0 -2","A 3 0 -1","A 3 -1 0","A 3 1x 0"].each ->(record)
  failed = false
  begin
    text = record == "A 3 0 1" ? held : held.replace("A 3 2 375\n","")
    Tidelight:Island.load_text(text + record + "\n")
  rescue error
    failed = true
  raise "invalid playback [record]" if !failed
<< "PASS clip and held pose, transformed copy, undo, v5 round trip and invalid records"
