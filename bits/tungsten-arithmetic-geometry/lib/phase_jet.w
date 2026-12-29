# Necessary digit conditions for a nonzero trace factor at h = p-1.
# Input contracts and the block equations are in PHASE_JET.md.
use tungsten-arithmetic-geometry/phase_parity

+ PhaseJet
  -> .interval_size(p)
    PhaseParity.validate(p)
    if p < 23 then raise "need prime >= 23"
    p / 4-p / 6

  # Test Z0 = U(A^2-WB^2), Z1 = 2UA, Z2 = U mod W^u.
  -> .admissible(p,z0,z1,z2)
    PhaseParity.validate(p)
    u = z2.size
    if u < 1 || z0.size != u || z1.size != u then raise "block size"
    [z0,z1,z2].each -> (block)
      block.each -> (x)
        if !x.is_a?(Integer) || x < 0 || x >= p then raise "noncanonical residue"
    t = 0
    while t < u && z2[t] == 0
      if z0[t] != 0 || z1[t] != 0 then return false
      t += 1
    # Divide out W^t before truncating the discriminant.
    j = 0
    while j < u-t
      a = 0
      k = 0
      while k <= j
        x = z1[t+k]*z1[t+j-k]
        y = 4*z0[t+k]*z2[t+j-k]
        a = (a+x+4*p*p-y)%p
        k += 1
      if a != 0
        if j%2 == 0 then return false
        b = 1
        e = (p-1) / 2
        while e > 0
          if e%2 == 1 then b = (b*a)%p
          a = (a*a)%p
          e = e / 2
        return b == 1
      j += 1
    true

  # Prefix c[j] = [X^(2j)] S, exact or reduced modulo p^4.
  # Every returned degree is only a candidate. Empty certifies sharpness
  # when the supplied coefficients are the true ones for this prime.
  -> .degrees(p,c)
    n = PhaseJet.interval_size(p)
    need = 3*((n-1) / 2)
    if c.size < n || c.size < need then raise "short prefix"
    mod = p*p*p*p
    vals = []
    i = 0
    while i < n || i < need
      if !c[i].is_a?(Integer) || c[i]%p != 0 then raise "bad monomial reduction"
      vals.push((c[i]%mod+mod)%mod)
      i += 1
    len = 0
    while len < n && vals[len]%(p*p) == 0
      len += 1
    if len == n then raise "violates interval bound"
    result = []
    u = 3
    while 2*u <= len
      a = []
      b = []
      d = []
      j = 0
      while j < u
        if vals[j]%(p*p*p) != 0 then return result
        a.push(vals[j] / (p*p*p))
        b.push((vals[u+j] / (p*p))%p)
        d.push((vals[2*u+j] / p)%p)
        j += 1
      if PhaseJet.admissible(p,a,b,d) then result.push(2*u)
      u += 1
    result
