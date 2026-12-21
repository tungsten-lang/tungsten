# Source-level Ruby extension ABI. Each DSO links a small C adapter which
# calls an ordinary Tungsten closure synchronously. Calls pass a pointer
# to a request record, never a guest object address. The C adapter unwinds
# its own frames before we propagate a Ruby exception.
fn rb_extension_callback_address(dummy) (i64) i64
  ll <<~IR
    %fn = ptrtoint ptr @w_closure_call_1 to i64
    ret i64 %fn
  IR

# Unlike a Ruby method, a C method shares the caller's backreferences.
+ RbExtensionMethod
  ro :name, :owner

  -> new(@api, @entry, @target, @arity, @name, @owner)
    nil

  -> invoke(recv, args, kw, block, env)
    @api.call_native(@entry, @target, @arity, self, recv, args, kw, block, env)

+ RbExtensionProc
  -> new(@api, @entry, @target, @data, @outer)
    nil

  -> invoke(args, kw, block)
    @api.invoke(@entry, @target, -4, @data, args, @outer, nil, block, kw.size > 0)

+ RbExtensionFrame
  ro :keywords, :method, :receiver
  rw :error, :signal, :saved

  -> new(@keywords, @method, @receiver)
    @error = nil
    @signal = nil
    @saved = nil

# Reserve space beyond the logical string length. A caller may fill it
# across several calls, then publish the bytes with rb_str_set_len.
+ RbNativeString
  ro :capacity, :buffer
  rw :locked, :hidden

  -> new(@vm, @str)
    @locked = false
    @hidden = false
    @capacity = 0
    @buffer = nil
    @saved = nil

  -> terminate
    width = 1
    name = @str.encoding.name
    width = 2 if name.starts_with?("UTF-16")
    width = 4 if name.starts_with?("UTF-32")
    i = 0
    while i < width
      @buffer[@str.data.size + i] = 0
      i += 1

  -> reserve(size)
    @vm.raise_exc("ArgumentError", "negative or too big string size") if size < 0 || size >= (1 << 47)
    size = @str.data.size if size < @str.data.size
    if @buffer == nil || size > @capacity
      old = @buffer
      @buffer = ByteArray.new(size + 4)
      if old != nil
        i = 0
        while i < @capacity
          @buffer[i] = old[i]
          i += 1
      @capacity = size
    if @saved == nil || @saved != @str.data
      rb_pages_write(ossl_ptr(@buffer), 0, wvalue_bits(@str.data), @str.data.size) if @str.data.size > 0
      @saved = @str.data
      terminate()
    @buffer

  -> read(length)
    return "" if length == 0
    bits = rb_pages_read(ossl_ptr(@buffer), 0, length)
    @vm.raise_exc("NoMemoryError", "cannot copy string") if bits == 0
    wvalue_from_bits(bits)

  -> resize(size)
    @str.check_mut!()
    reserve(size)
    @str.data = read(size)
    @saved = @str.data
    terminate()
    @str

  -> sync
    if @saved != @str.data
      reserve(@str.data.size)
    else
      data = read(@saved.size)
      if data != @saved
        @str.check_mut!()
        @str.data = data
        @saved = data

+ RbExtensions
  ro :objects, :has_allocators, :global_hooks, :regions

  -> new(@vm)
    @rescuing = {}
    @global_hooks = {}
    @regions = {}
    @addresses = {}
    @allocators = {}
    @has_allocators = false
    @wrapped = {}
    @user_flags = {}
    @retained = []
    @marked = {}
    @depth = 0
    @inspecting = {}
    @libraries = {}
    @objects = {}
    @handles = {}
    @next = 64
    @scope = nil
    @buffers = nil
    @fatal = nil

  -> load(path)
    @vm.raise_exc("LoadError", "extensions need a native runtime") if !rb_native_posix?()
    name = File.basename(path)
    name = name.slice(0, name.rindex("."))
    if !@libraries.has_key?(path)
      handle = ccall("w_dlopen", path)
      @vm.raise_exc("LoadError", "cannot load native extension -- " + path) if handle == nil || handle == 0
      entry = ccall("w_dlsym", handle, "tungsten_ruby_call_v1")
      init = ccall("w_dlsym", handle, "Init_" + name)
      if entry == nil || init == nil || entry == 0 || init == 0
        ccall("w_dlclose", handle)
        @vm.raise_exc("LoadError", "incompatible native extension -- " + path)
      @libraries[path] = [entry, init, handle]
    lib = @libraries[path]
    invoke(lib[0], lib[1], -3, nil, [], nil)

  # Qfalse must be zero for C predicates. Heap handles are distinct
  # multiples of eight, Fixnums carry a low bit tag.
  -> encode(value)
    return 8 if value == nil
    return 0 if value == false
    return 20 if value == true
    if value.is_a?(Integer) && value >= -4611686018427387904 && value < 4611686018427387904
      return (value << 1) | 1
    if value.is_a?(RbSym)
      value = @vm.symbols.intern(value.name, value.encoding)
    key = wvalue_bits(value) ## int
    return @handles[key] if @handles.has_key?(key)
    id = @next
    @next += 8
    @objects[id] = value
    @handles[key] = id
    if !value.is_a?(RbModule) && !value.is_a?(RbSym) && !value.is_a?(RbEncoding)
      if @scope == nil
        @retained.push([key, id])
      else
        @scope.push([key, id])
    id

  -> decode(id)
    return nil if id == 8
    return true if id == 20
    return false if id == 0
    return id >> 1 if (id & 1) != 0
    @vm.raise_exc("RuntimeError", "invalid Ruby extension handle") if !@objects.has_key?(id)
    @objects[id]

  -> call_native(entry, target, arity, method, recv, args, kw, block, env)
    keywords = kw.size > 0 || @vm.packed_keywords?(args)
    args = @vm.with_keyword_hash(args, kw) if keywords
    invoke(entry, target, arity, recv, args, block, env, nil, keywords, method)

  -> invoke(entry, target, arity, recv, args, block, env = nil, blockarg = nil, keywords = false, method = nil)
    env = @vm.top_env if env == nil
    if arity >= 0 && args.size != arity
      @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected " + arity.to_s + ")")
    outer = @depth == 0
    @depth += 1
    @scope = [] if outer
    @buffers = [] if outer
    begin
      argv = ByteArray.new(8 * (args.size + 3))
      ptr = ossl_ptr(argv)
      ossl_st64(ptr, 0, (arity == -5 || arity == -9) ? recv : encode(recv))
      ossl_st64(ptr, 8, args.size)
      if arity == -2
        ossl_st64(ptr, 16, encode(args))
      else
        i = 0
        while i < args.size
          ossl_st64(ptr, 16 + i * 8, encode(args[i]))
          i += 1
      ossl_st64(ptr, 16 + args.size * 8, encode(blockarg)) if arity == -4
      ossl_st64(ptr, 16 + args.size * 8, blockarg) if arity == -6 || arity == -7
      slot = ByteArray.new(16)
      address = ossl_ptr(slot)
      frame = RbExtensionFrame.new(keywords, method, recv)
      thread_key = wvalue_bits(@vm.tasks.current) ## int
      frame.error = @rescuing[thread_key]
      views = {}
      callback = ->(ignored)
        request = ossl_ld64(address, 0)
        begin
          sync_views(views)
          if frame.error == nil
            result = dispatch(entry, request, block, views, env, frame)
          else
            previous = @vm.last_exc
            outer_error = @rescuing[thread_key]
            @rescuing[thread_key] = frame.error
            @vm.last_exc = frame.error
            begin
              result = dispatch(entry, request, block, views, env, frame)
            ensure
              @vm.last_exc = previous
              @rescuing[thread_key] = outer_error
          # A yielded block may have edited the string through a Ruby method.
          # Publish it before C continues using any pointer it already holds.
          sync_views(views)
          ossl_st64(request, 48, result)
        rescue signal
          frame.signal = signal
          frame.error = signal.exc if signal.is_a?(RbSignal)
          ossl_st64(request, 56, 1)
        nil
      ossl_c6(entry, rb_extension_callback_address(0), wvalue_bits(callback), address, target, arity, ptr)
      argv.size
      callback
      raise frame.signal if frame.signal != nil
      sync_views(views)
      result = decode(ossl_ld64(address, 8))
      slot.size
      return result
    ensure
      @depth -= 1
      if @depth == 0
        release_handles()
        @scope = nil
        @buffers = nil

  # The native address, not its value at registration, is the GC root.
  # Re-read registered locations before dropping transient handles.
  -> release_handles
    roots = {}
    @addresses.each ->(address, flag)
      id = ossl_ld64(address, 0)
      roots[id] = true if @objects.has_key?(id)
    keep = []
    @retained.each ->(item) @scope.push(item)
    @scope.each ->(item)
      id = item[1]
      if @marked.has_key?(id) || roots.has_key?(id)
        keep.push(item)
      else
        @objects.delete(id)
        @handles.delete(item[0])
    @retained = keep

  -> tracepoint(entry, target, data, mask, thread, env)
    names = "line class end call return c_call c_return raise b_call b_return thread_begin thread_end fiber_switch script_compiled rescue".split(" ")
    events = []
    i = 0
    while i < names.size
      events.push(@vm.symbols.intern(names[i])) if (mask & (1 << i)) != 0
      i += 1
    callback = ->(args, kw)
      if thread == nil || thread == @vm.tasks.current
        invoke(entry, target, -5, data, args, nil)
      nil
    handler = RbProc.new([], nil, env, nil, false, callback, 0)
    @vm.call_method(@vm.tracepoints.klass, "new", events, RB_EMPTY_KW, handler, env)

  -> define(owner, name, entry, target, arity, visibility)
    if arity < -2 || arity > 15
      @vm.raise_exc("ArgumentError", "invalid native method arity")
    body = RbExtensionMethod.new(self, entry, target, arity, name, owner)
    params = []
    params.push([:splat, nil]) if arity < 0
    i = 0
    while i < arity
      params.push([:req, nil])
      i += 1
    method = RbMethod.new(name, params, nil, nil, owner, body)
    method.visibility = visibility if visibility != "public"
    owner.methods[name] = method
    @vm.method_epoch += 1
    @vm.method_hook(owner, "method_added", name, @vm.top_env)

  -> path_to_class(path, env)
    owner = @vm.c_object
    parts = path.split("::")
    i = path.starts_with?("::") ? 1 : 0
    while i < parts.size
      key = parts[i]
      if !@vm.names.defined_here?(owner, key)
        @vm.raise_exc("ArgumentError", "undefined class/module " + path)
      owner = @vm.names.get(owner, key, env, false)
      @vm.raise_exc("TypeError", path + " does not refer to class/module") if !owner.is_a?(RbModule)
      i += 1
    owner

  -> allocator(cls)
    while cls != nil
      key = wvalue_bits(cls) ## int
      return @allocators[key] if @allocators.has_key?(key)
      cls = cls.superclass
    nil

  -> allocate(cls, alloc, env)
    @vm.raise_exc("TypeError", "allocator undefined for " + cls.name) if alloc[1] == 0
    obj = invoke(alloc[0], alloc[1], 0, cls, [], nil, env)
    @vm.raise_exc("TypeError", "wrong instance allocation") if @vm.class_of(obj) != cls
    obj

  # C owns the opaque payload. The guest object carries only its identity.
  # The address stays stable for RTYPEDDATA(obj)->data updates.
  -> wrap(klass, ptr, release, measure, env)
    obj = @vm.space.track(RbObject.new(klass), env)
    key = wvalue_bits(obj) ## int
    @wrapped[key] = [obj, ptr, release, measure]
    obj

  -> memsize(obj)
    key = wvalue_bits(obj) ## int
    wrap = @wrapped[key]
    return 0 if wrap == nil
    ossl_c1(wrap[3], wrap[1])

  -> close
    @wrapped.each ->(key, item)
      ossl_c1(item[2], item[1])
    @wrapped = {}
    @regions = {}

  -> namespace(owner, name, parent, mod)
    owner = @vm.c_object if owner == nil
    if !mod
      @vm.raise_exc("ArgumentError", "no super class for " + name) if parent == false || parent == nil
      @vm.check_superclass(parent)
    @vm.names.load(owner, name) if @vm.names.registered?(owner, name)
    existing = owner.constants[name]
    if owner.constants.has_key?(name)
      if mod ? (!existing.is_a?(RbModule) || existing.is_a?(RbClass)) : !existing.is_a?(RbClass)
        @vm.raise_exc("TypeError", "wrong constant type for " + name)
      if !mod && parent != nil && existing.superclass != parent
        @vm.raise_exc("TypeError", "superclass mismatch for class " + name)
      return existing
    path = @vm.names.path(owner, name)
    value = mod ? RbModule.new(path) : RbClass.new(path, parent)
    @vm.names.assign(owner, name, value, nil)
    if !mod && @vm.lookup_method_on(value.superclass, "inherited") != nil
      @vm.call_method(value.superclass, "inherited", [value], RB_EMPTY_KW, nil, @vm.top_env)
    value

  # The C side sees contiguous handles, while guest arrays retain their
  # normal representation. Publish changed slots before re-entering Ruby
  # and before returning. Untouched slots may have changed in Ruby itself.
  -> storage(str)
    @vm.raise_exc("TypeError", "expected String") if !str.is_a?(RbString)
    str.native_storage = RbNativeString.new(@vm, str) if str.native_storage == nil
    str.native_storage

  -> string_view(str, views)
    key = wvalue_bits(str) ## int
    state = storage(str)
    buffer = state.reserve(str.data.size)
    @buffers.push(buffer)
    views[key] = [str, state]
    ossl_ptr(buffer)

  -> transcode(str, source, dest, flags, opts, strict, env)
    return str if dest == nil
    enc = @vm.encodings.find(dest, env)
    return str if !strict && enc == str.encoding
    args = source == nil ? [enc] : [enc, source]
    kw = opts == nil ? {} : keywords([opts])
    kw["invalid"] = RbSym.new("replace") if (flags & 15) == 2
    kw["undef"] = RbSym.new("replace") if (flags & 240) == 32
    begin
      return @vm.call_method(str, "encode", args, kw, nil, env)
    rescue signal
      if !strict && signal.is_a?(RbSignal) && signal.exc != nil && @vm.class_of(signal.exc).subclass_of?(@vm.constants["EncodingError"])
        return str
      raise signal

  -> sync_views(views)
    views.each ->(key, view)
      if view[0].is_a?(RbString)
        view[1].sync()
        next
      array = view[0]
      ptr = ossl_ptr(view[1])
      saved = view[2]
      i = 0
      while i < saved.size && i < array.size
        id = ossl_ld64(ptr, i * 8)
        current = encode(array[i])
        if id != saved[i]
          @vm.check_array_mutable(array)
          array[i] = decode(id)
        elsif current != saved[i]
          id = current
          ossl_st64(ptr, i * 8, current)
        saved[i] = id
        i += 1

  -> array_view(array, views)
    key = wvalue_bits(array) ## int
    if !views.has_key?(key)
      buffer = ByteArray.new((array.size + 1) * 8)
      saved = []
      ptr = ossl_ptr(buffer)
      i = 0
      while i < array.size
        id = encode(array[i])
        ossl_st64(ptr, 8 * i, id)
        saved.push(id)
        i += 1
      views[key] = [array, buffer, saved]
    ossl_ptr(views[key][1])

  -> proc_for(entry, target, data, outer)
    callback = RbExtensionProc.new(self, entry, target, data, outer)
    RbProc.new([[:splat, nil]], nil, @vm.top_env, data, false, callback, 0)

  -> range_parts(obj, sequence, env)
    if sequence && obj.is_a?(RbEnumerator) && obj.sequence != nil
      seq = obj.sequence
      return [seq.start, seq.limit, seq.stride, seq.exclude]
    return [obj.lo, obj.hi, 1, obj.excl] if obj.is_a?(RbRange)
    return nil if !rb_truthy?(@vm.call_method(obj, "respond_to?", [RbSym.new("begin")], RB_EMPTY_KW, nil, env))
    return nil if !rb_truthy?(@vm.call_method(obj, "respond_to?", [RbSym.new("end")], RB_EMPTY_KW, nil, env))
    lo = @vm.call_method(obj, "begin", [], RB_EMPTY_KW, nil, env)
    hi = @vm.call_method(obj, "end", [], RB_EMPTY_KW, nil, env)
    excl = @vm.call_method(obj, "exclude_end?", [], RB_EMPTY_KW, nil, env)
    [lo, hi, 1, rb_truthy?(excl)]

  -> range_span(obj, sequence, length, err, env)
    parts = range_parts(obj, sequence, env)
    return false if parts == nil
    step = parts[2] == nil ? 1 : @vm.rb_to_long(parts[2], env)
    lo = parts[0]
    hi = parts[1]
    excl = parts[3]
    if step < 0
      if excl && hi != nil
        hi = @vm.rb_to_long(hi, env) + 1
        excl = false
      temp = lo
      lo = hi
      hi = temp
    span = @vm.arrays.bounds(RbRange.new(lo, hi, excl), length, env)
    start = span[0]
    size = span[1]
    strict = err == 0 && (step < -1 || step > 1)
    clamp = !strict && (err == 0 || err == 2)
    if start < 0 || (clamp && start > length) || (strict && (start > length || size > length))
      @vm.raise_exc("RangeError", rb_inspect(obj) + " out of range") if strict || (!sequence && err != 0)
      return [nil, nil, step]
    size = length - start if clamp && start + size > length
    [start, size, step]

  -> c_string(ptr)
    return "" if ptr == 0
    size = rb_cstr_length(ptr)
    return "" if size == 0
    copy = rb_pages_read(ptr, 0, size)
    @vm.raise_exc("NoMemoryError", "cannot copy string") if copy == 0
    wvalue_from_bits(copy)

  # Each word contributes wordsize * 8 - nails significant bits.
  # Word order and byte order are independent.
  -> pack_integer(value, ptr, options, env)
    num = @vm.rb_to_int(value, env)
    words = ossl_ld64(options, 0)
    width = ossl_ld64(options, 8)
    nails = ossl_ld64(options, 16)
    flags = ossl_ld64(options, 24)
    bits = width * 8 - nails
    word_order = flags & 3
    byte_order = flags & 112
    if words < 0 || width < 1 || nails < 0 || bits <= 0 || words * width >= (1 << 47)
      @vm.raise_exc("ArgumentError", "invalid word size or count")
    if (flags & 0x4f3) != flags || word_order == 3 || (word_order == 0 && words > 1) || (byte_order != 16 && byte_order != 32 && byte_order != 64)
      @vm.raise_exc("ArgumentError", "invalid pack flags")
    twos = (flags & 128) != 0
    magnitude = num < 0 ? -num : num
    remaining = twos ? num : magnitude
    sign = num == 0 ? 0 : (num < 0 ? -1 : 1)
    data = StringBuffer()
    i = 0
    while i < words
      word = word_order == 1 ? words - 1 - i : i
      j = 0
      while j < width
        offset = (byte_order == 16 ? width - 1 - j : j) * 8
        n = bits - offset
        byte = 0
        if n > 0
          byte = (remaining >> (word * bits + offset)) & (n >= 8 ? 255 : (1 << n) - 1)
        data << rb_byte_string(byte)
        j += 1
      i += 1
    bytes = data.to_s
    rb_pages_write(ptr, 0, wvalue_bits(bytes), bytes.size) if bytes.size > 0
    overflow = (twos && num < 0 ? magnitude - 1 : magnitude).bit_length > words * bits
    overflow ? sign * 2 : sign

  -> coerce(op, x, y, method, env)
    pair = nil
    if rb_truthy?(@vm.call_method(y, "respond_to?", [RbSym.new("coerce"), true], RB_EMPTY_KW, nil, env))
      pair = @vm.call_method(y, "coerce", [x], RB_EMPTY_KW, nil, env)
    result = nil
    if pair.is_a?(Array) && pair.size == 2
      result = @vm.call_method(pair[0], rb_to_s(method), [pair[1]], RB_EMPTY_KW, nil, env)
    elsif op == "coerce_bin" || pair != nil
      @vm.raise_exc("TypeError", "coerce must return \[x, y]")
    if op == "coerce_relop" && result == nil
      @vm.raise_exc("ArgumentError", "comparison failed")
    result

  -> frozen_error(obj, env)
    key = wvalue_bits(obj) ## int
    if @inspecting.has_key?(key)
      @vm.frozen_error(obj, " ...")
    @inspecting[key] = true
    begin
      text = @vm.call_method(obj, "inspect", [], RB_EMPTY_KW, nil, env)
      @vm.frozen_error(obj, rb_to_s(text))
    ensure
      @inspecting.delete(key)

  -> keywords(args)
    kw = {}
    if args.size > 0
      hash = @vm.require_hash(args.pop(), @vm.top_env)
      hash.entries.each ->(pair) @vm.keyword_entry(args, kw, pair[0], pair[1])
    kw

  # Numeric tags correspond to ruby/value.h. Handle immediates here too
  # so a large Integer never gets confused with a heap object.
  -> type_of(obj)
    return 17 if obj == nil
    return 18 if obj == true
    return 19 if obj == false
    return 20 if obj.is_a?(RbSym)
    return obj >= RB_FIXNUM_MIN && obj <= RB_FIXNUM_MAX ? 21 : 10 if obj.is_a?(Integer)
    return 2 if obj.is_a?(RbClass)
    return 3 if obj.is_a?(RbModule)
    return 4 if obj.is_a?(Float)
    return 5 if obj.is_a?(RbString)
    return 6 if obj.is_a?(RbRegexp)
    return 7 if obj.is_a?(Array)
    return 8 if obj.is_a?(RbHash)
    return 13 if obj.is_a?(RbMatchData)
    return 14 if obj.is_a?(RbComplex)
    return 15 if obj.is_a?(RbRational)
    if obj.is_a?(RbObject)
      return 9 if obj.klass.struct_members != nil
      return 11 if obj.klass.subclass_of?(@vm.c_io)
      return 12 if obj.klass.subclass_of?(@vm.constants["Time"]) || @wrapped.has_key?(wvalue_bits(obj) ## int)
      return 1
    return 1 if obj.is_a?(RbException)
    return 9 if obj.is_a?(RbRange)
    12

  -> read_hook(name, env)
    hook = @global_hooks[name]
    if hook[2] != 0
      return invoke(hook[0], hook[2], -6, @vm.symbols.intern(name), [], nil, env, hook[1])
    return decode(ossl_ld64(hook[1], 0)) if hook[1] != 0
    hook[4] == 2 ? false : nil

  -> write_hook(name, value, env)
    hook = @global_hooks[name]
    if hook[3] != 0
      invoke(hook[0], hook[3], -7, @vm.symbols.intern(name), [value], nil, env, hook[1])
    elsif hook[4] != 0
      @vm.raise_exc("NameError", name + " is a read-only variable")
    elsif hook[1] != 0
      ossl_st64(hook[1], 0, encode(value))

  -> debug_frames(frame, env)
    trace = @vm.trace
    locations = []
    rows = []
    i = trace.depth - 1
    if i >= 0 && frame.method != nil
      info = trace.metadata(i, false)
      native = RbTraceMetadata.new(info.path, info.lineno, frame.method.name, nil, nil, 0, info.absolute_path, nil)
      locations.push(RbTraceLocation.new(trace.location, native))
      rows.push([frame.receiver, frame.method.owner, nil, nil])
    while i >= 0
      caller = trace.caller_at(i)
      site = trace.site_at(trace.depth - 1 - i)
      locations.push(trace.frame(i))
      if caller != nil
        rows.push([caller.self_obj, caller.get("__super_owner__"), RbBinding.new(caller, site), nil])
      else
        rows.push([nil, nil, nil, nil])
      i -= 1
    [locations, rows]

  -> dispatch(entry, request, block, views, env, frame)
    op = ossl_read_cstr(ossl_ld64(request, 0))
    recv = decode(ossl_ld64(request, 8))
    name = c_string(ossl_ld64(request, 16))
    count = ossl_ld64(request, 24)
    ptr = ossl_ld64(request, 32)
    extra = ossl_ld64(request, 40)
    case op
    when "thread_create"
      # An extension may pass either a VALUE or an opaque void*. Keep the
      # object alive across the return from C and re-encode it on entry.
      captured = @objects.has_key?(ptr) ? [decode(ptr)] : []
      start = ->(args, kw)
        invoke(entry, extra, -9, ptr, captured, nil, env)
      handler = RbProc.new([], nil, env, recv, false, start, 0)
      return encode(@vm.tasks.initialize_thread(RbObject.new(recv), [], handler))
    when "native_wait"
      task = @vm.tasks.current
      before = task.wake_count
      @vm.tasks.pause(~0.001)
      return task.wake_count == before ? 0 : 1
    when "io_descriptor" then return @vm.files.native_descriptor(recv)
    when "io_mode" then return @vm.files.native_mode(recv)
    when "io_wait"
      ready = RbIOWait.new(@vm, @vm.files, env).wait(recv, "wait", [decode(count), decode(extra)])
      return ready == nil ? 0 : encode(ready)
    when "io_open"
      path = decode(ossl_ld64(ptr, 0))
      timeout = decode(ossl_ld64(ptr, 8))
      internal = decode(ossl_ld64(ptr, 16))
      external = decode(ossl_ld64(ptr, 24))
      return encode(@vm.files.open_descriptor(recv, count, extra, path, timeout, internal, external, env))
    when "constant"
      if name == "fatal"
        @fatal = RbClass.new("fatal", @vm.c_exception) if @fatal == nil
        return encode(@fatal)
      return encode(path_to_class(name, env))
    when "const_defined", "const_defined_at"
      return @vm.names.owner(recv, rb_to_s(decode(extra)), op == "const_defined", op == "const_defined") == nil ? 0 : 1
    when "const_get", "const_get_at", "const_get_from"
      return encode(@vm.names.get(recv, rb_to_s(decode(extra)), env, op != "const_get_at", false, op == "const_get"))
    when "const_set"
      @vm.names.assign(recv, rb_to_s(decode(extra)), decode(ossl_ld64(ptr, 0)), env.call_site)
      return 8
    when "class_new"
      @vm.check_superclass(recv)
      cls = RbClass.new("", recv)
      cls.name = "#<Class:0x" + (wvalue_bits(cls) & 0xffffffffffff).to_s(16) + ">"
      return encode(cls)
    when "allocator_set"
      @has_allocators = true
      key = wvalue_bits(recv) ## int
      @allocators[key] = [entry, extra]
      return 8
    when "allocator_get"
      alloc = allocator(recv)
      return alloc == nil ? extra : alloc[1]
    when "default_alloc"
      return encode(@vm.dispatch_builtin(recv, "allocate", [], RB_EMPTY_KW, nil, env, true)[1])
    when "wrap"
      return encode(wrap(recv, ptr, extra, count, env))
    when "wrapped"
      key = wvalue_bits(recv) ## int
      return @wrapped.has_key?(key) ? @wrapped[key][1] : 0
    when "check_type"
      if type_of(recv) != count || (count == 12 && extra != 0)
        expected = "None Object Class Module Float String Regexp Array Hash Struct Integer IO Data MatchData Complex Rational None NilClass TrueClass FalseClass Symbol Integer".split(" ")[count]
        actual = recv == nil || recv == true || recv == false ? rb_inspect(recv) : @vm.class_of(recv).name
        @vm.raise_exc("TypeError", "wrong argument type " + actual + " (expected " + expected + ")")
      return 8
    when "int_value" then return encode(@vm.rb_to_int(recv, env))
    when "any_to_s"
      return encode(RbString.new("#<" + @vm.class_of(recv).name + ":0x" + (wvalue_bits(recv) & 0xffffffffffff).to_s(16) + ">"))
    when "ivar_list"
      out = []
      if recv.is_a?(RbModule)
        recv.cvars.each ->(key, val)
          out.push(@vm.symbols.intern(key))
          out.push(val)
      @vm.ivars_for(recv).each ->(key, val)
        if !key.starts_with?("__")
          out.push(@vm.symbols.intern(key))
          out.push(val)
      return encode(out)
    when "ivar_get" then return encode(@vm.ivars_for(recv)[name])
    when "ivar_set" then return encode(@vm.write_ivar(recv, name, decode(extra)))
    when "ivar_defined" then return encode(@vm.ivars_for(recv).has_key?(name))
    when "copy_ivars", "free_ivars"
      @vm.check_ivar_write(recv)
      vars = @vm.ivars_for(recv, true)
      vars.keys.each ->(key) vars.delete(key) if key.starts_with?("@")
      if op == "copy_ivars"
        @vm.ivars_for(decode(extra)).each ->(key, value) vars[key] = value if key.starts_with?("@")
      return 8
    when "convert", "check_convert", "check_integer"
      integer = op == "check_integer"
      return encode(recv) if integer ? recv.is_a?(Integer) : type_of(recv) == count
      method = c_string(ptr)
      value = nil
      if rb_truthy?(@vm.call_method(recv, "respond_to?", [@vm.symbols.intern(method), true], RB_EMPTY_KW, nil, env))
        value = @vm.call_method(recv, method, [], RB_EMPTY_KW, nil, env)
      return value.is_a?(Integer) ? encode(value) : 8 if integer
      return 8 if value == nil && op == "check_convert"
      if type_of(value) != count
        @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(recv).name + " into " + name)
      return encode(value)
    when "bound"
      method = @vm.alias_target(recv, name, env)
      return method != nil && !method.undefined && (count == 0 || method.visibility != "private") ? 1 : 0
    when "inherited"
      if !recv.is_a?(RbModule) || !decode(extra).is_a?(RbModule)
        @vm.raise_exc("TypeError", "compared with non class/module")
      return encode(@vm.call_method(recv, "<=", [decode(extra)], RB_EMPTY_KW, nil, env))
    when "equal"
      other = decode(extra)
      return encode(rb_identical?(recv, other) || rb_truthy?(@vm.call_method(recv, "==", [other], RB_EMPTY_KW, nil, env)))
    when "flags"
      key = wvalue_bits(recv) ## int
      flags = @user_flags.has_key?(key) ? @user_flags[key][1] : 0
      frozen = @vm.dispatch_builtin(recv, "frozen?", [], RB_EMPTY_KW, nil, env)[1]
      return flags | (frozen ? 2048 : 0) | type_of(recv)
    when "set_flags"
      key = wvalue_bits(recv) ## int
      if (extra & 2048) != 0
        @vm.dispatch_builtin(recv, "freeze", [], RB_EMPTY_KW, nil, env)
      elsif rb_has_ivars?(recv)
        recv.frozen = false
      @user_flags[key] = [recv, extra & -4096]
      return 8
    when "class_name"
      return encode(RbString.new(recv.name))
    when "superclass"
      return recv.is_a?(RbClass) && recv.superclass != nil ? encode(recv.superclass) : 0
    when "class_real"
      return encode(recv.attached == nil ? recv : @vm.class_of(recv.attached))
    when "undef_method"
      @vm.undefine(recv, name, env, true)
      return 8
    when "type" then return type_of(recv)
    when "class", "module"
      return encode(namespace(recv, name, decode(extra), op == "module"))
    when "method", "private", "protected", "singleton", "module_function", "notimplemented"
      if op == "singleton" || op == "module_function"
        define(@vm.singleton_class_of(recv), name, entry, extra, count, "public")
      if op != "singleton"
        visibility = op == "method" ? "public" : (op == "module_function" ? "private" : op)
        define(recv, name, entry, extra, count, op == "notimplemented" ? "public" : visibility)
        recv.methods[name].undefined = true if op == "notimplemented"
      return 8
    when "handled"
      frame.saved = frame.signal
      frame.signal = nil
      return 8
    when "jump"
      raise frame.saved if frame.saved != nil
      @vm.raise_exc("RuntimeError", "invalid jump state")
    when "sourcefile", "sourceline"
      site = env.call_site
      return site == nil ? 0 : site.line if op == "sourceline"
      return encode(site == nil || site.filename == nil ? nil : RbString.new(site.filename))
    when "iter_break"
      raise RbSignal.new(:block_break, recv, env.break_id) if env.break_id > 0
      raise RbSignal.new(:break, recv)
    when "end_proc"
      handler = ->(args, kw)
        invoke(entry, extra, -8, recv, [], nil, env)
      @vm.at_exit_blocks.push(RbProc.new([], nil, env, recv, false, handler, 0))
      return 8
    when "block_lambda"
      site = env.call_site
      return encode(block) if block != nil && (site == nil || site.kind != :call || site.c[3] == nil)
      return encode(@vm.dispatch_kernel_object(frame.receiver, "lambda", [], RB_EMPTY_KW, block, env)[1])
    when "eval"
      return encode(@vm.dispatch_kernel_object(env.self_obj, "eval", [recv], RB_EMPTY_KW, nil, env)[1])
    when "warning"
      if count == 0 || @vm.warnings[name]
        @vm.builtin_warning(recv.data, env)
      return 8
    when "backtrace"
      return encode(@vm.trace.read("caller", [0], env))
    when "proc_new"
      return encode(proc_for(entry, extra, recv, nil))
    when "proc?" then return encode(recv.is_a?(RbProc))
    when "keywords?" then return frame.keywords ? 1 : 0
    when "frame_name" then return frame.method == nil ? 0 : encode(@vm.symbols.intern(frame.method.name))
    when "errinfo" then return encode(frame.error)
    when "set_errinfo"
      @vm.raise_exc("TypeError", "assigning non-exception to $!") if recv != nil && !recv.is_a?(RbException)
      frame.error = recv
      frame.signal = nil
      frame.saved = nil
      return 8
    when "exc_raise"
      exc = @vm.errors.prepare([recv], RB_EMPTY_KW, env, @vm.last_exc)
      raise RbSignal.new(:raise, nil, 0, exc)
    when "frozen_error" then frozen_error(recv, env)
    when "global_get", "global_set", "define_global"
      name = "$" + name if !name.starts_with?("$")
      return encode(@vm.read_global(name, env)) if op == "global_get"
      return encode(@vm.write_global(name, recv, env)) if op == "global_set"
      @addresses[ptr] = true if ptr != 0
      @global_hooks[name] = [entry, ptr, ossl_ld64(extra, 0), ossl_ld64(extra, 8), count]
      @vm.globals[name] = nil
      return 8
    when "debug_frames" then return encode(debug_frames(frame, env))
    when "region"
      @regions[ptr] = count
      return 8
    when "gc_address"
      if count == 0
        @addresses.delete(ptr)
      else
        @addresses[ptr] = true
      return 8
    when "gc_mark"
      @marked[extra] = true if @objects.has_key?(extra)
      return 8
    when "gc_adjust"
      @vm.space.adjust_memory(count)
      return 8
    when "tracepoint"
      return encode(tracepoint(entry, extra, ptr, count, recv, env))
    when "backref"
      return encode(env.match_cell[0])
    when "set_backref"
      if recv != nil && !recv.is_a?(RbMatchData)
        @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(recv).name + " (expected MatchData)")
      env.match_cell[0] = recv
      return 8
    when "range_parts"
      return encode(range_parts(recv, extra != 0, env))
    when "range_span", "sequence_span"
      return encode(range_span(recv, op == "sequence_span", count, extra, env))
    when "string_value", "string_cstr"
      value = @vm.require_string(recv, env)
      if op == "string_cstr"
        width = 1
        width = 2 if value.encoding.name.starts_with?("UTF-16")
        width = 4 if value.encoding.name.starts_with?("UTF-32")
        zero = rb_padding(rb_byte_string(0), width)
        i = 0
        while i + width <= value.data.size
          @vm.raise_exc("ArgumentError", "string contains null byte") if value.data.slice(i, width) == zero
          i += width
      return encode(value)
    when "init_slots"
      @vm.records.initialize_slots(recv, decode(extra))
      return 8
    when "symbol?" then return recv.is_a?(RbSym) ? 1 : 0
    when "check_symbol", "to_symbol"
      return encode(recv) if recv.is_a?(RbSym)
      str = @vm.require_string(recv, env)
      return encode(@vm.symbols.lookup(str.data, str.encoding)) if op == "check_symbol"
      return encode(@vm.symbols.intern(str.data, str.encoding))
    when "const_id"
      return @vm.names.valid_name?(recv.name) ? 1 : 0
    when "time_at"
      return encode(@vm.clock.construct(@vm.constants["Time"], "at", decode(extra), RB_EMPTY_KW, env))
    when "encoding_alias"
      return @vm.encodings.add_alias(name, c_string(ptr))
    when "encoding_dummy"
      return @vm.encodings.add_dummy(name)
    when "encoding_char"
      bytes = rb_character_bytes(count, recv)
      @vm.raise_exc("ArgumentError", "invalid codepoint") if bytes == nil
      return encode(RbString.new(bytes, recv))
    when "encoding_scalar"
      pair = recv.data.size > 0 ? rb_read_scalar(recv.data, 0, recv.encoding) : [nil, 0]
      @vm.raise_exc("ArgumentError", "invalid byte sequence in " + recv.encoding.name) if pair[0] == nil
      return encode(pair)
    when "encoding_alnum", "encoding_space"
      bytes = rb_character_bytes(count, recv)
      return 0 if bytes == nil
      cp = rb_read_scalar(bytes, 0, recv)[0]
      return 0 if cp == nil
      return Codepoint.new(cp).alnum?() ? 1 : 0 if op == "encoding_alnum"
      return Codepoint.new(cp).whitespace?() ? 1 : 0
    when "encoding_id"
      enc = rb_object_encoding(recv)
      return enc == nil ? -1 : enc.id
    when "encoding_at"
      return 8 if count < 0 || count >= @vm.encodings.list.size
      return encode(@vm.encodings.list[count])
    when "encoding_find"
      enc = @vm.encodings.try_lookup(name)
      return enc == nil ? -1 : enc.id
    when "encoding_set"
      @vm.frozen_error(recv) if recv.is_a?(RbSym)
      if !recv.is_a?(RbString) && !recv.is_a?(RbRegexp)
        @vm.raise_exc("ArgumentError", "cannot set encoding on non-encoding capable object")
      @vm.raise_exc("ArgumentError", "unknown encoding index") if count < 0 || count >= @vm.encodings.list.size
      @vm.frozen_error(recv) if recv.frozen
      recv.check_mut!() if recv.is_a?(RbString)
      recv.encoding = @vm.encodings.list[count]
      return encode(recv)
    when "intern"
      return encode(@vm.symbols.intern(name))
    when "basic_class"
      return 0 if recv.is_a?(RbString) && recv.native_storage != nil && recv.native_storage.hidden
      return encode(@vm.lookup_class(recv))
    when "class_of" then return encode(@vm.class_of(recv))
    when "str_encode", "str_convert"
      return encode(transcode(recv, decode(ossl_ld64(ptr, 0)), decode(ossl_ld64(ptr, 8)), count, decode(extra), op == "str_encode", env))
    when "str_interned" then return encode(@vm.intern_string(recv))
    when "str_like" then return encode(RbString.new(decode(extra).data, RB_ENC_BINARY, false, @vm.class_of(recv)))
    when "str_tmp", "str_buf"
      str = RbString.new("", RB_ENC_BINARY)
      state = storage(str)
      state.reserve(count)
      if op == "str_tmp"
        state.hidden = true
        state.resize(count)
      return encode(str)
    when "str_capacity"
      state = storage(recv)
      return state.capacity > recv.data.size ? state.capacity : recv.data.size
    when "str_resize" then return encode(storage(recv).resize(count))
    when "str_modify"
      recv.check_mut!()
      @vm.raise_exc("ArgumentError", "negative expanding string size") if count < 0
      storage(recv).reserve(recv.data.size + count)
      return encode(recv)
    when "str_lock", "str_unlock"
      state = storage(recv)
      @vm.frozen_error(recv) if recv.frozen
      if state.locked == (op == "str_lock")
        @vm.raise_exc("RuntimeError", state.locked ? "temporal locking already locked string" : "temporal unlocking already unlocked string")
      state.locked = op == "str_lock"
      return encode(recv)
    when "reveal"
      storage(recv).hidden = false if recv.is_a?(RbString)
      return encode(recv)
    when "string"
      @vm.raise_exc("ArgumentError", "negative string size") if count < 0
      size = count
      if size == 0 || ptr == 0
        return encode(RbString.new(rb_padding(rb_byte_string(0), size), extra == 1 ? RB_ENC_UTF8 : RB_ENC_BINARY))
      bits = rb_pages_read(ptr, 0, size)
      @vm.raise_exc("NoMemoryError", "cannot allocate Ruby string") if bits == 0
      return encode(RbString.new(wvalue_from_bits(bits), extra == 1 ? RB_ENC_UTF8 : RB_ENC_BINARY))
    when "str_ptr", "str_len"
      @vm.raise_exc("TypeError", "expected String") if !recv.is_a?(RbString)
      return recv.data.size if op == "str_len"
      return string_view(recv, views)
    when "float" then return encode(raw_bits_to_f64(extra))
    when "double"
      if !recv.is_a?(Integer) && !recv.is_a?(Float)
        if recv.is_a?(RbString) || @vm.lookup_method_on(recv, "to_f") == nil && !rb_truthy?(@vm.call_method(recv, "respond_to?", [RbSym.new("to_f")], RB_EMPTY_KW, nil, env)) || recv == nil
          @vm.raise_exc("TypeError", "no implicit conversion to float")
        recv = @vm.call_method(recv, "to_f", [], RB_EMPTY_KW, nil, env)
        @vm.raise_exc("TypeError", "to_f did not return Float") if !recv.is_a?(Float)
      return raw_f64_to_bits(rb_to_f(recv))
    when "char"
      return recv.data.byte_at(0) if recv.is_a?(RbString) && recv.data.size > 0
      return @vm.rb_to_int(recv, env) & 255
    when "zerodiv" then @vm.raise_exc("ZeroDivisionError", "divided by 0")
    when "cmpint"
      @vm.raise_exc("ArgumentError", "comparison failed") if recv == nil
      return 1 if rb_truthy?(@vm.call_method(recv, ">", [0], RB_EMPTY_KW, nil, env))
      return rb_truthy?(@vm.call_method(recv, "<", [0], RB_EMPTY_KW, nil, env)) ? -1 : 0
    when "coerce_bin", "coerce_cmp", "coerce_relop"
      return encode(coerce(op, recv, decode(ossl_ld64(ptr, 0)), decode(extra), env))
    when "pack_integer" then return pack_integer(recv, ptr, extra, env)
    when "abs_bits", "singlebit"
      num = @vm.rb_to_int(recv, env)
      num = -num if num < 0
      return num.bit_length if op == "abs_bits"
      return num != 0 && (num & (num - 1)) == 0 ? 1 : 0
    when "float?" then return recv.is_a?(Float) ? 1 : 0
    when "uint"
      return encode(extra < 0 ? extra + 18446744073709551616 : extra)
    when "int" then return encode(extra)
    when "array_len", "array_ptr"
      @vm.raise_exc("TypeError", "expected Array") if !recv.is_a?(Array)
      return recv.size if op == "array_len"
      return array_view(recv, views)
    when "ary_to_ary"
      return encode(recv) if recv.is_a?(Array)
      if @vm.lookup_method_on(recv, "to_ary") != nil
        converted = @vm.call_method(recv, "to_ary", [], RB_EMPTY_KW, nil, env)
        return encode(converted) if converted.is_a?(Array)
        @vm.raise_exc("TypeError", "to_ary did not return Array") if converted != nil
      return encode([recv])
    when "hash"
      code = @vm.call_method(recv, "hash", [], RB_EMPTY_KW, nil, env)
      number = @vm.rb_to_int(code, env)
      if number < RB_FIXNUM_MIN || number > RB_FIXNUM_MAX
        number = rb_integer_hash(number) & RB_FIXNUM_MAX
      return encode(number)
    when "hash_capacity"
      @vm.raise_exc("RuntimeError", "st_table too big") if extra < 0 || extra > RB_FIXNUM_MAX
      return encode(RbHash.new(@vm))
    when "hash_lookup"
      index = recv.find_idx(decode(ossl_ld64(ptr, 0)))
      return index < 0 ? extra : encode(recv.entries[index][1])
    when "block" then return encode(block)
    when "bad_arguments" then @vm.raise_exc("ArgumentError", "wrong number of arguments")
    when "call_block", "call_with_block", "enum"
      handler = nil
      if op == "call_with_block"
        handler = block
        name = rb_to_s(decode(extra))
      elsif op == "call_block"
        name = rb_to_s(decode(ossl_ld64(extra, 0)))
        handler = proc_for(entry, ossl_ld64(extra, 8), decode(ossl_ld64(extra, 16)), block)
      else
        name = "to_enum"
        if extra != 0
          size_fn = ->(a, kw)
            invoke(entry, extra, 2, recv, [a, nil], nil)
          handler = RbProc.new([], nil, env, recv, false, size_fn, 0)
    when "long", "ulong", "short", "int32", "uint32"
      num = @vm.rb_to_int(recv, env)
      width = op == "short" ? 16 : (op == "long" || op == "ulong" ? 64 : 32)
      unsigned = op == "ulong" || op == "uint32"
      if num.bit_length > (unsigned && num >= 0 ? width : width - 1)
        @vm.raise_exc("RangeError", "integer out of range")
      return num >= 9223372036854775808 ? num - 18446744073709551616 : num
    args = []
    i = 0
    while i < count
      args.push(decode(ossl_ld64(ptr, i * 8)))
      i += 1
    if op == "public"
      return encode(@vm.call_method(recv, "public_send", [decode(extra)] + args, RB_EMPTY_KW, nil, env))
    if op == "call_init"
      @vm.initialize_instance(recv, args, RB_EMPTY_KW, block, env)
      return 8
    if op == "super"
      @vm.raise_exc("NoMethodError", "super called outside of method") if frame.method == nil
      scope = RbEnv.new(env, frame.receiver, block, env.frame_id, env.cref)
      return encode(@vm.dispatch_super(scope, frame.method.owner, frame.method.name, args, RB_EMPTY_KW, block))
    if op == "send" || op == "send_kw" || op == "private_send_kw"
      kw = op == "send" ? RB_EMPTY_KW : keywords(args)
      selector = rb_to_s(decode(ossl_ld64(extra, 0)))
      passed = decode(ossl_ld64(extra, 8))
      if op == "private_send_kw"
        return encode(@vm.call_method(recv, selector, args, kw, passed, env))
      return encode(@vm.public_call(recv, selector, args, kw, passed, env))
    if op == "make_exception"
      return 8 if args.size == 0
      return encode(@vm.errors.prepare(args, RB_EMPTY_KW, env, nil, false))
    if op == "proc_call" || op == "proc_call_kw"
      kw = op == "proc_call_kw" ? keywords(args) : RB_EMPTY_KW
      return encode(@vm.call_proc(recv, args, kw, decode(extra)))
    if op == "call_with_block" || op == "call_block" || op == "enum"
      return encode(@vm.call_method(recv, name, args, RB_EMPTY_KW, handler, env))
    if op == "call"
      name = rb_to_s(decode(extra)) if extra != 0
      # A native callback has no Ruby frame whose locals can be captured.
      if name == "binding" && @vm.lookup_method_on(recv, name) == nil && !recv.is_a?(RbProc)
        @vm.raise_exc("RuntimeError", "Can't create Binding from C level method")
      return encode(@vm.call_method(recv, name, args, RB_EMPTY_KW, nil, env))
    if op == "yield"
      @vm.raise_exc("LocalJumpError", "no block given") if block == nil
      return encode(@vm.call_proc(block, args))
    if op == "data_define"
      recv = @vm.c_data if recv == nil
      if !recv.is_a?(RbClass)
        @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(recv).name + " (expected Class)")
      return encode(@vm.records.define_class(recv, args, RB_EMPTY_KW, nil, env, true))
    if op == "array"
      return encode(args)
    @vm.raise_exc("NotImplementedError", "unknown extension operation " + op)
