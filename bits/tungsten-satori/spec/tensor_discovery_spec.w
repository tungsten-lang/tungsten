use ../lib/satori

# Scaled and permuted hyperbolic pairs. No pairing, Lie algebra or
# grading is provided to the tensor square or the construction search.
g = ActionGrammar.new(6,RingCtx.new("rat"))
x = g.vars(6)
form = {}
[[1,3,2],[2,5,-3],[0,4,5]].each -> (entry)
  poly_add_scaled!(form,poly_mul(x[entry[0]],x[entry[1]],g.ctx),[entry[2],1])
mod = PolynomialModule.new(g,form)
space = PolynomialStabilizer.new(mod,g.ctx).solve()
roots = DerivationRoots.new(mod,g.ctx,space).discover()
lie = GradedLieAlgebra.new(mod,roots,g.ctx).build()
if lie == nil || roots.kind != "A3" || lie.n != 21 || lie.checks != 1330 ||
    GradedRoots.new(lie).discover().kind != "B3"
  raise "failed to extend the orthogonal action"
square = lie.square
if square.rank != 36 || square.parts.map(-> (v) v.size).sort != [1,15,20] ||
    square.targets[:adjoint].sign != -1 || square.targets[:scalar].sign != 1
  raise "wrong decomposition of the ordered square"
if lie.fit.copies != 1 || lie.fit.width != 1 || lie.fit.rules.size != 1 ||
    lie.fit.rules[0].target != :adjoint || lie.fit.rules[0].sign != 1 ||
    !lie.fit.basis.empty?() || lie.search.frontier.cost != 2
  raise "expected just the alternating adjoint projection"
if lie.period != 2 || lie.degrees != Array.new(15,0)+Array.new(6,1)
  raise "expected a parity grading"
# Preserve exchange symmetry while breaking equivariance.
square.maps[:scalar][0][0] = Q_ONE
rejected = false
begin
  square.verify()
rescue err
  rejected = err.to_s.starts_with?("form: nonequivariant")
if !rejected
  raise "a spurious invariant passed the generator checks"

# The same command can start from the discriminant of a cubic. The
# adjoint occurs in the opposite exchange sector on this representation.
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
src = File.read("bits/tungsten-satori/benchmarks/discovery/tensor_cubic.sat")
script = InvariantDiscovery.new(s,false,:extension).complete(src)
if !script.include?("roots 12 type G2") || !script.include?("production adjoint exchange -1") ||
    !script.include?("production scalar exchange 1") || s.theorems["discGrade.jacobi14"] == nil ||
    s.theorems["discStab.seed4Highest"] == nil || s.failures != 0
  raise "failed to certify the cubic extension"
<< "Tensor decomposition, equivariant projections, parity and G2 replay passed"
