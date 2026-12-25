use ../lib/satori

# An independent small example for both engines. Real symmetric 3x3
# matrices give a 14-dimensional module distinct from the CLI fixtures.
g = ActionGrammar.new(6,RingCtx.new("rat"))
product = HermitianJordan.new(OrthogonalBasis.new(FormProduct.new([Q_ONE])))
cubic = CubicInvariants.new(product,g).discover()
if InvariantGrammar.new(cubic,g).discover(3) != nil
  raise "lower-degree invariant should have failed"
layouts = ModuleSearch.new(cubic,g)
grammar = layouts.discover()
if layouts.tried != [2,12,14] || layouts.frontier.cost != 14 || ModuleSearch.new(cubic,g).discover(12) != nil
  raise "failed to compare self-dual sums"
if grammar == nil || grammar.degree != 4 || grammar.coeffs.size != 6 ||
    grammar.frontier.reused == 0 || grammar.attempts != [2,4,8,14]
  raise "missing shared grammar"
if grammar.moves.size != 8 || grammar.pairs.size != 8 || grammar.degrees != [3,-3,-1,1] ||
    grammar.selected[0].step != 2 || grammar.selected[1].grades != [-3,3,1,-1]
  raise "wrong symmetry search"
# Reweight the alternating form on the scalar plane. The contraction
# must change relative to scalar multiplication in the selected map.
twist = InvariantGrammar.new(cubic,g)
twist.omega[0][1] = [2,1]
twist.omega[1][0] = [-2,1]
if twist.discover() == nil
  raise "no invariant with rescaled pairing"
amplitudes = []
twist.selected.each_with_index -> (move,k)
  amplitude = move.values[2+6*k].values[0]
  amplitudes.push(amplitude)
  expected = poly_scale(grammar.selected[k].values[k],q_mul(amplitude,[1,2]))
  if poly_key(move.values[k]) != poly_key(expected)
    raise "symmetries did not adapt to a different pairing"
if q_mul(amplitudes[0],amplitudes[1]) != [2,1]
  raise "wrong relative normalization"
space = PolynomialStabilizer.new(grammar,g.ctx).solve().check_pairing()
sys = DerivationRoots.new(grammar,g.ctx,space).discover()
if sys.kind != "C3" || sys.roots.size != 18 || space.free.size != 21
  raise "unexpected stabilizer"
lie = GradedLieAlgebra.new(grammar,sys,g.ctx).build()
if ConstructionSearch.new(lie,grammar.n,lie.omega).discover(1,[:full]) != nil ||
    ConstructionSearch.new(lie,grammar.n,lie.omega).discover(2,[:none,:diagonal]) != nil
  raise "degenerate construction accepted"
if lie.square.parts.map(-> (part) part.size).sort != [1,21,84,90] ||
    lie.square.targets[:scalar].sign != -1 || lie.square.targets[:adjoint].sign != 1
  raise "wrong C3 tensor square"
grammar.omega.each_with_index -> (row,i)
  if poly_key(row) != poly_key(lie.omega[i])
    raise "failed to recover the invariant pairing from the action"
if lie == nil || lie.fit.basis.size != 3 || lie.fit.copies != 2 || lie.fit.width != 5 ||
    lie.search.frontier.cost != 7 || lie.search.tried.last != "2/0001+0100"
  raise "missing Jacobi fit"
graded = GradedRoots.new(lie).discover()
if graded.kind != "F4" || graded.roots.size != 48 || lie.n != 52 || lie.checks != 22100
  raise "unexpected grading"
axes = lie.gradings.fundamental(graded.simple)
if axes.map(-> (v) v.sort[-1]).sort != [2,2,3,4]
  raise "wrong fundamental depths"
# Reverse the basis to catch any dependence on the position of a copy,
# the order of auxiliary generators or the index of a torus element.
rev = []
lie.n.times -> (_) rev.push(Array.new(lie.n,nil))
last = lie.n-1
lie.table.each_with_index -> (row,i)
  row.each_with_index -> (term,j)
    if term != nil
      entry = {}
      term.each -> (k,q) entry[last-k] = q
      rev[last-i][last-j] = entry
fixed = []
lie.m.times -> (i) fixed.push(last-i)
degrees = BracketGradings.new(rev).relative(fixed)
if degrees != lie.degrees.reverse && degrees != lie.degrees.reverse.map(-> (v) -v)
  raise "grading lost under permutation"
# Preserve alternation and the grading but break the normalization
# of the sl2 triple. A Jacobi residual must survive.
i = lie.h+1
j = lie.h+2
lie.table[i][j][lie.h] = [2,1]
lie.table[j][i][lie.h] = [-2,1]
rejected = false
begin
  lie.verify()
rescue err
  rejected = err.to_s.starts_with?("grading: Jacobi failed")
if !rejected
  raise "bad coupling escaped verification"
<< "DETOUR symmetry and bracket search, C3, F4, gradings and Jacobi mutation passed"
