# Exact q-series checks for Viazovska §5 and Cohn et al. Appendix A.
# r = exp(-u), u = pi*t, t >= 1 after modular inversion. See
# SPHERE_PACKING.md for hypotheses and normalization. No floating point.
use term
use printer

PACKING_TERMS = 100
PACKING_SCALE = 10000
PACKING_RADIX = 100000000

# Store a prefix together with |a_n| <= c*(n+1)^(k-1) for ALL n.
# A Cauchy product has n+1 summands, hence the exponents k add.
+ PackingSeries
  ro :coeff, :c, :k
  -> new(@coeff, @c, @k)

  -> .zero
    PackingSeries.new(Array.new(PACKING_TERMS, 0), 0, 1)

  # E_weight in r^2. A divisor d of n is at most n and there are
  # at most n divisors, so sigma_(weight-1)(n) <= n^weight.
  -> .eisenstein(weight, factor)
    a = Array.new(PACKING_TERMS, 0)
    a[0] = 1
    d = 1
    while 2*d < PACKING_TERMS
      v = zmul(factor, int_pow(d, weight-1))
      i = 2*d
      while i < PACKING_TERMS
        a[i] = zadd(a[i], v)
        i += 2*d
      d += 1
    PackingSeries.new(a, factor.abs, weight+1)

  -> .theta(alternating)
    a = Array.new(PACKING_TERMS, 0)
    a[0] = 1
    i = 1
    while i*i < PACKING_TERMS
      a[i*i] = alternating && i%2 == 1 ? -2 : 2
      i += 1
    PackingSeries.new(a, 2, 1)

  -> scale(n)
    PackingSeries.new(@coeff.map(-> (a) zmul(a, n)), zmul(@c, n.abs), @k)

  -> +(b)
    a = Array.new(PACKING_TERMS)
    PACKING_TERMS.times -> (i) a[i] = zadd(@coeff[i], b.coeff[i])
    PackingSeries.new(a, zadd(@c, b.c), @k > b.k ? @k : b.k)

  -> -(b)
    self + b.scale(-1)

  -> *(b)
    a = Array.new(PACKING_TERMS, 0)
    PACKING_TERMS.times -> (i)
      if @coeff[i] != 0
        j = 0
        while i+j < PACKING_TERMS
          if b.coeff[j] != 0
            a[i+j] = zadd(a[i+j], zmul(@coeff[i], b.coeff[j]))
          j += 1
    PackingSeries.new(a, zmul(@c, b.c), @k+b.k)

  -> square
    self * self

  -> shift_two
    a = Array.new(PACKING_TERMS, 0)
    (PACKING_TERMS-2).times -> (i) a[i+2] = @coeff[i]
    PackingSeries.new(a, @c, @k)

# Certify A + u B + u² C + pi² D > 0. Strip the exact common
# power of r first, including cancellations between like terms.
+ PackingSign
  ro :name, :order, :intervals
  -> new(@name, @order, a, b = nil, c = nil, d = nil)
    @intervals = []
    zero = PackingSeries.zero
    @parts = [a, b || zero, c || zero, d || zero]
    @parts.each -> (part)
      @order.times -> (i)
        if part.coeff[i] != 0
          raise @name + " has an unexpected low coefficient"
    @scale = PACKING_SCALE * PACKING_SCALE

  # Taylor lower/upper bounds on exp(z/scale) for 0 <= z/scale <= 6.
  # Successive terms after term 32 have ratio <= 6/33 < 1/2.
  -> radius(z)
    if z < 0 || z > 6*PACKING_SCALE
      raise "exponential argument outside the certificate"
    num = 1
    den = 1
    power = 1
    i = 1
    while i <= 32
      power = zmul(power, z)
      den = zmul(den, i*PACKING_SCALE)
      num = zadd(zmul(num, i*PACKING_SCALE), power)
      i += 1
    scaled = zmul(PACKING_RADIX, den)
    [scaled / zadd(num, power), zadd(scaled / num, 1)]

  # After dividing by r^order allow 1/scale^2 for the discarded terms.
  # Since u*r <= 1, even u² costs only two powers of r. Ratio <= 1/2.
  -> tail
    n = PACKING_TERMS
    total = 0
    @parts.each_with_index -> (p, j)
      k = p.k-1
      if zmul(2, int_pow(n+2, k)) > zmul(23, int_pow(n+1, k))
        raise "geometric ratio exceeds 1/2"
      term = zmul(p.c, int_pow(n+1, k))
      total = zadd(total, zmul(j == 3 ? 10 : 1, term))
    if zmul(2*@scale, total) >= int_pow(23, n-@order-2)
      raise @name + " tail too large"

  # Horner lower enclosure, rounding each multiplication down.
  # For u >= 6 and j >= 1, u^i exp(-j*u) decreases for i=0,1,2.
  # Keep only the negative monomials beyond the constant coefficient.
  -> check_interval(lo, hi, left, right, far)
    bound = 0
    coefficients = []
    low = [@scale, lo*PACKING_SCALE, lo*lo, 9869*(@scale/1000)]
    high = [@scale, hi*PACKING_SCALE, hi*hi, 9870*(@scale/1000)]
    n = PACKING_TERMS-1
    while n >= @order
      if bound < 0
        bound = zsub(0, zadd(zmul(zsub(0, bound), right), PACKING_RADIX-1) / PACKING_RADIX)
      else
        bound = zmul(bound, left) / PACKING_RADIX
      term = 0
      j = 0
      while j < 4
        coeff = @parts[j].coeff[n]
        if far && n == @order && (j == 1 || j == 2) && coeff < 0
          raise "unbounded negative leading term"
        if !far || n == @order || coeff < 0
          term = zadd(term, zmul(coeff, coeff < 0 ? high[j] : low[j]))
        j += 1
      bound = zadd(bound, term)
      coefficients.push(term)
      n -= 1
    if bound <= 1
      return false
    @intervals.push([lo, hi, left, right, coefficients.reverse, far])
    true

  -> cover(lo, hi, left, right)
    if check_interval(lo, hi, left, right, false)
      return 1
    mid = (lo+hi)/2
    if mid == lo
      raise @name + " inconclusive on " + lo.to_s + ".." + hi.to_s
    r = radius(mid)
    cover(lo, mid, r[0], right) + cover(mid, hi, left, r[1])

  -> verify
    @intervals = []
    start = 31400
    cut = 6*PACKING_SCALE
    near = radius(start)
    far = radius(cut)
    if near[1]*23 >= PACKING_RADIX
      raise "radius bound failed"
    tail
    if !check_interval(cut, cut, 0, far[1], true)
      raise @name + " inconclusive at infinity"
    cover(start, cut, far[0], near[1]) + 1

  -> fraction(n, d)
    "(" + n.to_s + "/" + d.to_s + ")"

  # Use a different exponential enclosure in Satori. The prelude proves
  # the relative Taylor error using the mean value theorem.
  -> emit_endpoint(z, seen)
    key = "packing.radius_" + z.to_s
    if !seen.has_key?(key)
      seen[key] = true
      bounds = radius(z)
      u = fraction(z, PACKING_SCALE)
      lo = fraction(bounds[0], PACKING_RADIX)
      hi = fraction(bounds[1], PACKING_RADIX)
      << "+ " + key + " : " + lo + " ≤ exp (0-" + u + ") ∧ exp (0-" + u + ") ≤ " + hi
      << "  exact packing.radius " + u + " " + lo + " " + hi +
        " 40 (by decide) (by decide) (by decide) (by decide) (by decide)"
    key

  -> emit_tail(id, seen)
    terms = []
    @parts.each_with_index -> (p, j)
      k = (p.k-1).to_s
      key = "packing.ratio_" + k
      if !seen.has_key?(key)
        seen[key] = true
        << "+ " + key + " : (2 : ℕ)*102^" + k + " ≤ 23*101^" + k + " := by decide"
      terms.push((j == 3 ? "10*" : "") + p.c.to_s + "*101^" + k)
    << "+ packing.tail_" + id.to_s + " : (2 : ℕ)*" + @scale.to_s + "*(" + terms.join(" + ") +
      ") < 23^" + (PACKING_TERMS-@order-2).to_s + " := by decide"

  # Emit exact coefficients and endpoints. Satori recomputes the
  # lower enclosure instead of trusting the rounded bound above.
  -> emit(id, seen)
    if @intervals.empty?()
      raise "verify before emitting"
    emit_tail(id, seen)
    @intervals.each_with_index -> (row, i)
      key = "packing.cell_" + id.to_s + "_" + i.to_s
      lo = fraction(row[2], PACKING_RADIX)
      hi = fraction(row[3], PACKING_RADIX)
      coeff = row[4].map(-> (a) a.to_s).join(",")
      stop = row[5] ? "infinity" : row[1].to_s
      << "-- " + @name + ", order " + @order.to_s + ", 10000*u from " + row[0].to_s + " to " + stop
      << "def " + key + " : list ℝ := \[" + coeff + "]"
      << "+ " + key + "_pos : ∀ x : ℝ, 0 ≤ x → " + lo + " ≤ x → x ≤ " + hi + " → 1 < packing.eval x " + key
      << "  exact packing.certify " + lo + " " + hi + " " + key + " (by decide)"
      if !row[5]
        a = fraction(row[0], PACKING_SCALE)
        b = fraction(row[1], PACKING_SCALE)
        high = emit_endpoint(row[0], seen)
        low = emit_endpoint(row[1], seen)
        << "+ " + key + "_exp : ∀ u, " + a + " ≤ u → u ≤ " + b + " → 1 < packing.eval (exp (0-u)) " + key
        << "  exact packing.at_radius " + a + " " + b + " " + lo + " " + hi + " " + key +
          " " + low + ".1 " + high + ".2 " + key + "_pos"

+ PackingBounds
  -> new
    @e = PackingSeries.eisenstein(2, -24)
    @f = PackingSeries.eisenstein(4, 240)
    @g = PackingSeries.eisenstein(6, -504)
    @a = PackingSeries.theta(true).square.square
    @c = PackingSeries.theta(false).square.square
    @b = @c - @a

  # Multiply by 2 Delta. Use 256 Delta = (abc)^2 to clear
  # the theta denominators, with a=theta01^4, b=theta10^4, c=a+b.
  -> eight
    a = @a
    b = @b
    c = @c
    d = @e*@f - @g
    phi = d.square.scale(2)
    linear = (@f*d).scale(24)
    const = @f.square.scale(72)
    psi_i = (c+a)*(c*a).square + (a-b)*(a*b).square
    psi_s = ((c+b)*(c*b).square + (b-a)*(a*b).square).scale(-1)
    i = psi_i.scale(36)
    s = psi_s.scale(-36)
    [PackingSign.new("8 -A direct", 0, i+const, linear.scale(-1), phi),
     PackingSign.new("8 B direct", 2, i-const, linear, phi.scale(-1)),
     PackingSign.new("8 -A inverted", 3, s, nil, nil, phi),
     PackingSign.new("8 B inverted", 3, s, nil, nil, phi.scale(-1))]

  -> psi(a, b)
    a2 = a.square
    a2.square*a*(b.square.scale(7) + (a*b).scale(7) + a2.scale(2))

  # Numerators over Delta^2. J = constant + u*linear - u²*phi
  # comes from the weight -8 quasimodular transformation (2.2).
  -> twenty_four
    f2 = @f.square
    f3 = f2*@f
    g2 = @g.square
    m = g2.scale(25) - f3.scale(49)
    l = (@g*f2).scale(48)
    phi = @f*(f3.scale(25)-g2.scale(49)) + l*@e + m*@e.square
    linear = (l + (m*@e).scale(2)).scale(6)
    const = m.scale(-36)
    i = psi(@a,@b).scale(432)
    s = psi(@b,@a).scale(432)
    # Clear r^-2 in (4.5) by multiplying by r² and clear
    # Delta² = (E4³-E6²)² / 1728² without any integer division.
    delta = (f3-g2).square
    scale = 1728*1728
    [PackingSign.new("24 A.1 direct", 6, phi.scale(-1)),
     PackingSign.new("24 A.1 inverted", 0, const, linear, phi.scale(-1)),
     PackingSign.new("24 A.2 direct", 5, s, nil, nil, phi),
     PackingSign.new("24 A.2 inverted", 2, i-const, linear.scale(-1), phi),
     PackingSign.new("24 A.3", 6, (i-const).shift_two.scale(scale) + delta.scale(2419200),
       linear.shift_two.scale(-scale) - delta.scale(725760), phi.shift_two.scale(scale))]
