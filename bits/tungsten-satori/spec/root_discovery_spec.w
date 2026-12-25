use ../lib/satori

-> split_example(d)
  weights = Array.new(d/2, Q_ONE) + Array.new(d/2, Q_NEG_ONE)
  table = FormProduct.new(weights)
  if !table.solve()
    raise "missing composition"
  SplitBasis.new(table).build()

-> check_diagram(algebra, kind, dim, rank, count)
  sys = DerivationRoots.new(algebra, RingCtx.new("rat")).discover()
  if sys.kind != kind || sys.space.free.size != dim || sys.diagonal.size != rank ||
      sys.simple.size != rank || sys.roots.size != count || sys.reflections.size != rank
    raise "wrong root system: " + sys.kind
  sys.reflections.each_with_index -> (mapping, i)
    k = sys.simple[i]
    if mapping[k] != sys.opposite[i][0] || mapping.size != count
      raise "bad reflection"

# The split binary base has a trivial derivation space. Its idempotents
# still give a useful input for the larger exceptional construction.
binary = split_example(2)
if binary == nil || !DerivationSpace.new(binary,RingCtx.new("rat")).solve().free.empty?()
  raise "wrong binary derivations"
nonsplit = FormProduct.new([Q_ONE,[-2,1]])
if !nonsplit.solve() || SplitBasis.new(nonsplit).build() != nil
  raise "a rational nonsquare cannot split the binary norm"

quat = split_example(4)
check_diagram(quat, "A1", 3, 1, 2)
check_diagram(HermitianJordan.new(quat), "C3", 21, 3, 18)
check_diagram(split_example(8), "G2", 14, 2, 12)
# The full 729-column Albert calculation runs in the release benchmark.
compact = FormProduct.new(Array.new(8, Q_ONE))
if !compact.solve() || SplitBasis.new(compact).build() != nil
  raise "a definite norm has no real split basis"

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
src = File.read("bits/tungsten-satori/benchmarks/discovery/hyperbolic.sat").strip.split("\n\n")[0]
proof = ProofDiscovery.new(s).complete(src)
if !proof.include?("  use fun ")
  raise "no hyperbolic coordinate witnesses"
s.run_source(proof)
if s.theorems["problem.split_quat"] == nil || s.failures != 0
  raise "failed to replay split coordinates"
<< "Split basis, derivation roots, diagrams and hyperbolic witnesses passed"
