use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("prelude")
path = "bits/tungsten-satori/spec/arithmetic_disjunctions.sat"
s.run_file(path)
if s.failures != 0
  raise "arithmetic disjunction failed"
proof_source_blocks(path).each -> (block)
  if !block[1][0].starts_with?("+ ")
    next
  name = block[0]
  th = s.theorems[name]
  tags = ["oracle:arith"]
  if name == "use_hint" || name == "use_hint_auto"
    tags = ["axiom:below", "oracle:arith"]
  elsif name == "gated_hint"
    tags = ["axiom:gated", "oracle:arith"]
  elsif name == "collision"
    tags.push("oracle:ring")
  if th == nil || !th.hyps.empty?() || !th.concl.cl
    raise "missing or open proof for " + name
  if th.tags != tags
    raise "wrong dependencies for " + name + ": " + th.tags.join(", ")

# All arms must be false under the same assignment. In particular the
# two propositional variables in guarded_gap cannot be conflated.
expected = {
  "left_gap" => "x = 1", "right_gap" => "x = 1",
  "missing_tie" => "x = 0, y = 0", "cycle_gap" => "a = 0, b = 0, c = 0, d = 0",
  "neq_gap" => "x = 0, y = 0, z = 0", "guarded_gap" => "a = 1, x = 1, y = 1, p = False, q = True",
  "false_square" => "x = 0", "false_band" => "x = 1/2", "offcenter" => "x = 1001"}
bad = parse_program(File.read("bits/tungsten-satori/spec/arithmetic_disjunctions_failure.sat"))
if bad.size != expected.size
  raise "missing negative disjunction cases"
bad.each -> (cmd)
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("checked counterexample: " + expected[cmd.name] + "\n")
    raise "missing counterexample for " + cmd.name + ": " + msg
<< "Arithmetic disjunction checks passed"
