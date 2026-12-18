# Keep the original pattern for source/inspect. Escape sequences can fix
# its encoding even if the pattern string itself contains only ASCII.
+ RbRegexpSource
  ro :error, :encoding, :backrefs, :comments, :extended_classes

  -> new(@data, flags, enc)
    @error = nil
    @backrefs = false
    @extended_classes = false
    @comments = {}
    @encoding = @data.ascii?() && enc.ascii_compatible?() ? RB_ENC_ASCII : enc
    if flags.include?("u")
      @encoding = RB_ENC_UTF8
    elsif flags.include?("s") || flags.include?("e")
      desired = flags.include?("s") ? "Windows-31J" : "EUC-JP"
      RB_ENCODINGS.each ->(item) @encoding = item if item.name == desired
    @i = 0
    @extended = flags.include?("x")
    if enc.ascii_compatible?() && (@data.include?("(") || @data.include?(")") || @data.include?("\\") || @data.include?('['))
      scan(flags.include?("n") ? RB_ENC_BINARY : enc)

  -> peek
    @i < @data.size ? @data.byte_at(@i) : -1

  -> hex(count)
    value = 0
    pos = @i
    while @i - pos < count
      b = peek()
      if b >= 48 && b <= 57
        digit = b - 48
      elsif b >= 65 && b <= 70
        digit = b - 55
      elsif b >= 97 && b <= 102
        digit = b - 87
      else
        break
      value = value * 16 + digit
      @i += 1
    @i == pos ? -1 : value

  -> unicode_list
    @i += 1
    found = false
    while @i < @data.size
      while peek() == 32 || peek() == 9
        @i += 1
      if peek() == 125 && found
        @i += 1
        return nil
      scalar = hex(8)
      break if scalar < 0
      if scalar > 1114111 || (scalar >= 55296 && scalar <= 57343)
        @error = "invalid Unicode range"
        return nil
      @encoding = RB_ENC_UTF8 if scalar > 127
      found = true
      break if peek() != 32 && peek() != 9 && peek() != 125
    @error = "invalid Unicode list"

  -> scan(enc)
    inside = false
    modes = []
    while @i < @data.size && @error == nil
      start = @i
      b = peek()
      @i += 1
      if !inside && b == 35 && @extended
        while @i < @data.size && peek() != 10
          @i += 1
        @comments[start] = @i
      elsif !inside && b == 40
        # A group comment terminates at the next unescaped ')', even in
        # extended mode. Its contents cannot open new capture groups.
        if peek() == 63 && @i + 1 < @data.size && @data.byte_at(@i + 1) == 35
          @i += 2
          while @i < @data.size && peek() != 41
            @i += 1 if peek() == 92
            @i += 1
          @error = "end pattern in group comment" if peek() != 41
          @i += 1
          @comments[start] = @i
          next
        modes.push(@extended)
        if peek() == 63 && @i + 2 < @data.size && @data.byte_at(@i + 1) == 60
          initial = @data.byte_at(@i + 2)
          @error = "invalid group name" if initial == 45 || (initial >= 48 && initial <= 57)
        elsif peek() == 63
          pos = @i + 1
          enabled = true
          while pos < @data.size
            opt = @data.byte_at(pos)
            break if opt != 45 && opt != 105 && opt != 109 && opt != 120 && opt != 97 && opt != 100 && opt != 117
            @extended_classes = true if opt == 97 || opt == 100 || opt == 117
            enabled = false if opt == 45
            @extended = enabled if opt == 120
            pos += 1
          if pos > @i + 1 && pos < @data.size && @data.byte_at(pos) == 41
            modes.pop()
            @i = pos + 1
      elsif !inside && b == 41
        if modes.empty?()
          @error = "unmatched close parenthesis"
        else
          @extended = modes.pop()
      elsif inside && b == 38 && peek() == 38
        @extended_classes = true
      elsif b == 91
        inside = true
      elsif b == 93
        inside = false
      elsif b == 92
        code = peek()
        @i += 1
        if code < 0
          @error = "too short escape sequence"
        elsif code == 99 || ((code == 67 || code == 77) && peek() == 45)
          @i += 1 if code != 99
          @error = "too short control escape" if @i >= @data.size
          @i += 1
        elsif code == 120
          byte = hex(2)
          @error = "invalid hex escape" if byte < 0
          @encoding = enc if byte > 127
        elsif code == 117
          if peek() == 123
            unicode_list()
          else
            start = @i
            scalar = hex(4)
            @error = "invalid Unicode escape" if @i - start != 4
            @encoding = RB_ENC_UTF8 if scalar > 127
        elsif !inside && ((code >= 49 && code <= 57) || code == 107 || code == 103)
          @backrefs = true
    @error = "end pattern with unmatched parenthesis" if modes.size > 0 && @error == nil
    @error = "premature end of char-class" if inside && @error == nil

# Translate class intersections to assertions followed by one consuming
# atom. Non-capturing groups keep the capture indices and quantifier scope
# of the source. Extended class modes are lexical and end at group close.
+ RbCharacterSets
  ASCII = {"alpha" => "a-zA-Z", "alnum" => "a-zA-Z0-9", "ascii" => "\\x00-\\x7f", "blank" => "\\t ",
           "cntrl" => "\\x00-\\x1f\\x7f", "digit" => "0-9", "graph" => "!-~", "lower" => "a-z",
           "print" => " -~", "punct" => "!-/:-@\\x5b-\\x60{-~", "space" => "\\x09-\\x0d ",
           "upper" => "A-Z", "word" => "a-zA-Z0-9_", "xdigit" => "a-fA-F0-9"}
  UNICODE = {"w" => "word", "s" => "space", "d" => "digit"}

  -> new(@pattern)
    @i = 0
    @mode = "d"

  -> peek
    @i >= @pattern.size ? -1 : @pattern.byte_at(@i)

  -> escape(inside)
    ch = @pattern.slice(@i, 1)
    @i += 1
    if @mode == "u"
      name = UNICODE[ch.downcase()]
      if name != nil
        atom = "\[:" + (ch == ch.downcase() ? "" : "^") + name + ":]"
        return inside ? atom : "\[" + atom + "]"
    "\\" + ch

  -> union(parts)
    raise "empty char-class" if parts.empty?()
    parts.size == 1 ? parts[0] : "(?:" + parts.join("|") + ")"

  -> character_class
    negate = peek() == 94
    @i += 1 if negate
    raw = ""
    choices = []
    tests = ""
    while @i < @pattern.size
      b = peek()
      @i += 1
      if b == 92
        raw += escape(true)
      elsif b == 91 && peek() == 58
        finish = @pattern.index(':]', @i + 1)
        raise "invalid POSIX bracket type" if finish == nil
        name = @pattern.slice(@i + 1, finish - @i - 1)
        positive = !name.starts_with?("^")
        plain = positive ? name : name.slice(1, name.size - 1)
        if @mode == "a" && ASCII.has_key?(plain)
          if positive
            raw += ASCII[plain]
          else
            choices.push("\[^" + ASCII[plain] + "]")
        else
          raw += "\[:" + name + ":]"
        @i = finish + 2
      elsif b == 91
        choices.push(character_class())
      elsif (b == 38 && peek() == 38) || b == 93
        choices.push("\[" + raw + "]") if raw != ""
        predicate = union(choices)
        if b == 93
          body = tests + predicate
          return "(?:(?!" + body + ")(?m:.))" if negate
          return tests == "" ? predicate : "(?:" + body + ")"
        @i += 1
        tests += "(?=" + predicate + ")"
        choices = []
        raw = ""
      else
        raw += @pattern.slice(@i - 1, 1)
    raise "premature end of char-class"

  -> translate
    out = StringBuffer()
    stack = []
    while @i < @pattern.size
      b = peek()
      @i += 1
      if b == 92
        out << escape(false)
      elsif b == 91
        out << character_class()
      elsif b == 40
        saved = @mode
        if peek() == 63
          pos = @i + 1
          options = ""
          while pos < @pattern.size
            option = @pattern.slice(pos, 1)
            if "adu".include?(option)
              @mode = option
            elsif "imx-".include?(option)
              options += option
            else
              break
            pos += 1
          if pos > @i + 1 && pos < @pattern.size
            if @pattern.byte_at(pos) == 41
              out << "(?" + options + ")" if options != ""
              @i = pos + 1
              next
            if @pattern.byte_at(pos) == 58
              out << "(?" + options + ":"
              @i = pos + 1
              stack.push(saved)
              next
        stack.push(saved)
        out << "("
      else
        @mode = stack.pop() if b == 41 && !stack.empty?()
        out << @pattern.slice(@i - 1, 1)
    out.to_s

-> rb_regexp_flags(flags, enabled)
  out = ""
  (["m", "i", "x"]).each ->(c)
    out += c if flags.include?(c) == enabled
  out

-> rb_regexp_slashes(data)
  return data if !data.include?("/")
  escaped = false
  out = StringBuffer()
  i = 0
  while i < data.size
    b = data.byte_at(i)
    out << "\\" if b == 47 && !escaped
    out << data.slice(i, 1)
    escaped = b == 92 && !escaped
    i += 1
  out.to_s

# Strip one enclosing option group, never the first group of a sequence.
-> rb_regexp_string(source, flags)
  on_flags = rb_regexp_flags(flags, true)
  if source.starts_with?("(?") && source.ends_with?(")")
    i = 2
    remove = false
    while i < source.size
      c = source.slice(i, 1)
      if c == "-"
        remove = true
      elsif !"mix".include?(c)
        break
      i += 1
    if source.byte_at(i) == 58
      pos = i + 1
      depth = 0
      inside = false
      while pos < source.size - 1
        b = source.byte_at(pos)
        if b == 92
          pos += 1
        elsif b == 91
          inside = true
        elsif b == 93
          inside = false
        elsif !inside && b == 40
          depth += 1
        elsif !inside && b == 41
          depth -= 1
          break if depth < 0
        pos += 1
      if depth == 0
        parts = source.slice(2, i - 2).split("-")
        on_flags += parts[0] if parts.size > 0
        if remove && parts.size > 1
          parts[1].chars.each ->(c) on_flags = on_flags.gsub(c, "")
        source = source.slice(i + 1, source.size - i - 2)
  disabled = rb_regexp_flags(on_flags, false)
  "(?" + rb_regexp_flags(on_flags, true) + (disabled == "" ? "" : "-" + disabled) + ":" + rb_regexp_slashes(source) + ")"

+ RbRegexpMethods
  ro :timeout

  -> new(@vm, @text, @klass)
    @timeout = nil
    init = ->(obj, args, kw, blk)
      initialize_rx(obj, args, kw, @vm.top_env)
    @klass.methods["initialize"] = RbMethod.new("initialize", [[:splat, nil]], nil, nil, @klass, init)

  -> validate_timeout(value)
    return nil if value == nil
    if !value.is_a?(Float) && !value.is_a?(Integer)
      @vm.raise_exc("TypeError", "no implicit conversion into Float")
    seconds = value.to_f
    @vm.raise_exc("ArgumentError", "invalid timeout") if seconds <= ~0.0 || seconds != seconds
    seconds

  -> build(owner, args, kw, block, env, allocate)
    rx = RbRegexp.new(nil)
    rx.klass = owner if owner != @klass
    if !allocate
      method = @vm.lookup_method_on(rx, "initialize")
      if method.owner == @klass
        initialize_rx(rx, args, kw, env)
      else
        @vm.invoke_rb_method(method, rx, args, kw, block)
    rx

  -> options(value, env)
    return "" if value == nil || value == false
    if value.is_a?(Integer)
      flags = ""
      flags += "m" if (value & 4) != 0
      flags += "i" if (value & 1) != 0
      flags += "x" if (value & 2) != 0
      flags += "n" if (value & 32) != 0
      return flags
    if value.is_a?(RbString)
      value.data.chars.each ->(c)
        if !"mix".include?(c)
          @vm.raise_exc("ArgumentError", "unknown regexp option: " + value.data)
      return rb_regexp_flags(value.data, true)
    if value != true && @vm.globals["$VERBOSE"] == true
      @vm.builtin_warning("expected true or false as ignorecase", env)
    "i"

  -> initialize_rx(rx, args, kw, env)
    @vm.raise_exc("FrozenError", "can't modify frozen Regexp") if rx.frozen
    @vm.raise_exc("TypeError", "already initialized regexp") if rx.source != nil
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    original = args[0]
    setting = args.size > 1 ? args[1] : nil
    if original.is_a?(RbRegexp)
      @vm.builtin_warning("flags ignored", env) if setting != nil
      @vm.raise_exc("TypeError", "uninitialized Regexp") if original.source == nil
      rx.compile(original.source, original.flags, original.encoding)
      rx.fixed = original.fixed
      rx.encoding = original.encoding
    else
      pattern = @vm.require_string(original, env)
      flags = options(setting, env)
      rx.compile(pattern.data, flags, pattern.encoding)
      if setting.is_a?(Integer) && (setting & 16) != 0
        rx.fixed = true
        rx.encoding = pattern.encoding
    @vm.raise_exc("RegexpError", rx.compile_err) if rx.compile_err != nil
    @vm.builtin_warning("nested repeat operator in " + rx.inspect(), env) if rx.repeat_warning
    rx.timeout = validate_timeout(kw["timeout"])
    rx

  -> try_convert(value, env)
    return value if value.is_a?(RbRegexp)
    return nil if @vm.lookup_method_on(value, "to_regexp") == nil
    result = @vm.call_method(value, "to_regexp", [], RB_EMPTY_KW, nil, env)
    if result != nil && !result.is_a?(RbRegexp)
      type = @vm.class_of(value).name
      @vm.raise_exc("TypeError", "can't convert " + type + " to Regexp (" + type + "#to_regexp gives " + @vm.class_of(result).name + ")")
    result

  -> quote(value, env)
    arg = value.is_a?(RbSym) ? RbString.new(value.name, value.encoding) : @vm.require_string(value, env)
    if !arg.encoding.ascii_compatible?()
      utf = rb_transcode(@vm, arg.data, arg.encoding, RB_ENC_UTF8, RB_EMPTY_KW)
      esc = @text.regexp_escape(RbString.new(utf), env)
      return RbString.new(rb_transcode(@vm, esc.data, RB_ENC_UTF8, arg.encoding, RB_EMPTY_KW), arg.encoding)
    @text.regexp_escape(arg, env)

  -> union(args, env)
    args = args[0] if args.size == 1 && args[0].is_a?(Array)
    return @vm.rb_make_regexp("(?!)") if args.size == 0
    parts = []
    fixed = nil
    ascii = false
    i = 0
    while i < args.size
      arg = args[i]
      rx = try_convert(arg, env)
      if rx != nil
        return rx if args.size == 1
        enc = rx.encoding
        text = rx.to_s()
        constrained = rx.fixed || enc != RB_ENC_ASCII
      else
        value = quote(arg, env)
        text = value.data
        enc = value.encoding
        constrained = enc != RB_ENC_ASCII
      if constrained
        if fixed != nil && fixed != enc
          @vm.raise_exc("ArgumentError", "incompatible encodings: " + fixed.name + " and " + enc.name)
        fixed = enc
      else
        ascii = true
      if fixed != nil && !fixed.ascii_compatible?() && ascii
        @vm.raise_exc("ArgumentError", "ASCII incompatible encoding: " + fixed.name)
      parts.push(text)
      i += 1
    enc = fixed == nil ? RB_ENC_ASCII : fixed
    sep = enc.ascii_compatible?() ? "|" : rb_encoded_scalar(124, enc)
    # A non-UTF-8 pattern can contain arbitrary bytes, including NUL.
    pattern = StringBuffer()
    pos = 0
    while pos < parts.size
      pattern << sep if pos > 0
      pattern << parts[pos]
      pos += 1
    @vm.rb_make_regexp(pattern.to_s, "", enc)

  -> class_call(name, args, kw, env)
    case name
    when "escape", "quote" then return quote(args[0], env)
    when "union" then return union(args, env)
    when "try_convert" then return try_convert(args[0], env)
    when "timeout" then return @timeout
    when "timeout="
      @timeout = validate_timeout(args[0])
      return args[0]
    when "linear_time?"
      rx = build(@klass, args, kw, nil, env, false)
      return !rx.backrefs
    nil

  -> match(rx, name, args, block, env)
    if name == "~"
      args = [@vm.globals["$_"]]
    if args.size < 1 || args.size > (name == "match" || name == "match?" ? 2 : 1)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    pos = args.size == 2 ? @vm.rb_to_int(args[1], env) : 0
    value = args[0]
    result = nil
    if value != nil
      str = value.is_a?(RbSym) ? RbString.new(value.name, value.encoding) : @vm.require_string(value, env)
      @vm.raise_exc("ArgumentError", "invalid byte sequence in " + str.encoding.name) if !rb_valid_bytes?(str.data, str.encoding)
      if rx.flags.include?("n") && str.encoding != RB_ENC_BINARY && !str.data.ascii?()
        @vm.builtin_warning("historical binary regexp match /.../n against " + str.encoding.name + " string", env)
      result = rx.match_str(str.data, pos, str.encoding, @timeout)
    return result != nil if name == "match?"
    env.match_cell[0] = result
    return nil if result == nil
    return result.begin_pos(0) if name != "match"
    block == nil ? result : @vm.call_proc(block, [result])
