# The first two low coefficients of S(X) = V'(X^2), V(W) =
# product_{1 <= j < p odd} (W-j^2). See PHASE_NEIGHBOR.md.
use tungsten-arithmetic-geometry/phase_parity

+ PhaseNeighbor
  -> .digits(p)
    if !p.is_a?(Integer) || p < 7 || p > 3000000 || !PhaseParity.prime(p) then raise "need prime in 7..3000000"
    PhaseNeighbor.product(p)

  -> .product(p) (i64)
    # Low base-p digits, indexed by 3*degree + digit. All
    # accumulators fit in i64 for the checked public input.
    if p < 7 || p > 3000000 then raise "bounds"
    a = i64[9]
    a[0] = 1
    k = 1
    while k < p
      # -k^2 = x + p*y - p^2, with x,y nonnegative.
      q = (p-k)*(p+k)
      x = q%p
      y = q / p
      i = 6
      while i >= 0
        u = a[i]*x
        v = a[i+1]*x+a[i]*y
        z = a[i+2]*x+a[i+1]*y+p-a[i]
        if i >= 3
          u += a[i-3]
          v += a[i-2]
          z += a[i-1]
        v += u / p
        z += v / p
        a[i] = u%p
        a[i+1] = v%p
        a[i+2] = z%p
        i -= 3
      k += 2
    if a[3] != 0 || a[6] != 0 then raise "bad reduction"
    [a[4],a[5],(2*a[7])%p]

  -> .certifies(p)
    if p.is_a?(Integer) && p == 5 then return true
    v = PhaseNeighbor.digits(p)
    v[0] != 0 || v[1] != 0 || v[2] != 0

  # In dimension p+1, return the order of 2 when it certifies
  # conjugacy to the negative by the cycle argument. Zero is inconclusive.
  -> .plus_order(p)
    if !p.is_a?(Integer) || p < 3 || p > 3000000 || !PhaseParity.prime(p) then raise "need odd prime <= 3000000"
    x = 2
    j = 1
    while x != 1
      x = 2*x%p
      j += 1
    if j%2 == 0 || 2*j == p-1 then return j
    0
