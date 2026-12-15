use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("omega_bounds")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/logic.sat", ["if_pos", "if_neg"]))

# Each family exceeds the five-deep case split budget. Bounds must be
# usable on both sides of a comparison and inside facts and hints.
s.run_source("+ chain (a b c d e f g : ℕ) (h : a-b-c-d-e-f-g = 0) : a ≤ b+c+d+e+f+g := by omega\n")
s.run_source("+ differences (a b c d e f x : ℕ) : a-x + (b-x) + (c-x) + (d-x) + (e-x) + (f-x) ≤ a+b+c+d+e+f := by omega\n")
s.run_source("+ signed (a b c d e f : ℤ) : a-b+c-d+e-f ≤ abs a + abs b + abs c + abs d + abs e + abs f := by omega\n")
s.run_source("+ endpoints (a b c d e f x : ℤ) : min a x + min x b + min c x ≤ max x d + max e x + max f x := by omega\n")
s.run_source("+ paired (a b c d e f : ℕ) : min a b + max a b + min c d + max c d + min e f + max e f = a+b+c+d+e+f := by omega\n")
s.run_source("+ opaque (a b c d e f g : ℕ) (h : a ≤ b) (k : a-b-c-d-e-f-g = 0) : a < b+1 := by omega\n")
s.run_source("+ hinted (a b c d e f g : ℕ) (p : Prop) (hp : p) (h : p → a-b-c-d-e-f-g = 0) : a ≤ b+c+d+e+f+g := by omega \[h hp]\n")
# The unrestricted bounds are insufficient here. Exercise both guarded
# branches and the original fallback with the new prelude loaded.
s.run_source("+ truncated (a b : ℕ) (h : a ≤ b) : a-b = 0 := by omega\n")
s.run_source("+ choose (a b : ℤ) (p : Prop) (h : ¬ p) : (if p then a else b) = b := by omega\n")
s.run_source("+ shared (a b : ℤ) (p : Prop) : (if p then a else b) + (if p then b else a) = a+b := by omega\n")
["chain", "differences", "signed", "endpoints", "paired", "opaque", "hinted", "truncated", "choose", "shared"].each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || th.tags != ["oracle:arith"]
    raise "missing proof or unexpected dependencies for " + name

s.run_source("opaque ready : Prop\naxiom guard : ready\n+ supplied (a b : ℤ) : (if ready then a else b) = a := by omega \[guard]\n")
th = s.theorems["supplied"]
if s.failures != 0 || th == nil || !th.hyps.empty?() || th.tags != ["axiom:guard", "oracle:arith"]
  raise "conditional proof dropped its hint"

s.run_source("+ strict (a b : ℕ) : a-b < a := by omega\n")
s.run_source("+ cancellation (a b : ℕ) : a-b+b = a := by omega\n")
s.run_source("+ mismatch (a b c : ℤ) : min a b + max a c = a+b := by omega\n")
s.run_source("+ unconditional (a b : ℤ) (p : Prop) : (if p then a else b) = a := by omega\n")
if s.failures != 4 || ["strict", "cancellation", "mismatch", "unconditional"].any?(-> (name) s.theorems[name] != nil)
  raise "omega accepted a false bound or reused a guard"
# A coincidentally named user axiom must never become an implicit hint.
other = Session.new(".")
other.quiet = true
other.no_cache = true
other.run_import("core")
other.run_source("axiom sub_le_self.nat (a b : ℕ) : a - b < a\n+ unsound (a b : ℕ) : a-b < a := by omega\n")
if other.failures != 1 || other.theorems["sub_le_self.nat"] == nil || other.theorems["unsound"] != nil
  raise "omega trusted a user axiom as a bound"
<< "Omega bound and guard checks passed"
