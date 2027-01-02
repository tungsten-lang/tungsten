use ../lib/checker

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.load_prelude
s.run_file("bits/tungsten-satori/spec/implicit_products.sat")
if s.failures != 0 || s.theorems["recover"] == nil
  raise "polynomial notation failed"

["coefficient", "adjacent", "last_power", "grouped", "shadow", "combined"].each -> (name)
  th = s.theorems[name]
  if th == nil || th.hyps.size != 0 || th.tags.size != 0
    raise "expected a closed, reflexive proof for " + name

# Reject the wrong precedence, capture, partial names and spaced coefficients.
bad = ["(x y : ℕ) : xy² = (xy)²",
       "(x y xy : ℕ) : xy = x * y",
       "(x : ℕ) : 2 x = 2 * x",
       "(x : ℕ) (yz : ℕ) : xyz = x * yz",
       "(x : ℕ) : x² = x ^ 3"]
bad.each -> (stmt)
  before = s.failures
  s.run_source("+ wrong_parse " + stmt + " := by rfl\n")
  if s.failures != before + 1 || s.theorems["wrong_parse"] != nil
    raise "accepted a wrong parse: " + stmt

# Clearing a nested denominator does not permit cancelling zero.
bad_fields = ["(t : ℝ) (ht : t ≠ 0) : 1 / (1 - t / t) * (1 - t / t) = 1",
              "(t : ℚ) : 1 / (1 + t / 2) * (1 + t / 2) = 1"]
bad_fields.each -> (stmt)
  before = s.failures
  s.run_source("+ wrong_cancel " + stmt + " := by field_simp\n")
  if s.failures != before + 1 || s.theorems["wrong_cancel"] != nil
    raise "cancelled a possibly zero denominator: " + stmt
<< "implicit_products_spec: passed"
