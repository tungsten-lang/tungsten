# Native POSIX account and host information. passwd/group queries return
# borrowed storage. Copy every field before allowing a Ruby callback or
# another lookup on this cooperative VM.
-> rb_etc_account(action, number, name) (i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  if action == 0
    return ccall_nobox("getpwuid", number)
  if action == 1
    return ccall_nobox("getgrgid", number)
  if action == 2
    return ccall_nobox("getpwnam", ccall_nobox("w_string_byte_ptr", name))
  if action == 3
    return ccall_nobox("getgrnam", ccall_nobox("w_string_byte_ptr", name))
  if action == 4
    return ccall_nobox("getpwent")
  if action == 5
    return ccall_nobox("getgrent")
  if action == 6
    ccall_nobox("setpwent")
  if action == 7
    ccall_nobox("setgrent")
  if action == 8
    ccall_nobox("endpwent")
  if action == 9
    ccall_nobox("endgrent")
  if action == 10
    return ccall_nobox("getlogin")
  0

-> rb_etc_sysconf(id) (i64) i64
  ccall_nobox("sysconf", id)

-> rb_etc_confstr(id) (i64) i64
  size = ccall_nobox("confstr", id, 0 ## i64, 0 ## i64) ## i64
  return 0 if size <= 0
  buffer = ccall_nobox("malloc", size) ## i64
  return 0 if buffer == 0
  n = ccall_nobox("confstr", id, buffer, size) ## i64
  if n <= 0 || n > size
    ccall_nobox("free", buffer)
    return 0
  ccall_nobox("w_rt_string_take", buffer, n - 1)

-> rb_etc_uname(dest) (i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  ccall_nobox("uname", dest) & 0xffffffff

-> rb_cstr_length(ptr) (i64) i64
  ccall_nobox("strlen", ptr)

+ RbEtc
  -> new(@vm)
    @darwin = rb_net_is_darwin(0) == 1

  -> install
    @vm.raise_exc("LoadError", "etc needs a native POSIX host") if !rb_native_posix?()
    mod = RbModule.new("EtcNative")
    methods = "getpwuid getgrgid getpwnam getgrnam getpwent getgrent setpwent setgrent endpwent endgrent getlogin sysconf confstr uname".split(" ")
    i = 0
    while i < methods.size
      register(mod, methods[i], i)
      i += 1
    mod

  -> register(mod, name, action)
    arity = action < 4 || action == 11 || action == 12 ? 1 : 0
    fn = ->(obj, args, kw, block)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != arity
      dispatch(action, args)
    owner = @vm.singleton_class_of(mod)
    owner.methods[name] = RbMethod.new(name, [[:splat, nil]], nil, nil, owner, fn)

  -> text(ptr)
    return RbString.new("") if ptr == 0
    size = rb_cstr_length(ptr)
    return RbString.new("") if size == 0
    copy = rb_pages_read(ptr, 0, size)
    @vm.raise_exc("NoMemoryError", "cannot copy string") if copy == 0
    RbString.new(wvalue_from_bits(copy))

  -> group(row)
    members = []
    list = ossl_ld64(row, 24)
    if list != 0
      i = 0
      while true
        ptr = ossl_ld64(list, i)
        break if ptr == 0
        members.push(text(ptr))
        i += 8
    [text(ossl_ld64(row, 0)), text(ossl_ld64(row, 8)), ossl_ld32(row, 16), members]

  -> passwd(row)
    base = @darwin ? 40 : 24
    result = [text(ossl_ld64(row, 0)), text(ossl_ld64(row, 8)), ossl_ld32(row, 16), ossl_ld32(row, 20)]
    result.push(text(ossl_ld64(row, base)))
    result.push(text(ossl_ld64(row, base + 8)))
    result.push(text(ossl_ld64(row, base + 16)))
    if @darwin
      result.push(ossl_ld64(row, 24))
      result.push(text(ossl_ld64(row, 32)))
      result.push(ossl_ld64(row, 64))
    result

  -> uname
    buffer = ByteArray.new(1280)
    ptr = ossl_ptr(buffer)
    @vm.raise_exc("SystemCallError", "uname failed") if rb_etc_uname(ptr) != 0
    width = @darwin ? 256 : 65
    info = RbHash.new(@vm)
    offset = 0
    ["sysname", "nodename", "release", "version", "machine"].each ->(field)
      info.set(RbSym.new(field), text(ptr + offset))
      offset += width
    buffer.size
    info

  -> dispatch(action, args)
    return uname() if action == 13
    number = 0
    name = ""
    if action < 2 || action == 11 || action == 12
      number = @vm.rb_to_int(args[0], @vm.top_env)
      @vm.raise_exc("RangeError", "integer out of range") if number < -2147483648 || number > 0xffffffff
    elsif action == 2 || action == 3
      name = @vm.require_string(args[0], @vm.top_env).data
      @vm.raise_exc("ArgumentError", "string contains null byte") if name.include?(rb_byte_string(0))
      name += rb_byte_string(0)
    if action == 11
      result = rb_etc_sysconf(number)
      return result == -1 ? nil : result
    if action == 12
      bits = rb_etc_confstr(number)
      @vm.raise_exc("Errno::EINVAL", "Invalid argument - confstr") if bits == 0
      return RbString.new(wvalue_from_bits(bits))
    row = rb_etc_account(action, number, wvalue_bits(name))
    if row == 0
      @vm.raise_exc("ArgumentError", "can't find account") if action < 4
      return nil
    return text(row) if action == 10
    action % 2 == 0 ? passwd(row) : group(row)
