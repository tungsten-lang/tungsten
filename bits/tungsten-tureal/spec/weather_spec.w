use ../game/editor

plain = "TIDELIGHT 1 6\nHssR\n0000\n"
island = Tidelight:Island.load_text(plain)
editor = Tidelight:Editor.new(island)
raise "Empty" if editor.sky(nil)
front = Tidelight:Weather.preset(3)
raise "Start" if !editor.sky(front) || editor.sky(Tidelight:Weather.preset(3))
encoded = "TIDELIGHT 12 6 1\nHssR\n0000\nC 6 6 4 4 6\n"
raise "Sky" if island.encode != encoded || island.encode(false) != plain
raise "Round trip" if Tidelight:Island.load_text(encoded).encode != encoded
raise "Bounds" if editor.sky(front.adjust(4,1)) || editor.sky(front.adjust(1,1))
raise "Direction" if front.adjust(0,1).adjust(0,1).heading != 0 || front.heading != 6
editor.undo
raise "Undo" if editor.level.encode != plain
editor.redo
editor.resize(1)
raise "Resized" if editor.level.weather.encode != front.encode
editor.undo
raise "History" if editor.level.encode != encoded
raise "Clear" if !editor.sky(nil) || editor.level.encode != plain
["","C 2 2 3 4","C 2 3 3 4 5 0","C 8 1 2 3 4","C 3 -1 1 1 1","C 2 1 0 1 1","C 1 3 2 0 2","C 3 4 5 6 7","C 1 2 3 4 05","C 1 2 3 4 5\nC 1 2 3 4 5"].each ->(record)
  rejected = false
  begin
    Tidelight:Island.load_text(encoded.replace("C 6 6 4 4 6",record))
  rescue error
    rejected = true
  raise "Bad cloud record [record]" if !rejected
4.times ->(i)
  state = Tidelight:Weather.preset(i+1)
  raise "Preset" if Tidelight:Weather.decode(state.encode.split(" ")).values != state.values
  raise "Range" if state.layer.opacity > 1 || state.layer.cover > 1
layer = Tureal:CloudLayer.new(11,4,-2,1,~0.5,~0.7)
raise "Projection" if layer.projection(~3.0) != [~126.5,~0.75,~0.25,11]
raise "Period" if layer.projection(~3.0) != layer.projection(~515.0)
still = Tidelight:Weather.new(2,0,1,2,3).layer
raise "Stationary" if still.projection(~0.0) != still.projection(~50.0)
<< "PASS Cloud presets, travel, bounds, resize, history, period and chart format"

source = File.read(File.join(__DIR__,"../assets/levels/breakers.isle"))
level = Tidelight:Island.load_text(source)
level.weather = front
combined = level.encode
raise "Legacy layers" if Tidelight:Island.load_text(combined).encode != combined || !combined.ends_with?("D LHHHL\nW 2 3 3 3 0\nC 6 6 4 4 6\n")
level.weather = nil
raise "Restored v11" if level.encode != source
<< "PASS Combined lamps, tides, waves, clouds and v11 restoration"
