# Coefficients on the outer critical orbit of a centered node block.
# Lift in (Z/p^2)[t]/(t^k-p), k=(p-1)/2. See PHASE_ORBIT.md.
use tungsten-arithmetic-geometry/phase_parity

+ PhaseOrbit
  # Multiplication, reducing the accumulated sums only once.
  -> .product(a,b,c,p,k) (i64[] i64[] i64[] i64 i64)
    j = 0
    while j < k
      s = 0
      r = 0
      i = 0
      while i <= j
        s += a[i]*b[j-i]
        i += 1
      while i < k
        r += a[i]*b[k+j-i]
        i += 1
      c[j] = (s+p*r)%(p*p)
      j += 1

  # The coefficient at m includes p^floor(m/k). Compute the
  # moments at h=2*p*p by symmetry, using only the positive nodes.
  -> .moments(p,k) (i64 i64) i64[]
    n = p*p
    m = n*n
    a = i64[2*k+1]
    i = 1
    while i <= n
      y = (2*i-1)*(2*i-1)%m
      x = 1
      j = 0
      while j <= 2*k
        a[j] = (a[j]+x)%m
        x = x*y%m
        j += 1
      i += 1
    j = 0
    while j <= 2*k
      scale = j < k ? n : (j == 2*k ? 1 : p)
      if a[j]%scale != 0 then raise "power sum"
      a[j] = (a[j] / scale)%n
      j += 1
    a

  -> .coefficients(p)
    PhaseParity.validate(p)
    if p > 199 then raise "need an odd prime <= 199"
    k = (p-1) / 2
    n = p*p
    a = PhaseOrbit.moments(p,k)
    g = i64[k]
    u = i64[k]
    v = i64[k]
    z = i64[k]
    g[0] = 1
    step = 0
    while step <= 2*k
      PhaseOrbit.product(g,g,z,p,k)
      i = 0
      while i < k
        u[i] = 0
        i += 1
      j = 2*k
      while j >= 0
        PhaseOrbit.product(u,z,v,p,k)
        i = 0
        while i < k
          u[i] = v[i]
          i += 1
        u[j%k] = (u[j%k]+a[j])%n
        j -= 1
      i = 0
      while i < k
        if step == 2*k && u[i] != 0 then raise "lift residual"
        g[i] = (g[i]+n-u[i])%n
        i += 1
      step += 1
    # Invert g using f <- f+1-f*g. Each step adds one t-adic digit.
    step = 0
    while step < 2*k
      PhaseOrbit.product(u,g,v,p,k)
      i = 0
      while i < k
        u[i] = (u[i]+n+(i == 0 ? 1 : 0)-v[i])%n
        i += 1
      step += 1
    PhaseOrbit.product(u,g,v,p,k)
    values = []
    i = 0
    while i < k
      if v[i] != (i == 0 ? 1 : 0) then raise "inverse"
      values.push(u[i])
      i += 1
    values
