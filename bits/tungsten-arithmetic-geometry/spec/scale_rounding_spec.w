use ../lib/scale_rounding

-> test()
  if ScaleRounding.first_power(3,1) != 0 then raise "zero tick"
  if ScaleRounding.first_power(3,1,true) != 1 then raise "strict first tick"
  if ScaleRounding.first_power(3,81,true) != 5 then raise "strict crossing"
  if ScaleRounding.first_power(3,81) != 4 then raise "equality"
  if ScaleRounding.first_power(Rational.new(3,2),Rational.new(27,8)) != 3 then raise "ratio"
  if ScaleRounding.first_power(2,(2 ** 115)+1) != 116 then raise "large target"
  grid = [Rational.new(7,6),Rational.new(8,5),3]
  if ScaleRounding.nearest(grid,Rational.new(28,15)) != [0,1] then raise "exact tie"
  if ScaleRounding.nearest(grid,2) != [1] then raise "interior"
  if ScaleRounding.nearest(grid,1) != [0] then raise "low"
  if ScaleRounding.nearest(grid,13) != [2] then raise "high"
  if ScaleRounding.nearest([9],1) != [0] then raise "singleton"
  phases = ScaleRounding.optimal_phases([2,3])
  if phases[0] != Rational.new(5,18) || phases[1] != [Rational.new(1,3),Rational.new(2,3)]
    raise "unequal gaps"
  if ScaleRounding.optimal_phases([4])[0] != Rational.new(1,4) then raise "one phase"
  if !ScaleRounding.can_retain(6,phases[1],phases[0]) then raise "dual equality"
  if ScaleRounding.can_retain(6,phases[1],Rational.new(278,1000)) then raise "dual upper"
  if !ScaleRounding.can_retain(6,[Rational.new(1,2),Rational.new(1,2)],Rational.new(278,1000)) then raise "dual slack"
  strip = ScaleRounding.slope_interval([0,1,1,2])
  if strip != [Rational.new(1,3),Rational.new(1)] then raise "common phase"
  if ScaleRounding.slope_interval([0,0,2]) != nil then raise "excluded endpoint"
  band = RoundingInterval.new(Rational.new(87,16),Rational.new(136,25))
  if band.settled_pair(16) != [87,88] || band.settled_pair(400) != [2175,2176] then raise "open"
  if band.crossings(41) != 1 || band.settled_pair(41) != nil then raise "ambiguous"
  if band.settled_count != 220 then raise "neighbors"
  if RoundingInterval.new(-2,2).settled_count != 0 then raise "too wide"
  huge = (2 ** 80) ## int
  if RoundingInterval.new(0,Rational.new(1,huge)).settled_count != huge then raise "large cutoff"
  # Each consecutive triple for slope 2/3 contributes 6*j+3.
  # Whole parts overflow 64 bits even though n itself fits.
  m = 2**35
  if RoundingInterval.floor_sum(3*m,Rational.new(2,3)) != 3*(2**70) then raise "wide positive sum"
  if RoundingInterval.floor_sum(3*m,Rational.new(-2,3)) != 0-3*(2**70)-2*m then raise "wide negative sum"
  if RoundingInterval.floor_sum(3*m,-1) != (Rational.new(-1)*(3*m)*(3*m+1) / 2).numerator then raise "triangular"
  if ScaleRounding.first_power(Rational.new(m+1,m), Rational.new(m+2,m+1)) != 1 then raise "large comparison"
  # Compare with direct enumeration, including negative slopes, rational
  # endpoints of either sign, and non-neighbor intervals.
  (-7..7).each -> (a)
    (1..6).each -> (d)
      x = Rational.new(a,d)
      total = 0
      (0..12).each -> (n)
        total += (x*n).floor
        if RoundingInterval.floor_sum(n,x) != total then raise "wrong floor sum"
      (1..5).each -> (k)
        r = RoundingInterval.new(x,x+Rational.new(k,9))
        count = 0
        (1..10).each -> (h)
          if r.crossings(h) == 0 then count += 1
        if count != r.settled_count then raise "wrong cell count"
  rejected = 0
  begin
    ScaleRounding.first_power(1,8)
  rescue error
    rejected += 1
  begin
    ScaleRounding.nearest([1,2,1],1)
  rescue error
    rejected += 1
  begin
    ScaleRounding.nearest([1,2],~1.5)
  rescue error
    rejected += 1
  begin
    ScaleRounding.optimal_phases([1,3])
  rescue error
    rejected += 1
  begin
    RoundingInterval.new(2,2)
  rescue error
    rejected += 1
  begin
    band.crossings(0)
  rescue error
    rejected += 1
  begin
    ScaleRounding.slope_interval([1,~2.0])
  rescue error
    rejected += 1
  begin
    ScaleRounding.can_retain(6,[1,1],1)
  rescue error
    rejected += 1
  if rejected != 8 then raise "missing domain check"
  << "scale rounding OK"
test()
