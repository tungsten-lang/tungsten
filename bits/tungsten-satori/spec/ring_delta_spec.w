use ../lib/satori

s = Session.new(".")
s.k.audit = true
s.quiet = true
s.no_cache = true
s.run_import("core")
s.run_source("-> skew (x y : ℕ → ℚ) : ℚ := x 1 * y 2 - y 1 * x 2")
s.run_source("-> twice (x : ℚ) : ℚ := x + x")
s.run_source("+ cancelling (x y : ℕ → ℚ) : skew x y + skew y x = 0\n  ring \[skew]")
s.run_source("+ nested (x y : ℕ → ℚ) : twice (skew x y) = -2 * skew y x\n  ring \[skew, twice]")
s.run_source("+ traditional (x y : ℚ) : (x+y)^2 = x^2 + 2*x*y + y^2\n  ring")
["cancelling","nested","traditional"].each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || th.tags != ["oracle:ring"]
    raise "failed ring conversion: " + name
["skew","missing","traditional"].each_with_index -> (label,i)
  before = s.failures
  rhs = i == 0 ? "1" : "0"
  s.run_source("+ invalid[i] (x y : ℕ → ℚ) : skew x y + skew y x = [rhs]\n  ring \[[label]]")
  if s.failures != before+1 || s.theorems["invalid[i]"] != nil
    raise "invalid polynomial or definition accepted"
<< "Named ring expansion and rejection checks passed"
