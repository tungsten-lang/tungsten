# Exact rational polynomial root finding shared by polynomial-sign
# existential witnesses and discovery passes.

# Synthetic division gives the next Taylor coefficient as remainder.
# The quotient needs independent storage. Other poles use the same input.
-> coefficient_deflate(c, r)
  quotient = Array.new(c.size-1, Q_ZERO)
  v = c[c.size-1]
  k = c.size-2
  while k >= 0
    quotient[k] = v
    v = q_add(c[k], q_mul(r, v))
    k -= 1
  [quotient, v]

# For x^n = r over Q there is no coefficient enumeration. Test the exact
# numerator and denominator roots separately, including odd negative roots.
-> rational_exact_root(n, k)
  low = 0
  high = 1
  while high ** k < n
    high *= 2
    if high > 1152921504606846976
      return nil
  while low + 1 < high
    mid = (low+high) / 2
    if mid ** k < n
      low = mid
    else
      high = mid
  high ** k == n ? high : nil

-> rational_quadratic_roots(a, b, c)
  d = q_sub(q_mul(b, b), q_mul([4, 1], q_mul(a, c)))
  if d[0] < 0
    return []
  r = q_make(d[0].isqrt, d[1].isqrt)
  if q_mul(r, r) != d
    return []
  den = q_add(a, a)
  [q_div(q_sub(r, b), den), q_div(q_neg(q_add(b, r)), den)].uniq

-> rational_power_roots(q, n)
  if n == 1 || q_zero?(q)
    return [q]
  if n > 8 || (q[0] < 0 && n % 2 == 0)
    return []
  a = rational_exact_root(q[0].abs, n)
  b = rational_exact_root(q[1], n)
  if a == nil || b == nil
    return []
  root = q_make(q[0] < 0 ? -a : a, b)
  n % 2 == 0 ? [root, q_neg(root)] : [root]

-> rational_divisors(n)
  out = []
  i = 1
  while i*i <= n
    if n % i == 0
      out.push(i)
      if i*i != n
        out.push(n / i)
    i += 1
  out

# Clear denominators into a primitive integer polynomial. By the
# rational root theorem only divisors of the endpoints need testing.
# Deflate an exact root and recurse down to the quadratic formula.
-> rational_poly_roots(c)
  if c.size > 3
    if q_zero?(c[c.size-1])
      return rational_poly_roots(c[0...c.size-1])
    if q_zero?(c[0])
      return ([Q_ZERO] + rational_poly_roots(c[1...c.size])).uniq
    den = 1
    c.each -> (q) den = zmul(den / int_gcd(den, q[1]), q[1])
    coeffs = c.map(-> (q) zmul(q[0], den / q[1]))
    content = 0
    coeffs.each -> (n) content = int_gcd(content, n)
    constant = coeffs[0].abs / content
    leading = coeffs[c.size-1].abs / content
    if constant > 1048576 || leading > 1048576
      return []
    nums = rational_divisors(constant)
    dens = rational_divisors(leading)
    if nums.size * dens.size > 1024
      return []
    dens.each -> (d)
      nums.each -> (n)
        if int_gcd(n, d) == 1
          [q_make(n, d), q_make(-n, d)].each -> (root)
            rem = c[c.size-1]
            k = c.size-2
            while k >= 0
              rem = q_add(c[k], q_mul(rem, root))
              k -= 1
            if q_zero?(rem)
              quotient = coefficient_deflate(c, root)[0]
              return ([root] + rational_poly_roots(quotient)).uniq
    return []
  if !q_zero?(c[2])
    return rational_quadratic_roots(c[2], c[1], c[0])
  q_zero?(c[1]) ? [] : [q_div(q_neg(c[0]), c[1])]
