use ../lib/irradiance

-> window(x,z)
  Tureal:VolumeWindow.new([x*~0.25,0,z*~0.25],~0.25)

first = window(16,-96)
raise "Repeated move" if first.move(first) != nil
raise "Fractional probe" if first.move(window(17,-96)) != nil
raise "Outside extent" if first.move(window(16,0)) != nil
raise "Fractional voxel" if first.move(Tureal:VolumeWindow.new([~0.1,0,0],~0.25)) != nil
field = Tureal:Irradiance.new(0)
rays = field.all_directions
[[16,0],[0,-16],[16,16],[-8,32],[-94,-94],[0,2]].each ->(d)
  dx = d[0]
  dz = d[1]
  move = first.move(window(16+dx,-96+dz))
  count = 0
  move.strips.each ->(s)
    raise "Bounds" if s[0] < 0 || s[1] < 0 || s[2] > 96 || s[3] > 96 || s[0] >= s[2] || s[1] >= s[3]
    raise "Retained cells" if s[0]+dx < 96 && s[2]+dx > 0 && s[1]+dz < 96 && s[3]+dz > 0
    count += (s[2]-s[0])*(s[3]-s[1])
  raise "Coverage [d]" if count != 96*96-(96-dx.abs)*(96-dz.abs)
  if move.strips.size > 1
    a = move.strips[0]
    b = move.strips[1]
    raise "Overlap" if a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3]
  [false,true].each ->(long)
    plan = Tureal:PathUpdates.new({},rays,long,move)
    size = long ? 64 : 32
    length = long ? 48 : 16
    raise "Missing rays" if plan.retained.size != size*4 || plan.entries < count*3*size
    size.times ->(i)
      keep = plan.retained
      2.times ->(axis)
        step = d[axis]
        lo = keep[i*4+axis]
        hi = keep[i*4+axis+2]
        raise "Invalid limits" if lo < 0 || hi > 48 || hi < lo
        if lo < hi
          a = lo*2+~1.5+step
          b = hi*2-~0.5+step
          travel = length*rays[i][axis*2]
          raise "Stale origin" if a < 0 || b >= 96
          raise "Lower strip" if step < 0 && a+travel <= 0
          raise "Upper strip" if step > 0 && b+travel >= 96
    writes = 0
    plan.spans.each ->(span) writes += span[2]*span[3]
    raise "Inspector coverage [d]" if writes != plan.entries
<< "PASS disjoint entering strips, path bounds and inspector counts at both ray lengths"
