use ../lib/satori
use proof_source

root = "bits/tungsten-satori/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat", "function", "list"].each -> (name) s.run_import(name)
s.run_file(root + "spec/confluence.sat")
if s.failures != 0
  raise "confluence proofs failed"

# Only examples asking auto to synthesize a rank use arithmetic.
arithmetic = ["join_lex", "confluence_by_rank", "normal_rank"]
["prelude/confluence", "spec/confluence"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    if !block[1][0].starts_with?("+ ")
      next
    name = block[0]
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open proof " + name
    tags = arithmetic.include?(name) ? ["oracle:arith"] : []
    if th.tags.size != tags.size || !tags.all?(-> (tag) th.tags.include?(tag))
      raise "unexpected dependencies for " + name + " " + th.tags.join(", ")

# The earlier meeting needs an extra step. Only the edges of the
# shorter route should survive, even with a diamond proof available.
s.run_source("opaque branch : ℕ → ℕ → Prop\n" +
  "axiom edge_left : branch 0 2\naxiom edge_right : branch 1 2\n" +
  "axiom extra_left : branch 0 3\naxiom extra_step : branch 3 4\n" +
  "axiom extra_right : branch 1 4\naxiom extra_square : relation.diamond branch\n" +
  "+ shortest_join : relation.joinable branch 0 1 := by\n" +
  "  auto \[extra_left, extra_step, extra_right, extra_square, edge_left, edge_right]\n")
proof = s.theorems["shortest_join"]
if proof == nil || proof.tags.size != 2 || !proof.tags.include?("axiom:edge_left") || !proof.tags.include?("axiom:edge_right")
  raise "unused edges or confluence evidence in shortest join"

bad = parse_program(File.read(root + "spec/confluence_failure.sat"))
models = ["fork_alone", "disconnected", "zigzag_alone", "ranked_separate"]
count = 0
bad.each -> (cmd)
  if cmd.kind == :import
    next
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed") || msg.include?("no natural rank") ||
      msg.include?("counterexample:") != models.include?(cmd.name)
    raise "wrong result for " + cmd.name + " " + msg
  count += 1
if count != 20
  raise "missing confluence controls"
<< "Confluence, common descendants and unique terminal states passed"
