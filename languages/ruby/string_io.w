# StringIO wrappers have independent open flags but share a position and
# backing string on dup and reopen(other). Positions always count bytes.
+ RbStringBuffer
  rw :source, :pos, :lineno
  ro :append, :readable, :writable

  -> new(@source, mode, files, @encoding)
    @pos = 0
    @lineno = 0
    @readable = files.readable?(mode)
    @writable = files.writable?(mode)
    @append = mode.starts_with?("a")

  -> encoding
    @source == nil || @source.frozen ? @encoding : @source.encoding

  -> set_encoding(enc)
    @encoding = enc
    @source.encoding = enc if !@source.frozen

  -> overwrite(data)
    return 0 if data.size == 0
    @source.check_mut!
    original = @source.data
    if @pos >= original.size
      gap = @pos > original.size ? rb_padding(rb_byte_string(0), @pos - original.size) : ""
      @source.data = original + gap + data
    else
      start = @pos + data.size
      suffix = start < original.size ? original.slice(start, original.size - start) : ""
      @source.data = original.slice(0, @pos) + data + suffix
    @pos += data.size
    data.size

  -> pushback(data)
    return if data.size == 0
    if @pos < data.size
      @source.check_mut!
      @source.data = data + @source.data.slice(@pos, @source.data.size - @pos)
      @pos = 0
    else
      @pos -= data.size
      overwrite(data)
      @pos -= data.size

  -> read(length)
    remain = @source.data.size - @pos
    return "" if remain <= 0
    take = length == nil || length > remain ? remain : length
    data = @source.data.slice(@pos, take)
    @pos += take
    data

+ RbStringStreams
  ro :signatures

  -> new(@vm, @files)
    @signatures = rb_signature_table([
      [-1, "each each_line fcntl gets pread print printf puts read read_nonblock readline readlines readpartial " +
           "reopen seek set_encoding sysread write write_nonblock"],
      [0, "binmode close close_read close_write closed? closed_read? closed_write? each_byte each_char each_codepoint " +
          "eof eof? external_encoding fileno flush fsync getbyte getc internal_encoding isatty length lineno pid pos " +
          "readbyte readchar rewind set_encoding_by_bom size string sync tell tty?"],
      [1, "<< lineno= pos= putc string= sync= syswrite truncate ungetbyte ungetc"]
    ])

  -> supports?(name)
    @signatures.has_key?(name)

  -> mutable(obj)
    @vm.raise_exc("FrozenError", "can't modify frozen StringIO") if obj.frozen

  -> init(obj, args, kw, env)
    mutable(obj)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
    source = args.size > 0 ? @vm.require_string(args[0], env) : RbString.new("", @vm.encodings.external)
    raw = args.size > 1 ? args[1] : nil
    @vm.raise_exc("ArgumentError", "mode specified twice") if raw != nil && kw["mode"] != nil
    raw = kw["mode"] if raw == nil
    mode = raw == nil ? (source.frozen ? "r" : "r+") : @files.mode_string(raw, env)
    @vm.raise_exc("ArgumentError", "invalid access mode") if !mode.starts_with?("w") && !mode.starts_with?("r") && !mode.starts_with?("a")
    enc = @files.encodings(raw, mode, kw, env, false)[0]
    @vm.raise_exc("Errno::EACCES", "Permission denied") if source.frozen && @files.writable?(mode)
    if mode.starts_with?("w") || (raw.is_a?(Integer) && (raw & @files.flags["TRUNC"]) != 0)
      source.check_mut!
      source.data = ""
    buf = RbStringBuffer.new(source, mode, @files, enc == nil ? source.encoding : enc)
    buf.set_encoding(enc) if enc != nil && buf.writable
    obj.ivars["__string_io__"] = buf
    obj.ivars["__read_closed__"] = !buf.readable
    obj.ivars["__write_closed__"] = !buf.writable
    detect_bom(buf) if raw.is_a?(RbString) && raw.data.upcase.include?(":BOM|")
    obj

  -> construct(klass, name, args, kw, blk, env)
    obj = RbObject.new(klass)
    return obj if name == "allocate"
    if blk != nil && name == "new"
      @vm.builtin_warning("StringIO::new() does not take block; use StringIO::open() instead", env)
    initializer = klass.lookup_method("initialize")
    if initializer == nil
      init(obj, args, kw, env)
    else
      @vm.invoke_rb_method(initializer, obj, args, kw, name == "open" ? nil : blk)
    return obj if name != "open" || blk == nil
    begin
      @vm.call_proc(blk, [obj])
    ensure
      obj.ivars["__read_closed__"] = true
      obj.ivars["__write_closed__"] = true
      buf = obj.ivars["__string_io__"]
      buf.source = nil if buf != nil

  -> reopen(obj, args, kw, env)
    mutable(obj)
    if args.size == 1 && !args[0].is_a?(RbString)
      other = args[0]
      if @vm.lookup_method_on(other, "to_strio") != nil
        other = @vm.call_method(other, "to_strio", [], RB_EMPTY_KW, nil, env)
      if !other.is_a?(RbObject) || other.ivars["__string_io__"] == nil
        @vm.raise_exc("TypeError", "no implicit conversion to StringIO")
      obj.ivars["__string_io__"] = other.ivars["__string_io__"]
      obj.ivars["__read_closed__"] = other.ivars["__read_closed__"]
      obj.ivars["__write_closed__"] = other.ivars["__write_closed__"]
      return obj
    init(obj, args, kw, env)

  -> detect_bom(buf)
    bytes = buf.source.data
    encs = [RB_ENC_UTF32LE, RB_ENC_UTF32BE, RB_ENC_UTF16LE, RB_ENC_UTF16BE, RB_ENC_UTF8]
    i = 0
    while i < encs.size
      enc = encs[i]
      mark = rb_encoded_scalar(0xfeff, enc)
      if buf.pos + mark.size <= bytes.size && bytes.slice(buf.pos, mark.size) == mark
        buf.pos += mark.size
        buf.set_encoding(enc)
        return enc
      i += 1
    nil

  -> position(buf, name, args, env)
    if name == "rewind"
      buf.pos = 0
      buf.lineno = 0
      return 0
    offset = @vm.rb_to_int(args[0], env)
    origin = args.size > 1 && args[1] != nil ? @vm.rb_to_int(args[1], env) : 0
    if origin == 1
      offset += buf.pos
    elsif origin == 2
      offset += buf.source.data.size
    elsif origin != 0
      @vm.raise_exc("Errno::EINVAL", "Invalid argument")
    @vm.raise_exc("Errno::EINVAL", "Invalid argument") if offset < 0
    buf.pos = offset
    name == "pos=" ? offset : 0

  -> write(buf, args, env)
    count = 0
    args.each ->(value)
      text = @files.as_string(value, env)
      data = text.data
      if buf.encoding != RB_ENC_BINARY && text.encoding != buf.encoding && text.encoding != RB_ENC_BINARY
        data = rb_transcode(@vm, data, text.encoding, buf.encoding, RB_EMPTY_KW)
      buf.pos = buf.source.data.size if buf.append
      count += buf.overwrite(data)
    count

  -> truncate(buf, value, env)
    n = @vm.rb_to_int(value, env)
    @vm.raise_exc("Errno::EINVAL", "Invalid argument") if n < 0
    buf.source.check_mut!
    data = buf.source.data
    if n > data.size
      buf.source.data = data + rb_padding(rb_byte_string(0), n - data.size)
    else
      buf.source.data = data.slice(0, n)
    n

  -> pread(buf, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 2 || args.size > 3
    length = @vm.rb_to_int(args[0], env)
    offset = @vm.rb_to_int(args[1], env)
    @vm.raise_exc("ArgumentError", "negative string size") if length < 0
    dest = args.size > 2 && args[2] != nil ? @vm.require_string(args[2], env) : RbString.new("", RB_ENC_BINARY)
    dest.check_mut!
    if length > 0
      @vm.raise_exc("Errno::EINVAL", "Invalid argument") if offset < 0
      @vm.raise_exc("EOFError", "end of file reached") if offset >= buf.source.data.size
    dest.data = length == 0 ? "" : buf.source.data.slice(offset, length)
    dest

  -> dispatch(obj, name, args, kw, blk, env)
    return [true, init(obj, args, kw, env)] if name == "initialize"
    return [true, reopen(obj, args, kw, env)] if name == "reopen" || name == "initialize_copy"
    return [false, nil] if !supports?(name)
    fields = obj.ivars
    buf = fields["__string_io__"]
    @vm.raise_exc("IOError", "uninitialized stream") if buf == nil
    case name
    when "closed?" then return [true, fields["__read_closed__"] && fields["__write_closed__"]]
    when "closed_read?" then return [true, fields["__read_closed__"]]
    when "closed_write?" then return [true, fields["__write_closed__"]]
    when "close", "close_read", "close_write"
      mutable(obj)
      @vm.raise_exc("IOError", "not opened for reading") if name == "close_read" && !buf.readable
      @vm.raise_exc("IOError", "not opened for writing") if name == "close_write" && !buf.writable
      fields["__read_closed__"] = true if name != "close_write"
      fields["__write_closed__"] = true if name != "close_read"
      return [true, nil]
    when "string" then return [true, buf.source]
    when "string="
      mutable(obj)
      source = @vm.require_string(args[0], env)
      buf.source = source
      buf.pos = 0
      buf.lineno = 0
      buf.set_encoding(source.encoding)
      return [true, source]
    when "pid", "fileno", "internal_encoding" then return [true, nil]
    when "isatty", "tty?" then return [true, false]
    when "flush" then return [true, obj]
    when "fsync" then return [true, 0]
    when "sync" then return [true, true]
    when "sync=" then return [true, args[0]]
    when "fcntl" then @vm.raise_exc("NotImplementedError", "fcntl() function is unimplemented on this machine")
    when "external_encoding" then return [true, buf.encoding]
    when "set_encoding_by_bom"
      mutable(obj)
      return [true, detect_bom(buf)]
    when "set_encoding", "binmode"
      mutable(obj)
      enc = RB_ENC_BINARY
      if name == "set_encoding"
        enc = args[0] == nil ? @vm.encodings.external : @vm.encodings.find(args[0], env)
      buf.set_encoding(enc)
      return [true, obj]
    when "pos", "tell" then return [true, buf.pos]
    when "lineno" then return [true, buf.lineno]
    when "lineno="
      mutable(obj)
      buf.lineno = @vm.rb_to_int(args[0], env)
      return [true, buf.lineno]
    when "size", "length" then return [true, buf.source.data.size]
    when "rewind", "pos=", "seek"
      mutable(obj)
      @vm.raise_exc("IOError", "closed stream") if name == "seek" && fields["__read_closed__"] && fields["__write_closed__"]
      return [true, position(buf, name, args, env)]
    when "write", "syswrite", "write_nonblock", "<<", "truncate", "print", "puts", "putc", "printf"
      @vm.raise_exc("IOError", "not opened for writing") if fields["__write_closed__"]
      mutable(obj)
      case name
      when "truncate" then return [true, truncate(buf, args[0], env)]
      when "print", "puts", "putc" then return [true, @files.output(obj, name, args, env)]
      when "printf" then return [true, @vm.printf_to(obj, args, kw, env)]
      when "<<"
        @vm.call_method(obj, "write", args, kw, nil, env)
        return [true, obj]
      else
        return [true, write(buf, args, env)]
    @vm.raise_exc("IOError", "not opened for reading") if fields["__read_closed__"]
    return [true, buf.pos >= buf.source.data.size] if name == "eof" || name == "eof?"
    return [true, pread(buf, args, env)] if name == "pread"
    mutable(obj)
    if name == "read" || name == "sysread" || name == "readpartial" || name == "read_nonblock"
      return [true, @files.read_bytes(obj, name, args, kw, env)]
    return [true, RbInput.new(@vm, @files, obj, env).dispatch(name, args, kw, blk)]
