# Keep the native stream in a private handle. Dir.for_fd shares ownership
# of a live directory descriptor and may never address arbitrary host fds.
-> rb_directory_open(path) (i64) i64
  name = ccall_nobox("w_string_byte_ptr", path) ## i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, name)
  handle = ccall_nobox("opendir", name) ## i64
  return -rb_posix_errno(0) if handle == 0
  handle

-> rb_directory_next(handle) (i64) i64
  entry = ccall_nobox("readdir", handle) ## i64
  return 0 if entry == 0
  offset = 19 ## i64
  on macos
    offset = 21
  name = entry + offset
  rb_pages_read(name, 0, ccall_nobox("strlen", name) ## i64)

-> rb_directory_move(handle, pos) (i64 i64) i64
  if pos == 0
    ccall_nobox("rewinddir", handle)
  else
    ccall_nobox("seekdir", handle, pos)
  0

-> rb_directory_tell(handle) (i64) i64
  ccall_nobox("telldir", handle) ## i64

-> rb_directory_fd(handle) (i64) i64
  ccall_nobox("dirfd", handle) & 0xffffffff

-> rb_directory_close(handle) (i64) i64
  ccall_nobox("closedir", handle) & 0xffffffff

-> rb_directory_change(path, fd, remove) (i64 i64 i64) i64
  rc = 0 ## i64
  if fd >= 0
    ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
    rc = ccall_nobox("fchdir", fd) & 0xffffffff
  else
    name = ccall_nobox("w_string_byte_ptr", path) ## i64
    ccall_nobox("w_sandbox_gate", 0 ## i64, name)
    if remove != 0
      rc = ccall_nobox("rmdir", name) & 0xffffffff
    else
      rc = ccall_nobox("chdir", name) & 0xffffffff
  return rb_posix_errno(0) if rc != 0
  0

# pw_dir follows pw_gecos on both LP64 platforms. Copy the borrowed string
# before the next password database lookup can invalidate it.
-> rb_directory_home(user) (i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  entry = 0 ## i64
  if user == 0
    uid = ccall_nobox("getuid") & 0xffffffff
    entry = ccall_nobox("getpwuid", uid) ## i64
  else
    name = ccall_nobox("w_string_byte_ptr", user) ## i64
    entry = ccall_nobox("getpwnam", name) ## i64
  return 0 if entry == 0
  offset = 32 ## i64
  on macos
    offset = 48
  address = ptr_load_u64(entry + offset) ## i64
  return 0 if address == 0
  rb_pages_read(address, 0, ccall_nobox("strlen", address) ## i64)

+ RbDirectoryHandle < RbPipeEnd
  ro :encoding, :handle
  rw :number

  -> new(vm, @handle, @encoding)
    super(vm, rb_directory_fd(@handle))
    @number = nil

  -> close
    if @handle != 0
      rb_directory_close(@handle)
      @handle = 0
      @closed = true
    nil

+ RbDirectories
  -> new(@vm, @files, @klass)
    @open = {}
    @native = rb_native_posix?()
    methods = "initialize path to_path inspect read each each_child children tell pos seek pos= rewind fileno close chdir".split(" ")
    methods.each ->(name) register(name)

  -> register(name)
    fn = ->(obj, args, kw, block)
      dispatch(obj, name, args, kw, block, @vm.top_env)
    @klass.methods[name] = RbMethod.new(name, [[:splat, nil]], nil, nil, @klass, fn)

  -> close_all
    @open.each ->(fd, stream)
      @files.detach_directory(stream)
      stream.close()
    @open = {}

  -> open(obj, args, kw, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    @vm.raise_exc("NotImplementedError", "directory streams need the native runner") if !@native
    path = @files.path_string(args[0], env)
    encoding = kw["encoding"] == nil ? @vm.encodings.external : @vm.encodings.find(kw["encoding"], env)
    handle = rb_directory_open(wvalue_bits(path.data + rb_byte_string(0)))
    if handle < 0
      error = handle == -20 ? "ENOTDIR" : (handle == -13 ? "EACCES" : "ENOENT")
      @vm.raise_exc("Errno::" + error, "opendir - " + path.data)
    close(obj)
    stream = RbDirectoryHandle.new(@vm, handle, encoding)
    stream.number = @files.attach_directory(stream)
    @open[stream.number] = stream
    obj.ivars["__directory__"] = stream
    obj.ivars["__path__"] = path.dup()
    obj

  -> close(obj)
    stream = obj.ivars["__directory__"]
    if stream != nil
      obj.ivars["__directory__"] = nil
      @vm.raise_exc("Errno::EBADF", "Bad file descriptor - closedir") if stream.handle == 0
      @open.delete(stream.number)
      @files.detach_directory(stream)
      stream.close()
    nil

  -> read_entry(stream)
    @vm.raise_exc("IOError", "closed directory") if stream.handle == 0
    raw = rb_directory_next(stream.handle)
    return nil if raw == 0
    original = RbString.new(wvalue_from_bits(raw), stream.encoding)
    internal = @vm.encodings.internal
    return original if internal == nil || internal == stream.encoding || stream.encoding == RB_ENC_BINARY
    # Failed conversion leaves the original filename readable.
    begin
      data = rb_transcode(@vm, original.data, stream.encoding, internal, RB_EMPTY_KW)
      return RbString.new(data, internal)
    rescue signal
      if signal.is_a?(RbSignal) && signal.kind == :raise && signal.exc.exc_class.starts_with?("Encoding::")
        return original
      raise signal

  -> dispatch(obj, name, args, kw, block, env)
    return open(obj, args, kw, env) if name == "initialize"
    return close(obj) if name == "close"
    path = obj.ivars["__path__"]
    return path == nil ? nil : path.dup() if name == "path" || name == "to_path"
    if name == "inspect"
      return RbString.new("#<" + obj.klass.name + (path == nil ? "" : ":" + path.data) + ">")
    if (name == "each" || name == "each_child") && block == nil
      return RbEnumerator.new(nil, obj, name)
    stream = obj.ivars["__directory__"]
    @vm.raise_exc("IOError", "closed directory") if stream == nil || stream.handle == 0
    case name
    when "chdir" then return change([stream.number], true, block, env)
    when "fileno" then return stream.number
    when "pos", "tell" then return rb_directory_tell(stream.handle)
    when "read" then return read_entry(stream)
    when "rewind", "seek", "pos="
      n = name == "rewind" ? 0 : @vm.rb_to_long(args[0], env)
      rb_directory_move(stream.handle, n)
      return name == "pos=" ? args[0] : obj
    when "each", "each_child", "children", "entries"
      rb_directory_move(stream.handle, 0)
      collect = name == "entries" || name == "children"
      children = name == "children" || name == "each_child"
      result = []
      while true
        value = read_entry(stream)
        break if value == nil
        next if children && (value.data == "." || value.data == "..")
        if collect
          result.push(value)
        else
          @vm.call_proc(block, [value])
      return collect ? result : obj
    nil

  -> home(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    user = 0
    if args.size == 0 || args[0] == nil
      home = Env.get("HOME", nil)
      return RbString.new(home) if home != nil
    else
      name = @vm.require_string(args[0], env).data
      @vm.raise_exc("ArgumentError", "string contains null byte") if name.include?(rb_byte_string(0))
      user = wvalue_bits(name + rb_byte_string(0))
    @vm.raise_exc("NotImplementedError", "user database unavailable") if !@native
    raw = rb_directory_home(user)
    @vm.raise_exc("ArgumentError", "user does not exist") if raw == 0
    RbString.new(wvalue_from_bits(raw))

  -> check_error(code, label)
    return nil if code == 0
    case code
    when 1 then @vm.raise_exc("Errno::EPERM", "Operation not permitted - " + label)
    when 9 then @vm.raise_exc("Errno::EBADF", "Bad file descriptor - " + label)
    when 13 then @vm.raise_exc("Errno::EACCES", "Permission denied - " + label)
    when 20 then @vm.raise_exc("Errno::ENOTDIR", "Not a directory - " + label)
    when 22 then @vm.raise_exc("Errno::EINVAL", "Invalid argument - " + label)
    when 39, 66 then @vm.raise_exc("Errno::ENOTEMPTY", "Directory not empty - " + label)
    else
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + label)

  -> remove(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    path = @files.path(args[0], env)
    if @native
      check_error(rb_directory_change(wvalue_bits(path + rb_byte_string(0)), -1, 1), path)
    else
      File.rmdir(path)
    0

  -> set_directory(path)
    if @native
      check_error(rb_directory_change(wvalue_bits(path + rb_byte_string(0)), -1, 0), path)
    else
      check_error(2, path) if !File.exists?(path)
      check_error(20, path) if !File.directory?(path)
      File.chdir(path)

  -> change(args, by_fd, block, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1 || (by_fd && args.size == 0)
    saved = nil
    prev = nil
    if by_fd
      @vm.raise_exc("NotImplementedError", "fchdir unavailable") if !@native
      number = @vm.rb_to_int(args[0], env)
      check_error(20, "fchdir") if number >= 0 && number <= 2
      check_error(9, "fchdir") if number < 0
      fd = @files.live_descriptor(number, env)
      if block != nil
        saved = rb_directory_open(wvalue_bits("." + rb_byte_string(0)))
        check_error(-saved, ".") if saved < 0
      err = rb_directory_change(0, fd, 0)
      if err != 0
        rb_directory_close(saved) if saved != nil
        check_error(err, "fchdir")
    else
      path = args.size == 0 ? Env.get("HOME", Env.get("LOGDIR", nil)) : @files.path(args[0], env)
      @vm.raise_exc("ArgumentError", "HOME/LOGDIR not set") if path == nil
      prev = File.expand_path(".") if block != nil
      set_directory(path)
    return 0 if block == nil
    begin
      return @vm.call_proc(block, by_fd ? [] : [RbString.new(path)])
    ensure
      if saved != nil
        err = rb_directory_change(0, rb_directory_fd(saved), 0)
        rb_directory_close(saved)
        check_error(err, "fchdir")
      else
        set_directory(prev)

  -> glob(name, args, kw, block, env)
    flags = 0
    patterns = args
    if name == "glob"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
      patterns = args[0].is_a?(Array) ? args[0] : [args[0]]
      flags = @vm.rb_to_int(args[1], env) if args.size == 2
    sorted = kw.has_key?("sort") ? kw["sort"] : true
    @vm.raise_exc("ArgumentError", "expected true or false") if sorted != true && sorted != false
    kw.each ->(key, value)
      if key != "base" && key != "sort"
        @vm.raise_exc("ArgumentError", "unknown keyword: :" + key)
    base = kw["base"] == nil ? "" : @files.path(kw["base"], env)
    single = name == "glob" ? !args[0].is_a?(Array) : args.size == 1
    RbPathGlob.new(@vm, @files, env, flags, sorted, base).collect(patterns, name == "[]" ? nil : block, single)

  -> class_call(name, args, kw, block, env)
    if name == "for_fd"
      fd = @vm.rb_to_int(args[0], env)
      stream = @open[fd]
      @vm.raise_exc("Errno::EBADF", "Bad file descriptor") if stream == nil || stream.handle == 0
      obj = RbObject.new(@klass)
      obj.ivars["__directory__"] = stream
      return obj
    if name == "foreach" || name == "each_child"
      if block == nil
        en = RbEnumerator.new(nil, @klass, name, args)
        en.enum_kw = kw
        return en
    if name == "empty?"
      path = @files.path(args[0], env)
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + path) if !File.exists?(path)
      return false if File.type(path) != "directory"
    obj = open(RbObject.new(@klass), args, kw, env)
    return obj if name == "open" && block == nil
    begin
      return @vm.call_proc(block, [obj]) if name == "open"
      if name == "empty?"
        stream = obj.ivars["__directory__"]
        while true
          item = read_entry(stream)
          return true if item == nil
          return false if item.data != "." && item.data != ".."
      if name == "foreach" || name == "each_child"
        dispatch(obj, name == "foreach" ? "each" : "each_child", [], kw, block, env)
        return nil
      dispatch(obj, name, [], kw, block, env)
    ensure
      close(obj)
