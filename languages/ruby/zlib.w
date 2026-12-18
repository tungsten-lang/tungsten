use core/gzip

# Ruby's one-shot Zlib API. The DEFLATE payload is shared by gzip and
# zlib. Only the framing and the checksum differ.
+ RbZlib
  -> new(@vm)
    @table = []
    i = 0
    while i < 256
      c = i
      j = 0
      while j < 8
        c = (c >> 1) ^ ((c & 1) == 0 ? 0 : 0xedb88320)
        j += 1
      @table.push(c)
      i += 1

  -> register(mod, key)
    fn = ->(receiver, args, kw, block)
      dispatch(key, args, kw)
    method = RbMethod.new(key, [[:splat, nil]], nil, nil, mod, fn)
    method.visibility = "private"
    mod.methods[key] = method
    @vm.singleton_class_of(mod).methods[key] = method.visible_as("public")

  -> install
    mod = RbModule.new("Zlib")
    "crc32 adler32 crc_table gzip gunzip deflate inflate".split(" ").each ->(name) register(mod, name)
    mod.constants["NO_COMPRESSION"] = 0
    mod.constants["BEST_SPEED"] = 1
    mod.constants["BEST_COMPRESSION"] = 9
    mod.constants["DEFAULT_COMPRESSION"] = -1
    mod.constants["Error"] = RbClass.new("Zlib::Error", @vm.constants["StandardError"])
    "StreamError DataError BufError".split(" ").each ->(name)
      mod.constants[name] = RbClass.new("Zlib::" + name, mod.constants["Error"])
    @mod = mod
    mod

  -> adler(data, initial)
    a = initial & 65535
    b = (initial >> 16) & 65535
    i = 0
    while i < data.size
      a = (a + data.byte_at(i)) % 65521
      b = (b + a) % 65521
      i += 1
    a | (b << 16)

  -> crc(data, initial)
    c = initial ^ 0xffffffff
    i = 0
    while i < data.size
      c = (c >> 8) ^ @table[(c ^ data.byte_at(i)) & 255]
      i += 1
    c ^ 0xffffffff

  -> error(name, message)
    cls = @mod.constants[name]
    raise RbSignal.new(:raise, nil, 0, RbException.new(cls.name, message, cls))

  -> dispatch(name, args, kw)
    if name == "crc_table"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 0
      return @table.dup()
    if name == "crc32" || name == "adler32"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
      initial = name == "crc32" ? 0 : 1
      return initial if args.size == 0 || args[0] == nil
      data = @vm.require_string(args[0], nil).data
      if args.size > 1
        initial = @vm.rb_to_int(args[1], nil)
        @vm.raise_exc("RangeError", "integer out of range") if initial >= (1 << 64) || initial <= -(1 << 64)
        initial = initial & 0xffffffff
      return name == "crc32" ? crc(data, initial) : adler(data, initial)
    if args.size < 1 || args.size > (name == "deflate" ? 2 : 1)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    data = @vm.require_string(args[0], nil).data
    if name == "inflate" || name == "gunzip"
      begin
        if name == "gunzip"
          return RbString.new(Gzip.decompress_text(data), RB_ENC_BINARY)
        raw = Gzip.inflate_zlib(data)
        return RbString.new(ccall("w_string_from_byte_array", raw), RB_ENC_BINARY)
      rescue e
        error("DataError", e.to_s)
    level = args.size == 2 ? args[1] : kw["level"]
    level = level == nil ? 6 : @vm.rb_to_int(level, nil)
    level = 6 if level == -1
    error("StreamError", "stream error") if level < 0 || level > 9
    packed = Gzip.compress(data, level)
    bytes = ccall("w_string_from_byte_array", packed)
    return RbString.new(bytes, RB_ENC_BINARY) if name == "gzip"
    header = level <= 1 ? 1 : (level <= 5 ? 94 : (level == 6 ? 156 : 218))
    sum = adler(data, 1)
    out = "x" + rb_byte_string(header) + bytes.slice(10, bytes.size - 18)
    shift = 24
    while shift >= 0
      out += rb_byte_string((sum >> shift) & 255)
      shift -= 8
    RbString.new(out, RB_ENC_BINARY)
