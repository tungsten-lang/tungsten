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
  "wide_gap" => "a = True, b = True, c = True, d = True, e = False, f = False, g = False, h = False"}
bad = parse_program(File.read("bits/tungsten-satori/spec/proposition_table_failure.sat"))
if bad.size != expected.size + 4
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
<< "Propositional proof and counterexample checks passed"
