use ../lib/pages

# Both two-field mesh candidates and longer terrain records use field zero.
queue = Tureal:PagePriority.new
records = [[4,1],[9,2,0,1,2,3],[9,3],[1,4],[7,5],[12,6],[0,7]]
records.each ->(record) queue.push(record)
raise "Missing candidates" if queue.size != 7
seen = {}
[12,9,9,7,4,1,0].each ->(score)
  item = queue.pop
  raise "Priority" if item[0] != score || seen[item[1]] || item != records[item[1]-1]
  seen[item[1]] = true
raise "Queue still populated" if queue.size != 0
queue.push([1,1])
queue.push([3,2])
raise "New best" if queue.pop[1] != 2
queue.push([2,3])
raise "Interleaved split" if queue.pop[1] != 3 || queue.pop[1] != 1

+ PlacementSink
  ro :points

  -> new
    @points = []

  -> instance(x,y,z,scale,yaw)
    @points.push([x,y,z,scale,yaw])

a = Tureal:PagePlacements.new
b = Tureal:PagePlacements.new
a.instance(4,6,7)
b.instance(8,9,10,2,3)
combined = PlacementSink.new
b.append_to(combined)
a.append_to(combined)
raise "Transform lost" if combined.points != [[8,9,10,2,3],[4,6,7,~1.0,~0.0]]
b.clear_instances
b.instance(-3,1,7,4,2)
replaced = PlacementSink.new
a.append_to(replaced)
b.append_to(replaced)
raise "Stale placement" if replaced.points != [[4,6,7,~1.0,~0.0],[-3,1,7,4,2]]
<< "PASS shared page priorities, placement order and recycled batches"
