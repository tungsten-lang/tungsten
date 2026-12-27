# Exact rounding with a common integer input, a conservation law or
# reflected parameters. See CORRELATED_ROUNDING.md for the hypotheses.
use tungsten-arithmetic-geometry/scale_rounding

+ CorrelatedRounding
  -> .residue(x, m)
    if !m.is_a?(Integer) || m <= 0 || !x.is_a?(Integer) then raise "expected integer and positive modulus"
    r = x % m
    r < 0 ? r+m : r

  # Covariance of {(N+a)/d} and {(N+b)/e}, N uniform over a period.
  -> .covariance(d, a, e, b)
    u = CorrelatedRounding.residue(a,d)
    v = CorrelatedRounding.residue(b,e)
    g = d.gcd(e)
    h = CorrelatedRounding.residue(v-u,g)
    (Rational.new(g)*g - 1 - Rational.new(6)*h*(g-h)) / (Rational.new(12)*d*e)

  # terms = [[denominator, integer shift, rational weight], ...].
  # Returns a common period, mean and variance of the weighted sum.
  # The period need not be minimal, especially with signed weights.
  -> .moments(terms)
    if terms.class_name != "Array" then raise "expected an array of triples"
    period = 1
    mean = Rational.new(0)
    variance = Rational.new(0)
    seen = []
    terms.each -> (term)
      if term.class_name != "Array" || term.size != 3 then raise "expected denominator, shift and weight"
      d = term[0]
      a = CorrelatedRounding.residue(term[1],d)
      w = ScaleRounding.exact(term[2])
      period = (Rational.new(period) * (d / period.gcd(d))).numerator
      mean += w*(d-1) / 2 / d
      variance += w*w*CorrelatedRounding.covariance(d,a,d,a)
      seen.each -> (prev)
        variance += w*2*prev[2]*CorrelatedRounding.covariance(d,a,prev[0],prev[1])
      seen.push([d,a,w])
    [period,mean,variance]

  # k distinct shifts mod q, with at least multiplicity ordered realizations
  # of each nonzero difference. Return the unrestricted minimum and
  # the stronger lower bound using this multiplicity. The caller
  # checks the actual difference counts (the size test is necessary).
  -> .cyclic_bounds(q,k,multiplicity = 0)
    if !q.is_a?(Integer) || !k.is_a?(Integer) || !multiplicity.is_a?(Integer)
      raise "expected integer parameters"
    if q < 1 || k < 0 || k > q || multiplicity < 0 || Rational.new(k)*(k-1) < Rational.new(multiplicity)*(q-1)
      raise "impossible cyclic parameters"
    m = k == 0 ? 1 : q / q.gcd(k)
    mm = Rational.new(m)*m
    best = (mm-1) / (12*mm)
    if multiplicity == 0 || q == 1 then return [best,best]
    # Bound for a window of width q-h is no larger than for h
    # when 2*h <= q. Accumulate only the excess over integrality.
    n = q ## int
    a = k ## int
    b = multiplicity ## int
    h = 1 ## int
    extra = 0 ## int
    while 2*h <= n
      x = h*a
      r = x%n
      delta = n*(x+b*h*(h-1))-x*x-r*(n-r)
      if delta > 0 then extra += 2*h == n ? delta : 2*delta
      h += 1
    [best,best+Rational.new(extra) / 2 / q / q / q]

  # Select k distinct shifts to maximize the minimum cyclic sum
  # and minimize the maximum, for any nonincreasing response profile.
  # Window counts telescope to floor(h*k/q) and ceil(h*k/q).
  -> .cyclic_extrema(values,k)
    if values.class_name != "Array" || values.size == 0 || !k.is_a?(Integer) || k < 0 || k > values.size
      raise "expected nonempty profile and a valid subset size"
    q = values.size
    marks = []
    low = Rational.new(0)
    spread = Rational.new(0)
    previous = nil
    r = 0
    h = 1
    values.each -> (x)
      v = ScaleRounding.exact(x)
      if previous != nil && previous < v then raise "expected a nonincreasing profile"
      # r is (h-1)*k mod q. The upper and lower prefix counts
      # differ by one exactly when their argument is nonintegral.
      before = r
      r += k
      if r >= q
        r -= q
        low += v
        marks.push(h%q)
      if before == 0 && r != 0 then spread += v
      if before != 0 && r == 0 then spread -= v
      previous = v
      h += 1
    [marks,low,low+spread]

  # Nearest projection of an integer vector to the sum-zero hyperplane.
  # Return [residue key, projected point, signed residual]. Compare the
  # s consecutive cuts of the sorted fractional parts. Prefer the largest
  # first residual on energy ties, including the fully tied orbit.
  -> .project(xs, modulus)
    if xs.class_name != "Array" || xs.size < 2 then raise "expected at least two coordinates"
    if !modulus.is_a?(Integer) || modulus < 1 then raise "expected positive integer modulus"
    s = xs.size
    k = []
    f = []
    sum = Rational.new(0)
    xs.each -> (value)
      x = ScaleRounding.exact(value)
      sum += x
      k.push(x.floor)
      f.push(x-x.floor)
    if sum != 0 then raise "projection input must have zero sum"
    best = nil
    largest = nil
    lift = []
    cut = 0
    while cut < s
      total = Rational.new(0)
      squares = Rational.new(0)
      j = 0
      i = 0
      while i < s
        total += f[i]
        squares += f[i]*f[i]
        if f[i] > f[j] then j = i
        i += 1
      cost = squares*s - total*total
      lead = f[0]*s - total
      if best == nil || cost < best || (cost == best && lead > largest)
        best = cost
        largest = lead
        lift = []
        k.each -> (z)
          lift.push(z)
      f[j] -= 1
      k[j] += 1
      cut += 1
    avg = Rational.new(0)
    lift.each -> (z)
      avg += z
    avg = avg / s
    # Canonical lift has sum in 0..s-1. The last residue is redundant.
    shift = avg.floor
    key = [((avg-shift)*s).numerator]
    point = []
    errors = []
    i = 0
    while i < s
      y = lift[i]-avg
      point.push(y)
      errors.push(xs[i]-y)
      if i+1 < s then key.push(CorrelatedRounding.residue(lift[i]-shift,modulus))
      i += 1
    [key,point,errors]

  # Given coefficient enclosures in ascending order, enclose
  # sum_{i >= start} c_i t^(i-start) on [0,limit]. In particular
  # start=1 bounds the entire difference quotient at zero.
  -> .polynomial_range(lower, upper, limit, start = 0)
    if lower.class_name != "Array" || upper.class_name != "Array" || lower.size != upper.size
      raise "expected equally sized coefficient arrays"
    if !start.is_a?(Integer) || start < 0 || start > lower.size then raise "invalid starting degree"
    cap = ScaleRounding.exact(limit)
    if cap < 0 then raise "negative upper endpoint"
    lo = Rational.new(0)
    hi = Rational.new(0)
    i = lower.size
    while i > start
      i -= 1
      a = ScaleRounding.exact(lower[i])
      b = ScaleRounding.exact(upper[i])
      if a > b then raise "inverted coefficient interval"
      lo = a + (lo < 0 ? cap*lo : 0)
      hi = b + (hi > 0 ? cap*hi : 0)
    [lo,hi]
