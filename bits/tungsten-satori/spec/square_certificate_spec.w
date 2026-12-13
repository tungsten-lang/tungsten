use ../lib/satori
use proof_source

s = Session.new(".")
s.no_cache = true
s.quiet = true
s.run_import("core")
root = "bits/tungsten-satori/spec/square_certificate"
s.run_file(root + ".sat")
if s.failures != 0
  raise "square certificates failed"
proof_source_blocks(root + ".sat").each -> (block)
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || th.tags != ["oracle:arith"]
    raise "unexpected square certificate dependencies for " + block[0]

s.run_source("axiom shift (u v : ℚ) : u < v\n+ marked (a b c d u v : ℚ) : u+(a*c+b*d)^2 < v+(a^2+b^2)*(c^2+d^2) := by nlinarith \[shift u v]\n")
th = s.theorems["marked"]
if th == nil || !th.hyps.empty?() || th.tags != ["axiom:shift", "oracle:arith"]
  raise "lost the premise that supplies a strict margin"

proof_source_blocks(root + "_failure.sat").each -> (block)
  before = s.failures
  s.run_source(block[1].join("\n") + "\n")
  if s.failures != before + 1 || s.theorems[block[0]] != nil
    raise "accepted false square certificate " + block[0]
<< "Square certificates passed"
