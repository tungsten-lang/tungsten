use ../game/tour
GC.enable

-> pair(app,label)
  coast = app.coast
  scene = coast.scene
  scene.measure_backdrop = true
  views = []
  samples = []
  [false,true].each ->(late)
    scene.late_backdrop = late
    ccall("w_tu_begin",0x0d3444ff)
    coast.draw(~6.0)
    raise "Fallback" if coast.film_error != ""
    samples.push(scene.backdrop_samples)
    color = ByteArray.new(1440*900*4)
    raise "Readback" if !ccall("w_tu_read_rgba",color)
    planes = coast.film.view_snapshot
    raise "Missing target" if planes.include?(nil)
    views.push(planes+[color])
    raise "Frame" if late && !ccall("w_tu_capture","build/water-[label].png")
    ccall("w_tu_end")
  views[0].each_with_index ->(p,i) raise "Output [label] [i]" if p != views[1][i]
  raise "No occlusion [samples]" if samples[0] != 1440*900 || samples[1] < 0 || samples[1] >= samples[0]
  scene.measure_backdrop = false
  << "Water [label] [samples[1]] of [samples[0]]"
  views[0].last

raise "Device" if !ccall("w_tu_open","Sea state",1440,900,true)
begin
  root = "build/waves-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  Tidelight:Tides.editor(app)
  app.act("waves")
  raise "Panel" if !app.hud.waves || !app.hud.calendar
  app.camera.reset(~6.35,~10.75,~8.35)
  app.camera.turn(-~0.28)
  before = app.session.level.encode
  original = pair(app,"original")
  writes = app.coast.scene.mesh.patch_stats
  results = []
  4.times ->(i)
    app.act("preset[i+1]")
    raise "Wrong preset" if app.session.level.sea.values != Tidelight:SeaState.preset(i+1).values
    result = pair(app,i+1)
    raise "Unchanged [i]" if result == original || results.include?(result)
    results.push(result)
  raise "Terrain upload" if writes != app.coast.scene.mesh.patch_stats
  app.act("preset0")
  raise "Original" if before != app.session.level.encode || pair(app,"reset") != original
  app.act("undo")
  raise "Undo" if pair(app,"undo") != results[3]
  app.act("redo")
  app.act("preset3")
  app.frame("build/waves-editor.png")
  ["swell+0","swell-1","swell-2","swell-3","swell+4"].each ->(action) app.act(action)
  raise "Fields" if app.session.level.sea.values != [0,5,4,5,3]
  custom = pair(app,"custom")
  raise "Custom" if custom == original || results.include?(custom)
  app.act("save")
  app.act("preset1")
  app.act("recover")
  raise "Recovery" if app.session.level.sea.values != Tidelight:SeaState.preset(1).values
  app.act("open")
  # Opening a chart recenters it. Replay the exact same view for comparison.
  app.act("calendar")
  app.camera.reset(~6.35,~10.75,~8.35)
  app.camera.turn(-~0.28)
  raise "Restored" if pair(app,"restored") != custom
  app.act("test")
  raise "Playtest" if app.session.mode == "edit" || app.session.level.sea.values != [0,5,4,5,3]
  app.frame("build/waves-play.png")
  app.coast.scene.close
  << "PASS Wave controls, paired images, undo, redo, reset, save, recovery and playtest"
ensure
  ccall("w_tu_close")
