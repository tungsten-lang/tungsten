# A cut every frame. The normal two-build budget stays in effect. Collect
# separate synchronized samples so the extra waits stay out of frame times.
use ../game/app
GC.enable

-> passes(app,label)
  coast = app.coast
  field = coast.scene.irradiance
  route = [[18,30],[61,53],[21,39],[65,30]]
  112.times ->(j)
    k = j%4
    p = route[k]
    app.camera.reset(p[0],p[1],~12.5)
    app.camera.tilt(~0.58)
    ticks = j >= 16 && j < 28 ? [] : nil
    field.timings = ticks
    cpu = ccall("w_tu_thread_time")
    start = ccall("w_tu_time")
    app.frame()
    wall = (ccall("w_tu_time")-start)*1000
    work = (ccall("w_tu_thread_time")-cpu)*1000
    raise "Fallback" if coast.film_error != "" || !field.using_paths || field.scrolled
    if ticks != nil
      timings = []
      4.times ->(i) timings.push(((ticks[i+1]-ticks[i])*1000000).round / ~1000.0)
      << "[label] stages [k] [timings]"
    << "[label] binds [k] [field.material_binds] [field.calls] [field.specialized]" if j >= 28 && j < 32
    if j >= 32
      << "[label] frame [k] [wall] [work] [field.ms] [field.voxels] [field.calls] [field.triangles] [field.updated_paths] [coast.streamed] [coast.stream_triangles] [coast.stream.pending.size] [field.restored]"

raise "Window" if !ccall("w_tu_open","Camera cuts",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/cut-"+Random.uuid.to_s,true)
  app.coast.scene.irradiance.reserve_regions(0) if argv().include?("--off")
  app.coast.scene.irradiance.grouped = false if argv().include?("--separate")
  app.coast.scene.irradiance.specialize = false if argv().include?("--general")
  app.act("map6")
  app.act("edit")
  app.frame()
  # Settle each island once before collecting any samples.
  [[18,30],[61,53],[21,39],[65,30]].each ->(p)
    app.camera.reset(p[0],p[1],~12.5)
    app.camera.tilt(~0.58)
    app.coast.settle
    app.frame()
  passes(app,"Day")
  app.coast.graphics.change(9)
  app.coast.graphics.change(7)
  passes(app,"Sky")
  app.coast.scene.close
ensure
  ccall("w_tu_close")
