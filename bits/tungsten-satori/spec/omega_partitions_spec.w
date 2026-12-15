use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("omega_bounds")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/logic.sat", ["if_pos", "if_neg"]))
path = "bits/tungsten-satori/spec/omega_partitions.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  expected = ["adjacent", "two_tables", "from_indicators", "restricted_table"].include?(block[0]) ? ["oracle:arith"] : []
  if th == nil || !th.hyps.empty?() || th.tags != expected
    raise "partition proof missing, open or has unexpected tags: " + block[0] + (th == nil ? "" : th.tags.join(", "))

# An explicit hint rules out exactly one key. The resulting equality
# must retain its dependency and stay local to that proof.
s.run_source("opaque safe : ℕ → Prop\naxiom skip_seven (x : ℕ) : safe x → ¬ (x = 7)\n")
table = " (x : ℕ) (h : safe x) : (if x = 7 then 9 else 0) + (if x = 4 then 1 else 0) + (if 2 = x then 1 else 0) + (if x = 3 then 1 else 0) + (if x = 5 then 1 else 0) + (if x = 6 then 1 else 0) ≤ (1 : ℕ) := by omega"
s.run_source("+ gated" + table + " \[skip_seven x h]\n")
th = s.theorems["gated"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:skip_seven"]
  raise "lost a partition hint"

s.run_source("+ ungated" + table + "\n")
s.run_source("+ overlap (x : ℤ) : (if x ≤ 5 then 1 else 0) + (if 5 ≤ x then 1 else 0) ≤ (1 : ℕ) := by omega\n")
s.run_source("+ repeated (x : ℤ) : (if x = -2 then 1 else 0) + (if -2 = x then 1 else 0) ≤ (1 : ℕ) := by omega\n")
s.run_source("+ independent (x y : ℕ) : (if x = 1 then 1 else 0) + (if y = 2 then 1 else 0) ≤ (1 : ℕ) := by omega\n")
if s.failures != 4 || ["ungated", "overlap", "repeated", "independent"].any?(-> (name) s.theorems[name] != nil)
  raise "lost a reachable assignment"

# A single interior point violates this bound. A candidate can refute a
# sequent only if it satisfies all the hypotheses and hints.
prover = Prover.new(s)
x = mk_var("x", ty_int)
goal = Goal.new([["x", x]], [], s.k.truth_tm)
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("(if x ≤ -5 then 1 else 0) + (if -5 ≤ x then 1 else 0) ≤ (1 : ℕ)"))
choices = {}
OmegaSums.new(prover, goal, []).bounds([], choices)
if choices[x.vkey] == nil || choices[x.vkey].val != -5 || !prover.omega_counterexample?(goal, [], choices)
  raise "missed a singleton interval"
limit = parse.call("x < -5")
if prover.omega_counterexample?(goal.add_hyp("limit", limit), [], choices) || prover.omega_counterexample?(goal, [s.k.assume(limit)], choices)
  raise "a partition witness ignored a restriction"
<< "Omega partition checks passed"
