# Compare two independent players after each sampled edit, including
# map symbols, lighting, the raw sun / reflection / camera and the HUD.
use ../game/app
GC.enable

-> player(cache)
  app = Tidelight:App.new("assets","build/brush-"+Random.uuid.to_s,true)
  app.coast.cache_edits = cache
  app.hud.clip_grid = cache
  app.act("map6")
  app.act("edit")
  app.act("lighting")
  app.camera.reset(40,44,~12.5)
  app.coast.settle
  app

-> picture(app)
  app.frame()
  pixels = ByteArray.new(1440*900*4)
  raise "Readback" if !ccall("w_tu_read_rgba",pixels) || app.coast.film_error != ""
  frames = app.coast.film.view_snapshot
  raise "Incomplete HDR buffers" if frames.include?(nil)
  frames.push(pixels)
  frames

-> compare(players,label)
  a = players[0]
  b = players[1]
  x = picture(a)
  y = picture(b)
  x.each_with_index ->(plane,k)
    raise "Different image [label] plane [k]" if plane != y[k]
  raise "Symbols [label]" if a.navigator.markers != b.navigator.markers
  raise "History [label]" if a.session.editor.past != b.session.editor.past || a.session.level.encode != b.session.level.encode
  raise "Triangles [label]" if a.coast.scene.casters != b.coast.scene.casters || a.coast.triangles != b.coast.triangles

-> drag(players,brush,points,radius = 0,packed = false)
  players.each ->(app)
    e = app.session.editor
    e.brush = brush
    e.radius = radius
    e.start
  prev = -1
  fast = players[1]
  slow = players[0]
  g = fast.session.level.grid
  points.each ->(p)
    i = g.index(p[0],p[1])
    expected = slow.session.editor.stroke(prev,i)
    slow.rebuild
    changed = fast.stroke(prev,i)
    raise "Missing cells" if changed != expected
    if changed.size > 0
      raise "Fallback" if fast.coast.edit_cells != changed
      rows = {}
      changed.each ->(cell) rows[cell / g.width] = true
      raise "Rows" if rows.size != fast.navigator.updated_rows
      if changed.size == 1 && fast.coast.shore_bytes > 0
        raise "Upload size" if fast.coast.shore_bytes != 100
    compare(players,"[brush] [i]")
    view = fast.coast.overview
    if packed && prev >= 0 && changed.size > 0
      raise "Expected partial pack at [brush] [i]" if !view.active || view.refreshed <= 0 || view.refreshed >= view.bytes
    prev = i
  players.each ->(app) app.session.editor.finish
  compare(players,"release [brush]")

raise "Window" if !ccall("w_tu_open","Brush check",1440,900,true)
begin
  players = [player(false),player(true)]
  compare(players,"start")
  drag(players,".",[[40,44],[42,44],[42,44],[42,45]])
  drag(players,"f",[[40,44],[41,44],[42,45],[40,44]])
  drag(players,"+",[[40,44],[42,45]],1)
  drag(players,"B",[[41,43],[42,43]])
  drag(players,"H",[[39,43]])
  drag(players,"s",[[39,45],[40,45]])
  ["undo","redo","lighting"].each ->(action)
    players.each ->(app) app.act(action)
    raise "Unsafe delta" if players[1].coast.edit_cells != nil
    compare(players,action)
  players.each ->(app)
    app.camera.reset(40,36,~85.0)
    app.coast.settle
  compare(players,"overview")
  drag(players,".",[[40,44],[42,44],[43,44]],0,true)
  drag(players,"f",[[40,44],[42,44],[43,44]],0,true)
  overview = players[1].coast.overview
  raise "No packed ranges" if !overview.active || overview.bytes <= 0 || overview.bytes > 8388608
  raise "Redundant refresh" if overview.refreshed != 0
  mesh = players[1].coast.scene.mesh
  raise "Missing copies" if mesh.mirror_bytes <= 0 || mesh.mirror_bytes > 64*1024*1024
  mesh.reserve_mirrors(262144)
  raise "Excess storage" if mesh.mirror_bytes > 262144
  drag(players,"f",[[0,0],[1,0]])
  drag(players,"~",[[79,71],[78,71]])
  raise "Storage release" if mesh.reserve_mirrors(0) != 0
  drag(players,".",[[31,31],[33,32]],1)
  drag(players,"g",[[31,31],[33,32]],1)
  players.each ->(app)
    app.camera.reset(40,44,~12.5)
    app.coast.settle
  compare(players,"return")
  5.times ->(j)
    players.each ->(app)
      app.camera.turn(~1.256637)
      app.camera.tilt(~0.18+j*~0.29)
      app.camera.zoom(~0.83)
    compare(players,"angle [j]")
  g = players[0].session.level.grid
  ["s","+", "f"].each ->(brush)
    players.each ->(app)
      app.act("shape")
      e = app.session.editor
      e.brush = brush
      raise "Shape" if !e.begin_shape(g.index(38,41))
    last = g.index(43,45)
    slow = players[0]
    expected = slow.session.editor.end_shape(last)
    slow.rebuild
    raise "Shape mismatch" if players[1].shape(last) != expected
    compare(players,"shape [brush]")
  raise "Storage leak" if mesh.mirror_bytes != 0
  players.each ->(app) app.coast.scene.close
  << "PASS brush deltas, seams, map edges, masks, lamps, harbor, undo, redo, overview and HUD"
ensure
  ccall("w_tu_close")
