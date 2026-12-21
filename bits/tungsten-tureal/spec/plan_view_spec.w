use ../lib/grid
use ../lib/camera
use ../lib/plan_view

grid = Tureal:Grid.new(80,72)
map = Tureal:PlanView.new(grid,176)
map.center(200,198)
[0,79,80,2650,5680,5759].each ->(i)
  raise "point" if map.cell(map.sx(i%80),map.sy(i / 80)) != i
raise "padding" if map.cell(111,120) != -1 || map.cell(200,117) != -1
raise "start outside" if map.pointer(111,120,true,true) != -1 || map.pointer(117,120,false,true) != -1
raise "drag" if map.pointer(112,119,true,true) != 0 || map.pointer(900,900,false,true) != 5759
raise "release" if map.pointer(255,130,false,false) != -1 || map.dragging
raise "parallel" if map.clip(100,100,100,900) != nil
edge = map.clip(10,145,455,145)
back = map.clip(400,200,100,200)
[112,145,288,145].each_with_index ->(n,j)
  raise "edge" if (edge[j]-n).abs > ~0.000001
[288,200,112,200].each_with_index ->(n,j)
  raise "reverse" if (back[j]-n).abs > ~0.000001
c = Tureal:Orbit.new(1280,800)
c.reset(40,36,12)
raise "contained" if map.footprint(c).size != 4
c.turn(~0.823)
raise "rotation" if map.footprint(c).size != 4
c.reset(0,0,24)
edges = map.footprint(c)
raise "corner" if edges.size < 1 || edges.size > 3
edges.each ->(line)
  [0,2].each ->(i)
    raise "clip" if line[i] < map.left-~0.001 || line[i+1] < map.top-~0.001
c.reset(40,36,200)
raise "all" if map.footprint(c).size != 0
<< "PASS inset projection, drag capture and clipped camera footprint"
