# Round an exact ratio once, even if its operands individually exceed
# Float::MAX. Subnormal values have a fixed least significant bit.
-> rb_ratio_to_float(a, b)
  if b == 0 || a == 0 || (a.bit_length < 53 && b.bit_length < 53)
    return a.to_f / b.to_f
  negative = (a < 0) != (b < 0)
  n = a < 0 ? -a : a
  d = b < 0 ? -b : b
  exponent = n.bit_length - d.bit_length
  if exponent > 1024
    inf = raw_bits_to_f64(RB_FLOAT_INF_RANK)
    return negative ? -inf : inf
  if exponent < -1075
    return negative ? rb_negate(~0.0) : ~0.0
  if (exponent >= 0 ? n < (d << exponent) : (n << -exponent) < d)
    exponent -= 1
  power = exponent < -1022 ? -1074 : exponent - 52
  if power >= 0
    d <<= power
  else
    n <<= -power
  mantissa = n / d
  twice = 2 * (n % d)
  if twice > d || (twice == d && (mantissa & 1) == 1)
    mantissa += 1
  result = Math.ldexp(mantissa.to_f, power)
  negative ? rb_negate(result) : result

-> rb_integer_sqrt(n)
  if n < 0
    raise RbSignal.new(:raise, nil, 0, RbException.new("Math::DomainError", "Numerical argument is out of domain - isqrt"))
  return n if n < 2
  estimate = 1 << ((n.bit_length + 1) / 2)
  while true
    smaller = (estimate + n / estimate) >> 1
    return estimate if smaller >= estimate
    estimate = smaller

# Division by a Rational must keep both operands exact through the floor.
-> rb_div_parts(x, y)
  if x.is_a?(Float) || y.is_a?(Float)
    return rb_float_mod(rb_to_f(x), rb_to_f(y), true)
  if x.is_a?(Integer) && y.is_a?(Integer)
    return [rb_int_div(x, y), rb_int_mod(x, y)]
  ratio = rb_num_div(x, y)
  q = rb_int_div(ratio.num, ratio.den)
  return [q, rb_num_sub(x, rb_num_mul(q, y))]
