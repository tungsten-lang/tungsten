# Loop nests that lowering/loop_lanes.w has to leave alone, each for one
# reason. The expected values were worked out from the source order.
# scripts/test-loop-lanes.sh builds this file with --release and expects no
# kernel at all; the results have to hold in every build.

$failures = 0

-> check(label, got, want)
  if got == want
    << "PASS [label]"
  else
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1

# The next iteration reads what this one stored.
-> smooth_in_place(a, n) (f64[] i64) f64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[j]
      j += 1
    a[i] = sum
    i += 1
  a[n - 1]

# The sum runs on from one outer iteration to the next.
-> running(a, out, n) (f64[] f64[] i64) f64
  sum = ~0.0 ## f64
  i = 0 ## i64
  while i < n
    j = 0 ## i64
    while j < n
      sum += a[j]
      j += 1
    out[i] = sum
    i += 1
  out[n - 1]

# The suffix changes a value the next kernel run would need.
-> feedback(a, out, n) (f64[] f64[] i64) f64
  scale = ~1.0 ## f64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[j] * scale
      j += 1
    scale = sum * ~0.125
    out[i] = sum
    i += 1
  out[n - 1]

-> touch(a, i) (f64[] i64) i64
  a[i] = a[i] + ~1.0
  0

# A call in the suffix may write what the kernel reads.
-> call_in_suffix(a, out, n) (f64[] f64[] i64) f64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[j]
      j += 1
    out[i] = sum
    touch(a, i)
    i += 1
  out[n - 1]

-> bump(a) (f64[]) f64
  a[0] = a[0] + ~1.0
  a[0]

# A call with an effect in the inner loop.
-> call_in_body(a, out, n) (f64[] f64[] i64) f64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += bump(a)
      j += 1
    out[i] = sum
    i += 1
  out[n - 1]

# Leaving the inner loop early.
-> break_inner(a, out, n) (f64[] f64[] i64) f64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[j]
      if j == i
        break
      j += 1
    out[i] = sum
    i += 1
  out[2]

# Leaving the outer loop early: nothing past the exit may have been read.
-> return_outer(a, out, n) (f64[] f64[] i64) i64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[i * n + j]
      j += 1
    out[i] = sum
    if sum > ~40.0
      return i
    i += 1
  n

# A store in the inner loop.
-> store_inner(a, n) (f64[] i64) f64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[j]
      a[j] = sum
      j += 1
    a[i] = sum
    i += 1
  a[n - 1]

# The bound moves.
-> shrinking(a, out, n) (f64[] f64[] i64) f64
  m = n + 0 ## i64
  i = 0 ## i64
  while i < m
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[j]
      j += 1
    out[i] = sum
    m -= 1
    i += 1
  out[n - 1]

# A block shares the local.
-> captured(a, out, n) (f64[] f64[] i64) f64
  sum = ~0.0 ## f64
  add = ->(x)
    sum += x
    0
  i = 0 ## i64
  while i < n
    sum = ~0.0
    j = 0 ## i64
    while j < n
      sum += a[j]
      j += 1
    out[i] = sum
    i += 1
  add.call(~0.5)
  sum

# Integers that would promote.
-> promoted(a, out, n) (f64[] f64[] i64)
  total = 1
  Math.promote ->
    i = 0 ## i64
    while i < n
      sum = ~0.0 ## f64
      j = 0 ## i64
      while j < n
        sum += a[j]
        j += 1
      out[i] = sum
      total = total * 3
      i += 1
  total

# A boxed integer in the suffix: its `+` may dispatch.
-> boxed_total(a, out, n) (f64[] f64[] i64)
  total = 281474976710000
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[j]
      j += 1
    out[i] = sum
    total = total + 281474976710000
    i += 1
  total

# Integer division can raise.
-> dividing(a, k, out, n) (f64[] i64[] f64[] i64) i64
  hits = 0 ## i64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      sum += a[j]
      j += 1
    hits += 100 / k[i]
    out[i] = sum
    i += 1
  hits

# Nothing bounds the inner loop, and it reads memory.
-> until_negative(a, out, n) (f64[] f64[] i64) f64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while a[i + j] >= ~0.0
      sum += a[i + j]
      j += 1
    out[i] = sum
    i += 1
  out[0]

# Four turns do not pay for a kernel.
-> tiny_inner(a, out, n) (f64[] f64[] i64) f64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < 4
      sum += a[j] * a[i]
      j += 1
    out[i] = sum
    i += 1
  out[n - 1]

# No floating point to wait for.
-> integers(k, n) (i64[] i64) i64
  best = 0 ## i64
  i = 0 ## i64
  while i < n
    s = 0 ## i64
    j = 0 ## i64
    while j < n
      s += k[j] ^ i
      j += 1
    if s > best
      best = s
    i += 1
  best

-> ones(n)
  a = f64[n]
  i = 0
  while i < n
    a[i] = ~1.0
    i += 1
  a

n = 20
out = f64[n]
check("array read and written", smooth_in_place(ones(n), n), ~9961473.0)
check("sum carried between iterations", running(ones(n), out, n), ~400.0)
check("scale carried between iterations", feedback(ones(4), out, 4), ~0.5)
check("call in the suffix", call_in_suffix(ones(n), out, n), ~39.0)
check("call in the inner loop", call_in_body(ones(n), out, n), ~7830.0)
check("break in the inner loop", break_inner(ones(n), out, n), ~3.0)
rows = f64[n * n]
i = 0
while i < n * n
  rows[i] = i / n * ~0.25
  i += 1
check("return from the outer loop", return_outer(rows, out, n), 9)
check("store in the inner loop", store_inner(ones(3), 3), ~19.0)
out = f64[n]
check("bound that moves", shrinking(ones(n), out, n), ~0.0)
check("bound that moves, half way", out[9], ~20.0)
check("local shared with a block", captured(ones(n), out, n), ~20.5)
check("promoting integers", promoted(ones(9), out, 9), 19683)
check("boxed integer in the suffix", boxed_total(ones(n), out, n), 281474976710000 * 21)
divisors = i64[n]
i = 0
while i < n
  divisors[i] = 5
  i += 1
divisors[11] = 0
out = f64[n]
raised = begin
  dividing(ones(n), divisors, out, n)
rescue e: ZeroDivisionError
  "raised"
check("division by zero in the suffix", raised, "raised")
check("elements before the error", out[10], ~20.0)
check("elements after the error", out[11], ~0.0)
stop = ones(2 * n)
stop[n + 3] = ~-1.0
check("inner loop without a bound", until_negative(stop, out, n), ~23.0)
check("short inner loop", tiny_inner(ones(n), out, n), ~4.0)
check("integers only", integers(divisors, n), 455)

# The top level, where locals are visible to other functions.
a = ones(n)
i = 0 ## i64
while i < 20
  sum = ~0.0 ## f64
  j = 0 ## i64
  while j < 20
    sum += a[j]
    j += 1
  out[i] = sum
  i += 1
check("top level", out[19], ~20.0)

if $failures > 0
  exit(1)
