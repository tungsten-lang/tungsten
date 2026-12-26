use ../lib/satori

# Compare the projective matrix search with an independent scan of
# GL(2) through height four. Keep the sign of the second column and
# remove only a common scalar, including a factor shared by both columns.
matrices = RationalFrames.new(2)
actual = {}
4.times -> (i)
  record = -> (cols)
    v = []
    cols.each -> (col)
      2.times -> (j) v.push((col[j] || Q_ZERO)[0])
    if actual[v.to_s] || v.map(-> (a) a.abs).sum != i+1
      raise "repeated or misplaced rational basis"
    actual[v.to_s] = true
    false
  matrices.visit(i+1,record)
expected = 0
7.times -> (i)
  a = i-3
  7.times -> (j)
    b = j-3
    if (a == 0 ? b : a) <= 0
      next
    7.times -> (k)
      c = k-3
      7.times -> (l)
        d = l-3
        if a*d == b*c || a.abs+b.abs+c.abs+d.abs > 4 || int_gcd(int_gcd(a,b),int_gcd(c,d)) != 1
          next
        expected += 1
        if !actual[[a,b,c,d].to_s]
          raise "missing rational change of basis " + [a,b,c,d].to_s
if actual.size != expected
  raise "included a singular or nonprimitive matrix"

# Request a specific normalization of the zero weight. The primitive
# matrix diag(1,2,1) has height four. A canonical eigenspace basis
# need not supply this normalization.
small = ActionGrammar.new(3,RingCtx.new("rat"))
u = small.vars(3)
cross = poly_mul(u[0],u[2],small.ctx)
square = poly_mul(u[1],u[1],small.ctx)
source = cross.dup()
target = cross.dup()
poly_add_scaled!(source,square,[7,1])
poly_add_scaled!(target,square,[28,1])
match = -> (b) poly_key(b.poly) == poly_key(target)
scaled = RepresentationBasis.new(small,source,4).discover(match)
if scaled == nil || scaled.route != "frames" || scaled.system.kind != "A1"
  raise "failed to find an independently scaled weight basis"

# The polar form has two hyperbolic pairs and one zero-weight axis.
# Its stabilizer is already split in the input basis.
g = ActionGrammar.new(5,RingCtx.new("rat"))
x = g.vars(5)
form = {}
[[0,4,1],[1,3,2],[2,2,7]].each -> (term)
  p = poly_mul(x[term[0]],x[term[1]],g.ctx)
  poly_add_scaled!(form,p,[term[2],1])
first = RepresentationBasis.new(g,form).discover()
if first.route != "identity" || first.system.kind != "B2"
  raise "wrong initial weight basis"

# A Jacobi-compatible parity bracket still has a zero weight outside
# its torus. With only one copy no split output fits at height two.
single = GradedLieAlgebra.new(first.mod,first.system,g.ctx)
if single.build(1,nil,2) != nil || !single.search.tried.include?("1/moments")
  raise "premature acceptance of a nonsplit bracket"

# Disable the smaller support patterns to exercise the full two-copy
# kernel. The one-copy equations fail, then a direction in a kernel
# of dimension greater than one gives a split B3.
pair = GradedLieAlgebra.new(first.mod,first.system,g.ctx)
if pair.build(2,[:full],2) == nil || pair.fit.nullity <= 1 || pair.fit.direction == nil ||
    pair.fit.copies != 2 || pair.roots.kind != "B3" || pair.checks != 1330
  raise "lost an underdetermined two-copy extension"

# Force backtracking even after a valid basis. In dimension ten the
# height 1, 2 and 3 shells have sizes 10, 90 and 660. The quick probes
# are included exactly once. Equal rewritten forms share a failure.
scan = RepresentationBasis.new(g,form,3)
seen = {}
reject = -> (basis)
  key = poly_key(basis.poly)
  if seen[key]
    raise "retried an identical split form"
  seen[key] = true
  false
if scan.discover(reject) != nil || scan.probes != 760 || scan.exhausted ||
    scan.reused == 0 || scan.frames != seen.size || scan.frames <= 18
  raise "incomplete splitting direction search"

# Resume inside a route, with fresh coefficients and grading data.
chosen = nil
fit = -> (basis)
  model = GradedLieAlgebra.new(basis.mod,basis.system,g.ctx)
  chosen = model.build(1,nil,3)
  chosen != nil
winner = RepresentationBasis.new(g,form,3).discover(fit)
if winner == nil || winner.route != "directions" || winner.frames != 19 ||
    chosen.system != winner.system || chosen.roots.kind != "A3" || chosen.checks != 455 ||
    chosen.fit.adjoints[0][1] != Q_NEG_ONE
  raise "failed to resume from the winning basis"
<< "Split basis backtracking, global height coverage and two-copy fits passed"
