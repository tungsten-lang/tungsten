use ../tests/platte_route
g = Platte:Company.new(1849)
raise "capacity" if g.weight != 100 || !g.act("gear",4) || g.act("depart",0)
raise "unpack" if !g.act("gear",4) || !g.act("depart",0)
raise "locked" if g.act("gear",0) || g.act("ship",0) || g.act("move",g.valley.rival)
raise "invalid entry" if g.act("Farm",-1) || g.act("move",999)
raise "unearned actions" if g.orders != 3 || g.staff.include?(true)
start = g.valley.start
raise "town" if !g.act("found",start) || g.act("found",start)
farm = g.grid.index(1,0)
raise "farm" if !g.act("Farm",farm) || g.workers != 1
raise "worker" if !g.act("work",farm) || g.forecast[0] != -4 || g.act("work",farm)
raise "close" if !g.act("next",start) || g.food != 21 || g.orders != 3
g = Platte:FreightRun.opening
raise "freight startup" if !g.market || g.beds != 10 || g.workers != 5 || g.tools != 5
before = g.price(3)
raise "sell" if !g.act("ship",start) || g.price(3) >= before || g.shipped != 1
copy = Platte:Company.restore(g.encode)
raise "journal" if g.encode != copy.encode || copy.plots != g.plots || copy.forecast != g.forecast || copy.tools != g.tools
Platte:FreightRun.finish(copy)
raise "not won [copy.week] [copy.people] [copy.shipped]" if copy.outcome != "Charter won" || copy.competition < 1 || copy.ranch.size <= 1
raise "ended" if copy.act("next",start)
g.act("next",0)
raise "freight road" if !g.act("road",start) || g.road.first != start || g.road.last != g.valley.fort
raise "workers" if g.act("team",start)
raise "sale" if !g.act("sell0",0)
g.act("next",0)
raise "staff" if !g.act("hire",start) || !g.act("team",start) || !g.delivery?
g = Platte:Company.restore(g.encode)
raise "road journal" if !g.team || g.road.size < 4 || g.workers != 6
cash = g.cash
tools = g.tools+g.forecast[3]-3
g.act("next",0)
raise "automatic delivery" if g.cash != cash+6 || g.shipped != 2 || g.tools != tools
raise "recall" if !g.act("team",start) || g.delivery? || g.workers != 5
g = Platte:FreightRun.opening
target = g.claim
grain = g.food
plain = Platte:Company.restore(g.encode)
raise "block Hale" if target < 0 || !g.act("bid",start) || g.act("bid",start) || g.food != grain-12 || g.claim != -1
g = Platte:Company.restore(g.encode)
4.times ->(i)
  plain.act("next",start)
  g.act("next",start)
raise "rival claim" if !plain.ranch.include?(target) || plain.competition != 1
raise "reserved" if g.competition != 0 || g.ranch.size != 1 || g.price(3) != plain.price(3)+2
raise "new tender" if g.deadline != 12 || !g.act("bid",start) || g.reserved != 12
g = Platte:Company.new(1849)
g.act("depart",0)
20.times ->(i) g.act("next",0)
raise "hunger" if g.outcome != "Trail abandoned" || g.people != 0
g = Platte:Company.new(1849)
g.act("depart",0)
g.act("found",start)
g.act("Farm",farm)
40.times ->(i) g.act("next",0)
raise "deadline" if g.outcome != "Charter lost" || g.competition != 9
g = Platte:Company.new(1849)
camp = g.valley.origins[2]
g.act("depart",0)
g.act("found",start)
raise "ford" if !g.act("move",g.grid.index(1,-1)) || !g.act("move",camp)
g.act("next",0)
raise "Mara" if !g.act("iron",camp) || g.ore != 5
raise "outpost" if !g.act("found",camp) || g.beds != 8 || g.wood != 4 || g.cash != 6
g = g.repack
raise "play as Mara" if !g.act("lead",2) || g.wagon != camp
g.act("gear",0)
g.act("gear",1)
g.act("gear",5)
g.act("depart",camp)
g.act("found",camp)
site = g.grid.around(camp,2).detect ->(i) i != camp && g.valley.land[i] == "Prairie" && i != g.valley.fort
raise "Mara's forge" if site == nil || !g.act("Forge",site) || g.forecast[3] != 2
raise "smith kit" if !g.act("next",0) || g.tools != 7 || g.ore != 3
[false,true].each ->(coffee)
  g = Platte:Company.new(1849)
  if coffee
    g.act("gear",0)
    g.act("gear",4)
  g.act("depart",0)
  g.act("move",g.grid.index(2,0))
  camp = g.grid.index(3,2)
  raise "approach" if !g.act("move",camp)
  raise "gear" if g.act("host",camp) != coffee
  raise "unique" if g.act("meal",camp) == coffee || g.contacts != ["Ada"]
  replay = g.repack
  raise "locked" if replay.act("lead",2)
  raise "play as Ada" if !replay.act("lead",3) || replay.wagon != camp || !replay.act("depart",camp)
  raise "merchant" if replay.price(0) != 6 || !replay.act("found",camp)
  saved = Platte:Company.restore(replay.encode)
  raise "perspective" if saved.name != "Ada" || saved.repack.roster != [0,3]
["", "Platte 1 1849 0\nship|0","Platte 1 1849 0 3 1","Platte 1 1849 0\nlead|2","Platte 1 1849a 0"].each ->(bad)
  failed = false
  begin
    Platte:Company.restore(bad)
  rescue error
    failed = true
  raise "invalid save [bad]" if !failed
<< "PASS packing, labor, trade, contacts, competition, two loss paths and win in week [copy.week]"
