# ioctl's last argument is variadic. Keep its ABI explicit, as for fcntl.
fn rb_ioctl_ptr(fd, request, buffer) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fd32 = trunc i64 %fd to i32
      %ptr = inttoptr i64 %buffer to ptr
      %rc = call i32 (i32, i64, ...) @ioctl(i32 %fd32, i64 %request, ptr %ptr)
      %result = sext i32 %rc to i64
      ret i64 %result
  IR

-> rb_ioctl_result(fd, request, buffer) (i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  rc = rb_ioctl_ptr(fd, request, buffer)
  return -rb_posix_errno(0) if rc == -1
  rc

# File-descriptor operations that do not alter the Ruby stream's position.
+ RbDescriptorOps
  -> new(@vm, @files)
    @native = rb_native_posix?()

  -> descriptor(handle)
    return handle.fd if handle.is_a?(RbPipeEnd)
    rb_stream_fd(handle.stream())

  -> close_on_exec(handle, enable)
    if @native && rb_set_cloexec(descriptor(handle), enable ? 1 : 0) != 0
      @vm.raise_exc("Errno::EBADF", "Bad file descriptor")

  -> offset(value, env)
    n = @vm.rb_to_int(value, env)
    @vm.raise_exc("RangeError", "integer too big to convert to long") if n >= (1 << 63) || n < -(1 << 63)
    n

  -> positional(obj, name, args, env)
    reading = name == "pread"
    if args.size < 2 || args.size > (reading ? 3 : 2)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    mode = obj.ivars["__mode__"]
    handle = obj.ivars["__file__"]
    @vm.raise_exc("NotImplementedError", "native positional IO unavailable") if !@native
    @vm.raise_exc("Errno::ESPIPE", "Illegal seek") if handle.is_a?(RbPipeEnd)
    pos = offset(args[1], env)
    @vm.raise_exc("Errno::EINVAL", "Invalid argument") if pos < 0
    fd = descriptor(handle)
    if reading
      @vm.raise_exc("IOError", "not opened for reading") if !@files.readable?(mode)
      length = offset(args[0], env)
      @vm.raise_exc("ArgumentError", "negative string size (or size too big)") if length < 0
      result = args.size < 3 || args[2] == nil ? RbString.new("", RB_ENC_BINARY) : @vm.require_string(args[2], env)
      return result if length == 0
      result.check_mut!
      available = handle.size - pos
      length = available if length > available
      @vm.raise_exc("EOFError", "end of file reached") if length <= 0
      bits = rb_pread(fd, length, pos)
      @vm.raise_exc("EOFError", "end of file reached") if bits == 0
      result.data = wvalue_from_bits(bits)
      return result
    @vm.raise_exc("IOError", "not opened for writing") if !@files.writable?(mode)
    data = @files.as_string(args[0], env).data
    written = rb_pwrite(fd, wvalue_bits(data), data.size, pos)
    @vm.raise_exc("IOError", "pwrite failed") if written < 0
    written

  -> advise(handle, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || args.size > 3
    @vm.raise_exc("TypeError", "advice must be a Symbol") if !args[0].is_a?(RbSym)
    pos = args.size > 1 ? offset(args[1], env) : 0
    length = args.size > 2 ? offset(args[2], env) : 0
    advice = {"normal" => 0, "random" => 1, "sequential" => 2, "willneed" => 3, "dontneed" => 4, "noreuse" => 5}[args[0].name]
    @vm.raise_exc("NotImplementedError", "Unsupported advice: " + args[0].name) if advice == nil
    if @native && rb_fadvise(descriptor(handle), pos, length, advice) != 0
      @vm.raise_exc("Errno::EINVAL", "Invalid argument")
    nil

  # These Linux requests accept fixed-size, pointer-free structures.
  # A String is both the input and output, with the same minimum space
  # as Ruby's ioctl buffer. Never treat a guest integer as an address.
  -> ioctl(handle, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    request = @vm.rb_to_int(args[0], env)
    # TIOCGWINSZ, FIONREAD, SIOCGIFADDR
    if request != 0x5413 && request != 0x541b && request != 0x8915
      @vm.raise_exc("NotImplementedError", "unsupported ioctl request")
    value = args.size > 1 ? args[1] : nil
    ptr = 0
    storage = nil
    if value != nil && value != false && value != 0
      str = @vm.require_string(value, env)
      str.check_mut!
      length = str.data.size
      size = length < 257 ? 257 : length
      storage = ByteArray.new(size)
      ptr = ossl_ptr(storage)
      rb_pages_write(ptr, 0, wvalue_bits(str.data), length) if length != 0
    rc = rb_ioctl_result(descriptor(handle), request, ptr)
    rb_process_error(@vm, -rc, "ioctl") if rc < 0
    if storage != nil
      bits = rb_pages_read(ptr, 0, storage.size)
      @vm.raise_exc("NoMemoryError", "cannot copy ioctl result") if bits == 0
      str.data = wvalue_from_bits(bits)
    rc

  -> flags(obj, name, args, env)
    handle = obj.ivars["__file__"]
    if name == "close_on_exec="
      close_on_exec(handle, rb_truthy?(args[0]))
      obj.ivars["__cloexec__"] = rb_truthy?(args[0])
      return args[0]
    if name == "close_on_exec?"
      return obj.ivars["__cloexec__"] != false if !@native
      return (rb_get_fd_flags(descriptor(handle), 1) & 1) != 0
    on linux
      return ioctl(handle, args, env) if name == "ioctl" && @native
    if name == "fcntl" && @native
      op = @vm.rb_to_int(args[0], env)
      if op == 1 || op == 3
        bits = rb_get_fd_flags(descriptor(handle), op)
        return bits if op == 1
        # Expose the guest's mode constants on all hosts.
        mode = obj.ivars["__mode__"]
        flags = @files.writable?(mode) ? (@files.readable?(mode) ? 2 : 1) : 0
        flags |= @files.flags["APPEND"] if mode.starts_with?("a")
        flags |= @files.flags["NONBLOCK"] if obj.ivars["__nonblock__"]
        return flags
      if op == 2
        close_on_exec(handle, (@vm.rb_to_int(args[1], env) & 1) != 0)
        return 0
    @vm.raise_exc("NotImplementedError", "unsupported " + name + " operation")
