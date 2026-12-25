use ../lib/satori

-> exchange_session()
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  s.run_import("core")
  s

root = "bits/tungsten-satori/benchmarks/discovery/"
s = exchange_session()
replay = exchange_session()
# No imported exchange law or supplied bracket. Give the polynomial a
# name that would shadow an ordinary binder in the emitted proof.
plane = File.read(root + "raw_exchange.sat").split("\n\n")[0].replace("plane", "p")
script = ExchangeDiscovery.new(s).complete(plane)
if !script.starts_with?("import list\n") || script.include?("ordered_exchange") ||
    !script.include?("induction xs with r a xs ih r") || !script.include?("∀ r : p.Point")
  raise "missing accumulator generalization"
replay.run_source(script)
["reconstruct", "factor", "scale", "skew", "linear", "jacobi", "symmetry", "fixed", "inverse",
  "advance", "comm", "tail", "transport", "covariance", "invariant", "swap"].each -> (label)
  th = replay.theorems["p." + label]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
    raise "unchecked exchange law: " + label

# Different coordinates, an unused axis and a rational step size.
source = "-> shifted (x y z a b c d e f : ℝ) : ℝ := (0-3/2)*(b*f-c*e)*(y*(c+f)-z*(b+e))"
s.run_source(source)
model = ExchangeDiscovery.new(s).recover(s.k.defs["shifted"].concl.b)
if model == nil || model.scale != [-3, 2] || model.merge != [Q_ONE, Q_ONE] ||
    !poly_eq?(model.symmetry, model.bracket) || !poly_eq?(model.coefficient, poly_scale(model.bracket, [-3, 2])) ||
    model.jacobi != [Q_ONE, Q_NEG_ONE, Q_ONE]
  raise "failed to recover the independent relations"

# These contain an off-diagonal perturbation invisible at r=p, a
# non-alternating square, invalid degrees and an incomplete block.
parse_program(File.read(root + "bad_exchange.sat")).each -> (c)
  s.exec(c)
  if ExchangeDiscovery.new(s).recover(s.k.defs[c.name].concl.b) != nil
    raise "accepted unsupported input " + c.name

search = ProofDiscovery.new(s)
File.read(root + "brackets.sat").split("\n\n").each -> (src)
  name = src.split(" ")[1]
  if ["problem.orient_swap", "problem.rational_swap", "problem.degenerate_swap"].include?(name)
    result = search.complete(src)
    if !result.include?("  use fun ") || result.include?("  auto")
      raise "expected a bracket witness"
    replay.run_source(result)
    if replay.theorems[name] == nil || s.theorems[name] != nil
      raise "missing or leaked proof for " + name
if s.failures != 0 || replay.failures != 0
  raise "invalid exchange certificate"
<< "Polynomial exchange discovery and replay passed"
