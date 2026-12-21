use ../game/app

GC.enable

-> photo(coast,name)
  path = "build/stream-" + name + ".png"
  ccall("w_tu_begin",0x0d3444ff)
  coast.draw(~3.0)
  ok = ccall("w_tu_capture",path)
  ccall("w_tu_end")
  raise "frame" if !ok
  File.binread(path)

-> compare(coast,name)
  s = coast.scene
  s.lod_enabled = true
  coast.settle
  visible = coast.stream.resident.size
  auto = photo(coast,name)
  s.lod_enabled = false
  coast.settle
  full = photo(coast,name+"-full")
  raise "unsettled" if coast.stream.pending.size != 0 || coast.stream.resident.size != 256
  raise "lost detail [name]" if auto != full
  << "PASS [name] matches full detail with [visible] of 256 chunks"
  s.lod_enabled = true

raise "window" if !ccall("w_tu_open","World streaming",1280,800,true)
begin
  root = "build/stream-" + Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  app.act("edit")
  island = Tidelight:Island.new(128,128,20)
  g = island.grid
  g.count.times ->(i)
    x = i%128
    z = i / 128
    if Math.hypot(x-~63.5,z-~63.5) < 57
      g.tiles[i] = i%17 == 2 ? "f" : "g"
      g.heights[i] = (x / 8+z / 6)%3
  g.tiles[g.index(64,64)] = "H"
  g.tiles[g.index(67,64)] = "B"
  g.tiles[g.index(65,64)] = "f"
  [31,63,95].each ->(j) island.props[g.index(j,64)] = Tidelight:Prop.new("mill")
  app.session.editor.replace(island)
  app.refocus
  app.rebuild
  coast = app.coast
  s = coast.scene
  c = app.camera
  coast.settle
  raise "overview" if coast.stream.resident.size != 0 || coast.sectors.size != 256
  initial = photo(coast,"wide")
  base = coast.triangles
  c.reset(~63.5,~63.5,~8.0)
  coast.update_detail(2)
  raise "budget" if coast.streamed != 2 || coast.stream.pending.size == 0
  raise "selection" if coast.pick(g,c.project_x(65,64),c.project_y(65,coast.altitude(g,g.index(65,64)),64)) != g.index(65,64)
  compare(coast,"close")
  c.reset(~90.0,~54.0,~11.0)
  c.turn(~1.22)
  s.sun = [-~0.65,~0.4,-~0.4]
  compare(coast,"rotated")
  c.reset(~63.5,~63.5,~8.0)
  coast.settle
  original = photo(coast,"original")
  i = g.index(63,63)
  old = g.heights[i]
  g.heights[i] = 3
  coast.build(g,nil,true)
  raise "seam" if coast.rebuilt != 3 || photo(coast,"raised") == original
  g.heights[i] = old
  coast.build(g,nil,true)
  raise "revert" if photo(coast,"undo") != original
  c.reset(~122.0,~122.0,~6.0)
  coast.settle
  raise "retired" if coast.stream.resident[119] || coast.stream.resident.size > 55
  c.reset(~63.5,~63.5,~8.0)
  coast.settle
  raise "return" if photo(coast,"return") != original
  app.refocus
  s.sun = [-~0.65,~0.9,~0.32]
  raise "stale overview" if photo(coast,"wide-again") != initial || coast.stream_triangles != 0 || coast.triangles != base
  << "PASS edge edit, 3 adjacent chunks, exact return after eviction and zoom out"
  app.act("export")
  chart = app.session.last_export + "/chart.isle"
  app.act("test")
  raise "playtest" if app.session.mode != "test"
  app.camera.reset(~64.0,~64.0,~9.0)
  app.act("profile")
  34.times -> app.frame()
  app.frame("build/stream-profiler.png")
  raise "profile" if app.profiler.stats.size != 34 || app.profiler.stats.p95 <= 0
  app.act("detail")
  raise "reference" if s.lod_enabled || app.profiler.stats.size != 0
  app.act("detail")
  app.act("profile")
  raise "toggle" if app.profiler != nil || !s.lod_enabled
  app.order(g.index(65,64))
  raise "harvest" if app.session.voyage.wood != 3
  app.frame("build/stream-harvest.png")
  app.act("edit")
  app.session.editor.replace(Tidelight:Island.new(5,4,3))
  app.rebuild
  raise "retired chunks" if coast.stream != nil || coast.sectors.size != 1 || coast.stream_triangles != 0
  app.drop(chart)
  raise "large chart restored" if app.session.level.encode != island.encode
  << "Large export [chart]"
  << "PASS profile, playtest, treasury, shrink and large chart round trip"
  s.close
ensure
  ccall("w_tu_close")
