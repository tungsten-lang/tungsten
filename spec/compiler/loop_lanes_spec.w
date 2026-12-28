# Loop nests whose outer iterations may run in step (lowering/loop_lanes.w).
# Each is checked, bit for bit, against the same arithmetic with one call per
# outer iteration, which the transformation leaves alone. It works only in
# --release builds: scripts/test-loop-lanes.sh builds this file that way and
# expects one kernel per function between the two marks.

-> check(label, got, want, n) (string f64[] f64[] i64) i64
  i = 0 ## i64
  while i < n
    if got[i] != want[i]
      << "FAIL [label] at [i]: got [got[i]], want [want[i]]"
      exit(1)
    i += 1
  << "PASS [label]"
  0

# --- kernels begin ---

# The outer counter moves along b's rows: contiguous loads.
-> column_sums(b, out, rows, cols) (f64[] f64[] i64 i64) i64
  j = 0 ## i64
  while j < cols
    sum = ~0.0 ## f64
    k = 0 ## i64
    while k < rows
      sum += b[k * cols + j]
      k += 1
    out[j] = sum
    j += 1
  0

# The outer counter moves down m's columns: one load per lane.
-> row_dots(m, v, out, rows, cols) (f64[] f64[] f64[] i64 i64) i64
  i = 0 ## i64
  while i < rows
    sum = ~0.0 ## f64
    k = 0 ## i64
    while k < cols
      sum += m[i * cols + k] * v[k]
      k += 1
    out[i] = sum
    i += 1
  0

# An index polynomial of degree two in the outer counter.
-> reciprocals(v, out, n) (f64[] f64[] i64) i64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      s = i + j ## i64
      d = ((s * (s + 1)) >> 1) + i + 1 ## i64
      x = d ## f64
      sum += (~1.0 / x) * v[j]
      j += 1
    out[i] = sum
    i += 1
  0

# Every lane stops at a turn of its own.
-> triangular(v, out, n) (f64[] f64[] i64) i64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j <= i
      sum += v[j] * v[i - j]
      j += 1
    out[i] = sum
    i += 1
  0

# Data-dependent turns, two conjuncts, state carried by the suffix, and
# locals read after the loop.
-> escape(out, n) (f64[] i64) i64
  total = 0 ## i64
  last = ~0.0 ## f64
  zi = ~0.0 ## f64
  i = 0 ## i64
  x = 0 ## i64
  while x < n
    fx = x ## f64
    cr = fx * ~0.0625 - ~1.5 ## f64
    zr = ~0.0 ## f64
    zi = ~0.0 ## f64
    i = 0
    while i < 40 && zr * zr + zi * zi <= ~4.0
      t = zr * zr - zi * zi + cr ## f64
      zi = ~2.0 * zr * zi + ~0.3
      zr = t
      i += 1
    total += i
    if i == 40
      out[x] = zr - total
    else
      out[x] = zr + total
    last = zr
    x += 1
  out[n] = last + zi + i
  total

# Contraction in every position, division, square root, absolute value and
# negation, over a counter that does not start at zero.
-> mixture(a, b, out, from, n) (f64[] f64[] f64[] i64 i64) i64
  i = from + 0 ## i64
  while i < n
    p = a[i] ## f64
    q = ~1.0 ## f64
    k = 0 ## i64
    while k < n
      w = b[k] ## f64
      q = q * w + p
      p = p - w * q
      q = (w * p - q).abs.sqrt
      p = (-q + p * ~0.5) / (~2.0 + w)
      k += 1
    out[i] = p + q
    i += 1
  0

# i64 elements, and integers that wrap.
-> weighted(k, w, out, n) (i64[] f64[] f64[] i64) i64
  i = 0 ## i64
  while i < n
    s = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      h = (k[j] + i * 4611686018427387905) >> 3 ## i64
      g = h ^ i ## i64
      f = g ## f64
      s += f * w[j]
      j += 1
    out[i] = s
    i += 1
  0

# --- kernels end ---

# reciprocals for an out that may be v; the two share their kernel.
-> reciprocals_over(v, out, n) (f64[] f64[] i64) i64
  into = out
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      s = i + j ## i64
      d = ((s * (s + 1)) >> 1) + i + 1 ## i64
      x = d ## f64
      sum += (~1.0 / x) * v[j]
      j += 1
    into[i] = sum
    i += 1
  0

-> column_sum(b, rows, cols, j) (f64[] i64 i64 i64) f64
  sum = ~0.0 ## f64
  k = 0 ## i64
  while k < rows
    sum += b[k * cols + j]
    k += 1
  sum

-> row_dot(m, v, cols, i) (f64[] f64[] i64 i64) f64
  sum = ~0.0 ## f64
  k = 0 ## i64
  while k < cols
    sum += m[i * cols + k] * v[k]
    k += 1
  sum

-> reciprocal(v, n, i) (f64[] i64 i64) f64
  sum = ~0.0 ## f64
  j = 0 ## i64
  while j < n
    s = i + j ## i64
    d = ((s * (s + 1)) >> 1) + i + 1 ## i64
    x = d ## f64
    sum += (~1.0 / x) * v[j]
    j += 1
  sum

-> triangle(v, n, i) (f64[] i64 i64) f64
  sum = ~0.0 ## f64
  j = 0 ## i64
  while j <= i
    sum += v[j] * v[i - j]
    j += 1
  sum

-> escape_one(state, x) (f64[] i64) i64
  fx = x ## f64
  cr = fx * ~0.0625 - ~1.5 ## f64
  zr = ~0.0 ## f64
  zi = ~0.0 ## f64
  i = 0 ## i64
  while i < 40 && zr * zr + zi * zi <= ~4.0
    t = zr * zr - zi * zi + cr ## f64
    zi = ~2.0 * zr * zi + ~0.3
    zr = t
    i += 1
  state[0] = zr
  state[1] = zi
  i

-> mixture_one(a, b, n, i) (f64[] f64[] i64 i64) f64
  p = a[i] ## f64
  q = ~1.0 ## f64
  k = 0 ## i64
  while k < n
    w = b[k] ## f64
    q = q * w + p
    p = p - w * q
    q = (w * p - q).abs.sqrt
    p = (-q + p * ~0.5) / (~2.0 + w)
    k += 1
  p + q

-> weighted_one(k, w, n, i) (i64[] f64[] i64 i64) f64
  s = ~0.0 ## f64
  j = 0 ## i64
  while j < n
    h = (k[j] + i * 4611686018427387905) >> 3 ## i64
    g = h ^ i ## i64
    f = g ## f64
    s += f * w[j]
    j += 1
  s

-> run(n) (i64) i64
  cells = n * n + n + 1 ## i64
  m = f64[cells]
  v = f64[n + 1]
  keys = i64[n + 1]
  i = 0
  while i < cells
    m[i] = ((i * 7919) % 1009) * ~0.0371 - ~17.25
    i += 1
  i = 0
  while i <= n
    v[i] = ((i * 31) % 17) * ~0.173 + ~0.011
    keys[i] = (i * 1000003) % 65537 - 30000
    i += 1
  got = f64[n + 1]
  want = f64[n + 1]

  column_sums(m, got, n, n)
  n.times -> (c) want[c] = column_sum(m, n, n, c)
  check("column sums [n]", got, want, n)
  row_dots(m, v, got, n, n)
  n.times -> (c) want[c] = row_dot(m, v, n, c)
  check("row dots [n]", got, want, n)
  reciprocals(v, got, n)
  n.times -> (c) want[c] = reciprocal(v, n, c)
  check("reciprocals [n]", got, want, n)
  triangular(v, got, n)
  n.times -> (c) want[c] = triangle(v, n, c)
  check("triangular [n]", got, want, n)
  mixture(m, v, got, 0, n)
  n.times -> (c) want[c] = mixture_one(m, v, n, c)
  check("mixture [n]", got, want, n)
  # From a later start: the elements before it stay.
  start = n > 3 ? 3 : n
  n.times -> (c) got[c] = ~-7.5
  start.times -> (c) want[c] = ~-7.5
  mixture(m, v, got, start, n)
  check("mixture from [start] of [n]", got, want, n)
  weighted(keys, v, got, n)
  n.times -> (c) want[c] = weighted_one(keys, v, n, c)
  check("weighted [n]", got, want, n)

  state = f64[2]
  total = 0
  last = ~0.0
  turns = 0
  zi = ~0.0
  n.times -> (c)
    turns = escape_one(state, c)
    total += turns
    last = state[0]
    zi = state[1]
    want[c] = turns == 40 ? last - total : last + total
  want[n] = last + zi + turns
  escape(got, n)
  check("escape [n]", got, want, n + 1)

  # Overlapping arguments: the kernel may not read what the suffix has yet
  # to write, so the source loop has to run.
  same = f64[n + 1]
  slow = f64[n + 1]
  i = 0
  while i <= n
    same[i] = v[i]
    slow[i] = v[i]
    i += 1
  reciprocals_over(same, same, n)
  n.times -> (c) slow[c] = reciprocal(slow, n, c)
  check("one array for both [n]", same, slow, n)
  0

[0, 1, 2, 7, 8, 9, 15, 16, 17, 24, 31, 33, 50].each -> (n) run(n)
