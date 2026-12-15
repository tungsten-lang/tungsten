use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
path = "bits/tungsten-satori/spec/integer_links.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || !tm_frees(th.concl).empty?() || th.tags != ["oracle:arith"]
    raise "incorrect linked integer proof: " + block[0]

# Each equality also carries bounds backwards. Prioritize the steps
# that cross exclusions so the full chain fits the propagation budget.
names = []
conditions = []
i = 0
while i < 32
  name = "v" + i.to_s
  if i > 0
    conditions.push(name + " = " + names.last + " + 1")
  names.push(name)
  conditions.push(name + " ≠ " + (2 * i).to_s)
  i += 1
s.run_source("+ equality_chain (" + names.join(" ") + " : ℕ) (h : " + conditions.join(" ∧ ") + ") : 32 ≤ v0 := by omega\n")
th = s.theorems["equality_chain"]
if th == nil || !th.hyps.empty?() || !tm_frees(th.concl).empty?() || th.tags != ["oracle:arith"]
  raise "incomplete equality chain"

# The intermediate inequality comes from a hint. Keep its dependency in
# the resulting certificate and never reuse it in the next declaration.
s.run_source("opaque edge : ℕ → ℕ → Prop\naxiom hop (x y : ℕ) : edge x y → x ≤ y\n")
chain = " (x y z : ℕ) (h : edge x y) (k : y ≤ z) (p : x ≠ 0 ∧ y ≠ 1 ∧ z ≠ 2) : 3 ≤ z := by omega"
s.run_source("+ via_hint" + chain + " \[hop x y h]\n")
th = s.theorems["via_hint"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:hop", "oracle:arith"]
  raise "a linked bound lost its hint"

s.run_source("+ missing" + chain + "\n")
s.run_source("+ gap (x y z : ℕ) (p : x ≤ y ∧ y ≤ z) (q : x ≠ 0 ∧ y ≠ 2 ∧ z ≠ 2) : 3 ≤ z := by omega\n")
s.run_source("+ fractional (x y : ℚ) (h : 0 ≤ x ∧ x ≤ y) (q : x ≠ 0 ∧ y ≠ 1) : 2 ≤ y := by linarith\n")
s.run_source("+ rounding (x y : ℤ) (h : -3 ≤ x ∧ 2*x ≤ 3*y + 1) (q : x ≠ -3 ∧ y ≠ -1) : 1 ≤ y := by omega\n")
s.run_source("+ loop (x y : ℕ) (h : x ≤ y ∧ y ≤ x) (q : x ≠ 0 ∧ y ≠ 1) : 3 ≤ x := by omega\n")
if s.failures != 5 || ["missing", "gap", "fractional", "rounding", "loop"].any?(-> (name) s.theorems[name] != nil)
  raise "invalid linked bound"

# A false upper bound needs the largest permitted assignment, x=y=4.
# Check the propagated witness against the original sequent, including
# any restriction not used in the propagation.
prover = Prover.new(s)
x = mk_var("x", ty_nat)
y = mk_var("y", ty_nat)
goal = Goal.new([["x", x], ["y", y]], [], s.k.truth_tm)
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("y ≤ 3"))
facts = []
["x ≠ 5", "y ≠ 2"].each -> (source)
  term = parse.call(source)
  facts.push(s.k.assume(term))
  goal = goal.add_hyp(source, term)
goal = goal.add_hyp("hi", parse.call("x ≤ 5")).add_hyp("link", parse.call("y ≤ x"))
search = ArithmeticExclusions.new(prover, facts)
search.collect_bounds(goal, [])
search.strengthen
limit = parse.call("x < 4")
if !search.counterexample?(goal, [], true) || search.counterexample?(goal.add_hyp("limit", limit), [], true) || search.counterexample?(goal, [s.k.assume(limit)], true)
  raise "unverified upper endpoint"
<< "Linked integer bound checks passed"
