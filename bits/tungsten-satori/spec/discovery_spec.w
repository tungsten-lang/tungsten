use ../lib/satori

# A relation unrelated to the packing prelude. No rule states the value
# of a nested sum or the target existential.
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
library = "-> holds (f : ℕ → ℕ) (x y : ℕ) : Prop := f x = y\n" +
  "-> join_fn (a b : ℕ → ℕ) (n : ℕ) : ℕ := a n + b n\n" +
  "+ join_value (a b : ℕ → ℕ) (x u v : ℕ) (ha : holds a x u) (hb : holds b x v) : holds (join_fn a b) x (u+v)\n" +
  "  unfold holds at ha hb ⊢\n  unfold join_fn\n  rw \[ha, hb]\n" +
  "opaque remote : ℕ → Prop\naxiom forbidden : remote 3\n+ tagged : remote 3 := forbidden\n"
s.run_source(library)
if s.failures != 0
  raise "discovery setup failed"
search = ProofDiscovery.new(s)
src = "-> triple (f : ℕ → ℕ) : ℕ → ℕ := join_fn (join_fn f f) f\n\n" +
  "+ unknown (a : ℕ → ℕ) (x z : ℕ) (ha : holds a x z) :\n" +
  "    ∃ y : ℕ, holds (triple a) x y\n\n" +
  "-- Swap the hypotheses\n+ both (P Q : Prop) : P → Q → Q ∧ P"
result = search.complete(src)
if !result.include?("use z + z + z") || result.split("apply join_value").size != 3 || !result.include?("constructor")
  raise "expected a synthesized witness and a composed proof:\n" + result
if !result.include?("-- Swap the hypotheses\n+ both") || result.split("intro _").size != 3
  raise "proof inserted into the wrong declaration"
if s.theorems["unknown"] != nil || s.theorems["both"] != nil
  raise "search exposed earlier solutions"
replay = Session.new(".")
replay.quiet = true
replay.no_cache = true
replay.k.audit = true
replay.run_import("core")
replay.run_source(library)
replay.run_source(result)
if replay.failures != 0 || replay.theorems["unknown"] == nil || replay.theorems["both"] == nil
  raise "emitted source did not replay"

# The problem supplies neither the completing square nor a polynomial
# template. A positive but tightly bounded value forces a fractional LP
# solution. No derived fact is installed in the shared library.
tasks = "+ bound (x y : ℚ) (h : y ≤ 5*x) : y - x^2 ≤ 25/4\n\n" +
  "+ even : ∃ f : ℚ → ℚ, f 0 = 0 ∧ 0 < f 1 ∧ f 3 ≤ 1 ∧ (∀ x : ℚ, f (-x) = f x)\n\n" +
  "+ sum : ∃ f : ℝ → ℝ, f 0 = 0 ∧ (∀ x : ℝ, f (x+1) - f x = x^2)\n\n" +
  "+ product : ∃ f : ℚ → ℚ → ℚ, f 1 1 = 1 ∧ (∀ x : ℚ, f x 0 = 0) ∧ (∀ y : ℚ, f 0 y = 0)"
found = search.complete(tasks)
if !found.include?("have ") || !found.include?("(1/9)*t^2") || !found.include?("(1/3)*t^3") || !found.include?("u*t")
  raise "missing lemma or function witness:\n" + found
replay.run_source(found)
if replay.failures != 0 || ["bound", "even", "sum", "product"].any?(-> (name) replay.theorems[name] == nil)
  raise "invention did not replay"

checks = [
  ["+ inconsistent : ∃ f : ℚ → ℚ, f 0 = 1 ∧ f 0 = 2", "open goals: inconsistent"],
  ["+ strict : ∃ f : ℚ → ℚ, 1 ≤ f 2 ∧ f 2 < 1", "open goals: strict"],
  ["+ wrong (u v : ℚ) (hu : u^2 = 2) (hv : v^2 = 8) : u*v = 4", "open goals: wrong"],
  ["+ leak : remote 3", "open goals: leak"],
  ["+ missing (p q : Prop) (h : p) : q", "open goals: missing"],
  ["+ bad : 2 + 2 = 5", "open goals: bad"],
  ["+ supplied : True := by trivial", "expected a fresh theorem"],
  ["+ join_value : True", "expected a fresh theorem"],
  ["axiom answer : False\n+ bogus : False", "expected a distinct problem"]
]
checks.each -> (test)
  message = ""
  begin
    search.complete(test[0])
  rescue err
    message = err.to_s
  if !message.include?(test[1])
    raise "unexpected result for " + test[0] + "\n" + message
<< "Statement-only discovery and replay passed"
