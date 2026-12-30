use ../trail/player
use platte_route
GC.enable

-> snapshot(app,dir,name,time = ~2.0)
  app.frame(time,true,-1,-1,false,dir+"/"+name+".png")

-> click(app,x,y)
  app.frame(~1.0,true,x,y,true)

-> select_cell(app,i)
  cam = app.board.camera
  g = app.game
  x = g.grid.xs[i]
  z = g.grid.zs[i]
  click(app,cam.project_x(x,z).round,cam.project_y(x,g.valley.height[i],z).round)
  raise "Failed to select cell [i]" if app.selected != i

compact = argv().include?("--compact")
metal = argv().include?("--metal")
w = compact ? 1024 : 1440
h = compact ? 680 : 900
dir = (metal ? "build/metal" : "build/portable")+(compact ? "-compact" : "-field")
File.mkdir_p(dir)
opened = metal ? ccall("w_tu_open_metal","Platte checks",w,h,true) : ccall("w_tu_open","Platte checks",w,h,true)
raise "Cannot open canvas" if !opened
begin
  app = Platte:Player.new("assets",dir+"/test.trail",1849,metal)
  snapshot(app,dir,"wagon")
  x = w-165
  click(app,x,compact ? 270 : 310)
  raise "Wrong toggle" if app.game.weight != 65
  click(app,x,compact ? 270 : 310)
  click(app,x,h-47)
  raise "Still packing" if app.game.packing
  snapshot(app,dir,"arrival")
  old = app.board.uploads
  top = compact ? 282 : 300
  step = compact ? 49 : 60
  click(app,x,top+16)
  snapshot(app,dir,"founded")
  raise "Expected one mesh upload" if app.board.uploads != old+1
  g = app.game
  raise "Town" if g.plots[g.wagon] != "Town"
  i = g.grid.index(1,0)
  select_cell(app,i)
  snapshot(app,dir,"meadow")
  click(app,x,top+step+16)
  raise "Farm" if g.plots[i] != "Farm"
  click(app,x,h-47)
  raise "Time" if g.week != 2
  app.dispatch("save")
  app.dispatch("next")
  app.dispatch("load")
  raise "Confirmation" if app.game.week != 3
  app.dispatch("load")
  raise "Restore [app.notice]" if app.game.week != 2 || app.game.plots[i] != "Farm"
  app.dispatch("tab",1)
  snapshot(app,dir,"locked")
  g = Platte:FreightRun.opening
  app.start(g)
  snapshot(app,dir,"town")
  click(app,w-215,90)
  raise "Market" if app.page != 1
  snapshot(app,dir,"market")
  click(app,x,241+step*3+12)
  raise "Shipment" if g.shipped != 1
  app.dispatch("tab",2)
  snapshot(app,dir,"journal")
  app.dispatch("help")
  snapshot(app,dir,"help")
  app.dispatch("help")
  g.act("next",0)
  raise "Road" if !g.act("road",g.valley.start)
  raise "Sell" if !g.act("sell0",0)
  g.act("next",0)
  raise "Hire" if !g.act("hire",g.valley.start)
  raise "Team" if !g.act("team",g.valley.start)
  File.atomic_write(dir+"/freight.trail",g.encode)
  app.start(g)
  snapshot(app,dir,"freight")
  raise "Town sample" if Platte:Company.restore(File.read("assets/Cottonwood.trail")).encode != g.encode
  count = app.board.uploads
  app.frame(~2.25,true)
  raise "Shadow cache" if !app.board.scene.sun_cached
  raise "Moving route re-uploaded" if app.board.uploads != count
  g.act("next",0)
  raise "Auto delivery" if g.shipped != 2
  Platte:FreightRun.finish(g)
  app.start(g)
  snapshot(app,dir,"charter")
  raise "No victory" if g.outcome != "Charter won"
  app.dispatch("again")
  raise "Repack" if !app.game.packing || app.game.valley.seed != g.valley.seed
  app.dispatch("depart")
  app.dispatch("next")
  app.dispatch("tab",2)
  snapshot(app,dir,"timeline")
  g = app.game
  raise "Find Eli" if !g.act("move",g.valley.origins[1]) || !g.act("strip",g.wagon)
  app.dispatch("again")
  app.dispatch("again")
  click(app,97,h-128)
  raise "Eli" if app.game.name != "Eli" || app.game.plot_cost("Farm") != 2
  snapshot(app,dir,"eli")
  app.dispatch("depart")
  raise "Own camp" if !app.game.act("found",app.selected) || app.game.act("strip",app.selected)
  app.dispatch("new")
  app.dispatch("new")
  click(app,284,h-128)
  raise "Quick start" if app.game.week != 7 || !app.game.team || app.game.wagon != app.game.valley.start
  click(app,w-215,90)
  click(app,x,241-step+9)
  raise "Bid" if app.game.reserved != 8 || app.game.food != 26
  snapshot(app,dir,"bid")
  app.dispatch("new")
  app.dispatch("new")
  click(app,99,h-128)
  raise "Demo" if app.game.week != 15 || app.page != 3 || app.game.lines[0].due != 16
  snapshot(app,dir,"crossroads",~1.5)
  if metal
    stats = app.board.scene.stats
    raise "Metal draw" if stats[1] < 30000 || stats[2] < 1
  click(app,w-79,compact ? 234 : 268)
  raise "Reserve not set" if !app.game.lines[0].protect
  snapshot(app,dir,"reserve")
  raise "Lost cached shadows" if !app.board.scene.sun_cached
  click(app,w-250,compact ? 234 : 268)
  raise "Pause" if app.game.lines[0].crew
  click(app,w-66,148)
  raise "Locate depot" if app.page != 0 || app.selected != app.game.lines[0].cell
  snapshot(app,dir,"depot")
  app.dispatch("tab",3)
  2.times ->(k) app.dispatch("next")
  raise "Late payment" if app.game.lines[0].revenue != 10 || app.game.cash != 34
  snapshot(app,dir,"paid")
  if argv().include?("--profile")
    app.start(Platte:Company.restore(File.read("assets/Crossroads.trail")))
    app.dispatch("tab",3)
    8.times ->(k) app.frame(~0.01*k,true)
    times = []
    gpu = []
    90.times ->(k)
      app.board.camera.turn(~0.004)
      begin_time = ccall("w_tu_time")
      app.frame(k / ~60.0,true,w / 3,h / 2)
      times.push((ccall("w_tu_time")-begin_time)*1000)
      raise "Pan invalidated shadows" if !app.board.scene.sun_cached
      if metal
        raise "Static mesh uploaded" if app.board.scene.stats[3] != 0
        gpu.push(app.board.scene.stats[0])
    << "90 rotating frames / wall median [times.sort[45]] ms / p95 [times.sort[85]] ms"
    << "Metal GPU median [gpu.sort[45]] ms / p95 [gpu.sort[85]] ms" if metal
  << "PASS [w] x [h] loadout, projection, land orders, one-parcel rebuild, save, market, freight, cached sun, victory and replay"
  app.close
ensure
  ccall("w_tu_close")
