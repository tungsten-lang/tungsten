use ../lib/irradiance

-> included(rects,ray,x,y,z)
  i = (ray*12+y)*4
  x >= rects[i] && x < rects[i+2] && z >= rects[i+1] && z < rects[i+3]

field = Tureal:Irradiance.new(0)
rays = field.all_directions
raise "Wrong ray count" if rays.size != 64
empty = Tureal:PathUpdates.new({},rays,false)
raise "Empty projection" if empty.entries != 0
# A probe inside an edited cell must be replaced in every direction,
# even for an edit on the last plane of the atlas.
patches = {}
patches[23] = [95,95,96,96]
corner = Tureal:PathUpdates.new(patches,rays,true)
64.times ->(i)
  raise "Missing corner [i]" if !included(corner.rectangles,i,47,11,47)
raise "No reduction" if corner.entries >= 48*48*12
24.times ->(y) patches[y] = [0,0,96,96]
[false,true].each ->(long)
  field.extended = long
  full = Tureal:PathUpdates.new(patches,rays,long)
  raise "Incomplete region" if full.entries != field.path_count

# Choose points along actual rays first. Their origin probes must be
# included by the inverse projection, even at the end of the ray.
patches = {}
8.times ->(j) patches[8+j] = [42,40,53,56]
[false,true].each ->(long)
  delta = Tureal:PathUpdates.new(patches,rays,long)
  count = long ? 64 : 32
  reach = long ? ~48.0 : ~16.0
  checked = 0
  count.times ->(i)
    d = rays[i]
    [~0.0,~0.501,~2.0,~6.99,~14.6,reach].each ->(distance)
      x = ((~47.5-distance*d[0])/2).floor
      y = ((~11.5-distance*d[1])/2).floor
      z = ((~47.5-distance*d[2])/2).floor
      if x >= 0 && x < 48 && z >= 0 && z < 48 && y >= 0 && y < 12
        raise "Missed ray [i], [distance]" if !included(delta.rectangles,i,x,y,z)
        checked += 1
  raise "Insufficient probes" if checked < 125
  raise "Excess projection" if delta.entries >= count*48*48*6
  writes = 0
  delta.spans.each ->(span)
    raise "Invalid map span" if span[0] < 0 || span[0]+span[2] > 48 || span[1] < 0 || span[1] > 47 || span[2] <= 0 || span[3] <= 0
    writes += span[2]*span[3]
  raise "Column total" if writes != delta.entries
  << "PASS [checked] origins, [delta.entries] affected entries across [count] directions"

# A horizontal ray does not intersect any other probe plane.
horizontal = Tureal:PathUpdates.new(patches,Array.new(32,[~1.0,~0.0,~0.0]),false)
raise "Parallel ray" if !included(horizontal.rectangles,0,13,4,24) || included(horizontal.rectangles,0,13,3,24)
raise "Reach" if included(horizontal.rectangles,0,12,4,24)
<< "PASS empty, full, edge and parallel projections"
