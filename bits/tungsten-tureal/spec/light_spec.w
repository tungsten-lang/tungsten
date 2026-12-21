use ../lib/light

rgb = [~1.5,~0.2,~0.5]
point = Tureal:Light.new(7,rgb)
point.place(1,2,3)
raise "placement" if point.x != 1 || point.y != 2 || point.z != 3
raise "point" if point.inner >= -1 || point.outer >= point.inner
cone = Tureal:Light.new(12,rgb,30,60).aim(3,0,4)
raise "axis" if (cone.direction[0]-~0.6).abs > ~0.000001 || (cone.direction[2]-~0.8).abs > ~0.000001
raise "angles" if (cone.outer-~0.5).abs > ~0.000001 || (cone.inner-~0.8660254).abs > ~0.000001
[[1,rgb,60,30],[1,rgb,15,15],[1,rgb,1,100],[0,rgb,0,60],[1,[-1,2,3],0,80]].each ->(v)
  failed = false
  begin
    Tureal:Light.new(v[0],v[1],v[2],v[3])
  rescue error
    failed = true
  raise "invalid lamp" if !failed
failed = false
begin
  cone.aim(0,0,0)
rescue error
  failed = true
raise "invalid axis" if !failed
<< "PASS point and spot lights, normalized direction and cone limits"

before = cone.volume
raise "Spread default" if cone.spread != 1
cone.source_size(0)
raise "Changing spread rebakes depth" if cone.spread != 0 || cone.volume != before
[-1,17].each ->(factor)
  failed = false
  begin
    cone.source_size(factor)
  rescue error
    failed = true
  raise "Invalid size" if !failed || cone.spread != 0
<< "PASS independent light source spread and unchanged caster exclusion"
