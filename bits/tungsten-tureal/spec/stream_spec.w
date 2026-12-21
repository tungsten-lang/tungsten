use ../lib/stream
use ../lib/grid
use ../lib/camera
use ../game/editor

grid = Tureal:Grid.new(128,128)
parts = Tureal:Chunks.new(grid).parts
raise "partition" if parts.size != 256 || parts.last.x != ~123.5 || parts.last.z != ~123.5
stream = Tureal:DetailStream.new(parts)
camera = Tureal:Orbit.new(1280,720)
camera.reset(~3.5,~3.5,~80.0)
stream.plan(camera,true,10)
raise "overview" if stream.detailed || stream.next_chunk != nil
camera.reset(~3.5,~3.5,~8.0)
stream.plan(camera,true,10)
raise "priority" if stream.next_chunk.id != 0
n = stream.pending.size
raise "stay" if stream.plan(camera,true,10).size != 0 || stream.pending.size != n
while stream.next_chunk != nil
  raise "overflow" if stream.resident.size > 40
camera.reset(~123.5,~123.5,~8.0)
raise "eviction" if stream.plan(camera,true,10).size != n+1 || stream.resident.size != 0
raise "destination" if stream.next_chunk.id != 255
camera.reset(~123.5,~123.5,~38.0)
stream.plan(camera,true,10)
raise "unstable" if !stream.detailed
camera.reset(~123.5,~123.5,~41.0)
stream.plan(camera,true,10)
raise "distant" if stream.resident.size != 0 || stream.pending.size != 0
stream.plan(camera,false,10)
raise "full reference" if stream.pending.size != 256
<< "PASS stream ordering, eviction, camera hysteresis, reference mode and unchanged view"

level = Tidelight:Island.new(126,126,9)
level.grid.tiles[0] = "H"
level.grid.tiles[1] = "B"
level.props[15875] = Tidelight:Prop.new("buoy")
editor = Tidelight:Editor.new(level)
editor.resize(1)
raise "grow" if editor.level.grid.width != 128 || editor.level.props[16254] == nil
editor.resize(1)
raise "cap" if editor.level.grid.width != 128
chart = editor.level.encode
raise "serialization" if Tidelight:Island.load_text(chart).encode != chart
editor.undo
raise "restore" if editor.level.encode != level.encode
editor.redo
raise "redo" if editor.level.encode != chart
failed = false
begin
  Tureal:Grid.new(129,1)
rescue error
  failed = true
raise "oversize" if !failed
<< "PASS 128-square resize, limits, placements, encode, undo and redo"

reserve = Tureal:DetailReserve.new(1024)
raise "small" if reserve.keep(1,256) != [] || reserve.keep(2,768) != []
raise "oversize" if reserve.keep(3,1025) != [3] || reserve.bytes != 1024
raise "restore" if !reserve.take(1) || reserve.take(1) || reserve.bytes != 768
raise "recent" if reserve.keep(1,200) != [] || reserve.keep(4,100) != [2]
raise "shrink" if reserve.resize(99) != [1,4] || reserve.bytes != 0
reserve.keep(5,0)
raise "empty" if reserve.resize(0) != [5] || reserve.keep(5,0) != [5]
raise "zero" if reserve.keep(6,1) != [6] || reserve.bytes != 0
failed = false
begin
  reserve.resize(-1)
rescue error
  failed = true
raise "negative budget" if !failed

stream = Tureal:DetailStream.new(parts,128)
camera.reset(~3.5,~3.5,~8.0)
stream.plan(camera,true,10)
first = stream.next_chunk.id
other = stream.next_chunk.id
camera.reset(~123.5,~123.5,~8.0)
retired = stream.plan(camera,true,10)
raise "depart" if retired.sort != [first,other].sort
retired.each ->(id) stream.reserve.keep(id,64)
far = stream.next_chunk.id
raise "edit" if !stream.reserve.take(other)
camera.reset(~3.5,~3.5,~8.0)
raise "return" if stream.plan(camera,true,10) != [far] || stream.restored != [first]
raise "admission order" if stream.reserve.keep(far,128) != [] || stream.reserve.bytes != 128
raise "dirty stays cold" if stream.next_chunk.id != other
raise "double load" if stream.pending.any? ->(p) p.id == first
stream.plan(camera,true,10)
raise "duplicate restore" if stream.restored.size > 0 || stream.resident.size != 2
<< "PASS byte-limited detail reuse, exact fit, pressure, invalidation, priority and disabled reserve"

stream = Tureal:DetailStream.new(parts,128)
reserve = stream.reserve
forecast = Tureal:DetailDemand.new(stream,camera,true,10)
changes = forecast.changes(2)
raise "Forecast changed live view" if stream.pending.size != 0 || stream.resident.size != 0
raise "Staging" if !reserve.stage(first,64) || reserve.stage(other,65) || !reserve.staged?(first)
stream.plan(camera,true,10)
raise "Speculative activation" if stream.restored.size != 0 || stream.next_chunk.id != first || stream.next_chunk.id != other
raise "Forecast" if stream.resident != changes || !reserve.take(first) || reserve.staged?(first)
reserve.keep(3,64)
reserve.stage(4,60)
raise "Staged priority" if reserve.keep(5,64) != [4] || reserve.staged?(4) || reserve.bytes != 128
<< "PASS predictive demand, unchanged upload order and low-priority staging"
