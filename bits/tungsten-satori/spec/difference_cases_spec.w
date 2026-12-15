use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
path = "bits/tungsten-satori/spec/difference_cases.sat"
s.run_file(path)
proof_source_blocks(path).each -> (block)
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || !tm_frees(th.concl).empty?() || th.tags != ["oracle:arith"]
    raise "open difference case: " + block[0]

# The last pair is supplied by a hint. The counting proof can exchange
# variables in its abstract subproof, but must retain that dependency.
s.run_source("opaque apart : ℕ → ℕ → Prop\naxiom ne_of_apart (a b : ℕ) : apart a b → a ≠ b\n")
claim = " (a b c d : ℕ) (h : apart a d) (caps : a ≤ 2 ∧ b ≤ 2 ∧ c ≤ 2 ∧ d ≤ 2) (pairs : a ≠ b ∧ a ≠ c ∧ b ≠ c ∧ b ≠ d ∧ c ≠ d) : False := by omega"
s.run_source("+ with_last" + claim + " \[ne_of_apart a d h]\n")
th = s.theorems["with_last"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || !tm_frees(th.concl).empty?() || th.tags != ["axiom:ne_of_apart", "oracle:arith"]
  raise "lost a pairwise disequality"

# A missing edge, one more slot or an even cycle admits a model.
s.run_source("+ missing_pair" + claim + "\n")
s.run_source("+ four_slots (a b c d : ℕ) (caps : a ≤ 3 ∧ b ≤ 3 ∧ c ≤ 3 ∧ d ≤ 3) (pairs : a ≠ b ∧ a ≠ c ∧ a ≠ d ∧ b ≠ c ∧ b ≠ d ∧ c ≠ d) : False := by omega\n")
s.run_source("+ even_cycle (a b c d e f : ℕ) (caps : a ≤ 1 ∧ b ≤ 1 ∧ c ≤ 1 ∧ d ≤ 1 ∧ e ≤ 1 ∧ f ≤ 1) (edges : a ≠ b ∧ b ≠ c ∧ c ≠ d ∧ d ≠ e ∧ e ≠ f ∧ f ≠ a) : False := by omega\n")
s.run_source("+ shifted_gap (a b c d : ℤ) (caps : -1 ≤ a ∧ a ≤ 1 ∧ -1 ≤ b ∧ b ≤ 1 ∧ -1 ≤ c ∧ c ≤ 1 ∧ -1 ≤ d ∧ d ≤ 1) (pairs : a ≠ b ∧ a ≠ c ∧ a + 1 ≠ d ∧ b ≠ c ∧ b ≠ d ∧ c ≠ d) : False := by omega\n")
if s.failures != 4 || ["missing_pair", "four_slots", "even_cycle", "shifted_gap"].any?(-> (name) s.theorems[name] != nil)
  raise "invalid difference refutation"
<< "Difference case checks passed"
