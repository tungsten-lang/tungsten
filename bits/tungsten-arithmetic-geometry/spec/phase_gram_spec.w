use ../lib/phase_gram

-> check_gram()
  # sqrt(2), sqrt(3), sqrt(2)+k*sqrt(3)
  [1,2].each -> (k)
    g = PhaseGram.new([[1,0,0,0],[0,2,0,2],[0,0,3,3*k],[0,2,3*k,2+3*k*k]])
    if (g.parity().size > 0) != (k == 2) then raise "parity"
    v = g.direction()
    if v.size != 3 || v[0] != 1 || v[1] != 1 || v[2] != k+1 then raise "dependent direction"
  # 2*sqrt(2), sqrt(2) gives a first column that cannot pivot at two.
  g = PhaseGram.new([[1,0,0],[0,8,4],[0,4,2]])
  if g.parity() != [] || g.direction()[0] != 2 then raise "pivot"
  # The two positive conjugates 2 +/- sqrt(2) add to 4.
  g = PhaseGram.new([[1,2,2],[2,6,2],[2,2,6]])
  if g.direction() != [] || g.parity().size != 3 then raise "direction obstruction"
  # Shift by 1/2. Parity survives a denominator divisible by two.
  h = Rational.new(1,2)
  g = PhaseGram.new([[1,h],[h,Rational.new(9,4)]])
  if g.parity().size != 2 || g.direction().size != 1 then raise "full rank"
  g = PhaseGram.new([[1,h],[h,h*h]])
  if g.parity().size != 2 || g.direction() != [] then raise "constant"
  # sqrt(2), sqrt(3), (sqrt(2)+sqrt(3))/4. First vertex infeasible.
  g = PhaseGram.new([[1,0,0,0],[0,2,0,h],[0,0,3,Rational.new(3,4)],[0,h,Rational.new(3,4),Rational.new(5,16)]])
  v = g.direction()
  if v.size != 3 || v[2] != 1 || v[0]+v[1] != 4 then raise "later vertex"
  errors = 0
  [[[1]],[[1,2],[0,1]],[[2,0],[0,1]],[[1,0],[0,0.5]],[[1,0],[1]]].each -> (bad)
    begin
      PhaseGram.new(bad)
    rescue err
      errors += 1
  if errors != 5 then raise "invalid input"
  << "phase gram OK"
check_gram()
