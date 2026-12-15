use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("omega_bounds")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/logic.sat", ["if_pos", "if_neg"]))
path = "bits/tungsten-satori/spec/omega_linked.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  expected = block[0] == "fallback" ? [] : ["oracle:arith"]
  if th == nil || !th.hyps.empty?() || th.tags != expected
    raise "linked sum proof missing, open or has unexpected tags: " + block[0]

# A branch proof may rely on an explicit hint. Its dependencies have to
# survive every disjunction elimination and any subsequent instantiation.
s.run_source("opaque low : ℕ\nopaque high : ℕ\naxiom ordered : low ≤ high\n")
bound = " (p q r s t u : Prop) : (if p then (if q then low else high) else low) + (if r then (if s then low else high) else low) + (if t then (if u then low else high) else low) ≤ 3*high := by omega"
s.run_source("+ hinted" + bound + " \[ordered]\n")
th = s.theorems["hinted"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:ordered", "oracle:arith"]
  raise "linked proof lost its order hint"
s.run_source("+ missing" + bound + "\n")
# Changing one endpoint invalidates reuse. Both uniform assignments
# satisfy the false bound, but r=true and s=false can exceed it.
s.run_source("+ changed (p q r s : Prop) : (if p then (if q then 2 else 1) else 0) + (if r then (if s then 2 else 3) else 0) ≤ (4 : ℕ) := by omega\n")
s.run_source("+ separate (p q r s : Prop) : (if p then (if q then 1 else 0) else 0) + (if r then (if ¬ s then 1 else 0) else 0) ≤ (1 : ℕ) := by omega\n")
if s.failures != 3 || ["missing", "changed", "separate"].any?(-> (name) s.theorems[name] != nil)
  raise "linked conditions or a hint escaped their scope"

# The same interpretation must satisfy all calls, premises and hints.
prover = Prover.new(s)
x = mk_var("x", ty_nat)
p = mk_var("p", ty_bool)
q = mk_var("q", ty_bool)
f = mk_var("f", ty_funs([ty_nat, ty_nat], ty_int))
goal = Goal.new([["x", x], ["p", p], ["q", q], ["f", f]], [], s.k.truth_tm)
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("f (if p then x else 1) (if q then x else 1) = 1"))
one = parse.call("f x x = 1")
if !prover.omega_counterexample?(goal, [])
  raise "missed the binary zero function"
if prover.omega_counterexample?(goal.add_hyp("one", one), []) || prover.omega_counterexample?(goal, [s.k.assume(one)])
  raise "binary function counterexample violates a premise"
<< "Omega linked condition checks passed"
