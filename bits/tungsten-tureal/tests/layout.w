use ../game/app
GC.enable

-> verify(app,label)
  app.frame("build/layout-[label].png")
  raise "Render fallback" if app.coast.film_error != ""
  raise "Missing model" if app.scenery.missing > 0

raise "Window" if !ccall("w_tu_open","Object layout",1440,900,true)
begin
  root = "build/layout-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  app.play_chart("assets/levels/windward.isle")
  app.act("edit")
  app.act("objects")
  app.act("Row")
  app.act("spacing")
  app.camera.reset(10,7,~8.2)
  e = app.session.editor
  before = e.level.encode
  e.begin_layout(156)
  plan = e.layout_at(164)
  raise "Step" if plan.cells != [156,158,160,162] || plan.occupied != [164]
  app.scenery.preview_layout(app.coast,e.object,plan)
  ghost = app.scenery.ghost
  raise "Missing preview" if ghost.cells != plan.cells || ghost.node.casts || ghost.node.probe_visible
  verify(app,"row")
  app.scenery.preview_layout(app.coast,e.object,e.layout_at(158))
  raise "Stale preview" if ghost.cells.size != 2 || app.scenery.visible != 30 || e.level.encode != before
  app.commit_layout(-1)
  raise "Cancel" if e.anchor >= 0 || app.scenery.ghost != nil || e.level.encode != before
  e.begin_layout(156)
  app.commit_layout(164)
  raise "Commit" if e.past.size != 1 || app.scenery.visible != 34
  verify(app,"committed")
  app.act("undo")
  raise "Undo" if app.session.level.encode != before
  app.act("redo")
  app.act("pattern")
  app.session.import_model("assets/models/cutter.obj")
  app.rebuild
  raise "Grid lost" if e.pattern != "Grid" || e.tool != "layout"
  e.begin_layout(332)
  preview = e.layout_at(386)
  app.scenery.preview_layout(app.coast,e.object,preview)
  app.camera.reset(10,13,~9.7)
  verify(app,"import")
  raise "Grid" if app.commit_layout(386).size != 6
  app.act("Ring")
  app.act("next_model")
  e.begin_layout(154)
  app.scenery.preview_layout(app.coast,e.object,e.layout_at(258))
  app.camera.reset(6,8,~10.0)
  verify(app,"ring")
  raise "Ring" if app.commit_layout(258).size == 0 || e.past.size != 3
  saved = e.level.encode
  app.act("save")
  app.act("undo")
  app.act("open")
  raise "Reload" if app.session.level.encode != saved
  app.act("test")
  raise "Playtest" if app.session.mode != "test"
  File.read("tests/windward.route").strip.split(" ").each ->(action)
    app.order(action.to_i)
    app.animate(~2.0)
    app.frame()
    v = app.session.voyage
    seen = v.level.props.keys.select ->(i) v.seen[i]
    raise "Wrong fog" if app.scenery.visible != seen.size || app.scenery.ghost != nil
  raise "No victory" if app.session.voyage.status != "won"
  verify(app,"victory")
  app.coast.scene.close
  << "PASS live layouts, cancel, imported OBJ, save, reload, limited visibility and Windward victory"
ensure
  ccall("w_tu_close")
