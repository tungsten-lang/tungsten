# Sufficient unramified-lift test for the integral derivative roots
# when p exactly divides the node count. See PHASE_DIGITS.md.
use tungsten-arithmetic-geometry/phase_parity

+ PhaseDigits
  -> .derivative(a,p)
    d = []
    i = 1
    while i < a.size
      d.push((i*a[i])%p)
      i += 1
    d

  -> .squarefree(a,p)
    b = PhaseDigits.derivative(a,p)
    while b.size > 0
      if b[b.size-1] == 0
        b.pop()
      else
        if a.size < b.size
          tmp = a
          a = b
          b = tmp
        else
          x = b[b.size-1]
          y = a.pop()
          j = 0
          k = a.size+1-b.size
          while j < a.size
            t = a[j]*x
            if j >= k then t += p*p-y*b[j-k]
            a[j] = t%p
            j += 1
    while a.size > 0 && a[a.size-1] == 0
      a.pop()
    a.size == 1

  -> .simple_block(n,p)
    a = n / p
    b = n%p
    if b == 0 || (a > 0 && (a%p == 0 || a%p == p-1)) then return false
    poly = [1]
    i = 1
    while i <= b
      poly.push(1)
      j = i-1
      while j > 0
        poly[j] = (poly[j-1]+(p-i)*poly[j])%p
        j -= 1
      poly[0] = (poly[0]*(p-i))%p
      i += 1
    d = PhaseDigits.derivative(poly,p)
    if a == 0 then return PhaseDigits.squarefree(d,p)
    e = []
    j = 0
    while j < p+b
      e.push(0)
      j += 1
    j = 0
    while j <= b
      e[j] = ((p-(a+j)%p)*poly[j])%p
      j += 1
    j = 0
    while j < b
      e[p+j] = d[j]
      j += 1
    PhaseDigits.squarefree(e,p)

  -> .unramified(h,p)
    PhaseParity.validate(p)
    if p > 2003 || !h.is_a?(Integer) || h < 3 then raise "need h >= 3, p <= 2003"
    if h%p != 0 then return false
    pending = [h / p]
    done = []
    while pending.size > 0
      n = pending.pop()
      if !done.include?(n)
        if !PhaseDigits.simple_block(n,p) then return false
        done.push(n)
        if n >= p
          pending.push(n / p)
          pending.push(n / p+1)
    true
