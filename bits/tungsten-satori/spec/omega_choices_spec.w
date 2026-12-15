use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/nat.sat", ["dvd"]))

# Alternatives bind tuples, not independent coordinates. Derive z before
# using w even though w's defining equality comes first in the context.
s.run_source("+ coupled (a b z w : ℤ) (hw : w = z + 3) (hz : z = a - b) (ab : a = 1 ∧ b = -1 ∨ a = 2 ∧ b = 1 ∨ a = -1 ∧ b = 1) (r : w = 1 ∨ w = 7) : a = -1 ∧ b = 1 := by omega\n")
s.run_source("+ independent (x y : ℕ) (hx : x = 2 ∨ x = 3) (hy : y = 0 ∨ y = 1) : y < x := by omega\n")
s.run_source("+ empty (x y : ℤ) (e : y = 2*x) (hx : x = 0 ∨ x = 3) (hy : y = 1 ∨ y = 5) : False := by omega\n")
s.run_source("+ given (x : ℤ) (p : Prop) (hp : p) (h : p → x = 4 ∨ x = 5) : 4 ≤ x := by omega \[h hp]\n")
["coupled", "independent", "empty", "given"].each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.tags.empty?()
    raise "expected a closed kernel proof for " + name

# Ineligible branches still reach the older arithmetic proof search.
s.run_source("+ fallback (x y : ℤ) (h : x = 2 ∨ x = 3) (p : y ≤ x) : y ≤ 3 := by omega\n")
s.run_source("+ parity (x : ℕ) (p : 2 ∣ x) (q : 2 ∣ x + 1) : False := by omega\n")
s.run_source("+ zero (x : ℤ) (p : 0 ∣ x) : x = 0 := by omega\n")
s.run_source("+ odd (x : ℤ) : ¬ 2 ∣ 2*x+1 := by omega\n")
s.run_source("+ copies (x : ℤ) (h : x < 3) (p : x < 3) (q : x < 3) (r : x < 3) (u : x < 3) (v : x < 3) (w : x < 3) (z : 2 < x) : False := by omega\n")
s.run_source("+ from_hint (x : ℤ) (p : Prop) (hp : p) (h : p → 6 ∣ x) : 3 ∣ x := by omega \[h hp]\n")
s.run_source("+ already_false (x : ℕ) (h : False) : x > 0 := by omega\n")
if s.failures != 0
  raise "omega lost arithmetic or divisibility proofs"

# One satisfying branch suffices to reject a purported proof, including
# when x has already been bound or there is a cycle in the equations.
s.run_source("+ bad_pair (a b : ℤ) (ab : a = 1 ∧ b = 2 ∨ a = 2 ∧ b = 1) : a < b := by omega\n")
s.run_source("+ bad_last (x y : ℤ) (r : x = 1 ∨ x = 2 ∨ x = 3) (e : y = 2*x) (s : y = 6 ∨ y = 9) : False := by omega\n")
s.run_source("+ cycle (x y : ℕ) (a : x = y) (b : y = x) (h : x = 1 ∨ x = 2) : y = 2 := by omega\n")
s.run_source("+ bad_div (x : ℕ) (p : 2 ∣ x) : 4 ∣ x := by omega\n")
s.run_source("+ bad_zero (x : ℤ) : 0 ∣ x := by omega\n")
s.run_source("+ missing_hint (x : ℤ) (p : Prop) (h : p → 6 ∣ x) : 3 ∣ x := by omega\n")
if s.failures != 6
  raise "invalid omega claim accepted"
<< "Omega finite choices and divisibility passed"
