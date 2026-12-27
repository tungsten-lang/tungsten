use ../lib/satori

# Interpreted, these searches need the collector to stay under 2 GB.
GC.enable()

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

# Enumerate all matrices without pruning, then compare the actual
# transformed polynomials with the representatives of sign orbits.
signs = FormSigns.new(small,source,scaled.original.free)
perms = FormPermutations.new(small,source,scaled.original)
if perms.maps != [[2,1,0]]
  raise "incorrect permutation group of xz + 7y²"
counts = []
images = []
reduced = RationalFrames.new(3,signs,perms)
[RationalFrames.new(3),RationalFrames.new(3,signs),reduced].each -> (stream)
  forms = {}
  count = 0
  collect = -> (cols)
    value = RationalBasis.new(cols).transport(small,source)
    forms[poly_key(value)] = true
    count += 1
    false
  stream.visit(3,collect)
  stream.visit(4,collect)
  counts.push(count)
  images.push(forms.keys.sort)
if images[0] != images[1] || counts[0] != 2*counts[1] || scaled.skipped == 0
  raise "incorrect sign symmetry reduction"
if images[0] != images[2] || counts[2] >= counts[1] || reduced.permuted == 0
  raise "lost a polynomial under permutation reduction"

# Rotation preserves x²y+y²z+z²x but no transposition does. Retain
# the exponents and coefficients when comparing monomial images.
cycle_form = {}
3.times -> (i)
  p = poly_mul(poly_mul(u[i],u[i],small.ctx),u[(i+1)%3],small.ctx)
  poly_add_scaled!(cycle_form,p,Q_ONE)
rotations = FormPermutations.new(small,cycle_form)
if rotations.maps != [[1,2,0],[2,0,1]]
  raise "missed a cyclic symmetry or invented a reflection"
cycle_form[cycle_form.keys[0]] = [2,1]
if !FormPermutations.new(small,cycle_form).maps.empty?()
  raise "ignored a broken coefficient symmetry"

# Independently diagonalize every direction. Only nonsplit matrices
# may fail the trace test. Split status is constant within each orbit.
orbits = {}
failed = {}
directions = RationalDirections.new(3)
compare = -> (v)
  split = RationalSpectrum.new(scaled.element(v)).basis() != nil
  if split && perms.failed?(v,signs,failed)
    raise "rejected a splitting direction via permutation"
  if !split
    failed[signs.orbit(v) || poly_key(v)] = true
  if split && !scaled.trace.positive?(v)
    raise "pruned a split symmetry"
  key = signs.orbit(v)
  if key != nil
    if orbits[key] != nil && orbits[key] != split
      raise "conflated different splitting behavior"
    orbits[key] = split
  false
5.times -> (i) directions.visit(i+1,compare)
if orbits.empty?()
  raise "expected nontrivial sign orbits"

# Independent of projection discovery, the cross product gives an
# equivariant alternating map in dimension three.
tensor = TensorSquare.new(scaled.system,small.ctx)
if BilinearMapKernel.new(tensor,3,false).full?() || BilinearMapKernel.new(tensor,3,true).full?()
  raise "excluded the alternating map of the adjoint representation"

# On a positive definite metric, prove the obstruction before any
# eigenvalue tests, even with a large explicit height.
round = {}
u.each -> (v) poly_add_scaled!(round,poly_mul(v,v,small.ctx),Q_ONE)
compact = RepresentationBasis.new(small,round,10)
if compact.trace.squares.size != 3 || compact.discover() != nil || compact.probes != 0 || compact.frames != 0
  raise "missed a negative definite trace obstruction"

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

# The extra zero weight acts on a double weight space. Requiring a
# rational split recovers 2/7 even when the height box has only zero.
single = GradedLieAlgebra.new(first.mod,first.system,g.ctx)
if single.build(1,nil,1) == nil || single.roots.kind != "A3" ||
    single.fit.adjoints[0][1] != [2,7] || single.checks != 455
  raise "missed the rational square class"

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
if scan.spectra+scan.pruned+scan.symmetric+scan.permuted != scan.probes || scan.spectra >= 264 ||
    scan.pruned == 0 || scan.symmetric == 0 || scan.permuted == 0
  raise "expected trace and symmetry pruning"

# Impose the fixed coefficient -1 to force the search to resume
# inside a route even though a free coefficient now succeeds at once.
chosen = nil
fit_one_copy = -> (basis)
  model = GradedLieAlgebra.new(basis.mod,basis.system,g.ctx)
  if !model.projections()
    return false
  p = model.square.channels[:adjoint][0]
  job = VectorConstruction.new(nil,p).combine([],[[p,Q_NEG_ONE]],1)
  if model.realize(job)
    chosen = model
    true
  else
    false
winner = RepresentationBasis.new(g,form,3).discover(fit_one_copy)
if winner == nil || winner.route != "directions" || winner.frames != 19 ||
    chosen.system != winner.system || chosen.roots.kind != "A3" || chosen.checks != 455
  raise "failed to resume from the winning basis"
# Replay both kinds of obstruction. The five-variable form above must
# never yield a one-copy obstruction.
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
negative = InvariantDiscovery.new(s,false,:obstruction,nil,1)
script = negative.complete("-> circle (x y : ℚ) : ℚ := x^2+y^2")
if s.theorems["circleObstruction.noSplit"] == nil || !script.include?("circleObstruction.nonpositive")
  raise "missing split obstruction"
dir = "bits/tungsten-satori/benchmarks/discovery/"
negative.complete(File.read(dir+"tensor_cubic.sat"))
if s.theorems["discStab.noVector"] == nil || s.theorems["discStab.noAdjoint"] == nil || s.failures != 0
  raise "missing one-copy obstruction"
declined = false
begin
  negative.complete(File.read(dir+"tensor_deepframe.sat"))
rescue err
  declined = err.to_s == "no single-copy obstruction: deepframe"
if !declined
  raise "excluded a soluble one-copy extension"
<< "Split basis backtracking, symmetry pruning, obstruction proofs and two-copy fits passed"
