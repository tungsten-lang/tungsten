use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
path = "bits/tungsten-satori/spec/search_bridges.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || !th.concl.cl
    raise "open proof " + block[0]

# The bound and the forced alternatives must retain the proofs that supplied
# them. In particular, the arithmetic argument cannot escape a branch.
s.run_source("axiom back (x y : ℕ) : x ≤ y\n")
s.run_source("+ via_hint (f : ℕ → ℕ) (a b : ℕ) (h : ∀ x, f (f x) = x) (lo : f a ≤ b) : f b = a := by auto \[back b (f a)]\n")
th = s.theorems["via_hint"]
if th == nil || !th.tags.include?("axiom:back")
  raise "discarded the reverse inequality"
s.run_source("axiom gap (x : ℕ) : x ≤ 0 ∨ 10 ≤ x\n")
s.run_source("+ forced (a b c d e : ℕ) (h : a+b+c+d+e < 10) : a+b+c+d+e = 0 := by omega \[gap a, gap b, gap c, gap d, gap e]\n")
th = s.theorems["forced"]
if th == nil || !th.tags.include?("axiom:gap") || !th.hyps.empty?()
  raise "discarded a disjunction hint"
if s.failures != 0
  raise "unexpected bridge failure"

s.run_source("+ one_side (f : ℕ → ℕ) (a b : ℕ) (h : ∀ x, f (f x) = x) (lo : f a ≤ b) : f b = a := by auto\n")
s.run_source("+ guard_missing (f : ℕ → ℕ) (h : ∀ x < 10, f x ≤ x + 1) (a : ℕ) (ha : a < 9) : f (f (f a)) ≤ a + 3 := by auto\n")
s.run_source("+ boundary (a b c d e : ℕ) (ha : a ≤ 0 ∨ 10 ≤ a) (hb : b ≤ 0 ∨ 10 ≤ b) (hc : c ≤ 0 ∨ 10 ≤ c) (hd : d ≤ 0 ∨ 10 ≤ d) (he : e ≤ 0 ∨ 10 ≤ e) (h : a+b+c+d+e ≤ 10) : a+b+c+d+e = 0 := by omega\n")
if s.failures != 3
  raise "accepted an invalid bridge"

# A branch witness must still satisfy the original context and every hint.
p = Prover.new(s)
x = mk_var("x", ty_nat)
y = mk_var("y", ty_nat)
ctx = Goal.new([["x", x], ["y", y]], [], s.k.eq_tm(x, y))
prop = -> (source) p.elab_term(ctx, lex_source(source)[0].toks, ty_bool)
goal = ctx.add_hyp("h", prop.call("x ≤ y ∧ y ≤ 7 ∧ x ≠ 0 ∧ y ≠ 5")).with_concl(prop.call("x < 7"))
if p.arithmetic_feedback(goal, [], nil) != "  checked counterexample: x = 7, y = 7"
  raise "missing checked counterexample"
excluded = prop.call("y ≠ 7")
if p.arithmetic_feedback(goal, [s.k.assume(excluded)], nil) != nil || p.arithmetic_feedback(goal.add_hyp("exclude", excluded), [], nil) != nil
  raise "witness contradicts a hint or hypothesis"
<< "Search bridge checks passed"
