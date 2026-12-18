# Module functions share their implementation with the private instance
# methods made available by including Math.
RB_MATH_FUNCTIONS = "acos acosh asin asinh atan atan2 atanh cbrt cos cosh erf erfc exp frexp gamma hypot ldexp lgamma log log10 log2 sin sinh sqrt tan tanh".split(" ")

+ RbMath
  -> new(@vm, @mod)
    @infinity = raw_bits_to_f64(RB_FLOAT_INF_RANK)
    RB_MATH_FUNCTIONS.each ->(name) register(name)

  -> register(name)
    fn = ->(receiver, args, kw, blk)
      dispatch(name, args, @vm.top_env)
    @mod.methods[name] = RbMethod.new(name, [], nil, nil, @mod, fn)

  -> number(v, env)
    return rb_to_f(v) if rb_step_number?(v)
    if v.is_a?(RbComplex)
      @vm.raise_exc("RangeError", "can't convert " + v.to_s + " into Float") if v.imag != 0
      return number(v.real, env)
    if v.is_a?(RbObject) && @vm.lookup_method_on(v, "to_f") != nil
      x = @vm.call_method(v, "to_f", [], RB_EMPTY_KW, nil, env)
      return x if x.is_a?(Float)
    @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(v).name + " into Float")

  -> domain(name)
    @vm.raise_exc("Math::DomainError", "Numerical argument is out of domain - " + name)

  -> frexp(x)
    return [x, 0] if x == ~0.0 || x != x || x.abs == @infinity
    exponent = (raw_f64_to_bits(x) >> 52) & 2047
    if exponent == 0
      # Normalize subnormal values before reading their exponent.
      parts = frexp(x * ~18014398509481984.0)
      return [parts[0], parts[1] - 54]
    power = exponent - 1022
    [Math.ldexp(x, 0 - power), power]

  -> gamma(x, log)
    if x == ~0.0
      sign = (raw_f64_to_bits(x) >> 63) == 0 ? 1 : -1
      return log ? [@infinity, sign] : @infinity * sign
    return log ? [x, 1] : x if x != x || x == @infinity
    domain(log ? "lgamma" : "gamma") if x == -@infinity
    if x < ~0.0 && x == x.floor.to_f
      return [@infinity, 1] if log
      domain("gamma")
    if log
      if x > ~0.0
        return [Special.log_gamma(x), 1]
      pi = @mod.constants["PI"]
      sine = Math.sin(pi * x)
      value = Math.log(pi / sine.abs) - Special.log_gamma(~1.0 - x)
      return [value, sine < ~0.0 ? -1 : 1]
    if x >= ~1.0 && x <= ~23.0 && x == x.floor.to_f
      factorial = ~1.0
      i = 2
      while i < x
        factorial *= i
        i += 1
      return factorial
    Special.gamma(x)

  # Extract the leading significand before converting a large Integer.
  # Its exponent may be outside binary64 even though its logarithm fits.
  -> logarithm(name, value, env)
    shift = 0
    if value.is_a?(Integer) && value > 0 && value.bit_length > 1023
      shift = value.bit_length - 54
      value = value >> shift
    x = number(value, env)
    domain(name) if x < ~0.0
    return -@infinity if x == ~0.0
    return Math.log2(x) + shift if name == "log2"
    return Math.log10(x) + shift * Math.log10(~2.0) if name == "log10"
    Math.log(x) + shift * Math.log(~2.0)

  -> dispatch(name, args, env)
    binary = name == "atan2" || name == "hypot" || name == "ldexp"
    min = binary ? 2 : 1
    if args.size < min || args.size > (name == "log" ? 2 : min)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    if name == "log" || name == "log2" || name == "log10"
      result = logarithm(name, args[0], env)
      return args.size == 1 ? result : result / logarithm(name, args[1], env)
    x = number(args[0], env)
    if name == "ldexp"
      exponent = @vm.rb_to_long(args[1], env)
      @vm.raise_exc("RangeError", "integer out of range") if exponent < -2147483648 || exponent > 2147483647
      return Math.ldexp(x, exponent)
    if args.size == 2
      y = number(args[1], env)
      return Math.atan2(x, y) if name == "atan2"
      return Math.hypot(x, y)
    if name == "acos" || name == "asin" || name == "atanh"
      domain(name) if x.abs > ~1.0
    elsif name == "acosh"
      domain(name) if x < ~1.0
    elsif name == "sqrt"
      domain(name) if x < ~0.0
    case name
    when "sqrt" then Math.sqrt(x)
    when "cbrt" then Math.cbrt(x)
    when "acos" then Math.acos(x)
    when "acosh" then Math.acosh(x)
    when "asin" then Math.asin(x)
    when "asinh" then Math.asinh(x)
    when "atan" then Math.atan(x)
    when "atanh" then Math.atanh(x)
    when "sin" then Math.sin(x)
    when "sinh" then Math.sinh(x)
    when "cos" then Math.cos(x)
    when "cosh" then Math.cosh(x)
    when "tan" then Math.tan(x)
    when "tanh" then Math.tanh(x)
    when "exp" then Math.exp(x)
    when "frexp" then frexp(x)
    when "gamma", "lgamma" then gamma(x, name == "lgamma")
    when "erf"
      return x < ~0.0 ? ~-1.0 : ~1.0 if x.abs == @infinity
      Special.erf(x)
    when "erfc"
      return x < ~0.0 ? ~2.0 : ~0.0 if x.abs == @infinity
      Special.erfc(x)
