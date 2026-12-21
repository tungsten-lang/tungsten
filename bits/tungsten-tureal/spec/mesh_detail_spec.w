use ../game/session

base = "TIDELIGHT 1 4\nHggB\ngggg\n0000\n0000\n"
a = "a"*64 + ".gltf"
b = "b"*64 + ".obj"
c = "c"*64 + ".glb"
e = Tidelight:Editor.new(Tidelight:Island.load_text(base))
levels = [[96,b],[24,c]]
e.assign_detail(a,levels)
levels[1][0] = 7
chart = "TIDELIGHT 14 4 2\nHggB\ngggg\n0000\n0000\n"
expected = chart + "Q [a] 96 [b]\nQ [a] 24 [c]\n"
raise "Brush preset" if e.level.encode != expected || e.level.encode(false) != base
raise "Cache" if e.snapshot != expected || !e.dirty?
e.assign_detail(a,[[96,b],[24,c]])
e.undo
raise "Undo or duplicate history" if e.level.encode != base || e.dirty?
e.redo
raise "Redo" if e.level.encode != expected
e.assign_detail(c,[[32,b]])
raise "Sharing" if e.level.imports != [a,b,c] || e.level.dependencies != [a,b,c]
e.choose(a)
e.target(2)
e.resize(1)
raise "Resize" if e.level.details[c] != [[32,b]] || e.level.props[9].key != a
e.undo
v = Tidelight:Voyage.new(e.level,true)
raise "Playtest" if v.level.encode != e.snapshot || v.restart.level.encode != e.snapshot
e.assign_detail(c,[])
e.assign_detail(a,[])
raise "Downgrade" if !e.level.encode.starts_with?("TIDELIGHT 2 ") || e.level.imports != [a]
raise "Shared chart" if v.level.details.size != 2
e.undo
e.water(Tidelight:SeaState.preset(2))
[0,1].each ->(i)
  combined = e.level.encode
  raise "Water" if Tidelight:Island.load_text(combined).encode != combined
  e.water(e.level.sea.adjust(5,1))

valid = "Q [a] 96 [b]\n"
bad = ["","Q [a] 8 [a]","Q [a] 8 mill","Q camp 8 [a]","Q [a] 01 [c]","Q [a] 0 [b]","Q [a] 4097 [c]","Q [a] 8.0 [b]"]
bad += [valid+"Q [a] 1 [b]",valid+"Q [a] 96 [c]",valid+"Q [a] 97 [c]",valid+"P 1 [a] 0 100 0 0 0\nA 1 1 -1"]
too_many = ""
8.times ->(i)
  key = "f"*63+i.to_s+".obj"
  too_many += "Q [a] [8-i] [key]\n"
bad.push(too_many)
bad.each ->(record)
  failed = false
  begin
    Tidelight:Island.load_text(chart + record + "\n")
  rescue error
    failed = true
  raise "Accepted [record]" if !failed

# A failed edit must not consume the redo entry or alter any placement.
e = Tidelight:Editor.new(Tidelight:Island.new(10,10,7))
59.times ->(i)
  digits = i.to_s
  key = "d"*(64-digits.size)+digits+".obj"
  e.level.props[i] = Tidelight:Prop.new(key)
e.choose(a)
e.target(0)
e.transform(1,0,0,0,0)
e.undo
before = e.snapshot
failed = false
begin
  e.assign_detail(a,[[1,c]])
rescue error
  failed = true
raise "Capacity" if !failed || e.snapshot != before
e.redo
raise "Lost redo" if e.level.props[0].turn != 1
e.use_tool("erase")
e.target(1)
e.assign_detail(a,[[1,c]])
raise "Shared references" if e.level.imports.size != 59
<< "PASS chart detail levels, dependencies, history, limits, legacy formats, playback and water"
