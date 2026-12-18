# Array#pack and String#unpack share the format scanner. Positions and field
# widths in this module are byte offsets, independent of the string encoding.
+ RbPack
  -> new(@vm, @env, method, args, kw)
    @packing = method == "pack"
    @first = method == "unpack1"
    @action = @packing ? "pack" : "unpack"
    error("wrong number of arguments") if args.size != 1
    opt = @packing ? "buffer" : "offset"
    kw.each ->(k, v) error("unknown keyword: :" + k) if k != opt
    @option = kw.has_key?(opt) ? kw[opt] : (@packing ? nil : 0)
    @format = string_arg(args[0])
    @index = 0

  -> error(message)
    @vm.raise_exc("ArgumentError", message)

  -> string_arg(v)
    return v.data if v.is_a?(RbString)
    if @vm.lookup_method_on(v, "to_str") != nil
      obj = @vm.call_method(v, "to_str", [], RB_EMPTY_KW, nil, @env)
      return obj.data if obj.is_a?(RbString)
    @vm.raise_exc("TypeError", "no implicit conversion of " + @vm.class_of(v).name + " into String")

  -> directive?
    f = @format
    while @index < f.size
      b = f.byte_at(@index)
      @index += 1
      next if b == 32 || (b >= 9 && b <= 13)
      if b == 35
        while @index < f.size && f.byte_at(@index) != 10
          @index += 1
        next

      @dir = rb_byte_string(b)
      @native = false
      order = ""
      while @index < f.size
        mod = rb_byte_string(f.byte_at(@index))
        break if !"_!<>".include?(mod)
        error("'" + mod + "' allowed only after types sSiIlLqQjJ") if !"sSiIlLqQjJ".include?(@dir)
        if mod == "!" || mod == "_"
          @native = true
        else
          error("Can't use both '<' and '>'") if order != ""
          order = mod
        @index += 1
      @big = order == ">" || "nNGg".include?(@dir)
      @star = @index < f.size && f.byte_at(@index) == 42
      if @star
        @index += 1
        @count = 0
      else
        start = @index
        @count = 0
        while @index < f.size
          digit = f.byte_at(@index) - 48
          break if digit < 0 || digit > 9
          @count = @count * 10 + digit
          @vm.raise_exc("RangeError", "pack length too big") if @count > 0x7FFFFFFFFFFFFFFF
          @index += 1
        @count = 1 if start == @index && (@packing || @dir != "@")
      return true
    false

  -> numeric_width
    case @dir
    when "c", "C" then 1
    when "s", "S", "n", "v" then 2
    when "l", "L" then @native ? 8 : 4
    when "i", "I", "N", "V", "F", "f", "e", "g" then 4
    when "U", "w" then 0
    when "d", "D", "E", "G", "p", "P" then 8
    when "j", "J", "q", "Q" then 8
    else
      error("% is not supported") if @dir == "%"
      error("unknown " + @action + " directive '" + @dir + "' in '" + @format + "'")

  -> take
    error("too few arguments") if @pos >= @input.size
    v = @input[@pos]
    @pos += 1
    v

  -> append_bytes(s, n)
    i = 0
    while i < n
      @bytes.push(s.byte_at(i))
      i += 1

  -> resize(n, pad)
    error("X outside of string") if n < 0
    while @bytes.size > n
      @bytes.pop()
    while @bytes.size < n
      @bytes.push(pad)

  -> write_text
    v = take()
    s = v == nil ? "" : string_arg(v)
    n = @star ? s.size : @count
    stop = @bytes.size + n
    append_bytes(s, n < s.size ? n : s.size)
    stop += 1 if @dir == "Z" && @star
    resize(stop, @dir == "A" ? 32 : 0)

  -> write_encoded
    s = string_arg(take())
    uu = @dir == "u"
    single = !uu && @count == 0 && !@star
    line = @count <= 2 ? 45 : @count - @count % 3
    line = 63 if uu && line > 63
    line = s.size if single
    alpha = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    i = 0
    while i < s.size
      stop = i + line
      stop = s.size if stop > s.size
      @bytes.push(32 + stop - i) if uu
      while i < stop
        triple = s.byte_at(i) << 16
        triple |= s.byte_at(i + 1) << 8 if i + 1 < stop
        triple |= s.byte_at(i + 2) if i + 2 < stop
        j = 0
        while j < 4
          digit = (triple >> (18 - 6 * j)) & 63
          if uu
            @bytes.push(digit == 0 ? 96 : digit + 32)
          else
            @bytes.push(i + j > stop ? 61 : alpha.byte_at(digit))
          j += 1
        i += 3
      @bytes.push(10) if !single

  -> read_base64
    strict = !@star && @count == 0
    acc = 0
    bits = 0
    while @pos < @input.size
      b = @input.byte_at(@pos)
      break if b == 61 && (bits == 4 || bits == 2)
      @pos += 1
      digit = Base64.__decode_digit(b, false)
      if digit < 0
        error("invalid base64") if strict
        next
      acc = (acc << 6) | digit
      bits += 6
      if bits >= 8
        bits -= 8
        @bytes.push(acc >> bits)
        acc &= (1 << bits) - 1
    if strict
      pad = @input.size - @pos
      error("invalid base64") if bits == 6 || acc != 0 || pad != bits / 2
      error("invalid base64") if pad == 2 && @input.byte_at(@pos + 1) != 61

  -> read_uu
    while @pos < @input.size
      count = @input.byte_at(@pos) - 32
      break if count <= 0 || count > 63
      @pos += 1
      while count > 0 && @pos < @input.size
        triple = 0
        j = 0
        while j < 4
          triple <<= 6
          if @pos < @input.size && @input.byte_at(@pos) >= 32
            triple |= (@input.byte_at(@pos) - 32) & 63
            @pos += 1
          j += 1
        @bytes.push(triple >> 16)
        @bytes.push((triple >> 8) & 255) if count > 1
        @bytes.push(triple & 255) if count > 2
        count -= 3
      @pos += 1 if @pos < @input.size && @input.byte_at(@pos) == 13
      @pos += 1 if @pos < @input.size && @input.byte_at(@pos) == 10

  -> soft_break
    @bytes.push(61)
    @bytes.push(10)

  -> write_quoted
    v = take()
    if @vm.lookup_method_on(v, "to_s") != nil
      conv = @vm.call_method(v, "to_s", [], RB_EMPTY_KW, nil, @env)
      v = conv if conv.is_a?(RbString)
    s = rb_to_s(v)
    hex = "0123456789ABCDEF"
    line = @count <= 1 ? 72 : @count
    col = 0
    i = 0
    while i < s.size
      b = s.byte_at(i)
      if b == 10
        soft_break() if col > 0 && (s.byte_at(i - 1) == 32 || s.byte_at(i - 1) == 9)
        @bytes.push(10)
        col = 0
      elsif b == 61 || b > 126 || (b < 32 && b != 9)
        @bytes.push(61)
        @bytes.push(hex.byte_at(b >> 4))
        @bytes.push(hex.byte_at(b & 15))
        col += 3
      else
        @bytes.push(b)
        col += 1
      if col > line
        soft_break()
        col = 0
      i += 1
    soft_break() if col > 0

  -> hex_digit(b)
    return b - 48 if b >= 48 && b <= 57
    b |= 32
    b >= 97 && b <= 102 ? b - 87 : -1

  -> read_quoted
    while @pos < @input.size
      b = @input.byte_at(@pos)
      @pos += 1
      if b == 61 && @pos < @input.size
        if @input.byte_at(@pos) == 10
          @pos += 1
          next
        if @pos + 1 < @input.size
          a = @input.byte_at(@pos)
          z = @input.byte_at(@pos + 1)
          if a == 13 && z == 10
            @pos += 2
            next
          hi = hex_digit(a)
          lo = hex_digit(z)
          if hi >= 0 && lo >= 0
            b = 16 * hi + lo
            @pos += 2
      @bytes.push(b)

  -> byte_string
    buf = u8[@bytes.size]
    i = 0
    while i < @bytes.size
      buf[i] = @bytes[i]
      i += 1
    ccall("w_string_from_byte_array", buf)

  -> write_digits
    v = take()
    s = v == nil ? "" : string_arg(v)
    bits = @dir == "B" || @dir == "b"
    high = @dir == "B" || @dir == "H"
    per = bits ? 8 : 2
    n = @star ? s.size : @count
    pad = 0
    if n > s.size
      if bits
        pad = (n - s.size + 1) / 2
        n = s.size
    i = 0
    while i < n
      byte = 0
      j = 0
      while j < per && i < n
        b = i < s.size ? s.byte_at(i) : 0
        if !bits && ((b >= 65 && b <= 90) || (b >= 97 && b <= 122))
          b += 9
        shift = (high ? per - j - 1 : j) * (bits ? 1 : 4)
        byte |= (b & (bits ? 1 : 15)) << shift
        j += 1
        i += 1
      @bytes.push(byte)
    resize(@bytes.size + pad, 0)

  -> read_digits
    bits = @dir == "B" || @dir == "b"
    high = @dir == "B" || @dir == "H"
    per = bits ? 8 : 2
    n = (@input.size - @pos) * per
    n = @count if !@star && @count < n
    buf = u8[n]
    i = 0
    while i < n
      b = @input.byte_at(@pos)
      @pos += 1
      j = 0
      while j < per && i < n
        shift = (high ? per - j - 1 : j) * (bits ? 1 : 4)
        digit = (b >> shift) & (bits ? 1 : 15)
        buf[i] = digit < 10 ? digit + 48 : digit + 87
        j += 1
        i += 1
    RbString.new(ccall("w_string_from_byte_array", buf), RB_ENC_ASCII)

  -> write_ber(n)
    error("can't compress negative numbers") if n < 0
    shift = 0
    while (n >> shift) >= 128
      shift += 7
    while shift > 0
      @bytes.push(128 | ((n >> shift) & 127))
      shift -= 7
    @bytes.push(n & 127)

  -> read_ber
    value = 0
    while @pos < @input.size
      b = @input.byte_at(@pos)
      @pos += 1
      value = value * 128 + (b & 127)
      return value if b < 128
    nil

  # Ruby's U directive also supports historical 5- and 6-byte sequences.
  -> write_utf8(n)
    @vm.raise_exc("RangeError", "pack(U): value out of range") if n < 0 || n > 0x7FFFFFFF
    if n < 128
      @bytes.push(n)
      return
    k = 1
    while n >= (1 << (6 + k * 5))
      k += 1
    @bytes.push((256 - (128 >> k)) | (n >> (6 * k)))
    while k > 0
      k -= 1
      @bytes.push(128 | ((n >> (k * 6)) & 63))

  -> read_utf8
    b = @input.byte_at(@pos)
    @pos += 1
    return b if b < 128
    error("malformed UTF-8 character") if b < 192 || b > 253
    k = 1
    while b >= 256 - (64 >> k)
      k += 1
    left = @input.size - @pos
    if left < k
      error("malformed UTF-8 character (expected " + (k + 1).to_s + " bytes, given " + (left + 1).to_s + " bytes)")
    n = b & (63 >> k)
    min = k == 1 ? 128 : 1 << (1 + k * 5)
    while k > 0
      b = @input.byte_at(@pos)
      error("malformed UTF-8 character") if (b & 192) != 128
      @pos += 1
      n = n * 64 + (b & 63)
      k -= 1
    error("redundant UTF-8 sequence") if n < min
    n

  -> float_bits(v, width)
    if !v.is_a?(Integer) && !v.is_a?(Float) && !v.is_a?(RbRational)
      if @vm.lookup_method_on(v, "to_f") != nil
        v = @vm.call_method(v, "to_f", [], RB_EMPTY_KW, nil, @env)
      if !v.is_a?(Float)
        @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(v).name + " into Float")
    x = rb_to_f(v)
    return raw_f32_to_bits(x) if width == 4
    raw_f64_to_bits(x)

  # Only tokens associated with this packed string may round-trip. Never
  # interpret a user-supplied byte sequence as an address to dereference.
  -> pointer_token(v)
    return 0 if v == nil
    v = RbString.new(string_arg(v)) if !v.is_a?(RbString)
    if @dir == "P" && @count > v.data.size
      error("too short buffer for P(" + v.data.size.to_s + " for " + @count.to_s + ")")
    token = wvalue_bits(v) & 0x7FFFFFFFFFFFFFFF
    @refs = {} if @refs == nil
    @refs[token] = v
    token

  -> referenced_string(token)
    return nil if token == 0
    error("no associated pointer") if @refs == nil
    error("non associated pointer") if !@refs.has_key?(token)
    v = @refs[token]
    return v if @dir == "p" || @star || @count >= v.data.size
    RbString.new(v.data.slice(0, @count), RB_ENC_BINARY)

  -> write_number(n, width)
    j = 0
    while j < width
      shift = (@big ? width - 1 - j : j) * 8
      @bytes.push((n >> shift) & 255)
      j += 1

  -> pack(values)
    @input = values
    @pos = 0
    @bytes = []
    enc = RB_ENC_ASCII
    if @option != nil
      if !@option.is_a?(RbString)
        @vm.raise_exc("TypeError", "buffer must be String, not " + @vm.class_of(@option).name)
      @option.check_mut!
      @refs = @option.packed_refs
      append_bytes(@option.data, @option.data.size)
    while directive?()
      if @dir == "U"
        enc = RB_ENC_UTF8 if enc == RB_ENC_ASCII
      elsif !"mMu".include?(@dir)
        enc = RB_ENC_BINARY
      case @dir
      when "x" then resize(@bytes.size + @count, 0)
      when "X" then resize(@bytes.size - @count, 0)
      when "@" then resize(@count, 0)
      when "a", "A", "Z" then write_text()
      when "b", "B", "h", "H" then write_digits()
      when "u", "m" then write_encoded()
      when "M" then write_quoted()
      else
        width = numeric_width()
        n = @star ? @input.size - @pos : @count
        n = 1 if @dir == "P"
        while n > 0
          v = take()
          case @dir
          when "w" then write_ber(@vm.rb_to_int(v, @env))
          when "U" then write_utf8(@vm.rb_to_int(v, @env))
          when "d", "D", "E", "G", "f", "F", "e", "g" then write_number(float_bits(v, width), width)
          when "p", "P" then write_number(pointer_token(v), width)
          else
            write_number(@vm.rb_to_int(v, @env), width)
          n -= 1
    data = byte_string()
    result = @option == nil ? RbString.new(data, enc) : @option
    result.data = data
    result.packed_refs = @refs
    result

  -> read_text
    n = @input.size - @pos
    n = @count if !@star && @count < n
    start = @pos
    @pos += n
    if @dir == "A"
      while n > 0 && (@input.byte_at(start + n - 1) == 0 || @input.byte_at(start + n - 1) == 32)
        n -= 1
    elsif @dir == "Z"
      i = 0
      while i < n && @input.byte_at(start + i) != 0
        i += 1
      @pos = start + i + 1 if @star && i < n
      n = i
    RbString.new(@input.slice(start, n), RB_ENC_BINARY)

  -> read_number(width)
    n = 0
    i = 0
    while i < width
      n = n * 256 + @input.byte_at(@pos + (@big ? i : width - 1 - i))
      i += 1
    @pos += width
    case @dir
    when "d", "D", "E", "G" then return raw_bits_to_f64(n)
    when "f", "F", "e", "g" then return raw_bits_to_f32(n)
    when "p", "P" then return referenced_string(n)
    if "csilqj".include?(@dir) && n >= (1 << (width * 8 - 1))
      n -= 1 << (width * 8)
    n

  -> emit(value)
    if @block == nil
      @result.push(value)
    else
      @vm.call_proc(@block, [value])

  -> unpack(str, blk)
    data = str.data
    @refs = str.packed_refs
    @input = data
    @pos = @vm.rb_to_int(@option, @env)
    error("offset can't be negative") if @pos < 0
    error("offset outside of string") if @pos > data.size
    @block = @first ? nil : blk
    @result = []
    while directive?()
      case @dir
      when "x", "X", "@"
        n = @star ? data.size - @pos : @count
        @pos = @dir == "@" ? n : (@dir == "x" ? @pos + n : @pos - n)
        error(@dir + " outside of string") if @pos < 0 || @pos > data.size
      when "a", "A", "Z" then emit(read_text())
      when "b", "B", "h", "H" then emit(read_digits())
      when "m", "u", "M"
        @bytes = []
        case @dir
        when "m" then read_base64()
        when "u" then read_uu()
        when "M" then read_quoted()
        emit(RbString.new(byte_string(), RB_ENC_BINARY))
      when "U", "w"
        n = @star ? data.size - @pos : @count
        while n > 0 && @pos < data.size
          v = @dir == "U" ? read_utf8() : read_ber()
          emit(v) if v != nil
          break if @first
          n -= 1
      else
        width = numeric_width()
        n = @star ? (data.size - @pos) / width : @count
        n = 1 if @dir == "P"
        while n > 0
          if @pos + width <= data.size
            emit(read_number(width))
          elsif @block == nil && @dir != "P"
            emit(nil)
          else
            break
          break if @first
          n -= 1
      return @result[0] if @first && @result.size > 0
    @first || @block != nil ? nil : @result
