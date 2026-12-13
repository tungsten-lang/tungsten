use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.load_prelude
path = "bits/tungsten-satori/spec/auto_integer_division.sat"
s.run_file(path)
if s.failures != 0
  raise "default prelude failed to prove integer division examples"
proof_source_blocks(path).each -> (block)
  if block[1][0].starts_with?("+ ")
    name = block[0]
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !tm_frees(th.concl).empty?()
      raise "open or missing division proof " + name
    hinted = ["guarded", "cancel_hint", "hinted_block"].include?(name)
    if th.tags.include?("axiom:supplied_positive") != hinted
      raise "divisor guard lost or leaked its dependency in " + name
    if !th.tags.all?(-> (tag) ["oracle:arith", "oracle:ring", "axiom:supplied_positive"].include?(tag))
      raise "unexpected division dependency in " + name

# A successful hint must not supply positivity in a later declaration.
s.run_source("+ no_guard (a : ℤ) : a % divisor < divisor := by linarith\n")
if s.failures != 1 || s.theorems["no_guard"] != nil
  raise "reused an unavailable positivity proof"
path = "bits/tungsten-satori/spec/auto_integer_division_failure.sat"
proof_source_blocks(path).each -> (block)
  before = s.failures
  s.run_source(block[1].join("\n"))
  if s.failures != before + 1 || s.theorems[block[0]] != nil
    raise "accepted an invalid division rule " + block[0]
<< "Integer division passed"
