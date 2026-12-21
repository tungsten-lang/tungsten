use district
GC.enable

-> snapshot(app)
  app.frame()
  raise "Render fallback" if app.coast.film_error != ""
  rgba = ByteArray.new(1440*900*4)
  raise "Display" if !ccall("w_tu_read_rgba",rgba)
  planes = app.coast.film.view_snapshot
  raise "Missing render" if planes.include?(nil)
  planes.push(rgba)
  planes

-> compare(players,label)
  left = players[0]
  right = players[1]
  a = snapshot(left)
  b = snapshot(right)
  a.each_with_index ->(plane,j)
    raise "Different [label] plane [j]" if plane != b[j]
  raise "Wrong density" if right.scenery.visible != 2880
  right.scenery.groups.keys.each ->(key)
    first = left.scenery.groups[key]
    second = right.scenery.groups[key]
    raise "Pick indices" if first.cells != second.cells
    raise "Detail" if first.node.detail != nil && first.node.detail.active != second.node.detail.active
  grid = right.session.level.grid
  16.times ->(j)
    i = grid.index(32+j,44)
    x = right.hud.sx(i)
    y = right.hud.sy(i,~0.4)
    raise "Pick [i]" if left.coast.pick(grid,x,y,left.scenery) != right.coast.pick(grid,x,y,right.scenery)

raise "Window" if !ccall("w_tu_open","District check",1440,900,true)
begin
  players = [district(true),district(true)]
  players[0].local_scenery = false
  compare(players,"initial")
  grid = players[1].session.level.grid
  ["+","-",".","g","+"].each ->(brush)
    players.each ->(app)
      e = app.session.editor
      e.brush = brush
      e.start
    prev = -1
    [32,35,39,40,46,47].each ->(x)
      i = grid.index(x,44)
      players.each ->(app) app.stroke(prev,i)
      prev = i
      raise "Missing patch" if !players[1].scenery.patched || players[1].scenery.updated > 3
      compare(players,"[brush] [x]")
    players.each ->(app) app.session.editor.finish
  ["undo","redo"].each ->(action)
    players.each ->(app) app.act(action)
    raise "Stale map" if players[1].scenery.patched
    compare(players,action)
  players.each ->(app)
    app.act("select")
    app.place(grid.index(38,44))
  ["turn+","lift+","size-","east","north","turn-","west","south","size+","lift-"].each ->(action)
    players.each ->(app) app.act(action)
    raise "Rebuilt [action]" if !players[1].scenery.patched || players[1].scenery.updated != 1 || players[0].scenery.updated != 2880
    compare(players,action)
  players.each ->(app)
    app.act("place")
    app.act("turn+")
  raise "Brush" if players[1].scenery.updated != 0
  compare(players,"brush rotation")
  node = players[1].scenery.groups["mill"].node
  [-1,576].each ->(k)
    rejected = false
    begin
      node.replace_instance(k,0,0,0)
    rescue error
      rejected = true
    raise "Out of bounds" if !rejected
  players.each ->(app) app.coast.scene.close
  << "PASS 44 paired frames, 704 picks, five model types, transforms, undo, redo and invalid indices"
ensure
  ccall("w_tu_close")
