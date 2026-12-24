use ../lib/satori

# Two competing reductions share goal 3. Failure of 1 makes 2 useless,
# while 3 still has a live subscriber. The retained branch also needs 4.
+ DiscoveryRace
  ro :seen

  -> new()
    @seen = []

  -> same_goal?(a, b)
    tm_eq(a.concl, b.concl)

  -> expand(goal, unfolds, branches)
    id = goal.concl.val
    @seen.push(id)
    if id == 0
      branches.push(["dead", [1, 2, 3].map(-> (n) goal.with_concl(mk_nat(n))), false])
      branches.push(["live", [3, 4].map(-> (n) goal.with_concl(mk_nat(n))), false])
    elsif id >= 3
      return [id.to_s]
    nil

race = DiscoveryRace.new()
front = DiscoveryFrontier.new(race)
steps = front.solve(Goal.new([], [], mk_nat(0)))
if steps != ["live", "3", "4"] || front.reused != 1 || race.seen != [0, 1, 3, 4]
  raise "incorrect cancellation or sharing in the proof frontier"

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

# Interpolation alone could return a line. Simultaneous scaling laws
# require a different polynomial and two compatible exponents.
combined = "+ scales : ∃ d w : ℕ, ∃ p : ℚ → ℚ, p 1 = 1 ∧ " +
  "p 3 = 9 ∧ (∀ x : ℚ, p x = x^d) ∧ (∀ x : ℚ, x^w * p x = x^8)\n\n" +
  "+ nested (x y s : ℚ) (h : y ≤ 7*x) (hs : 0 < s) : s*(y - x^2) ≤ s*(49/4)"
proof = search.complete(combined)
if !proof.include?("use 2, 6, fun ") || !proof.include?("\n    have ")
  raise "expected independent exponents and a nested proof:\n" + proof
replay.run_source(proof)

# Confirm that rejected candidates actually changed the linear system.
previous = search.refinements
proof = search.complete("+ double_zero : ∃ f : ℚ → ℚ, f 0 = 1 ∧ f 2 = 0 ∧ (∀ x : ℚ, 0 ≤ f x)")
if search.refinements <= previous || !proof.include?("(1/4)*t^2")
  raise "expected refinement at a forced zero:\n" + proof
replay.run_source(proof)
if replay.failures != 0 || ["scales", "nested", "double_zero"].any?(-> (name) replay.theorems[name] == nil)
  raise "discovery extensions did not replay"

# A perfect tree with 16 identical leaves only needs five search states.
# Its ordinary proof script must still close each of the 16 leaves.
leaf = "P"
4.times -> (_) leaf = "(" + leaf + " ∧ " + leaf + ")"
before = search.shared_goals
tree = search.complete("+ shared (P : Prop) (p : P) : " + leaf)
if search.shared_goals - before != 4 || tree.split("assumption").size != 17
  raise "failed to share repeated subgoals:\n" + tree
replay.run_source(tree)

norms = "+ extension : ∃ d : ℚ, ∃ f g : ℚ → ℚ, 0 < d ∧ " +
  "(∀ x : ℚ, (f x)^2 + d*(g x)^2 = x^4 + 10*x^2 + 16)\n\n" +
  "+ two_rows : ∃ f g : ℚ → ℚ → ℚ, ∀ x y : ℚ, " +
  "(f x y)^2 + (g x y)^2 = x^4 + y^4 + 1 - x^2*y^2 + 2*x*y"
proof = search.complete(norms)
if !proof.include?("use 2, fun ") || proof.split("fun ").size != 5
  raise "missing norm coordinates:\n" + proof
replay.run_source(proof)
if replay.failures != 0 || ["shared", "extension", "two_rows"].any?(-> (name) replay.theorems[name] == nil)
  raise "shared proof or norm identity did not replay"

checks = [
  ["+ context (P Q : Prop) : (P → P) ∧ (Q → P)", "open goals: context"],
  ["+ odd : ∃ f g : ℚ → ℚ, ∀ x : ℚ, (f x)^2 + (g x)^2 = x^3", "open goals: odd"],
  ["+ dip : ∃ f : ℝ → ℝ, (∀ x : ℝ, 0 ≤ f x) ∧ (∀ x : ℝ, f x ≤ (31*x-7)^2 - 1/1000)", "open goals: dip"],
  ["+ missing_sign (x y s : ℚ) (h : y ≤ 7*x) : s*(y - x^2) ≤ s*(49/4)", "open goals: missing_sign"],
  ["+ bad_scale : ∃ d : ℕ, ∃ f : ℚ → ℚ, f 2 = 3 ∧ (∀ t : ℚ, f t = t^d)", "open goals: bad_scale"],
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
