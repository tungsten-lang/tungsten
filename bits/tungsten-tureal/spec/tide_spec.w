use ../game/voyage
use ../game/editor

-> inlet(row, days = 5)
  zeroes = "0" * row.size
  Tidelight:Island.load_text("TIDELIGHT 1 [days]\n[row]\n[zeroes]\n")

trail = inlet("HssR")
v = Tidelight:Voyage.new(trail)
raise "low tide" if v.high? || !v.tidal || v.bridge?(1) || !v.command(1) || v.ap != 7
v.command(-1)
raise "flood" if !v.high? || v.routes.distance[2] >= 0 || !v.bridge?(2) || v.routes.distance[0] != 1
raise "high bridge" if !v.command(2) || v.wood != 0 || v.level.grid.tiles[2] != "=" || v.ap != 6
raise "escort" if !v.command(3) || !v.escort || v.rescued != 0 || !v.used[3]
raise "blocked return" if v.command(0)
v.command(-1)
raise "ebb" if v.high? || v.level.grid.tiles[2] != "=" || !v.command(0) || v.rescued != 1 || v.status != "won"
raise "destructive tide" if trail.grid.tiles[2] != "s"
raise "elapsed" if v.elapsed != 19
waiting = v.restart
waiting.command(-1)
waiting.command(-1)
raise "wait" if !waiting.command(3) || !waiting.command(0) || waiting.wood != 1 || waiting.status != "won"
<< "PASS sandbar access, high water refuge, building, ebb, voluntary waiting"

v = Tidelight:Voyage.new(inlet("HRgRB"))
raise "capacity" if !v.command(4) || v.lit != 1 || !v.escort || v.used[3] || !v.used[1]
raise "early finish" if !v.command(0) || v.status != "sailing" || v.escort || v.rescued != 1
v.command(-1)
raise "return trip" if !v.command(3) || !v.command(0) || v.status != "won" || v.rescued != 2
v = Tidelight:Voyage.new(inlet("RgHgR"))
v.command(0)
v.command(4)
raise "wrong pickup timing" if v.convoy != [true,true,false,false,true]
raise "pass through port" if v.rescued != 1 || !v.escort || !v.command(2) || v.status != "won"
v = Tidelight:Voyage.new(inlet("HggggggRggR",8))
raise "signal" if v.seen[7] || !v.command(-2) || !v.seen[7] || v.seen[6] || v.seen[10] || v.routes.distance[7] >= 0
raise "second signal" if !v.command(-2) || !v.seen[10]
<< "PASS one crew per trip, beacons, port along a route, distant signals and fog"

raise "isolated crew" if inlet("HB.R").problems.size == 0
raise "optional prism" if inlet("HB.P").problems.size > 0
raise "required prism" if inlet("HBB.P").problems.size == 0
raise "rescue bound" if inlet("RggHggR",1).survey.min_actions != 12 || inlet("RggHggR",1).problems.size == 0
raise "shared bridge" if inlet("H~RR",2).survey.min_actions != 12
raise "tide lower bound" if trail.survey.min_actions != 6 || trail.survey.min_bridges != 0
e = Tidelight:Editor.new(inlet("HgR"))
["+","s","+"].each ->(k)
  e.brush = k
  e.start
  e.paint(1)
  e.finish
raise "sandbar height" if e.level.grid.heights[1] != 0 || e.level.grid.tiles[1] != "s"
e.undo
raise "history" if e.level.grid.heights[1] != 1 || e.level.grid.tiles[1] != "g"
e.redo
raise "objective" if e.level.survey.rescues != 1 || e.level.survey.lights != 0 || e.level.survey.flats != 1
<< "PASS rescue bounds, disconnected sites, sandbar elevation and history"
