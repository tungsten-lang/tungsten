use ../game/session

text = File.read(__DIR__+"/../demo/Festival.isle")
chart = Tidelight:Island.load_text(text)
raise "Festival round trip" if chart.encode != text
raise "Missing banners" if chart.props.values.count(->(p) p.key == "pennant") < 10
raise "External assets" if chart.dependencies.size != 0
v = Tidelight:Voyage.new(chart,true)
route = [[81,78,76,77],[78,79,82,97],[83,84,85,87],[82,67,52],[22,82]]
route.each_with_index ->(moves,k)
  raise "Rest" if k > 0 && !v.command(-1)
  moves.each ->(cell)
    raise "Day [v.day], action [cell], pos [v.pos], [v.ap] left" if !v.command(cell)
  raise "Missed rescue" if k == 0 && !v.escort
  raise "Missed trade" if k == 1 && (v.rescued != 1 || v.prisms != 2)
raise "Storm" if v.day != 5 || v.status != "won" || v.lit != 2
copy = v.restart
v.log.each ->(cell) raise "Replay action [cell]" if !copy.command(cell)
raise "Different replay" if copy.status != "won" || copy.elapsed != v.elapsed || copy.chart != text
<< "PASS Festival crossing, trade, rescue, two beacons, safe return and replay in [v.elapsed] actions"

e = Tidelight:Editor.new(chart)
e.choose("pennant")
e.target(67)
e.transform(4,20,5,-20,5)
e.copy_rect(67,67)
e.rotate_stamp
e.paste(127)
raise "Rotated cloth" if e.level.props[127].encode != "pennant 10 120 20 5 5"
3.times -> e.undo
raise "Undo" if e.level.encode != text
<< "PASS pennant placement, stamp rotation and complete undo"
