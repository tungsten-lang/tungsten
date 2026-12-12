use ../lib/satori

s = Session.new(".")
s.no_cache = true
s.quiet = true
s.run_import("core")
s.run_import("order")

# No two coefficients are coprime. Reducing modulo 3 forces y ≡ 1.
row = " (x y z : ℤ) (h : 6*x + 10*y + 15*z = 1) (p : 0 ≤ y)"
s.run_source("+ residue" + row + " : 1 ≤ y := by omega\n")
# The strengthened negation of the goal and the premise fix the sum
# at one. Replaying both orientations needs two nonnegative multipliers.
coins = " (x y : ℕ) (p : 1 ≤ 2*x + 3*y)"
s.run_source("+ gap" + coins + " : 2 ≤ 2*x + 3*y := by omega\n")
# Both axes admit integers separately, but 1/3 ≤ x+y ≤ 2/3.
strip = " (x y : ℤ) (a : 1 ≤ 3*x+4*y) (b : 1 ≤ 3*x+2*y)"
upper = " (c : 3*x+4*y ≤ 2) (d : 3*x+2*y ≤ 2) : False := by omega\n"
s.run_source("+ strip" + strip + upper)
# Projecting independently admits x = 1 and y = 0, but substituting
# either rounded interval into the other projection rules out the pair.
carry = " (x y : ℤ) (a : 0 ≤ x+2*y) (b : x+2*y ≤ 2) (c : 1 ≤ 3*x-2*y)"
s.run_source("+ carry" + carry + " (d : 3*x-2*y ≤ 2) : False := by omega\n")
# Even the reduced basis leaves two possible endpoints on each axis.
# Rounding the constraints at the lower endpoint rules out both values.
band = " (x y : ℤ) (a : -10 ≤ 5*x+3*y) (b : 5*x+3*y ≤ -7) (c : -8 ≤ x+3*y)"
s.run_source("+ band" + band + " : -4 ≤ x+3*y := by omega\n")
["residue", "gap", "strip", "carry", "band"].each -> (name)
  th = s.theorems[name]
  if th == nil || th.hyps.size != 0 || th.tags != ["oracle:arith"]
    raise "integer projection failed to certify " + name

# Witnesses are (1, 1, -1), then (1, 0) three times, then (-1, -1).
s.run_source("+ stronger" + row + " : 2 ≤ y := by omega\n")
s.run_source("+ wider" + coins + " : 3 ≤ 2*x + 3*y := by omega\n")
s.run_source("+ endpoint" + strip + upper.gsub("≤ 2)", "≤ 3)"))
s.run_source("+ relaxed" + carry + " (d : 3*x-2*y ≤ 3) : False := by omega\n")
s.run_source("+ narrow" + band + " : -3 ≤ x+3*y := by omega\n")
if s.failures != 5
  raise "expected five feasible assignments"
["stronger", "wider", "endpoint", "relaxed", "narrow"].each -> (name)
  if s.theorems[name] != nil
    raise "integer projection rejected a feasible assignment for " + name
<< "Integer projection passed"
