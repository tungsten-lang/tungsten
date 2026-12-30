use ../lib/satori

# Two competing reductions share goal 3. Failure of 1 makes 2 useless,
# while 3 still has a live subscriber. The retained branch also needs 4.
+ DiscoveryRace
  ro :seen

  -> new()
    @seen = []

  -> same_goal?(a, b)
    tm_eq(a.concl, b.concl)

  -> offers(goal, unfolds)
    if goal.concl.val == 0
      return [["dead", 1], ["live", 2]]
    [[goal.concl.val.to_s, 1]]

  -> try_step(goal, step)
    if step == "dead"
      return [[step], [1, 2, 3].map(-> (n) goal.with_concl(mk_nat(n)))]
    if step == "live"
      return [[step], [3, 4].map(-> (n) goal.with_concl(mk_nat(n)))]
    @seen.push(goal.concl.val)
    if step == "1"
      return nil
    [[step], []]

race = DiscoveryRace.new()
front = DiscoveryFrontier.new(race)
steps = front.solve(Goal.new([], [], mk_nat(0)))
if steps != ["live", "3", "4"] || front.reused != 1 || race.seen != [1, 3, 4] || front.cost != 4
  raise "incorrect cancellation or sharing in the proof frontier"

# A cheap first edge can lead to an expensive proof. The two children
# of wide are the same label, but their costs count twice on replay.
+ WeightedRace
  -> new(@direct)

  -> same_goal?(a, b)
    tm_eq(a.concl, b.concl)

  -> offers(goal, unfolds)
    if goal.concl.val == 0
      return [["direct", @direct], ["wide", 1], ["narrow", 2]]
    if goal.concl.val == 1
      return [["shared", 3]]
    [["finish", 4]]

  -> try_step(goal, step)
    if step == "wide"
      child = goal.with_concl(mk_nat(1))
      return [[step], [child, child]]
    if step == "narrow"
      return [[step], [goal.with_concl(mk_nat(2))]]
    [[step], []]

front = DiscoveryFrontier.new(WeightedRace.new(9))
steps = front.solve(Goal.new([], [], mk_nat(0)))
if steps != ["narrow", "finish"] || front.cost != 6 || front.probes != 3 || front.reused != 1
  raise "expected the cheaper two-step route"
front = DiscoveryFrontier.new(WeightedRace.new(5))
if front.solve(Goal.new([], [], mk_nat(0))) != ["direct"] || front.cost != 5 || front.probes != 3
  raise "did not reprioritize the direct route"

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

# Arithmetic premises added after the first lookup must be visible
# without exposing a theorem that depends on a new axiom.
late = "+ cube_rule (x : ℚ) : x^3 = x*x*x := by ring\n" +
  "axiom fake_square (x : ℚ) : x^2 = x*x+1\n+ tainted (x : ℚ) : x^2 = x*x+1 := fake_square x\n"
s.run_source(late)
replay.run_source(late)
algebra = "+ cheap (x : ℚ) : x^3 = x*x*x\n\n" +
  "+ shift : ∃ a : ℚ, ∃ f : ℚ → ℚ, ∀ x : ℚ, f ((x-a)^2) = 4*x^2 + 12*x + 10\n\n" +
  "+ axis : ∃ f : ℚ → ℚ, ∃ g : ℚ → ℚ → ℚ, (∀ x y : ℚ, f (g x y) = x^2-6*x*y+9*y^2+5) ∧ g 1 0 = 1\n\n" +
  "+ join_roots : ∃ p : ℚ → ℚ, ∃ u v : ℚ → ℚ → ℚ, " +
  "(∀ x y : ℚ, p (x+y) = u x y*(x^2-2) + v x y*(y^2-3)) ∧ p 0 ≠ 0\n\n" +
  "+ separate : ∃ k : ℚ, ∃ p : ℚ → ℚ, ∃ u v : ℚ → ℚ → ℚ, " +
  "(∀ x y : ℚ, p (x+k*y)-x = u x y*(x^2-1) + v x y*(y^2-1)) ∧ 0 < k"
proof = search.complete(algebra)
if !proof.include?("apply cube_rule") || !proof.include?("use -3/2, fun") ||
    !proof.include?("x^4") || !proof.include?("use 2, fun")
  raise "missing weighted or algebraic witnesses:\n" + proof
replay.run_source(proof)
if s.failures != 0 || replay.failures != 0 ||
    ["cheap", "shift", "axis", "join_roots", "separate"].any?(-> (name) replay.theorems[name] == nil)
  raise "coordinate and extension replay failed"

# The linear coordinate is cheaper but cannot satisfy the second guard.
# Both inverses of a freely chosen generator must replay together.
routes = "+ shortest : ∃ f : ℚ → ℚ, ∃ g : ℚ → ℚ → ℚ, ∀ x y : ℚ, f (g x y) = (x+y)^4\n\n" +
  "+ restricted : ∃ f : ℚ → ℚ, ∃ g : ℚ → ℚ → ℚ, (∀ x y : ℚ, f (g x y) = (x+y)^4) ∧ g 1 1 = 4\n\n" +
  "+ primitive : ∃ h : ℚ → ℚ → ℚ, ∃ p q : ℚ → ℚ, ∃ a b c d : ℚ → ℚ → ℚ, ∀ x y : ℚ, " +
  "(p (h x y) - x = a x y*(x^2-1) + b x y*(y^2-1)) ∧ " +
  "(q (h x y) - y = c x y*(x^2-1) + d x y*(y^2-1))\n\n" +
  "+ projection : ∃ k : ℚ, ∃ p : ℚ → ℚ, ∃ u v : ℚ → ℚ → ℚ, " +
  "(∀ x y : ℚ, p (x+k*y^2) - x = u x y*(x^2-2) + v x y*(y^2-3)) ∧ k > 1\n\n" +
  "+ coupled : ∃ u v : ℚ → ℚ → ℚ, ∀ x y : ℚ, y^3-1 = (x*y-1)*v x y - u x y*(x^2-y)"
proof = search.complete(routes)
if !proof.include?("use fun x => x^4, fun x y => x + y") || !proof.include?("use fun x => x^2, fun x y => x^2") ||
    !proof.include?("use fun x y => x + (2)*y, fun ") || !proof.include?("use 2, fun x => x + (-6)") ||
    proof.include?("  auto")
  raise "incorrect representation selection:\n" + proof
replay.run_source(proof)
if replay.failures != 0 || replay.theorems["coupled"].tags != ["oracle:ring"] ||
    replay.theorems["primitive"].tags != ["oracle:ring"]
  raise "expected both quotient certificates to replay with ring alone"

# A scalar selected by auto and a pointwise choice proof must both expose
# usable terms. A bare auto would replay locally but lose the certificate.
exports = search.complete("+ middle : ∃ z : ℚ, 1 < z ∧ z < 3\n" +
  "+ residual : ∃ f : ℚ → ℚ → ℚ, ∀ x y : ℚ, f x y + y*y*(9-x) = 15*x*y+x")
if exports.split("  use ").size != 3 || !exports.include?("use fun ")
  raise "missing auto witnesses:\n" + exports
replay.run_source(exports)

# Invert a translated, mixed change of coordinates with permuted outputs,
# a right inverse of a nonlinear composite, and a three-axis triangular map.
maps = search.complete("+ mixed_inv : ∃ p q : ℝ → ℝ → ℝ, ∀ x y : ℝ, " +
  "y = p (x+2*y^2+3) (x+2*y^2+y+4) ∧ q (x+2*y^2+3) (x+2*y^2+y+4) = x\n" +
  "+ right_inv : ∃ p q : ℚ → ℚ → ℚ, ∀ x y : ℚ, " +
  "p x y + 2*(q x y)^2 = x ∧ q x y + 3*(p x y+2*(q x y)^2)^2 = y\n" +
  "+ three_inv : ∃ p q r : ℚ → ℚ → ℚ → ℚ, ∀ x y z : ℚ, " +
  "p (x+y^2) (y+z^2) z = x ∧ q (x+y^2) (y+z^2) z = y ∧ r (x+y^2) (y+z^2) z = z")
if maps.split("  use fun ").size != 4 || maps.include?("  auto")
  raise "expected explicit inverse maps:\n" + maps
replay.run_source(maps)
if replay.failures != 0 || replay.theorems["three_inv"] == nil
  raise "auto or inverse certificate failed to replay"
# The exact same development statements are excluded from the family
# holdout. Check the odd rational root and the invented common axis.
examples = search.complete(File.read("bits/tungsten-satori/benchmarks/blind/development.sat"))
if examples.split("  use ").size != 10 || !examples.include?("use -7/3") || !examples.include?("x + (2)*y")
  raise "missing nonlinear or coordinate witnesses:\n" + examples
replay.run_source(examples)
if replay.failures != 0 || replay.theorems["dev.chart"] == nil || replay.theorems["dev.product"] == nil
  raise "nonlinear coefficient or coordinate replay failed"
# Try competing pivots before expanding a square, undo a monomial substitution,
# and solve a shifted matrix equation in permuted, rescaled entries.
# The companion branch covers a scalar matrix with no rational scalar root.
systems = search.complete(File.read("bits/tungsten-satori/benchmarks/blind/elimination.sat"))
if systems.split("  use ").size != 10 || systems.include?("  auto")
  raise "missing coefficient reconstructions:\n" + systems
replay.run_source(systems)
if replay.failures != 0 || replay.theorems["check.order"] == nil
  raise "coefficient elimination replay failed"
# Revealed regression. Tied pivots used up the search before propagating
# the forced zero of the highest coefficient of the second polynomial.
pell = search.complete("+ check.pell : ∃ f g : ℚ → ℚ, f 1 = 1 ∧ g 1 = 2 ∧ " +
  "(∀ x : ℚ, (f x)^2-(x^2-1)*(g x)^2 = 1)")
replay.run_source(pell)
if !pell.include?("  use fun ") || replay.failures != 0 || replay.theorems["check.pell"] == nil
  raise "missing polynomial Pell reconstruction:\n" + pell
# Mixed power sums and product observations, generalized eigenpairs,
# orthogonal factorizations, and a sign symmetry broken by linear guards.
relations = search.complete(File.read("bits/tungsten-satori/benchmarks/blind/relations.sat"))
if relations.split("  use ").size != 16 || relations.include?("  auto") || !relations.include?("use 7/3")
  raise "expected explicit structure witnesses:\n" + relations
replay.run_source(relations)
if replay.failures != 0 || replay.theorems["rel.scaled"] == nil || replay.theorems["rel.symmetry"] == nil
  raise "structure witness replay failed"
# Infer the algebra and check its norm and conjugate against the full
# statement. Replay the resulting ordinary witnesses with the kernel.
algebras = search.complete(File.read("bits/tungsten-satori/benchmarks/blind/quadratic.sat"))
if algebras.split("  use ").size != 22 || algebras.include?("  auto")
  raise "expected explicit quadratic algebra witnesses:\n" + algebras
replay.run_source(algebras)
if replay.failures != 0 || replay.theorems["alg.oblique"] == nil
  raise "quadratic algebra replay failed"

# Inspect the winning route on the original statement. The outer
# power lives in a different algebra from the inner one.
finder = CoefficientWitness.new(Prover.new(s))
finder.propose(replay.theorems["alg.twice"].concl.b)
steps = finder.route.select(-> (step) step == :norm || step == :trace)
if steps != [:norm, :trace, :norm, :trace]
  raise "expected two recursive norm and trace reductions"
finder.propose(replay.theorems["alg.offset"].concl.b)
if finder.route[0...3] != [:translate, :norm, :trace]
  raise "expected a translation before norm reduction"
# Deflation must leave the coefficients available for a second pole.
denominator = [[30, 1], [-1, 1], [-6, 1], Q_ONE]
if finder.rational_roots(denominator).size != 3 || denominator != [[30, 1], [-1, 1], [-6, 1], Q_ONE]
  raise "root search overwrote the denominator"

# Solve from the statements, then replay only the emitted witnesses.
# In the mixed quartic, neither quadratic field has a rational generator
# eigenvalue. A literal coordinate split cannot separate the factors.
decomposition = search.complete(File.read("bits/tungsten-satori/benchmarks/blind/decomposition.sat"))
if decomposition.split("  use ").size != 14 || decomposition.include?("  auto")
  raise "expected explicit decomposition witnesses:\n" + decomposition
replay.run_source(decomposition)
if replay.failures != 0 || replay.theorems["decomp.quartic"] == nil
  raise "decomposition replay failed"
[["fields", :split], ["space", :chart], ["double", :poles]].each -> (example)
  finder.propose(replay.theorems["decomp." + example[0]].concl.b)
  if !finder.route.include?(example[1])
    raise "missing discovery step for " + example[0]
finder.propose(replay.theorems["decomp.four"].concl.b)
if finder.route.select(-> (step) step == :split).size != 2
  raise "expected two successive direct product decompositions"
checks = [
  ["+ decomp.nosquare : ∃ a b c : ℚ, a^2+2*b*c = 29 ∧ b^2+2*c*a = 74 ∧ c^2+2*a*b = -4", "open goals: decomp.nosquare"],
  ["+ decomp.center : ∃ x y s : ℚ, x^2+y^2 = 25*s ∧ (x-1)^2+y^2 = 20*s ∧ x^2+(y-1)^2 = 18*s ∧ x+y = 0", "open goals: decomp.center"],
  ["+ decomp.nonreal : ∃ a b c d : ℚ, ∀ x : ℚ, (a*(x-d)+c*(x-b))*(x^2+1) = (2*x+1)*(x-b)*(x-d)", "open goals: decomp.nonreal"],
  ["+ decomp.nopoles : ∃ a b c d : ℚ, (∀ x : ℚ, (a*(x-d)+c*(x-b))*(x^2-3*x-10) = (9*x+4)*(x-b)*(x-d)) ∧ b=d", "open goals: decomp.nopoles"],
  ["+ decomp.polynomial : ∃ a b c d : ℚ, ∀ x : ℚ, (a*(x-d)+c*(x-b))*(x^2-3*x-10) = (4*x^2-3*x-36)*(x-b)*(x-d)", "open goals: decomp.polynomial"],
  ["+ decomp.coupled : ∃ a b c : ℚ, a^2+2*b*c = 29 ∧ b^2+2*c*a = 74 ∧ c^2+2*a*b = -3 ∧ a+b=11", "open goals: decomp.coupled"],
  ["+ decomp.multiplicity : ∃ a b c d e : ℚ, (∀ x : ℚ, (a*(x-b)*(x-d)+c*(x-d)+e*(x-b)^2)*(x-3)^2*(x+4) = (9*x^2-35*x+59)*(x-b)^2*(x-d)) ∧ b+d=0", "open goals: decomp.multiplicity"],
  ["+ alg.joint : ∃ a b : ℚ, a^3-3*a*b^2 = -198 ∧ 3*a^2*b-b^3 = 10 ∧ a^2+b^2 = 33", "open goals: alg.joint"],
  ["+ alg.nolift : ∃ a b : ℚ, a^3-3*a*b^2 = 0 ∧ 3*a^2*b-b^3 = 2", "open goals: alg.nolift"],
  ["+ alg.late : ∃ a b : ℚ, (a-8)^3-3*(a-8)*(b-6)^2 = -198 ∧ 3*(a-8)^2*(b-6)-(b-6)^3 = 10 ∧ a=b+1", "open goals: alg.late"],
  ["+ alg.wrong : ∃ n c d : ℚ → ℚ → ℚ, n 1 0 = 1 ∧ (∀ x y u v : ℚ, n (x*u-5*y*v) (x*v+y*u+3*y*v) = n x y*n u v) ∧ (∀ x y : ℚ, x*c x y-5*y*d x y = n x y ∧ x*d x y+y*c x y+3*y*d x y = 0) ∧ n 0 0 = 2", "open goals: alg.wrong"],
  ["+ alg.zero : ∃ a b : ℚ, a^3+12*a*b^2 = 864 ∧ 3*a^2*b+4*b^3 = 432 ∧ a = -2*b", "open goals: alg.zero"],
  ["+ alg.nonunit : ∃ n c d : ℚ → ℚ → ℚ, n 0 0 = 0 ∧ n 1 0 = 1 ∧ (∀ x y u v : ℚ, n (y*v) (x*v) = n x y*n u v) ∧ (∀ x y : ℚ, x*c x y+y*d x y = n x y)", "open goals: alg.nonunit"],
  ["+ alg.samenorm : ∃ a b : ℚ, a^3-3*a*b^2 = 5 ∧ 3*a^2*b-b^3 = 10", "open goals: alg.samenorm"],
  ["+ rel.impossible : ∃ x y : ℚ, x^2+y^2 = 74 ∧ x^4+y^4 = 3026 ∧ x^2*y^2 = 1226", "open goals: rel.impossible"],
  ["+ rel.negative : ∃ a b c : ℚ, a*b = 35 ∧ a*c = 55 ∧ b*c = -77", "open goals: rel.negative"],
  ["+ rel.minor : ∃ a b c d : ℚ, a*c = 35 ∧ b*c = 77 ∧ a*d = 65 ∧ b*d = 142", "open goals: rel.minor"],
  ["+ rel.forced : ∃ a b c : ℚ, a*b = 0 ∧ a*c = 3 ∧ b*c = 5", "open goals: rel.forced"],
  ["+ rel.rotation : ∃ x y t : ℚ, x^2+y^2 = 1 ∧ -y = t*x ∧ x = t*y", "open goals: rel.rotation"],
  ["+ rel.norm : ∃ x y t : ℚ, x^2+y^2 = 3 ∧ 11*x+12*y = t*x ∧ 12*x+18*y = t*y", "open goals: rel.norm"],
  ["+ rel.irrational : ∃ x y r s : ℚ, x^2+y^2 = 1 ∧ r*x^2+s*y^2 = 1 ∧ (r-s)*x*y = 1 ∧ r*y^2+s*x^2 = 0", "open goals: rel.irrational"],
  ["+ rel.order : ∃ x y r s : ℚ, x^2+y^2 = 1 ∧ r*x^2+s*y^2 = 11 ∧ (r-s)*x*y = 12 ∧ r*y^2+s*x^2 = 18 ∧ r = s", "open goals: rel.order"],
  ["+ rel.broken : ∃ f g : ℚ → ℚ, f 1 = 2 ∧ g 1 = 6 ∧ (∀ x : ℚ, (f x)^2-(x^2-1)*(g x)^2 = 1)", "open goals: rel.broken"],
  ["+ check.badmatrix : ∃ a b c d : ℚ, a^2+b*c = 16 ∧ a*b+b*d = 21 ∧ a*c+c*d = 28 ∧ b*c+d^2 = 38", "open goals: check.badmatrix"],
  ["+ check.side : ∃ a b c d : ℚ, a^2+b*c = 16 ∧ a*b+b*d = 21 ∧ a*c+c*d = 28 ∧ b*c+d^2 = 37 ∧ a = d", "open goals: check.side"],
  ["+ check.nolift : ∃ x : ℚ, x^4-5*x^2+6 = 0", "open goals: check.nolift"],
  ["+ nonrational : ∃ n : ℚ, n^3 = 7", "open goals: nonrational"],
  ["+ inconsistent : ∃ a b : ℚ, a+b = 18 ∧ a*b = 65 ∧ a = b", "open goals: inconsistent"],
  ["+ lost : ∃ f : ℚ → ℚ → ℚ, ∀ x y : ℚ, f (x+y) (x*y) = x", "open goals: lost"],
  ["+ singular_map : ∃ f g : ℚ → ℚ → ℚ, ∀ x y : ℚ, f (x+y) (x+y) = x ∧ g (x+y) (x+y) = y", "open goals: singular_map"],
  ["+ formal_only : ∃ f : ℚ → ℚ, ∀ x : ℚ, f (x+x^2) = x", "open goals: formal_only"],
  ["+ wrong_ideal : ∃ u v : ℚ → ℚ → ℚ, ∀ x y : ℚ, y^3+1 = u x y*(x^2-y) + v x y*(x*y-1)", "open goals: wrong_ideal"],
  ["+ tainted_goal (x : ℚ) : x^2 = x*x+1", "open goals: tainted_goal"],
  ["+ inseparable : ∃ p q : ℚ → ℚ, ∀ x : ℚ, p (x^2)-x = q x*(x^2-3)", "open goals: inseparable"],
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
