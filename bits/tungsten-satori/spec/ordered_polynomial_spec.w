use ../lib/satori
use proof_source

s = Session.new(".")
s.no_cache = true
s.quiet = true
s.run_import("core")
root = "bits/tungsten-satori/"
["examples/polynomial_inequalities.sat", "spec/ordered_polynomial.sat"].each -> (file)
  s.run_file(root + file)
  proof_source_blocks(root + file).each -> (block)
    th = s.theorems[block[0]]
    if th == nil || !th.hyps.empty?() || th.tags != ["oracle:arith"]
      raise "missing proof or unexpected dependencies for " + block[0]
if s.failures != 0
  raise "polynomial inequality proofs failed"

# When z is smallest we need its supplied sign. The dependency must
# survive permutation and case discharge.
s.run_source("axiom sign_hint (z : ℚ) : 0 ≤ z\n+ supplied (x y z : ℚ) (hx : 0 ≤ x) (hy : 0 ≤ y) : 3*x*y*z ≤ x^3+y^3+z^3 := by nlinarith \[sign_hint z]\n")
th = s.theorems["supplied"]
if th == nil || !th.hyps.empty?() || th.tags != ["axiom:sign_hint", "oracle:arith"]
  raise "lost the supplied sign"

s.run_source("axiom bound_hint (x : ℚ) : x^4 ≤ 0\n+ keep_hint (x y : ℚ) : x^4 ≤ y^2 := by nlinarith \[bound_hint x]\n")
th = s.theorems["keep_hint"]
if th == nil || !th.hyps.empty?() || th.tags != ["axiom:bound_hint", "oracle:arith"]
  raise "pruned a point excluded by an arithmetic hint"

proof_source_blocks(root + "spec/ordered_polynomial_failure.sat").each -> (block)
  before = s.failures
  s.run_source(block[1].join("\n") + "\n")
  if s.failures != before + 1 || s.theorems[block[0]] != nil
    raise "accepted false inequality " + block[0]
<< "Ordered polynomial and sign split certificates passed"
