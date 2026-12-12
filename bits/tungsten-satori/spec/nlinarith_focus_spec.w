use ../lib/satori

s = Session.new(".")
s.no_cache = true
s.quiet = true
s.run_import("core")
s.run_import("order")

# Put the sign of c just outside the signed product budget. With the same
# distractions the natural search also needs to derive 0 ≤ c from the goal.
noise = ""
short_noise = ""
i = 0
while i < 31
  x = "x" + i.to_s
  noise += " (" + x + " : ℚ) (e" + i.to_s + " : 0 ≤ " + x + ")"
  i += 1
  if i == 11
    short_noise = noise
useful = " (h : a ≤ b) (hc : 0 ≤ c)"
claim = " : a*c ≤ b*c := by nlinarith\n"
s.run_source("+ first (a b c : ℚ)" + useful + noise + claim)
s.run_source("+ last (a b c : ℚ)" + noise + useful + claim)
s.run_source("+ natural (a b c : ℕ)" + noise.gsub("ℚ", "ℕ") + " (h : a ≤ b)" + claim)
# All bounds touch c. Only the two mentioning t establish its sign.
shared = noise.gsub("0 ≤ x", "c ≤ x")
s.run_source("+ shared (a b c t : ℚ)" + shared + " (h : a ≤ b) (ht : 0 ≤ t) (hc : t ≤ c)" + claim)
# An inconsistent component disconnected from the target still matters.
s.run_source("+ fallback (a b c : ℚ)" + short_noise + " (neg : x0 < 0) (h : a ≤ b)" + claim)
# The rational relaxation permits a = b = 1/2. One-sided columns used to
# exhaust the integer search before it could derive the divisibility cut.
cut = " (a b : ℤ) (l : 1 ≤ a+b) (u : a+b ≤ 1) (h : a ≤ b) (k : b ≤ a) : False := by omega\n"
s.run_source("+ odd_sum" + noise.gsub("ℚ", "ℤ") + cut)
["first", "last", "natural", "shared", "fallback", "odd_sum"].each -> (name)
  th = s.theorems[name]
  expected = name == "natural" ? ["oracle:arith", "oracle:ring"] : ["oracle:arith"]
  if th == nil || th.hyps.size != 0 || th.tags != expected
    raise "nonlinear product search failed or lost dependencies for " + name
if s.failures != 0 || s.certificates != nil
  raise "arithmetic search escaped its theorem"
s.run_source("+ unsigned (a b c : ℚ) (h : a ≤ b)" + claim)
if s.failures != 1 || s.theorems["unsigned"] != nil || s.certificates != nil
  raise "a failed theorem retained arithmetic state or used a missing sign"
s.run_source("+ even_sum" + cut.gsub("1", "2"))
if s.failures != 2 || s.theorems["even_sum"] != nil
  raise "integer elimination contradicted the solution a = b = 1"

# A supplied equality can be scaled in both directions, even if a is
# negative. The proof must retain the supplied dependency.
s.run_source("axiom balance (x y z : ℚ) : x+y = z\n+ scaled (a x y z : ℚ) : a*x+a*y = a*z := by nlinarith \[balance x y z]\n")
scaled = s.theorems["scaled"]
if scaled == nil || scaled.hyps.size != 0 || scaled.tags != ["axiom:balance", "oracle:arith"]
  raise "scaling an affine equality lost the supplied dependency"
s.run_source("+ wrong_sign (a x y z : ℚ) (h : x+y ≤ z) : a*x+a*y ≤ a*z := by nlinarith\n")
if s.failures != 3 || s.theorems["wrong_sign"] != nil
  raise "scaled an inequality without knowing the sign"

# The first equation makes y odd, the second forces y ≡ 2 (mod 3).
# Both restrictions must survive successive non-unit integer pivots.
links = " (x y z : ℤ) (h : 2*x - 3*y = 1) (k : 2*y + 3*z = 1) (lo : 0 ≤ y)"
s.run_source("+ linked" + links + " : 5 ≤ y := by omega\n")
linked = s.theorems["linked"]
if linked == nil || linked.hyps.size != 0 || linked.tags != ["oracle:arith"]
  raise "integer elimination lost a congruence"
s.run_source("+ too_far" + links + " : 6 ≤ y := by omega\n")
if s.failures != 4 || s.theorems["too_far"] != nil
  raise "integer elimination contradicted x = 8, y = 5, z = -3"
<< "Focused nonlinear arithmetic passed"
