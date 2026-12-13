# SATORI_TEST_METAL=1 also requires the GPU to agree on every range.
use ../lib/satori

# Compare a partial final block, nonzero starting points and no-hit ranges
# against a scalar Horner loop, including powers and 31-bit coefficients.
-> reference_root(a, p, lo, hi)
  x = lo
  while x < hi
    y = 0
    j = a.size
    while j > 0
      j -= 1
      y = (y*x + a[j]) % p
    if y == 0
      return x
    x += 1
  hi

-> check_root(a, p, lo, hi)
  expected = reference_root(a, p, lo, hi)
  if residue_cpu(a, p, lo, hi) != expected
    raise "finite differences disagree with scalar evaluation"
  if Env.get("SATORI_TEST_METAL") == "1" && residue_metal(a, p, lo, hi) != expected
    raise "Metal disagrees with scalar evaluation"

[1031, 65536, 2147483647].each -> (p)
  [1, 2, 5, 8].each -> (deg)
    a = i64[deg+1]
    i = 1
    while i <= deg
      a[i] = p - 13*i
      i += 1
    x = p - 21
    y = 0
    i = deg
    while i > 0
      y = ((y + a[i])*x) % p
      i -= 1
    a[0] = (p-y) % p
    check_root(a, p, x-260, x)
    check_root(a, p, x-260, x+1)
    check_root(a, p, x, p)
# Many roots in different blocks. Return the first one.
a = i64[2]
a[1] = 1024
check_root(a, 2048, 3, 1028)

# The first root is too far away for a scalar scan in the interpreter.
q = i64[3]
q[2] = 1
q[1] = 3
q[0] = 2147483647 + 7 - 679477282
if residue_quadratic(q, 2147483647) != 134217721
  raise "failed to recover the smaller quadratic root"
q[0] = 2013265921 + 7 - 1064794014
if residue_quadratic(q, 2013265921) != 536870905
  raise "failed to recover the smaller root for p = 15 * 2^27 + 1"
q[1] = 0
q[0] = 3
if residue_quadratic(q, 65537) != nil
  raise "accepted a nonsquare"
q[0] = 0
if residue_quadratic(q, 65537) != 0
  raise "missed a repeated root"
q[1] = 7
q[0] = 1027 + 11 - 292
if residue_quadratic(q, 1027) != nil
  raise "accepted a spurious square root for a composite modulus"

s = Session.new(".")
s.quiet = true
s.no_cache = true
rhs = (1030*1030 + 3*1030 + 7) % 1000003
s.run_source("+ last : ∃ x < 1031, (x * x + 3 * x + 7) % 1000003 = " + rhs.to_s + " := by decide\n")
s.run_source("+ inclusive : ∃ x ≤ 1025, 1025 = x % 65537 := by decide\n")
s.run_source("+ composite : ∃ x < 2048, (6*x + 1) % 2048 = 1905 := by decide\n")
s.run_source("+ quadratic : ∃ x < 1024, (13*x*x + 7*x + 11) % 1031 = 452 := by decide\n")
s.run_source("+ odd_prime : ∃ x < 1024, (11 + 7*x + 13*x^2) % 65537 = 24612 := by decide\n")
s.run_source("+ cancelled : ∃ x < 1024, (65537*x^8 + 2*x + 1) % 65537 = 167 := by decide\n")
s.run_source("+ expanded : ∃ x < 1024, (2147483646*x + 2147483646)^8 % 2147483647 = 141728982 := by decide\n")
s.run_source("+ even_mod : ∃ x < 1024, (x*x + 3*x + 1) % 2048 = 995 := by decide\n")
s.run_source("+ composite_fallback : ∃ x < 1024, (x*x + 7*x + 11) % 1027 = 292 := by decide\n")
s.run_source("+ nonunit : ∃ x < 1024, (3*x*x + 7*x + 11) % 4095 = 784 := by decide\n")
s.run_source("+ period : ∃ x < 8000, (x^3 + 2*x) % 1031 = 3 := by decide\n")
s.run_source("+ unsupported : ∃ x < 4096, (x - 2) % 1031 = 0 := by decide\n")
s.run_source("+ high_power : ∃ x < 4096, (x^3)^3 % 1031 = 1 := by decide\n")
if s.failures != 0
  raise "bounded existential proof failed"
cases = {"last" => 1030, "inclusive" => 1025, "period" => 1, "composite" => 1000,
         "quadratic" => 83, "composite_fallback" => 83, "nonunit" => 83,
         "odd_prime" => 83, "cancelled" => 83, "expanded" => 83, "even_mod" => 83,
         "unsupported" => nil, "high_power" => nil}
cases.each -> (name, expected)
  th = s.theorems[name]
  if th == nil || !th.tags.empty?() || !th.hyps.empty?()
    raise "unexpected proof dependencies: " + name
  candidate = residue_witness(th.concl.b)
  if (candidate == nil ? nil : candidate.val) != expected
    raise "unexpected proposed witness: " + name
msg = ""
begin
  s.exec(parse_program("+ outside : ∃ x < 1024, (x*x) % 2147483647 = 1048576 := by decide\n")[0])
rescue e
  msg = e.to_s
if !msg.include?("decide: proposition evaluates to") || s.theorems["outside"] != nil
  raise "a failed search should use the ordinary decide diagnostic"
<< "Modular witness search passed"
