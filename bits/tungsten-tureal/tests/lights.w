use ../game/app

-> shot(app,time,name)
  path = "build/light-" + name + ".png"
  app.scenery.animate(time)
  ccall("w_tu_begin",0x11263aff)
  app.coast.draw(time)
  raise "capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  File.binread(path)

-> panel(scene)
  path = "build/spot-check.png"
  ccall("w_tu_begin",0x000000ff)
  scene.render(~0.0,0,0,~10.0)
  raise "capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  png_decode(File.binread(path)).rgba

raise "window" if !ccall("w_tu_open","Coastal lights",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/light-profile-" + Random.uuid.to_s,true)
  coast = app.coast
  s = coast.scene
  app.act("edit")
  e = app.session.editor
  chart = e.level.encode
  app.frame()
  day = shot(app,~1.0,"day")
  app.act("lighting")
  app.frame("build/dusk-editor.png")
  raise "sunset" if coast.lighting.active != 2 || s.transparent != 2 || s.lights.size != 3
  app.act("lighting")
  app.frame("build/night-editor.png")
  raise "night" if s.night < ~0.99 || e.level.encode != chart || e.past.size != 0
  night = shot(app,~1.0,"night")
  raise "no night" if day == night
  direction = s.lights[1].direction
  raise "stationary lights" if shot(app,~4.0,"orbit") == night || direction == s.lights[1].direction
  app.act("test")
  app.frame()
  raise "preview leaked" if s.transparent != 0 || s.lights.size != 0 || s.night > ~0.0
  app.act("edit")
  app.frame()
  raise "preview not restored" if shot(app,~1.0,"again") != night
  app.act("lighting")
  app.frame()
  raise "day not restored" if shot(app,~1.0,"restored") != day
  << "PASS lighthouse preview, night, playtest isolation and return to daylight"
  app.act("leave")
  [143,142,127,112,111,96,81,66,-1,51,52,37,52,51,66,81,80].each ->(i)
    raise "order [i]" if !app.session.order(i)
  app.rebuild
  app.frame("build/lantern-bay-night.png")
  raise "lit beacon" if s.transparent != 1 || app.session.voyage.lit != 1
  app.act("restart")
  app.frame()
  raise "stale light" if s.transparent != 0 || s.lights.size != 0
  << "PASS beacon activation and removal in a campaign crossing"
  grid = Tureal:Grid.new(15,5)
  15.times ->(i) grid.tiles[i] = "B"
  coast.build(grid,app.session.voyage,true,false,2)
  s.camera.reset(0,0,~6.0)
  coast.lighting.update(~0.0,nil)
  raise "near west" if s.lights.size != 8 || s.lights.last.x != 7 || s.lights.first.x != 0
  s.camera.reset(14,0,~6.0)
  coast.lighting.update(~0.0,nil)
  raise "near east" if s.lights.size != 8 || s.lights.last.x != 7 || s.lights.first.x != 14
  << "PASS eight nearest beacons after moving across a chart with fifteen lamps"
  wall = Tureal:Scene.new(1440,900,"assets/shaders")
  wall.camera.reset(0,0,~4.0)
  wall.camera.turn(-wall.camera.yaw)
  wall.camera.tilt(~0.0001)
  wall.night = ~1.0
  wall.mesh.quad([-2,-2,0],[2,-2,0],[2,2,0],[-2,2,0],0x888888ff)
  wall.mesh.upload(0)
  wall.add(0)
  off = panel(wall)
  lamp = Tureal:Light.new(~4.0,[~4.0,~0.0,~0.0],10,30).place(0,0,2).aim(0,0,-1)
  wall.lights.push(lamp)
  on = panel(wall)
  reference = File.binread("build/spot-check.png")
  center = 4*(1440*450+720)
  edge = center+4*350
  raise "unlit" if on[center]-off[center] < 50 || off[center] == 0
  raise "leak" if on[center+1] != off[center+1] || on[edge] != off[edge] || off[edge] == 0
  lamp.aim(0,0,1)
  away = panel(wall)
  raise "cone direction" if away[center] != off[center]
  << "PASS spotlight aim and falloff, red channel [off[center]] to [on[center]] inside the cone"
  wall.lights.clear
  lamp.aim(0,0,-1)
  wall.stationary([lamp])
  panel(wall)
  raise "uniform and grid disagree" if File.binread("build/spot-check.png") != reference
  extra = Tureal:Light.new(~1.0,[1,1,1]).place(-5,0,0)
  wall.stationary(Array.new(255,extra)+[lamp])
  panel(wall)
  raise "lamp 256 lost or leaked" if File.binread("build/spot-check.png") != reference
  wall.lights.push(Tureal:Light.new(4,[0,1,0]).place(0,0,2))
  both = panel(wall)
  raise "mixed lights" if both[center] != on[center] || both[center+1] <= on[center+1]
  wall.lights.clear
  wall.stationary([])
  raise "grid retirement" if panel(wall)[center] != off[center]
  << "PASS stationary light 256 matches the moving spotlight across the full image, combined lights and clear"
  wall.close
ensure
  ccall("w_tu_close")
