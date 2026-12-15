use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
path = "bits/tungsten-satori/spec/integer_exclusions.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || !tm_frees(th.concl).empty?() || th.tags != ["oracle:arith"]
    raise "unexpected integer exclusion proof: " + block[0]

# The same data must not produce a stronger result without its hint.
s.run_source("opaque ok : ℕ → Prop\naxiom skip (x : ℕ) : ok x → x ≠ 2 ∧ 3 ≠ x\n")
claim = " (x : ℕ) (a : ok x) (h : x ≠ 0 ∧ 1 ≠ x ∧ 4 ≠ x) : 5 ≤ x := by omega"
s.run_source("+ supplied" + claim + " \[skip x a]\n")
th = s.theorems["supplied"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:skip", "oracle:arith"]
  raise "lost the source of an excluded value"

# Interior holes, half-integers, unequal coordinates and truncated
# subtraction all prevent merging superficially similar exclusions.
s.run_source("+ missing" + claim + "\n")
s.run_source("+ middle (x : ℤ) (h : x ≠ -2 ∧ x ≠ -1 ∧ 1 ≠ x ∧ x ≠ 2) (a : -2 ≤ x) : 3 ≤ x := by omega\n")
s.run_source("+ fractional (x : ℚ) (a : 0 ≤ x) (h : x ≠ 0 ∧ x ≠ 1) : 2 ≤ x := by linarith\n")
s.run_source("+ impossible_key (x : ℕ) (h : 2*x ≠ 3 ∧ x ≠ 0 ∧ x ≠ 2) : 3 ≤ x := by omega\n")
s.run_source("+ different (x y : ℕ) (h : x ≠ 0 ∧ y ≠ 1 ∧ x ≠ 2) : 3 ≤ x := by omega\n")
s.run_source("+ truncated (x : ℕ) (h : x - 3 ≠ 0 ∧ x - 1 ≠ 1) : 5 ≤ x := by omega\n")
if s.failures != 6 || ["missing", "middle", "fractional", "impossible_key", "different", "truncated"].any?(-> (name) s.theorems[name] != nil)
  raise "unjustified integer interval"

# Model proposals from independent variables must still respect a coupling
# supplied separately, whether it is an assumption or an explicit hint.
prover = Prover.new(s)
x = mk_var("x", ty_nat)
y = mk_var("y", ty_nat)
goal = Goal.new([["x", x], ["y", y]], [], s.k.truth_tm)
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("3 ≤ x + y"))
facts = []
["x ≠ 0", "y ≠ 0", "2 ≠ x", "2 ≠ y"].each -> (source)
  t = parse.call(source)
  facts.push(s.k.assume(t))
  goal = goal.add_hyp(source, t)
search = ArithmeticExclusions.new(prover, facts)
search.collect_bounds(goal, [])
apart = parse.call("x ≠ y")
if !search.counterexample?(goal, []) || search.counterexample?(goal.add_hyp("apart", apart), []) || search.counterexample?(goal, [s.k.assume(apart)])
  raise "unverified exclusion witness"
if !search.counterexample?(goal.with_concl(s.k.false_tm), []) || search.counterexample?(goal.with_concl(s.k.false_tm), [s.k.assume(apart)])
  raise "incorrect witness for a contradiction goal"

# Multiple nonintegral roots must not trigger a separate split on each.
empty = ArithmeticExclusions.new(prover, [s.k.assume(parse.call("2*x ≠ 1")), s.k.assume(parse.call("3*x ≠ 7"))])
if !empty.groups.empty?()
  raise "a nonintegral root produced a split"
<< "Integer exclusion checks passed"
