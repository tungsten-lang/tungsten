# Sufficient certificates for simultaneous one-sided half phases
# of the left critical points of a product on consecutive integers.
# An empty certificate makes no assertion. See PHASE_PARITY.md.
+ PhaseParity
  -> .prime(n)
    if !n.is_a?(Integer) then raise "expected an integer"
    if n < 2 then return false
    j = 2
    while j <= n / j
      if n%j == 0 then return false
      j += 1
    true

  -> .validate(p)
    if !p.is_a?(Integer) || p < 3 || p > 32767 || !PhaseParity.prime(p) then raise "expected an odd prime <= 32767"

  # Least positive j with 2^j = -1 modulo p, or zero.
  -> .negating_power(p)
    PhaseParity.validate(p)
    x = 1
    j = 0
    while j < (p-1) / 2
      x = (2*x)%p
      j += 1
      if x == p-1 then return j
      if x == 1 then return 0
    0

  # Constant term of V' for h = p-1 modulo p^2, divided by p.
  # V(W) is the product of W-(2j-1)^2 for j=1,...,(p-1)/2.
  -> .constant(p)
    PhaseParity.validate(p)
    if p < 5 then raise "need p >= 5"
    mod = p*p
    a = 1
    b = 0
    k = 1
    while k < p
      v = mod-k*k
      b = (a+v*b)%mod
      a = (a*v)%mod
      k += 2
    if b%p != 0 then raise "unexpected constant"
    b / p

  # Compute [W^((q+1)/2)] A(W)^(-q) mod p, where q is the
  # odd part of p-1. The derivative is written in reverse order.
  -> .coefficient(p)
    PhaseParity.validate(p)
    if p < 5 then raise "need p >= 5"
    n = p-1
    q = n
    while q%2 == 0
      q = q / 2
    k = (q+1) / 2
    mod = p*p
    a = [1]
    j = 1
    while j <= n / 2
      if j <= k then a.push(0)
      i = a.size-1
      v = mod-j*j
      while i > 0
        a[i] = (a[i]+v*a[i-1])%mod
        i -= 1
      j += 1
    j = 1
    while j <= k
      if a[j]%p != 0 then raise "nonintegral coefficient"
      a[j] = ((p-2*j)*(a[j] / p))%p
      j += 1
    # A C' = -q A' C. All denominators here are units.
    c = [1]
    inv = [0,1]
    j = 1
    while j <= k
      if j > 1 then inv.push(p-((p / j)*inv[p%j])%p)
      t = 0
      i = 1
      while i <= j
        t = (t+(j+(q-1)*i)*a[i]*c[j-i])%p
        i += 1
      c.push(((p-t)*inv[j])%p)
      j += 1
    [q,c[k]]

  -> .certificate(h)
    if !h.is_a?(Integer) || h < 4 || h > 32766 then raise "expected 4 <= h <= 32766"
    if h%2 == 0
      if PhaseParity.prime(h-1)
        j = PhaseParity.negating_power(h-1)
        if j > 0 then return ["flip",h-1,j]
      if PhaseParity.prime(h+1)
        b = PhaseParity.constant(h+1)
        if b > 0 then return ["constant",h+1,b]
      return []
    if !PhaseParity.prime(h) then return []
    if h%8 == 3 || h%8 == 5 then return ["parity",h,(h+1) / 4]
    a = PhaseParity.coefficient(h)
    if a[0] == 1 then return ["power",h,1]
    if a[1] > 0 then return ["series",h,a[1]]
    []
