# Lagrange inversion for every first digit on a prime outer orbit.
use tungsten-arithmetic-geometry/phase_parity

+ PhaseRows
  -> .digits(p)
    PhaseParity.validate(p)
    if p > 4093 then raise "need odd prime <= 4093"
    PhaseRows.compute(p)

  -> .compute(p) (i64) i64[]
    k = (p-1) / 2
    inv = i64[p]
    inv[1] = 1
    i = 2
    while i < p
      inv[i] = p-((p / i)*inv[p%i])%p
      i += 1
    c = i64[k]
    b = i64[k]
    a = i64[k]
    c[0] = 1
    b[0] = 1
    a[0] = 1
    i = 1
    while i < k
      s = 0
      v = 1
      j = 1
      while j <= 2*i
        v = v*(2*i-j+1)*inv[j]%p
        if j%2 == 0 then s += v*inv[j+1]*c[i-j / 2]
        j += 1
      c[i] = (p-s%p)%p
      # Differentiate C^(1-2i), collecting the two sums before
      # applying the weight. This avoids a growing signed sum.
      j = 1
      while j <= i
        u = 0
        w = 0
        l = 1
        while l <= j
          t = c[l]*a[j-l]
          u += t
          w += t*l
          l += 1
        a[j] = ((2*p-((2*i-2)*(w%p))%p-(j*(u%p))%p)*inv[j])%p
        j += 1
      b[i] = a[i]*inv[p+1-2*i]%p
      i += 1
    b
