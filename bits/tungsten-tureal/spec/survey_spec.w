use ../game/voyage

-> report(row, days)
  heights = "0" * row.size
  Tidelight:Island.load_text("TIDELIGHT 1 [days]\n[row]\n[heights]\n").survey

locked = report("H~~fB",8)
raise "grove locked" if locked.timber != 1 || locked.min_bridges != 2 || locked.issues.size != 1
chain = report("H~f~~B",4)
raise "reachable grove" if chain.timber != 3 || chain.min_bridges != 3 || chain.issues.size != 0
raise "round trip with three crossings" if chain.min_actions != 17
late = report("HggggB",1)
raise "insufficient days" if late.min_actions != 10 || late.issues.size != 1
optional = report("HBPB~~~P",1)
raise "optional ruin" if optional.min_actions != 6 || optional.min_bridges != 0 || optional.issues.size > 0
raised = Tidelight:Island.load_text("TIDELIGHT 1 1\nHggB\n2002\n").survey
raise "asymmetric return" if raised.min_actions != 8 || raised.issues.size > 0
dry = Tureal:Grid.new(3,3)
path = Tureal:Routes.new(dry,0,[0,1,0,0,-1,0,0,0,0],1,true)
raise "zero-cost detour" if path.distance[2] != 0 || path.distance[4] != -1 || path.path(2) != [3,6,7,8,5,2]
<< "PASS timber access, deadlines, optional ruins and zero-cost routes"
