use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
path = "bits/tungsten-satori/spec/difference_paths.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || !tm_frees(th.concl).empty?() || th.tags != ["oracle:arith"]
    raise "incorrect difference proof: " + block[0]

# Only the hint supplies the missing edge. The proof must retain its
# dependency and discharge the negated goal and all temporary cases.
s.run_source("opaque rel : ℕ → ℕ → Prop\naxiom step (x y : ℕ) : rel x y → x ≤ y\n")
claim = " (x y z t : ℕ) (h : rel x y) (q : y ≤ z ∧ z ≤ t ∧ x ≠ z ∧ z ≠ t) : x + 2 ≤ t := by omega"
s.run_source("+ with_edge" + claim + " \[step x y h]\n")
th = s.theorems["with_edge"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:step", "oracle:arith"]
  raise "lost the supplied edge"

s.run_source("+ absent" + claim + "\n")
s.run_source("+ unordered (a b c : ℕ) (h : a ≠ b ∧ b ≠ c) : a < c := by omega\n")
s.run_source("+ strict_gap (a b c : ℤ) (h : a ≤ b ∧ b ≤ c ∧ a ≠ b ∧ b ≠ c) : a + 2 < c := by omega\n")
s.run_source("+ sum_edge (a b c : ℕ) (h : 1 ≤ a + b ∧ b ≤ c ∧ a ≠ b ∧ b ≠ c) : a ≤ c := by omega\n")
s.run_source("+ dense (a b c : ℚ) (h : a ≤ b ∧ b ≤ c ∧ a ≠ b ∧ b ≠ c) : a + 2 ≤ c := by linarith\n")
if s.failures != 5 || ["absent", "unordered", "strict_gap", "sum_edge", "dense"].any?(-> (name) s.theorems[name] != nil)
  raise "invalid difference proof"

# An open path admits different assignments. The first-order evaluator
# must check the proposed one against even the non-difference premises.
prover = Prover.new(s)
goal = Goal.new([], [], s.k.truth_tm)
["x", "y", "z"].each -> (name) goal = goal.add_fix(name, mk_var(name, ty_nat))
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("x < z"))
facts = []
["y ≠ x", "y ≠ z"].each -> (source)
  term = parse.call(source)
  facts.push(s.k.assume(term))
  goal = goal.add_hyp(source, term)
solve = -> (ctx, extra)
  search = ArithmeticExclusions.new(prover, facts)
  search.collect_bounds(ctx, extra)
  search.solve_differences(ctx, extra)
limit = parse.call("x + z = 0")
if solve.call(goal, []) != :counterexample || solve.call(goal.add_hyp("limit", limit), []) != nil || solve.call(goal, [s.k.assume(limit)]) != nil
  raise "unchecked difference assignment"
<< "Difference path checks passed"
