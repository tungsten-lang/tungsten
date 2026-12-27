use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("omega_bounds")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/order.sat", ["mul_le_mul_left.nat"]))
s.run_source(proof_declarations("bits/tungsten-satori/prelude/logic.sat", ["if_pos", "if_neg"]))
path = "bits/tungsten-satori/spec/omega_trees.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  expected = ["weighted_trees", "from_table", "unreachable", "product_upper", "product_lower"].include?(block[0]) ? ["oracle:arith"] : []
  # These use laws of ℕ that core.sat proves by ring.
  if ["product_upper", "product_lower"].include?(block[0])
    expected = ["oracle:arith", "oracle:ring"]
  if th == nil || !th.hyps.empty?() || th.tags != expected
    raise "tree proof missing, open or has unexpected tags: " + block[0]

# A known decision can skip an otherwise false branch. The proof still
# needs the hint and cannot use it in another declaration.
s.run_source("opaque active : Prop\naxiom enabled : active\n")
bound = " (a b c d e : Prop) : (if a then 0 else if b then 1 else if c then 2 else if d then 3 else if e then 4 else if active then 5 else 9) ≤ (5 : ℕ) := by omega"
s.run_source("+ gated" + bound + " \[enabled]\n")
th = s.theorems["gated"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:enabled"]
  raise "tree proof lost its hint"
s.run_source("+ ungated" + bound + "\n")
s.run_source("+ interior (x : ℤ) : (if x < 3 then 0 else if x < 5 then 1 else if x < 6 then 8 else if x < 9 then 2 else if x < 10 then 3 else 4) < (8 : ℕ) := by omega\n")
s.run_source("+ reachable (x : ℤ) : (if x < 7 then 0 else if x < 10 then 99 else if x ≤ 11 then 2 else if x ≤ 12 then 3 else if x ≤ 13 then 4 else 5) ≤ (6 : ℕ) := by omega\n")
# Both uniform assignments give 4. A mixed assignment gives 16.
s.run_source("+ signed_factors (a b c d : Prop) : (if a then -2 else 1) * (if b then -2 else 1) * (if c then 1 else -2) * (if d then 1 else -2) ≤ (4 : ℤ) := by omega\n")
if s.failures != 4 || ["ungated", "interior", "reachable", "signed_factors"].any?(-> (name) s.theorems[name] != nil)
  raise "a reachable leaf was skipped"

# The first missing key of a sparse table is 2. Its assignment must
# satisfy every hypothesis and hint before it can stop the search.
prover = Prover.new(s)
x = mk_var("x", ty_nat)
goal = Goal.new([["x", x]], [], s.k.truth_tm)
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("(if x = 0 then 1 else if 1 = x then 0 else if x = 3 then 1 else if x = 5 then 0 else 2) < (2 : ℕ)"))
choices = {}
OmegaSums.new(prover, goal, []).bounds([], choices)
if choices[x.vkey] == nil || choices[x.vkey].val != 2 || !prover.omega_counterexample?(goal, [], choices)
  raise "missed the first unused key"
limit = parse.call("x ≤ 1")
if prover.omega_counterexample?(goal.add_hyp("limit", limit), [], choices) || prover.omega_counterexample?(goal, [s.k.assume(limit)], choices)
  raise "sample ignored the interval restriction"
<< "Omega decision tree checks passed"
