use ../game/app
use ../game/flotilla
GC.enable
exit(0) if Tureal:ReductionJob.worker(argv())

raise "Window" if !ccall("w_tu_open","Shipwright",1440,900,true)
begin
  root = "build/shipwright-"+Random.uuid.to_s
  game = Tidelight:App.new("assets",root,true)
  key = Tidelight:Flotilla.editor(game,"assets")
  s = game.session
  e = s.editor
  panel = game.hud.detail_panel
  fleet = game.scenery
  proxy = e.level.details[key][0][1]
  5.times -> game.act("lod_down")
  game.act("lod_apply")
  original = e.snapshot
  game.act("lod_row1")
  game.act("lod_generate")
  raise "Worker" if panel.job == nil || panel.candidate != nil
  game.act("lod_apply")
  21.times -> game.act("lod_up")
  4.times -> game.act("lod_more")
  count = 0
  while panel.job != nil && count < 1000
    game.frame()
    count += 1
  << "Worker returned after [count] editor frames. [panel.report]"
  middle = panel.candidate
  raise "Worker result" if panel.job != nil || middle == nil || panel.report != "10084 to 2522 triangles"
  raise "Changed draft" if e.snapshot != original || panel.pixels != 208
  game.frame("build/shipwright-draft.png")
  game.act("lod_apply")
  raise "Apply" if e.level.details[key] != [[208,middle],[72,proxy]] || fleet.assets[middle] == nil
  raise "Loaded mesh counts" if fleet.assets[key].triangles != 10084 || fleet.assets[middle].triangles != 2522 || fleet.assets[proxy].triangles != 516
  applied = e.snapshot
  game.act("undo")
  raise "Undo" if e.snapshot != original || fleet.assets[middle] != nil
  game.act("redo")
  raise "Redo" if e.snapshot != applied || fleet.assets[middle] == nil
  game.frame()
  game.act("lod_row1")
  game.act("lod_target")
  game.act("lod_generate")
  raise "Second job" if panel.job == nil || panel.job.percent != 50
  game.act("lod_panel")
  game.act("lod_panel")
  panel.poll(true)
  raise "Stale result" if panel.candidate != middle || panel.report != "" || e.snapshot != applied
  raise "Leaked receipt" if File.children(s.library.root).any? ->(name) name.starts_with?("detail-")
  [[~2.4,[21,0,0]],[~8.3,[0,21,0]],[~24.0,[0,0,21]]].each ->(row)
    game.camera.reset(11,13,row[0])
    game.frame()
    counts = fleet.detail_counts(key)
    << "Span [row[0]] [counts]"
    raise "Distance selection" if counts != row[1]
  game.act("detail")
  game.frame()
  raise "Override" if fleet.detail_counts(key) != [21,0,0]
  route = File.read("tests/windward.route").strip.split(" ")
  game.act("test")
  route.each ->(action)
    raise "Solution order" if !s.order(action.to_i)
  game.act("edit")
  bundle = s.export_chart
  raise "No portable solution" if !File.file?(bundle+"/solution.sav")
  << "Chart [bundle]"
  game.coast.scene.close
  game = Tidelight:App.new("assets",root+"-guest",true)
  game.play_chart(bundle+"/chart.isle")
  raise "Wrong dependencies" if game.session.library.keys != [key,middle,proxy].sort
  raise "Chart changed" if game.session.level.encode != applied || game.scenery.missing > 0
  game.frame()
  game.act("edit")
  game.drop(bundle+"/chart.isle")
  game.act("check")
  game.act("solution")
  raise "Replay" if game.session.mode != "replay"
  game.act("finish")
  raise "Solution" if game.session.voyage.status != "won" || game.session.voyage.chart != applied
  game.act("stop_replay")
  raise "Recreated chart" if Tidelight:Flotilla.editor(game,"assets",true) != key || game.session.editor.snapshot != applied
  game.frame("build/shipwright.png")
  raise "Render fallback" if game.coast.film_error != ""
  game.coast.scene.close
  << "PASS generation, draft, history, stale worker, three model levels, override, portable solution and recreated chart"
ensure
  ccall("w_tu_close")
