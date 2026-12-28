# Declared float parameters used in loops (lowering/float_params.w).
# --release builds convert them once, on entry to the loop.
# scripts/test-float-params.sh builds this file that way and expects no
# conversion inside the loops of the functions between the two marks. The
# caller may pass any number, and what is no number has to raise at the same
# point as without the transformation, so both are checked here.

$failures = 0

-> check(label, got, want)
  if got.to_s() != want.to_s()
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1
  nil

# --- loops begin ---

-> scale(a, n, k) (f64[] i64 f64) i64
  i = 0 ## i64
  while i < n
    a[i] = a[i] * k
    i += 1
  0

-> scale_f32(a, n, k) (f32[] i64 f64) i64
  i = 0
  while i < n
    a[i] = a[i] * k
    i += 1
  0

-> line(a, n, slope, offset) (f64[] i64 f64 f64) i64
  i = 0
  while i < n
    y = a[i] * slope + offset
    a[i] = y
    i += 1
  0

-> dot_scaled(a, b, n, k) (f64[] f64[] i64 f64) f64
  s = ~0.0
  i = 0
  while i < n
    s += k * a[i] * b[i]
    i += 1
  s

# The parameter is used by the condition.
-> doublings(limit) (f64) i64
  x = ~1.0
  turns = 0
  while x < limit
    x = x * ~2.0
    turns += 1
  turns

-> count_above(a, n, limit) (f64[] i64 f64) i64
  count = 0
  i = 0
  while i < n
    if a[i] > limit
      count += 1
    i += 1
  count

# --- loops end ---

-> filled(n)
  a = f64[n]
  i = 0
  while i < n
    a[i] = (i + 1).to_f
    i += 1
  a

-> joined(a)
  out = []
  a.each -> (v) out.push(v.to_s)
  out.join(" ")

-> scaled(k)
  a = filled(12)
  scale(a, 12, k)
  joined(a.map -> (v) (v * 12).to_i)

check("float", scaled(~0.5), "6 12 18 24 30 36 42 48 54 60 66 72")
check("integer", scaled(2), "24 48 72 96 120 144 168 192 216 240 264 288")
check("decimal", scaled(0.25), "3 6 9 12 15 18 21 24 27 30 33 36")
check("big integer", scaled(2 ** 70).size > 200, true)
b = f32[10]
i = 0
while i < 10
  b[i] = (i + 1).to_f
  i += 1
scale_f32(b, 10, 3)
check("f32 elements", b[9].to_i, 30)
a = filled(10)
line(a, 10, 2, ~0.5)
check("two parameters", [a[0].to_s, a[9].to_s], ["2.5", "20.5"])
check("sum", dot_scaled(filled(10), filled(10), 10, ~0.5), 192.5)
check("condition", doublings(1000), 10)
check("comparison", count_above(filled(20), 20, 12), 8)

# What is no number raises when a turn needs it, and only then.
-> outcome(n, k)
  a = filled(12)
  begin
    scale(a, n, k)
    "done [a[0]]"
  rescue e
    "raised [a[0]]"

check("no turn, nil", outcome(0, nil), "done 1")
check("no turn, string", outcome(0, "2"), "done 1")
check("nil", outcome(12, nil), "raised 1")
check("string", outcome(12, "2"), "raised 1")
check("number", outcome(12, 3), "done 3")

if $failures > 0
  exit(1)
<< "float parameters ok"
