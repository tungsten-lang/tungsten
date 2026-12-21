# Compare the entire atlas, including hidden geometry and paths.
use ../game/app
GC.enable

-> snapshot(app,file)
  app.scenery.animate(~1.75)
  ccall("w_tu_begin",0x082236ff)
  app.coast.draw(~1.75)
  raise "Graphics fallback" if app.coast.film_error != ""
  raise "Capture" if !ccall("w_tu_capture",file)
  ccall("w_tu_end")
  File.binread(file)

-> compare(app,x,z,scroll)
  app.camera.reset(x,z,~12.5)
  app.coast.settle
  field = app.coast.scene.irradiance
  actual = snapshot(app,"build/scroll-shift.png")
  raise "Expected scroll [x] [z] [field.voxels]" if field.scrolled != scroll
  if scroll
    raise "No path reuse" if field.updated_paths <= 0 || field.updated_paths >= field.path_count()
    raise "Invalid coverage" if field.voxels <= 0 || field.voxels+field.retained_voxels != 221184
  << "View [x] [z] updated [field.voxels] voxels and [field.updated_paths] paths"
  surfaces = field.surface_snapshot
  paths = field.path_snapshot
  raise "No atlas" if surfaces.size != 5308416 || paths.size != field.path_count()*8
  field.specialize = false
  field.grouped = false
  field.cell_culling = false
  field.invalidate
  expected = snapshot(app,"build/scroll-full.png")
  field.cell_culling = true
  field.specialize = true
  field.grouped = true
  raise "Incomplete reference" if field.voxels != 221184 || field.updated_paths != field.path_count()
  rebuilt = field.surface_snapshot
  raise "Surface mismatch [x] [z]" if surfaces != rebuilt
  raise "Path mismatch [x] [z]" if paths != field.path_snapshot
  raise "Image mismatch [x] [z]" if actual != expected
  raise "Unstable view" if snapshot(app,"build/scroll-warm.png") != actual || field.voxels > 0 || field.updated_paths > 0

raise "Window" if !ccall("w_tu_open","Voxel scroll",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/scroll-"+Random.uuid.to_s,true)
  app.act("map6")
  app.act("edit")
  app.frame()
  app.camera.tilt(~0.58)
  coast = app.coast
  field = coast.scene.irradiance
  2.times ->(k)
    if k == 1
      coast.graphics.change(9)
      coast.graphics.change(7)
    field.invalidate
    compare(app,36,12,false)
    [[40,12],[40,16],[36,16],[36,12],[40,16],[44,12],[36,20],[32,16]].each ->(p)
      compare(app,p[0],p[1],true)
    compare(app,60,44,false)
    << "PASS mode [k] four axes, diagonals, multi-step jumps, teleport and cache hits"
  # Edit both sides of a ring seam, move during an edit, then change
  # quality while the old cache is inactive. Never reuse a stale region.
  field.invalidate
  compare(app,24,12,false)
  grid = app.session.level.grid
  [23,24].each ->(x)
    cell = grid.index(x,12)
    grid.tiles[cell] = "g"
    grid.heights[cell] = (grid.heights[cell]+1)%4
    app.rebuild
    compare(app,24,12,false)
  grid.heights[grid.index(25,12)] = 3
  app.rebuild
  compare(app,28,12,false)
  coast.graphics.change(6)
  app.camera.reset(32,12,~12.5)
  snapshot(app,"build/scroll-disabled.png")
  raise "Still active" if field.strength > 0 || field.voxels > 0
  coast.graphics.change(6)
  coast.graphics.change(9)
  # New ray directions require a complete trace even with shared cells.
  app.coast.settle
  snapshot(app,"build/scroll-setting.png")
  raise "Stale paths after setting change" if !field.scrolled || field.updated_paths != field.path_count() || field.extended
  compare(app,36,12,true)
  field.region(40,~1.75,12,~0.25,true)
  field.invalidate_bounds([32,0,10,33,1,11])
  compare(app,40,12,false)
  field.region(44,~1.75,12,~0.25,true)
  compare(app,48,12,false)
  compare(app,-4,12,false)
  compare(app,0,12,true)
  << "PASS ring seam edits, concurrent invalidation, disabled lighting, ray count change, skipped windows and negative coordinates"
  coast.scene.close
ensure
  ccall("w_tu_close")
