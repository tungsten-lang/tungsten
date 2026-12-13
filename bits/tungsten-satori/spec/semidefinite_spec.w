use ../lib/satori
use proof_source

s = Session.new(".")
s.no_cache = true
s.quiet = true
s.run_import("core")
root = "bits/tungsten-satori/spec/semidefinite"
s.run_file(root + ".sat")
if s.failures != 0
  raise "semidefinite proof failed"
proof_source_blocks(root + ".sat").each -> (block)
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || th.tags != ["oracle:arith"]
    raise "unexpected semidefinite dependencies for " + block[0]

s.run_source("axiom gap (a b : ℚ) : a < b\n+ supplied (x y z a b : ℚ) : x^2*y^2+2*x*y*z^2+a < x^4+y^4+z^4+b := by nlinarith \[gap a b]\n")
th = s.theorems["supplied"]
if th == nil || !th.hyps.empty?() || th.tags != ["axiom:gap", "oracle:arith"]
  raise "lost the strict premise"

proof_source_blocks(root + "_failure.sat").each -> (block)
  before = s.failures
  s.run_source(block[1].join("\n") + "\n")
  if s.failures != before + 1 || s.theorems[block[0]] != nil
    raise "accepted invalid certificate " + block[0]
<< "Semidefinite certificates passed"
