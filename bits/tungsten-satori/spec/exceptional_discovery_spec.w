use ../lib/satori

# An independent small example for both engines. Real symmetric 3x3
# matrices give a 14-dimensional module instead of either CLI fixture.
g = ActionGrammar.new(6,RingCtx.new("rat"))
product = HermitianJordan.new(OrthogonalBasis.new(FormProduct.new([Q_ONE])))
cubic = CubicInvariants.new(product,g).discover()
if InvariantGrammar.new(cubic,g).discover(3) != nil
  raise "lower-degree invariant should have failed"
grammar = InvariantGrammar.new(cubic,g).discover()
if grammar == nil || grammar.degree != 4 || grammar.coeffs.size != 6 ||
    grammar.frontier.reused == 0 || grammar.attempts != [2,4,8,14]
  raise "missing shared grammar"
space = PolynomialStabilizer.new(grammar,g.ctx).solve().check_pairing()
sys = DerivationRoots.new(grammar,g.ctx,space).discover()
if sys.kind != "C3" || sys.roots.size != 18 || space.free.size != 21
  raise "unexpected stabilizer"
lie = GradedLieAlgebra.new(grammar,sys,g.ctx).build()
graded = GradedRoots.new(lie).discover()
if graded.kind != "F4" || graded.roots.size != 48 || lie.n != 52 || lie.checks != 22100
  raise "unexpected grading"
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
<< "DETOUR invariant, C3, F4 and Jacobi mutation passed"
