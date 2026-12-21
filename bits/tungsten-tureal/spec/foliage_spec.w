use ../lib/scatter
use ../game/editor

points = Tureal:Scatter.cell(5,7,16,2)
raise "Density" if points.take(6) != Tureal:Scatter.cell(5,7,6,2)
raise "Seed" if points == Tureal:Scatter.cell(5,7,16,3)
raise "Empty" if Tureal:Scatter.cell(1,2,0) != []
points.each_with_index ->(p,j)
  raise "Cell" if (p[0]-5).abs > ~0.451 || (p[1]-7).abs > ~0.451
  raise "Pose" if p[2] < ~0.71 || p[2] > ~1.27 || p[3] < 0 || p[3] >= ~6.284
  points.take(j).each ->(q)
    raise "Separation" if Math.hypot(p[0]-q[0],p[1]-q[1]) < ~0.0999
<< "PASS repeatable placement, density, pose and spacing"

chart = "TIDELIGHT 1 8\nHggB\ngggg\n.gg.\n0000\n0010\n0000\n"
e = Tidelight:Editor.new(Tidelight:Island.load_text(chart))
e.planting(0,6)
e.cycle_shape
e.cycle_shape
raise "Box" if !e.begin_shape(0)
changed = e.preview(11)
raise "Preview" if changed.size != 8 || e.level.flora.size != 0
raise "Footprint" if e.end_shape(11) != [1,2,4,5,6,7,9,10]
saved = e.level.encode
raise "Layer" if !saved.starts_with?("TIDELIGHT 8 8 3") || e.level.encode(false) != chart
raise "Roundtrip" if Tidelight:Island.load_text(saved).encode != saved
e.undo
raise "Undo" if e.level.encode != chart
e.redo
raise "Redo" if e.level.encode != saved
e.begin_shape(1)
raise "Duplicate" if e.end_shape(7) != [] || e.past.size != 1
e.planting(1,3)
e.begin_shape(4)
e.end_shape(5)
e.brush = "clear_flora"
e.begin_shape(5)
e.end_shape(5)
raise "Clear" if e.level.flora[4] != [1,3] || e.level.flora[5] != nil || e.level.grid.tiles[5] != "g"
e.copy_rect(4,5)
e.rotate_stamp
e.paste(6)
raise "Stamp" if e.level.flora[6] != [1,3] || e.level.flora[10] != nil
e.brush = "+"
e.begin_shape(6)
e.end_shape(6)
raise "Elevation" if e.level.flora[6] != [1,3] || e.level.grid.heights[6] != 1
e.brush = "~"
e.begin_shape(6)
e.end_shape(6)
raise "Flood" if e.level.flora[6] != nil
e.undo
restored = e.level.encode
e.resize(1)
raise "Resize" if e.level.flora[15] != [1,3]
e.resize(-1)
raise "Crop" if e.level.encode != restored
e.level.moonlit = true
e.level.sounds[1] = Tidelight:Emitter.new
e.level.lamps[2] = Tidelight:Lamp.new
mixed = e.level.encode
raise "Lost layers" if Tidelight:Island.load_text(mixed).encode != mixed
<< "PASS planting, preview, undo, redo, stamp, height, flood, sound, lamps and resize"

header = "TIDELIGHT 8 8 1\nHgB\n000\n"
["","F 01 0 3","F 1 0 0","F 1 3 6","F 1 -1 6","F 3 0 3","F 0 1 3","F 1 1 6\nF 1 2 3"].each ->(bad)
  rejected = false
  begin
    Tidelight:Island.load_text(header+bad+"\n")
  rescue error
    rejected = true
  raise "Accepted [bad]" if !rejected
<< "PASS malformed planting rejection"
