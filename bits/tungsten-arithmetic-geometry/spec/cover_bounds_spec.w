use ../lib/cover_bounds

-> cover_tests()
  (2..8).each -> (s)
    raw = GroupedRounding.universal(s)
    result = CoverBounds.universal(s)
    if s == 4
      if raw[0] != 96 || result != [97,108,Rational.new(2,3)] then raise "rigidity"
    else
      if result != raw then raise "unchanged interval"
  quarter = Rational.new(1,4)
  if CoverBounds.energy(quarter,quarter) != [Rational.new(1,96),0] then raise "equality"
  (0..12).each -> (i)
    (0..(12-i)).each -> (j)
      x = Rational.new(i,12)
      y = Rational.new(j,12)
      v = CoverBounds.energy(x,y)
      if v != CoverBounds.energy(y,x) then raise "symmetry"
      if 12*(v[0]+v[1]) != (x+y)**3 then raise "decomposition"
      if i != j && v[1] <= 0 then raise "strict loss"
  rejected = 0
  begin
    CoverBounds.energy(1,1)
  rescue err
    rejected += 1
  begin
    CoverBounds.energy(0,-1)
  rescue err
    rejected += 1
  if rejected != 2 then raise "invalid mass"
  << "cover bounds OK"
cover_tests()
