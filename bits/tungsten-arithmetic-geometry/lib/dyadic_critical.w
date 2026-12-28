# Local critical points of a product on an odd consecutive block.
# Counts are of roots, not irreducible factors. See DYADIC_CRITICAL.md.
use ./phase_parity

+ DyadicCritical
  -> .validate(h)
    if !h.is_a?(Integer) || h < 3 || h > 2147483647 || h%2 == 0 then raise "expected odd length 3..2147483647"

  # Valuation of the unique shallowest pair generating a quadratic
  # extension by the square root of a unit congruent to 3 modulo 4.
  -> .depth(h)
    DyadicCritical.validate(h)
    t = (h+1) / 4
    j = 0
    while t%2 == 0
      j += 1
      t = t / 2
    j

  # A witness for independence over Q of 1 and one signed root per
  # opposite pair. Composite lengths need a separate orbit test.
  -> .prime_witness(h)
    DyadicCritical.validate(h)
    if !PhaseParity.prime(h) then return []
    [h,DyadicCritical.depth(h)]

  # Split only at odd parents. The even child is 2^a copies of q.
  -> .visit(m,copies,totals)
    if m == 1 then return
    n = 2*((m+1) / 4)
    q = n
    a = 0
    count = 1
    while q%2 == 0
      a += 1
      q = q / 2
      count *= 2
    count2 = 2**(1+a / 2)
    totals[0] += copies*(count-count2)
    if a%2 == 0
      totals[1] += copies*count2
    else
      totals[2] += copies*count2
    DyadicCritical.visit(m-n,copies,totals)
    DyadicCritical.visit(q,copies*count,totals)

  -> .counts(h)
    DyadicCritical.validate(h)
    totals = [0,0,0]
    DyadicCritical.visit(h,1,totals)
    if totals[0]+totals[1]+totals[2] != h-1 then raise "dyadic partition"
    totals
