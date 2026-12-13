use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/logic.sat", ["if_pos", "if_neg"]))
s.run_source(proof_declarations("bits/tungsten-satori/prelude/nat.sat", ["min", "max"]))

# Search both sides of a comparison, including nested and repeated splits.
# Only the hypotheses contain split candidates in the first and last goals.
s.run_source("+ in_fact (a b x : ℕ) (p : b ≤ a) (h : a-b = x) : x+b = a := by omega\n")
s.run_source("+ swapped (a b : ℕ) : a-b+b = b-a+a := by omega\n")
s.run_source("+ minmax (a b : ℤ) : min a b + max a b = a + b := by omega\n")
s.run_source("+ repeated (a b : ℤ) : min a b + min a b ≤ 2*a := by omega\n")
s.run_source("+ nested (a b : ℤ) : 0 ≤ (if a ≤ b then abs a else abs b) := by omega\n")
s.run_source("+ in_cond (a b x : ℤ) (h : (if a ≤ b then a else b) = x) : x ≤ a := by omega\n")
["in_fact", "swapped", "minmax", "repeated", "nested", "in_cond"].each -> (name)
  th = s.theorems[name]
  if s.failures != 0 || th == nil || th.hyps.size != 0 || th.tags != ["oracle:arith"]
    raise "missing, open or unexpected omega proof for " + name

s.run_source("+ missing (a b x : ℕ) (h : a-b = x) : x+b = a := by omega\n")
s.run_source("+ wrong (a b : ℤ) : max a b ≤ a := by omega\n")
if s.failures != 2 || s.theorems["missing"] != nil || s.theorems["wrong"] != nil
  raise "omega accepted an invalid split branch"
<< "Omega split checks passed"
