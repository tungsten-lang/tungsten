use ../lib/light_grid

empty = Tureal:LightGrid.new([])
raise "empty" if empty.count != 0 || empty.candidates(0,0) != []
integer = Tureal:Light.new(4,[1,1,1]).place(3,1,2)
raise "integer coordinates" if Tureal:LightGrid.new([integer]).candidates(3,2) != [0]

lights = []
20.times ->(n)
  lights.push(Tureal:Light.new(~1.75,[1,0,~0.5],15,25).place(-~4.25+n%5*5,1,n / 5*3).aim(1,-1,0))
grid = Tureal:LightGrid.new(lights)
raise "no pruning" if grid.peak > 6 || grid.references >= grid.side*grid.side*lights.size
lights.each_with_index ->(p,i)
  [-~1.749,0,~1.749].each ->(d)
    raise "miss X" if !grid.candidates(p.x+d,p.z).include?(i)
    raise "miss Z" if !grid.candidates(p.x,p.z+d).include?(i)
  offset = (grid.side*grid.side+3*i)*4
  raise "position" if grid.data[offset] != p.x
  raise "cone" if (grid.data[offset+7]-p.outer).abs > ~0.00001
  raise "color" if grid.data[offset+10] != ~0.5
raise "outside" if grid.candidates(-300,50) != []
points = Array.new(256,Tureal:Light.new(3,[1,1,1]))
dense = Tureal:LightGrid.new(points)
raise "overlap" if dense.candidates(0,0).size != 256 || dense.peak != 256 || dense.candidates(0,0).last != 255
failed = false
begin
  Tureal:LightGrid.new(points+[lights[0]])
rescue error
  failed = true
raise "capacity" if !failed
lights.last.place(5000,1,-2100)
wide = Tureal:LightGrid.new(lights)
raise "wide grid" if wide.side > 64 || wide.candidates(5000,-2100) != [19]
raise "snapshot mutated" if grid.candidates(5000,-2100) != []
<< "PASS light bounds, indexing, cones, full overlap, snapshots and adaptive spacing"

a = Tureal:Light.new(3,[1,1,1]).place(-2,4,0)
b = Tureal:Light.new(3,[1,1,1]).place(2,0,0)
pair = Tureal:LightGrid.new([a,b])
raise "Lamp view" if pair.lamp_channel(-1,0) != 16 || pair.lamp_channel(2,0) != 17
raise "Tie" if pair.lamp_channel(0,0) != 16
raise "Empty" if Tureal:LightGrid.new([]).lamp_channel(3,8) != 0
<< "PASS lamp inspection uses nearest XZ and stable tie order"

points[255] = Tureal:Light.new(3,[~1.5,0,0]).source_size(~0.5)
sized = Tureal:LightGrid.new(points)
points[255].source_size(3)
raise "Sizes" if sized.spreads.size != 256 || sized.spreads[254] != 1 || sized.spreads[255] != ~0.5
raise "Packed index" if sized.candidates(0,0) != dense.candidates(0,0)
<< "PASS independent lamp width snapshot at grid capacity"
