# Finite fragment of Primes/Band and Primes/Scale. A band is a list of
# closed rational intervals. Nonnegative weights let us skip isolated events.
use core/calculus/certified_transcendentals

+ PrimeBand
  -> .exact(x)
    if !x.is_a?(Integer) && x.class_name != "Rational"
      raise "expected an integer or rational"
    Rational.coerce(x)

  -> .ordered(rows)
    rows.sort -> (x, y)
      x[0] < y[0] ? -1 : (x[0] > y[0] ? 1 : 0)

  -> .intervals(input)
    rows = []
    input.each -> (pair)
      raise "expected an interval" if pair.size != 2
      a = PrimeBand.exact(pair[0])
      b = PrimeBand.exact(pair[1])
      raise "expected positive interval of positive length" if a <= 0 || a >= b
      rows.push([a,b])
    result = PrimeBand.ordered(rows)
    i = 1
    while i < result.size
      raise "interval interiors overlap" if result[i - 1][1] > result[i][0]
      i += 1
    result

  -> new(core, dilations, scale)
    @core = PrimeBand.intervals(core)
    @h = PrimeBand.intervals(dilations)
    @x = PrimeBand.exact(scale)
    raise "expected a positive scale" if @x <= 0

  # A finite weight table lists each prime once. Other weights are zero.
  -> .weights(rows)
    weights = []
    rows.each -> (pair)
      raise "expected a prime and a weight" if pair.size != 2
      p = pair[0]
      w = PrimeBand.exact(pair[1])
      if !p.is_a?(Integer) || p < 2 || !p.prime? || w < 0
        raise "expected a prime and a nonnegative weight"
      weights.push([p,w])
    result = PrimeBand.ordered(weights)
    i = 1
    while i < result.size
      raise "duplicate prime" if result[i - 1][0] == result[i][0]
      i += 1
    result

  # Return [least weight, attaining dilation], or nil for an empty domain.
  # For consecutive distinct events the active set is constant in between.
  # The closed-band weight at an event dominates each adjacent cell's weight.
  -> minimum(rows)
    events = []
    @h.each -> (h)
      events.push([h[0], 1, Rational.new(0)])
      events.push([h[1], -1, Rational.new(0)])
    PrimeBand.weights(rows).each -> (pw)
      factor = @x / Rational.new(pw[0])
      @core.each -> (c)
        events.push([c[0] * factor, 0, pw[1]])
        events.push([c[1] * factor, 0, Rational.new(0) - pw[1]])
    events = PrimeBand.ordered(events)
    best = nil
    active = 0
    total = Rational.new(0)
    k = 0
    while k < events.size
      x = events[k][0]
      while k < events.size && events[k][0] == x
        active += events[k][1]
        total += events[k][2]
        k += 1
      if active > 0 && k < events.size
        if best == nil || total < best[0]
          best = [total, (x + events[k][0]) / Rational.new(2)]
    best

  # Given Frobenius masses, enclose the upstream weights and threshold.
  # "below" is a counterexample for the supplied table. It transfers to the
  # true weights only if no relevant mass has been omitted or understated.
  -> excess(masses, q, degree, margin, tolerance)
    if !q.is_a?(Integer) || q < 2 || !degree.is_a?(Integer) || degree <= 0
      raise "expected q >= 2 and a positive field degree"
    gap = PrimeBand.exact(margin)
    tol = PrimeBand.exact(tolerance)
    raise "invalid margin or tolerance" if gap < 0 || tol <= 0
    logq = CertifiedTranscendentals.log(q, tol)
    lo = []
    hi = []
    PrimeBand.weights(masses).each -> (pair)
      p = pair[0]
      factor = pair[1] * Rational.new(p - 1, (p ## int) * p)
      logp = CertifiedTranscendentals.log(p, tol)
      lo.push([p, factor * logp.lower_bound])
      hi.push([p, factor * logp.upper_bound])
    least = minimum(lo)
    return ["above", nil] if least == nil
    if least[0] >= gap + logq.upper_bound / Rational.new(degree)
      return ["above", least[1]]
    upper = minimum(hi)
    if upper[0] < gap + logq.lower_bound / Rational.new(degree)
      return ["below", upper[1]]
    ["unknown", nil]

  # In Q(zeta_l) for an odd prime l, h acts by zeta -> zeta^h.
  # The upstream predicate uses h^-1. A prime contributes mass one
  # exactly when p*h = 1 mod l. Scan the whole possible range, including
  # primes active only at a boundary. This is intended for small examples.
  -> cyclotomic_masses(l, h)
    if !l.is_a?(Integer) || l < 3 || !l.prime? || !h.is_a?(Integer) || h < 1 || h >= l
      raise "expected an odd prime conductor and an invertible exponent in canonical range"
    range = prime_range()
    table = []
    p = range[0]
    hi = range[1]
    while p <= hi
      if ((p ## int) * h) % l == 1 && p.prime?
        table.push([p, 1])
      p += 1
    table

  -> cyclotomic_excess(l, h, q, margin, tolerance)
    masses = cyclotomic_masses(l, h)
    excess(masses, q, l - 1, margin, tolerance)

  -> prime_range()
    return [2,1] if @core.size == 0 || @h.size == 0
    lo = (@x * @core[0][0] / @h[@h.size - 1][1]).ceil
    hi = (@x * @core[@core.size - 1][1] / @h[0][0]).floor
    [lo < 2 ? 2 : lo, hi]

  # Splitting field of X^3-2. The result is the order of Frobenius,
  # or zero at a ramified prime. In S3 each order determines its class.
  -> .s3_order(p)
    if !p.is_a?(Integer) || p < 2 || !p.prime?
      raise "expected a prime"
    return 0 if p == 2 || p == 3
    return 2 if p % 3 == 2
    # A nonzero cube in F_p has three roots when p = 1 mod 3.
    e = (p - 1) / 3
    x = 2
    a = 1
    while e > 0
      a = ((a ## int) * x) % p if e % 2 == 1
      x = ((x ## int) * x) % p
      e = e / 2
    a == 1 ? 1 : 3

  # For ONE automorphism of the specified order, not its whole class.
  # Inverting the chosen automorphism leaves its conjugacy class unchanged.
  -> s3_masses(order)
    if !order.is_a?(Integer) || order < 1 || order > 3
      raise "expected a Frobenius order of 1, 2 or 3"
    class_size = [0,1,3,2][order]
    range = prime_range()
    table = []
    p = range[0]
    while p <= range[1]
      if p.prime? && PrimeBand.s3_order(p) == order
        table.push([p,Rational.new(1,class_size)])
      p += 1
    table

  -> s3_excess(order, q, margin, tolerance)
    if PrimeBand.s3_order(q) != 1
      raise "expected a completely split prime"
    excess(s3_masses(order), q, 6, margin, tolerance)
