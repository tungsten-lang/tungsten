use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
path = "bits/tungsten-satori/spec/proposition_table.sat"
s.run_file(path)
if s.failures != 0
  raise "propositional proof failed"
proof_source_blocks(path).each -> (block)
  if !block[1][0].starts_with?("+ ")
    next
  name = block[0]
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl
    raise "missing or open proof for " + name
  expected = ["with_hint", "wide_hint"].include?(name) ? ["axiom:colors"] : []
  if name == "parity_hint"
    expected = ["axiom:shade"]
  if ["binary_hint", "clause_hint", "nested_hint", "equiv_hint", "outer_hint"].include?(name)
    expected = ["axiom:color_link"]
  if th.tags != expected
    raise "unexpected proof dependencies for " + name + ": " + th.tags.join(", ")

expected = {
  "invalid" => "p = False, q = False",
  "invalid_iff" => "p = False, q = True",
  "invalid_imp" => "p = True, q = False, r = False",
  "invalid_cases" => "p = False, q = True, r = False",
  "invalid_six" => "a = True, b = True, c = True, d = True, e = True, f = True",
  "low_bit" => "a = False, b = False, c = False, d = False, e = False, f = False",
  "unused" => "x = False, p = True, q = False",
  "invalid_branch" => "p = False, q = False",
  "wide_leak" => "a = False, b = True, c = False, d = True, e = True, f = True, g = False",
  "wide_gap" => "a = True, b = True, c = True, d = True, e = False, f = False, g = False, h = False",
  "parity_gap" => "a = False, b = True, c = True, d = True, e = True, f = True, g = True",
  "even_cycle" => "a = True, b = False, c = True, d = False, e = True, f = False, g = True, h = False",
  "clause_escape" => "a = False, b = False, c = True, d = False, e = False, f = False, g = False",
  "nested_escape" => "a = False, b = True, c = True, d = True, e = False, f = True, g = False",
  "reverse_gap" => "a = False, b = True, c = False, d = False, e = False, f = False, g = False",
  "opposite_gap" => "a = False, b = False, c = False, d = False, e = False, f = False, g = True"}
bad = parse_program(File.read("bits/tungsten-satori/spec/proposition_table_failure.sat"))
if bad.size != expected.size + 8
  raise "missing propositional controls"
bad.each -> (cmd)
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed")
    raise "expected rejection of " + cmd.name + ": " + msg
  if expected.has_key?(cmd.name)
    if !msg.include?("checked counterexample: " + expected[cmd.name] + "\n")
      raise "incorrect witness for " + cmd.name + ": " + msg
  elsif msg.include?("checked counterexample:")
    raise "abstract assignment escaped for " + cmd.name

# Exhausting a limit must leave the original tactics available.
k = s.k
atoms = ["a", "b", "c", "d", "e", "f", "g"].map -> (n) mk_var(n, ty_bool)
t = atoms[0]
i = 1
while i < atoms.size
  t = k.bin("∨", t, atoms[i])
  i += 1
table = PropositionTable.new(s.d)
if table.prove(Goal.new([], [], t), []) != nil || table.assignment != nil || !table.overflow
  raise "seven independent atoms fit into six columns"

prover = Prover.new(s)
# Structurally different terms can share a hash. Both must survive in
# the same bucket, including on opposite sides of a case split.
x = mk_var("Aa", ty_bool)
y = mk_var("BB", ty_bool)
if x.h != y.h || tm_eq(x, y)
  raise "expected colliding proposition hashes"

# The first definition leads back to the output. The second resolves
# both colliding inputs and needs neither the cycle nor the extra hint.
output = atoms[0]
peer = atoms[1]
link = k.eq_tm(output, peer)
gate = k.eq_tm(output, k.bin("∧", x, k.neg_tm(y)))
hint = s.theorems["redundant"]
graph = PropositionImplications.new(prover)
inputs = [k.assume(link), k.assume(gate), k.assume(x), k.assume(k.neg_tm(y)), hint]
proof = graph.circuit(output, inputs, 1)
if proof == nil || !tm_eq(proof.concl, output) || !proof.tags.empty?() || proof.hyps.size != 3 || hyps_has?(proof.hyps, link)
  raise "circuit proof retained a cyclic definition or unused hint"
if graph.circuit(output, [k.assume(link)], 0) != nil || graph.circuit(output, [k.assume(gate), k.assume(x)], 0) != nil
  raise "a cycle or missing input reused an earlier proof"
needed = k.eq_tm(peer, k.bin("∨", x, hint.concl))
proof = graph.circuit(peer, [k.assume(needed), hint], 1)
if proof == nil || !tm_eq(proof.concl, peer) || proof.tags != ["axiom:redundant"] || proof.hyps.size != 1 || !hyps_has?(proof.hyps, needed)
  raise "a decisive right input lost its hint or equation"
target = k.bin("⇒", x, k.bin("⇒", k.neg_tm(y), output))
proof = graph.prove(Goal.new([], [["gate", gate]], target), [])
if proof == nil || !tm_eq(proof.concl, target) || proof.hyps.size != 1 || !hyps_has?(proof.hyps, gate)
  raise "circuit proof failed to discharge its input assumptions"

# No input has a fixed truth value. The two outputs agree because
# x ∧ ¬y is the negation of x ⇒ y. Reversing the implication changes
# the function even though both inputs have the same hash.
dual = k.eq_tm(k.neg_tm(peer), k.bin("⇒", x, y))
swapped = k.eq_tm(k.neg_tm(peer), k.bin("⇒", y, x))
proof = graph.circuit(link, [k.assume(gate), k.assume(dual), hint], 1)
if proof == nil || !tm_eq(proof.concl, link) || !proof.tags.empty?() || proof.hyps.size != 2
  raise "failed to prove equivalent outputs with symbolic inputs"
if !hyps_has?(proof.hyps, gate) || !hyps_has?(proof.hyps, dual)
  raise "symbolic gate proof lost its equations"
if graph.circuit(link, [k.assume(gate), k.assume(swapped)], 0) != nil
  raise "a hash collision reversed a symbolic implication"

# Match (x ∧ c) ∨ (x ∧ d) against x ∧ (c ∨ d) across named gates.
# Both sides need the definitions of their intermediate outputs.
ac = atoms[4]
ad = atoms[5]
either = atoms[6]
parts = [k.eq_tm(ac, k.bin("∧", x, atoms[2])), k.eq_tm(ad, k.bin("∧", x, atoms[3])),
         k.eq_tm(either, k.bin("∨", atoms[2], atoms[3])), k.eq_tm(output, k.bin("∨", ac, ad))]
factored = k.eq_tm(peer, k.bin("∧", x, either))
changed = k.eq_tm(peer, k.bin("∧", y, either))
defs = parts.map -> (p) k.assume(p)
proof = graph.circuit(link, defs + [k.assume(factored), hint], 1)
if proof == nil || !tm_eq(proof.concl, link) || !proof.tags.empty?() || proof.hyps.size != 5
  raise "regrouped gates lost a definition or retained an unused hint"
(parts + [factored]).each -> (p)
  if !hyps_has?(proof.hyps, p)
    raise "missing assumption from a regrouped circuit"
unrelated = k.assume(mk_var("extra", ty_bool))
proof = graph.circuit(link, defs + [k.assume(factored), unrelated, hint], 1)
if proof == nil || proof.hyps.size != 5 || hyps_has?(proof.hyps, unrelated.concl) || !proof.tags.empty?()
  raise "an unrelated input suppressed regrouping or leaked into the proof"
if graph.circuit(link, defs + [k.assume(changed)], 0) != nil || graph.assignment != nil
  raise "a colliding input made distinct factorizations equal"
opposite = k.eq_tm(peer, k.bin("⇒", x, k.neg_tm(either)))
proof = graph.circuit(k.neg_tm(link), defs + [k.assume(opposite)], 0)
if proof == nil || !tm_eq(proof.concl, k.neg_tm(link)) || !hyps_has?(proof.hyps, opposite)
  raise "failed to recognize complementary regrouped gates"

# The first gate makes the output true only with the tagged hint.
# The other definition then rules out the conjunction, in either order.
first_gate = k.eq_tm(output, k.bin("∨", hint.concl, x))
other_gate = k.eq_tm(k.bin("∧", y, atoms[2]), k.neg_tm(output))
target = k.neg_tm(atoms[2])
[[first_gate, other_gate], [other_gate, first_gate]].each -> (pair)
  premises = [k.assume(pair[0]), k.assume(pair[1]), k.assume(y)]
  if graph.circuit(target, premises, 0) != nil
    raise "two gate definitions proved a claim without their input"
  proof = graph.circuit(target, premises + [hint], 1)
  if proof == nil || !tm_eq(proof.concl, target) || proof.tags != ["axiom:redundant"] || proof.hyps.size != 3
    raise "lost a shared output condition or its hint"
  premises.each -> (th)
    if !hyps_has?(proof.hyps, th.concl)
      raise "a shared output proof discharged a defining premise"

# Assuming one output must not hide the definition relating it to
# another one. The reconstructed implication discharges that assumption.
target = k.bin("⇒", output, peer)
proof = graph.prove(Goal.new([], [["h", gate], ["d", dual]], target), [hint])
if proof == nil || !tm_eq(proof.concl, target) || !proof.tags.empty?() || proof.hyps.size != 2
  raise "output condition leaked an assumption or an unused hint"
if !hyps_has?(proof.hyps, gate) || !hyps_has?(proof.hyps, dual)
  raise "output condition dropped a defining equation"
if graph.circuit(peer, [k.assume(gate), k.assume(swapped), k.assume(output)], 0) != nil || graph.assignment != nil
  raise "output comparison confused colliding inputs or exposed an abstract row"

# A disjunctive hint relates the output to an independent proposition.
colors = s.theorems["colors"]
red_gate = k.eq_tm(colors.concl.a.b, gate.b)
target = k.bin("∨", colors.concl.b, peer)
proof = graph.circuit(target, [k.assume(red_gate), k.assume(dual), hint, colors], 2)
if proof == nil || !tm_eq(proof.concl, target) || proof.tags != ["axiom:colors"] || proof.hyps.size != 2
  raise "output comparison lost a disjunctive hint or retained an unused one"
if !hyps_has?(proof.hyps, red_gate) || !hyps_has?(proof.hyps, dual)
  raise "output comparison discharged a defining equation"

# The direct comparison sees just the factored side. Only the output
# comparison has enough gates to regroup the disjunctive hint.
red_sum = k.eq_tm(colors.concl.a.b, parts[3].b)
facts = [k.assume(red_sum), k.assume(factored), defs[0], defs[1], defs[2]]
proof = graph.circuit(target, facts + [hint, colors], 2)
if proof == nil || !tm_eq(proof.concl, target) || proof.tags != ["axiom:colors"] || proof.hyps.size != 5
  raise "regrouping under a condition lost the hint or its equations"
facts.each -> (fact)
  if !hyps_has?(proof.hyps, fact.concl)
    raise "regrouping under a condition discharged an input"

# More than six output columns and sixteen premises. User variables
# deliberately share names with the graph's temporary columns.
chain_facts = [k.assume(red_gate), k.assume(dual), k.assume(k.bin("⇒", colors.concl.b, peer))]
last = peer
18.times -> (index)
  wire = mk_var("p" + index.to_s, ty_bool)
  chain_facts.push(k.assume(k.bin("⇒", last, wire)))
  last = wire
proof = graph.circuit(last, chain_facts + [hint, colors], 2)
if proof == nil || !tm_eq(proof.concl, last) || proof.tags != ["axiom:colors"] || proof.hyps.size != chain_facts.size
  raise "wide output proof lost a condition or retained an unused hint"
chain_facts.each -> (th)
  if !hyps_has?(proof.hyps, th.concl)
    raise "an abstract column escaped into a circuit proof"
chain_facts[1] = k.assume(swapped)
if graph.circuit(last, chain_facts + [colors], 1) != nil || graph.assignment != nil
  raise "wide output proof merged colliding inputs or returned an abstract witness"

enabled = k.eq_tm(output, k.bin("∧", x, hint.concl))
target = k.eq_tm(output, x)
proof = graph.circuit(target, [k.assume(enabled), hint], 1)
if proof == nil || !tm_eq(proof.concl, target) || proof.tags != ["axiom:redundant"] || proof.hyps.size != 1 || !hyps_has?(proof.hyps, enabled)
  raise "a new hint failed to resolve a previously symbolic input"

# The hint makes the implication false, forcing output and denying c.
# Follow a signed alias back through a false disjunction, then use x and
# ¬c to prove a different output. The colliding y must stay false.
source = k.eq_tm(k.neg_tm(hint.concl), k.bin("⇒", output, atoms[2]))
alias_eq = k.eq_tm(output, k.neg_tm(peer))
leaf = k.eq_tm(k.bin("∨", k.neg_tm(x), y), peer)
result_gate = k.eq_tm(atoms[3], k.bin("∧", x, k.neg_tm(atoms[2])))
inverse = [source, alias_eq, leaf, result_gate].map -> (t) k.assume(t)
if graph.circuit(atoms[3], inverse, 0) != nil || graph.circuit(y, inverse + [hint], 1) != nil
  raise "backward propagation invented an input"
proof = graph.circuit(atoms[3], inverse + [unrelated, hint], 1)
if proof == nil || !tm_eq(proof.concl, atoms[3]) || proof.tags != ["axiom:redundant"] || proof.hyps.size != inverse.size
  raise "backward propagation lost its hint or used an unrelated fact"
inverse.each -> (th)
  if !hyps_has?(proof.hyps, th.concl)
    raise "backward propagation discharged a defining equation"
[y, k.neg_tm(x)].each -> (wrong)
  proof = graph.circuit(k.false_tm, inverse + [k.assume(wrong), hint], 1)
  if proof == nil || proof.concl.op != OP_FALSE || !hyps_has?(proof.hyps, wrong) || proof.tags != ["axiom:redundant"]
    raise "a conflicting input escaped backward propagation"
  if hyps_has?(proof.hyps, result_gate)
    raise "an unrelated output entered the contradiction"

# The disjunction can arrive before or after ¬x. Once it forces y,
# both waiting rules must fire. The input hashes collide deliberately.
choice = k.bin("∨", x, y)
rules = [k.assume(k.bin("⇒", y, atoms[2])), k.assume(k.bin("∨", atoms[3], k.neg_tm(y)))]
target = k.bin("∧", atoms[2], atoms[3])
[k.bin("∧", choice, k.neg_tm(x)), k.bin("∧", k.neg_tm(x), choice)].each -> (body)
  facts = rules + [k.assume(k.eq_tm(hint.concl, body))]
  if graph.circuit(target, facts, 0) != nil
    raise "a choice was resolved without its output"
  proof = graph.circuit(target, facts + [unrelated, hint], 1)
  if proof == nil || !tm_eq(proof.concl, target) || proof.tags != ["axiom:redundant"] || proof.hyps.size != facts.size
    raise "a delayed choice failed to wake both rules with the required hint"
  facts.each -> (th)
    if !hyps_has?(proof.hyps, th.concl)
      raise "resolving a choice lost a premise"
allow_x = k.eq_tm(hint.concl, k.bin("∧", choice, x))
if graph.circuit(target, rules + [k.assume(allow_x), hint], 1) != nil
  raise "a satisfied disjunction forced its other arm"

# There is no initial literal. A denied disjunction supplies the first
# two values, and the gate still needs both of them to force y.
start = k.neg_tm(k.bin("∨", k.neg_tm(output), x))
proof = graph.circuit(y, [k.assume(k.eq_tm(output, choice)), k.assume(start)], 0)
if proof == nil || !tm_eq(proof.concl, y) || proof.hyps.size != 2 || !proof.tags.empty?()
  raise "a compound premise failed to start propagation"

# Seven variables force the first table to overflow. Repeated formulas
# then occupy one column, even across the goal and a supplied premise.
compound = k.bin("∧", t, x)
other = k.bin("∧", t, y)
if compound.h != other.h || tm_eq(compound, other)
  raise "expected colliding compound hashes"
table = PropositionTable.new(s.d)
wrong = k.bin("⇒", compound, other)
if table.prove(Goal.new([], [], wrong), []) != nil || !table.overflow || table.assignment != nil
  raise "abstract columns merged or produced a counterexample"
valid = k.bin("⇒", atoms[0], t)
table = PropositionTable.new(s.d)
if table.prove(Goal.new([], [], valid), []) != nil || !table.overflow || table.assignment != nil
  raise "an abstract row refuted a true implication"

# Reuse a single schema with different compound arguments, including
# a variable named like a column. Only the current premises may escape.
column = mk_var("p0", ty_bool)
[compound, other].each -> (p)
  rule = k.bin("⇒", p, column)
  table = PropositionTable.new(s.d)
  proof = table.prove(Goal.new([], [["h", p]], column), [k.assume(rule)])
  if proof == nil || table.overflow || !tm_eq(proof.concl, column) || proof.hyps.size != 2
    raise "shared compound rule failed"
  if !hyps_has?(proof.hyps, p) || !hyps_has?(proof.hyps, rule) || !proof.tags.empty?()
    raise "cached rule lost or retained a premise"

left = k.bin("∧", x, atoms[0])
right = k.bin("∧", y, atoms[0])
if PropositionReorder.new(k).prove(left, right) != nil
  raise "a hash collision merged distinct conjuncts"
if PropositionReorder.new(k).prove(left, k.bin("∨", x, atoms[0])) != nil
  raise "conjunction and disjunction must have distinct labels"
lhs = k.bin("∨", left, right)
rhs = k.bin("∨", right, k.bin("∨", left, right))
proof = PropositionReorder.new(k).prove(lhs, rhs)
if proof == nil || !proof.hyps.empty?() || !proof.tags.empty?() || !tm_eq(proof.concl, k.eq_tm(lhs, rhs))
  raise "reordered proof lost an arm or left a premise"
proof = PropositionReorder.new(k).from_fact([k.assume(left), k.assume(lhs)], rhs)
if proof == nil || proof.hyps.size != 1 || !hyps_has?(proof.hyps, lhs) || !tm_eq(proof.concl, rhs)
  raise "reordered fact must keep exactly the premise it used"
branch = PropositionTableau.new(prover)
g = Goal.new([["x", x], ["y", y]], [["h", k.bin("∨", x, y)]], x)
if branch.prove(g, []) != nil || branch.assignment == nil || branch.assignment[x.vkey].op != OP_FALSE || branch.assignment[y.vkey].op != OP_TRUE
  raise "a colliding proposition or a sibling fact closed the open case"
branch = PropositionTableau.new(prover)
if branch.prove(g.add_hyp("k", k.neg_tm(y)), []) == nil
  raise "lost a colliding proposition"

# Both over-budget paths must return without proposing any assignment.
facts = []
while facts.size < 65
  facts.push(["h" + facts.size.to_s, x])
branch = PropositionTableau.new(prover)
if branch.prove(Goal.new([], facts, x), []) != nil || branch.assignment != nil
  raise "tableau premise budget was ignored"
big = x
i = 0
while i < 9
  big = k.bin("∧", big, big)
  i += 1
branch = PropositionTableau.new(prover)
if branch.prove(Goal.new([], [], big), []) != nil || branch.assignment != nil
  raise "tableau formula budget was ignored"

# Exercise the last atom, pivot and source bit. With one premise missing,
# the last variable must be false to refute the goal.
vars = []
facts = []
chain = k.truth_tm
while vars.size < 32
  name = "p" + vars.size.to_s
  v = mk_var(name, ty_bool)
  vars.push([name, v])
  facts.push(["h" + facts.size.to_s, v])
  chain = k.eq_tm(chain, v)
proof = PropositionParity.new(s.d).prove(Goal.new(vars, facts, chain), [])
if proof == nil || !tm_eq(proof.concl, chain) || proof.hyps.size != 32 || !proof.tags.empty?()
  raise "lost a parity premise"
open = Goal.new(vars, arr_sub(facts, 0, 31), chain)
solver = PropositionParity.new(s.d)
if solver.prove(open, []) != nil || solver.assignment == nil || solver.assignment[vars[31][1].vkey].op != OP_FALSE
  raise "bad last parity pivot"
if prover.checked_assignment(open, [], solver.assignment, 32) == nil
  raise "last parity pivot did not refute the original goal"

too_many = k.eq_tm(chain, x)
large = x
i = 0
while i < 8
  large = k.eq_tm(large, large)
  i += 1
collision = k.eq_tm(k.eq_tm(x, y), k.truth_tm)
controls = [Goal.new([], [], collision), Goal.new([], [], too_many),
            Goal.new([], [], large), Goal.new(vars, facts + [["extra", x]], chain)]
controls.each -> (control)
  solver = PropositionParity.new(s.d)
  if solver.prove(control, []) != nil || solver.assignment != nil
    raise "a parity collision or limit produced a result"

# A long path needs every link. Breaking the middle edge must give
# two independent components and a recheckable assignment.
vars = []
links = []
while vars.size < 128
  name = "q" + vars.size.to_s
  v = mk_var(name, ty_bool)
  if !vars.empty?()
    links.push(["u" + vars.size.to_s, k.bin("⇒", vars.last[1], v)])
  vars.push([name, v])
claim = k.bin("⇒", vars[0][1], vars.last[1])
proof = PropositionImplications.new(prover).prove(Goal.new(vars, links, claim), [])
if proof == nil || !tm_eq(proof.concl, claim) || proof.hyps.size != links.size || !proof.tags.empty?()
  raise "incomplete implication path"
gap = Goal.new(vars, arr_sub(links, 0, 63) + arr_sub(links, 64, 63), claim)
graph = PropositionImplications.new(prover)
if graph.prove(gap, []) != nil || graph.assignment == nil || prover.checked_assignment(gap, [], graph.assignment, 128) == nil
  raise "missing counterexample to broken implication path"

# Six compound columns all required true leave only the sign bit.
# Repeat the facts as hints so the outer table sees the shared columns.
requirements = []
hints = []
i = 0
while i < 12
  pair = k.bin("∧", vars[i][1], vars[i + 1][1])
  requirements.push(["pair" + i.to_s, pair])
  hints.push(k.assume(pair))
  i += 2
last_row = Goal.new(vars, requirements, k.false_tm)
table = PropositionTable.new(s.d)
if table.prove(last_row, hints) != nil || !table.overflow || table.assignment == nil
  raise "lost the last row of the outer table"
if prover.checked_assignment(last_row, hints, table.assignment, 128) == nil
  raise "the lifted assignment did not satisfy the original facts"
if table.assignment[vars.last[1].vkey].op != OP_FALSE
  raise "an unconstrained proposition should default to false"

# Conflicting demands must leave proof search available, including
# when a supplied hint is the only reason the goal holds.
choice = vars[0][1]
i = 1
while i < vars.size
  choice = k.bin("∨", choice, vars[i][1])
  i += 1
open_choice = Goal.new(vars, [], choice)
table = PropositionTable.new(s.d)
if table.prove(open_choice, []) != nil || prover.checked_assignment(open_choice, [], table.assignment, 128) == nil
  raise "missing 128-variable counterexample"
table = PropositionTable.new(s.d)
if table.prove(open_choice, [k.assume(vars[0][1])]) != nil || table.assignment != nil || !table.overflow
  raise "a hint contradicted the proposed assignment"
table = PropositionTable.new(s.d)
over_limit = Goal.new(vars + [["extra", x]], [], choice)
if table.prove(over_limit, []) != nil || table.assignment != nil
  raise "exceeded the witness variable limit"

# Denying the goal fixes the first twelve variables to false. Each
# premise then forces the other arm, even when the false variable is
# inside a compound expression. Check both branch orders.
target = vars[0][1]
choices = []
i = 0
while i < 12
  x_i = vars[i][1]
  if i > 0
    target = k.bin("∨", target, x_i)
  blocked = k.bin("∧", vars[i + 12][1], x_i)
  required = vars[i + 24][1]
  clause = i % 2 == 0 ? k.bin("∨", blocked, required) : k.bin("∨", required, blocked)
  choices.push(["choice" + i.to_s, clause])
  i += 1
forced = Goal.new(vars, choices, target)
table = PropositionTable.new(s.d)
if table.prove(forced, []) != nil || table.assignment == nil || prover.checked_assignment(forced, [], table.assignment, 128) == nil
  raise "lost the forced alternatives in a compound choice"
different = k.neg_tm(k.eq_tm(vars[0][1], vars[1][1]))
table = PropositionTable.new(s.d)
if table.prove(forced, [k.assume(different)]) != nil || !table.overflow || table.assignment != nil
  raise "a denied equivalence contradicted two fixed variables"

# The only fact that blocks the twelve alternatives now comes last.
# It must still reach every deferred choice, even as a supplied hint.
late = Goal.new(vars, choices, k.false_tm)
blockers = [k.assume(k.neg_tm(target))]
table = PropositionTable.new(s.d)
if table.prove(late, blockers) != nil || table.assignment == nil || prover.checked_assignment(late, blockers, table.assignment, 128) == nil
  raise "missed choices forced by a later hint"

# Add 115 distinct facts, leaving exactly one place for the hint. The
# proof table has overflowed, but a concrete witness is still possible.
i = 12
while i < 127
  late = late.add_hyp("extra" + i.to_s, vars[i][1])
  i += 1
table = PropositionTable.new(s.d)
if table.prove(late, blockers) != nil || !table.overflow || table.assignment == nil || prover.checked_assignment(late, blockers, table.assignment, 128) == nil
  raise "lost the witness at the premise limit"
table = PropositionTable.new(s.d)
if table.prove(late, blockers + [k.assume(vars[127][1])]) != nil || !table.overflow || table.assignment != nil
  raise "hints must count toward the witness premise limit"
table = PropositionTable.new(s.d)
if table.prove(late, [k.assume(k.neg_tm(vars[126][1]))]) != nil || !table.overflow || table.assignment != nil
  raise "conflicting final hint must leave proof search available"

# A final hint fixes the output. Its defining equation forces both
# children, even when the equation itself or the named wire is negated.
gates = []
i = 1
while i < 48
  prev = vars[i - 1][1]
  wire = vars[i][1]
  arg = vars[i + 48][1]
  rhs = k.bin("∨", k.neg_tm(prev), arg)
  eq = i % 2 == 0 ? k.eq_tm(rhs, k.neg_tm(wire)) : k.neg_tm(k.eq_tm(wire, rhs))
  gates.push(["gate" + i.to_s, eq])
  i += 1
required = k.assume(vars[47][1])
backward = Goal.new(vars, gates, k.false_tm)
assignment = PropositionWitness.new(k).find(backward, [required])
if assignment == nil || prover.checked_assignment(backward, [required], assignment, 128) == nil
  raise "a forced output lost its inputs"
if PropositionWitness.new(k).find(backward, [required, k.assume(vars[49][1])]) != nil
  raise "a forced input contradicted a hint"

# A late premise should reach the chain through every form of the
# trigger, without a second solver recovering a missed assignment.
trigger = vars[100][1]
end_gate = vars[47][1]
off = k.neg_tm(trigger)
denied = k.neg_tm(end_gate)
rules = [k.bin("⇒", trigger, end_gate), k.bin("⇒", denied, off),
         k.bin("∨", off, end_gate), k.neg_tm(k.bin("∧", denied, trigger))]
rules.each -> (rule)
  active = backward.add_hyp("rule", rule)
  start = [k.assume(trigger)]
  assignment = PropositionWitness.new(k).find(active, start)
  if assignment == nil || prover.checked_assignment(active, start, assignment, 128) == nil
    raise "a late trigger failed to reach the gate chain"

# The last two conditions initially wait on the same input. When it
# arrives, one must wait again for a second input. Their conclusions
# force the gate chain without any speculative choice of wire values.
pin = vars[101][1]
mid = vars[102][1]
last_pin = vars[103][1]
seed = k.bin("⇒", k.bin("∧", trigger, pin), mid)
step = k.bin("⇒", k.eq_tm(mid, pin), last_pin)
enable = k.bin("∧", mid, last_pin)
finish = k.bin("⇒", enable, end_gate)
guarded = backward.add_hyp("seed", seed).add_hyp("step", step).add_hyp("finish", finish)
start = [k.assume(pin), k.assume(trigger)]
assignment = PropositionWitness.new(k).find(guarded, start)
if assignment == nil || prover.checked_assignment(guarded, start, assignment, 128) == nil
  raise "a compound condition failed to wake the gate chain"
if PropositionWitness.new(k).find(guarded, start + [k.assume(vars[49][1])]) != nil
  raise "an inconsistent gate input survived a compound condition"

# Only rows 1 and 2 allow y. The same equation is true on row 1 and
# false on row 2. Forcing x as well leaves just row 2.
relation = k.eq_tm(k.neg_tm(x), y)
columns = [PropFormula.new(x, 5, OP_NONE), PropFormula.new(relation, 3, OP_NONE),
           PropFormula.new(y, 7, OP_NONE), PropFormula.new(k.neg_tm(k.neg_tm(x)), 7, OP_NONE)]
sample = Goal.new([["x", x], ["y", y]], [], k.false_tm)
assignment = PropositionWitness.new(k).find(sample, [], 7, columns)
if assignment == nil || assignment[x.vkey].op != OP_TRUE || assignment[y.vkey].op != OP_TRUE
  raise "a signed equation mixed the demands of different rows"
if PropositionWitness.new(k).find(sample, [], 3, columns) != nil
  raise "a contradictory pair of rows survived backward propagation"

# A single input can activate several pending constraints, including
# distinct definitions of the same variable. Each arm is required.
fan = [k.eq_tm(x, atoms[0]), k.eq_tm(atoms[1], x), k.bin("⇒", x, atoms[2]),
       k.bin("⇒", atoms[3], k.neg_tm(x)), k.bin("∨", k.neg_tm(x), atoms[4]),
       k.neg_tm(k.bin("∧", atoms[5], x))]
pins = [["x", x]] + (atoms.map -> (a) [a.name, a])
expected_bits = [OP_TRUE, OP_TRUE, OP_TRUE, OP_FALSE, OP_TRUE, OP_FALSE]
branches = Goal.new(pins, [], k.false_tm)
fan.each_with_index -> (term, j) branches = branches.add_hyp("branch" + j.to_s, term)
start = [k.assume(x)]
assignment = PropositionWitness.new(k).find(branches, start)
if assignment == nil || prover.checked_assignment(branches, start, assignment) == nil
  raise "a shared input lost a pending constraint"
expected_bits.each_with_index -> (op, j)
  if assignment[atoms[j].vkey].op != op
    raise "a shared input propagated the wrong polarity"

# The low four rows enumerate x and y. The high four repeat them
# with the result required true. Check each operand order, including
# impossible rows and a result with no unassigned arm.
ops = [[k.bin("∧", x, y), 0x88], [k.bin("∨", x, y), 0xee],
       [k.bin("⇒", x, y), 0xdd], [k.eq_tm(x, y), 0x99]]
left = PropFormula.new(x, 0xaa, OP_NONE)
right = PropFormula.new(y, 0xcc, OP_NONE)
ops.each -> (pair)
  result = PropFormula.new(pair[0], 0xf0, OP_NONE)
  impossible = pair[1] ^ 0xf0
  [[result, left, right], [result, right, left]].each -> (order)
    if PropositionWitness.new(k).find(sample, [], impossible, order) != nil
      raise "an impossible connective row survived"
    8.times -> (j)
      bit = 1 << j
      if (impossible & bit) == 0
        assignment = PropositionWitness.new(k).find(sample, [], bit, order)
        if assignment == nil || (assignment[x.vkey].op == OP_TRUE) != ((j & 1) != 0) ||
            (assignment[y.vkey].op == OP_TRUE) != ((j & 2) != 0)
          raise "propagation lost a valid connective row"

# Denying q0 makes this chain alternate. Each alias appears before
# the expression that determines it, in reverse dependency order.
equations = []
i = 24
while i > 0
  output = vars[i + 24][1]
  gate = k.neg_tm(k.bin("∨", vars[i - 1][1], vars[0][1]))
  equations.push(["alias" + i.to_s, k.eq_tm(vars[i][1], output)])
  equations.push(["gate" + i.to_s, k.eq_tm(output, gate)])
  i -= 1
network = Goal.new(vars, equations, vars[0][1])
table = PropositionTable.new(s.d)
if table.prove(network, []) != nil || table.assignment == nil || prover.checked_assignment(network, [], table.assignment, 128) == nil
  raise "lost a dependency through an alias"

# Close the cycle with a second equation for q1. Both the cycle and
# the original definition must be checked, whichever is visited first.
cycle = k.eq_tm(vars[1][1], k.neg_tm(vars[24][1]))
looped = network.add_hyp("wrap", cycle)
table = PropositionTable.new(s.d)
if table.prove(looped, []) != nil || table.assignment == nil || prover.checked_assignment(looped, [], table.assignment, 128) == nil
  raise "a consistent cycle lost its witness"
table = PropositionTable.new(s.d)
if table.prove(network, [k.assume(k.neg_tm(cycle))]) != nil || !table.overflow || table.assignment != nil
  raise "a contradictory second definition was ignored"

graph = PropositionImplications.new(prover)
if graph.prove(g, []) != nil || graph.assignment == nil || graph.assignment[x.vkey].op != OP_FALSE || graph.assignment[y.vkey].op != OP_TRUE
  raise "colliding vertices in implication graph"
ternary = k.bin("∨", x, k.bin("∨", y, atoms[0]))
wide = Goal.new([["x", x], ["y", y], ["a", atoms[0]]], [["h", ternary]], x)
graph = PropositionImplications.new(prover)
if graph.prove(wide, []) != nil || graph.assignment == nil || prover.checked_assignment(wide, [], graph.assignment) == nil
  raise "missing three-way counterexample"
compound = k.bin("∨", x, k.bin("∧", y, atoms[0]))
nested = Goal.new(wide.fixes, [["h", compound]], x)
graph = PropositionImplications.new(prover)
if graph.prove(nested, []) != nil || graph.assignment == nil || prover.checked_assignment(nested, [], graph.assignment) == nil
  raise "missing nested counterexample"
closed = nested.add_hyp("no", k.neg_tm(atoms[0]))
proof = PropositionImplications.new(prover).prove(closed, [])
if proof == nil || !tm_eq(proof.concl, x) || proof.hyps.size != 2 || !proof.tags.empty?()
  raise "the proof did not discharge the compound arm"

# The number of premises alone does not measure the width of a choice.
choice = k.bin("∧", vars[0][1], vars[1][1])
target = vars[1][1]
i = 2
while i < 40
  choice = k.bin("∨", choice, k.bin("∧", vars[i][1], vars[i + 1][1]))
  target = k.bin("∨", target, vars[i + 1][1])
  i += 2
single = Goal.new(arr_sub(vars, 0, 40), [["choices", choice]], target)
if !prop_implication_candidate?(single, []) || PropositionImplications.new(prover).prove(single, []) == nil
  raise "missed a single premise with many alternatives"

# Charge the repeated subtree once. A huge input or a generated pair
# crossing the clause limit must still leave the other tactics available.
group = k.bin("∨", x, big)
facts = [["no", k.neg_tm(x)]]
while facts.size < 4
  facts.push(["h" + facts.size.to_s, group])
if PropositionImplications.new(prover).prove(Goal.new([], facts, x), []) == nil
  raise "missed a shared compound arm"
while facts.size < 10
  facts.push(["h" + facts.size.to_s, group])
pair = k.bin("∧", compound, compound)
many = []
while many.size < 254
  many.push(["h" + many.size.to_s, pair])
[facts, many].each -> (premises)
  graph = PropositionImplications.new(prover)
  if graph.prove(Goal.new([], premises, x), []) != nil || graph.assignment != nil
    raise "clause expansion ignored a search bound"
<< "Propositional proof and counterexample checks passed"
