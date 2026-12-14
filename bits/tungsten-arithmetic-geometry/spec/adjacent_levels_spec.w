use ../lib/adjacent_levels

-> test()
  tab = AdjacentLevels.new(11,13)
  raise "grid replay" if !tab.verified?()
  raise "star" if tab.bound(1,13) != 13 || tab.bound(11,0) != 0
  raise "orientation" if tab.bound(6,4) != 12 || tab.bound(4,6) != 12
  raise "middle levels" if !tab.sharp?(5,2) || tab.bound(10,10) != 30
  raise "matching relaxation" if tab.bound(4,4) != 9
  raise "column base" if !AdjacentLevels.new(0,7).verified?()
  raise "tall" if !AdjacentLevels.new(8,3).verified?()
  rejected = 0
  begin
    tab.bound(-1,2)
  rescue error
    rejected += 1
  begin
    tab.sharp?(7,3)
  rescue error
    rejected += 1
  raise "unexpected input accepted" if rejected != 2
  << "Adjacent level bounds verified"
test()
