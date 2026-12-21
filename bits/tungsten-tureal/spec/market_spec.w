use ../game/voyage

-> strip_chart(row)
  h = "0"*row.size
  Tidelight:Island.load_text("TIDELIGHT 1 8\n[row]\n[h]\n")

locked = strip_chart("MH~BB").survey
raise "timber budget" if locked.min_trades != 1 || locked.min_bridges != 1 || locked.issues.size != 1
raise "stall is not a path" if strip_chart("HMB").problems.size == 0
raise "isolated stall" if strip_chart("HBB.M").problems.size == 0
free = strip_chart("MHBBP").survey
raise "optional trade" if free.min_trades != 0 || free.issues.size != 0
v = Tidelight:Voyage.new(strip_chart("MgHfBB"))
raise "distance" if v.command(0) || v.log.size != 0
raise "reach" if !v.command(1) || v.routes.distance[0] > 0 || !v.trade?(0)
raise "trade" if !v.command(0) || v.wood != 0 || v.ap != 6 || v.prisms != 2 || v.pos != 1 || v.trail != []
raise "duplicate" if v.command(0) || v.trade?(0) || v.log != [1,0]
[2,3,4,5,-1,3,2].each ->(i)
  raise "order [i]" if !v.command(i)
raise "inventory" if v.wood != 2 || v.status != "won" || v.prisms != 0
raise "restart" if v.restart.used[0]
poor = Tidelight:Voyage.new(Tidelight:Island.load_text("TIDELIGHT 1 3\nMHM\ngBg\n000\n000\n"))
raise "first" if !poor.command(0)
raise "no wood" if poor.command(2) || poor.used[2] || poor.ap != 7 || poor.prisms != 2
ready = Tidelight:Voyage.new(strip_chart("MHgB"))
4.times ->
  raise "survey" if !ready.command(-2)
raise "no AP" if ready.command(0) || ready.used[0] || ready.wood != 1 || ready.prisms != 1
<< "PASS market costs, reachability, no repeat trade, rejected commands, restart and victory"
