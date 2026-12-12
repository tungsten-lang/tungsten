use ../lib/satori

s = Session.new(".")
s.no_cache = true
s.quiet = true
s.run_import("core")
s.run_import("order")

# The first reachable sum above nine is thirteen. The proof needs the
# implicit lower bounds on the natural variables and a case split.
cube = " (x y z : ℕ) (a : x ≤ 1) (b : y ≤ 1) (c : z ≤ 1) (h : 10 ≤ 6*x+9*y+13*z)"
s.run_source("+ jump" + cube + " : 13 ≤ 6*x+9*y+13*z := by omega\n")

# The two sums reduce modulo ten to x+y-z+w and x-y-z+w. Check negative
# coefficients, rounding both ends of x, and a supplied theorem.
box = " (x y z w : ℤ) (a : 0 ≤ 3*x+1) (b : 3*x+1 ≤ 5) (c : 0 ≤ y) (d : y ≤ 1)"
box += " (e : 0 ≤ z) (f : z ≤ 1) (g : 0 ≤ w) (i : w ≤ 1)"
sum = "11*x-19*y+29*z+41*w"
s.run_source("+ shifted" + box + " (h : " + sum + " = 16) : False := by omega\n")
s.run_source("axiom supplied (x y z w : ℕ) : 11*x+19*y+29*z+41*w = 35\n")
binary = " (x y z w : ℕ) (a : x ≤ 1) (b : y ≤ 1) (c : z ≤ 1) (d : w ≤ 1)"
s.run_source("+ tagged" + binary + " : False := by omega \[supplied x y z w]\n")
["jump", "shifted", "tagged"].each -> (name)
  th = s.theorems[name]
  tags = name == "tagged" ? ["axiom:supplied", "oracle:arith"] : ["oracle:arith"]
  if th == nil || th.hyps.size != 0 || th.tags != tags
    raise "incorrect bounded proof or dependencies for " + name

# Witnesses (0,0,1) and (1,1,1,0) must survive all splits and cuts.
s.run_source("+ too_far" + cube + " : 14 ≤ 6*x+9*y+13*z := by omega\n")
s.run_source("+ reachable" + box + " (h : " + sum + " = 21) : False := by omega\n")
if s.failures != 2 || s.theorems["too_far"] != nil || s.theorems["reachable"] != nil
  raise "bounded search refuted a reachable sum"
<< "Integer intervals passed"
