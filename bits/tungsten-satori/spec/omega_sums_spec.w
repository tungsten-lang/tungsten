use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("omega_bounds")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/logic.sat", ["if_pos", "if_neg"]))
path = "bits/tungsten-satori/spec/omega_sums.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || th.tags != ["oracle:arith"]
    raise "conditional sum proof missing, open or has unexpected tags: " + block[0]

# Each local maximum needs the same hint. Its dependency must survive
# combination, and subsequent goals cannot use it implicitly.
s.run_source("opaque lo : ℕ\nopaque hi : ℕ\naxiom interval : lo ≤ hi\n")
bound = " (p q r s t u : Prop) : (if p then lo else hi) + (if q then lo else hi) + (if r then lo else hi) + (if s then lo else hi) + (if t then lo else hi) + (if u then lo else hi) ≤ 6*hi := by omega"
s.run_source("+ hinted" + bound + " \[interval]\n")
th = s.theorems["hinted"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:interval", "oracle:arith"]
  raise "conditional bounds lost the interval hint"

s.run_source("+ unhinted" + bound + "\n")
# The two uniform assignments both satisfy this false equality.
s.run_source("+ mixed (p q r s t u : Prop) : (if p then 1 else 0) + (if q then 1 else 0) + (if r then 1 else 0) + (if s then 1 else 0) + (if t then 1 else 0) + (if u then 1 else 0) = (6 : ℕ)*(if p then 1 else 0) := by omega\n")
s.run_source("+ clamped (p q : Prop) (a b : ℕ) : (if p then a else b) - (if q then b else a) + (if q then b else a) = (if p then a else b) := by omega\n")
if s.failures != 3 || ["unhinted", "mixed", "clamped"].any?(-> (name) s.theorems[name] != nil)
  raise "reused an unavailable bound or cancelled truncated subtraction"

# Only the all-false assignment refutes this goal. Its zero function
# must also satisfy the premises and hints before search can stop.
prover = Prover.new(s)
x = mk_var("x", ty_int)
p = mk_var("p", ty_bool)
f = mk_var("f", ty_fun(ty_int, ty_int))
goal = Goal.new([["x", x], ["p", p], ["f", f]], [], s.k.truth_tm)
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("(if p then 1 else f x) = 1"))
if !prover.omega_counterexample?(goal, [])
  raise "missed the false guard with the zero function"
one = parse.call("f x = 1")
if prover.omega_counterexample?(goal.add_hyp("on", p), []) || prover.omega_counterexample?(goal.add_hyp("value", one), []) || prover.omega_counterexample?(goal, [s.k.assume(one)])
  raise "counterexample violates a premise or hint"

# The strict bound is false only at p=true, q=false. The same endpoint
# choices cannot refute the goal if a premise rules out that assignment.
q = mk_var("q", ty_bool)
mixed = Goal.new([["p", p], ["q", q]], [], s.k.truth_tm)
parse_mixed = -> (source) prover.elab_term(mixed, lex_source(source)[0].toks, ty_bool)
mixed = mixed.with_concl(parse_mixed.call("(if p then 1 else 0) + (if ¬ q then 1 else 0) < (2 : ℕ)"))
choices = {}
OmegaSums.new(prover, mixed, []).bounds([], choices)
if prover.omega_counterexample?(mixed, []) || !prover.omega_counterexample?(mixed, [], choices)
  raise "missed the mixed assignment at the maximum"
link = parse_mixed.call("p → q")
if prover.omega_counterexample?(mixed.add_hyp("link", link), [], choices) || prover.omega_counterexample?(mixed, [s.k.assume(link)], choices)
  raise "treated dependent endpoints as independent"
<< "Omega conditional sum checks passed"
