# Compare two independent players. The reference rebuilds every cell and
# ray at each cut and never receives a hint. Keep the same admission budget.
use ../game/app
GC.enable

-> editor
  app = Tidelight:App.new("assets","build/approach-"+Random.uuid.to_s,true)
  app.act("map6")
  app.act("edit")
  app.daylight(~0.37)
  app.camera.reset(40,36,~85.0)
  app

-> target(x,z,span = ~12.5)
  c = Tureal:Orbit.new(1440,900)
  c.reset(x,z,span)
  c.tilt(~0.58)
  c

-> draw(app,name,preview = nil)
  pixels = ByteArray.new(1440*900*4)
  app.scenery.animate(~1.75)
  ccall("w_tu_begin",0x082236ff)
  app.coast.draw(~1.75)
  raise "Fallback" if app.coast.film_error != ""
  app.coast.look_ahead(preview) if preview != nil
  raise "Capture [name]" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels

-> prepare(app,lens,n = 14)
  coast = app.coast
  f = coast.scene.irradiance
  coast.settle
  draw(app,"live")
  image = draw(app,"live")
  surface = f.surface_snapshot
  rays = f.path_snapshot
  count = coast.stream_triangles
  n.times ->(i)
    raise "Changed frame [i]" if draw(app,"hint",lens) != image
    raise "Changed surface [i]" if f.surface_snapshot != surface
    raise "Changed paths [i]" if f.path_snapshot != rays
    raise "Changed live draws" if f.calls != 0 || f.updated_paths != 0 || coast.stream_triangles != count
    s = coast.stream
    raise "Memory" if s.reserve.bytes > s.reserve.limit || f.history.size > f.history.limit
    a = coast.approach
    raise "No preview [i]" if a == nil
    if a.ready
      << "Prepared in [a.frames] frames, [a.built] meshes, [a.layers] layers"
      return a
  coast.approach

-> cut(a,b,lens,name,hit)
  [a,b].each ->(app)
    app.camera.reset(lens.x,lens.z,lens.span)
    app.camera.tilt(lens.pitch)
    app.camera.turn(lens.yaw-app.camera.yaw)
  b.coast.scene.invalidate_geometry
  live = draw(a,name)
  expected = draw(b,"reference")
  fa = a.coast.scene.irradiance
  fb = b.coast.scene.irradiance
  << "[name] predicted [fa.predicted] staged [a.coast.prepared] built [a.coast.streamed] voxels [fa.voxels] rays [fa.updated_paths]"
  raise "Reference" if fb.voxels != 221184 || fb.updated_paths != fb.path_count()
  raise "Wrong prediction [name]" if fa.predicted != hit
  raise "Different mesh [name]" if a.coast.stream_triangles != b.coast.stream_triangles || a.coast.stream.resident != b.coast.stream.resident
  raise "Different surfaces [name]" if fa.surface_snapshot != fb.surface_snapshot
  raise "Different rays [name]" if fa.path_snapshot != fb.path_snapshot
  raise "Different image [name]" if live != expected

-> settle(a,b)
  [a,b].each ->(app)
    app.coast.settle
    draw(app,"settled")

raise "Window" if !ccall("w_tu_open","Preparing a cut",1440,900,true)
begin
  a = editor()
  b = editor()
  b.coast.scene.irradiance.reserve_regions(0)
  f = a.coast.scene.irradiance
  settle(a,b)
  west = target(18,30)
  east = target(61,53)
  north = target(65,12)
  prep = prepare(a,west)
  raise "No queued detail" if !prep.ready || prep.built != 2 || prep.layers != 24 || prep.job.calls < 1
  [a,b].each ->(app) app.daylight(~0.42)
  cut(a,b,west,"overlap",true)
  raise "Unnecessary repair" if f.calls != 0 || f.voxels != 0 || f.updated_paths != 0 || a.coast.prepared != 2
  settle(a,b)
  [a,b].each ->(app)
    app.coast.graphics.change(7)
    app.coast.graphics.change(9)
  prep = prepare(a,east)
  raise "No long rays" if !prep.ready || !prep.job.extended
  cut(a,b,east,"long",true)
  raise "Warm work" if f.voxels != 0 || f.updated_paths != 0 || f.passes != 2
  settle(a,b)
  partial = prepare(a,north,5)
  raise "Missing partial" if partial.ready || partial.layers == 0 || partial.layers >= 24
  cut(a,b,north,"interrupted",false)
  settle(a,b)
  [a,b].each ->(app) app.coast.reserve_detail(0)
  other = target(13,59)
  prep = prepare(a,other)
  raise "Zero reserve" if !prep.ready || prep.built != 0
  cut(a,b,other,"repair",true)
  raise "Missing repair" if f.voxels <= 0 || f.voxels >= 221184
  settle(a,b)
  [a,b].each ->(app) app.coast.reserve_detail(32*1024*1024)
  headland = target(50,16)
  interrupted = prepare(a,headland,6)
  raise "Not in progress" if interrupted.ready || interrupted.layers == 0
  [a,b].each ->(app)
    e = app.session.editor
    e.use_tool("terrain")
    e.brush = "^"
    e.start
    e.paint(e.level.grid.index(50,16))
    e.finish
    app.rebuild
  raise "Stale work" if f.history.staging != nil || a.coast.approach != nil
  cut(a,b,headland,"edited",false)
  settle(a,b)
  candidate = target(12,31)
  raise "Missing hint" if !prepare(a,candidate).ready
  [a,b].each ->(app) app.coast.graphics.change(9)
  cut(a,b,candidate,"mode",true)
  raise "Expected new rays" if f.voxels != 0 || f.updated_paths != f.path_count()
  << "PASS active frame, predicted and interrupted cuts, long rays, limited storage, relighting and offscreen edits"
  a.coast.scene.close
  b.coast.scene.close
ensure
  ccall("w_tu_close")
