# Kernel conversions require a complete number. String conversions stop at
# the first unparseable byte. Keep the digit and separator rules in one place.
-> rb_number_space?(b)
  b == 32 || (b >= 9 && b <= 13)

-> rb_digit_value(b)
  return b - 48 if b >= 48 && b <= 57
  return b - 55 if b >= 65 && b <= 90
  return b - 87 if b >= 97 && b <= 122
  36

-> rb_digits_end(s, start, base)
  i = start
  while i < s.size
    b = s.byte_at(i)
    if b == 95 && i > start && i + 1 < s.size && rb_digit_value(s.byte_at(i + 1)) < base
      i += 2
    elsif rb_digit_value(b) < base
      i += 1
    else
      break
  i

-> rb_number_end?(s, i)
  while i < s.size && rb_number_space?(s.byte_at(i))
    i += 1
  i == s.size

# Like String#byte_at, read inline payloads directly. For longer strings
# borrow the data pointer for this scan only. Callers check bounds first.
-> rb_number_byte(bits, ptr, i) (i64 i64 i64) i64
  return (bits >> (4 + 8 * i)) & 255 if ptr == 0
  raw_load_u8(ptr, i) ## i64

-> rb_read_integer(text, base, strict)
  s = text ## string
  bits = wvalue_bits(s) ## i64
  # Flatten a rope before deciding whether its bytes are inline.
  if ((bits >> 48) & 0xffff) != 0xfff9
    s = text.to_s ## string
    bits = wvalue_bits(s) ## i64
  n = s.size ## i64
  ptr = 0 ## i64
  if ((bits >> 1) & 7) > 5
    ptr = ccall_nobox("w_string_data_ptr", s) ## i64
  i = 0 ## i64
  while i < n && rb_number_space?(rb_number_byte(bits, ptr, i))
    i += 1
  sign = i < n ? rb_number_byte(bits, ptr, i) : 0
  i += 1 if sign == 45 || sign == 43
  if i + 1 < n && rb_number_byte(bits, ptr, i) == 48
    marker = rb_number_byte(bits, ptr, i + 1) | 32
    prefix = 0
    case marker
    when 98 then prefix = 2
    when 111 then prefix = 8
    when 100 then prefix = 10
    when 120 then prefix = 16
    if prefix > 0 && (base <= 0 || base == prefix)
      base = prefix
      i += 2
    elsif base <= 0
      base = 8
  base = -base if base < -1
  base = 10 if base <= 0
  if base == 1 || base > 36
    raise RbSignal.new(:raise, nil, 0, RbException.new("ArgumentError", "invalid radix " + base.to_s))
  # Accumulate as we validate. The promoting accumulator also handles
  # integers wider than a machine word without a substring or second pass.
  start = i
  value = 0 ## int
  while i < n
    b = rb_number_byte(bits, ptr, i)
    if b == 95 && i > start && i + 1 < n
      digit = rb_digit_value(rb_number_byte(bits, ptr, i + 1))
      break if digit >= base
      i += 1
    else
      digit = rb_digit_value(b)
      break if digit >= base
    value = value * base + digit
    i += 1
  if strict
    return nil if i == start
    while i < n && rb_number_space?(rb_number_byte(bits, ptr, i))
      i += 1
    return nil if i != n
  sign == 45 ? -value : value

-> rb_read_float(s, strict)
  i = 0
  while i < s.size && rb_number_space?(s.byte_at(i))
    i += 1
  start = i
  i += 1 if i < s.size && (s.byte_at(i) == 45 || s.byte_at(i) == 43)
  hex = strict && i + 1 < s.size && s.byte_at(i) == 48 && (s.byte_at(i + 1) | 32) == 120
  i += 2 if hex
  base = hex ? 16 : 10
  digits = rb_digits_end(s, i, base)
  any = digits > i
  i = digits
  if i < s.size && s.byte_at(i) == 46
    i += 1
    stop = rb_digits_end(s, i, base)
    any = any || stop > i
    i = stop
  return strict ? nil : ~0.0 if !any
  if i < s.size && (s.byte_at(i) | 32) == (hex ? 112 : 101)
    exp_start = i + 1
    if exp_start < s.size && (s.byte_at(exp_start) == 43 || s.byte_at(exp_start) == 45)
      exp_start += 1
    exp_end = rb_digits_end(s, exp_start, 10)
    i = exp_end if exp_end > exp_start
  return nil if strict && !rb_number_end?(s, i)
  clean = s.slice(start, i - start)
  clean = clean.split("_").join("") if clean.index("_") != nil
  clean.to_f

-> rb_truncate_float(f)
  parts = rb_float_ratio(f)
  parts[0] / parts[1]

+ RbNumberConversion
  -> new(@vm)
    @component = nil

  -> exception_option(kw)
    errors = kw.has_key?("exception") ? kw["exception"] : true
    if errors != true && errors != false
      @vm.raise_exc("ArgumentError", "expected true or false as exception")
    kw.each ->(key, val)
      @vm.raise_exc("ArgumentError", "unknown keyword: " + key) if key != "exception"
    errors

  -> convert(name, args, kw, env)
    as_int = name == "Integer"
    if args.size == 0 || args.size > (as_int ? 2 : 1)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    errors = exception_option(kw)
    arg = args[0]
    base = args.size == 2 ? @vm.rb_to_int(args[1], env) : 0
    if base != 0 && !arg.is_a?(RbString)
      if @vm.lookup_method_on(arg, "to_str") != nil
        arg = @vm.call_method(arg, "to_str", [], RB_EMPTY_KW, nil, env)
      if !arg.is_a?(RbString)
        return nil if !errors
        @vm.raise_exc("ArgumentError", "base specified for non string value")
    if arg.is_a?(RbString)
      val = as_int ? rb_read_integer(arg.data, base, true) : rb_read_float(arg.data, true)
      if val == nil && errors
        @vm.raise_exc("ArgumentError", "invalid value for " + name + "(): " + rb_inspect(arg))
      return val
    if arg.is_a?(RbComplex)
      if !rb_num_eq?(arg.imag, 0) || arg.imag.is_a?(Float)
        return nil if !errors
        @vm.raise_exc("RangeError", "can't convert " + rb_inspect(arg) + " into " + name)
      arg = arg.real
    if arg.is_a?(Integer) || arg.is_a?(Float) || arg.is_a?(RbRational)
      return rb_to_f(arg) if !as_int
      return arg if arg.is_a?(Integer)
      return arg.to_i if arg.is_a?(RbRational)
      if !errors && ((raw_f64_to_bits(arg) >> 52) & 2047) == 2047
        return nil
      return rb_truncate_float(arg)
    if arg != nil
      selectors = as_int ? ["to_int", "to_i"] : ["to_f"]
      i = 0
      while i < selectors.size
        selector = selectors[i]
        if @vm.lookup_method_on(arg, selector) != nil
          begin
            result = @vm.call_method(arg, selector, [], RB_EMPTY_KW, nil, env)
            return result if as_int ? result.is_a?(Integer) : result.is_a?(Float)
          rescue sig
            return nil if !errors && sig.is_a?(RbSignal) && sig.kind == :raise
            raise sig
        i += 1
    return nil if !errors
    @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(arg).name + " into " + name)

  # A component may contain a decimal exponent and an integer denominator.
  # Read one token at a time so String conversions can stop at a valid prefix.
  -> component(text, rational)
    if @component == nil
      @component = Regex.new('\A([+-]?(?:[0-9](?:_?[0-9])*(?:\.[0-9](?:_?[0-9])*)?|\.[0-9](?:_?[0-9])*)(?:[eE][+-]?[0-9](?:_?[0-9])*)?)(?:/([0-9](?:_?[0-9])*))?')
    md = @component.match_data(text)
    return nil if md == nil
    literal = md[1].gsub("_", "")
    if rational || md[2] != nil
      value = @vm.parse_rational_lit(literal, [true, 10])
      value = rb_num_div(value, rb_parse_int(md[2].gsub("_", ""), 10)) if md[2] != nil
    elsif literal.index(".") != nil || literal.index("e") != nil || literal.index("E") != nil
      value = rb_read_float(literal, false)
    else
      value = rb_parse_int(literal, 10)
    return [value, md[0].size]

  -> unit?(text, pos)
    return false if pos >= text.size
    c = text.byte_at(pos)
    c == 105 || c == 73 || c == 106 || c == 74

  -> imaginary(text)
    sign = text.starts_with?("-") || text.starts_with?("+") ? 1 : 0
    return [text.starts_with?("-") ? -1 : 1, sign + 1] if unit?(text, sign)
    token = component(text, false)
    return nil if token == nil || !unit?(text, token[1])
    return [token[0], token[1] + 1]

  -> complex_prefix(text)
    pure = imaginary(text)
    return [RbComplex.new(0, pure[0]), pure[1]] if pure != nil
    first = component(text, false)
    return nil if first == nil
    pos = first[1]
    rest = text.slice(pos, text.size - pos)
    if rest.starts_with?("@")
      phase = component(rest.slice(1, rest.size - 1), false)
      return [rb_complex_polar(first[0], phase[0]), pos + 1 + phase[1]] if phase != nil
    elsif rest.starts_with?("+") || rest.starts_with?("-")
      second = imaginary(rest)
      return [RbComplex.new(first[0], second[0]), pos + second[1]] if second != nil
    return [RbComplex.new(first[0]), pos]

  -> parse_part(value, rational, strict)
    if !value.encoding.ascii_compatible?()
      @vm.raise_exc("Encoding::CompatibilityError", "ASCII incompatible encoding: " + value.encoding.name)
    text = value.data
    @vm.raise_exc("ArgumentError", "string contains null byte") if strict && text.index(rb_byte_string(0)) != nil
    text = text.strip
    token = rational ? component(text, true) : complex_prefix(text)
    if strict && (token == nil || token[1] != text.size)
      @vm.raise_exc("ArgumentError", "invalid value for convert(): " + rb_inspect(value))
    return token[0] if token != nil
    rational ? RbRational.new(0) : RbComplex.new(0)

  -> rational_part(value, env)
    return value if value.is_a?(Integer) || value.is_a?(RbRational)
    return RbRational.new(value) if value.is_a?(Float)
    return parse_part(value, true, true) if value.is_a?(RbString)
    if value != nil && (value.is_a?(RbComplex) || @vm.lookup_method_on(value, "to_r") != nil)
      rat = @vm.call_method(value, "to_r", [], RB_EMPTY_KW, nil, env)
      return rat if rat.is_a?(RbRational)
    @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(value).name + " into Rational")

  -> extended(name, args, kw, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    errors = exception_option(kw)
    begin
      if name == "Rational"
        top = rational_part(args[0], env)
        return top if args.size == 1 && top.is_a?(RbRational)
        return RbRational.new(top, args.size == 1 ? 1 : rational_part(args[1], env))
      first = args[0]
      first = parse_part(first, false, true) if first.is_a?(RbString)
      second = args.size == 1 ? 0 : args[1]
      second = parse_part(second, false, true) if second.is_a?(RbString)
    rescue sig
      raise sig if errors || !sig.is_a?(RbSignal) || sig.kind != :raise
      raise sig if sig.exc.exc_class == "Encoding::CompatibilityError"
      return nil
    # After parsing, a real second operand requires a real or complex
    # first operand even when conversion errors were suppressed.
    if args.size == 2 && first != nil && !@vm.complex_methods.numeric?(first) && rb_step_number?(second)
      @vm.raise_exc("TypeError", "not a real")
    begin
      return @vm.complex_methods.convert(first, second, args.size == 1, env)
    rescue sig
      raise sig if errors || !sig.is_a?(RbSignal) || sig.kind != :raise
      raise sig if sig.exc.exc_class == "Encoding::CompatibilityError"
      return nil
