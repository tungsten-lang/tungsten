use ../lib/satori

-> invariant_session()
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  s.run_import("core")
  s

root = "bits/tungsten-satori/benchmarks/discovery/"
s = invariant_session()
replay = invariant_session()
inputs = File.read(root + "invariants.sat").strip.split("\n\n")
small = []
inputs.each -> (src)
  if ["sphere", "choice", "isotropic"].include?(src.split(" ")[1])
    # Force a collision with the usual first state binder.
    small.push(src.replace("isotropic", "x1"))
script = InvariantDiscovery.new(s).complete(small.join("\n\n"))
if !script.include?("-- choice invariant 2 -> 2") || !script.include?("-- sphere invariant 3 -> 4") ||
    script.include?("+ sphere.isometry") || script.include?("+ choice.spill")
  raise "wrong algebra or invalid transport through a projection"
replay.run_source(script)
["sphere.spill", "sphere.compose", "sphere.assoc4", "choice.isometry", "x1.recover2"].each -> (name)
  proof = replay.theorems[name]
  if proof == nil || !proof.hyps.empty?() || !proof.concl.cl || auto_registration_error(proof.tags) != nil
    raise "missing invariant certificate " + name
replay.run_source("+ check.fourth (x y z a b c : ℝ) : sphere.mul4 x y z 0 a b c 0 = y*c-z*b\n  simp only \[sphere.mul4] <;> ring")

# Completing x first would require two slots with square class 2,
# plus a separate unit. Search must choose the y pivot instead.
g = ActionGrammar.new(2)
ctx = g.ctx
p = {ctx.intern_mono([1, 2]) => [2, 1], ctx.intern_mono([1, 1, 2, 1]) => [2, 1],
     ctx.intern_mono([2, 2]) => Q_ONE}
search = FormSearch.new(g)
chart = search.discover(p)
if chart.pivots[0].axis != 2 || chart.algebra.n != 2 || search.frontier.probes < 4
  raise "failed to compare pivot orders"

# Check the recursive chart and recover a mixed pivot after a square
# has been removed. The full eight-dimensional proofs run in the CLI lane.
inputs.each -> (src)
  name = src.split(" ")[1]
  if ["hidden", "buried"].include?(name)
    s.run_source(src)
    found = InvariantDiscovery.new(s).infer(name, s.k.defs[name].concl.b)
    if found == nil || !found.include?("+ " + name + ".spill")
      raise "incomplete lifted chart"
    if name == "hidden" && !found.include?("(hidden.encode2 x1 x2 x3)^2")
      raise "failed to reuse the inferred inner coordinate"

table = FormProduct.new([Q_ONE, Q_ONE, Q_ONE, Q_ONE, [2, 1], [2, 1], [2, 1], [2, 1]])
if !table.solve() || table.discrepancy() != [1, 2, 4, 7, [-2, 1]]
  raise "expected a concrete associativity failure"
if FormProduct.new([Q_ONE, Q_ONE, Q_ONE, [2, 1]]).solve()
  raise "accepted an incompatible norm in dimension four"

failure = ""
begin
  InvariantDiscovery.new(s).complete(File.read(root + "bad_invariants.sat"))
rescue err
  failure = err.to_s
if failure != "unsupported invariant: offset, degenerate, quartic, radical, tooWide, ratio, excess, unary, wrong"
  raise "incorrect invariant rejection: " + failure

finder = ProofDiscovery.new(s)
File.read(root + "lifts.sat").strip.split("\n\n").each -> (src)
  name = src.split(" ")[1]
  if ["problem.form_opposite", "problem.form_shear"].include?(name)
    proof = finder.complete(src)
    replay.run_source(proof)
    if !proof.include?("  use fun ") || s.theorems[name] != nil || replay.theorems[name] == nil
      raise "missing composition witness " + name
if s.failures != 0 || replay.failures != 0
  raise "failed invariant replay"
<< "Recursive norm representations, algebra lifts and replay passed"
