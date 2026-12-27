use ../lib/satori

# Exercise statement-only discovery and verify its emitted terms. No
# earlier solution is made available to search for another statement.
dir = "bits/tungsten-satori/benchmarks/discovery/"
session = Session.new(".")
session.no_cache = true
session.quiet = true
session.run_import("core")
["polynomial_roots","diagonal_maps","translations","signed_factors"].each -> (group)
  source = File.read(dir + group + ".sat")
  script = ProofDiscovery.new(session).complete(source)
  if group == "polynomial_roots" && (!script.include?("use -2/3") || !script.include?("use 100001"))
    raise "missing exact roots"
  if group == "translations" && !script.include?("use fun x => x + 18")
    raise "missing range witness"
  session.run_source(script)
  parse_program(source).each -> (cmd)
    th = session.theorems[cmd.name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
      raise "unverified inference: " + cmd.name

session.run_source("axiom cover (f : α → α → β) : ∀ p, ∃ i, f i = p\n+ marked (f : α → α → β) (g : β → β) : ∃ x, g x = x := by auto \[cover f]\n")
if session.theorems["marked"] == nil || session.theorems["marked"].tags != ["axiom:cover"]
  raise "lost the diagonal hypothesis"
session.run_source("axiom signed (x : ℝ) : x < 0\n+ strict (x a b : ℝ) (e : x*a=x*b) : a=b := by auto \[signed x]\n")
th = session.theorems["strict"]
if th == nil || !th.tags.include?("axiom:signed")
  raise "lost the strict inequality"
if session.failures != 0
  raise "inference replay failed"
<< "Polynomial roots, diagonal and signed witnesses passed"

# The denied equation and both sides of the disjunction must match.
session.run_source("axiom incompatible (x y : ℕ) : x≠0 → y≠0 → x+y≠9\n+ alternatives (x y : ℕ) (h : x+y=9) : y=0 ∨ x=0 := by auto \[incompatible]\n")
th = session.theorems["alternatives"]
if th == nil || !th.tags.include?("axiom:incompatible") || !th.hyps.empty?()
  raise "missing or open proof by exclusion"
session.run_source("+ wrong (x y z : ℕ) (h : x+y=9) : x=0 ∨ z=0 := by auto \[incompatible]\n")
if session.theorems["wrong"] != nil || session.failures != 1
  raise "unrelated alternative used to exclude a case"
<< "Negative rule case analysis passed"
