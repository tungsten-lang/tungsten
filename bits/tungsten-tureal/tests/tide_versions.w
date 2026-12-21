# Compare the editor with an identical session that rebuilds at every tide.
use ../game/tour
GC.enable

-> pixels(app,name)
  app.frame(name == "" ? "" : "build/tide-[name].png")
  frame = ByteArray.new(1440*900*4)
  raise "Readback" if !ccall("w_tu_read_rgba",frame)
  raise "Graphics fallback" if app.coast.film_error != ""
  app.coast.film.view_snapshot + [frame]

-> compare(a,b,name)
  left = pixels(a,name)
  right = pixels(b,"")
  left.each_with_index ->(plane,i)
    raise "Plane [i] at [name]" if plane == nil || plane != right[i]
  x = a.coast
  y = b.coast
  raise "Geometry [name]" if x.triangles != y.triangles || x.stream_triangles != y.stream_triangles || x.scene.casters != y.scene.casters || x.scene.submitted != y.scene.submitted
  raise "Tide [name]" if x.high != a.session.level.high_on?(a.hud.tide_day) || x.high != y.high
  raise "Budget" if x.tides.reserve.bytes > x.tides.reserve.limit || y.tides.reserve.bytes > 0
  x.sectors.each_with_index ->(sector,j)
    raise "Bounds" if sector.ground.visible && sector.ground.bounds != y.sectors[j].ground.bounds

# Exercise the underlying mesh API independently of any chart layout.
-> branch_check
  scene = Tureal:Scene.new(1440,900,"assets/shaders")
  m = scene.mesh
  m.reserve_mirrors(4096)
  m.block(0,0,0,1,1,1,0xffeeeeff)
  m.segment_bounds(false,0)
  raise "Base upload" if m.upload(4,false,4096,true) != 12
  index = m.sun_index_bytes(4)
  m.retain_segment(4,0)
  m.block(3,1,3,1,1,1,0xffffeeff)
  m.segment_bounds(false,1)
  raise "Branch" if m.branch(4,28,4096) != 24
  before = m.patch_stats
  m.exchange(4,28)
  raise "Lost index" if m.sun_index_bytes(28) != index || m.sun_index_bytes(4) != 0
  raise "Unnecessary write" if before != m.patch_stats || m.mirror_bytes != 36*108
  m.retain_segment(4,1)
  rejected = false
  begin
    m.branch(4,28)
  rescue error
    rejected = true
  raise "Overwrote a live branch" if !rejected
  raise "Draft lost after failure" if m.branch(4,29) != 12
  m.block(1,0,1,1,1,1,0xffffffff)
  m.segment_bounds(false,2)
  raise "All-new branch" if m.branch(28,30) != 12
  m.exchange(30,4)
  [28,29,30,4].each ->(slot) m.upload(slot)
  raise "Leaked mirrors" if m.mirror_bytes != 0
  rejected = false
  begin
    m.exchange(4,30)
  rescue error
    rejected = true
  raise "Exchanged empty slots" if !rejected
  scene.close
  << "PASS static mesh version swaps, retained ranges, rejected overwrite and mirror accounting"

raise "Window" if !ccall("w_tu_open","Tide table",1440,900,true)
begin
  branch_check()
  root = "build/tide-history-"+Random.uuid.to_s
  a = Tidelight:App.new("assets",root+"-a",true)
  b = Tidelight:App.new("assets",root+"-b",true)
  b.coast.tides.resize(0)
  pair = [a,b]
  pair.each ->(app)
    app.act("map9")
    app.act("atlas")
    app.frame(app == a ? "build/tide-atlas.png" : "")
    app.act("atlas")
    Tidelight:Tides.editor(app)
  compare(a,b,"calendar")
  restored = 0
  actions = ["dawn2","dawn3","dawn4","dawn6","prev_tide","next_tide","long_tide","short_tide","phase2","undo","redo","undo","invert_tides","alternating","undo","undo","dawn1","dawn2","dawn4"]
  actions.each_with_index ->(action,j)
    pair.each ->(app)
      app.coast.scene.mesh.reserve_mirrors(0) if j == 4
      app.act(action)
    label = j == 0 ? "low" : (j == 2 ? "high" : "")
    compare(a,b,label)
    restored += a.coast.tides.hits
    raise "Missed reuse" if j == 2 && a.coast.tides.hits == 0
    raise "Unchanged tide" if j == 1 && a.coast.rebuilt != 0
  raise "History" if a.session.level.tides != "HLLH" || restored < 2
  pair.each ->(app)
    e = app.session.editor
    e.start
    e.brush = "g"
    e.paint(237)
    e.finish
    app.rebuild
  compare(a,b,"")
  ["dawn2","undo","dawn1","grow","dawn2","undo","dawn1"].each ->(action)
    pair.each ->(app) app.act(action)
    compare(a,b,"")
  a.coast.tides.resize(0)
  raise "Eviction" if a.coast.tides.reserve.bytes != 0
  pair.each ->(app) app.act("dawn2")
  compare(a,b,"")
  pair.each ->(app)
    app.act("test")
    raise "Test mode" if app.hud.calendar || !app.session.voyage.high? || app.session.mode == "edit"
    app.frame(app == a ? "build/tide-play.png" : "")
    app.coast.scene.close
  << "PASS [restored] tide restorations, calendar edits, undo, eviction, resize, pixels, lighting and playtest"
ensure
  ccall("w_tu_close")
