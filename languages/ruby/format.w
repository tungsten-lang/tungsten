# One parser for String#%, Kernel#sprintf and the printf family.
-> rb_padding(token, n)
  result = StringBuffer()
  while n > 0
    result << token if (n & 1) != 0
    n = n >> 1
    token += token if n > 0
  result.to_s

-> rb_padded(s, length, fill)
  rb_padding(fill, length - s.size) + s

-> rb_no_trailing_zeros(s)
  i = s.size
  while i > 0 && s.byte_at(i - 1) == 48
    i -= 1
  s.slice(0, i)

# Round decimal digits once, with ties to even. Keep the decimal exponent
# separate so %g can choose its notation after the carry from rounding.
-> rb_rounded_digits(digits, keep)
  return "0" if keep < 0
  return digits + rb_padding("0", keep - digits.size) if keep >= digits.size
  head = keep == 0 ? "" : digits.slice(0, keep)
  next_digit = digits.byte_at(keep) - 48
  odd = keep > 0 && (digits.byte_at(keep - 1) & 1) != 0
  if next_digit > 5 || (next_digit == 5 && (odd || digits.size > keep + 1))
    return (rb_parse_int(head) + 1).to_s
  head == "" ? "0" : head

-> rb_decimal_format(f, kind, prec, alt)
  p = prec < 0 ? 6 : prec
  p = 1 if p == 0 && kind == "g"
  fields = f.to_s.downcase.split("e")
  scale = fields.size > 1 ? fields[1].to_i : 0
  mantissa = fields[0].split(".")
  scale += mantissa[0].size - 1
  digits = mantissa.join("")
  start = 0
  while start < digits.size && digits.byte_at(start) == 48
    start += 1
  if start == digits.size
    digits = "0"
    scale = 0
  else
    scale -= start
    digits = rb_no_trailing_zeros(digits.slice(start, digits.size - start))
  if kind == "f"
    rounded = rb_rounded_digits(digits, scale + p + 1)
    body = rb_padded(rounded, p + 1, "0")
    dot = body.size - p
    return body.slice(0, dot) + (p > 0 || alt ? "." : "") + body.slice(dot, p)
  keep = kind == "e" ? p + 1 : p
  body = rb_rounded_digits(digits, keep)
  if body.size > keep
    scale += 1
    body = body.slice(0, keep)
  scientific = kind == "e" || scale < -4 || scale >= p
  point = scientific ? 1 : scale + 1
  if point <= 0
    front = "0"
    tail = rb_padding("0", -point) + body
  else
    front = body.slice(0, point)
    tail = body.slice(point, body.size - point)
  tail = rb_no_trailing_zeros(tail) if kind == "g" && !alt
  text = front + (tail.size > 0 || alt ? "." : "") + tail
  if scientific
    exponent = scale < 0 ? -scale : scale
    text += (scale < 0 ? "e-" : "e+") + rb_padded(exponent.to_s, 2, "0")
  text

-> rb_hex_float(f, prec, alt)
  bits = raw_f64_to_bits(f)
  exp = (bits >> 52) & 2047
  mant = bits & 0xFFFFFFFFFFFFF
  if exp > 0
    mant += 1 << 52
    exp -= 1023
  elsif mant != 0
    exp = -1022
    while mant < (1 << 52)
      mant = mant << 1
      exp -= 1
  if prec >= 0 && prec < 13
    shift = 52 - 4 * prec
    rounded = mant >> shift
    rem = mant - (rounded << shift)
    half = 1 << (shift - 1)
    rounded += 1 if rem > half || (rem == half && (rounded & 1) != 0)
    mant = rounded << shift
    if mant == (1 << 53)
      mant = mant >> 1
      exp += 1
  digits = rb_padded(mant.to_s(16), 14, "0")
  tail = digits.slice(1, 13)
  if prec < 0
    tail = rb_no_trailing_zeros(tail)
  elsif prec < 13
    tail = tail.slice(0, prec)
  else
    tail += rb_padding("0", prec - 13)
  digits.slice(0, 1) + (tail.size > 0 || alt ? "." : "") + tail + (exp < 0 ? "p" : "p+") + exp.to_s

+ RbFormat
  -> new(@vm, @env, @format, @args)
    @s = @format.data
    @enc = @format.encoding
    @i = 0
    @cursor = 0
    @style = nil
    @encoding_source = @format

  -> error(msg)
    @vm.raise_exc("ArgumentError", msg)

  -> byte
    @i < @s.size ? @s.byte_at(@i) : -1

  -> number
    n = 0
    while byte() >= 48 && byte() <= 57
      n = n * 10 + byte() - 48
      error("width too big") if n > 2147483647
      @i += 1
    n

  -> argument(index, key)
    style = key != nil ? :named : (index == nil ? :ordered : :position)
    error("cannot mix argument styles") if @style != nil && @style != style
    @style = style
    if key != nil
      if @args.size != 1 || !@args[0].is_a?(RbHash)
        error("one hash required")
      h = @args[0]
      sym = RbSym.new(key)
      if h.find_idx(sym) < 0 && (h.default_proc != nil || h.default_val != nil)
        return @vm.call_method(h, '[]', [sym], RB_EMPTY_KW, nil, @env)
      return @vm.hash_fetch(h, sym, nil)
    if index == nil
      index = @cursor + 1
      @cursor += 1
    error("invalid index - 0$") if index < 1
    error("too few arguments") if index > @args.size
    @args[index - 1]

  -> star
    @i += 1
    start = @i
    index = number()
    if byte() == 36
      @i += 1
    else
      @i = start
      index = nil
    @vm.rb_to_int(argument(index, nil), @env)

  -> run
    out = StringBuffer()
    start = 0
    while @i < @s.size
      if byte() != 37
        @i += 1
        next
      out << @s.slice(start, @i - start)
      @i += 1
      if byte() == 37
        @i += 1
        out << "%"
      else
        out << directive()
      start = @i
    out << @s.slice(start, @s.size - start)
    if @style != :position && @style != :named && @cursor < @args.size
      error("too many arguments for format string") if @vm.globals["$DEBUG"] == true
      if @vm.globals["$VERBOSE"] == true && !(@args.size == 1 && @args[0].is_a?(RbHash))
        @vm.call_method(@vm.globals["$stderr"], "write", [RbString.new("warning: too many arguments for format string\n")], RB_EMPTY_KW, nil, @env)
    RbString.new(out.to_s, @enc)

  -> directive
    @width = 0
    @prec = -1
    @left = false
    @zero = false
    @alt = false
    @sign = ""
    width_set = false
    index = nil
    key = nil
    kind = ""
    while @i < @s.size
      b = byte()
      if b == 60 || b == 123
        error("name given twice") if key != nil
        @i += 1
        start = @i
        closer = b == 60 ? 62 : 125
        while @i < @s.size && byte() != closer
          @i += 1
        error("malformed name") if @i >= @s.size
        key = @s.slice(start, @i - start)
        @i += 1
        if b == 123
          kind = "s"
          break
      elsif b >= 49 && b <= 57
        n = number()
        if byte() == 36
          error("value given twice") if index != nil
          index = n
          @i += 1
        else
          error("width given twice") if width_set || @prec >= 0
          @width = n
          width_set = true
      elsif b == 42
        error("width given twice") if width_set || @prec >= 0
        @width = star()
        if @width < 0
          @width = -@width
          @left = true
        width_set = true
      elsif b == 46
        error("precision given twice") if @prec >= 0
        @i += 1
        @prec = byte() == 42 ? star() : number()
      elsif b == 32 || b == 35 || b == 43 || b == 45 || b == 48
        error("flag after width") if width_set || @prec >= 0
        @left = true if b == 45
        @zero = true if b == 48
        @alt = true if b == 35
        @sign = "+" if b == 43
        @sign = " " if b == 32 && @sign == ""
        @i += 1
      else
        kind = @s.slice(@i, 1)
        @i += 1
        break
    error("malformed format string") if kind == "" || "bBdiouxXaAeEfgGcps".index(kind) == nil
    error("width too big") if @width > 2147483647 || @prec > 2147483647
    v = argument(index, key)
    if kind == "s" || kind == "p" || kind == "c"
      return string_field(v, kind)
    if "bBdiouxX".index(kind) != nil
      return integer_field(v, kind)
    float_field(v, kind)

  -> padded(body, size)
    pad = rb_padding(" ", @width - size)
    @left ? body + pad : pad + body

  -> string_field(v, kind)
    if kind == "c"
      if !v.is_a?(RbString) && @vm.lookup_method_on(v, "to_str") != nil
        str = @vm.call_method(v, "to_str", [], RB_EMPTY_KW, nil, @env)
        @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(v).name + " to String") if !str.is_a?(RbString)
        v = str
      if v.is_a?(RbString)
        field = v
        @prec = 1
      else
        @vm.raise_exc("TypeError", "no implicit conversion from nil to integer") if v == nil
        n = @vm.rb_to_int(v, @env)
        data = rb_character_bytes(n, @format.encoding)
        @vm.raise_exc("RangeError", n.to_s + " out of char range") if data == nil
        field = RbString.new(data, @format.encoding)
        @prec = -1
    else
      method_name = kind == "p" ? "inspect" : "to_s"
      field = @vm.call_method(v, method_name, [], RB_EMPTY_KW, nil, @env)
      field = RbString.new(rb_to_s(field)) if !field.is_a?(RbString)
    if @enc != field.encoding
      enc = rb_encoding_compatible(@encoding_source, field)
      if enc == nil
        @vm.raise_exc("Encoding::CompatibilityError", "incompatible character encodings: " + @enc.name + " and " + field.encoding.name)
      @enc = enc
    data = field.data
    size = field.char_length()
    if @prec >= 0 && @prec < size
      data = data.ascii?() || field.encoding == RB_ENC_BINARY ? data.slice(0, @prec) : data.chars.slice(0, @prec).join("")
      size = @prec
    @encoding_source = field if !data.ascii?()
    padded(data, size)

  -> integer_field(v, kind)
    lower = kind.downcase
    base = lower == "b" ? 2 : (lower == "x" ? 16 : (lower == "o" ? 8 : 10))
    n = @vm.convert_number("Integer", v, @env)
    complement = n < 0 && base != 10 && @sign == ""
    sign = n < 0 && !complement ? "-" : @sign
    prefix = ""
    if @alt && n != 0 && (base == 2 || base == 16)
      prefix = "0" + kind
    fill = "0"
    if complement
      fill = (base - 1).to_s(base)
      bits = base == 2 ? 1 : (base == 8 ? 3 : 4)
      width = ((-n - 1).bit_length + bits - 1) / bits
      digits = ((1 << ((width + 1) * bits)) + n).to_s(base)
      prefix += ".."
    else
      digits = n == 0 && @prec == 0 ? "" : (n < 0 ? -n : n).to_s(base)
    count = @prec - (complement ? 2 : 0)
    if @zero && !@left && @prec < 0
      count = @width - sign.size - prefix.size
    digits = rb_padded(digits, count, fill)
    if @alt && base == 8 && !complement && !digits.starts_with?("0")
      digits = "0" + digits
    digits = digits.upcase if kind == "X"
    body = sign + prefix + digits
    padded(body, body.size)

  -> float_field(v, kind)
    f = @vm.convert_number("Float", v, @env)
    sign = @sign
    neg = (raw_f64_to_bits(f) & (1 << 63)) != 0
    if neg && f == f
      sign = "-"
      f = -f
    lower = kind.downcase
    if f != f || ((raw_f64_to_bits(f) >> 52) & 2047) == 2047
      body = sign + (f != f ? "NaN" : "Inf")
      return padded(body, body.size)
    if lower == "a"
      sign += kind == "a" ? "0x" : "0X"
      digits = rb_hex_float(f, @prec, @alt)
    else
      digits = rb_decimal_format(f, lower, @prec, @alt)
    digits = digits.upcase if lower != kind
    digits = rb_padded(digits, @width - sign.size, "0") if @zero && !@left
    body = sign + digits
    padded(body, body.size)
