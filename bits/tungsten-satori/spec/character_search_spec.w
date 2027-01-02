use ../lib/satori

# The two adjoint summands must have independent highest vectors.
a = highest_cartan("A2",2)
cg = HighestTensor.new(a,[1,1],[1,1],64)
if cg.starts != [0,27,37,47,55,63,64] || cg.basis.inverse.size != 64 ||
   cg.blocks.count(-> (c) c.model.weights[0] == [1,1]) != 2
  raise "incorrect repeated summands in the adjoint square"
unit = HighestTensor.new(a,[0,0],[0,0],2)
if unit.starts != [0,1] || !unit.emit().include?("cg.idempotent")
  raise "trivial tensor product lost its projector"

# The two copies of the zero weight in A2 each receive half the
# trace from the highest root string.
adj = cg.blocks[3].model
trace = CasimirTrace.new(a,adj.weights)
if trace.roots.size != 3 || trace.flows[2][0] != {3 => Q_ONE,4 => Q_ONE}
  raise "unbalanced repeated-weight trace"
g = highest_cartan("G2",2)
short = CasimirTrace.new(g,HighestCertificate.new(g,[0,1],7).model.weights)
if short.roots.size != 6 || short.dual[1][1] != [1,3] || short.metric[0][1] != short.metric[1][0]
  raise "wrong root lengths or nonsymmetric weight metric"

s = Session.new(".")
s.quiet = true
s.in_subbuild = true
s.k.audit = true
s.run_import("core")
search = ProofDiscovery.new(s)
input = File.read("bits/tungsten-satori/benchmarks/discovery/conservation.sat")
proof = search.complete(input)
if search.lemma_refinements < 7 || proof.split("    induction ").size < 9
  raise "expected counterexample refinement and multiple independent lemmas"
check_discovery_script(s,proof)
<< "character search ok"
