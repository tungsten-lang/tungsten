# Reuse the matrix across all twenty power steps. Accumulate its transpose
# by rows so both passes stream the same storage in ascending order.
-> step_a(n, m, u, v, tmp) (i64 f64[] f64[] f64[] f64[]) i64
  i = 0 ## i64
  while i < n
    j = 0 ## i64
    off = i * n
    sum = ~0.0 ## f64
    while j < n
      sum += m[off + j] * u[j]
      j += 1
    tmp[i] = sum
    v[i] = ~0.0
    i += 1
  i = 0
  while i < n
    off = i * n
    x = tmp[i] ## f64
    j = 0
    while j < n
      v[j] += x * m[off + j]
      j += 1
    i += 1
  n

-> norm(n) (i64) f64
  m = f64[n * n]
  u = f64[n]
  v = f64[n]
  tmp = f64[n]
  i = 0 ## i64
  while i < n
    j = 0 ## i64
    while j < n
      s = i + j
      d = ((s * (s + 1)) >> 1) + i + 1
      m[i * n + j] = ~1.0 / (d ## f64)
      j += 1
    u[i] = ~1.0
    i += 1
  k = 0 ## i64
  while k < 10
    step_a(n, m, u, v, tmp)
    step_a(n, m, v, u, tmp)
    k += 1
  vbv = ~0.0 ## f64
  vv = ~0.0 ## f64
  i = 0
  while i < n
    vbv += u[i] * v[i]
    vv += v[i] * v[i]
    i += 1
  (vbv / vv).sqrt

n = (ARGV.size > 0 ? ARGV[0].to_i : 2500) ## i64
exit(2) if n < 1 || n > 8192
<< norm(n).round(9)
