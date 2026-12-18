# A single read-ahead buffer belongs to each IO wrapper. It holds raw bytes
# in the external encoding, including bytes pushed back by ungetc.
+ RbInput
  -> new(@vm, @files, @obj, @env)
    @fields = @obj.ivars
    @memory = @fields["__string_io__"]
    if @memory != nil
      @fields = {"__buffer__" => "", "__lineno__" => @memory.lineno, "__encodings__" => [@memory.encoding, nil]}
    @fh = @fields["__file__"]
    @encoding = @fields["__encodings__"]
    @ext = @encoding[0] || @vm.encodings.external
    @internal = @encoding[1]

  -> fill
    if @memory != nil
      start = @memory.pos + @fields["__buffer__"].size
      remain = @memory.source.data.size - start
      return false if remain <= 0
      @fields["__buffer__"] += @memory.source.data.slice(start, remain > 8192 ? 8192 : remain)
      return true
    @vm.raise_exc("IOError", "closed stream") if @fields["__fd__"] == nil
    if @fh.is_a?(RbPipeEnd)
      data = @fh.read_some(8192, false)
    elsif @fields["__fifo__"] && @vm.scheduling
      worker = Future.async -> @fh.read(8192)
      data = @files.wait_for_io(worker)
    else
      data = @fh.read(8192)
    return false if data == nil || data.size == 0
    @fields["__buffer__"] += data
    true

  -> consume(n)
    @memory.pos += n if @memory != nil
    data = @fields["__buffer__"]
    @fields["__buffer__"] = data.slice(n, data.size - n)
    data.slice(0, n)

  -> decoded(data)
    if @internal != nil
      return RbString.new(rb_transcode(@vm, data, @ext, @internal, @fields["__encoding_opts__"] || RB_EMPTY_KW), @internal)
    RbString.new(data, @ext)

  -> get(byte, required)
    if @memory != nil
      data = @memory.source.data
      if @memory.pos >= data.size
        @vm.raise_exc("EOFError", "end of file reached") if required
        return nil
      return @memory.read(1).byte_at(0) if byte
      return decoded(@memory.read(rb_char_width(data, @memory.pos, @ext)))
    if @fields["__buffer__"].size == 0 && !fill()
      @vm.raise_exc("EOFError", "end of file reached") if required
      return nil
    return consume(1).byte_at(0) if byte
    data = @fields["__buffer__"]
    width = rb_char_width(data, 0, @ext)
    if width == 1 && @ext == RB_ENC_UTF8 && data.byte_at(0) >= 194 && data.byte_at(0) <= 244
      expected = data.byte_at(0) < 224 ? 2 : (data.byte_at(0) < 240 ? 3 : 4)
      while @fields["__buffer__"].size < expected
        break if !fill()
      width = rb_char_width(@fields["__buffer__"], 0, @ext)
    decoded(consume(width))

  -> pushback(value, byte)
    return nil if value == nil && (byte || @memory != nil)
    if value.is_a?(Integer)
      if byte
        data = rb_byte_string(value & 255)
      else
        data = @vm.call_method(value, "chr", [@ext], RB_EMPTY_KW, nil, @env).data
    else
      data = @vm.require_string(value, @env).data
    if @memory != nil
      @memory.pushback(data)
    else
      @fields["__buffer__"] = data + @fields["__buffer__"]
    nil

  -> line_options(args, multiple)
    @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 0..2)") if args.size > 2
    sep = @vm.globals["$/"]
    limit = nil
    if args.size > 0
      first = args[0]
      if args.size == 1 && first != nil && !first.is_a?(RbString) && @vm.lookup_method_on(first, "to_str") == nil
        limit = @vm.rb_to_int(first, @env)
      else
        sep = first == nil ? nil : @vm.require_string(first, @env)
        limit = @vm.rb_to_int(args[1], @env) if args.size == 2 && args[1] != nil
    if limit != nil
      @vm.raise_exc("RangeError", "integer too big to convert to long") if limit < -(1 << 63) || limit >= (1 << 63)
      @vm.raise_exc("ArgumentError", "invalid limit: 0 for each_line") if multiple && limit == 0
      limit = nil if limit < 0
    delimiter = sep == nil ? nil : sep.data
    paragraph = delimiter == ""
    delimiter = "\n\n" if paragraph
    [delimiter, limit, paragraph]

  -> skip_newlines
    while true
      buf = @fields["__buffer__"]
      n = 0
      while n < buf.size && buf.byte_at(n) == 10
        n += 1
      consume(n) if n > 0
      break if n < buf.size || !fill()

  -> line(options, kw)
    sep = options[0]
    limit = options[1]
    paragraph = options[2]
    return decoded("") if limit == 0
    skip_newlines() if paragraph
    finished = false
    n = 0
    while true
      data = @fields["__buffer__"]
      idx = sep == nil ? nil : data.index(sep)
      if idx != nil && (limit == nil || idx + sep.size <= limit)
        n = idx + sep.size
        finished = true
        break
      if limit != nil && data.size >= limit
        n = limit
        # Complete a character that straddles the requested byte limit.
        if @ext == RB_ENC_UTF8
          while n < limit + 16 && !rb_valid_bytes?(data.slice(0, n), @ext)
            if n == data.size
              break if !fill()
              data = @fields["__buffer__"]
            n += 1
        break
      if !fill()
        n = data.size
        break
    return nil if n == 0
    amount = sep == nil ? 0 : sep.size
    if paragraph && finished && @memory != nil
      while limit == nil || n < limit
        break if n == @fields["__buffer__"].size && !fill()
        break if @fields["__buffer__"].byte_at(n) != 10
        n += 1
        amount += 1
    text = consume(n)
    skip_newlines() if paragraph && finished && @memory == nil
    @fields["__lineno__"] += 1
    if @memory != nil
      @memory.lineno = @fields["__lineno__"]
    else
      @vm.globals["$."] = @fields["__lineno__"]
    if finished && rb_truthy?(kw["chomp"])
      amount = 2 if sep == "\n" && text.ends_with?("\r\n")
      text = text.slice(0, text.size - amount)
    decoded(text)

  -> dispatch(name, args, kw, blk)
    case name
    when "ungetbyte", "ungetc"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return pushback(args[0], name == "ungetbyte")
    when "getc", "getbyte", "readchar", "readbyte"
      return get(name.ends_with?("byte"), name.starts_with?("read"))
    when "gets", "readline"
      result = line(line_options(args, false), kw)
      @vm.globals["$_"] = result
      @vm.raise_exc("EOFError", "end of file reached") if result == nil && name == "readline"
      return result
    when "readlines"
      options = line_options(args, true)
      result = []
      while true
        item = line(options, kw)
        break if item == nil
        result.push(item)
      return result
    if blk == nil
      en = RbEnumerator.new(nil, @obj, name, args)
      en.enum_kw = kw
      return en
    if name == "each" || name == "each_line"
      options = line_options(args, true)
      while true
        item = line(options, kw)
        break if item == nil
        @vm.call_proc(blk, [item])
        if @memory != nil
          @fields["__buffer__"] = ""
          @fields["__lineno__"] = @memory.lineno
    else
      while true
        item = get(name == "each_byte", false)
        break if item == nil
        if name == "each_codepoint"
          @vm.raise_exc("ArgumentError", "invalid byte sequence in " + item.encoding.name) if !rb_valid_bytes?(item.data, item.encoding)
          item = @vm.call_method(item, "ord", [], RB_EMPTY_KW, nil, @env)
        @vm.call_proc(blk, [item])
    @obj
