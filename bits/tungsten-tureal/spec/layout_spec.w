use ../game/editor

level = Tidelight:Island.new(10,8,7)
e = Tidelight:Editor.new(level)
e.choose("camp")
e.target(12)
before = level.encode
e.layout("Row",1)
raise "Single tile" if e.layout_at(10).cells != [10] || e.layout_at(12).occupied != [12]
raise "Invalid start" if e.begin_layout(-1) || e.begin_layout(80)
e.begin_layout(10)
raise "Skipped" if e.layout_at(14).cells != [10,11,13,14] || e.layout_at(14).occupied != [12]
raise "Changing preview" if e.layout_at(30).cells != [10,20,30] || level.encode != before
raise "Cancel" if e.end_layout(-1) != [] || e.anchor >= 0 || level.encode != before || e.past.size != 1
e.begin_layout(12)
raise "No-op" if e.end_layout(12) != [] || e.past.size != 1
e.begin_layout(0)
raise "Ties" if e.layout_at(24).cells != [0,11,23,24] || e.layout_at(24).occupied != [12]
e.begin_layout(24)
raise "Reverse" if e.layout_at(0).cells != [24,23,11,0]
e.layout("Ring",1)
e.begin_layout(22)
raise "Ring" if e.layout_at(44).cells != [22,23,24,32,34,42,43,44]
raise "Narrow" if e.layout_at(62).cells != [22,32,42,52,62]
e.layout("Grid",2)
e.choose("a"*64+".glb")
e.transform(3,20,5,-5,25)
e.animation(2,360)
e.begin_layout(56)
raise "Spacing" if e.layout_at(10).cells != [56,54,52,50,36,34,32,30,16,14,10]
placed = e.end_layout(10)
raise "History" if placed.size != 11 || e.selected != -1 || e.past.size != 2 || level.props.size != 12
raise "Occupied" if level.props[12].key != "camp" || e.layout_at(56).occupied != [56]
saved = level.encode
roundtrip = Tidelight:Island.load_text(saved)
placed.each ->(i)
  p = roundtrip.props[i]
  raise "Lost transforms" if !p.same_placement?(e.object) || p.hold != 360 || p.size != 120
e.undo
raise "Undo" if e.level.encode != before
e.redo
raise "Redo" if e.level.encode != saved
e.begin_layout(31)
e.use_tool("select")
raise "Tool change" if e.anchor >= 0 || e.level.encode != saved
e.target(54)
e.transform(0,10,0,0,0)
raise "Independent placement" if e.level.props[52].size != 120 || e.level.props[54].size != 130
<< "PASS rows, grids, rings, occupied cells, cancellation, GLB poses, undo and independent editing"

large = Tidelight:Island.new(128,128,7)
raise "Max chart" if Tidelight:ObjectLayout.new(large,"Grid",1,0,16383).cells.size != 16384
e = Tidelight:Editor.new(large)
59.times ->(j)
  key = ("0"*62)+(10+j).to_s+".glb"
  large.props[j] = Tidelight:Prop.new(key)
e.choose("b"*64+".glb")
e.layout("Grid",1)
e.begin_layout(128)
failed = false
begin
  e.end_layout(259)
rescue error
  failed = true
raise "Partial overflow" if !failed || e.past.size != 0 || large.props.size != 59 || e.anchor >= 0
<< "PASS maximum grid and all-or-nothing import limit"
