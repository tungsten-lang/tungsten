use ../game/app
use ../game/flotilla
GC.enable

raise "Window" if !ccall("w_tu_open","Flotilla",1440,900,true)
begin
  root = "build/flotilla-"+Random.uuid.to_s
  game = Tidelight:App.new("assets",root,true)
  key = Tidelight:Flotilla.editor(game,"assets")
  s = game.session
  e = s.editor
  fleet = game.scenery
  panel = game.hud.detail_panel
  g = e.level.grid
  original = e.snapshot
  proxy = e.level.details[key][0][1]
  raise "Panel" if !panel.active || panel.pixels != 112 || panel.candidate != proxy
  game.frame("build/flotilla-panel.png")
  raise "Mixed sizes" if fleet.groups[key].node.detail.active != [0,1]
  game.camera.reset(11,13,~19.0)
  game.frame()
  group = fleet.groups[key]
  raise "Zoom out" if group.node.detail.active != [1] || fleet.detail_counts(key) != [0,21]
  game.act("detail")
  game.frame()
  raise "Full override" if group.node.detail.active != [0] || fleet.detail_counts(key) != [21,0]
  game.act("detail")
  game.act("select")
  n = g.index(11,16)
  game.frame()
  camera = game.camera
  raise "Distant pick" if game.pick(camera.project_x(11,16),camera.project_y(11,~0.22,16)) != n
  game.act("place")
  game.act("lod_remove")
  raise "Slot leaked" if fleet.assets[proxy] != nil || fleet.groups[key].node.detail != nil || e.level.details.size > 0
  game.drop("assets/models/cutter.obj")
  raise "Changed brush" if e.object.key != key || panel.candidate != proxy || game.inspector != nil
  game.act("lod_up")
  game.act("lod_more")
  game.act("lod_less")
  raise "Uncommitted edit" if e.level.details.size != 0 || panel.pixels != 56
  game.act("lod_apply")
  raise "Apply" if e.level.details[key] != [[56,proxy]] || fleet.groups[key].node.detail == nil
  first = e.snapshot
  game.act("lod_row1")
  game.drop("tests/rig.gltf")
  game.act("lod_apply")
  raise "Skin accepted" if e.snapshot != first
  game.drop("tests/factors.gltf")
  extra = panel.candidate
  game.act("lod_apply")
  raise "Second level" if e.level.details[key] != [[56,proxy],[28,extra]]
  second = e.snapshot
  game.act("undo")
  raise "Undo" if e.snapshot != first || fleet.assets[extra] != nil
  game.act("redo")
  raise "Redo" if e.snapshot != second || fleet.assets[extra] == nil
  game.act("lod_row1")
  game.act("lod_remove")
  raise "Remove" if e.snapshot != first || fleet.assets[extra] != nil
  game.act("surface")
  raise "Overlapping controls" if panel.active || !game.hud.surface_open
  game.act("lod_panel")
  raise "Alternate panel" if !panel.active || game.hud.surface_open
  7.times -> game.act("lod_up")
  game.act("lod_apply")
  raise "Threshold" if e.snapshot != original
  game.act("save")
  game.act("lod_remove")
  game.act("open")
  raise "Slot reload" if e.snapshot != original || panel.active
  game.act("Grid")
  e.begin_layout(0)
  fleet.preview_layout(game.coast,e.object,e.layout_at(2))
  game.frame()
  raise "Layout" if fleet.ghost.node.detail.active != [1] || fleet.ghost.cells.size != 3
  game.commit_layout(-1)
  game.act("place")
  fleet.preview(game.coast,e.object,0)
  game.frame()
  raise "Cursor" if game.coast.scene.nodes.last.detail.active != [1]
  fleet.preview(game.coast,e.object,-1)
  # Produce a solution with the same rules and chart fingerprint as a
  # player victory. Validate it again after transferring the library.
  route = File.read("tests/windward.route").strip.split(" ")
  game.act("test")
  route.each ->(action)
    raise "Solution order" if !s.order(action.to_i)
  game.act("edit")
  bundle = s.export_chart
  raise "No portable solution" if !File.file?(bundle+"/solution.sav")
  << "Chart [bundle]"
  path = bundle+"/chart.isle"
  game.coast.scene.close
  game = Tidelight:App.new("assets",root+"-guest",true)
  game.play_chart(path)
  raise "Portable library" if game.session.library.keys != [key,proxy].sort
  raise "Missing levels" if game.session.level.encode != original || game.scenery.missing > 0
  route.each_with_index ->(action,t)
    game.order(action.to_i)
    game.animate(~2.0)
    game.frame()
    if t == 4
      game.act("save")
      game.act("restart")
      game.act("open")
      raise "Save restore" if !game.session.custom || game.session.voyage.chart != original || game.session.voyage.log.size != 5
    v = game.session.voyage
    seen = v.level.props.keys.select ->(i) v.seen[i] && v.level.props[i].key == key
    raise "Discovered cells" if seen != game.scenery.groups[key].cells
    raise "Render fallback" if game.coast.film_error != ""
  raise "Victory" if game.session.voyage.status != "won"
  game.act("edit")
  game.drop(path)
  game.act("check")
  game.act("solution")
  raise "Replay" if game.session.mode != "replay"
  game.act("finish")
  raise "Lost solution" if game.session.voyage.status != "won" || game.session.voyage.chart != original
  game.act("stop_replay")
  raise "Replay mutated chart" if game.session.mode != "edit" || game.session.level.encode != original
  broken = root + "/missing"
  File.mkdir_p(broken)
  File.write(broken+"/chart.isle",original)
  game.act("new")
  before = game.session.level.encode
  game.drop(broken+"/chart.isle")
  raise "Accepted missing models" if game.session.level.encode != before
  game.coast.scene.close
  << "PASS native panel, static validation, zoom, picking, overrides, retirement, previews, portable fleet, fog, saves and solution replay"
ensure
  ccall("w_tu_close")
