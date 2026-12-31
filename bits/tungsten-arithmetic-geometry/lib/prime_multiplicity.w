# Polynomials over F_p in ascending order. The zero polynomial is [].
# Only roots of multiplicity at least three are retained by triple().
use tungsten-arithmetic-geometry/phase_parity

+ PrimeMultiplicity
  -> .trim(f)
    while f.size > 0 && f[f.size-1] == 0
      f.pop()
    f

  -> .deriv(f,p)
    a = []
    i = 1
    while i < f.size
      a.push((f[i]*(i%p))%p)
      i += 1
    PrimeMultiplicity.trim(a)

  -> .inverse(a,p)
    e = p-2
    b = 1
    while e > 0
      if e%2 == 1 then b = (b*a)%p
      a = (a*a)%p
      e = e / 2
    b

  # Destructive Euclidean algorithm, internal use on copies.
  -> .reduce(a,b,p)
    while b.size > 0
      inv = PrimeMultiplicity.inverse(b[b.size-1],p)
      while a.size >= b.size
        z = (a[a.size-1]*inv)%p
        k = a.size-b.size
        i = 0
        while i < b.size
          a[i+k] = (a[i+k]+p*p-z*b[i])%p
          i += 1
        PrimeMultiplicity.trim(a)
      temp = a
      a = b
      b = temp
    if a.size == 0 then return a
    scale = PrimeMultiplicity.inverse(a[a.size-1],p)
    i = 0
    while i < a.size
      a[i] = a[i]*scale%p
      i += 1
    a

  -> .triple(f,p)
    if p < 3 || p > 1000000000 || !PhaseParity.prime(p) then raise "odd prime required up to 10^9"
    a = []
    f.each -> (x)
      if !x.is_a?(Integer) || x < 0 || x >= p then raise "residue out of range"
      a.push(x)
    PrimeMultiplicity.trim(a)
    if a.size == 0 then raise "zero polynomial"
    b = PrimeMultiplicity.deriv(a,p)
    c = PrimeMultiplicity.deriv(b,p)
    g = PrimeMultiplicity.reduce(a,b,p)
    if g.size == 1 then return g
    PrimeMultiplicity.reduce(g,c,p)
