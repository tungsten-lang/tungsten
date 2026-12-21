use ../game/app

-> near(a,b)
  raise "Expected [b], got [a]" if (a-b).abs > ~0.00001

-> portrait(app,name,angle,span)
  node = app.coast.courier
  c = app.camera
  c.reset(node.x,node.z,span)
  c.turn(angle-c.yaw)
  c.tilt(~0.32)
  c.pan(0,-(node.y+~0.48)*c.height*Math.cos(c.pitch) / c.span)
  ccall("w_tu_begin",0x11263aff)
  app.coast.draw(~0.5)
  raise "capture" if !ccall("w_tu_capture","build/crew-[name].png")
  ccall("w_tu_end")

raise "window" if !ccall("w_tu_open","Crew checks",1280,800,true)
begin
  app = Tidelight:App.new("assets","build/crew-" + Random.uuid.to_s,true)
  app.frame()
  coast = app.coast
  hero = coast.courier
  lantern = coast.keeper.lantern
  portrait(app,"portrait",~0.63,~1.52)
  yaw = hero.yaw
  app.camera.turn(~1.6)
  app.animate(~0.0)
  near(hero.yaw,yaw)
  raise "camera changed grip" if coast.keeper.lantern != lantern
  10.times -> app.frame()
  raise "idle" if coast.keeper.lantern == lantern
  app.order(143)
  4.times -> app.frame()
  near(hero.yaw,-~1.57079632679)
  portrait(app,"stride",~0.25,~1.86)
  foot = coast.keeper.feet.first
  a = hero.socket(foot)
  app.act("menu")
  4.times -> app.frame()
  raise "pause" if hero.socket(foot) != a
  app.act("menu")
  3.times -> app.frame()
  b = hero.socket(foot)
  raise "stride" if (a[1]-b[1]).abs < ~0.005
  coast.scene.night = ~1.0
  portrait(app,"lantern",-~1.96,~1.74)
  light = coast.scene.lights.last
  point = coast.keeper.lantern
  handle = hero.socket(coast.keeper.grip)
  near(handle[0],point[0])
  near(handle[1]-point[1],~0.121)
  near(handle[2],point[2])
  near(light.x,point[0])
  near(light.y,point[1])
  near(light.z,point[2])
  << "PASS idle, camera independence, directional travel, moving feet, pause and attached light"
  app.act("map3")
  app.order(94)
  34.times -> app.frame()
  app.order(92)
  22.times -> app.frame()
  raise "missing sailor" if !coast.companion.visible
  portrait(app,"together",-~1.24,~2.1)
  app.order(95)
  14.times -> app.frame()
  near(hero.yaw,~1.57079632679)
  near(coast.companion.yaw,hero.yaw)
  raise "shared gait" if coast.companion.pose.palette == hero.pose.palette
  portrait(app,"escort",~0.49,~2.35)
  app.act("restart")
  app.frame()
  raise "stale escort" if coast.companion.visible
  << "PASS escort pickup, change of direction, separate gait and restart"
  app.follow
  app.frame("build/crew-follow.png")
  near(app.camera.project_x(hero.x,hero.z),640)
  near(app.camera.project_y(hero.x,hero.y+~0.47,hero.z),400)
  app.order(94)
  90.times -> app.frame()
  raise "camera trailing" if (app.camera.project_x(hero.x,hero.z)-640).abs > 2
  app.follow
  raise "overview" if app.tracking || app.camera.span < 5
  << "PASS follow camera, tracking and return to overview"
ensure
  ccall("w_tu_close")
