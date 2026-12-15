use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("omega_bounds")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/logic.sat", ["if_pos", "if_neg"]))
path = "bits/tungsten-satori/spec/omega_guards.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  expected = block[0] == "constrained" ? [] : ["oracle:arith"]
  if th == nil || !th.hyps.empty?() || th.tags != expected
    raise "guarded arithmetic proof missing, open or has unexpected tags: " + block[0]

# The projected guard comes from a hint. It cannot be dropped or reused.
s.run_source("opaque ready : Prop\nopaque running : Prop\naxiom state : ready ∧ ¬ running\n")
s.run_source("+ supplied (a b : ℤ) : (if ready then a else b) + (if running then a else b) = a+b := by omega \[state]\n")
th = s.theorems["supplied"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:state", "oracle:arith"]
  raise "projected guard lost its dependency"

s.run_source("+ missing (a b : ℤ) : (if ready then a else b) = a := by omega\n")
s.run_source("+ independent (p q : Prop) (a b : ℤ) : (if p then a else b) + (if q then b else a) = a+b := by omega\n")
s.run_source("+ polarity (p : Prop) (a b : ℤ) : (if p then a else b) = (if ¬ p then a else b) := by omega\n")
s.run_source("+ unguarded (f : ℕ → ℤ) (a b : ℕ) : f (a-b+b) = f a := by omega\n")
s.run_source("+ other_call (f g : ℕ → ℤ) (a b : ℕ) (h : b ≤ a) : f (a-b+b) = g a := by omega\n")
if s.failures != 5 || ["missing", "independent", "polarity", "unguarded", "other_call"].any?(-> (name) s.theorems[name] != nil)
  raise "guard or congruence escaped its scope"

# An assignment may refute a goal only if every hint and hypothesis holds.
prover = Prover.new(s)
x = mk_var("x", ty_int)
p = mk_var("p", ty_bool)
goal = Goal.new([["x", x], ["p", p]], [], s.k.truth_tm)
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("(if p then abs x else 1) = 1"))
if !prover.omega_counterexample?(goal, [])
  raise "missed the origin with a true guard"
np = s.k.neg_tm(p)
if prover.omega_counterexample?(goal.add_hyp("off", np), []) || prover.omega_counterexample?(goal, [s.k.assume(np)])
  raise "ignored a guard in a premise or hint"

# Distinct literals separated by HASH_MOD deliberately collide. An
# indexed condition is evidence only when the propositions also match.
n = mk_var("n", ty_nat)
first = s.k.eq_tm(n, mk_nat(7))
second = s.k.eq_tm(n, mk_nat(7 + HASH_MOD))
guards = OmegaGuards.new(s, [["first", first]], [])
if first.h != second.h || guards.known(first) == nil || guards.known(second) != nil
  raise "a structural hash collision selected the wrong branch"
<< "Omega shared guard checks passed"
