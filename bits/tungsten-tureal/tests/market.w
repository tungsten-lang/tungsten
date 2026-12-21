use ../game/app
GC.enable

-> view(app,label)
  app.scenery.animate(~1.75)
  ccall("w_tu_begin",0x082236ff)
  app.coast.draw(~1.75)
  raise "fallback" if app.coast.film_error != ""
  path = "build/market-"+label+".png"
  raise "capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  File.binread(path)

raise "window" if !ccall("w_tu_open","Night Market",1440,900,true)
begin
  root = "build/market-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  app.act("map7")
  app.frame("build/market-game.png")
  app.act("atlas")
  app.frame("build/market-atlas.png")
  raise "chapter" if app.hud.atlas.chapter != 3
  app.act("atlas")
  s = app.session
  scene = app.coast.scene
  raise "clock" if scene.night != 1 || s.title != "Night Market"
  first = scene.light_grid.count
  warmed = view(app,"actors")
  raise "missing crew shadows" if scene.local_shadows.faces < 1
  scene.local_shadows.invalidate
  raise "crew cache" if view(app,"actors-cold") != warmed
  raise "fog" if first == 0 || first >= s.level.lamps.size
  c = app.camera
  c.reset(10,10,~6.1)
  app.frame("build/market-start.png")
  pick = app.pick(app.hud.sx(221),app.hud.landmark_y(221))
  raise "market marker [pick]" if pick != 221
  app.order(pick)
  app.frame("build/market-trade.png")
  raise "purchase" if s.voyage.prisms != 2 || s.voyage.wood != 0 || s.voyage.ap != 7
  app.act("save")
  app.act("restart")
  app.act("open")
  raise "restore" if s.custom || s.index != 7 || !s.voyage.used[221]
  << "PASS Night Market, fog, market picking, trade, save and restore"
  app.act("edit")
  app.frame("build/market-editor.png")
  raise "preview" if scene.night != 1 || scene.light_grid.count < 30
  original = s.level.encode
  count = scene.light_grid.count
  c.reset(10,9,~13.8)
  c.tilt(~0.58)
  view(app,"bay")
  raise "Rebuilt a stable chart" if scene.irradiance.calls > 0
  app.coast.graphics.change(6)
  direct = view(app,"bay-direct")
  app.coast.graphics.change(6)
  bounced = view(app,"bay-bounced")
  raise "No indirect contribution" if bounced == direct
  raise "Stale bounce" if bounced != File.binread("build/market-bay.png")
  atlas = scene.local_shadows
  raise "shadow atlas" if atlas.rendered != 0 || atlas.pixels != 128
  2.times -> app.coast.graphics.change(5)
  view(app,"bay-unshaded")
  raise "map retained" if atlas.pixels != 0
  2.times -> app.coast.graphics.change(5)
  shaded = view(app,"bay-return")
  raise "occlusion missing" if shaded == File.binread("build/market-bay-unshaded.png")
  raise "resized" if shaded != File.binread("build/market-bay.png") || atlas.rendered != count+scene.lights.size
  << "PASS [atlas.rendered] local shadows, [atlas.calls] draws, [atlas.triangles] triangles, [atlas.ms] ms CPU cold"
  c.reset(10,10,~6.8)
  c.tilt(~0.42)
  c.focus(10,~0.7,10)
  center = view(app,"plaza")
  app.act("lamps")
  app.act("lamp_select")
  app.place(221)
  app.frame("build/market-lights.png")
  e = s.editor
  mark = app.hud.lamp_marker(221,e.lamp)
  raise "missed fixture" if app.pick(mark[0],mark[1]) != 221
  app.act("lamp+0")
  app.act("lamp+4")
  app.frame("build/market-aim.png")
  raise "aim invalidated depth" if atlas.rendered != 0
  raise "edit" if e.lamp.hue != 1 || e.lamp.aim != 1 || view(app,"change") == center
  app.act("undo")
  app.act("undo")
  raise "undo" if view(app,"return") != center
  app.act("lamp_place")
  layer = app.coast.lighting.layer
  layer.hover(app.coast,e,220)
  raise "ghost" if layer.preview == nil || view(app,"ghost") == center || s.level.encode != original
  layer.hover(app.coast,e,-1)
  raise "ghost retained" if view(app,"plain") != center
  app.place(220)
  raise "placement" if scene.light_grid.count != count+1
  app.act("lamp_move")
  app.place(219)
  raise "move" if e.level.lamps[219] == nil || e.level.lamps[220] != nil
  app.act("lamp_erase")
  app.place(219)
  raise "erase" if s.level.encode != original
  app.act("lighting")
  app.frame("build/market-day.png")
  raise "day schedule" if scene.light_grid.count != 2
  app.act("tide")
  app.frame()
  raise "tide schedule" if scene.light_grid.count != 1
  app.act("clock")
  raise "day cycle" if s.level.moonlit
  app.act("undo")
  app.frame()
  raise "clock undo" if scene.night != 1
  app.act("new")
  app.frame()
  raise "new chart" if scene.night != 0
  app.act("copy")
  app.frame()
  raise "campaign clock" if scene.night != 1 || s.level.encode != original
  app.act("test")
  app.frame()
  raise "playtest" if scene.night != 1 || scene.light_grid.count != first || s.mode != "test"
  app.act("edit")
  app.act("leave")
  app.act("map0")
  app.frame()
  raise "stale grid" if scene.light_grid.count != 0 || scene.night != 0
  << "PASS [count] lights, schedules, camera, preview, placement, movement, history, test and unload"
  app.act("map7")
  route = File.read("tests/market.route").strip.split(" ").map ->(word) word.to_i
  picks = 0
  route.each_with_index ->(i,j)
    if i >= 0
      v = s.voyage
      w = s.level.grid.width
      c.reset(v.pos%w,v.pos / w,~12.0)
      app.animate(~0.0)
      4.times ->
        p = app.hud.marker(i)
        if v.trade?(i)
          p = [app.hud.sx(i),app.hud.landmark_y(i)]
        target = app.pick(p[0].round,p[1].round)
        raise "target [target], expected [i] at order [j]" if target != i
        picks += 1
        c.turn(~1.57079632679)
    raise "route [j]" if !s.order(i)
    app.rebuild
  raise "solution" if s.voyage.status != "won" || s.voyage.rescued != 1 || s.voyage.lit != 3
  app.refocus
  app.frame("build/market-win.png")
  app.act("watch7")
  app.act("finish")
  raise "playback" if s.mode != "replay" || s.voyage.status != "won"
  app.act("seek1")
  raise "rewind" if s.voyage.prisms != 2 || s.voyage.wood != 0
  << "PASS [picks] projected targets across four compass angles, victory, rewind and replay"
  scene.close
ensure
  ccall("w_tu_close")
