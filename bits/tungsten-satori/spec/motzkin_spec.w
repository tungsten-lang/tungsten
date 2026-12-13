use ../lib/satori
use proof_source

s = Session.new(".")
s.no_cache = true
s.quiet = true
s.run_import("core")
root = "bits/tungsten-satori/"
["examples/motzkin.sat", "spec/motzkin.sat"].each -> (file)
  s.run_file(root + file)
  proof_source_blocks(root + file).each -> (block)
    name = block[0]
    th = s.theorems[name]
    tags = ["oracle:arith"]
    if name == "motzkin_identity"
      tags = ["oracle:ring"]
    elsif name == "motzkin_explicit"
      tags = ["oracle:arith", "oracle:ring"]
    if th == nil || !th.hyps.empty?() || th.tags != tags
      raise "missing proof or unexpected dependencies for " + name
if s.failures != 0
  raise "Motzkin proofs failed"

proof_source_blocks(root + "spec/motzkin_failure.sat").each -> (block)
  before = s.failures
  s.run_source(block[1].join("\n") + "\n")
  if s.failures != before + 1 || s.theorems[block[0]] != nil
    raise "accepted false inequality " + block[0]
<< "Motzkin certificates passed"
