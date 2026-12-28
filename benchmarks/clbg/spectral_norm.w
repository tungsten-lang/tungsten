# Benchmarks Game spectral norm, one thread. The same algorithm as Blood's
# clbg-kernels/spectral-norm and its C twin.
-> eval_a_times_u(n, u, au) (i64 f64[] f64[]) i64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      s = i + j ## i64
      denom = ((s * (s + 1)) >> 1) + i + 1 ## i64
      x = denom ## f64
      sum += (~1.0 / x) * u[j]
      j += 1
    au[i] = sum
    i += 1
  0

-> eval_at_times_u(n, u, atu) (i64 f64[] f64[]) i64
  i = 0 ## i64
  while i < n
    sum = ~0.0 ## f64
    j = 0 ## i64
    while j < n
      s = j + i ## i64
      denom = ((s * (s + 1)) >> 1) + j + 1 ## i64
      x = denom ## f64
      sum += (~1.0 / x) * u[j]
      j += 1
    atu[i] = sum
    i += 1
  0

-> eval_ata_times_u(n, u, atau, tmp) (i64 f64[] f64[] f64[]) i64
  eval_a_times_u(n, u, tmp)
  eval_at_times_u(n, tmp, atau)

-> spectral_norm(n) (i64) f64
  u = f64[n]
  v = f64[n]
  tmp = f64[n]
  i = 0 ## i64
  while i < n
    u[i] = ~1.0
    i += 1
  round = 0 ## i64
  while round < 10
    eval_ata_times_u(n, u, v, tmp)
    eval_ata_times_u(n, v, u, tmp)
    round += 1
  vbv = ~0.0 ## f64
  vv = ~0.0 ## f64
  i = 0
  while i < n
    vi = v[i] ## f64
    vbv += u[i] * vi
    vv += vi * vi
    i += 1
  (vbv / vv).sqrt

# x with nine decimals, as C's "%.9f" prints it.
-> fixed9(x) (f64)
  s = x.round(9).to_s
  s += "." if s.index(".") == nil
  s += "0" while s.size - s.index(".") < 10
  s

n = (ARGV.size > 0 ? ARGV[0].to_i : 2500) ## i64
<< fixed9(spectral_norm(n))
