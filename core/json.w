# JSON encoder/decoder — interface and default implementation.
#
# Supports: strings, integers, floats, booleans, nil/null,
#           arrays, and hashes (objects with string keys).
#
#   JSON.parse("{\"name\":\"hello\"}")  => {"name": "hello"}
#   JSON.encode({"name": "hello"})      => "{\"name\":\"hello\"}"
#
# This file defines the JSON contract and ships a default implementation
# that works under the self-hosted compiler, its interpreter and the Ruby
# implementation.
#
# Bits can override parts of it. The `tungsten-json` bit
# (`bits/tungsten-json/`) makes short fractions Floats, which parses
# number-heavy documents several times faster.
#
# Contract (any conforming implementation must satisfy):
#   parse(s : String)  -> Hash | Array | String | Number | Boolean | nil
#   encode(v)          -> String
#
# parse accepts one RFC 8259 JSON text, with white space around it, and
# raises "JSON.parse: PROBLEM at byte N" for anything else: a second value,
# a trailing comma, a comment, NaN, a leading zero, a raw control character
# in a string, invalid UTF-8, a byte order mark. Where the RFC leaves the
# value open:
#   - integers are exact at any size; a number too large for a Float is
#     infinite, and -0 is 0
#   - a repeated name in an object keeps its first position and last value
#   - a \u surrogate without its partner becomes U+FFFD
#   - nesting is limited only by memory
# To read several values from one string (JSON Lines), split it first.

+ JSON
  -> .parse(s_in)
    # Byte-indexed parse: a borrowed u8[] view of the input replaces the old
    # s.chars array (which allocated one String per codepoint of the whole
    # document). Structural bytes are ASCII (< 0x80) and UTF-8 lead/
    # continuation bytes are all >= 0x80, so scanning bytes for the ASCII
    # delimiters never trips on multibyte content; string/number values are
    # sliced out of s (s.slice is byte-indexed, so it stays multibyte-exact).
    # The view is threaded through (not a raw pointer) so it can't be freed
    # while the parse runs.
    s = s_in ## String
    view = ccall("w_string_bytes_view", s) ## u8[]
    n = view.size ## i64
    if ccall_nobox("w_string_is_ascii", s) != 1 && !s.valid_utf8?
      fail_at("invalid UTF-8", invalid_utf8_offset(view, n))
    pos_box = i64[1]
    value = parse_value_b(s, view, n, 0, pos_box)
    pos = skip_ws_b(view, n, pos_box[0]) ## i64
    if pos < n
      fail_at("unexpected input after the value", pos)
    value

  -> .encode(value)
    if value == nil
      return "null"
    if value == true
      return "true"
    if value == false
      return "false"
    t = type(value)
    if t == "Int" || t == "Fixnum" || t == "BigInt" || t == "Float"
      return value.to_s
    if t == "String"
      return encode_string(value)
    if t == "Array" || t == "Hash"
      buf = StringBuffer(64)
      encode_into(value, buf)
      return buf.to_s
    encode_string(value.to_s)

  -> .encode_into(value, buf_in)
    buf = buf_in ## StringBuffer
    if value == nil
      buf << "null"
      return nil
    if value == true
      buf << "true"
      return nil
    if value == false
      buf << "false"
      return nil
    t = type(value)
    if t == "Int" || t == "Fixnum" || t == "BigInt" || t == "Float"
      buf << value.to_s
      return nil
    if t == "String"
      encode_string_into(value, buf)
      return nil
    if t == "Array"
      arr = value ## array
      n = arr.size
      buf << "\["
      i = 0
      while i < n
        if i > 0
          buf << ","
        encode_into(arr[i], buf)
        i += 1
      buf << "\]"
      return nil
    if t == "Hash"
      h = value ## hash
      ks = h.keys
      vs = h.values
      n = ks.size
      buf << "{"
      i = 0
      while i < n
        if i > 0
          buf << ","
        k = ks[i]
        if type(k) == "String"
          encode_string_into(k, buf)
        else
          encode_string_into(k.to_s, buf)
        buf << ":"
        encode_into(vs[i], buf)
        i += 1
      buf << "}"
      return nil
    encode_string_into(value.to_s, buf)
    nil

  -> .encode_string(s_in)
    s = s_in ## String
    # A rope argument (a long concatenation) carries a heap-pointer tag, which
    # would read as an empty inline string below and skip every escape.
    # Flatten it first, as String's own methods do for their arguments.
    if ((s$value >> 48) & 0xFFFF) != 0xFFF9
      s = s_in.to_s
    sv = (s$value & -2) ## i64
    smode = (sv >> 1) & 7
    has_escape = false
    if smode <= 5
      i = 0
      while i < smode
        b = (sv >> (4 + 8 * i)) & 0xFF
        if b == 34 || b == 92 || b < 32
          has_escape = true
          break
        i += 1
      if !has_escape
        return "\"" + s + "\""
      out = StringBuffer(smode + 8)
      encode_string_into(s, out)
      return out.to_s
    n = ccall_nobox("w_string_byte_length", s) ## i64
    ptr = ccall_nobox("w_string_data_ptr", s) ## i64
    i = 0
    while i + 4 <= n
      b0 = raw_load_u8(ptr, i)
      b1 = raw_load_u8(ptr, i + 1)
      b2 = raw_load_u8(ptr, i + 2)
      b3 = raw_load_u8(ptr, i + 3)
      if b0 < 32 || b0 == 34 || b0 == 92 || b1 < 32 || b1 == 34 || b1 == 92 || b2 < 32 || b2 == 34 || b2 == 92 || b3 < 32 || b3 == 34 || b3 == 92
        break
      i += 4
    while i < n
      b = raw_load_u8(ptr, i)
      if b == 34 || b == 92 || b < 32
        has_escape = true
        break
      i += 1
    if !has_escape
      return "\"" + s + "\""
    out = StringBuffer(n + 8)
    encode_string_into(s, out)
    out.to_s

  # RFC 8259 requires every U+0000..U+001F to be escaped; `\"`, `\\`, `\n`
  # and `\r` are handled inline by the callers.
  -> .control_escape(b)
    if b == 9
      return "\\t"
    if b == 8
      return "\\b"
    if b == 12
      return "\\f"
    hex = "0123456789abcdef"
    "\\u00" + hex.slice(b >> 4, 1) + hex.slice(b & 15, 1)

  -> .encode_string_into(s_in, buf_in)
    s = s_in ## String
    buf = buf_in ## StringBuffer
    # Flatten a rope argument first (see encode_string).
    if ((s$value >> 48) & 0xFFFF) != 0xFFF9
      s = s_in.to_s
    sv = (s$value & -2) ## i64
    smode = (sv >> 1) & 7
    if smode <= 5
      has_esc = false
      i = 0
      while i < smode
        b = (sv >> (4 + 8 * i)) & 0xFF
        if b == 34 || b == 92 || b < 32
          has_esc = true
          break
        i += 1
      if !has_esc
        buf << "\""
        buf << s
        buf << "\""
        return nil
      buf << "\""
      run_start = 0
      i = 0
      while i < smode
        b = (sv >> (4 + 8 * i)) & 0xFF
        if b == 34 || b == 92 || b < 32
          if i > run_start
            buf << s.slice(run_start, i - run_start)
          if b == 34
            buf << "\\\""
          elsif b == 92
            buf << "\\\\"
          elsif b == 10
            buf << "\\n"
          elsif b == 13
            buf << "\\r"
          else
            buf << control_escape(b)
          i += 1
          run_start = i
        else
          i += 1
      if run_start < smode
        buf << s.slice(run_start, smode - run_start)
      buf << "\""
      return nil
    n = ccall_nobox("w_string_byte_length", s) ## i64
    ptr = ccall_nobox("w_string_data_ptr", s) ## i64
    buf << "\""
    run_start = 0
    i = 0
    while i + 4 <= n
      b0 = raw_load_u8(ptr, i)
      b1 = raw_load_u8(ptr, i + 1)
      b2 = raw_load_u8(ptr, i + 2)
      b3 = raw_load_u8(ptr, i + 3)
      if b0 >= 32 && b0 != 34 && b0 != 92 && b1 >= 32 && b1 != 34 && b1 != 92 && b2 >= 32 && b2 != 34 && b2 != 92 && b3 >= 32 && b3 != 34 && b3 != 92
        i += 4
      else
        break
    while i < n
      b = raw_load_u8(ptr, i)
      if b == 34 || b == 92 || b < 32
        if i > run_start
          buf << s.slice(run_start, i - run_start)
        if b == 34
          buf << "\\\""
        elsif b == 92
          buf << "\\\\"
        elsif b == 10
          buf << "\\n"
        elsif b == 13
          buf << "\\r"
        else
          buf << control_escape(b)
        i += 1
        run_start = i
      else
        i += 1
    if run_start == 0
      buf << s
    elsif run_start < n
      buf << s.slice(run_start, n - run_start)
    buf << "\""
    nil

  # -- Internal parsing --

  # Byte helpers. Structural JSON bytes (ASCII): " 34, \ 92, { 123, } 125,
  # [ 91, ] 93, : 58, , 44, - 45, . 46, 0..9 48..57, space 32, tab 9, LF 10,
  # CR 13, t 116, f 102, n 110, / 47, escapes r 114.

  # Every syntax error is raised here, so each one names the byte offset.
  -> .fail_at(problem, pos)
    raise "JSON.parse: " + problem + " at byte " + pos.to_s

  # The offset of the first byte that is not part of valid UTF-8. Only the
  # error path runs this; the check itself is String#valid_utf8?.
  -> .invalid_utf8_offset(view_in, n_in)
    view = view_in ## u8[]
    n = n_in ## i64
    pos = 0 ## i64
    while pos < n
      b = view[pos]
      width = 1
      low = 0x80
      high = 0xBF
      if b >= 0x80
        return pos if b < 0xC2 || b > 0xF4
        if b < 0xE0
          width = 2
        elsif b < 0xF0
          width = 3
          low = 0xA0 if b == 0xE0
          high = 0x9F if b == 0xED
        else
          width = 4
          low = 0x90 if b == 0xF0
          high = 0x8F if b == 0xF4
        return pos if pos + width > n
        return pos if view[pos + 1] < low || view[pos + 1] > high
        i = 2
        while i < width
          return pos if view[pos + i] < 0x80 || view[pos + i] > 0xBF
          i += 1
      pos += width
    n

  -> .skip_ws_b(view_in, n_in, pos_in)
    view = view_in ## u8[]
    n = n_in ## i64
    pos = pos_in ## i64
    while pos < n
      b = view[pos]
      if b > 32
        return pos
      if b != 32 && b != 9 && b != 10 && b != 13
        return pos
      pos += 1
    pos

  # The one value starting at `pos`, leaving the offset just past it in
  # pos_box[0].
  #
  # `view` is a BORROWED u8[] over the input: indexing at or past n reads
  # unrelated heap memory, so every structural read below is bounds-checked
  # and malformed input raises instead of walking off the end.
  #
  # Open containers are kept on `outer`, not on the call stack: a document may
  # nest as deeply as it likes, and one method call per level used to overflow
  # the native stack and kill the process.
  -> .parse_value_b(s_in, view_in, n_in, pos_in, pos_box)
    s = s_in ## String
    view = view_in ## u8[]
    ptr = ccall_nobox("w_u8_live_data_ptr", view) ## i64
    n = n_in ## i64
    pos = pos_in ## i64
    pbox = pos_box ## i64[]
    # The container being filled: `kind` 1 is the array `arr`, 2 is the object
    # `obj` with the member name `key` awaiting its value, 0 is none. `outer`
    # holds the enclosing ones, a container and its key at a time; the key is
    # nil for an array.
    kind = 0 ## i64
    arr = nil ## array
    obj = nil ## hash
    key = nil
    outer = nil ## array
    val = nil
    while true
      if pos < n && raw_load_u8(ptr, pos) <= 32
        pos = skip_ws_b(view, n, pos) ## i64
      if pos >= n
        fail_at("unexpected end of input", n)
      b = raw_load_u8(ptr, pos)
      opened = false
      if b == 34
        val = parse_string_b(s, view, n, pos, pbox)
        pos = pbox[0] ## i64
      elsif b == 123 || b == 91
        pos += 1
        if pos < n && raw_load_u8(ptr, pos) <= 32
          pos = skip_ws_b(view, n, pos) ## i64
        # '}' and ']' are two past '{' and '['.
        if pos < n && raw_load_u8(ptr, pos) == b + 2
          pos += 1
          if b == 91
            val = []
          else
            val = {}
        else
          if kind != 0
            outer = [] if outer == nil
            outer.push(kind == 1 ? arr : obj)
            outer.push(key)
          if b == 91
            kind = 1
            arr = []
            key = nil
          else
            kind = 2
            obj = {}
            key = parse_key_b(s, view, n, pos, pbox)
            pos = pbox[0] ## i64
          opened = true
      elsif b == 116 || b == 102 || b == 110
        val = parse_literal_b(view, n, pos, pbox)
        pos = pbox[0] ## i64
      else
        val = parse_number_b(s, view, n, pos, pbox)
        pos = pbox[0] ## i64

      # Store the value, then close every container that ends here.
      while !opened
        if kind == 0
          pbox[0] = pos
          return val
        if kind == 1
          arr.push(val)
        else
          obj[key] = val
        if pos < n && raw_load_u8(ptr, pos) <= 32
          pos = skip_ws_b(view, n, pos) ## i64
        if pos >= n
          fail_at(kind == 1 ? "unterminated array" : "unterminated object", n)
        b = raw_load_u8(ptr, pos)
        if b == 44
          pos += 1
          if kind == 2
            if pos < n && raw_load_u8(ptr, pos) <= 32
              pos = skip_ws_b(view, n, pos) ## i64
            key = parse_key_b(s, view, n, pos, pbox)
            pos = pbox[0] ## i64
          break
        if kind == 1
          if b != 93
            fail_at("expected ',' or ']' in array", pos)
          val = arr
        else
          if b != 125
            fail_at("expected ',' or '}' in object", pos)
          val = obj
        pos += 1
        if outer == nil || outer.size == 0
          kind = 0
        else
          key = outer.pop
          if key == nil
            kind = 1
            arr = outer.pop
          else
            kind = 2
            obj = outer.pop
    nil

  # A member name and its ':', leaving the offset past the ':' in pos_box[0].
  -> .parse_key_b(s_in, view_in, n_in, pos_in, pos_box_in)
    pos_box = pos_box_in ## i64[]
    s = s_in ## String
    view = view_in ## u8[]
    ptr = ccall_nobox("w_u8_live_data_ptr", view) ## i64
    n = n_in ## i64
    pos = pos_in ## i64
    if pos >= n
      fail_at("unterminated object", n)
    if raw_load_u8(ptr, pos) != 34
      fail_at("expected a string key in object", pos)
    key = parse_string_b(s, view, n, pos, pos_box)
    pos = pos_box[0] ## i64
    if pos < n && raw_load_u8(ptr, pos) <= 32
      pos = skip_ws_b(view, n, pos) ## i64
    if pos >= n
      fail_at("unterminated object", n)
    if raw_load_u8(ptr, pos) != 58
      fail_at("expected ':' in object", pos)
    pos_box[0] = pos + 1
    key

  # `true`, `false` or `null`.
  -> .parse_literal_b(view_in, n_in, pos_in, pos_box_in)
    pos_box = pos_box_in ## i64[]
    view = view_in ## u8[]
    n = n_in ## i64
    pos = pos_in ## i64
    b = view[pos]
    if b == 116
      if pos + 4 > n || view[pos + 1] != 114 || view[pos + 2] != 117 || view[pos + 3] != 101
        fail_at("invalid literal", pos)
      pos_box[0] = pos + 4
      return true
    if b == 102
      if pos + 5 > n || view[pos + 1] != 97 || view[pos + 2] != 108 || view[pos + 3] != 115 || view[pos + 4] != 101
        fail_at("invalid literal", pos)
      pos_box[0] = pos + 5
      return false
    if pos + 4 > n || view[pos + 1] != 117 || view[pos + 2] != 108 || view[pos + 3] != 108
      fail_at("invalid literal", pos)
    pos_box[0] = pos + 4
    nil

  -> .parse_string_b(s_in, view_in, n_in, pos_in, pos_box_in)
    pos_box = pos_box_in ## i64[]
    s = s_in ## String
    view = view_in ## u8[]
    n = n_in ## i64
    pos = pos_in ## i64
    ptr = ccall_nobox("w_u8_live_data_ptr", view) ## i64
    start = pos + 1  # first content byte, past opening "
    # Fast scan for the closing quote; if no backslash escape appears, the
    # value is one byte-range slice of s — no StringBuffer, no per-char work.
    e = start
    while e + 4 <= n
      b0 = raw_load_u8(ptr, e)
      b1 = raw_load_u8(ptr, e + 1)
      b2 = raw_load_u8(ptr, e + 2)
      b3 = raw_load_u8(ptr, e + 3)
      if b0 >= 32 && b0 != 34 && b0 != 92 && b1 >= 32 && b1 != 34 && b1 != 92 && b2 >= 32 && b2 != 34 && b2 != 92 && b3 >= 32 && b3 != 34 && b3 != 92
        e += 4
      else
        break
    while e < n
      b = raw_load_u8(ptr, e)
      if b == 34
        pos_box[0] = e + 1
        return s.slice(start, e - start)
      break if b == 92 || b < 32
      e += 1
    # Slow path (an escape or an error at e): copy non-escape byte-runs whole,
    # decode escapes.
    out = StringBuffer(32)
    run_start = start
    p = e
    while p < n
      b = view[p]
      if b == 34
        if p > run_start
          out << s.slice(run_start, p - run_start)
        pos_box[0] = p + 1
        return out.to_s
      if b < 32
        fail_at("unescaped control character in string", p)
      if b == 92
        if p > run_start
          out << s.slice(run_start, p - run_start)
        p += 1
        if p >= n
          fail_at("unterminated string escape", p - 1)
        esc = view[p]
        if esc == 110
          out << "\n"
        elsif esc == 114
          out << "\r"
        elsif esc == 116
          out << "\t"
        elsif esc == 92
          out << "\\"
        elsif esc == 34
          out << "\""
        elsif esc == 47
          out << "/"
        elsif esc == 98
          out << 8.chr
        elsif esc == 102
          out << 12.chr
        elsif esc == 117
          cp = hex4(view, p + 1, n)
          p += 4
          # A UTF-16 surrogate pair spells one supplementary code point.
          if cp >= 0xD800 && cp <= 0xDBFF && p + 6 < n && view[p + 1] == 92 && view[p + 2] == 117
            lo = hex4(view, p + 3, n)
            if lo >= 0xDC00 && lo <= 0xDFFF
              cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
              p += 6
          if cp == 0
            out << "\0"  # 0.chr is ""
          elsif cp >= 0xD800 && cp <= 0xDFFF
            # RFC 8259 admits a surrogate without its partner, but it is not a
            # character and has no UTF-8 encoding.
            out << "\uFFFD"
          else
            out << cp.chr
        else
          fail_at("invalid string escape", p - 1)
        p += 1
        run_start = p
      else
        p += 1
    fail_at("unterminated string", pos)

  # The four hex digits of a `\uXXXX` escape starting at view[at].
  -> .hex4(view_in, at_in, n_in)
    view = view_in ## u8[]
    at = at_in ## i64
    if at + 4 > n_in
      fail_at("truncated \\u escape", at - 2)
    v = 0 ## i64
    i = 0
    while i < 4
      c = view[at + i]
      d = -1
      if c >= 48 && c <= 57
        d = c - 48
      elsif c >= 97 && c <= 102
        d = c - 87
      elsif c >= 65 && c <= 70
        d = c - 55
      if d < 0
        fail_at("bad \\u escape", at - 2)
      v = v * 16 + d
      i += 1
    v

  # A number, or the error for a byte that starts no value at all.
  -> .parse_number_b(s_in, view_in, n_in, pos_in, pos_box_in)
    pos_box = pos_box_in ## i64[]
    s = s_in ## String
    view = view_in ## u8[]
    ptr = ccall_nobox("w_u8_live_data_ptr", view) ## i64
    n = n_in ## i64
    pos = pos_in ## i64
    start = pos
    neg = false
    if pos < n && raw_load_u8(ptr, pos) == 45
      neg = true
      pos += 1
    first_digit = pos
    int_val = 0 ## i64
    while pos < n
      d = raw_load_u8(ptr, pos)
      break if d < 48 || d > 57
      # The fast path uses at most 14 digits. Longer tokens are parsed from
      # their original text below; do not overflow while merely scanning them.
      int_val = int_val * 10 + (d - 48) if pos - first_digit < 14
      pos += 1
    int_digits = pos - first_digit
    if int_digits == 0
      if pos == 0 && n >= 3 && view[0] == 0xEF && view[1] == 0xBB && view[2] == 0xBF
        fail_at("unexpected byte order mark", 0)
      fail_at(neg ? "expected a digit after '-'" : "expected a value", pos)
    if int_digits > 1 && raw_load_u8(ptr, first_digit) == 48
      fail_at("leading zero in number", first_digit)
    is_float = false
    frac_digits = 0 ## i64
    if pos < n && raw_load_u8(ptr, pos) == 46
      is_float = true
      pos += 1
      frac_start = pos
      while pos < n
        d = raw_load_u8(ptr, pos)
        break if d < 48 || d > 57
        int_val = int_val * 10 + (d - 48) if int_digits + pos - frac_start < 14
        pos += 1
      frac_digits = pos - frac_start
      if frac_digits == 0
        fail_at("expected a digit after '.'", pos)
    # Exponent (1e5 / 2.5E-3): without this the digits after `e` were parsed
    # as separate array/object elements, silently corrupting the value.
    has_exp = false
    if pos < n && (raw_load_u8(ptr, pos) == 101 || raw_load_u8(ptr, pos) == 69)
      is_float = true
      has_exp = true
      pos += 1
      if pos < n && (raw_load_u8(ptr, pos) == 43 || raw_load_u8(ptr, pos) == 45)
        pos += 1
      exp_digit = pos
      while pos < n && raw_load_u8(ptr, pos) >= 48 && raw_load_u8(ptr, pos) <= 57
        pos += 1
      if pos == exp_digit
        fail_at("expected a digit in exponent", pos)
    pos_box[0] = pos
    if !is_float
      if int_digits <= 14
        return neg ? 0 - int_val : int_val
      return s.slice(start, pos - start).to_i
    if !has_exp && int_digits + frac_digits <= 14 && frac_digits <= 6
      return short_fraction_b(int_val, frac_digits, neg)
    s.slice(start, pos - start).to_f

  # mantissa / 10**frac_digits, negated when `neg`. The tungsten-json bit
  # overrides this one step.
  -> .short_fraction_b(mantissa_in, frac_digits_in, neg)
    mantissa = mantissa_in ## i64
    frac_digits = frac_digits_in ## i64
    scale = 1.0
    if frac_digits == 1
      scale = 10.0
    elsif frac_digits == 2
      scale = 100.0
    elsif frac_digits == 3
      scale = 1000.0
    elsif frac_digits == 4
      scale = 10000.0
    elsif frac_digits == 5
      scale = 100000.0
    elsif frac_digits == 6
      scale = 1000000.0
    signed_val = neg ? 0 - mantissa : mantissa
    (signed_val * 1.0) / scale
