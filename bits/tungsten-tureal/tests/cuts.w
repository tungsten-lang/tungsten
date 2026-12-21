# Two independent GPU scenes, including all off-camera texels. Every
# reference frame is a fresh surface capture and a complete ray trace.
use ../game/app
GC.enable

-> open_map
  app = Tidelight:App.new("assets","build/cuts-"+Random.uuid.to_s,true)
  app.act("map6")
  app.act("edit")
  app.daylight(~0.4)
  app

-> render(app,name)
  path = "build/cuts-"+name+".png"
  app.scenery.animate(~1.75)
  ccall("w_tu_begin",0x082236ff)
  app.coast.draw(~1.75)
  raise "Lighting fallback" if app.coast.film_error != ""
  raise "Capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  File.binread(path)

-> check(a,b,x,z,hit,retrace,name,span = ~12.5)
  [a,b].each ->(app)
    app.camera.reset(x,z,span)
    app.camera.tilt(~0.58)
    if retrace == nil
      app.coast.update_detail(3)
    else
      app.coast.settle
  fa = a.coast.scene.irradiance
  fb = b.coast.scene.irradiance
  b.coast.scene.invalidate_geometry
  real = render(a,"live")
  expected = render(b,"reference")
  << "[name] hit [fa.restored] voxels [fa.voxels] rays [fa.updated_paths] passes [fa.passes]"
  raise "Reference" if fb.voxels != 221184 || fb.updated_paths != fb.path_count() || fb.restored
  raise "Surface mismatch [name]" if fa.surface_snapshot != fb.surface_snapshot
  raise "Ray mismatch [name]" if fa.path_snapshot != fb.path_snapshot
  raise "Image mismatch [name]" if real != expected
  raise "Restoration [name]" if fa.restored != hit
  if hit
    raise "Scope [name]" if fa.scrolled || fa.retained_voxels+fa.voxels != 221184
    if retrace == nil
      raise "Missing repair" if fa.voxels <= 0 || fa.updated_paths <= 0 || fa.updated_paths >= fa.path_count()
    else
      raise "Paths [name]" if fa.voxels != 0 || fa.updated_paths != (retrace ? fa.path_count() : 0)
  raise "Storage limit" if fa.history.size > fa.history.limit || fb.history.size > 0
  real

raise "Window" if !ccall("w_tu_open","Region history",1440,900,true)
begin
  a = open_map()
  b = open_map()
  f = a.coast.scene.irradiance
  b.coast.scene.irradiance.reserve_regions(0)
  b.coast.scene.irradiance.specialize = false
  b.coast.scene.irradiance.grouped = false
  points = [[18,30],[61,53],[21,39],[65,30]]
  images = []
  points.each ->(p) images.push(check(a,b,p[0],p[1],false,true,"new"))
  raise "Storage" if f.history.size != 3
  points.each_with_index ->(p,i)
    raise "Return color" if check(a,b,p[0],p[1],true,false,"return") != images[i]
  [a,b].each ->(app)
    app.daylight(~0.48)
    app.coast.graphics.change(7)
  raise "Frozen radiance" if check(a,b,18,30,true,false,"relight") == images[0] || f.passes != 2
  [a,b].each ->(app) app.coast.graphics.change(9)
  check(a,b,61,53,true,true,"long")
  check(a,b,18,30,true,true,"long")
  check(a,b,61,53,true,false,"long return")
  check(a,b,57,53,false,false,"slide after return")
  raise "Not scrolling" if !f.scrolled || f.updated_paths >= f.path_count()
  f.invalidate
  check(a,b,21,39,false,true,"wide",~19.0)
  # Remove the mesh reserve and return while detail is still streaming.
  [a,b].each ->(app) app.coast.reserve_detail(0)
  check(a,b,65,30,false,true,"away")
  check(a,b,21,39,true,nil,"repair",~4.0)
  [a,b].each ->(app) app.coast.reserve_detail(32*1024*1024)
  f.reserve_regions(1)
  check(a,b,18,30,false,true,"limited")
  check(a,b,61,53,false,true,"limited")
  check(a,b,18,30,true,false,"limited return")
  check(a,b,65,30,false,true,"replace")
  check(a,b,61,53,false,true,"evicted")
  f.reserve_regions(0)
  check(a,b,65,30,false,true,"released")
  raise "Inactive slots" if f.history.size > 0
  << "PASS four regions, fresh illumination, path mode change, scroll after restore, eviction and release"
  a.coast.scene.close
  b.coast.scene.close
ensure
  ccall("w_tu_close")
