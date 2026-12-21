use ../lib/volume_history

-> at(x)
  [x,0,0]

-> visit(cache,x,restore,paths)
  i = cache.select_slot(at(x),~0.25)
  raise "Selection" if i == nil || cache.hit(i,at(x),~0.25) != restore
  cache.exchange(i,restore,paths)
  if restore
    raise "Wrong origin" if !cache.current.matches(at(x),~0.25)
  else
    raise "Stale record" if cache.current != nil
    cache.record(at(x),~0.25)

h = Tureal:VolumeHistory.new(2)
raise "Empty pool" if h.select_slot(at(0),~0.25) != nil
h.record(at(-24),~0.25)
raise "Scroll" if h.select_slot(at(-1),~0.25) != nil
visit(h,0,false,true)
visit(h,24,false,false)
visit(h,-24,true,nil)
raise "Lost style" if h.current.paths != true
visit(h,48,false,true)
raise "Limit" if h.size != 2
visit(h,24,true,false)
raise "Missing style" if h.current.paths != nil
visit(h,0,false,false)
raise "Spacing" if h.select_slot(at(48),~0.5) != nil

h.clear
h.record(at(0),~0.25)
west = [-~0.1,0,1,0,1,2]
east = [50,1,5,53,2,7]
record = h.current
2.times -> h.invalidate_bounds(west,0,false)
i = h.select_slot(at(48),~0.25)
visit(h,48,false,false)
raise "Retired mesh reused" if !h.hit(i,at(0),~0.25) || record.changed[0].size != 2
h.invalidate_bounds(west,3,true)
2.times -> h.invalidate_bounds(west,0,true)
raise "Other mesh stale" if record.changed.keys != [3]
2.times -> h.invalidate_bounds(west,3,false)
raise "Reversible switches" if record.changed.size != 0
h.invalidate_bounds(east)
raise "Affected current" if h.current != nil
visit(h,0,true,nil)
raise "Stored invalid content" if h.size != 0 || h.current.paths != false
visit(h,48,false,true)
h.invalidate_bounds(west)
raise "Dirty inactive" if h.current == nil || h.size != 0
h.clear
raise "Stale entries" if h.current != nil || h.size != 0
<< "PASS disjoint cuts, LRU eviction, ray modes, reversible detail switches and spatial invalidation"

h.record(at(0),~0.25)
job = h.stage(at(16),~0.25,false)
covered = []
7.times ->(i)
  covered += job.layers
  job.advance(2,100)
  raise "Partial slot" if h.select_slot(at(16),~0.25) != nil || h.size != 0
failed = false
begin
  h.publish(false)
rescue error
  failed = true
raise "Premature publication" if !failed
covered += job.layers
job.advance(0,0)
raise "Incomplete grid" if covered.sort != (0...24).to_a || job.calls != 14 || job.triangles != 700
h.publish(false)
raise "Not prepared" if !h.predicted(at(16),~0.25) || h.size != 1
visit(h,16,true,true)
raise "Consumed twice" if h.predicted(at(16),~0.25) || h.current.paths != false
job = h.stage(at(48),~0.25,true)
job.advance(1,1)
h.invalidate_bounds(west)
raise "Remote edit" if h.staging != job
h.invalidate_bounds(east)
raise "Edit during capture" if h.staging != nil || h.hit(job.slot,at(48),~0.25)
h.stage(at(48),~0.25,true).advance(1,1)
raise "Changed ray mode" if h.stage(at(48),~0.25,false).batch != 0
h.stage(at(80),~0.25,false).advance(1,1)
visit(h,120,false,true)
raise "Stale build" if h.staging != nil
<< "PASS disjoint staged layers, incomplete slots, predictions, edits, mode changes and eviction"
