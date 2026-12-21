use ../lib/irradiance

v = Tureal:Irradiance.new(0)
raise "Default capture" if !v.grouped || v.material_binds != 0 || v.calls != 0
raise "Stock capture" if !v.specialize || v.specialized != 0
v.specialize = false
v.grouped = false
raise "Capture control" if v.grouped || v.specialize
raise "Default sky" if v.extended || v.zenith != [~0.0,~0.0,~0.0]
v.sky([1,2,3],[0,0,1])
failed = false
begin
  v.sky([1,1,1],[0,-1,0])
rescue error
  failed = true
raise "Invalid sky" if !failed || v.zenith != [~1.0,~2.0,~3.0] || v.horizon != [~0.0,~0.0,~1.0]
v.extended = true
raise "Long transport" if !v.extended
raise "Default transport" if v.bounces != 1 || v.passes != 0
v.iterations(4)
[0,-1,5,~1.5].each ->(count)
  failed = false
  begin
    v.iterations(count)
  rescue err
    failed = true
  raise "Invalid iteration count" if !failed || v.bounces != 4
raise "Default must be off" if v.strength != 0 || v.cached
v.region(13,1,7,~0.25)
raise "Volume extent" if v.origin != [~1.0,-~2.0,-~5.0]
raise "Outside grid" if v.footprint([0,0,0,~0.5,1,1]) != nil
raise "Clipped grid" if v.footprint([-4,-4,-7,28,7,30]) != [0,0,0,96,24,96]
raise "Shared edge" if v.footprint([2,0,0,2,0,0]) != [3,7,19,5,9,21]
raise "Corner" if v.footprint([25,4,19,26,5,20]) != [95,23,95,96,24,96]
v.gain(~0.8)
raise "Gain" if v.strength != ~0.8
[-1,5].each ->(gain)
  failed = false
  begin
    v.gain(gain)
  rescue err
    failed = true
  raise "Unbounded" if !failed
failed = false
begin
  v.region(0,0,0,0)
rescue err
  failed = true
raise "Degenerate" if !failed || v.pitch != ~0.25
directions = v.directions
raise "Rays" if directions.size != 32
directions.each ->(d)
  norm = d[0]*d[0]+d[1]*d[1]+d[2]*d[2]
  raise "Unit length" if (norm-1).abs > ~0.00001
3.times ->(i)
  linear = ~0.0
  moment = ~0.0
  directions.each ->(d)
    linear += d[i]
    moment += d[i]*d[i]
  raise "Unbalanced" if linear.abs > ~0.000001
  raise "Skew" if (moment / 32-~0.333333).abs > ~0.023
<< "PASS volume placement, validation, unit directions, balanced weights and angular coverage"
