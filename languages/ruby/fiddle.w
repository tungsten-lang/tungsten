# Handles remain private to the native adapter. The receiver is retained
# until close so a recycled object id cannot acquire a different library.
+ RbFiddle
  -> new(@vm)
    @handles = {}

  -> install
    @mod = RbModule.new("Fiddle")
    @error = RbClass.new("Fiddle::DLError", @vm.c_standard_error)
    @mod.constants["DLError"] = @error
    handle = RbClass.new("Fiddle::Handle", @vm.c_object)
    @mod.constants["Handle"] = handle
    @pointer = RbClass.new("Fiddle::Pointer", @vm.c_object)
    @mod.constants["Pointer"] = @pointer
    ["initialize", "to_i", "size", '[]'].each ->(name) register(@pointer, name)
    ["initialize", "close", "sym", '[]', "to_i"].each ->(name) register(handle, name)
    @mod

  -> register(owner, name)
    implementation = ->(receiver, args, kw, block)
      dispatch(receiver, name, args)
    method = RbMethod.new(name, [[:splat, nil]], nil, nil, owner, implementation)
    method.visibility = "private" if name == "initialize"
    owner.methods[name] = method

  -> fail(message)
    raise RbSignal.new(:raise, nil, 0, RbException.new("Fiddle::DLError", message, @error))

  # Native owners may expose a bounded region. Never turn an arbitrary
  # integer from the guest into readable memory.
  -> pointer(receiver, name, args)
    regions = @vm.loader.extensions.regions
    if name == "initialize"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      address = @vm.rb_to_long(args[0], @vm.top_env)
      fail("unknown native buffer") if !regions.has_key?(address)
      receiver.ivars["__address__"] = address
      return receiver
    address = receiver.ivars["__address__"]
    fail("invalid native buffer") if !regions.has_key?(address)
    return address if name == "to_i"
    return regions[address] if name == "size"
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    start = @vm.rb_to_long(args[0], @vm.top_env)
    len = args.size == 1 ? 1 : @vm.rb_to_long(args[1], @vm.top_env)
    @vm.raise_exc("RangeError", "outside native buffer") if start < 0 || len < 0 || start + len > regions[address]
    bits = rb_pages_read(address, start, len)
    @vm.raise_exc("NoMemoryError", "cannot copy buffer") if bits == 0
    bytes = wvalue_from_bits(bits)
    args.size == 1 ? bytes.byte_at(0) : RbString.new(bytes, RB_ENC_BINARY)

  -> dispatch(receiver, name, args)
    return pointer(receiver, name, args) if receiver.klass == @pointer
    needs_arg = name == "initialize" || name == "sym" || name == '[]'
    if args.size != (needs_arg ? 1 : 0)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    id = wvalue_bits(receiver) ## int
    entry = @handles[id]
    if needs_arg
      text = @vm.require_string(args[0], @vm.top_env).data
      @vm.raise_exc("ArgumentError", "string contains null byte") if text.include?(rb_byte_string(0))
    if name == "initialize"
      fail("handle already initialized") if entry != nil
      rb_posix_path(wvalue_bits(text))
      handle = ccall("w_dlopen", text)
      fail("cannot open shared library " + text) if handle == nil || handle == 0
      @handles[id] = [receiver, handle]
      return receiver
    fail("closed handle") if entry == nil
    handle = entry[1]
    return handle if name == "to_i"
    if name == "close"
      @handles.delete(id)
      ccall("w_dlclose", handle)
      return 0
    address = ccall("w_dlsym", handle, text)
    fail("unknown symbol " + text) if address == nil || address == 0
    address
