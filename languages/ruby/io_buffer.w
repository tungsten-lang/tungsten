# IO::Buffer storage is private to the engine. A slice borrows a region
# and its validity token, never an address supplied by a guest program.
-> rb_page_size(unused) (i64) i64
  ccall_nobox("getpagesize") & 0xffffffff

-> rb_map_pages(fd, size, offset, private_copy, readonly) (i64 i64 i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  flags = private_copy == 1 ? 2 : 1
  if fd == -1
    on macos
      flags |= 0x1000
    on linux
      flags |= 0x20
  protection = readonly == 1 ? 1 : 3
  addr = ccall_nobox("mmap", 0 ## i64, size, protection, flags, fd, offset) ## i64
  return 0 if addr == -1
  addr

-> rb_unmap_pages(addr, size) (i64 i64) i64
  ccall_nobox("munmap", addr, size) & 0xffffffff

-> rb_pages_read(addr, start, length) (i64 i64 i64) i64
  copy = ccall_nobox("malloc", length + 1) ## i64
  return 0 if copy == 0
  ccall_nobox("memcpy", copy, addr + start, length)
  ccall_nobox("w_rt_string_take", copy, length)

-> rb_pages_write(addr, start, data, length) (i64 i64 i64 i64) i64
  source = ccall_nobox("w_string_byte_ptr", data) ## i64
  ccall_nobox("memcpy", addr + start, source, length)
  length

+ RbBufferRegion
  ro :size, :external_string, :file

  -> new(@vm, @size, @flags, @string, fd, offset)
    @address = 0
    @file = fd >= 0
    @external_string = @string != nil
    if @size > 0 && (@flags & 4) != 0 && rb_native_posix?()
      private_copy = (@flags & 8) == 0 ? 1 : 0
      readonly = (@flags & 128) == 0 ? 0 : 1
      @address = rb_map_pages(fd, @size, offset, private_copy, readonly)
      @vm.raise_exc("IO::Buffer::AllocationError", "Could not allocate buffer!") if @address == 0
    elsif @string == nil
      @string = RbString.new(rb_padding(rb_byte_string(0), @size), RB_ENC_BINARY)

  -> release
    if @address != 0
      rb_unmap_pages(@address, @size)
      @address = 0
    @string = nil

  -> check(start, length)
    if start < 0 || length < 0 || start > @size || length > @size - start
      @vm.raise_exc("ArgumentError", "Specified offset+length exceeds buffer size!")
    if @address == 0 && (@string == nil || @string.data.size < start + length)
      @vm.raise_exc("IO::Buffer::InvalidatedError", "Buffer has been invalidated!")

  -> read(start, length)
    check(start, length)
    return "" if length == 0
    return @string.data.slice(start, length) if @address == 0
    bits = rb_pages_read(@address, start, length)
    @vm.raise_exc("IO::Buffer::AllocationError", "Could not allocate buffer!") if bits == 0
    wvalue_from_bits(bits)

  -> write(start, data)
    length = data.size
    check(start, length)
    @vm.raise_exc("IO::Buffer::AccessError", "Buffer is not writable!") if (@flags & 128) != 0
    if @address == 0
      old = @string.data
      @string.data = old.slice(0, start) + data + old.slice(start + length, old.size - start - length)
    elsif length > 0
      rb_pages_write(@address, start, wvalue_bits(data), length)
    length

+ RbBufferView
  ro :region, :start, :length, :flags, :token, :slice
  rw :locked

  -> new(@region, @start, @length, @flags, token = nil)
    @slice = token != nil
    @token = @slice ? token : [true]
    @locked = false

  -> invalidate(transfer = false)
    if !@slice && @region != nil && !@region.external_string
      @token[0] = false
      @region.release() if !transfer
    nil

  -> describe
    # Use the storage identity in place of a process address.
    id = @region == nil ? 0 : (wvalue_bits(@region) & 0xffffffffffff) + @start
    text = "#<IO::Buffer 0x" + rb_padded(id.to_s(16), 16, "0") + "+" + @length.to_s
    text += " NULL" if @region == nil
    text += " EXTERNAL" if (@flags & 1) != 0
    text += " INTERNAL" if (@flags & 2) != 0
    text += " MAPPED" if (@flags & 4) != 0
    text += " FILE" if !@slice && @region != nil && @region.file
    text += " SHARED" if (@flags & 8) != 0
    text += " LOCKED" if @locked
    text += " PRIVATE" if (@flags & 64) != 0
    text += " READONLY" if (@flags & 128) != 0
    text += " SLICE" if @slice || (@region != nil && @region.external_string)
    RbString.new(text + ">")

+ RbIOBuffers
  ro :klass

  -> new(@vm, io, error_class)
    @native = rb_native_posix?()
    @page = @native ? rb_page_size(0) : 4096
    @klass = RbClass.new("IO::Buffer", @vm.c_object)
    io.constants["Buffer"] = @klass
    flags = {"PAGE_SIZE" => @page, "DEFAULT_SIZE" => 65536, "EXTERNAL" => 1, "INTERNAL" => 2, "MAPPED" => 4, "SHARED" => 8, "LOCKED" => 32, "PRIVATE" => 64, "READONLY" => 128}
    flags.merge!({"LITTLE_ENDIAN" => 4, "BIG_ENDIAN" => 8, "HOST_ENDIAN" => 4, "NETWORK_ENDIAN" => 8})
    flags.each ->(key, value) @klass.constants[key] = value
    ["LockedError", "AllocationError", "AccessError", "InvalidatedError"].each ->(name)
      @klass.constants[name] = RbClass.new("IO::Buffer::" + name, error_class)

  -> integer(value, field)
    @vm.raise_exc("TypeError", "not an Integer") if !value.is_a?(Integer)
    @vm.raise_exc("ArgumentError", field + " can't be negative!") if value < 0
    @vm.raise_exc("RangeError", "integer too big") if value > (1 << 63) - 1
    value

  -> wrap(view)
    obj = RbObject.new(@klass)
    obj.ivars["__io_buffer__"] = view
    obj

  -> empty
    RbBufferView.new(nil, 0, 0, 0)

  -> allocate_view(size, flags)
    return empty() if size == 0
    flags = size >= @page ? 4 : 2 if flags == nil
    if (flags & 6) == 0 || size >= (1 << 47)
      @vm.raise_exc("IO::Buffer::AllocationError", "Could not allocate buffer!")
    region = RbBufferRegion.new(@vm, size, flags, nil, -1, 0)
    RbBufferView.new(region, 0, size, flags)

  -> construct(name, args, blk, env)
    case name
    when "new"
      size = args.size == 0 ? 65536 : integer(args[0], "Size")
      flags = args.size > 1 ? integer(args[1], "Flags") : nil
      return [true, wrap(allocate_view(size, flags))]
    when "map"
      @vm.raise_exc("NotImplementedError", "native mapping unavailable") if !@native
      file = args[0]
      if !file.is_a?(RbObject) || !file.klass.subclass_of?(@vm.c_io)
        @vm.raise_exc("TypeError", "expected IO")
      stat = @vm.call_method(file, "stat", [], RB_EMPTY_KW, nil, env)
      size = stat.ivars["__data__"].size
      offset = args.size < 3 ? 0 : integer(args[2], "Offset")
      length = args.size < 2 || args[1] == nil ? size - offset : integer(args[1], "Size")
      flags = args.size < 4 ? 0 : integer(args[3], "Flags")
      flags = (flags & 128) | 4 | ((flags & 64) == 0 ? 9 : 64)
      if offset > size || length > size - offset || offset % @page != 0
        @vm.raise_exc("ArgumentError", "invalid mapping range")
      fh = file.ivars["__file__"]
      @vm.raise_exc("IOError", "not a regular file") if fh == nil || fh.is_a?(RbPipeEnd)
      region = RbBufferRegion.new(@vm, length, flags, nil, rb_stream_fd(fh.stream()), offset)
      return [true, wrap(RbBufferView.new(region, 0, length, flags))]
    when "for", "string"
      if name == "string"
        @vm.raise_exc("LocalJumpError", "no block given") if blk == nil
        string = RbString.new(rb_padding(rb_byte_string(0), integer(args[0], "Size")), RB_ENC_BINARY)
      else
        string = @vm.require_string(args[0], env)
      flags = string.frozen || blk == nil ? 129 : 1
      string = string.dup() if blk == nil && !string.frozen
      region = RbBufferRegion.new(@vm, string.data.size, flags, string, -1, 0)
      obj = wrap(RbBufferView.new(region, 0, region.size, flags))
      return [true, obj] if blk == nil
      begin
        result = @vm.call_proc(blk, [obj])
      ensure
        obj.ivars["__io_buffer__"] = empty()
      return [true, name == "string" ? string : result]
    else
      return [false, nil]

  -> bounds(view, start, length)
    @vm.raise_exc("IO::Buffer::InvalidatedError", "Buffer has been invalidated!") if !view.token[0]
    if start < 0 || length < 0 || start > view.length || length > view.length - start
      @vm.raise_exc("ArgumentError", "Specified offset+length exceeds buffer size!")
    view.start + start

  -> resize(obj, view, size)
    @vm.raise_exc("IO::Buffer::LockedError", "Cannot resize locked buffer!") if view.locked
    @vm.raise_exc("IO::Buffer::AccessError", "Cannot resize external buffer!") if (view.flags & 1) != 0
    flags = (view.flags & 2) != 0 ? 2 : nil
    on linux
      flags = 4 if (view.flags & 4) != 0 && !view.region.file
    n = size < view.length ? size : view.length
    start = bounds(view, 0, n)
    data = n == 0 ? "" : view.region.read(start, n)
    fresh = allocate_view(size, flags)
    fresh.region.write(0, data) if n > 0
    view.invalidate()
    obj.ivars["__io_buffer__"] = fresh
    obj

  -> get_bytes(view, args, env)
    offset = args.size < 1 ? 0 : integer(args[0], "Offset")
    length = args.size < 2 || args[1] == nil ? view.length - offset : integer(args[1], "Length")
    start = bounds(view, offset, length)
    enc = args.size > 2 ? @vm.encodings.find(args[2], env) : RB_ENC_BINARY
    RbString.new(length == 0 ? "" : view.region.read(start, length), enc)

  -> set_bytes(view, args, env)
    source = @vm.require_string(args[0], env).data
    offset = args.size < 2 ? 0 : integer(args[1], "Offset")
    skip = args.size < 4 ? 0 : integer(args[3], "Source offset")
    length = args.size < 3 || args[2] == nil ? source.size - skip : integer(args[2], "Length")
    start = bounds(view, offset, length)
    @vm.raise_exc("ArgumentError", "Specified offset+length exceeds source size!") if length > source.size - skip
    return 0 if length == 0
    view.region.write(start, source.slice(skip, length))

  -> element_format(type)
    name = rb_to_s(type)
    case name
    when "u8", "U8" then return ["C",1]
    when "s8", "S8" then return ["c",1]
    when "u16" then return ["v",2]
    when "U16" then return ["n",2]
    when "s16" then return ["s<",2]
    when "S16" then return ["s>",2]
    when "u32" then return ["V",4]
    when "U32" then return ["N",4]
    when "s32" then return ["l<",4]
    when "S32" then return ["l>",4]
    when "u64" then return ["Q<",8]
    when "U64" then return ["Q>",8]
    when "s64" then return ["q<",8]
    when "S64" then return ["q>",8]
    when "f32" then return ["e",4]
    when "F32" then return ["g",4]
    when "f64" then return ["E",8]
    when "F64" then return ["G",8]
    else
      @vm.raise_exc("ArgumentError", "Invalid type name: " + name)

  -> elements(obj, view, name, args, blk, env)
    if blk == nil && (name == "each" || name == "each_byte")
      return RbEnumerator.new(nil, obj, name, args)
    byte = name == "each_byte"
    spec = element_format(byte || args.size == 0 ? RbSym.new("U8") : args[0])
    i = byte ? 0 : 1
    offset = args.size <= i ? 0 : integer(args[i], "Offset")
    width = spec[1]
    count = 1
    if name == "each" || byte
      count = args.size <= i + 1 ? (view.length - offset) / width : integer(args[i + 1], "Count")
    start = bounds(view, offset, count * width)
    format = [RbString.new(spec[0])]
    if name == "set_value"
      data = RbPack.new(@vm, env, "pack", format, RB_EMPTY_KW).pack([args[2]])
      view.region.write(start, data.data)
      return offset + width
    i = 0
    while i < count
      if !view.token[0]
        @vm.raise_exc("IO::Buffer::InvalidatedError", "Buffer has been invalidated!")
      data = view.region.read(start + i * width, width)
      if spec[0] == "C"
        value = data.byte_at(0)
      else
        value = RbPack.new(@vm, env, "unpack1", format, RB_EMPTY_KW).unpack(RbString.new(data), nil)
      return value if name == "get_value"
      @vm.call_proc(blk, byte ? [value] : [offset + i * width, value])
      i += 1
    obj

  -> dispatch(obj, name, args, blk, env)
    view = obj.ivars["__io_buffer__"]
    case name
    when "size" then return [true, view.length]
    when "to_s", "inspect" then return [true, view.describe()]
    when "valid?" then return [true, view.token[0]]
    when "empty?" then return [true, view.length == 0]
    when "null?" then return [true, view.region == nil]
    when "external?" then return [true, (view.flags & 1) != 0]
    when "internal?" then return [true, (view.flags & 2) != 0]
    when "mapped?" then return [true, (view.flags & 4) != 0]
    when "shared?" then return [true, (view.flags & 8) != 0]
    when "private?" then return [true, (view.flags & 64) != 0]
    when "readonly?" then return [true, (view.flags & 128) != 0]
    when "locked?" then return [true, view.locked]
    when "locked"
      @vm.raise_exc("IO::Buffer::LockedError", "Buffer already locked!") if view.locked
      @vm.raise_exc("LocalJumpError", "no block given") if blk == nil
      view.locked = true
      begin
        result = @vm.call_proc(blk, [obj])
      ensure
        view.locked = false
      return [true, result]
    when "resize" then return [true, resize(obj, view, integer(args[0], "Size"))]
    when "free", "transfer"
      moving = name == "transfer"
      if view.locked
        @vm.raise_exc("IO::Buffer::LockedError", moving ? "Cannot transfer ownership of locked buffer!" : "Buffer is locked!")
      view.invalidate(moving)
      obj.ivars["__io_buffer__"] = empty()
      if moving
        return [true, wrap(RbBufferView.new(view.region, view.start, view.length, view.flags, view.slice ? view.token : nil))]
      return [true, obj]
    when "slice"
      offset = args.size < 1 ? 0 : integer(args[0], "Offset")
      length = args.size < 2 ? view.length - offset : integer(args[1], "Length")
      start = bounds(view, offset, length)
      return [true, wrap(RbBufferView.new(view.region, start, length, view.flags & 128, view.token))]
    when "get_string" then return [true, get_bytes(view, args, env)]
    when "set_string" then return [true, set_bytes(view, args, env)]
    when "each", "each_byte", "get_value", "set_value" then return [true, elements(obj, view, name, args, blk, env)]
    else
      return [false, nil]
