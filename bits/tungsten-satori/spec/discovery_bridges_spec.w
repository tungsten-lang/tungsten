use ../lib/satori

# Search and replay share the specifications but no proof state.
-> bridge_session()
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  s.run_import("core")
  s.run_source("-> turned (f : β → α → γ) (x : α) (y : β) : γ := f y x\n" +
    "+ turned.eval (f : β → α → γ) (x : α) (y : β) : turned f x y = f y x := by rfl\n")
  if s.failures != 0
    raise "failed to initialize operation test"
  s

s = bridge_session()
replay = bridge_session()
search = ProofDiscovery.new(s)
root = "bits/tungsten-satori/benchmarks/discovery/"
fixtures = {}
["bridges", "physics", "symmetry", "controls"].each -> (file)
  File.read(root + file + ".sat").split("\n\n").each -> (p)
    if p.starts_with?("+ ")
      fixtures[p.split(" ")[1]] = p.strip

# No input point specifies the scale. Both signs of its square root work.
fixtures["problem.rational_root"] = "+ problem.rational_root : ∃ f g : ℚ → ℚ → ℚ, " +
  "(∀ x y : ℚ, 9*(f x y)^2 = 49*x^2) ∧ (∀ x y : ℚ, g x y = y)"
# Eliminating the leading entry of the first equation from the second
# leaves two free entries. The original second row still fixes f 1 0.
fixtures["problem.late_pivot"] = "+ problem.late_pivot : ∃ f g : ℚ → ℚ → ℚ, " +
  "f 1 1 + g 1 0 = 1 ∧ f 1 0 = 7/3 ∧ (∀ x y u v : ℚ, f x y*g u v-g x y*f u v=x*v-y*u)"
fixtures["problem.operation"] = "+ problem.operation (op : β → α → γ) : " +
  "∃ k : β → α → γ, ∀ x : α, ∀ y : β, turned op x y = k y x"

# The first candidate for hidden_filter lacks good a. In hidden_path
# the same variable has to be recovered from both sides of the join.
expected = {
  "rational_root" => "7/3)*x",
  "operation" => "use op",
  "late_pivot" => "(7/3)*x",
  "hidden_composite" => "apply finish (h (g (f a)))",
  "hidden_join" => "use pair (f a) (g b)",
  "hidden_path" => "apply transit (src) (next (next src)) (dst)",
  "hidden_filter" => "use f b",
  "hidden_refutation" => "apply close (g (f a))",
  "bridge_family" => "use fun a => g (f a)",
  "bridge_pair" => "use fun a => fun b => project (join a b)",
  "centered_turn" => "use fun x y => (-1)*y + (1)",
  "cyclic_cubic" => "use fun x y z => y",
  "split_boost" => "use fun x y => (5/4)*x + (3/4)*y",
  "oscillator_generator" => "use fun x y => (-9/4)*y",
  "exchange_four_space" => "use fun x y z w v u s t =>"
}
expected.each -> (label, step)
  name = "problem." + label
  proof = search.complete(fixtures[name])
  if !proof.include?(step) || proof.include?("  auto")
    raise "unexpected search result: " + proof
  replay.run_source(proof)
  th = replay.theorems[name]
  if th == nil || !th.hyps.empty?() || auto_registration_error(th.tags) != nil || s.theorems[name] != nil
    raise "invalid or leaked proof: " + name

# A proposal with an unprovable guard must never become a premise,
# even in a later search sharing the predicates' names and types.
controls = ["disjoint_bridges", "circular_bridge", "missing_family_guard",
  "bad_shift", "bad_orientation", "bad_generator", "dependent_four_space"]
controls.each -> (label)
  name = "reject." + label
  failure = ""
  begin
    search.complete(fixtures[name])
  rescue err
    failure = err.to_s
  if failure != "open goals: " + name
    raise "unexpected control outcome for " + name + " " + failure
<< "Bridge inference, rational symmetries and exchange passed"
