# Exact finite envelope. A row is (smaller summand, larger summand, c, radical).
use tungsten-arithmetic-geometry/arithmetic_geometry

-> beats(x, y, p, q)
  lhs = ((x[2] ** q) ## int) * (y[3] ** (p + q))
  rhs = ((y[2] ** q) ## int) * (x[3] ** (p + q))
  lhs > rhs

-> certify()
  winners = [[1,1,2,2], [1,4374,4375,210], [343,59049,59392,1218], [121,255879,256000,4290]]
  # A non-winner between adjacent radicals must lose to both at one
  # rational exponent. On either side it loses to at least one by monotonicity.
  splits = [[3,5],[1,2],[1,6]]
  seen = [1,0,0,0]
  hits = AbcTriple.hits(1000000)
  total = 0 ## int
  hits.each -> (t)
    total += t.c
    r = t.radical
    row = [t.a, t.b, t.c, r]
    << "[t.a] [t.b] [t.c] [r]"
    raise "non-hit" if r >= t.c
    j = 0
    while j < 3 && r >= winners[j + 1][3]
      j += 1
    lower = winners[j]
    if r == lower[3] && t.c == lower[2]
      raise "unlisted tie" if t.a != lower[0] || t.b != lower[1]
      seen[j] += 1
    elsif j == 3 || r == lower[3]
      raise "endpoint does not dominate [row]" if !beats(lower, row, 0, 1)
    else
      p = splits[j][0]
      q = splits[j][1]
      if !beats(lower, row, p, q) || !beats(winners[j + 1], row, p, q)
        raise "missing comparison [row]"
  j = 0
  while j < 4
    raise "witness count" if seen[j] != 1
    j += 1
  # Locate the three adjacent crossings in disjoint intervals without logs.
  cuts = [[3,5,2,3], [2,5,1,2], [1,7,1,6]]
  j = 0
  while j < 3
    s = cuts[j]
    if !beats(winners[j + 1], winners[j], s[0], s[1]) || !beats(winners[j], winners[j + 1], s[2], s[3])
      raise "crossings out of order"
    j += 1
  raise "hit regression" if hits.size != 1269 || total != 391980551
  << "Certified four winners through c=1000000, [hits.size] strict hits, sum(c)=[total]"

certify()
