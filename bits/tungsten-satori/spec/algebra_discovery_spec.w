use ../lib/satori

-> algebra_session()
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  s.run_import("core")
  s

root = "bits/tungsten-satori/benchmarks/discovery/"
s = algebra_session()
replay = algebra_session()
binary = File.read(root + "algebras.sat").strip.split("\n\n")[0]
script = InvariantDiscovery.new(s, true).complete(binary + "\n\n" + binary.replace("binary", "v0"))
replay.run_source(script)
["binary.upper1", "binary.lower", "v0.lower"].each -> (name)
  proof = replay.theorems[name]
  if proof == nil || !proof.hyps.empty?() || !proof.concl.cl || auto_registration_error(proof.tags) != nil
    raise "missing composition certificate " + name
# Transport back through the chart gives two outputs on a single basis pair.
replay.run_source("+ check.square : binary.pair1 0 1 0 1 = -7 ∧ binary.pair2 0 1 0 1 = 4\n  constructor <;> simp only \[binary.pair1, binary.pair2] <;> ring")

# The product of basis axes 1 and 2 must land at 4, not their bitwise XOR.
weights = [Q_ONE, [2, 1], [3, 1], [5, 1], [6, 1], [10, 1], [15, 1], [30, 1]]
table = FormProduct.new(weights)
if !table.solve() || table.slots[1][2] != 4 || table.discrepancy() == nil
  raise "failed to learn the permuted multiplication grammar"
space = DerivationSpace.new(table, RingCtx.new("rat")).solve()
if space.free.size != 14 || space.pivots.size != 50 || space.bracket.size != 14
  raise "incorrect derivation space in dimension eight"
small = FormProduct.new(Array.new(4, Q_ONE))
if !small.solve() || DerivationSpace.new(small, RingCtx.new("real")).solve().free.size != 3
  raise "incorrect derivation space in dimension four"
if FormProduct.new(Array.new(3, Q_ONE)).solve() || FormProduct.new([Q_ONE, Q_ZERO]).solve()
  raise "accepted an impossible or degenerate table"

failure = ""
begin
  InvariantDiscovery.new(s, true).complete(File.read(root + "bad_algebras.sat"))
rescue err
  failure = err.to_s
if failure != "unsupported invariant: affineOrigin, nonlinear, offset, missing, tooWide"
  raise "incorrect algebra rejection: " + failure
if s.failures != 0 || replay.failures != 0
  raise "failed algebra replay"
<< "Multiplication support, composition bounds and derivation spaces passed"
