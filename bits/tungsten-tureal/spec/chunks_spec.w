use ../game/charts
use ../game/voyage

-> dirty(cache)
  ids = []
  cache.chunks.parts.each ->(part)
    ids.push(part.id) if part.dirty
    part.dirty = false
  ids

grid = Tureal:Grid.new(17,9,"g")
cache = Tidelight:ChartCache.new(grid)
cache.sync(grid,nil,true)
raise "clip" if cache.chunks.parts[5].cells != [152]
raise "partition count" if dirty(cache) != [0,1,2,3,4,5]
visited = []
cache.chunks.parts.each ->(part)
  part.cells.each ->(i)
    raise "wrong owner" if cache.chunks.at(i).id != part.id
    visited.push(i)
raise "missing tiles" if visited.sort != (0...153).to_a
cache.sync(grid,nil,true)
raise "empty update" if dirty(cache) != []
i = grid.index(7,7)
grid.heights[i] = 2
cache.sync(grid,nil,true)
raise "elevation" if dirty(cache) != [0]
raise "isolated edit" if cache.chunks.changed[i] != 1 || cache.chunks.changed[i+1] != 0
grid.tiles[i] = "."
cache.sync(grid,nil,true)
raise "shoreline neighbors" if dirty(cache) != [0,1,3]
[i,i-1,i+1,i-17,i+17].each ->(cell)
  raise "missing coast dependency" if cache.chunks.changed[cell] != 1
grid.tiles[i] = "~"
cache.sync(grid,nil,true)
raise "wet to wet" if dirty(cache) != [0]
raise "old changes" if cache.chunks.changed[i+1] != 0
grid.tiles[i] = "="
cache.sync(grid,nil,true)
raise "bridge" if dirty(cache) != [0,1,3]
grid.tiles[16] = "."
cache.sync(grid,nil,true)
raise "row wrap" if dirty(cache) != [1,2]
raise "resize" if cache.chunks.matches(Tureal:Grid.new(9,17))
level = Tidelight:Island.load_text("TIDELIGHT 1 5\nHfggggggB\n000000000\n")
v = Tidelight:Voyage.new(level)
fog = Tidelight:ChartCache.new(v.level.grid)
fog.sync(v.level.grid,v,false)
dirty(fog)
v.command(1)
fog.sync(v.level.grid,v,false)
raise "grove" if dirty(fog) != [0]
fog.sync(v.level.grid,v,true)
raise "editor" if dirty(fog) != [0,1]
<< "PASS chunk coverage, boundary invalidation, fog and harvesting"

grid = Tureal:Grid.new(17,9,"g")
grid.tiles[7] = "s"
grid.tiles[8] = "~"
water = Tidelight:ChartCache.new(grid)
water.sync(grid,nil,true)
dirty(water)
raise "low water" if !water.water_changed || water.shoreline[7] != 255 || water.shoreline[8] != 112
water.sync(grid,nil,true,true)
raise "tide refresh" if !water.water_changed || dirty(water) != [0] || water.shoreline[7] != 112
grid.heights[9] = 2
water.sync(grid,nil,true,true)
raise "height changed water" if water.water_changed || dirty(water) != [1]
grid.tiles[7] = "="
water.sync(grid,nil,true,false)
raise "permanent bridge" if water.water_changed || dirty(water) != [0,1]
grid.tiles[8] = "."
water.sync(grid,nil,true,false)
raise "shore texel" if !water.water_changed || water.shoreline[8] != 0
<< "PASS shoreline texture changes and tide invalidation"

# The cache must distrust a sparse edit when the chart, light preview
# or tide has changed since the previous image.
grid = Tureal:Grid.new(17,9,"g")
grid.tiles[0] = "H"
grid.tiles[16] = "s"
cache = Tidelight:ChartCache.new(grid)
cache.sync(grid,nil,true,false,false,[0])
raise "initial delta" if cache.edit_cells != nil || !cache.lights_changed
dirty(cache)
grid.tiles[0] = "g"
grid.tiles[152] = "H"
cache.sync(grid,nil,true,false,false,[0,152])
raise "harbor" if !cache.lights_changed || dirty(cache) != [0,5] || cache.water_changed
grid.tiles[126] = "."
grid.tiles[135] = "~"
cache.sync(grid,nil,true,false,false,[126,135])
raise "apron" if cache.water_bounds != [7,7,21,12] || cache.lights_changed
raise "seam" if dirty(cache) != [0,1,2,3,5]
cache.sync(grid,nil,true,false,false,[])
raise "no-op stroke" if cache.water_bounds != nil || cache.water_changed || dirty(cache) != []
cache.sync(grid,nil,true,true,false,[])
raise "tide fallback" if cache.edit_cells != nil || cache.shoreline[16] != 112
grid.tiles[0] = "B"
cache.sync(grid,nil,true,true,true,[])
raise "lighting fallback" if cache.edit_cells != nil || !cache.lights_changed
grid = Tureal:Grid.new(17,9,".")
cache.sync(grid,nil,true,true,true,[0])
raise "grid fallback" if cache.edit_cells != nil || cache.shoreline[16] != 0
<< "PASS sparse edits, harbor relocation, water bounds and fallback scans"
