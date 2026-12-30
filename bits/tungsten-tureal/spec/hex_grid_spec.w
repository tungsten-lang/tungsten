use ../lib/hex_grid
g = Tureal:HexGrid.new(4)
home = g.index(0,0)
raise "size" if g.count != 61 || g.index(3,3) != -1 || g.index(-5,2) != -1
raise "edge" if g.neighbors(g.index(4,0)).size != 3 || g.neighbors(home).size != 6
raise "radius" if g.around(home,2).size != 19 || g.distance(g.index(2,1),g.index(-1,0)) != 4
cost = Array.new(g.count,1)
cost[g.index(1,0)] = 5
cost[g.index(1,-1)] = 0
target = g.index(2,0)
routes = Tureal:Routes.new(g,home,cost,3)
raise "detour" if routes.distance[target] != 3 || routes.path(target).include?(g.index(1,0))
cam = Tureal:Orbit.new(1160,730)
cam.reset(~0.0,~0.0,~10.0)
levels = Array.new(g.count,~0.1)
levels[home] = ~0.5
6.times ->(turn)
  cam.turn(~1.0471975511965976)
  cam.pan(9,-11)
  cam.zoom(~0.95)
  g.count.times ->(i)
    x = cam.project_x(g.xs[i],g.zs[i])
    y = cam.project_y(g.xs[i],levels[i],g.zs[i])
    raise "hex projection [turn] [i]" if g.pick(cam,x,y,levels,~0.5) != i
cam.turn(-cam.yaw)
levels[home] = ~2.0
raise "cliff face" if g.pick(cam,cam.project_x(0,1),cam.project_y(0,1,1),levels) != home
raise "empty" if g.pick(cam,-3000,-3000,levels) != -1
48.times ->(k)
  cam.turn(~0.3)
  cam.tilt(~0.18+k%7*~0.21)
  x = 240+(k*127)%720
  y = 150+(k*107)%420
  ray = cam.sightline(x,y)
  best = -~1.0
  cell = -1
  g.count.times ->(i)
    h = g.prism(ray,i,levels[i])
    if h > best
      best = h
      cell = i
  raise "clipped candidate [k]" if g.pick(cam,x,y,levels,~2.0) != cell
<< "PASS hex disk, weighted routes, raised faces and 366 rotated picks"
