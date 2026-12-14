use ../lib/dyadic_loss

-> run()
  n = 0
  b = 0
  while b <= 5
    q = 1
    while q <= 24
      test = DyadicLoss.new(b,q)
      raise "chain" if !test.verifies?(test.witness())
      r = test.dimension
      if test.rank_floor(r,test.threshold - 1) != r || test.rank_floor(r,test.threshold) >= r
        raise "loss boundary"
      n += 1
      q += 1
    b += 1
  t = DyadicLoss.new(2,5)
  if t.dimension != 4 || t.squared_error() != Rational.new(3,16) || t.rank_floor(20,11) != 16
    raise "fractional error"
  bad = t.witness()
  bad[1][0][2] = 63
  raise "invalid G" if t.verifies?(bad)
  bad = t.witness()
  bad[2][0] = 0
  raise "bad kernel" if t.verifies?(bad)
  bad = t.witness()
  bad[0].push([0,1,1])
  raise "repeated coordinate" if t.verifies?(bad)
  big = DyadicLoss.new(12,97)
  raise "large kernel" if !big.verifies?(big.witness())
  << "Verified [n] dyadic loss boundaries and a closing entry of 2^108"
run()
