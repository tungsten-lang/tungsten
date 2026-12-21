use ../game/voyage
use ../lib/camera

level = Tidelight:Island.load_text("TIDELIGHT 1 4\nHf~BPB\n000000\n")
v = Tidelight:Voyage.new(level)
raise "invisible" if v.seen[5] || v.command(3) || v.command(2)
raise "grove" if !v.command(1) || v.wood != 3 || v.ap != 6
raise "bridge" if !v.command(2) || v.wood != 2 || v.level.grid.tiles[2] != "="
raise "source changed" if level.grid.tiles[2] != "~"
raise "travel" if !v.command(3) || !v.command(5) || v.lit != 2 || v.prisms != 0 || v.ap != 0
raise "spent" if v.command(0) || v.command(-2)
v.command(-1)
raise "return" if !v.command(0) || v.status != "won" || v.wood != 2
raise "terminal" if v.command(-1)
v = v.restart
raise "survey" if !v.command(-2) || !v.seen[5] || v.ap != 6
4.times -> v.command(-1)
raise "storm" if v.status != "lost"
c = Tureal:Orbit.new(1200, 720)
c.reset(~2.0, ~1.0, ~9.0)
c.pan(40, -32)
c.zoom(~0.75)
4.times ->
  c.turn(~1.570796327)
  x = c.project_x(3,0)
  y = c.project_y(3,0,0)
  raise "pick" if c.plane_cell(level.grid, x, y, ~0.0) != 3
  c.focus(3,~0.77,2)
  raise "elevated focus" if (c.project_x(3,2)-600).abs > ~0.00001 || (c.project_y(3,~0.77,2)-360).abs > ~0.00001
  c.zoom(~0.3,~1.85)
raise "close focus" if c.span != ~1.85
<< "PASS expedition, fog, supplies, bridge, victory, storm and camera"
