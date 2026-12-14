use ../lib/prime_band

-> run()
  band = PrimeBand.new([[1,31]], [[1,Rational.new(101,100)]], 7)
  tables = [[],band.s3_masses(1),band.s3_masses(2),band.s3_masses(3)]
  if tables[1].size != 5 || tables[2].size != 22 || tables[3].size != 17
    raise "incorrect class counts"
  sizes = [0,1,3,2]
  indices = [0,0,0,0]
  p = 2
  while p <= 217
    if p.prime?
      order = PrimeBand.s3_order(p)
      if p <= 3
        raise "ramification" if order != 0
      else
        x = 0
        roots = 0
        while x < p
          roots += 1 if (x * x * x) % p == 2
          x += 1
        raise "incorrect factor type" if [3,2,0,1][roots] != order
        if p >= 7
          pair = tables[order][indices[order]]
          if pair[0] != p || pair[1] * sizes[order] != 1
            raise "mass normalization"
          indices[order] += 1
    p += 1
  tol = Rational.new(1,1000)
  gap = Rational.new(1,100)
  order = 1
  while order <= 3
    result = band.s3_excess(order,31,gap,tol)
    wanted = order == 3 ? "above" : "below"
    raise "wrong class [order]" if result[0] != wanted
    order += 1

  # Separate pointwise witnesses cannot be used as a single uniform table.
  split = PrimeBand.new([[1,2]], [[1,2]], 8)
  if split.minimum([[7,1]])[0] != 0 || split.minimum([[11,1]])[0] != 0 || split.minimum([[7,1],[11,1]])[0] != 1
    raise "mixed witnesses"
  rejected = 0
  begin
    band.s3_excess(1,7,gap,tol)
  rescue error
    rejected += 1
  begin
    PrimeBand.s3_order(25)
  rescue error
    rejected += 1
  raise "bad input accepted" if rejected != 2
  << "S3 verified 44 primes, three classes, and the fixed-witness counterexample"

run()
