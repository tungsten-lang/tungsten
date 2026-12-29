# Ordinary square root of the exponential moments of t/sinh(t).
# For p = 3 mod 4 the character of order 2 uses just one entry.
use tungsten-arithmetic-geometry/phase_parity

+ PhaseQuadratic
  -> .digit(p)
    if !p.is_a?(Integer) || p < 7 || p > 200000 || p%4 != 3 || !PhaseParity.prime(p) then raise "need prime 7..200000 congruent to 3 modulo 4"
    PhaseQuadratic.evaluate(p)

  -> .evaluate(p) (i64) i64
    m = (p+1) / 4
    d = i64[m+1]
    e = i64[m+1]
    c = i64[m+1]
    b = i64[m+1]
    d[0] = 1
    e[0] = 1
    c[0] = 1
    b[0] = 1
    f = 1
    i = 1
    while i <= m
      f = f*(2*i)*(2*i+1)%p
      i += 1
    # One inverse factorial, all others by descent.
    v = 1
    n = p-2
    while n > 0
      if n%2 == 1 then v = v*f%p
      f = f*f%p
      n = n / 2
    i = m
    while i > 0
      d[i] = v
      v = v*(2*i)*(2*i+1)%p
      i -= 1
    if v != 1 then raise "factorial"
    f = 1
    i = 1
    while i <= m
      s = 0
      r = 0
      j = 1
      while j <= i
        s += d[j]*e[i-j]
        r += b[j]*b[i-j]
        j += 1
      e[i] = (p-s%p)%p
      f = f*(2*i-1)*(2*i)%p
      c[i] = e[i]*f%p
      b[i] = (p+c[i]-r%p)*((p+1) / 2)%p
      i += 1
    2*b[m]%p
