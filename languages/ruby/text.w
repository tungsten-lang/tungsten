# Literal symbol names and string conversions share a per-VM intern table.
# Parsing registers literal names even in bodies that haven't run yet.
+ RbSymbols
  -> new
    @by_encoding = {}
    @names = {}
    @values = []

  -> lookup(name, enc)
    enc = RB_ENC_ASCII if enc.ascii_compatible?() && name.ascii?()
    table = @by_encoding[enc.name]
    table == nil ? nil : table[name]

  -> intern(name, enc = RB_ENC_UTF8)
    enc = RB_ENC_ASCII if enc.ascii_compatible?() && name.ascii?()
    table = @by_encoding[enc.name]
    if table == nil
      table = {}
      @by_encoding[enc.name] = table
    sym = table[name]
    if sym == nil
      sym = RbSym.new(name, enc)
      table[name] = sym
      @values.push(sym)
    sym

  -> frozen_name(sym)
    entry = intern(sym.name, sym.encoding)
    key = wvalue_bits(entry) ## int
    if !@names.has_key?(key)
      @names[key] = RbString.new(entry.name, entry.encoding, true)
    @names[key]

  -> all
    @values.dup()

RB_OPERATOR_SYMBOLS = '+ - * / ** % == === != =~ !~ < > <= >= <=> << >> & | ^ ~ ! +@ -@ [] []= `'.split(" ")

-> rb_symbol_literal?(name)
  n = name.size
  return false if n == 0
  return true if RB_OPERATOR_SYMBOLS.include?(name)
  i = 0
  first = name.byte_at(0)
  if first == 36
    return false if n == 1
    b = name.byte_at(1)
    if n == 2 && (b == 39 || b == 92 || '+~:?<$_/".,`!;=*>&@'.index(name.slice(1, 1)) != nil)
      return true
    if b >= 48 && b <= 57
      i = 1
      while i < n
        digit = name.byte_at(i)
        return false if digit < 48 || digit > 57
        i += 1
      return true
    if b == 45
      return false if n != 3
      i += 1
    i += 1
  elsif first == 64
    i = n >= 2 && name.byte_at(1) == 64 ? 2 : 1
  else
    last = name.byte_at(n - 1)
    n -= 1 if last == 33 || last == 63 || last == 61
  return false if i >= n
  start = i
  while i < n
    c = name.byte_at(i)
    if c != 95 && c < 128 && (c < 65 || c > 90) && (c < 97 || c > 122)
      return false if i == start || c < 48 || c > 57
    i += 1
  true

+ RbText
  -> new(@vm)
    @crypt = nil

  -> compatible(a, b)
    if rb_encoding_compatible(a, b) == nil
      @vm.raise_exc("Encoding::CompatibilityError", "incompatible character encodings: " + a.encoding.name + " and " + b.encoding.name)

  -> regexp_escape(arg, env)
    str = @vm.require_string(arg, env)
    out = StringBuffer()
    i = 0
    while i < str.data.size
      b = str.data.byte_at(i)
      part = str.data.slice(i, 1)
      if b >= 9 && b <= 13
        out << "\\" + "tnvfr".slice(b - 9, 1)
      else
        out << "\\" if ' #$()*+-.?[]^{|}\\'.include?(part)
        out << part
      i += 1
    RbString.new(out.to_s, str.data.ascii?() ? RB_ENC_ASCII : str.encoding)

  -> trim(str, nm, args, env)
    bang = nm.ends_with?("!")
    chomp = nm.starts_with?("chomp")
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > (chomp ? 1 : 0)
    str.check_mut! if bang
    enc = str.encoding
    data = str.data
    start = 0
    stop = data.size
    if chomp || nm.starts_with?("chop")
      sep = chomp ? (args.size == 0 ? @vm.globals["$/"] : args[0]) : nil
      cr = rb_encoded_scalar(13, enc)
      lf = rb_encoded_scalar(10, enc)
      if !chomp
        if data.ends_with?(cr + lf)
          stop -= cr.size + lf.size
        elsif stop > 0
          stop = str.byte_offset(str.char_length() - 1)
      elsif sep != nil
        separator = @vm.require_string(sep, env)
        if separator.data == "\n" || separator.data == lf
          if data.ends_with?(cr + lf)
            stop -= cr.size + lf.size
          elsif data.ends_with?(lf) || data.ends_with?(cr)
            stop -= lf.size
        elsif separator.data.size == 0
          while stop >= lf.size && data.slice(stop - lf.size, lf.size) == lf
            stop -= lf.size
            if stop >= cr.size && data.slice(stop - cr.size, cr.size) == cr
              stop -= cr.size
        else
          compatible(str, separator)
          if data.ends_with?(separator.data) && boundary?(str, stop - separator.data.size)
            stop -= separator.data.size
    else
      left = !nm.starts_with?("r")
      right = !nm.starts_with?("l")
      stop = 0 if right
      i = 0
      while i < data.size
        pair = rb_read_scalar(data, i, enc)
        cp = pair[0]
        if cp == nil
          kind = left && start == i ? "ArgumentError" : "Encoding::CompatibilityError"
          @vm.raise_exc(kind, "invalid byte sequence in " + enc.name)
        if cp == 0 || split_space?(cp)
          start = i + pair[1] if left && start == i
        else
          break if !right
          stop = i + pair[1]
        i += pair[1]
      stop = start if start == data.size
    result = data.slice(start, stop - start)
    return RbString.new(result, enc) if !bang
    return nil if result.size == data.size
    str.data = result
    str

  -> partition(str, pattern, reverse, env)
    data = str.data
    at = nil
    if pattern.is_a?(RbRegexp)
      match = pattern.match_str(data, 0, str.encoding, @vm.regexps.timeout)
      if reverse
        while match != nil
          candidate = pattern.match_str(data, match.begin_pos(0) + 1, str.encoding, @vm.regexps.timeout)
          break if candidate == nil || candidate.begin_pos(0) <= match.begin_pos(0)
          match = candidate
      env.match_cell[0] = match
      if match != nil
        at = match.byte_pos(match.begin_pos(0))
        length = match.byte_pos(match.end_pos(0)) - at
        sep = RbString.new(data.slice(at, length), str.encoding)
    else
      sep = @vm.require_string(pattern, env)
      compatible(str, sep)
      at = reverse ? data.rindex(sep.data) : data.index(sep.data)
    if at == nil
      first = reverse ? "" : data
      last = reverse ? data : ""
      return [RbString.new(first, str.encoding), RbString.new("", str.encoding), RbString.new(last, str.encoding)]
    after = at + sep.data.size
    left = RbString.new(data.slice(0, at), str.encoding)
    right = RbString.new(data.slice(after, data.size - after), str.encoding)
    return [left, sep, right]

  -> split_space?(b)
    b == 32 || (b >= 9 && b <= 13)

  # Delimiters consume a field from the limit. Captures are extra results.
  # Keep byte positions for slicing, converting regexp positions at the edge.
  -> split(str, args, blk, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
    limit = args.size > 1 ? @vm.rb_to_int(args[1], env) : 0
    @vm.raise_exc("RangeError", "integer too big to convert to int") if limit > 2147483647 || limit < -2147483648
    sep = args.size > 0 ? args[0] : nil
    if sep == nil
      sep = @vm.globals["$;"]
      @vm.builtin_warning("$; is set to non-nil value", env) if sep != nil
    pattern = sep.is_a?(RbRegexp)
    delimiter = " "
    if !pattern && sep != nil
      arg = @vm.require_string(sep, env)
      compatible(str, arg)
      @vm.raise_exc("ArgumentError", "invalid byte sequence in " + arg.encoding.name) if !rb_valid_bytes?(arg.data, arg.encoding)
      delimiter = arg.data
    data = str.data
    enc = str.encoding
    @vm.raise_exc("ArgumentError", "invalid byte sequence in " + enc.name) if !rb_valid_bytes?(data, enc)
    fields = []
    return blk == nil ? fields : str if data.size == 0
    start = 0
    count = 1
    if limit != 1 && !pattern && delimiter == " "
      while start < data.size && split_space?(data.byte_at(start))
        start += 1
      while start < data.size && (limit <= 0 || count < limit)
        pos = start
        while pos < data.size && !split_space?(data.byte_at(pos))
          pos += 1
        break if pos == data.size
        fields.push(RbString.new(data.slice(start, pos - start), enc))
        count += 1
        start = pos
        while start < data.size && split_space?(data.byte_at(start))
          start += 1
    elsif pattern && sep.source != ""
      pos = 0
      while limit <= 0 || count < limit
        md = sep.match_str(data, pos, str.encoding, @vm.regexps.timeout)
        break if md == nil
        first = md.begin_pos(0)
        last = md.end_pos(0)
        pos = first == last ? last + 1 : last
        left = md.byte_pos(first)
        next if first == last && start == left
        fields.push(RbString.new(data.slice(start, left - start), enc))
        md.captures().each ->(capture)
          fields.push(RbString.new(capture.data, enc)) if capture != nil
        start = md.byte_pos(last)
        count += 1
    else
      chars = pattern || delimiter.size == 0
      while start < data.size && (limit <= 0 || count < limit)
        pos = chars ? str.byte_offset(1, start) : data.index(delimiter, start)
        break if pos == nil
        fields.push(RbString.new(data.slice(start, pos - start), enc))
        count += 1
        start = chars ? pos : pos + delimiter.size
    fields.push(RbString.new(data.slice(start, data.size - start), enc))
    if limit == 0
      while fields.size > 0 && fields.last.data.size == 0
        fields.pop()
    return fields if blk == nil
    fields.each ->(field) @vm.call_proc(blk, [field])
    str

  -> character_sets(str, op, args, env)
    bang = op.ends_with?("!")
    translating = op.starts_with?("tr")
    counting = op == "count"
    squeezing = op.starts_with?("squeeze") || op.starts_with?("tr_s")
    if translating ? args.size != 2 : (!squeezing && args.size == 0)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    str.check_mut! if bang
    return bang ? nil : str.dup() if translating && str.data.size == 0
    enc = str.encoding
    sets = []
    dest = nil
    i = 0
    while i < args.size
      arg = @vm.require_string(args[i], env)
      compatible(str, arg)
      if translating && i == 1
        enc = rb_encoding_compatible(str, arg)
        dest = RbCharacterSet.new(@vm, arg, false)
      else
        sets.push(RbCharacterSet.new(@vm, arg, true))
      i += 1
    deleting = op.starts_with?("delete") || (translating && dest.size == 0)
    out = StringBuffer()
    last = nil
    changed = false
    count = 0
    i = 0
    data = str.data
    # CRuby uses a byte translation table for a complemented tr on
    # single-byte input, even when the last replacement is multibyte.
    byte_table = translating && !squeezing && sets[0].negative && data.ascii?()
    while i < data.size
      pair = rb_read_scalar(data, i, str.encoding)
      cp = pair[0]
      @vm.raise_exc("ArgumentError", "invalid byte sequence in " + str.encoding.name) if cp == nil
      start = i
      i += pair[1]
      j = 0
      index = 0
      while j < sets.size
        index = sets[j].index(cp)
        break if index == nil
        j += 1
      if counting
        count += 1 if index != nil
        next
      if index == nil
        last = nil
        out << data.slice(start, i - start)
        next
      if deleting
        changed = true
        next
      if translating
        changed = true
        cp = dest.replacement(index)
      if squeezing && cp == last
        changed = true
        next
      last = cp
      if translating
        piece = byte_table ? rb_byte_string(cp & 255) : rb_encoded_scalar(cp, enc)
        @vm.raise_exc("ArgumentError", "invalid codepoint in " + enc.name) if piece == nil
        out << piece
      else
        out << data.slice(start, i - start)
    return count if counting
    return RbString.new(out.to_s, enc) if !bang
    return nil if !changed
    str.data = out.to_s
    str.encoding = enc
    str

  -> boundary?(str, offset)
    return true if offset == 0 || offset == str.data.size || str.single_byte?()
    i = 0
    while i < offset
      i += rb_char_width(str.data, i, str.encoding)
    i == offset


  -> check_boundary(str, offset)
    if !boundary?(str, offset)
      @vm.raise_exc("IndexError", "offset " + offset.to_s + " does not land on character boundary")

  -> search(str, name, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > (name == "include?" ? 1 : 2)
    bytes = name == "byteindex" || name == "byterindex"
    reverse = name == "rindex" || name == "byterindex"
    limit = bytes ? str.data.size : str.char_length()
    pattern = args[0]
    regexp = pattern.is_a?(RbRegexp) && name != "include?"
    from = args.size == 2 ? @vm.rb_to_long(args[1], env) : (reverse ? limit : 0)
    from += limit if from < 0
    if from < 0 || (!reverse && from > limit)
      env.match_cell[0] = nil if regexp
      return nil
    from = limit if from > limit
    offset = bytes ? from : str.byte_offset(from)
    check_boundary(str, offset) if bytes
    if regexp
      start = bytes ? RbString.new(str.data.slice(0, offset), str.encoding).char_length() : from
      match = nil
      if reverse
        pos = 0
        while pos <= start
          candidate = pattern.match_str(str.data, pos, str.encoding, @vm.regexps.timeout, start)
          break if candidate == nil || candidate.begin_pos(0) > start
          match = candidate
          pos = candidate.begin_pos(0) + 1
      else
        match = pattern.match_str(str.data, start, str.encoding, @vm.regexps.timeout)
      env.match_cell[0] = match
      return nil if match == nil
      return bytes ? match.byte_pos(match.begin_pos(0)) : match.begin_pos(0)
    needle = @vm.require_string(pattern, env)
    compatible(str, needle)
    return from if needle.data.size == 0
    return nil if !rb_valid_bytes?(needle.data, needle.encoding)
    # A byte sequence can also occur in the middle of a multibyte
    # character. Advance to the next character before trying again.
    pos = reverse ? 0 : offset
    found = nil
    while pos + needle.data.size <= str.data.size
      at = str.data.index(needle.data, pos)
      break if at == nil || (reverse && at > offset)
      if boundary?(str, at)
        found = at
        break if !reverse
      pos = at + 1
    return found if found == nil || bytes || str.single_byte?()
    RbString.new(str.data.slice(0, found), str.encoding).char_length()

  -> span(str, args, n, env)
    if n == 1 && !args[0].is_a?(RbRange)
      @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(args[0]).name + " (expected Range)")
    result = @vm.string_span(str, args, n, true, true, env)
    check_boundary(str, result[0])
    check_boundary(str, result[1])
    result

  -> splice(str, name, args, env)
    if name == "insert"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 2
      pos = @vm.rb_to_long(args[0], env)
      sub = @vm.require_string(args[1], env)
      pos += str.char_length() + 1 if pos < 0
      @vm.raise_exc("IndexError", "index out of string") if pos < 0
      dest = @vm.string_span(str, [pos, 0], 2, false, true, env)
    else
      if args.size != 2 && args.size != 3 && args.size != 5
        @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 2, 3, or 5)")
      n = args.size == 2 || (args.size == 3 && args[0].is_a?(RbRange)) ? 1 : 2
      dest = span(str, args, n, env)
      sub = @vm.require_string(args[n], env)
      if args.size > n + 1
        source = span(sub, args.slice(n + 1, n), n, env)
        sub = RbString.new(sub.data.slice(source[0], source[1] - source[0]), sub.encoding)
    str.check_mut!
    compatible(str, sub)
    enc = rb_encoding_compatible(str, sub)
    str.data = str.data.slice(0, dest[0]) + sub.data + str.data.slice(dest[1], str.data.size - dest[1])
    str.encoding = enc
    str

  -> scan(str, args, blk, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    rx = args[0]
    if !rx.is_a?(RbRegexp)
      literal = @vm.require_string(rx, env)
      compatible(str, literal)
      rx = RbRegexp.new(regexp_escape(literal, env).data, "", literal.encoding)
    out = []
    pos = 0
    last = nil
    original = str.data
    length = str.char_length()
    while pos <= length
      md = rx.match_str(original, pos, str.encoding, @vm.regexps.timeout)
      break if md == nil
      last = md
      captures = md.captures()
      value = captures.size > 0 ? captures : md.get_group(0)
      env.match_cell[0] = md
      if blk == nil
        out.push(value)
      else
        @vm.call_proc(blk, [value])
        @vm.raise_exc("RuntimeError", "string modified") if str.data != original
      pos = md.end_pos(0)
      pos += 1 if pos == md.begin_pos(0)
    env.match_cell[0] = last
    blk == nil ? out : str

  -> graphemes(str, name, block)
    if name == "each_grapheme_cluster" && block == nil
      en = RbEnumerator.new(nil, str, name, [])
      en.size_arg = str.char_length()
      return en
    enc = str.encoding
    result = []
    if enc == RB_ENC_UTF8 || enc.name.starts_with?("UTF-16") || enc.name.starts_with?("UTF-32")
      data = rb_transcode(@vm, str.data, enc, RB_ENC_UTF8, RB_EMPTY_KW)
      data.each_grapheme ->(cluster)
        item = RbString.new(rb_transcode(@vm, cluster, RB_ENC_UTF8, enc, RB_EMPTY_KW), enc)
        if block == nil
          result.push(item)
        else
          @vm.call_proc(block, [item])
    else
      return @vm.call_method(str, "chars", [], RB_EMPTY_KW, block, nil)
    block == nil ? result : str

  -> normalize(str, name, args)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    form = args.size == 0 ? "nfc" : rb_to_s(args[0])
    if (args.size > 0 && !args[0].is_a?(RbSym)) || !["nfc", "nfd", "nfkc", "nfkd"].include?(form)
      @vm.raise_exc("ArgumentError", "Invalid normalization form " + form)
    enc = str.encoding
    if enc != RB_ENC_ASCII && enc != RB_ENC_UTF8 && !enc.name.starts_with?("UTF-16") && !enc.name.starts_with?("UTF-32")
      @vm.raise_exc("Encoding::CompatibilityError", "Unicode Normalization not appropriate for " + enc.name)
    text = rb_transcode(@vm, str.data, enc, RB_ENC_UTF8, RB_EMPTY_KW)
    normalized = Unicode.normalize(text, form)
    return normalized == text if name == "unicode_normalized?"
    data = rb_transcode(@vm, normalized, RB_ENC_UTF8, enc, RB_EMPTY_KW)
    if name == "unicode_normalize!"
      str.check_mut!
      str.data = data
      return str
    RbString.new(data, enc)


  -> lines(str, name, args, kw, block, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    if name == "each_line" && block == nil
      en = RbEnumerator.new(nil, str, name, args)
      en.enum_kw = kw
      return en
    sep = args.size == 0 ? @vm.globals["$/"] : args[0]
    sep = @vm.require_string(sep, env) if sep != nil
    compatible(str, sep) if sep != nil
    paragraph = sep != nil && sep.data.size == 0
    delimiter = paragraph ? "\n\n" : (sep == nil ? nil : sep.data)
    chomp = rb_truthy?(kw["chomp"])
    data = str.data
    out = []
    pos = 0
    while pos < data.size
      idx = delimiter == nil ? nil : data.index(delimiter, pos)
      stop = idx == nil ? data.size : idx + delimiter.size
      last = stop
      if chomp && idx != nil
        last = idx
        last -= 1 if delimiter == "\n" && last > pos && data.byte_at(last - 1) == 13
      value = RbString.new(data.slice(pos, last - pos), str.encoding)
      if block == nil
        out.push(value)
      else
        @vm.call_proc(block, [value])
      pos = stop
      if paragraph
        while pos < data.size && data.byte_at(pos) == 10
          pos += 1
    block == nil ? out : str

  -> upto(str, args, block, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || args.size > 2
    return RbEnumerator.new(nil, str, "upto", args) if block == nil
    last = @vm.require_string(args[0], env)
    compatible(str, last)
    excl = args.size == 2 && rb_truthy?(args[1])
    begin_text = str.data
    finish = last.data
    if begin_text.size == 1 && finish.size == 1 && begin_text.ascii?() && finish.ascii?()
      code = begin_text.byte_at(0)
      end_code = finish.byte_at(0)
      while code < end_code || (!excl && code == end_code)
        @vm.call_proc(block, [RbString.new(rb_byte_string(code), RB_ENC_ASCII)])
        code += 1
    elsif begin_text.size > 0 && finish.size > 0 && rb_digits_end(begin_text, 0, 10) == begin_text.size && rb_digits_end(finish, 0, 10) == finish.size && !begin_text.include?("_") && !finish.include?("_")
      n = rb_parse_int(begin_text, 10)
      final = rb_parse_int(finish, 10)
      while n < final || (!excl && n == final)
        @vm.call_proc(block, [RbString.new(n.to_s.lpad(begin_text.size, "0"), RB_ENC_ASCII)])
        n += 1
    elsif begin_text <= finish
      cur = RbString.new(begin_text, str.encoding)
      sentinel = @vm.rb_string_succ(last)
      while cur.data != sentinel && cur.data.size <= finish.size
        break if excl && cur.data == finish
        next_text = @vm.rb_string_succ(cur)
        done = cur.data == finish || next_text == cur.data || next_text.size == 0
        @vm.call_proc(block, [cur])
        break if done
        cur = RbString.new(next_text, str.encoding)
    str


  # Decode only the literal grammar emitted by String#dump. In particular,
  # interpolation and an encoding suffix never execute Ruby source.
  -> undump(str)
    s = str.data
    enc = str.encoding
    @vm.raise_exc("Encoding::CompatibilityError", "ASCII incompatible encoding: " + enc.name) if !enc.ascii_compatible?()
    @vm.raise_exc("RuntimeError", "string contains null byte") if s.include?(rb_byte_string(0))
    @vm.raise_exc("RuntimeError", "non-ASCII character detected") if !s.ascii?()
    @vm.raise_exc("RuntimeError", "invalid dumped string") if s.size == 0 || s.byte_at(0) != 34
    out = StringBuffer()
    i = 1
    high_byte = false
    unicode = false
    while i < s.size
      b = s.byte_at(i)
      i += 1
      if b == 34
        if i < s.size
          suffix = s.slice(i, s.size - i)
          m = Regex.new('\A(?:\.dup)?\.force_encoding\("([a-zA-Z0-9_.-]+)"\)\z').match_data(suffix)
          @vm.raise_exc("RuntimeError", "invalid dumped string") if unicode || m == nil
          begin
            enc = @vm.encodings.lookup(m[1])
          rescue sig
            @vm.raise_exc("RuntimeError", "dumped string has unknown encoding name")
        return RbString.new(out.to_s, enc)
      if b != 92
        out << rb_byte_string(b)
        next
      break if i >= s.size
      escape = s.byte_at(i)
      i += 1
      case escape
      when 97 then out << rb_byte_string(7)
      when 98 then out << rb_byte_string(8)
      when 116 then out << rb_byte_string(9)
      when 110 then out << rb_byte_string(10)
      when 118 then out << rb_byte_string(11)
      when 102 then out << rb_byte_string(12)
      when 114 then out << rb_byte_string(13)
      when 101 then out << rb_byte_string(27)
      when 34, 92, 35 then out << rb_byte_string(escape)
      when 120, 117
        is_unicode = escape == 117
        brace = is_unicode && i < s.size && s.byte_at(i) == 123
        i += 1 if brace
        size = is_unicode ? 4 : 2
        while true
          if brace
            while i < s.size && rb_number_space?(s.byte_at(i))
              i += 1
          n = 0
          begin_at = i
          while i < s.size && (brace || i - begin_at < size)
            digit = rb_digit_value(s.byte_at(i))
            break if digit >= 16
            n = n * 16 + digit
            i += 1
          if i == begin_at || (!brace && i - begin_at != size) || (brace && i - begin_at > 6)
            @vm.raise_exc("RuntimeError", is_unicode ? "invalid Unicode escape" : "invalid hex escape")
          high_byte = true if !is_unicode && n >= 128
          unicode = true if is_unicode
          @vm.raise_exc("RuntimeError", "hex escape and Unicode escape are mixed") if high_byte && unicode
          if is_unicode
            enc = RB_ENC_UTF8
            bytes = rb_encoded_scalar(n, enc)
            @vm.raise_exc("RuntimeError", "invalid Unicode codepoint") if bytes == nil
            out << bytes
          else
            out << rb_byte_string(n)
          break if !brace
          if i < s.size && s.byte_at(i) == 125
            i += 1
            break
          @vm.raise_exc("RuntimeError", "invalid Unicode escape") if i >= s.size || !rb_number_space?(s.byte_at(i))
      else
        out << rb_byte_string(92)
        out << rb_byte_string(escape)
    @vm.raise_exc("RuntimeError", "unterminated dumped string")

  -> crypt(str, salt)
    if salt.data.size < 2 || salt.data.include?(rb_byte_string(0)) || str.data.include?(rb_byte_string(0))
      @vm.raise_exc("ArgumentError", "invalid string or salt")
    @crypt = rb_crypt_address() if @crypt == nil && rb_native_posix?()
    @vm.raise_exc("NotImplementedError", "crypt is unavailable on this host") if @crypt == nil || @crypt == 0
    result = rb_crypt_copy(@crypt, wvalue_bits(str.data), wvalue_bits(salt.data))
    @vm.raise_exc("Errno::EINVAL", "Invalid argument - crypt") if result == 0
    text = wvalue_from_bits(result)
    @vm.raise_exc("Errno::EINVAL", "Invalid argument - crypt") if text == "*0" || text == "*1"
    RbString.new(text, RB_ENC_BINARY)

  -> first_char(str, ord)
    if str.data.size == 0
      @vm.raise_exc("ArgumentError", "empty string") if ord
      return RbString.new("", str.encoding)
    width = rb_char_width(str.data, 0, str.encoding)
    bytes = str.data.slice(0, width)
    return RbString.new(bytes, str.encoding) if !ord
    if !rb_valid_bytes?(bytes, str.encoding)
      @vm.raise_exc("ArgumentError", "invalid byte sequence in " + str.encoding.name)
    if str.encoding == RB_ENC_UTF8 || !str.encoding.ascii_compatible?()
      return rb_read_scalar(str.data, 0, str.encoding)[0]
    value = 0
    i = 0
    while i < width
      value = value * 256 + bytes.byte_at(i)
      i += 1
    value

  -> pad(out, pad, n)
    width = pad.char_length()
    while n >= width
      out << pad.data
      n -= width
    out << pad.data.slice(0, pad.byte_offset(n)) if n > 0

  -> affix(str, name, args, env)
    prefix = name == "start_with?" || name.starts_with?("delete_prefix")
    remove = name.starts_with?("delete_")
    bang = name.ends_with?("!")
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if remove && args.size != 1
    str.check_mut! if bang
    data = str.data
    i = 0
    while i < args.size
      arg = args[i]
      i += 1
      if name == "start_with?" && arg.is_a?(RbRegexp)
        md = arg.match_str(data, 0, str.encoding, @vm.regexps.timeout)
        env.match_cell[0] = md != nil && md.begin_pos(0) == 0 ? md : nil
        return true if env.match_cell[0] != nil
        next
      part = @vm.require_string(arg, env)
      compatible(str, part)
      piece = part.data
      next if remove && piece.size == 0
      next if prefix ? !data.starts_with?(piece) : !data.ends_with?(piece)
      split = prefix ? piece.size : data.size - piece.size
      next if !boundary?(str, split)
      return true if !remove
      changed = data.slice(prefix ? split : 0, data.size - piece.size)
      return RbString.new(changed, str.encoding) if !bang
      str.data = changed
      return str
    return false if !remove
    bang ? nil : RbString.new(data, str.encoding)

  -> cmp(str, arg, fold, env)
    if !arg.is_a?(RbString)
      return nil if @vm.lookup_method_on(arg, "to_str") == nil
      arg = @vm.require_string(arg, env)
    return nil if rb_encoding_compatible(str, arg) == nil
    if fold
      return map(str, "fold", false, false) == map(arg, "fold", false, false)
    a = str.data.downcase
    b = arg.data.downcase
    a == b ? 0 : (a < b ? -1 : 1)

  -> change(str, name, args)
    bang = name.ends_with?("!")
    op = bang ? name.slice(0, name.size - 1) : name
    str.check_mut! if bang
    ascii = false; turkic = false; lithuanian = false
    args.each ->(arg)
      @vm.raise_exc("ArgumentError", "invalid option") if !arg.is_a?(RbSym)
      if arg.name == "ascii" && args.size == 1
        ascii = true
      elsif arg.name == "fold" && op == "downcase" && args.size == 1
        op = "fold"
      elsif arg.name == "turkic" && !turkic
        turkic = true
      elsif arg.name == "lithuanian" && !lithuanian
        lithuanian = true
      else
        @vm.raise_exc("ArgumentError", "invalid option")
    result = map(str, op, ascii, turkic)
    return RbString.new(result, str.encoding) if !bang
    return nil if result == str.data
    str.data = result
    str

  -> map(str, op, ascii, turkic)
    data = str.data
    enc = str.encoding
    ascii = true if enc == RB_ENC_BINARY
    if !turkic && (data.ascii?() || ascii) && enc.ascii_compatible?()
      return data.upcase if op == "upcase"
      return data.downcase if op == "downcase" || op == "fold"
    out = StringBuffer()
    i = 0
    while i < data.size
      pair = rb_read_scalar(data, i, enc)
      cp = pair[0]
      if cp == nil
        @vm.raise_exc("ArgumentError", "invalid byte sequence in " + enc.name)
      part = data.slice(i, pair[1])
      how = op == "capitalize" ? (i == 0 ? "title" : "downcase") : op
      i += pair[1]
      if (ascii && cp >= 128) || (cp < 128 && (cp < 65 || cp > 122 || (cp > 90 && cp < 97)))
        out << part
        next
      if how == "swapcase"
        how = Codepoint.new(cp).uppercase?() ? "downcase" : "upcase"
      if how == "upcase" || how == "title"
        if turkic && cp == 105
          text = "İ"
        else
          text = how == "title" ? Unicode.__full_titlecase_cp(cp) : Unicode.__full_upcase_cp(cp)
      elsif cp == 0x2126 || cp == 0x212A || cp == 0x212B
        # Canonically equivalent uppercase symbols have case deltas too
        # large for a packed Codepoint.
        text = cp == 0x2126 ? "ω" : (cp == 0x212A ? "k" : "å")
      elsif how == "fold"
        text = Unicode.__full_casefold_cp(cp)
      elsif turkic && cp == 73
        text = "ı"
      elsif cp == 304
        text = turkic ? "i" : "i\u0307"
      else
        text = Codepoint.new(cp).downcase().to_s()
      if enc != RB_ENC_UTF8 && (!enc.ascii_compatible?() || !text.ascii?())
        text = rb_transcode(@vm, text, RB_ENC_UTF8, enc, RB_EMPTY_KW)
      out << text
    out.to_s

  -> repeat(str, times, env)
    count = @vm.rb_to_long(times, env)
    @vm.raise_exc("ArgumentError", "negative argument") if count < 0
    return RbString.new("", str.encoding) if str.data.size == 0 || count == 0
    if count > 0x7fffffffffffffff / str.data.size
      @vm.raise_exc("ArgumentError", "argument too big")
    buffer = StringBuffer()
    piece = str.data
    while count > 0
      buffer << piece if (count & 1) == 1
      count >>= 1
      piece = piece + piece if count > 0
    RbString.new(buffer.to_s, str.encoding)

# Ruby's String#count, delete, squeeze, tr and tr_s share set syntax.
# Keep ranges as intervals. A short pattern may denote all Unicode scalars.
+ RbCharacterSet
  ro :size, :negative

  -> new(vm, text, complement)
    codes = []
    i = 0
    while i < text.data.size
      pair = rb_read_scalar(text.data, i, text.encoding)
      vm.raise_exc("ArgumentError", "invalid byte sequence in " + text.encoding.name) if pair[0] == nil
      codes.push(pair[0])
      i += pair[1]
    @negative = complement && codes.size > 1 && codes[0] == 94
    @ranges = []
    @size = 0
    i = @negative ? 1 : 0
    while i < codes.size
      i += 1 if codes[i] == 92 && i + 1 < codes.size
      first = codes[i]
      last = first
      i += 1
      if i + 1 < codes.size && codes[i] == 45
        last = codes[i + 1]
        i += 2
        if last < first
          vm.raise_exc("ArgumentError", "invalid range in string transliteration")
      @ranges.push([first, last, @size])
      @size += last - first + 1

  # The final mention wins in tr. Negation selects the last replacement.
  -> index(cp)
    i = @ranges.size
    while i > 0
      i -= 1
      span = @ranges[i]
      if cp >= span[0] && cp <= span[1]
        return @negative ? nil : span[2] + cp - span[0]
    @negative ? -1 : nil

  -> replacement(index)
    last = @ranges[@ranges.size - 1]
    return last[1] if index < 0 || index >= @size
    i = @ranges.size
    while i > 0
      i -= 1
      span = @ranges[i]
      return span[0] + index - span[2] if index >= span[2]
    nil

# Literal patterns must also populate $~. Search for the original bytes,
# including binary strings that are not valid input to the host regexp engine.
+ RbLiteralMatch
  -> new(@text, @start, @stop)

  -> [](i)
    i == 0 ? @text : nil

  -> offset(i)
    i == 0 ? [@start, @stop] : nil

  -> begin_offset(i)
    i == 0 ? @start : nil

  -> end_offset(i)
    i == 0 ? @stop : nil

  -> size
    1

+ RbSubstitution
  -> new(@vm, @text, @str, @name, @env)
    @bang = @name.ends_with?("!")
    @all = @name.starts_with?("g")
    @source = @str.data
    @encoding = @str.encoding
    @literal = nil
    @regex = nil
    @replacement = nil
    @table = nil
    @out = StringBuffer()
    @sample = RbString.new("", @encoding)

  # Keep a representative chunk for encoding negotiation to avoid repeatedly
  # flattening the output. Only non-ASCII bytes left in the result constrain it.
  -> append(chunk)
    return nil if chunk.data.size == 0
    enc = rb_encoding_compatible(@sample, chunk)
    if enc == nil
      @vm.raise_exc("Encoding::CompatibilityError", "incompatible character encodings: " + @sample.encoding.name + " and " + chunk.encoding.name)
    if @sample.data.size == 0 || enc != @sample.encoding || (@sample.data.ascii?() && !chunk.data.ascii?())
      @sample = RbString.new(chunk.data, enc)
    @out << chunk.data

  -> copy(start, stop)
    append(RbString.new(@source.slice(start, stop - start), @encoding)) if start < stop

  -> expand(md)
    data = @replacement.data
    return append(@replacement) if !data.include?("\\")
    start = 0
    cursor = 0
    while cursor + 1 < data.size
      b = data.byte_at(cursor)
      cursor += 1
      next if b != 92
      code = data.byte_at(cursor)
      value = nil
      stop = cursor + 1
      if code >= 48 && code <= 57
        if code == 48 || md.regexp.named_groups.size == 0
          value = md.get_group(code - 48)
      elsif code == 38
        value = md.get_group(0)
      elsif code == 92
        value = RbString.new("\\", @replacement.encoding)
      elsif code == 96
        value = md.pre_match()
      elsif code == 39
        value = md.post_match()
      elsif code == 43
        groups = md.captures()
        while groups.size > 0 && value == nil
          value = groups.pop()
      elsif code == 107 && stop < data.size && data.byte_at(stop) == 60
        close = data.index(">", stop + 1)
        @vm.raise_exc("RuntimeError", "invalid group name reference format") if close == nil
        key = data.slice(stop + 1, close - stop - 1)
        @vm.raise_exc("IndexError", "undefined group name reference: " + key) if !md.regexp.named_groups.has_key?(key)
        value = md.get_group(key)
        stop = close + 1
      else
        cursor += 1
        next
      append(RbString.new(data.slice(start, cursor - 1 - start), @replacement.encoding)) if start < cursor - 1
      append(value) if value != nil
      start = stop
      cursor = stop
    append(RbString.new(data.slice(start, data.size - start), @replacement.encoding)) if start < data.size

  -> find(pos, chars)
    return @regex.match_str(@source, chars, @encoding, @vm.regexps.timeout) if @literal == nil
    at = @literal.data.size == 0 ? pos : @source.index(@literal.data, pos)
    return nil if at == nil
    start = chars + RbString.new(@source.slice(pos, at - pos), @encoding).char_length()
    info = RbLiteralMatch.new(@literal.data, start, start + @literal.char_length())
    RbMatchData.new(@regex, @source, info, @encoding)

  -> replace(md, block)
    return expand(md) if @replacement != nil
    key = md.get_group(0)
    if @table != nil
      value = @vm.call_method(@table, "[]", [key], RB_EMPTY_KW, nil, @env)
    else
      value = @vm.call_proc(block, [key])
    if !value.is_a?(RbString)
      converted = @vm.call_method(value, "to_s", [], RB_EMPTY_KW, nil, @env)
      value = converted.is_a?(RbString) ? converted : RbString.new(rb_to_s(value))
    if (@all || @bang) && @str.data != @source
      @vm.raise_exc("RuntimeError", "string modified")
    append(value)

  -> run(args, block)
    if args.size == 1 && block == nil && @all
      return RbEnumerator.new(nil, @str, @name, args)
    if args.size == 0 || args.size > 2 || (args.size == 1 && block == nil)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    @str.check_mut! if @bang
    if args.size == 2
      @table = @vm.try_hash(args[1], @env)
      @replacement = @vm.require_string(args[1], @env) if @table == nil
    if args[0].is_a?(RbRegexp)
      @regex = args[0]
      if !rb_valid_bytes?(@source, @encoding)
        @vm.raise_exc("ArgumentError", "invalid byte sequence in " + @encoding.name)
    else
      @literal = @vm.require_string(args[0], @env)
      @text.compatible(@str, @literal)
      @regex = RbRegexp.new(@text.regexp_escape(@literal, @env).data, "", @literal.encoding)
    pos = 0
    chars = 0
    last = nil
    while pos <= @source.size
      md = find(pos, chars)
      break if md == nil
      last = md
      @env.match_cell[0] = md
      start = md.begin_pos(0)
      stop = md.end_pos(0)
      before = @str.byte_offset(start - chars, pos)
      after = @str.byte_offset(stop - start, before)
      copy(pos, before)
      replace(md, block)
      chars = stop
      pos = after
      break if !@all || pos >= @source.size && start == stop
      if start == stop
        pos += rb_char_width(@source, pos, @encoding)
        chars += 1
        copy(after, pos)
    @env.match_cell[0] = last
    return @bang ? nil : RbString.new(@source, @encoding) if last == nil
    copy(pos, @source.size)
    return RbString.new(@out.to_s, @sample.encoding) if !@bang
    @str.check_mut!
    @str.data = @out.to_s
    @str.encoding = @sample.encoding
    @str
