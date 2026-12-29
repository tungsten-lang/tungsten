# A sparse list of entries of 2^b (Y-Z) specifies a dyadic approximation Z
# to a product Y of shared labels. Every omitted difference is zero.
use arithmetic_geometry
use core/calculus/certified_transcendentals

+ DyadicApproximation
  ro :entries, :energy, :squared_error, :target_bits, :charge_upper, :lower_bits

  -> new(indices, @b, q, changes)
    if !Polygon.integer?(@b) || @b < 0 || !Polygon.integer?(q) || q < 1
      raise "expected nonnegative denominator depth and positive divisibility depth"
    if indices.class_name != "Array" || indices.size == 0
      raise "expected a nonempty product of shared indices"
    @indices = []
    @entries = 1 ## int
    @energy = 1 ## int
    @log_two = CertifiedTranscendentals.log(2, Rational.new(1, 2 ** 38)).interval
    @target_bits = CertifiedRealInterval.new(0,0)
    all = []
    format_bits = Rational.new(0)
    indices.each -> (index)
      raise "expected a shared index" if index.class_name != "SharedIndex"
      @indices.push(index)
      points = index.support()
      points.each -> (point)
        all.push(point)
      @entries *= index.dimension ** points.size
      @energy *= index.dimension
      bits = log_bits(index.dimension)
      format_bits += bits.hi * points.size
      @target_bits += width(points) * bits

    # G must be divisible by 2^q. In scaled coordinates the lattice
    # spacing is M = 2^(b+q). The closest representative minimizes ||L||.
    modulus = 2 ** ((@b ## int) + q)
    residual = 0 ## int
    seen = {}
    raise "expected sparse differences" if changes.class_name != "Array"
    changes.each -> (row)
      if row.class_name != "Array" || row.size != 2 || !Polygon.integer?(row[0]) || !Polygon.integer?(row[1])
        raise "expected a flat index and an integer difference"
      i = row[0]
      raise "difference outside the tensor" if i < 0 || i >= @entries
      raise "duplicate entry" if seen[i]
      seen[i] = true
      r = DyadicApproximation.centered(row[1], modulus)
      residual += (r ## int) * r
    @squared_error = Rational.new(residual, (@energy ## int) * (4 ** @b))
    epsilon = root(@squared_error).hi
    @charge_upper = log_bits(Rational.new(1) + epsilon * 3).hi + Rational.new(@b, (@b ## int) + q)
    @lower_bits = nil
    # The two-error theorem needs a strictly positive remaining fraction.
    if @charge_upper < 1
      hull = Polygon.convex_hull(all)
      penalty = @charge_upper * diameter(hull) * format_bits + width(hull).hi * log_bits(3).hi
      @lower_bits = @target_bits.lo - penalty / (Rational.new(1) - @charge_upper)

  -> .centered(delta, modulus)
    if !Polygon.integer?(delta) || !Polygon.integer?(modulus) || modulus <= 0
      raise "expected an integer and a positive modulus"
    r = delta % modulus
    r += modulus if r < 0
    (r ## int) * 2 > modulus ? r - modulus : r

  -> rank_floor(left)
    return 0 if @squared_error >= 1
    r = SharedIndex.cut_rank(@indices, left)
    SharedIndex.rank_floor(r, @b, @squared_error.numerator, @squared_error.denominator)

  # Rounded out on the 2^-32 grid. Keep exact square roots when possible.
  -> root(value)
    x = Rational.coerce(value)
    unit = 2 ** 32
    scaled = x.numerator * (unit ** 2)
    n = (scaled / x.denominator).isqrt
    lo = Rational.new(n, unit)
    hi = (n ## int) * n * x.denominator == scaled ? lo : Rational.new((n ## int) + 1, unit)
    CertifiedRealInterval.new(lo, hi)

  -> log_bits(value)
    if Polygon.integer?(value) && value > 0 && value == 2 ** (value.bit_length - 1)
      n = value.bit_length - 1
      return CertifiedRealInterval.new(n,n)
    CertifiedTranscendentals.log(value, Rational.new(1, 2 ** 38)).interval / @log_two

  -> squared_distance(a, b)
    dx = (a[0] ## int) - b[0]
    dy = (a[1] ## int) - b[1]
    dx * dx + dy * dy

  -> width(points)
    hull = Polygon.convex_hull(points)
    perimeter = CertifiedRealInterval.new(0,0)
    i = 0
    while i < hull.size
      perimeter += root(squared_distance(hull[i], hull[(i+1) % hull.size]))
      i += 1
    perimeter / 2

  -> diameter(hull)
    best = 0 ## int
    hull.each -> (a)
      hull.each -> (b)
        sq = squared_distance(a,b)
        best = sq if sq > best
    root(best).hi
