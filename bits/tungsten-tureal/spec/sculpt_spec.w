use ../game/editor

-> hillside
  island = Tidelight:Island.new(9,7,8)
  g = island.grid
  g.count.times ->(i)
    g.tiles[i] = "g"
    g.heights[i] = (i*5+i / 9) % 4
  g.tiles[0] = "H"
  g.tiles[1] = "B"
  [13,14,15].each_with_index ->(i,j)
    g.tiles[i] = [".","~","s"][j]
    g.heights[i] = 0
  Tidelight:Editor.new(island)

e = hillside()
saved = e.level.encode
g = e.level.grid
e.radius = 2
e.brush = "level"
raise "wet anchor" if e.preview(13) != []
prediction = e.preview(22)
raise "empty preview" if prediction.size == 0
raise "preview side effects" if e.level.encode != saved || e.past.size != 0
grade = g.heights[22]
e.start
e.paint(22)
prediction.each ->(change)
  raise "preview mismatch" if g.heights[change[0]] != grade || change[2] != grade
e.stroke(22,29)
e.finish
raise "level anchor" if g.heights[29] != grade
raise "water" if g.heights[13] != 0 || g.heights[14] != 0 || g.heights[15] != 0
raise "history" if e.past.size != 1
e.undo
raise "undo" if e.level.encode != saved
e.redo
raise "redo" if e.level.grid.heights[29] != grade

results = []
[[10,52],[52,10]].each ->(pair)
  editor = hillside()
  editor.brush = "smooth"
  editor.radius = 2
  source = editor.level.grid.heights.dup
  editor.start
  editor.stroke(pair[0],pair[1])
  editor.stroke(pair[1],pair[0])
  editor.finish
  grid = editor.level.grid
  raise "smooth with no change" if source == grid.heights
  grid.heights.each_with_index ->(h,i)
    raise "overshoot" if (h-source[i]).abs > 1
  results.push(editor.level.encode)
raise "order dependent smoothing" if results[0] != results[1]

e = hillside()
e.fill = true
e.brush = "smooth"
predicted = e.preview(22)
e.start
e.paint(22)
raise "fill" if e.past.size != 1 || predicted.size < 10
predicted.each ->(change)
  raise "smoothing preview" if e.level.grid.heights[change[0]] != change[2]
e.undo
raise "undo fill" if e.level.encode != saved
e.fill = false
e.brush = "H"
raise "preview harbor" if e.preview(4) != [[0,"g",0],[4,"H",0]]
e.brush = "?"
raise "pick" if e.preview(4).size != 0
<< "PASS terrain previews, leveling, smoothing, stroke order, fill, wet cells, harbor and history"
