use tungsten-arithmetic-geometry/prime_band

-> test_band()
  # At both endpoints the weight is positive, with a gap in between.
  band = PrimeBand.new([[2,3],[6,7]], [[1,3]], 1)
  hit = band.minimum([[2,7]])
  raise "missed interior gap" if hit[0] != 0 || hit[1] != Rational.new(9,4)
  joined = PrimeBand.new([[1,2],[2,3]], [[1,2],[2,3]], 2)
  raise "touching" if joined.minimum([[2,3]])[0] != 3
  empty = PrimeBand.new([[1,2]], [], 1)
  raise "empty" if empty.minimum([]) != nil
  raise "no primes" if joined.minimum([])[0] != 0
  # Independently sample every endpoint and cell. For p=2,3,5, all
  # possible event coordinates lie on the grid of multiples of 1/30.
  tests = 0
  i = 1
  while i <= 6
    j = i + 1
    while j <= 8
      sweep = PrimeBand.new([[i,j]], [[1,3]], 1)
      table = [[5,1],[2,4],[3,2]]
      actual = sweep.minimum(table)
      least = 8
      u = 60
      while u <= 180
        total = 0
        table.each -> (pw)
          t = u * pw[0]
          total += pw[1] if 60 * i <= t && t <= 60 * j
        least = total if total < least
        u += 1
      raise "wrong band minimum" if actual[0] != least
      tests += 1
      j += 1
    i += 1
  tol = Rational.new(1,1000)
  if joined.excess([[2,1]], 2, 5, Rational.new(1,100), tol)[0] != "above"
    raise "failed lower certificate"
  if joined.excess([[2,1]], 2, 3, 0, tol)[0] != "below"
    raise "failed upper certificate"
  if joined.excess([[2,1]], 2, 4, 0, tol)[0] != "unknown"
    raise "unjustified strict decision"
  # Q(zeta_5), core [1,11], X=7, H=[1,51/50]. The entire range
  # of eligible integers is 7..77. Interchanging h and its inverse
  # changes the answer, unlike a quadratic test.
  cyclo = PrimeBand.new([[1,11]], [[1,Rational.new(51,50)]], 7)
  primes = cyclo.cyclotomic_masses(5,3)
  expected = [7,17,37,47,67]
  raise "prime count" if primes.size != expected.size
  j = 0
  while j < primes.size
    if primes[j][0] != expected[j] || primes[j][1] != 1
      raise "wrong Frobenius table"
    j += 1
  if cyclo.cyclotomic_excess(5,3,11,Rational.new(1,100),tol)[0] != "above"
    raise "inverse Frobenius"
  if cyclo.cyclotomic_excess(5,2,11,Rational.new(1,100),tol)[0] != "below"
    raise "wrong sign on inverse Frobenius"
  rejected = 0
  begin
    cyclo.cyclotomic_masses(5,0)
  rescue error
    rejected += 1
  begin
    PrimeBand.new([[1,3],[2,4]], [], 1)
  rescue error
    rejected += 1
  begin
    joined.minimum([[2,0],[2,1]])
  rescue error
    rejected += 1
  begin
    joined.minimum([[4,5]])
  rescue error
    rejected += 1
  begin
    joined.minimum([[2,-1]])
  rescue error
    rejected += 1
  raise "invalid input accepted" if rejected != 5
  << "Prime bands passed [tests] independent grid checks, all three log outcomes and the cyclotomic pair"

test_band()
