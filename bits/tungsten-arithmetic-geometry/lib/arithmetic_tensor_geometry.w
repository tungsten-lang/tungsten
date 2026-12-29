# Simultaneous adelic comparison over Z. A weighted shared label is
# diagonal on its support. A two-site array first needs Smith reduction.
use arithmetic_geometry

+ AdelicSpectrum
  ro :rank, :energy, :width

  # The general constructor accepts a positive list d with an energy
  # witness. It makes no claim that d comes from a particular matrix.
  -> new(labels, @energy, sites)
    if labels.class_name != "Array" || labels.size == 0
      raise "the zero tensor has no finite logarithmic comparison"
    if !Polygon.integer?(@energy) || @energy <= 0
      raise "expected positive integral squared Frobenius norm"
    @labels = []
    volume = 1 ## int
    labels.each -> (d)
      raise "expected positive integral labels" if !Polygon.integer?(d) || d < 1
      @labels.push(d)
      volume *= d
    @rank = @labels.size
    if volume * volume * (@rank ** @rank) > @energy ** @rank
      raise "volume exceeds the energy budget"
    @width = SharedIndex.new(2, sites).cost_bits
    raise "positive width requires two distinct sites" if @width == ~0.0

  # Remove zero blocks. Independent sign changes leave all norms unchanged.
  -> .diagonal(weights, sites)
    raise "expected an array of integer weights" if weights.class_name != "Array"
    ds = []
    energy = 0 ## int
    weights.each -> (w)
      raise "expected integer weights" if !Polygon.integer?(w)
      ds.push(w.abs) if w != 0
      energy += (w ## int) * w
    AdelicSpectrum.new(ds, energy, sites)

  -> .matrix(rows)
    smith = SmithNormalForm.decompose(rows)
    raise "Smith replay failed" if !smith.certificate.verified?
    energy = 0 ## int
    rows.each -> (row)
      row.each -> (a)
        energy += (a ## int) * a
    AdelicSpectrum.new(smith.invariant_factors, energy, [[0,0],[1,0]])

  -> label(i)
    raise "label index out of range" if !Polygon.integer?(i) || i < 0 || i >= @rank
    @labels[i]

  -> .check_prime(p)
    # The runtime's general primality policy above 64 bits can be probabilistic.
    if !Polygon.integer?(p) || p < 2 || p >= 2 ** 64 || !p.prime?
      raise "expected a prime below 2^64"

  -> .check_scale(s)
    raise "expected a positive integer scale divided by width" if !Polygon.integer?(s) || s < 1

  # A complete list for small inputs. Never factor the product of the d's.
  -> primes()
    support = []
    @labels.each -> (d)
      rest = d
      d.factor.primes.each -> (p)
        AdelicSpectrum.check_prime(p)
        support.push(p) if !support.include?(p)
        while rest % p == 0
          rest = rest / p
      raise "incomplete prime support" if rest != 1
    support.sort

  -> rank_mod(p)
    AdelicSpectrum.check_prime(p)
    units = 0
    @labels.each -> (d)
      units += 1 if d % p != 0
    units

  # s = lambda / width. Sum p^(-s v_p(d)), including every unit.
  -> mass(p, s)
    AdelicSpectrum.check_prime(p)
    AdelicSpectrum.check_scale(s)
    total = Rational.new(0)
    @labels.each -> (d)
      unit = d
      while unit % p == 0
        unit = unit / p
      total += Rational.new(1, (d / unit) ** s)
    total

  # Exponentiate the total loss divided by width. A supplied prime
  # list can omit primes, so large labels need not be factored.
  -> partial_ratio(ps, s)
    AdelicSpectrum.check_scale(s)
    raise "expected a list of primes" if ps.class_name != "Array"
    seen = []
    result = Rational.new(1)
    ps.each -> (p)
      raise "repeated prime" if seen.include?(p)
      seen.push(p)
      result *= Rational.new(@rank) / mass(p, s)
    result

  -> ratio(s)
    AdelicSpectrum.check_scale(s)
    partial_ratio(primes(), s)

  # Compare ratio(s)^2 to this rational without evaluating any logs.
  -> bound_squared(s)
    AdelicSpectrum.check_scale(s)
    Rational.new(@energy ** s, @rank ** s)

  -> cost_bits()
    @width * Math.log2(@rank.to_f)

  -> loss_bits(s)
    # Avoid inf / inf at large scales. Convert only the leading bits
    # and restore the difference of the binary exponents after the log.
    r = ratio(s)
    n = r.numerator
    d = r.denominator
    a = n.bit_length > 53 ? n.bit_length - 53 : 0
    b = d.bit_length > 53 ? d.bit_length - 53 : 0
    mantissa = (n >> a).to_f / (d >> b).to_f
    @width * ((a - b).to_f + Math.log2(mantissa))

# Dense row-major integral array. Axes at the same point move together.
# Each cut is a new two-site placement at unit separation.
+ ArithmeticTensor
  -> new(shape, sites, entries)
    if shape.class_name != "Array" || sites.class_name != "Array" || shape.size != sites.size
      raise "expected one site per axis"
    @shape = []
    size = 1 ## int
    shape.each -> (n)
      raise "expected positive integer dimensions" if !Polygon.integer?(n) || n < 1
      size *= n
      @shape.push(n)
    if entries.class_name != "Array" || size != entries.size
      raise "tensor shape and flat storage disagree"
    @sites = ArithmeticTensor.points(sites)
    @entries = []
    entries.each -> (a)
      raise "expected integer entries" if !Polygon.integer?(a)
      @entries.push(a)

  -> .points(sites)
    raise "expected an array of sites" if sites.class_name != "Array"
    points = []
    sites.each -> (p)
      if p.class_name != "Array" || p.size != 2 || !Polygon.integer?(p[0]) || !Polygon.integer?(p[1])
        raise "expected integer plane coordinates"
      points.push([p[0], p[1]])
    points

  -> flatten(left)
    rows = 1
    cols = 1
    selected = Array.new(@shape.size, false)
    ArithmeticTensor.points(left).each -> (p)
      found = false
      i = 0
      while i < @sites.size
        if p[0] == @sites[i][0] && p[1] == @sites[i][1]
          selected[i] = true
          found = true
        i += 1
      raise "unknown cut site" if !found
    # Record each axis's stride in its own side of the cut.
    strides = Array.new(@shape.size, 0)
    i = @shape.size
    while i > 0
      i -= 1
      if selected[i]
        strides[i] = rows
        rows *= @shape[i]
      else
        strides[i] = cols
        cols *= @shape[i]
    matrix = []
    i = 0
    while i < rows
      matrix.push(Array.new(cols, 0))
      i += 1
    index = 0
    while index < @entries.size
      offset = index
      r = 0
      c = 0
      i = @shape.size
      while i > 0
        i -= 1
        step = (offset % @shape[i]) * strides[i]
        if selected[i]
          r += step
        else
          c += step
        offset = offset / @shape[i]
      matrix[r][c] = @entries[index]
      index += 1
    matrix

  -> cut(left)
    AdelicSpectrum.matrix(flatten(left))
