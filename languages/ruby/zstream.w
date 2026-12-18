# libz's z_stream has a stable 112-byte LP64 layout. The init calls
# check its size against the loaded library before accepting a stream.
# Input and output are pinned only during a call. Leftover bytes return
# to the guest, never as pointers to a prior Ruby string.
+ RbZStreams
  -> new(@vm, @mod)
    @open = {}
    @f = {}
    @handle = nil
    @version = 0

  -> install
    return if !rb_native_posix?()
    on macos
      @handle = ccall("w_dlopen", "/usr/lib/libz.1.dylib")
    on linux
      @handle = ccall("w_dlopen", "libz.so.1")
    return if @handle == nil || @handle == 0
    names = "zlibVersion inflateInit2_ deflateInit2_ inflate deflate inflateEnd deflateEnd deflateParams deflateSetDictionary inflateSetDictionary"
    names.split(" ").each ->(name)
      fp = ccall("w_dlsym", @handle, name)
      @vm.raise_exc("LoadError", "libz missing " + name) if fp == nil || fp == 0
      @f[name] = fp
    @version = ossl_c0(@f["zlibVersion"])
    @mod.constants["ZLIB_VERSION"] = RbString.new(ossl_read_cstr(@version), RB_ENC_ASCII, true)
    owner = @vm.singleton_class_of(@mod)
    ["start", "run", "params", "dictionary", "end"].each ->(key)
      register(owner, key)

  -> register(owner, key)
    name = "__stream_" + key
    fn = ->(receiver, args, kw, block)
      dispatch(key, args)
    owner.methods[name] = RbMethod.new(name, [[:splat, nil]], nil, nil, owner, fn)

  -> number(arg)
    value = @vm.rb_to_int(arg, @vm.top_env)
    @vm.raise_exc("RangeError", "integer too big") if value < -2147483648 || value > 2147483647
    value

  -> close(state)
    mode = state[1] ? "deflateEnd" : "inflateEnd"
    ossl_c1(@f[mode], ossl_ptr(state[0]))
    @open.delete(state[2])

  -> close_all
    @open.keys.each ->(id) close(@open[id])

  -> start(id, args)
    @vm.raise_exc("RuntimeError", "stream already initialized") if @open.has_key?(id)
    compress = rb_truthy?(args[1])
    bits = number(args[2])
    buffer = ByteArray.new(112)
    ptr = ossl_ptr(buffer)
    if compress
      rc = ossl_c8(@f["deflateInit2_"], ptr, number(args[3]), 8, bits, number(args[4]), number(args[5]), @version, 112)
    else
      rc = ossl_c4(@f["inflateInit2_"], ptr, bits, @version, 112)
    if ossl_sx32(rc) == 0
      @open[id] = [buffer, compress, id, args[0]]
    ossl_sx32(rc)

  -> dispatch(key, args)
    required = key == "start" ? 6 : (key == "end" ? 1 : (key == "dictionary" ? 2 : 3))
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != required
    id = wvalue_bits(args[0]) ## int
    return start(id, args) if key == "start"
    state = @open[id]
    @vm.raise_exc("RuntimeError", "stream is not ready") if state == nil
    if key == "end"
      close(state)
      return nil
    ptr = ossl_ptr(state[0])
    compress = state[1]
    mode = compress ? "deflate" : "inflate"
    if key == "params"
      @vm.raise_exc("ArgumentError", "expected a compressor") if !compress
      level = number(args[1])
      strategy = number(args[2])
      input = ByteArray.new(0)
      flush = 0
    else
      input = ossl_in(@vm.require_string(args[1], @vm.top_env).data.to_s)
      @vm.raise_exc("RangeError", "input too large") if input.size > 0xffffffff
      if key == "dictionary"
        code = ossl_sx32(ossl_c3(@f[mode + "SetDictionary"], ptr, ossl_ptr(input), input.size))
        input.size
        return code
      flush = number(args[2])
    output = ByteArray.new(16384)
    parts = StringBuffer()
    ossl_st64(ptr, 0, ossl_ptr(input))
    ossl_st32(ptr, 8, input.size)
    begin
      while true
        ossl_st64(ptr, 24, ossl_ptr(output))
        ossl_st32(ptr, 32, output.size)
        if key == "params"
          rc = ossl_sx32(ossl_c3(@f["deflateParams"], ptr, level, strategy))
        else
          rc = ossl_sx32(ossl_c2(@f[mode], ptr, flush))
        available = ossl_ld32(ptr, 32)
        produced = output.size - available
        if produced > 0
          bits = rb_pages_read(ossl_ptr(output), 0, produced)
          @vm.raise_exc("NoMemoryError", "cannot allocate output") if bits == 0
          parts << wvalue_from_bits(bits)
        break if rc != 0 || available != 0 || key == "params"
      remaining = ossl_ld32(ptr, 8)
      input.size
      output.size
      [rc, RbString.new(parts.to_s, RB_ENC_BINARY), remaining, ossl_ld64(ptr, 16), ossl_ld64(ptr, 40), ossl_ld64(ptr, 96), ossl_ld32(ptr, 88)]
    ensure
      ossl_st64(ptr, 0, 0)
      ossl_st32(ptr, 8, 0)
      ossl_st64(ptr, 24, 0)
      ossl_st32(ptr, 32, 0)
