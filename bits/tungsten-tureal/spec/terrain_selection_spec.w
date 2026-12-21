use ../lib/terrain_selection
use ../lib/lens

# A fully refined tree should request the four children in heap
# order, with their four siblings arriving together even at a tight limit.
eye = Tureal:Lens.new(0,160,~0.01,0,0,0,65)
directory = "\x00\x00\x00\x00\xff\xff"*21
cut = Tureal:TerrainSelection.new(directory,21,21,64,30)
cut.select(eye,1920,1080,~0.1,21)
raise "Missing pages" if cut.count != 21
seen = {}
21.times ->(i)
  p = cut.request(i)
  id = p[0]
  raise "Duplicate page" if seen[id]
  raise "Missing parent" if id > 0 && !seen[(id-1) / 4]
  raise "Bad refinement" if cut.status[id] != (id < 5 ? 2 : 1)
  seen[id] = true
  if id >= 5
    quadrant = (id-1) / 4-1
    child = (id-1)%4
    x = -32+32*(quadrant%2)+16*(child%2)
    z = -32+32*(quadrant / 2)+16*(child / 2)
    raise "Wrong rectangle [p] expected [x] [z]" if p[1] != x.to_f || p[2] != z.to_f || p[3] != ~16.0 || p[4] != 2
cut.select(eye,1920,1080,0,8)
raise "Partial split" if cut.count != 5 || cut.status[0] != 2
21.times ->(i)
  raise "Stale entry" if i > 0 && cut.status[i] != (i <= 4 ? 1 : 0)
cut.select(eye,1920,1080,0,1)
raise "Root only" if cut.count != 1 || cut.status[0] != 1 || cut.status[1] != 0
cut.select(eye,1920,1080,10000,21)
raise "Threshold" if cut.count != 1
eye.look(0,20,140,0,0,240,65)
cut.select(eye,1920,1080,0,21)
raise "Behind camera" if cut.count != 1
<< "PASS terrain request order, sibling coverage, bounds, reset, threshold and culling"
