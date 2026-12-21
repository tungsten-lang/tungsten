# Compare return visits with an independently rebuilt, uncached editor.
# Include both seam neighbors and invisible surfaces and path data.
use ../game/app
GC.enable

-> open_chart(cache)
  app = Tidelight:App.new("assets","build/residency-"+Random.uuid.to_s,true)
  if !cache
    app.coast.reserve_detail(0)
    app.coast.scene.irradiance.reserve_regions(0)
  app.act("map6")
  app.act("edit")
  app.daylight(~0.4)
  app

-> view(app,east)
  app.camera.reset(east ? 70 : 23,east ? 19 : 39,~8.0)

-> render(app,name)
  app.scenery.animate(~2.5)
  path = "build/residency-[name].png"
  ccall("w_tu_begin",0x082236ff)
  app.coast.draw(~2.5)
  raise "Rendering fallback" if app.coast.film_error != ""
  raise "Capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  File.binread(path)

-> check(a,b,name)
  stream = a.coast.stream
  reserve = stream.reserve
  active = 0
  dormant = 0
  stream.parts.each ->(part)
    id = part.id
    n = a.coast.sectors[id].extra
    if stream.resident[id]
      raise "Both active and dormant" if reserve.includes?(id)
      active += n
    elsif reserve.includes?(id)
      sector = a.coast.sectors[id]
      extra = sector.detail_bytes-n*108
      raise "Invalid index storage" if extra < 0 || extra > n*6 || extra%6 != 0
      dormant += sector.detail_bytes
    else
      raise "Retired slot still populated" if n != 0
  raise "Incorrect active total" if a.coast.stream_triangles != active
  raise "Incorrect reserve" if dormant != reserve.bytes || reserve.bytes > reserve.limit
  raise "Reference uses storage" if b.coast.stream.reserve.size != 0
  raise "Wrong residency [name]" if stream.resident.keys.sort != b.coast.stream.resident.keys.sort
  raise "Wrong geometry [name]" if active != b.coast.stream_triangles
  b.coast.scene.invalidate_geometry
  image = render(a,name)
  raise "Different result [name]" if render(b,"reference") != image
  fa = a.coast.scene.irradiance
  fb = b.coast.scene.irradiance
  raise "Missed return" if name == "west-return" && !fa.restored
  raise "Restored edited content" if ["removed","undo"].include?(name) && fa.restored
  raise "Stale surfaces [name]" if fa.surface_snapshot != fb.surface_snapshot
  raise "Stale paths [name]" if fa.path_snapshot != fb.path_snapshot
  << "PASS [name] [active] active triangles, [dormant] dormant bytes, matching color, surfaces and rays"
  image

-> visit(a,b,east)
  [a,b].each ->(app)
    view(app,east)
    app.coast.settle

raise "Window" if !ccall("w_tu_open","Detail residency",1440,900,true)
begin
  a = open_chart(true)
  b = open_chart(false)
  stream = a.coast.stream
  reserve = stream.reserve
  visit(a,b,false)
  original = check(a,b,"west")
  visit(a,b,true)
  check(a,b,"east")
  visit(a,b,false)
  raise "Expected complete restoration" if a.coast.streamed != 0 || stream.restored.size == 0
  raise "Appearance changed" if check(a,b,"west-return") != original
  visit(a,b,true)
  dependents = [42,43,52]
  dependents.each ->(id) raise "Expected dormant [id]" if !reserve.includes?(id)
  [a,b].each ->(app)
    e = app.session.editor
    e.use_tool("terrain")
    e.brush = "."
    e.start
    e.paint(e.level.grid.index(23,39))
    e.finish
    app.rebuild
  dependents.each ->(id) raise "Stale [id]" if reserve.includes?(id)
  visit(a,b,false)
  raise "Rebuilt unaffected terrain" if a.coast.streamed != 3 || stream.restored.size == 0
  raise "Invisible edit" if check(a,b,"removed") == original
  visit(a,b,true)
  [a,b].each ->(app)
    app.session.editor.undo
    app.rebuild
  visit(a,b,false)
  raise "Undo changed terrain" if check(a,b,"undo") != original
  a.coast.reserve_detail(1024*1024)
  visit(a,b,true)
  check(a,b,"pressure")
  a.coast.reserve_detail(0)
  raise "Release failed" if reserve.size > 0
  visit(a,b,false)
  raise "Disabled cache" if stream.restored.size > 0 || check(a,b,"cold") != original
  a.coast.reserve_detail(32*1024*1024)
  a.act("profile")
  view(a,true)
  4.times -> a.frame()
  a.frame("build/residency-profile.png")
  a.session.editor.replace(Tidelight:Island.new(5,4,3))
  a.rebuild
  raise "Resize leaked detail" if a.coast.stream != nil || a.coast.stream_triangles != 0 || a.coast.sectors.size != 1
  << "PASS two-budget eviction, F3 chart, resize and release"
  a.coast.scene.close
  b.coast.scene.close
ensure
  ccall("w_tu_close")
