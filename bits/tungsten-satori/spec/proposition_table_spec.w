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
  expected = name == "with_hint" ? ["axiom:colors"] : []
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
  "invalid_branch" => "p = False, q = False"}
bad = parse_program(File.read("bits/tungsten-satori/spec/proposition_table_failure.sat"))
if bad.size != expected.size + 3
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
if table.prove(Goal.new([], [], t), []) != nil || table.assignment != nil
  raise "seven independent atoms fit into six columns"
<< "Propositional proof and counterexample checks passed"
