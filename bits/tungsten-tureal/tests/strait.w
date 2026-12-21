use ../game/app

GC.enable
raise "window" if !ccall("w_tu_open","Glass Strait",1280,720,true)
begin
  root = "build/strait-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  s = app.session
  n = app.navigator
  raise "small" if n.view != nil
  app.act("map6")
  app.frame("build/strait.png")
  raise "entry" if s.index != 6 || s.title != "Glass Strait" || !n.visible || app.camera.span > 15
  raise "fog" if n.markers.values.include?("R") || n.markers.size != 6
  app.act("atlas")
  app.frame("build/strait-atlas.png")
  raise "atlas" if !app.browsing || n.visible
  app.act("atlas")
  app.act("survey")
  app.frame("build/strait-survey.png")
  signals = n.markers.values.count ->(k) k == "R"
  raise "signal" if signals != 1
  app.act("restart")
  app.act("navigator")
  app.frame()
  raise "hidden" if n.visible
  app.act("navigator")
  app.frame()
  app.refocus
  app.frame("build/strait-wide.png")
  raise "tap" if !n.point(n.view.sx(21),n.view.sy(39),true,true)
  raise "wrong cell" if app.pick(640,360) != 3141
  app.frame("build/strait-light.png")
  raise "lost capture" if !n.point(0,0,false,true)
  raise "stuck" if n.point(0,0,false,false)
  raise "drag ordered movement" if s.voyage.log.size > 0
  << "PASS Glass Strait, atlas, fog, survey, inset navigation and drag capture"
  route = File.read("tests/strait.route").strip.split(" ").map ->(i) i.to_i
  picks = 0
  route.each_with_index ->(i,j)
    if i >= 0
      c = app.camera
      g = s.level.grid
      c.reset(s.voyage.pos%80,s.voyage.pos / 80,14)
      4.times ->
        x = c.project_x(i%80,i / 80).round
        y = c.project_y(i%80,app.coast.altitude(g,i),i / 80).round
        raise "click [i] on order [j], got [app.pick(x,y)]" if app.pick(x,y) != i
        c.turn(~1.57079632679)
        picks += 1
    raise "route [j]" if !s.order(i)
    app.rebuild
    if j == 19
      raise "escort" if !s.voyage.escort
      app.act("save")
      app.act("map0")
      app.act("open")
      raise "restore" if s.custom || s.index != 6 || !s.voyage.escort || s.voyage.log != route.slice(0,20)
      app.frame("build/strait-crew.png")
  << "PASS [picks] projected orders at four compass angles"
  app.refocus
  app.frame("build/strait-win.png")
  raise "won" if s.voyage.status != "won" || s.voyage.rescued != 2 || n.visible
  app.act("atlas")
  app.frame("build/strait-record.png")
  app.act("watch6")
  app.act("finish")
  raise "finish" if s.mode != "replay" || s.voyage.status != "won"
  app.act("seek20")
  app.follow
  app.frame("build/strait-replay.png")
  raise "seek" if !s.voyage.escort || !n.visible
  app.act("stop_replay")
  raise "resume" if s.mode != "play" || s.voyage.status != "won"
  << "PASS 30-day scenario, save with escort, restore, complete, replay, rewind and resume"
  app.act("edit")
  app.frame("build/strait-editor-wide.png")
  before = s.level.encode
  n.point(n.view.sx(40),n.view.sy(44),true,true)
  n.point(0,0,false,false)
  app.frame("build/strait-editor.png")
  signals = n.markers.values.count ->(k) k == "R"
  raise "editing" if app.pick(640,360) != 3560 || s.level.encode != before || signals != 2
  app.act("check")
  app.frame()
  raise "report" if n.visible || s.editor.report.issues.size > 0
  app.act("check")
  app.act("surface")
  app.frame()
  raise "surface" if n.visible
  app.act("surface")
  app.act("test")
  app.frame()
  raise "test" if s.mode != "test" || !n.visible || n.markers.values.include?("R")
  app.act("edit")
  app.act("leave")
  app.act("map1")
  app.frame()
  raise "clear" if n.visible || n.view != nil
  << "PASS editor navigation, report, material panel, playtest and unload"
  app.coast.scene.close
ensure
  ccall("w_tu_close")
