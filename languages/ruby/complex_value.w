# Preserve exact components in complex arithmetic. Only reduce integral
# quotients to Integer when the divisor and dividend are both integers.
-> rb_exact_quotient(a, b)
  if a.is_a?(Integer) && b.is_a?(Integer)
    ratio = RbRational.new(a, b)
    return ratio.den == 1 ? ratio.num : ratio
  rb_num_div(a, b)

-> rb_complex_div(a, b)
  x = a.is_a?(RbComplex) ? a : RbComplex.new(a)
  if !b.is_a?(RbComplex)
    return RbComplex.new(rb_exact_quotient(x.real, b), rb_exact_quotient(x.imag, b))
  if b.real.is_a?(Float) || b.imag.is_a?(Float)
    # Scale by the larger component instead of squaring both.
    c = rb_to_f(b.real)
    d = rb_to_f(b.imag)
    u = rb_to_f(x.real)
    v = rb_to_f(x.imag)
    if c.abs >= d.abs
      ratio = d / c
      denom = c + d * ratio
      return RbComplex.new((u + v * ratio) / denom, (v - u * ratio) / denom)
    ratio = c / d
    denom = d + c * ratio
    return RbComplex.new((u * ratio + v) / denom, (v * ratio - u) / denom)
  scale = rb_num_add(rb_num_mul(b.real, b.real), rb_num_mul(b.imag, b.imag))
  re = rb_num_add(rb_num_mul(x.real, b.real), rb_num_mul(x.imag, b.imag))
  im = rb_num_sub(rb_num_mul(x.imag, b.real), rb_num_mul(x.real, b.imag))
  RbComplex.new(rb_exact_quotient(re, scale), rb_exact_quotient(im, scale))

-> rb_complex_polar(radius, phase)
  angle = rb_to_f(phase)
  return RbComplex.new(radius, ~0.0) if angle == ~0.0
  length = rb_to_f(radius)
  RbComplex.new(length * Math.cos(angle), length * Math.sin(angle))

-> rb_complex_power(base, power)
  z = base.is_a?(RbComplex) ? base : RbComplex.new(base)
  if power.is_a?(RbRational) && power.den == 1
    power = power.num
  if power.is_a?(Integer)
    n = power.abs
    out = RbComplex.new(1)
    while n > 0
      out = rb_num_mul(out, z) if (n & 1) == 1
      n = n >> 1
      z = rb_num_mul(z, z) if n > 0
    return power < 0 ? rb_complex_div(1, out) : out
  norm = Math.hypot(rb_to_f(z.real), rb_to_f(z.imag))
  theta = Math.atan2(rb_to_f(z.imag), rb_to_f(z.real))
  if power.is_a?(RbComplex)
    r = rb_to_f(power.real)
    i = rb_to_f(power.imag)
    return rb_complex_polar(Math.exp(r * Math.log(norm) - i * theta), theta * r + i * Math.log(norm))
  exponent = rb_to_f(power)
  return RbComplex.new(~1.0, ~0.0) if exponent == ~0.0
  rb_complex_polar(Math.pow(norm, exponent), theta * exponent)

-> rb_complex_text(re, im, negative, inspect)
  suffix = im.size > 0 && rb_digit_value(im.byte_at(im.size - 1)) < 10 ? "i" : "*i"
  text = re + (negative ? "-" : "+") + im + suffix
  inspect ? "(" + text + ")" : text

RB_COMPLEX_UNDEFINED = "i > < >= <= positive? negative? % div divmod modulo remainder floor ceil round truncate".split(" ")

+ RbComplexMethods
  -> new(@vm)
    @vm.c_complex.constants["I"] = RbComplex.new(0, 1)

  -> send(obj, name, env, args = [])
    @vm.call_method(obj, name, args, RB_EMPTY_KW, nil, env)

  -> numeric?(v)
    rb_step_number?(v) || v.is_a?(RbComplex) || (v.is_a?(RbObject) && v.klass.subclass_of?(@vm.c_numeric))

  -> real?(v, env)
    return true if rb_step_number?(v)
    return false if v.is_a?(RbComplex) || !numeric?(v)
    rb_truthy?(send(v, "real?", env))

  -> convert(a, b, single, env)
    if a == nil || b == nil
      @vm.raise_exc("TypeError", "can't convert nil into Complex")
    if single
      return a if a.is_a?(RbComplex)
      if numeric?(a)
        return real?(a, env) ? RbComplex.new(a) : a
      if @vm.lookup_method_on(a, "to_c") != nil
        c = send(a, "to_c", env)
        return c if c.is_a?(RbComplex)
      @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(a).name + " into Complex")
    @vm.raise_exc("TypeError", "not a real") if !numeric?(a) || !numeric?(b)
    return RbComplex.new(a, b) if real?(a, env) && real?(b, env)
    @vm.eval_binop("+", a, @vm.eval_binop("*", b, @vm.c_complex.constants["I"], env), env)

  -> part(value, env)
    return value.real if value.is_a?(RbComplex) && rb_eq?(value.imag, 0)
    @vm.raise_exc("TypeError", "not a real") if !real?(value, env)
    value

  -> construct(name, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    x = part(args[0], env)
    y = args.size > 1 ? part(args[1], env) : 0
    name == "polar" ? rb_complex_polar(x, y) : RbComplex.new(x, y)

  -> format(z, inspect, env)
    negative = z.negative_imag?()
    negative = rb_truthy?(send(z.imag, "<", env, [0])) if z.imag.is_a?(RbObject)
    im = negative ? send(z.imag, "-@", env) : z.imag
    method = inspect ? "inspect" : "to_s"
    a = send(z.real, method, env).data
    b = send(im, method, env).data
    RbString.new(rb_complex_text(a, b, negative, inspect), RB_ENC_ASCII)

  -> calculate(z, name, v, env)
    if name == "coerce"
      return [v, z] if v.is_a?(RbComplex)
      return [RbComplex.new(v), z] if real?(v, env)
      @vm.raise_exc("TypeError", @vm.class_of(v).name + " can't be coerced into Complex")
    if name == "<=>"
      return nil if !rb_eq?(z.imag, 0)
      if v.is_a?(RbComplex)
        return nil if !rb_eq?(v.imag, 0)
        v = v.real
      return @vm.eval_binop("<=>", z.real, v, env)
    if name == "eql?"
      return rb_eql?(z, v)
    if name == "fdiv"
      if v.is_a?(RbComplex)
        return rb_complex_div(RbComplex.new(rb_to_f(z.real), rb_to_f(z.imag)), RbComplex.new(rb_to_f(v.real), rb_to_f(v.imag)))
      @vm.raise_exc("TypeError", "not a real") if !real?(v, env)
      return RbComplex.new(send(z.real, "fdiv", env, [v]), send(z.imag, "fdiv", env, [v]))
    if v.is_a?(RbComplex) || rb_step_number?(v)
      return @vm.eval_binop(name == "quo" ? "/" : name, z, v, env, true)
    if real?(v, env)
      if name == "+" || name == "-"
        return RbComplex.new(send(z.real, name, env, [v]), z.imag)
      operation = name == "/" ? "quo" : name
      return RbComplex.new(send(z.real, operation, env, [v]), send(z.imag, operation, env, [v]))
    @vm.raise_exc("TypeError", "can't be coerced into Complex") if @vm.lookup_method_on(v, "coerce") == nil
    pair = send(v, "coerce", env, [z])
    @vm.raise_exc("TypeError", 'coerce must return [x, y]') if !pair.is_a?(Array) || pair.size != 2
    send(pair[0], name == "/" ? "quo" : name, env, [pair[1]])

  -> dispatch(z, name, args, env)
    a = z.real
    b = z.imag
    if RB_COMPLEX_UNDEFINED.include?(name)
      @vm.raise_exc("NoMethodError", "undefined method '" + name + "' for Complex")
    case name
    when "+", "-", "*", "/", "quo", "fdiv", "coerce", "<=>", "eql?"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, calculate(z, name, args[0], env)]
    when "to_i", "to_f", "to_r", "rationalize"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > (name == "rationalize" ? 1 : 0)
      if (b.is_a?(Float) && name != "to_r") || !rb_truthy?(@vm.eval_binop("==", b, 0, env))
        @vm.raise_exc("RangeError", "can't convert " + z.to_s + " into real")
      return [true, send(a, name, env, args)]
    if RB_NUMERIC_ZERO.include?(name) && args.size != 0
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    case name
    when "real" then return [true, a]
    when "real?" then return [true, false]
    when "imag", "imaginary" then return [true, b]
    when "to_c" then return [true, z]
    when "inspect", "to_s" then return [true, format(z, name == "inspect", env)]
    when "conj", "conjugate" then return [true, RbComplex.new(a, send(b, "-@", env))]
    when "-@" then return [true, RbComplex.new(send(a, "-@", env), send(b, "-@", env))]
    when "zero?" then return [true, rb_eq?(a, 0) && rb_eq?(b, 0)]
    when "abs", "magnitude"
      return [true, send(a, "abs", env)] if rb_eq?(b, 0)
      return [true, send(b, "abs", env)] if rb_eq?(a, 0)
      return [true, Math.hypot(rb_to_f(a), rb_to_f(b))]
    when "abs2" then return [true, rb_num_add(rb_num_mul(a, a), rb_num_mul(b, b))]
    when "rect", "rectangular" then return [true, [a, b]]
    when "angle", "arg", "phase" then return [true, Math.atan2(rb_to_f(b), rb_to_f(a))]
    when "polar" then return [true, [send(z, "abs", env), send(z, "arg", env)]]
    when "numerator", "denominator"
      x = send(a, "denominator", env)
      y = send(b, "denominator", env)
      common = (x / rb_gcd(x, y)) * y
      return [true, common] if name == "denominator"
      return [true, RbComplex.new(send(a, "numerator", env) * (common / x), send(b, "numerator", env) * (common / y))]
    when "finite?" then return [true, rb_truthy?(send(a, "finite?", env)) && rb_truthy?(send(b, "finite?", env))]
    when "infinite?"
      infinite = rb_truthy?(send(a, "infinite?", env)) || rb_truthy?(send(b, "infinite?", env))
      return [true, infinite ? 1 : nil]
    return [false, nil]
