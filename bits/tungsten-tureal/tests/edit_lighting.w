use ../game/tour
GC.enable

-> view(app,name)
  path = "build/study-"+name+".png"
  app.scenery.animate(~1.75)
  ccall("w_tu_begin",0x082236ff)
  app.coast.draw(~1.75)
  raise "Graphics fallback" if app.coast.film_error != ""
  raise "Capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  File.binread(path)

raise "window" if !ccall("w_tu_open","Lighting while editing",1440,900,true)
begin
  root = "build/study-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  study = Tidelight:LightingStudy.new(app)
  scene = app.coast.scene
  camera = app.camera
  camera.reset(10,9,~5.25)
  camera.tilt(~0.48)
  camera.focus(~10.2,~0.51,9)
  app.daylight(~1.0)
  field = scene.irradiance
  atlas = scene.local_shadows
  previous = nil
  original = nil
  [0,90,165,240,315,390,465].each ->(frame)
    study.cue(frame)
    current = view(app,"[frame]")
    study.sample
    << "Frame [frame], [atlas.faces] faces, [atlas.triangles] shadow triangles, [atlas.calls] draws, [field.voxels] voxels on [field.slices] layers, [field.updated_paths] of [field.path_count] paths"
    paths = field.path_snapshot
    raise "Missing path cache" if paths.size != field.path_bytes
    raise "No visible edit at [frame]" if current == previous
    if frame == 0
      original = current
      raise "Cold lighting" if atlas.faces != 264 || field.voxels != 221184
      raise "Incomplete cold paths" if field.updated_paths != field.path_count
    else
      raise "Shadow coverage" if atlas.faces <= 0 || atlas.faces >= 264
      raise "Volume coverage" if field.voxels <= 0 || field.voxels >= 221184
      raise "Path coverage" if field.updated_paths <= 0 || field.updated_paths >= field.path_count
    raise "Stale frame [frame]" if view(app,"warm") != current || atlas.faces != 0 || field.voxels != 0
    raise "Repeated path update" if field.updated_paths != 0
    field.specialize = false
    field.grouped = false
    atlas.batched = false
    atlas.segment_culling = false
    scene.invalidate_geometry
    raise "Differs from full rebuild at [frame]" if view(app,"full-[frame]") != current
    raise "Stale path cache at [frame]" if field.path_snapshot != paths || field.updated_paths != field.path_count
    field.specialize = true
    field.grouped = true
    atlas.batched = true
    atlas.segment_culling = true
    previous = current
  raise "Undo did not restore original image" if original != previous
  # Move the mill by editing only its foundation. The transformed model
  # extends well above the terrain's own dirty layer.
  i = app.session.level.grid.index(10,9)
  e = app.session.editor
  e.choose("mill")
  e.target(i)
  app.rebuild
  view(app,"foundation")
  study.paint("+")
  app.rebuild
  raised = view(app,"raised")
  scene.invalidate_geometry
  raise "Stale placement height" if view(app,"raised-full") != raised
  e.use_tool("erase")
  e.target(i)
  app.rebuild
  gone = view(app,"erased")
  scene.invalidate_geometry
  raise "Stale placement" if view(app,"erased-full") != gone
  raise "Study wrote a chart" if File.directory?(root)
  << "PASS cold, local, warm and forced renders, model transforms, removal and six undos"
  scene.close
ensure
  ccall("w_tu_close")
