# Release build. Exercise the actual editor frame loop and its two-chunk
# budget. Do not call settle or take pictures during the measured route.
use ../game/app
GC.enable

-> visit(app,x,z,span)
  app.camera.reset(x,z,span)
  app.camera.tilt(~0.58)

# Keep the GPU waits out of the ordinary route. Fenced trials measure
# time up to lighting, the grid, rays, transport, reflection, camera,
# temporal processing and finally grading, UI and frame completion.
-> arrival(app,k,fenced)
  coast = app.coast
  field = coast.scene.irradiance
  film = coast.film
  field.timings = [] if fenced
  field.cpu_timings = [] if fenced
  film.timings = [] if fenced
  cpu = ccall("w_tu_thread_time")
  start = ccall("w_tu_time")
  app.frame()
  finish = ccall("w_tu_time")
  work = (ccall("w_tu_thread_time")-cpu)*1000
  raise "Fallback" if coast.film_error != "" || !field.using_paths
  raise "Expected new region" if field.restored || field.voxels == 0 || coast.streamed != 2
  stages = []
  if fenced
    g = field.timings
    f = film.timings
    raise "Missing stage" if g.size != 5 || f.size != 5
    marks = [start,g[0],g[2],g[3],g[4],f[1],f[2],f[4],finish]
    8.times ->(i) stages.push(((marks[i+1]-marks[i])*1000000).round / ~1000.0)
    active = field.cpu_timings
    raise "Missing CPU sample" if active.size != 8
    3.times ->(i) stages.push(((active[2*i+2]-active[2*i+1])*1000000).round / ~1000.0)
    field.cpu_timings = nil
    field.timings = nil
    film.timings = nil
  wall = (finish-start)*1000
  raise "Wrong surface shader" if (field.specialized > 0) != field.specialize
  << "Visit [k] [field.grouped] [fenced] [wall] [work] [coast.stream_ms] [field.ms] [field.voxels] [field.calls] [field.triangles] [field.updated_paths] [coast.stream_triangles] [field.material_binds] [field.specialized] [stages]"

-> tick(app,route,k,j)
  coast = app.coast
  field = coast.scene.irradiance
  cpu = ccall("w_tu_thread_time")
  start = ccall("w_tu_time")
  app.frame()
  elapsed = (ccall("w_tu_time")-start)*1000
  work = (ccall("w_tu_thread_time")-cpu)*1000
  raise "Rendering fallback" if coast.film_error != "" || !field.using_paths
  raise "Detail budget" if coast.streamed > 2
  raise "Reserve overflow" if coast.stream.reserve.bytes > coast.stream.reserve.limit
  << "[route] [k] [j] [elapsed] [work] [coast.stream_ms] [field.ms] [field.voxels] [coast.streamed] [coast.stream.resident.size] [coast.stream.pending.size] [coast.stream_triangles] [coast.stream.restored.size] [coast.stream.reserve.bytes]"

raise "Window" if !ccall("w_tu_open","Streaming profile",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/jumps-"+Random.uuid.to_s,true)
  app.coast.reserve_detail(0) if argv().include?("--cold")
  app.coast.scene.irradiance.reserve_regions(0) if argv().include?("--cold") || argv().include?("--terrain")
  app.coast.scene.irradiance.grouped = false if argv().include?("--separate")
  app.coast.scene.irradiance.specialize = false if argv().include?("--general")
  app.act("map6")
  app.act("edit")
  visit(app,40,36,~80.0)
  8.times -> app.frame()
  raise "Expected overview" if app.coast.stream.resident.size != 0
  route = [[18,30],[61,53],[21,39],[65,30]]
  if argv().include?("--arrivals")
    fenced = argv().include?("--fences")
    route.each_with_index ->(p,i)
      visit(app,p[0],p[1],~12.5)
      arrival(app,i,fenced)
      19.times -> app.frame()
  else
    << "route leg step wall_ms thread_ms detail_ms indirect_ms voxels loads resident pending triangles hits reserve_bytes"
    3.times ->(k)
      route.each_with_index ->(p,i)
        visit(app,p[0],p[1],~12.5)
        20.times ->(j) tick(app,"Jump",k*4+i,j)
    2.times ->(k)
      72.times ->(j)
        t = (k == 0 ? j : 71-j) / ~71.0
        visit(app,65-47*t,30+~10.0*Math.sin(t*~3.14159265),~12.5)
        tick(app,"Pan",k,j)
    24.times ->(j) tick(app,"Hold",0,j)
    raise "Unfinished" if app.coast.stream.pending.size > 0
  app.coast.scene.close
ensure
  ccall("w_tu_close")
