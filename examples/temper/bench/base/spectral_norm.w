# Benchmarks Game spectral norm, one thread. The same algorithm as
# blood-benchmarks clbg-kernels/spectral-norm.
-> a_times(n, u, out) (i64 f64[] f64[]) i64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      s = i + j ## i64
      d = ((s * (s + 1)) >> 1) + i + 1 ## i64
      x = d ## f64
      sum += (~1.0 / x) * u[j]
      j += 1
    out[i] = sum
    i += 1
  n

-> at_times(n, u, out) (i64 f64[] f64[]) i64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      s = i + j ## i64
      d = ((s * (s + 1)) >> 1) + j + 1 ## i64
      x = d ## f64
      sum += (~1.0 / x) * u[j]
      j += 1
    out[i] = sum
    i += 1
  n

-> norm(n) (i64) f64
  u = f64[n]
  v = f64[n]
  tmp = f64[n]
  i = 0 ## i64
  while i < n
    u[i] = ~1.0
    i += 1
  round = 0 ## i64
  while round < 10
    a_times(n, u, tmp)
    at_times(n, tmp, v)
    a_times(n, v, tmp)
    at_times(n, tmp, u)
    round += 1
  vbv = ~0.0 ## f64
  vv = ~0.0 ## f64
  i = 0
  while i < n
    vbv += u[i] * v[i]
    vv += v[i] * v[i]
    i += 1
  (vbv / vv).sqrt

n = (ARGV.size > 0 ? ARGV[0].to_i : 2500) ## i64
<< norm(n).round(9)
