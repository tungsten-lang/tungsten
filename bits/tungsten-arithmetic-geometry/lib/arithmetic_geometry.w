# Planar shared indices. A site is a pair of integer coordinates.
# Geometry is numerical. The rank and dyadic error budget are exact.
+ SharedIndex
  ro :dimension

  -> new(@dimension, sites)
    if !Polygon.integer?(@dimension) || @dimension < 1
      raise "expected a positive integer dimension"
    if sites.class_name != "Array" || sites.size == 0
      raise "expected at least one site"
    @sites = []
    sites.each -> (s)
      if s.class_name != "Array" || s.size != 2 || !Polygon.integer?(s[0]) || !Polygon.integer?(s[1])
        raise "expected a pair of integer coordinates"
      @sites.push([s[0], s[1]])

  # One leg per distinct site, including interior sites. Return a copy.
  -> support()
    points = []
    Polygon.sort_points(@sites).each -> (s)
      n = points.size
      if n == 0 || points[n-1][0] != s[0] || points[n-1][1] != s[1]
        points.push([s[0],s[1]])
    points

  -> cost_bits
    hull = Polygon.convex_hull(@sites)
    length = ~0.0
    i = 0
    while i < hull.size
      a = hull[i]
      b = hull[(i + 1) % hull.size]
      length += Math.hypot((b[0] - a[0]).to_f, (b[1] - a[1]).to_f)
      i += 1
    length * ~0.5 * Math.log2(@dimension.to_f)

  # A cut can separate even an interior site. Keep all sites, not just hull vertices.
  -> crosses?(left)
    count = 0
    @sites.each -> (s)
      i = 0
      while i < left.size
        if left[i][0] == s[0] && left[i][1] == s[1]
          count += 1
          break
        i += 1
    count > 0 && count < @sites.size

  -> .cut_rank(indices, left)
    rank = 1 ## int
    indices.each -> (index)
      rank *= index.dimension if index.crosses?(left)
    rank

  # Y = Z + G + E, with Z dyadic of depth b, G even integral,
  # ||E||^2 <= (u/v) ||Y||^2. See the proof in the README.
  -> .rank_floor(rank, b, u, v)
    if !Polygon.integer?(rank) || rank < 1 || !Polygon.integer?(b) || b < 0
      raise "expected positive integer rank and nonnegative integer depth"
    if !Polygon.integer?(u) || !Polygon.integer?(v) || u < 0 || u >= v
      raise "squared relative error must be an integer ratio between zero inclusive and one exclusive"
    return rank if u == 0
    loss = (((4 ** b) ## int) * u * rank) / v
    loss >= rank ? 0 : rank - loss

  # Here a/d is the relative error itself. G is divisible by 2^q.
  # Combine the lattice estimate with an entirely rational minor bound.
  -> .robust_rank(rank, b, q, a, d)
    if !Polygon.integer?(q) || q < 1 || !Polygon.integer?(a) || !Polygon.integer?(d) || a < 0 || d <= a
      raise "expected a positive divisibility depth and nonnegative relative error below one"
    aa = (a ## int) * a
    dd = (d ## int) * d
    lattice = SharedIndex.rank_floor(rank, b, aa, dd)
    return rank if lattice == rank
    remain = Rational.new(dd - aa, dd)
    z = Rational.new(d - a, (3 ## int) * d + a)
    log_bound = Rational.new(24,25) * (Rational.new(3) * z + z * z * z)
    minor = (Rational.new(rank, (q ## int) + b) * (remain * (q - 1) + log_bound)).ceil
    minor > lattice ? minor : lattice

# Positive primitive a + b = c. Coprimality makes all three supports disjoint.
+ AbcTriple
  ro :a
  ro :b
  ro :c

  -> new(@a, @b)
    if !Polygon.integer?(@a) || !Polygon.integer?(@b) || @a < 1 || @b < 1 || @a.gcd(@b) != 1
      raise "expected positive coprime summands"
    @c = (@a ## int) + (@b ## int)

  -> .radical(n)
    if !Polygon.integer?(n) || n < 1
      raise "expected a positive integer"
    return 1 if n == 1
    product = 1 ## int
    n.factor.primes.each -> (p)
      product *= p
    product

  -> radical
    (AbcTriple.radical(@a) ## int) * AbcTriple.radical(@b) * AbcTriple.radical(@c)

  -> .validate_exponent(p, q)
    if !Polygon.integer?(p) || !Polygon.integer?(q) || p < 0 || q < 1
      raise "expected nonnegative numerator and positive denominator"

  # q-th power of c / rad(abc)^(1+p/q). Compare using one fixed (p, q).
  -> score(p, q)
    AbcTriple.validate_exponent(p, q)
    Rational.new(@c ** q, radical ** (p + q))

  # All primitive triples with radical < c, one representative per swap.
  # Bucket past summands by radical. The smaller radical r must satisfy
  # r^2 <= floor((c-1)/rad(c)), even when the smaller integer is the other one.
  -> .hits(limit)
    if !Polygon.integer?(limit) || limit < 2
      raise "expected an integer cutoff of at least two"
    rad = i64[limit + 1]
    prev = i64[limit + 1]
    head = i64[limit + 1]
    i = 1
    while i <= limit
      rad[i] = 1
      i += 1
    i = 2
    while i <= limit
      if rad[i] == 1
        j = i
        while j <= limit
          rad[j] = rad[j] * i
          j += i
      i += 1
    hits = []
    c = 2
    while c <= limit
      r = rad[c - 1]
      prev[c - 1] = head[r]
      head[r] = c - 1
      bound = (c - 1) / rad[c]
      r = 1
      while r * r <= bound
        if r.gcd(c) == 1
          a = head[r]
          while a != 0
            b = c - a
            if r < rad[b] && rad[b] <= bound / r
              if a < b
                hits.push(AbcTriple.new(a, b))
              else
                hits.push(AbcTriple.new(b, a))
            a = prev[a]
        r += 1
      c += 1
    hits

  # The unit triple dominates every non-hit at every nonnegative
  # exponent increment. Equality rad(abc) = c forces a = b = 1.
  -> .maximizers(limit, p, q)
    AbcTriple.validate_exponent(p, q)
    unit = AbcTriple.new(1, 1)
    winners = [unit]
    high = unit.score(p, q)
    AbcTriple.hits(limit).each -> (triple)
      value = triple.score(p, q)
      if value > high
        winners = [triple]
        high = value
      elsif value == high
        winners.push(triple)
    winners.sort -> (x, y)
      x.c == y.c ? x.a <=> y.a : x.c <=> y.c

# Integer nodes in any order. The determinant is signed. For distinct
# nodes its absolute value is at least, and a multiple of, the divisor.
+ IntegerVandermonde
  ro :determinant
  ro :divisor

  -> new(nodes)
    if nodes.class_name != "Array" || nodes.size == 0
      raise "expected at least one node"
    @degree = nodes.size - 1
    @determinant = 1 ## int
    @divisor = 1 ## int
    fact = 1 ## int
    j = 0
    while j < nodes.size
      raise "expected integer nodes" if !Polygon.integer?(nodes[j])
      i = 0
      while i < j
        delta = nodes[j] - nodes[i]
        raise "repeated Vandermonde node" if delta == 0
        @determinant *= delta
        i += 1
      fact *= j if j > 0
      @divisor *= fact
      j += 1

  -> normalized
    @determinant / @divisor

  # Number of pairs forced to collide modulo m. Balanced residue classes
  # minimize this sum. Equals sum_{j=1}^degree floor(j/m).
  -> collisions(m)
    if !Polygon.integer?(m) || m < 2
      raise "expected an integer modulus at least two"
    size = @degree + 1
    k = size / m
    m * k * (k - 1) / 2 + k * (size % m)

  -> divisor_valuation(p)
    if !Polygon.integer?(p) || p < 2 || !p.prime?
      raise "expected a prime modulus"
    power = p
    exponent = 0
    while power <= @degree
      exponent += collisions(power)
      power *= p
    exponent

# Combinatorics of the Hoffman multiple zeta basis, including the empty word.
+ HoffmanWords
  # Shift polynomials modulo X^3-X-1. A reduced triple acts on the
  # sequence by a linear combination of three consecutive terms.
  -> .compose(x, y)
    values = [0, 0, 0, 0, 0]
    i = 0
    while i < 3
      j = 0
      while j < 3
        product = (x[i] ## int) * (y[j] ## int)
        values[i + j] = (values[i + j] ## int) + (product ## int)
        j += 1
      i += 1
    k = 4
    while k >= 3
      values[k - 3] = (values[k - 3] ## int) + (values[k] ## int)
      values[k - 2] = (values[k - 2] ## int) + (values[k] ## int)
      k -= 1
    [values[0], values[1], values[2]]

  -> .count(weight)
    if !Polygon.integer?(weight) || weight < 0
      raise "expected a nonnegative integer weight"
    poly = [1, 0, 0]
    power = [0, 1, 0]
    n = weight
    while n > 0
      poly = HoffmanWords.compose(poly, power) if n % 2 == 1
      n = n / 2
      power = HoffmanWords.compose(power, power) if n > 0
    # Initial values d_0=1, d_1=0, d_2=1.
    (poly[0] ## int) + (poly[2] ## int)

# Test the exponential's open convergence disk on rational inputs.
# A reduced denominator divisible by p excludes the entire fraction.
+ PadicExponential
  -> .in_disk?(p, value)
    if !Polygon.integer?(p) || p < 2 || !p.prime?
      raise "expected a prime"
    if !Polygon.integer?(value) && value.class_name != "Rational"
      raise "expected a rational argument"
    x = Rational.coerce(value)
    return false if x.denominator % p == 0
    modulus = p == 2 ? 4 : p
    x.numerator % modulus == 0
