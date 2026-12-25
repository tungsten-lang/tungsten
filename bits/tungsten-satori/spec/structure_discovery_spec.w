use ../lib/satori

-> action_session()
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  s.run_import("core")
  s

root = "bits/tungsten-satori/benchmarks/discovery/"
s = action_session()
replay = action_session()
# The two shears differ only in the quadratic correction. In the
# uncorrected case, projecting away the new generator loses a*b.
inputs = File.read(root + "actions.sat").strip.split("\n\n")
chosen = []
inputs.each -> (src)
  if src.starts_with?("-> glide.") || src.starts_with?("-> flow.") || src.starts_with?("-> slant.")
    chosen.push(src)
proof = StructureDiscovery.new(s).complete(chosen.join("\n\n"))
replay.run_source(proof)
["glide.compose2", "glide.cancel2", "flow.assoc1", "slant.normMul1", "slant.distRight2"].each -> (name)
  th = replay.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
    raise "missing action proof " + name
if !proof.include?("DETOUR logarithm, dimension 2") || !proof.include?("DETOUR parameters, dimension 1") ||
    !proof.include?("DETOUR translated, dimension 2") || proof.include?("+ slant.undo")
  raise "incorrect structure selection"
replay.run_source("+ check.log (a : ℝ) : glide.encode2 a = -a^2/2\n  simp only \[glide.encode2] <;> ring")
replay.run_source("+ check.norm (x y : ℝ) : slant.norm1 x y = x^2+(3*y-x)^2\n  simp only \[slant.norm1] <;> ring")

# A diagonal logarithm also exists here. It agrees on repeated arguments,
# but fails on two different arguments. Check both failed cheap routes.
g = ActionGrammar.new(2)
["-> u.x (a x y : ℝ) : ℝ := x+a", "-> u.y (b v w : ℝ) : ℝ := w+b*v^2"].each -> (src)
  s.run_source(src)
  name = src.split(" ")[1]
  if !g.read(s.k.defs[name].concl.b)
    raise "failed to read action"
model = g.close()
race = ActionSearch.new(model)
best = race.select()
if g.initial != 1 || g.basis.size != 3 || best.route != "closure" || best.commute?() ||
    best.inverse() == nil || !race.rejected.include?("parameters.composition") ||
    !race.rejected.include?("logarithm.composition")
  raise "expected cancellation of both lossy reductions"

# The third generator of the cascade first appears after recomposing
# the newly expanded grammar. No template supplies its cubic coefficient.
cascade = ActionGrammar.new(3)
inputs.each -> (src)
  if src.starts_with?("-> cascade.")
    parse_program(src).each -> (cmd)
      s.exec(cmd)
      if !cascade.read(s.k.defs[cmd.name].concl.b)
        raise "missing cascade component"
chosen_model = ActionSearch.new(cascade.close()).select()
if cascade.rounds != 3 || chosen_model.route != "logarithm" ||
    chosen_model.seed[2] != {cascade.ctx.intern_mono([1, 3]) => [1, 3]}
  raise "failed to close and linearize the cascade"

msg = ""
begin
  StructureDiscovery.new(s).complete(File.read(root + "bad_actions.sat"))
rescue err
  msg = err.to_s
if msg != "unsupported action: unbounded, wide, pole, inert, missing, mixed, excess, degree, wrong"
  raise "unexpected rejection: " + msg

search = ProofDiscovery.new(s)
File.read(root + "composition.sat").strip.split("\n\n").each -> (src)
  if src.starts_with?("+ problem.chain_mixed") || src.starts_with?("+ problem.chain_cubic")
    script = search.complete(src)
    replay.run_source(script)
    name = src.split(" ")[1]
    if !script.include?("  use fun ") || replay.theorems[name] == nil || s.theorems[name] != nil
      raise "failed to synthesize simultaneous witnesses"
if s.failures != 0 || replay.failures != 0
  raise "failed action replay"
<< "Polynomial grammar discovery, structure selection and composition replay passed"
