# Obstruction to even classes of rational coordinate functionals.
# The test is one-sided. See PHASE_NORM.md.
use tungsten-arithmetic-geometry/phase_parity

+ PhaseNorm
  -> .residues(p)
    PhaseParity.validate(p)
    if p > 4093 then raise "prime above 4093"
    PhaseNorm.table(p)

  # index j gives the signed square class of the odd reciprocal
  # square sum through 2*j-1, or 2 for valuation exactly one.
  -> .table(p) (i64) i64[]
    squares = i64[p]
    out = i64[p]
    i = 1
    while i < p
      squares[(i*i)%p] = 1
      i += 1
    a = 0
    b = 1
    j = 1
    while 2*j < p
      t = (2*j-1)*(2*j-1)
      a = (t*a+b)%(p*p)
      b = (t*b)%(p*p)
      if a%p == 0
        if a != 0 then out[j] = 2
      else
        out[j] = squares[a%p] == 1 ? 1 : -1
      j += 1
    out

  -> .reject(q,p)
    if !q.is_a?(Integer) || q < 2 || q > 1000000000000 then raise "q outside 2..10^12"
    tab = PhaseNorm.residues(p)
    n = 2*q-1
    while n >= p
      n = n / p
    c = tab[(n+1) / 2]
    if c == 0 then return false
    odd = false
    while q%p == 0
      q = q / p
      odd = !odd
    if c == 2 then return !odd
    if odd then return true
    v = 1
    j = 0
    while 2*j < p-1
      v = (v*(q%p))%p
      j += 1
    (v == 1 && c == -1) || (v == p-1 && c == 1)
