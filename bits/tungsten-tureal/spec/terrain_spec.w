use ../game/editor

g = Tureal:Grid.new(4, 3)
raise "boundary" if g.index(-1, 1) != -1 || g.neighbors(3) != [2, 7]
paths = Tureal:Routes.new(g, 0, [1, 5, 1, 1, 1, 1, 1, 0, 1, 1, 1, 1], 4)
raise "weighted path" if paths.path(2) != [4, 5, 6, 2] || paths.distance[2] != 4
raise "blocked and too far" if paths.distance[7] != -1 || paths.distance[3] != -1
e = Tidelight:Editor.new(Tidelight:Island.new(5, 4, 6))
raise "empty" if e.level.problems.size != 2
e.fill = true
e.start
e.paint(3)
e.fill = false
e.brush = "H"
e.start
e.paint(1)
e.paint(0)
e.finish
e.brush = "B"
e.start
e.paint(19)
e.finish
raise "validate" if e.level.problems.size != 0 || e.level.grid.tiles[1] != "g"
e.brush = "+"
e.radius = 1
e.start
e.paint(7)
e.paint(8)
e.finish
text = e.level.encode
raise "height" if e.level.grid.heights[8] != 1 || e.level.grid.heights[9] != 1
e.undo
raise "undo" if e.level.grid.heights[7] != 0
e.redo
raise "redo" if e.level.encode != text
e.undo
e.deadline(1)
e.redo
raise "history fork" if e.level.days != 7 || e.level.grid.heights[7] != 0
<< "PASS routes, validation, brush strokes, undo and redo"

original = e.level.encode
e.copy_rect(6,0)
e.rotate_stamp
e.paste(8)
raise "relocate harbor" if e.level.grid.tiles[9] != "H" || e.level.problems.size > 0
e.resize(1)
raise "expand" if e.level.grid.width != 7 || e.level.grid.tiles[19] != "H"
e.undo
e.undo
raise "undo paste and resize" if e.level.encode != original
e.paste(19)
raise "clipped paste" if e.level.grid.tiles.size != 20
<< "PASS stamp rotation, clipped paste, map resize"

["", "TIDELIGHT 1 8\nH.\n0", "TIDELIGHT 1 2\nH?\n00", "TIDELIGHT 1 1\n~\n1", "TIDELIGHT 1 0\ng\n0"].each ->(bad)
  rejected = false
  begin
    Tidelight:Island.load_text(bad)
  rescue error
    rejected = true
  raise "accepted corrupt chart" if !rejected
disconnected = Tidelight:Island.load_text("TIDELIGHT 1 4\nH.B\n000")
raise "isolated beacon" if disconnected.problems.size != 1
<< "PASS chart rejection and reachability"

brush = Tidelight:Editor.new(Tidelight:Island.new(12,9,9))
brush.start
brush.stroke(0,107)
brush.finish
grid = brush.level.grid
raise "gap in diagonal" if grid.region(0).size != 20 || grid.tiles[107] != "g"
brush.brush = "+"
brush.start
brush.stroke(107,0)
brush.stroke(0,107)
brush.finish
raise "multiple raises on one drag" if grid.heights.sum != 20
brush.undo
raise "undo drag" if brush.level.grid.heights.sum != 0
brush.brush = "H"
brush.start
brush.paint(0)
brush.paint(1)
brush.paint(0)
brush.finish
raise "revisited harbor" if brush.level.grid.tiles[0] != "H"
<< "PASS connected brush drags, elevation overlap and harbor relocation"
