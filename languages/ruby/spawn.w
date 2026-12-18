# Return argv for a plain command, or nil when the shell must interpret it.
-> rb_command_words(cmd)
  i = 0
  while i < cmd.size
    c = cmd.byte_at(i)
    if !(c == 9 || c == 32 || (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 45 || c == 46 || c == 47)
      return nil
    i += 1
  words = []
  cmd.gsub("\t", " ").split(" ").each ->(word) words.push(word) if word.size > 0
  if words.size > 0 && ["cd", "exit", "exec", "set", "unset", "export", "read", "trap", "umask", "wait", "return", "break", "continue", "eval", "shift", "times"].include?(words[0])
    return nil
  words

# Keep all storage for argv and envp alive through posix_spawn. Strings
# are validated before packing, so walking NUL terminators is unambiguous.
-> rb_launch_words(packed, argc, envc, actions, group, mask, close_all) (i64 i64 i64 i64 i64 i64 i64) i64
  program = rb_posix_path(packed)
  argv = ccall_nobox("calloc", argc + envc + 2, 8 ## i64) ## i64
  return -12 if argv == 0
  envp = argv + (argc + 1) * 8
  ptr = program
  i = 0 ## i64
  while i < argc + envc
    len = ccall_nobox("strlen", ptr) ## i64
    ptr += len + 1
    slot = i < argc ? i : i + 1
    ptr_store_u64(argv + slot * 8, ptr)
    i += 1
  attr = stack_alloc(544)
  pid = attr + 528
  err = ccall_nobox("posix_spawnattr_init", attr) & 0xffffffff
  if err == 0
    flags = group >= 0 ? 2 : 0
    on macos
      flags |= 0x4000 if close_all == 1
    if group >= 0
      err = ccall_nobox("posix_spawnattr_setpgroup", attr, group) & 0xffffffff
    if err == 0
      err = ccall_nobox("posix_spawnattr_setflags", attr, flags) & 0xffffffff
    if err == 0
      old = 0 ## i64
      if mask >= 0
        old = ccall_nobox("umask", mask) ## i64
      err = ccall_nobox("posix_spawn", pid, program, actions, attr, argv, envp) & 0xffffffff
      ccall_nobox("umask", old) if mask >= 0
    ccall_nobox("posix_spawnattr_destroy", attr)
  ccall_nobox("free", argv)
  return 0 - err if err != 0
  ptr_load_u32(pid) ## i64

-> rb_spawn_actions(actions, start) (i64 i64) i64
  if start == 1
    ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
    return ccall_nobox("posix_spawn_file_actions_init", actions) & 0xffffffff
  ccall_nobox("posix_spawn_file_actions_destroy", actions) & 0xffffffff

-> rb_spawn_path(actions, fd, path, mode, perm) (i64 i64 i64 i64 i64) i64
  cp = rb_posix_path(path)
  if fd < 0
    return ccall_nobox("posix_spawn_file_actions_addchdir_np", actions, cp) & 0xffffffff
  ccall_nobox("posix_spawn_file_actions_addopen", actions, fd, cp, mode, perm) & 0xffffffff

-> rb_spawn_fd(actions, fd, source) (i64 i64 i64) i64
  if source < 0
    return ccall_nobox("posix_spawn_file_actions_addclose", actions, fd) & 0xffffffff
  on macos
    if fd == source
      return ccall_nobox("posix_spawn_file_actions_addinherit_np", actions, fd) & 0xffffffff
  ccall_nobox("posix_spawn_file_actions_adddup2", actions, source, fd) & 0xffffffff

-> rb_executable(p) (i64) i64
  path = rb_posix_path(p)
  ccall_nobox("access", path, 1 ## i64) & 0xffffffff

+ RbSpawn
  -> new(@vm, @files, @env)
    @options = {}
    @redirects = []
    @child_links = []
    @seen = {}
    @variables = {}
    @cwd = nil
    @program = ""
    @actions = nil

  -> check(rc)
    return if rc == 0
    errors = {1 => "EPERM", 2 => "ENOENT", 8 => "ENOEXEC", 9 => "EBADF", 12 => "ENOMEM", 13 => "EACCES", 20 => "ENOTDIR", 21 => "EISDIR", 22 => "EINVAL", 24 => "EMFILE"}
    key = errors[rc]
    @vm.raise_exc(key == nil ? "SystemCallError" : "Errno::" + key, "cannot spawn " + @program)

  -> validate(string)
    @vm.raise_exc("ArgumentError", "string contains null byte") if string.include?(rb_byte_string(0))
    string

  -> text(value)
    validate(@vm.require_string(value, @env).data)

  -> fileno(key, child)
    if key.is_a?(RbSym)
      number = {"in" => 0, "out" => 1, "err" => 2}[key.name]
      @vm.raise_exc("ArgumentError", "invalid redirect") if number == nil
      return number
    if !key.is_a?(Integer)
      stream = @vm.call_method(key, "to_io", [], RB_EMPTY_KW, nil, @env)
      key = @vm.call_method(stream, "fileno", [], RB_EMPTY_KW, nil, @env)
    @vm.raise_exc("ArgumentError", "invalid file descriptor") if !key.is_a?(Integer) || key < 0 || key > 2147483647
    child ? key : @files.spawn_descriptor(key)

  -> option(key, value)
    if key.is_a?(RbSym) && ["unsetenv_others", "close_others", "chdir", "umask", "pgroup"].include?(key.name)
      @options[key.name] = value
      return nil
    if key.is_a?(RbString) || (key.is_a?(RbSym) && !["in", "out", "err"].include?(key.name))
      @vm.raise_exc("ArgumentError", "wrong exec option")
    targets = key.is_a?(Array) ? key : [key]
    first = nil
    targets.each ->(target)
      fd = fileno(target, true)
      @vm.raise_exc("ArgumentError", "fd specified twice") if @seen.has_key?(fd)
      @seen[fd] = true
      if first != nil
        @child_links.push([fd, first])
      elsif value.is_a?(Array) && value.size == 2 && value[0].is_a?(RbSym) && value[0].name == "child"
        @child_links.push([fd, fileno(value[1], true)])
      else
        @redirects.push([fd, value])
      first = fd

  -> redirect(ptr, fd, value)
    if value.is_a?(RbSym) && value.name == "close"
      return check(rb_spawn_fd(ptr, fd, -1))
    if !value.is_a?(Array) && !value.is_a?(RbString)
      return check(rb_spawn_fd(ptr, fd, fileno(value, false)))
    parts = value.is_a?(Array) ? value : [value]
    @vm.raise_exc("ArgumentError", "wrong exec redirect") if parts.size == 0 || parts.size > 3
    path = validate(@files.path(parts[0], @env)) + rb_byte_string(0)
    mode = fd == 1 || fd == 2 ? @files.mode_flags("w") : 0
    if parts.size > 1
      if parts[1].is_a?(Integer)
        mode = parts[1]
      else
        raw = @files.mode_string(parts[1], @env)
        mode = @files.mode_flags(raw)
    perm = parts.size > 2 ? @vm.rb_to_int(parts[2], @env) : 0o666
    check(rb_spawn_path(ptr, fd, wvalue_bits(path), mode, perm))

  -> environment(hash)
    if !rb_truthy?(@options["unsetenv_others"])
      Env.each ->(key, val) @variables[key] = val
    if hash != nil
      hash.entries.each ->(entry)
        name = text(entry[0])
        @vm.raise_exc("ArgumentError", "invalid environment name") if name.include?("=")
        if entry[1] == nil
          @variables.delete(name)
        else
          @variables[name] = text(entry[1])
    strings = []
    @variables.each ->(k, v) strings.push(k + "=" + v)
    strings

  -> locate(name)
    check(2) if name.size == 0
    return name if name.include?("/")
    path = @variables["PATH"]
    path = "/usr/bin:/bin" if path == nil
    denied = false
    path.split(":").each ->(dir)
      candidate = File.expand_path(name, File.expand_path(dir.size == 0 ? "." : dir, @cwd))
      if File.exists?(candidate)
        z = candidate + rb_byte_string(0)
        return candidate if !File.directory?(candidate) && rb_executable(wvalue_bits(z)) == 0
        denied = true
    check(denied ? 13 : 2)

  -> words(rest)
    pair = @vm.try_array(rest[0], @env)
    if pair != nil
      @vm.raise_exc("ArgumentError", "wrong first argument") if pair.size != 2
      @program = text(pair[0])
      rest[0] = pair[1]
    list = []
    rest.each ->(arg) list.push(text(arg))
    if pair == nil
      @program = list[0]
      if list.size == 1
        cmd = @program
        list = rb_command_words(cmd)
        return ["/bin/sh", "sh", "-c", cmd] if list == nil
        check(2) if list.size == 0
        @program = list[0]
    [locate(@program)] + list

  -> launch(args, kw)
    rest = args.dup()
    vars = rest.size > 0 ? @vm.try_hash(rest[0], @env) : nil
    rest.shift() if vars != nil
    if rest.size > 0 && rest.last.is_a?(RbHash)
      rest.pop().entries.each ->(entry) option(entry[0], entry[1])
    kw.each ->(key, value) option(RbSym.new(key), value)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if rest.size == 0
    @cwd = File.expand_path(".")
    @cwd = File.expand_path(validate(@files.path(@options["chdir"], @env))) if @options["chdir"] != nil
    envp = environment(vars)
    vector = words(rest)
    group = -1
    if rb_truthy?(@options["pgroup"])
      group = @options["pgroup"] == true ? 0 : @vm.rb_to_int(@options["pgroup"], @env)
      @vm.raise_exc("ArgumentError", "negative process group") if group < 0
    mask = @options["umask"] == nil ? -1 : @vm.rb_to_int(@options["umask"], @env)
    close_all = rb_truthy?(@options["close_others"])
    @actions = ByteArray.new(256)
    ptr = ossl_ptr(@actions)
    check(rb_spawn_actions(ptr, 1))
    begin
      if @options["chdir"] != nil
        path = @cwd + rb_byte_string(0)
        check(rb_spawn_path(ptr, -1, wvalue_bits(path), 0, 0))
      if close_all && rb_net_is_darwin(0) == 1
        [0, 1, 2].each ->(fd) check(rb_spawn_fd(ptr, fd, fd)) if !@seen.has_key?(fd)
      if !close_all
        @files.inherited_descriptors().each ->(number, source)
          if source != number && !@seen.has_key?(number)
            check(rb_spawn_fd(ptr, number, source))
      @redirects.each ->(item) redirect(ptr, item[0], item[1])
      @child_links.each ->(link) check(rb_spawn_fd(ptr, link[0], link[1]))
      # Darwin's CLOEXEC_DEFAULT handles this in posix_spawn. On Linux
      # the child must close inheritable descriptors explicitly *after*
      # using their parent numbers as sources for any redirections.
      if close_all && rb_net_is_darwin(0) == 0
        @files.inherited_descriptors().each ->(number, source)
          if source >= 3 && !@seen.has_key?(source)
            check(rb_spawn_fd(ptr, source, -1))
      nul = rb_byte_string(0)
      packed = (vector + envp).join(nul) + nul
      pid = rb_launch_words(wvalue_bits(packed), vector.size - 1, envp.size, ptr, group, mask, close_all ? 1 : 0)
      check(0 - pid) if pid < 0
      pid
    ensure
      rb_spawn_actions(ptr, 0)
