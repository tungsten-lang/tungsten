use ../trail/company

-> signature(g)
  h = g.hale
  rows = [g.week,g.food,g.wood,g.ore,g.tools,g.flour,g.cash,g.workers,g.ranch,g.prices,g.shipped,
    g.competition,g.outcome,h.cash,h.tools,h.flour,h.wood,h.ore,h.sales,g.forecast]
  g.lines.each ->(l) rows.push([l.path,l.crew,l.protect,l.due,l.invoice,l.quote,l.trips,l.revenue])
  rows

base = File.read(__DIR__+"/../assets/Crossroads.trail")
g = Platte:Company.restore(base)
raise "scenario" if g.week != 15 || g.workers != 9 || g.shipped != 5 || g.lines[0].due != 16
raise "lock" if g.lines[0].invoice != 10 || g.lines[0].quote != 7 || g.lines[1].trips != 2
raise "rival" if g.hale.destination(g) != 1 || !g.act("crew0",0) || g.hale.destination(g) != 0
raise "in transit" if g.lines[0].due != 16 || g.workers != 8
raise "reserve" if !g.act("keep1",0) || g.lines[1].reserve != 5
raise "duplicate" if g.act("link1",0)
g.act("next",0)
raise "protected timber" if g.forecast[1] != 4 || g.forecast[6] != 10
raise "price recovery" if g.lines[0].quote != 8
g = Platte:Company.restore(g.encode)
g.act("next",0)
raise "paid once" if g.cash != 34 || g.wood != 8 || g.lines[0].trips != 1 || g.lines[0].invoice != 0
raise "crew" if g.lines[0].crew || g.lines[1].due != 0 || g.hale.sales != [2,1,0]
raise "milling" if g.flour != 4
g.act("next",0)
raise "no double payment" if g.lines[0].revenue != 10 || g.lines[0].due != 0
# Let a mill build an emergency reserve, then stop both farms.
g = Platte:Company.restore(base)
g.act("crew0",0)
3.times ->(n) g.act("next",0)
raise "flour reserve" if g.flour != 6
g.act("work",g.grid.index(1,0))
g.act("work",g.grid.index(-2,1))
while g.food >= g.people
  g.act("sell0",0)
  break if g.forecast[8] > 0 || g.outcome != ""
  g.act("next",0)
baked = g.forecast[8]
stock = g.flour
raise "emergency" if baked <= 0 || g.forecast[0]+g.food < 0
g.act("next",0)
raise "rations" if g.people != 9 || g.flour != stock-baked
g = Platte:Company.restore(base)
other = Platte:Company.restore(base)
9.times ->(i)
  # The UI queries projections on every frame. Journal replay does not.
  g.claim
  g.hale.plan(g)
  g.forecast
  g.freight_options
  g.act("next",0)
  other.act("next",0)
  raise "drawing changed state" if signature(g) != signature(other)
  g.lines.each ->(line)
    line.path.each ->(cell) raise "claimed a road" if g.ranch.include?(cell)
  if i == 1
    raise "Hale changed markets" if g.hale.sales != [1,2,0] || g.lines[0].quote != 5
    raise "delayed timber" if g.lines[1].due != 17 || g.wood != 3
  if i == 3
    raise "simultaneous freight" if g.lines[0].due != g.lines[1].due || g.forecast[6] != 9
raise "regional victory" if g.outcome != "Charter won" || g.week != 23
raise "replay" if signature(Platte:Company.restore(g.encode)) != signature(g)
early = Platte:Company.restore(File.read(__DIR__+"/../assets/Cottonwood.trail"))
raise "locked route" if early.act("link0",0) || early.act("crew1",0)
early.act("next",0)
early.act("next",0)
legacy = early.encode.split("\n")
legacy[0] = "Platte 1 1849 0"
loaded = Platte:Company.restore(legacy.join("\n"))
raise "legacy border" if loaded.ranch.size != 2 || loaded.competition != 1
raise "migrated save" if signature(loaded) != signature(Platte:Company.restore(loaded.encode))
<< "PASS freight, reserves, demand, reactive trade, migration and replay through week [g.week]"
