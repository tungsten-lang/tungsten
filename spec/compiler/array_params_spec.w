# The arrays a function takes are separate arrays (lib/array_params.w): when it
# stores into one of them by index, the code for the others relies on it. A
# development build and the interpreter refuse a call that breaks the rule.
# scripts/test-array-params.sh checks that --release code has no such check.

$failures = 0

-> check(label, got, want)
  if got.to_s() != want.to_s()
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1
  nil

# The message of the ArgumentError a block raises, or "accepted".
-> outcome/&
  begin
    yield
    "accepted"
  rescue e
    e.message

-> copy(dst, src, n) (f64[] f64[] i64) i64
  i = 0
  while i < n
    dst[i] = src[i]
    i += 1
  0

-> copy_bytes(dst, src, n) (u8[] u8[] i64) i64
  i = 0
  while i < n
    dst[i] = src[i]
    i += 1
  0

-> copy_nibbles(dst, src, n) (u4[] u4[] i64) i64
  i = 0
  while i < n
    dst[i] = src[i]
    i += 1
  0

-> dot(a, b, n) (f64[] f64[] i64) f64
  sum = ~0.0 ## f64
  i = 0
  while i < n
    sum += a[i] * b[i]
    i += 1
  sum

# Only out is stored into: a and b may be the same array.
-> add(out, a, b, n) (f64[] f64[] f64[] i64) i64
  i = 0
  while i < n
    out[i] = a[i] + b[i]
    i += 1
  0

# out is written under a second name, about which nothing is assumed.
-> add_over(out, a, b, n) (f64[] f64[] f64[] i64) i64
  into = out
  i = 0
  while i < n
    into[i] = a[i] + b[i]
    i += 1
  0

# src may be another array by the time it is read.
-> copy_first(dst, src, n) (f64[] f64[] i64) i64
  if n > 2
    src = f64[n]
  i = 0
  while i < n
    dst[i] = src[i]
    i += 1
  0

# Nothing is read from spare.
-> fill(a, spare, n) (f64[] f64[] i64) i64
  i = 0
  while i < n && i < spare.size
    a[i] = ~1.0
    i += 1
  0

# Compound assignment and assignment to several targets store as well.
-> scale(a, by, n) (i64[] i64[] i64) i64
  i = 0
  while i < n
    a[i] *= by[i]
    i += 1
  0

-> exchange(a, b, i) (i64[] i64[] i64) i64
  a[i], b[i] = b[i], a[i]
  0

# Without declared types nothing is assumed.
-> copy_any(dst, src, n)
  i = 0
  while i < n
    dst[i] = src[i]
    i += 1
  0

# Nothing is assumed about the parameters of methods.
+ Mixer
  -> new(@gain)

  -> mix(into, from, n) (f64[] f64[] i64) i64
    i = 0
    while i < n
      into[i] = into[i] + from[i] * @gain
      i += 1
    0

  -> .clear(a, mask, n) (i64[] i64[] i64) i64
    i = 0
    while i < n
      a[i] = 0 if mask[i] == 0
      i += 1
    0

-> refusal(name, a, b)
  "'[name]' takes separate arrays, but '[a]' and '[b]' share memory"

a = f64[8]
b = f64[8]
i = 0
while i < 8
  a[i] = i * ~1.0
  i += 1

copied = refusal("copy", "dst", "src")
check("two arrays", outcome(->() copy(b, a, 8)), "accepted")
check("the copy", b[7], ~7.0)
check("one array twice", outcome(->() copy(a, a, 8)), copied)
check("a slice and its original", outcome(->() copy(a[1..3], a, 3)), copied)
check("an array and its slice", outcome(->() copy(a, a[6..7], 2)), copied)
check("two slices with a common element", outcome(->() copy(a[0..3], a[3..6], 3)), copied)
check("two halves", outcome(->() copy(a[0..3], a[4..7], 4)), "accepted")
check("the second half copied", a[1], ~5.0)
check("the halves the other way round", outcome(->() copy(a[4..7], a[0..3], 4)), "accepted")
check("a slice of a slice", outcome(->() copy(a[0..5][2..3], a[2..2], 1)), copied)
check("a refused call stores nothing", a[2], ~6.0)

empty = f64[0]
check("an empty array twice", outcome(->() copy(empty, empty, 0)), "accepted")

bytes = u8[16]
check("bytes, two halves", outcome(->() copy_bytes(bytes[0..7], bytes[8..15], 8)), "accepted")
check("bytes, one in common", outcome(->() copy_bytes(bytes[0..8], bytes[8..15], 8)), refusal("copy_bytes", "dst", "src"))
nibbles = u4[16]
check("half bytes, two halves", outcome(->() copy_nibbles(nibbles[0..6], nibbles[7..13], 7)), "accepted")
check("half bytes, one in common", outcome(->() copy_nibbles(nibbles[0..7], nibbles[7..13], 7)), refusal("copy_nibbles", "dst", "src"))

check("both only read", outcome(->() dot(a, a, 8)), "accepted")
check("the two that are read", outcome(->() add(b, a, a, 8)), "accepted")
check("the sum", b[3], ~14.0)
check("the first pair", outcome(->() add(a, a, b, 8)), refusal("add", "out", "a"))
check("the second pair", outcome(->() add(a, b, a, 8)), refusal("add", "out", "b"))
check("a second name", outcome(->() add_over(a, a, a, 8)), "accepted")
check("the sum in place", a[3], ~14.0)
check("a parameter that is assigned", outcome(->() copy_first(a, a, 2)), "accepted")
check("a parameter of which only the size is used", outcome(->() fill(b, b, 8)), "accepted")
check("no declared types", outcome(->() copy_any(a, a, 8)), "accepted")

whole = i64[4]
check("compound assignment", outcome(->() scale(whole, whole, 4)), refusal("scale", "a", "by"))
check("several targets", outcome(->() exchange(whole, whole, 1)), refusal("exchange", "a", "b"))
check("a method", outcome(->() Mixer.new(~0.5).mix(a, a, 8)), "accepted")
check("a class method", outcome(->() Mixer.clear(whole, whole, 4)), "accepted")

# The check is made on every call, not only on the first.
turn = 0
while turn < 3
  check("turn [turn]", outcome(->() copy(b, turn == 1 ? b : a, 8)), turn == 1 ? copied : "accepted")
  turn += 1

if $failures == 0
  << "PASS array parameters"
exit($failures == 0 ? 0 : 1)
