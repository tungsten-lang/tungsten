use ../game/editor

-> verify_rows(e)
  text = e.level.encode
  raise "Stale chart" if text != e.snapshot || text != e.snapshot
  raise "Readback" if Tidelight:Island.load_text(text).encode != text
  text

plain = "TIDELIGHT 1 4\nHggB\ngggg\n0000\n0000\n"
chart = Tidelight:Island.load_text(plain)
e = Tidelight:Editor.new(chart)
raise "Legacy" if verify_rows(e) != plain || e.dirty?
# Equal lengths, different row boundaries. An undo must restore the width.
e.replace(Tidelight:Island.load_text("TIDELIGHT 1 4\nHg\ngB\ngg\ngg\n00\n00\n00\n00\n"))
verify_rows(e)
e.undo
raise "Width" if verify_rows(e) != plain || e.dirty?
chart = e.level
chart.grid.tiles[1] = "f"
verify_rows(e)
chart.grid.heights[1] = 2
verify_rows(e)
chart.grid.tiles[1] = "g"
chart.grid.heights[1] = 0
raise "Changed back" if e.dirty?

# A shared prop stays unchanged as the material table and cell order vary.
style = Tidelight:Surface.new("b"*64+".mat",125,50,"box","blend",70,true)
p = Tidelight:Prop.new("f"*64+".glb",3,120,0,0,0,style,2,315)
chart.props[6] = p
chart.props[1] = p
base = verify_rows(e)
raise "Object order" if !base.include?("P 1 [p.encode] 0 125 50 box blend 70 2\nA 1 2 315\nP 6 ")
chart.ground = Tidelight:Surface.new("a"*64+".mat")
raise "Stale material ID" if !verify_rows(e).include?("P 6 [p.encode] 1 125 ")
chart.ground = nil
raise "Material removed" if verify_rows(e) != base
chart.props.delete(1)
chart.props[2] = p
moved = verify_rows(e)
raise "Moved row" if moved == base || moved.include?("P 1 ")
e.use_tool("select")
e.target(2)
e.transform(1,0,5,0,0)
turned = verify_rows(e)
raise "Undo payload" if e.past.last != moved || turned == moved
e.animation(0,-1)
raise "Animation carried over" if verify_rows(e).include?("A 2 ")
e.undo
raise "Undo" if verify_rows(e) != turned
e.redo
raise "Redo" if verify_rows(e).include?("A 2 ")
e.start
e.level.grid.heights[4] = 3
verify_rows(e)
raise "Cancel" if !e.cancel_stroke || e.level.grid.heights[4] != 0
verify_rows(e)
<< "PASS snapshots, equal-size reshape, materials, shared props, animation, undo, redo and cancellation"
