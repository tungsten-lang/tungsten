use ../game/editor

-> board
  island = Tidelight:Island.new(12,9,7)
  g = island.grid
  g.count.times ->(i) g.tiles[i] = "g"
  g.tiles[0] = "H"
  g.tiles[1] = "B"
  Tidelight:Editor.new(island)

-> apply(e,a,b)
  original = e.level.encode
  history = e.past.size
  raise "Anchor" if !e.begin_shape(a)
  e.preview(e.level.grid.count-1)
  changes = e.preview(b)
  raise "Destructive preview" if e.level.encode != original || e.past.size != history
  changed = e.end_shape(b)
  predicted = changes.map ->(c) c[0]
  raise "Unexpected cells" if changed != predicted
  changes.each ->(c)
    raise "Changed twice" if e.level.grid.tiles[c[0]] != c[1] || e.level.grid.heights[c[0]] != c[2]
  raise "Anchor leak" if e.anchor >= 0
  if changed.size > 0
    raise "Transaction" if e.past.size != history+1
    painted = e.level.encode
    e.undo
    raise "Undo" if original != e.level.encode
    e.redo
    raise "Redo" if painted != e.level.encode
  else
    raise "Empty history" if e.past.size != history
  changed

e = board()
e.cycle_shape
e.brush = "f"
raise "Line" if e.shape != "Line"
path = apply(e,13,70)
raise "Line length" if path.size != 14
path.each_with_index ->(n,j)
  if j > 0
    raise "Gap" if !e.level.grid.neighbors(n).include?(path[j-1])
raise "Repeated path" if apply(e,70,13) != []
e.brush = "+"
e.radius = 2
wide = apply(e,13,70)
raise "Line radius" if wide.size <= path.size
wide.each ->(i) raise "Double elevation" if e.level.grid.heights[i] != 1
raise "Cancel" if !e.begin_shape(36) || e.end_shape(-1).size != 0 || e.anchor >= 0
e.cycle_shape
raise "Box" if e.shape != "Box"
e.brush = "."
box = apply(e,94,52)
raise "Nested rectangle" if box.size != 28 || box[0] != 52 || box[27] != 94
e.brush = "level"
raise "Wet anchor" if e.begin_shape(52)
e.level.grid.heights[13] = 3
apply(e,13,27)
raise "Grade" if e.level.grid.heights[27] != 3
e.cycle_shape
raise "Oval" if e.shape != "Oval"
e.brush = "s"
oval = apply(e,54,106)
raise "Oval area" if oval.size != 21 || oval.include?(54) || !oval.include?(80)
e.brush = "~"
raise "Single column" if apply(e,107,11).size != 9
e.brush = "H"
raise "Harbor" if e.shaped?()
e.start
raise "Old harbor" if e.stroke(-1,58) != [0,58]
e.finish
e.fill = true
e.brush = "g"
raise "Fill" if e.shaped?()
e.cycle_shape
raise "Reset" if e.fill || e.shape != "Free" || e.shaped?()
<< "PASS shape previews, connected lines, reverse corners, clipping, grading, cancel and history"
