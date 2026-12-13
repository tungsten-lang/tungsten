use tungsten-arithmetic-geometry/arithmetic_geometry

-> check(label, ok)
  raise "failed [label]" if !ok

-> run_checks()
  edge = SharedIndex.new(4, [[0,0],[3,4],[3,4]])
  square = SharedIndex.new(2, [[0,0],[2,0],[0,2],[2,2],[1,1]])
  check("segment", edge.cost_bits == ~10.0)
  check("square", square.cost_bits == ~4.0)
  check("singleton", SharedIndex.new(2, [[1,2]]).cost_bits == ~0.0)
  check("internal", SharedIndex.cut_rank([edge], [[3,4],[0,0]]) == 1)
  check("interior cut", SharedIndex.cut_rank([edge,square], [[1,1]]) == 2)
  check("product", SharedIndex.cut_rank([edge,square], [[0,0]]) == 8)
  check("empty", SharedIndex.cut_rank([], []) == 1)
  check("sharp", SharedIndex.rank_floor(16, 0, 1, 16) == 15)
  check("floor", SharedIndex.rank_floor(7, 1, 1, 10) == 5)
  check("saturate", SharedIndex.rank_floor(16, 100, 1, 2) == 0)
  check("big rank", SharedIndex.rank_floor(2 ** 80, 1, 1, 8) == 2 ** 79)
  check("lattice wins", SharedIndex.robust_rank(16, 0, 1, 1, 4) == 15)
  check("kernel loss", SharedIndex.robust_rank(100, 1, 1, 3, 4) == 10)
  check("large q", SharedIndex.robust_rank(100, 1, 4, 3, 4) == 31)
  check("zero error", SharedIndex.robust_rank(100, 9, 4, 0, 7) == 100)
  check("unit", AbcTriple.radical(1) == 1)
  triple = AbcTriple.new(1, 8)
  check("radical", triple.radical == 6)
  check("exact", triple.score(1, 4) == Rational.new(27, 32))
  check("large score", AbcTriple.new(3,125).score(1,10) == Rational.new(2 ** 59, 15 ** 11))
  check("first", AbcTriple.maximizers(2, 1, 5)[0].c == 2)
  best = AbcTriple.maximizers(9, 0, 1)
  check("inclusive cutoff", best.size == 1 && best[0].c == 9)
  hits = AbcTriple.hits(1000)
  sum_c = 0
  hits.each -> (t)
    check("hit", t.a < t.b && t.radical < t.c && t.c <= 1000)
    sum_c += t.c
  check("all hits", hits.size == 31 && sum_c == 12523)
  mat = IntegerVandermonde.new([0,1,2,3,4,5,6,7,8])
  check("consecutive", mat.divisor == 5056584744960000 && mat.normalized == 1)
  check("prime powers", mat.collisions(2) == 16 && mat.divisor_valuation(2) == 23)
  check("negative", IntegerVandermonde.new([2,0,5]).normalized == -15)
  wide = IntegerVandermonde.new([-5,-4,-3,-2,-1,0,2,4,5])
  check("wide determinant", wide.determinant == "9556945167974400000".to_i && wide.normalized == 1890)
  check("wide reconstruction", (wide.normalized ## int) * (wide.divisor ## int) == wide.determinant)
  check("one", IntegerVandermonde.new([-1]).divisor == 1)
  check("words", HoffmanWords.count(0) == 1 && HoffmanWords.count(1) == 0 && HoffmanWords.count(12) == 12)
  values = [1, 0, 1]
  n = 3
  while n <= 256
    values.push((values[n - 2] ## int) + (values[n - 3] ## int))
    check("jump [n]", HoffmanWords.count(n) == values[n])
    n += 1
  check("two", !PadicExponential.in_disk?(2, 2) && PadicExponential.in_disk?(2, 4))
  check("disk", PadicExponential.in_disk?(3, Rational.new(3,2)) && !PadicExponential.in_disk?(3, Rational.new(1,3)))
  check("zero", PadicExponential.in_disk?(2, 0))

  rejected = 0
  begin
    AbcTriple.new(6, 9)
  rescue error
    rejected += 1
  begin
    SharedIndex.rank_floor(16, 0, 1, 1)
  rescue error
    rejected += 1
  begin
    IntegerVandermonde.new([2,0,2])
  rescue error
    rejected += 1
  begin
    mat.divisor_valuation(4)
  rescue error
    rejected += 1
  check("preconditions", rejected == 4)
  << "Arithmetic geometry checks passed"

run_checks()
