use tungsten-arithmetic-geometry/periodic_cover

-> test_cover()
  checks = 0
  i = 1
  while i <= 16
    j = 1
    while j <= 8
      grid = LogPeriodCover.new(Rational.new(i,3), Rational.new(j,8))
      raise "count is not minimal" if !grid.minimal?
      k = 0
      while k <= 4 * grid.count
        x = Rational.new(k,2) * grid.mesh
        shift = (k * 5) % 7
        hit = grid.locate(x, shift)
        y = grid.center(hit[0], shift) + Rational.new(hit[1]) * grid.period
        raise "gap at edge or midpoint" if (x - y).abs > grid.radius
        checks += 1
        k += 1
      j += 1
    i += 1

  # Worst-case log period 2*m², r=1/4000. The old choice was m³.
  m = 1000000
  example = LogPeriodCover.new(2 * m * m, Rational.new(1,4000))
  raise "count" if example.count != 4000000000000000
  edge = example.locate(2 * m * m, 31)
  raise "period wrap" if edge[0] != 0 || edge[1] != 32
  # Do not materialize grids. The period count can exceed the machine word.
  big = LogPeriodCover.new(2 ** 80, Rational.new(1,2))
  raise "large period" if big.count != 2 ** 80 || !big.minimal?
  rejected = 0
  begin
    LogPeriodCover.new(2,0)
  rescue error
    rejected += 1
  begin
    example.locate(-1)
  rescue error
    rejected += 1
  begin
    example.center(example.count)
  rescue error
    rejected += 1
  raise "bad grid accepted" if rejected != 3
  << "Periodic cover passed [checks] checks, m=1000000 needs [example.count] cells"

test_cover()
