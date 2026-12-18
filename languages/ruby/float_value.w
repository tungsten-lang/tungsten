# A comparison through double would round large integers (even to infinity).
-> rb_float_integer_cmp(f, n)
  return nil if f != f
  if f.abs == raw_bits_to_f64(RB_FLOAT_INF_RANK)
    return f < ~0.0 ? -1 : 1
  if n >= -9007199254740992 && n <= 9007199254740992
    v = n.to_f
    return f < v ? -1 : (f > v ? 1 : 0)
  pair = rb_float_ratio(f)
  rb_cmp(pair[0], n * pair[1])

-> rb_float_text(f)
  return "NaN" if f != f
  if f.abs == raw_bits_to_f64(RB_FLOAT_INF_RANK)
    return f < ~0.0 ? "-Infinity" : "Infinity"
  s = f.to_s
  point = s.index(".")
  exponent = s.index("e")
  if exponent != nil
    return s if point != nil
    return s.slice(0, exponent) + ".0" + s.slice(exponent, s.size - exponent)
  sign = f < ~0.0 ? "-" : ""
  whole = point == nil ? s.size : point
  if whole - sign.size > 15 && (point == nil || s.slice(point, s.size - point) == ".0")
    start = sign.size + 1
    stop = whole
    while stop > start && s.byte_at(stop - 1) == 48
      stop -= 1
    rest = stop > start ? s.slice(start, stop - start) : "0"
    return s.slice(0, start) + "." + rest + "e+" + (whole - start).to_s
  point == nil ? s + ".0" : s

# Ruby rounds the quotient to the nearest integer *before* correcting the
# remainder's sign. Computing floor(x / y) alone loses a unit near multiples.
-> rb_float_mod(x, y, quotient)
  if y == ~0.0
    raise RbSignal.new(:raise, nil, 0, RbException.new("ZeroDivisionError", "divided by 0"))
  inf = raw_bits_to_f64(RB_FLOAT_INF_RANK)
  rem = x.abs % y.abs
  rem = ~0.0 if rem == ~0.0
  rem = x.abs if y.abs == inf && x.abs < inf
  rem = rb_negate(rem) if (raw_f64_to_bits(x) >> 63) != 0
  opposite = (rem < ~0.0 && y > ~0.0) || (rem > ~0.0 && y < ~0.0)
  return x if x == ~0.0 && y == y && !quotient
  mod = opposite ? rem + y : rem
  return mod if !quotient
  div = (x - rem) / y
  q = div.abs < ~4503599627370496.0 ? div.round : rb_truncate_float(div)
  return [opposite ? q - 1 : q, mod]

+ RbRounding
  -> new(@vm)

  -> mode(kw, name)
    kw.each ->(key, val)
      @vm.raise_exc("ArgumentError", "unknown keyword: " + key) if key != "half" || name != "round"
    option = kw["half"]
    return "up" if option == nil
    text = rb_to_s(option).downcase
    if text != "up" && text != "down" && text != "even"
      @vm.raise_exc("ArgumentError", "invalid rounding mode: " + rb_to_s(option))
    text

  -> increase?(name, negative, half, units, cmp)
    return !negative if name == "ceil"
    return negative if name == "floor"
    return false if name == "truncate"
    return cmp > 0 if cmp != 0
    half == "up" || (half == "even" && (units & 1) == 1)

  -> apply(x, name, args, kw, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    half = mode(kw, name)
    if x.is_a?(RbRational) && args.size == 1 && !args[0].is_a?(Integer)
      @vm.raise_exc("TypeError", "not an integer")
    digits = args.size == 0 ? 0 : @vm.rb_to_int(args[0], env)
    if digits < -2147483648 || digits > 2147483647
      @vm.raise_exc("RangeError", "precision out of range")
    if x.is_a?(Integer)
      return x if digits >= 0 || x == 0
      return integer(x, 1, digits, name, half)
    if x.is_a?(RbRational)
      return integer(x.num, x.den, digits, name, half) if digits <= 0
      # Stop once the fractional expansion terminates.
      d = x.den
      i = 0
      while i < digits && d > 1
        common = rb_gcd(d, 10)
        break if common == 1
        d = d / common
        i += 1
      return x if d == 1
      factor = rb_integer_power(10, digits)
      return RbRational.new(integer(x.num * factor, x.den, 0, name, half), factor)
    if digits <= 0
      ratio = rb_float_ratio(x)
      return integer(ratio[0], ratio[1], digits, name, half)
    return x if digits > 324 || x == ~0.0 || x != x || x.abs >= ~4503599627370496.0
    negative = x < ~0.0
    # For subnormal inputs, avoid materializing an infinite scale.
    extra = digits > 308 ? Math.pow(~10.0, (digits - 308).to_f) : ~1.0
    scale = Math.pow(~10.0, (digits > 308 ? 308 : digits).to_f)
    scaled = x.abs * scale * extra
    return x if scaled >= ~4503599627370496.0
    units = scaled.floor
    # Compare in the original scale, since multiplication can collapse two
    # distinct inputs onto the same halfway value.
    mid = (units.to_f + ~0.5) / extra / scale
    if scaled != units.to_f && increase?(name, negative, half, units, rb_cmp(x.abs, mid))
      units += 1
    result = units.to_f / extra / scale
    negative ? rb_negate(result) : result

  -> integer(n, d, digits, name, half)
    negative = n < 0
    mag = negative ? -n : n
    if -digits > mag.bit_length && !((name == "floor" && negative) || (name == "ceil" && !negative && mag != 0))
      return 0
    factor = rb_integer_power(10, -digits)
    divisor = d * factor
    units = mag / divisor
    rem = mag % divisor
    if rem != 0 && increase?(name, negative, half, units, rb_cmp(rem * 2, divisor))
      units += 1
    return (negative ? -units : units) * factor

# Continued fractions. Invert the fractional parts of the interval until
# the endpoints contain an integer, then reconstruct its convergent.
-> rb_simplest_fraction(a, b, c, d)
  p = 1; q = 0; prev_p = 0; prev_q = 1
  while true
    k = -rb_int_div(-a, b)
    if k * d <= c
      return RbRational.new(k * p + prev_p, k * q + prev_q)
    k -= 1
    np = k * p + prev_p
    nq = k * q + prev_q
    prev_p = p; p = np; prev_q = q; q = nq
    ra = a - k * b
    rc = c - k * d
    a = d; c = b; b = rc; d = ra

-> rb_float_rationalize(x, args)
  ratio = rb_float_ratio(x.abs)
  if args.size == 0
    return RbRational.new(x) if ratio[1] == 1 || x == ~0.0
    delta = RbRational.new(1, 2 * ratio[1])
  else
    delta = RbRational.new(args[0])
  rb_rationalize_interval(ratio, delta, x < ~0.0)

-> rb_rationalize_interval(ratio, delta, negative)
  # Use the least common denominator. Binary boundaries often share
  # all but one bit, so multiplying their denominators wastes precision.
  common = rb_gcd(ratio[1], delta.den)
  n = ratio[0] * (delta.den / common)
  d = ratio[1] * (delta.den / common)
  width = (ratio[1] / common) * (delta.num < 0 ? -delta.num : delta.num)
  value = rb_simplest_fraction(n - width, d, n + width, d)
  negative ? RbRational.new(-value.num, value.den) : value
