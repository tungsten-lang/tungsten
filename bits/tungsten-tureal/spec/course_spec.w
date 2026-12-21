use ../game/course
use ../game/charts

-> run_chart(row,days = 5)
  heights = "0"*row.size
  level = Tidelight:Island.load_text("TIDELIGHT 1 [days]\n[row]\n[heights]\n")
  Tidelight:Voyage.new(level)

# Late on day one a forest costs two actions and cannot be split.
v = run_chart("HggggggfggB")
v.reveal(5,8)
v.refresh
plan = Tidelight:Course.new(v,10)
raise "today" if plan.today != 7 || plan.command != 7 || plan.cost != 8
raise "projection" if plan.day != 2 || plan.remaining != 5 || plan.state != "route"
raise "preview modified game" if v.log.size != 0 || v.wood != 1 || v.used[7]
raise "move" if !v.command(plan.command) || v.wood != 3 || plan.current?(v)
plan = Tidelight:Course.new(v,10)
raise "night" if plan.command != -1 || plan.today != 0
raise "rest" if !v.command(plan.command)
plan = Tidelight:Course.new(v,10)
raise "end" if !v.command(plan.command) || v.ap != plan.remaining || v.lit != 1
raise "arrived" if Tidelight:Course.new(v,10).state != "here"

v = run_chart("HgggggggfB")
v.reveal(5,8)
v.refresh
plan = Tidelight:Course.new(v,9)
raise "early stop" if plan.command != 7 || plan.day != 2 || plan.remaining != 5

v = run_chart("HssR")
v.command(1)
v.command(-1)
plan = Tidelight:Course.new(v,3)
raise "wait for ebb" if plan.command != -1 || plan.day != 3 || plan.remaining != 6
raise "leave post" if Tidelight:Course.new(v,0).command != 0
raise "bridge" if !v.command(2)
raise "cross" if Tidelight:Course.new(v,3).command != 3
v = run_chart("HssR",2)
v.command(-1)
raise "storm" if Tidelight:Course.new(v,3).command != nil

# The direct route is tidal. A dry detour wins on day two.
v = Tidelight:Voyage.new(Tidelight:Island.load_text("TIDELIGHT 1 5\nHsB\nggg\n000\n000\n"))
raise "direct" if Tidelight:Course.new(v,2).path != [1,2]
v.command(-1)
detour = Tidelight:Course.new(v,2)
raise "detour" if detour.path != [3,4,5,2] || detour.cost != 4 || detour.day != 2

# Hidden terrain, even an impassable tile, must never influence a course.
a = Tidelight:Voyage.new(Tidelight:Island.load_text("TIDELIGHT 1 5\nHgggggggB\nggggggggg\n000000000\n000000000\n"))
b = Tidelight:Voyage.new(Tidelight:Island.load_text("TIDELIGHT 1 5\nHgggg^ggB\nggggggggg\n000000000\n000000000\n"))
p = Tidelight:Course.new(a,5)
q = Tidelight:Course.new(b,5)
raise "leak" if p.state != "scout" || p.state != q.state || p.path != q.path || p.command != 4 || p.day != q.day
raise "unknown" if a.seen[5] || b.seen[5] || a.log.size != 0
a.command(4)
raise "reveal" if Tidelight:Course.new(a,5).command != 5
raise "bad target" if Tidelight:Course.new(a,-2).command != nil
<< "PASS time-dependent routes, stops, tide waits, bridges, deadlines, fog and exact first legs"

v = run_chart("HgsR")
g = v.level.grid
cache = Tidelight:ChartCache.new(g)
cache.sync(g,v,false)
v.command(1)
cache.sync(g,v,false,v.high?,false,v.changes)
raise "order delta" if cache.edit_cells != [] || cache.lights_changed
v.command(-1)
cache.sync(g,v,false,v.high?,false,v.changes)
raise "dawn" if cache.edit_cells != [2] || cache.shoreline[2] != 112
v.command(2)
v.command(3)
cache.sync(g,v,false,v.high?,false,v.changes)
raise "missed order" if cache.edit_cells != nil || !v.escort
v.command(-1)
raise "built bar" if v.changes.include?(2)
<< "PASS voyage deltas, tide coverage and skipped-order fallback"
