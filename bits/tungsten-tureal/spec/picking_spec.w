use ../lib/grid
use ../lib/camera

grid = Tureal:Grid.new(6,6)
c = Tureal:Orbit.new(1440,900)
c.reset(~2.5,~2.5,~9.5)
c.pan(-137,40)
c.zoom(~0.75)
4.times ->(i)
  # A point halfway down a visible wall projects past the top face.
  x = i < 2 ? ~2.5 : ~1.5
  z = i == 0 || i == 3 ? ~2.3 : ~1.7
  ray = c.sightline(c.project_x(x,z),c.project_y(x,~0.37,z))
  index = ray.terrain(grid,~1.05) ->(k) k == 14 ? ~1.05 : ~0.0
  raise "wall [i] hit [index]" if index != 14 || (ray.height-~0.37).abs > ~0.00001
  ray = c.sightline(c.project_x(2,2),c.project_y(2,~1.05,2))
  index = ray.terrain(grid,~1.05) ->(k) k == 14 ? ~1.05 : ~0.0
  raise "top" if index != 14 || ray.height != ~1.05
  c.turn(~1.570796326795)
ray = Tureal:Sightline.new(2,2,0,0)
raise "parallel miss" if ray.column(1,2,1) >= 0
raise "parallel hit" if ray.column(2,2,1) != 1
ray = Tureal:Sightline.new(-~1.2,2,1,0)
hit = ray.terrain(grid,~1.05) ->(k) ~1.05
raise "outer wall" if hit != 12
<< "PASS rotated cliff, top, edge and parallel ray picking"

grid = Tureal:Grid.new(29,21)
c.reset(~16.2,~7.4,~5.5)
12.times ->(i)
  c.turn(~0.527)
  c.tilt([~0.07,~0.89,~1.53][i%3])
  box = c.cell_bounds(grid,~1.4,2)
  grid.count.times ->(n)
    x = n%grid.width
    z = n / grid.width
    a = c.project_x(x,z)
    if a >= -2 && a < c.width+2 && c.project_y(x,0,z) >= -2 && c.project_y(x,~1.4,z) < c.height+2
      raise "Marker clipped" if x < box[0] || z < box[1] || x >= box[2] || z >= box[3]
<< "PASS rotated editor marker bounds at grazing, isometric and overhead angles"
