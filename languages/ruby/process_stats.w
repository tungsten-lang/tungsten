# Clock IDs and resource numbers are part of the host ABI. Convert the
# native result to integer nanoseconds before selecting a Ruby time unit.
-> rb_process_clock(id, resolution) (i64 i64) i64
  ts = stack_alloc(16)
  if resolution != 0
    rc = ccall_nobox("clock_getres", id, ts) & 0xffffffff
  else
    rc = ccall_nobox("clock_gettime", id, ts) & 0xffffffff
  return -1 if rc != 0
  seconds = ptr_load_u64(ts) ## i64
  fraction = ptr_load_u64(ts + 8) ## i64
  seconds * 1000000000 + fraction

-> rb_cpu_usage(children, kernel) (i64 i64) i64
  row = stack_alloc(256)
  rc = ccall_nobox("getrusage", children, row) & 0xffffffff
  return -1 if rc != 0
  tv = row + kernel * 16
  seconds = ptr_load_u64(tv) ## i64
  fraction = ptr_load_u32(tv + 8) ## i64
  seconds * 1000000 + fraction

-> rb_process_limit(id, hard) (i64 i64) i64
  pair = stack_alloc(16)
  rc = ccall_nobox("getrlimit", id, pair) & 0xffffffff
  return -2 if rc != 0
  ptr_load_u64(pair + hard * 8) ## i64

# Only typed libc calls cross the process boundary. The guest cannot
# provide raw addresses or invoke a syscall with an unknown signature.
-> rb_identity(which) (i64) i64
  if which == 0
    return ccall_nobox("getuid") & 0xffffffff
  if which == 1
    return ccall_nobox("geteuid") & 0xffffffff
  if which == 2
    return ccall_nobox("getgid") & 0xffffffff
  ccall_nobox("getegid") & 0xffffffff

-> rb_set_identity(which, id) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  if which == 0
    rc = ccall_nobox("setreuid", id, -1 ## i64) & 0xffffffff
  elsif which == 1
    rc = ccall_nobox("seteuid", id) & 0xffffffff
  elsif which == 2
    rc = ccall_nobox("setregid", id, -1 ## i64) & 0xffffffff
  else
    rc = ccall_nobox("setegid", id) & 0xffffffff
  return rb_posix_errno(0) if rc != 0
  0

-> rb_group_list(count, dest, write) (i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  if write != 0
    rc = ccall_nobox("setgroups", count, dest) & 0xffffffff
  else
    rc = ccall_nobox("getgroups", count, dest) & 0xffffffff
  return -rb_posix_errno(0) if rc == 0xffffffff
  rc

-> rb_init_groups(user, group) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  name = ccall_nobox("w_string_byte_ptr", user) ## i64
  rc = ccall_nobox("initgroups", name, group) & 0xffffffff
  return rb_posix_errno(0) if rc != 0
  0

-> rb_process_session(action, pid, group) (i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  if action == 0
    rc = ccall_nobox("getsid", pid) & 0xffffffff
  elsif action == 1
    rc = ccall_nobox("setsid") & 0xffffffff
  else
    rc = ccall_nobox("setpgid", pid, group) & 0xffffffff
  return -rb_posix_errno(0) if rc == 0xffffffff
  rc

-> rb_process_priority(which, who, value, write) (i64 i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  on macos
    err = ccall_nobox("__error") ## i64
  on linux
    err = ccall_nobox("__errno_location") ## i64
  ptr_store_u32(err, 0 ## u32)
  if write != 0
    rc = ccall_nobox("setpriority", which, who, value) & 0xffffffff
  else
    rc = ccall_nobox("getpriority", which, who) & 0xffffffff
  # getpriority also returns -1 for a legitimate nice value.
  if rc == 0xffffffff
    code = ptr_load_u32(err) ## i64
    return code + 1000 if code != 0
  return rc - 0x100000000 if rc >= 0x80000000
  rc

-> rb_set_process_limit(id, soft, hard) (i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  pair = stack_alloc(16)
  ptr_store_u64(pair, soft)
  ptr_store_u64(pair + 8, hard)
  rc = ccall_nobox("setrlimit", id, pair) & 0xffffffff
  return rb_posix_errno(0) if rc != 0
  0

-> rb_daemonize(stay, keep) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  rc = ccall_nobox("daemon", stay, keep) & 0xffffffff
  return rb_posix_errno(0) if rc != 0
  0

# The guest already holds copies of its script name and ARGV. Only use
# the original space occupied by argv[0], never the environment strings.
-> rb_title_address(symbol) (i64) i64
  slot = 0 ## i64
  on macos
    ptr = ccall_nobox("_NSGetArgv") ## i64
    slot = ptr_load_u64(ptr) ## i64
  on linux
    # glibc and musl expose argv[0] through program_invocation_name.
    # Resolve the variable at runtime for libc builds without this API.
    slot = ccall_nobox("dlsym", 0 ## i64, ccall_nobox("w_string_byte_ptr", symbol)) ## i64
  return 0 if slot == 0
  ptr_load_u64(slot) ## i64

-> rb_set_title(base, data, size, capacity) (i64 i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  n = (size < capacity ? size : capacity) ## i64
  ccall_nobox("memset", base, 0 ## i64, capacity)
  ccall_nobox("memcpy", base, ccall_nobox("w_string_byte_ptr", data), n)
  0

-> rb_process_abi(unused) (i64) i64
  on macos
    return 1
  on linux
    on arm64
      return 2
    return 3
  0

-> rb_process_error(vm, number, operation)
  cls = vm.errno_classes[number]
  raw = rb_error_text(number)
  label = raw == 0 ? "System error" : wvalue_from_bits(raw)
  vm.raise_exc(cls == nil ? "SystemCallError" : cls.name, label + " - " + operation, nil, {"__errno__" => number})

RB_ID_INDEX = {"uid" => 0, "euid" => 1, "gid" => 2, "egid" => 3}

-> rb_supplementary_groups(vm)
  n = rb_group_list(0, 0, 0)
  rb_process_error(vm, -n, "getgroups") if n < 0
  return [] if n == 0
  buf = ByteArray.new(n * 4)
  ptr = ossl_ptr(buf)
  count = rb_group_list(n, ptr, 0)
  rb_process_error(vm, -count, "getgroups") if count < 0
  groups = []
  i = 0
  while i < count
    groups.push(ossl_ld32(ptr, i * 4))
    i += 1
  buf.size
  groups

-> rb_store_group(ptr, index, group) (i64 i64 i64) i64
  ptr_store_u32(ptr + index * 4, group ## u32)
  0

+ RbProcessStats
  -> new(@vm, @mod)
    @darwin = rb_native_posix?() ? rb_net_is_darwin(0) == 1 : rb_host_platform().include?("darwin")
    clocks = {"REALTIME" => 0, "MONOTONIC" => 1, "PROCESS_CPUTIME_ID" => 2, "THREAD_CPUTIME_ID" => 3, "MONOTONIC_RAW" => 4}
    limits = {"CPU" => 0, "FSIZE" => 1, "DATA" => 2, "STACK" => 3, "CORE" => 4, "RSS" => 5, "NPROC" => 6, "NOFILE" => 7, "MEMLOCK" => 8, "AS" => 9}
    if @darwin
      clocks.merge!({"MONOTONIC" => 6, "PROCESS_CPUTIME_ID" => 12, "THREAD_CPUTIME_ID" => 16, "MONOTONIC_RAW_APPROX" => 5, "UPTIME_RAW" => 8, "UPTIME_RAW_APPROX" => 9})
      limits.merge!({"AS" => 5, "MEMLOCK" => 6, "NPROC" => 7, "NOFILE" => 8})
    elsif rb_host_platform().include?("linux")
      clocks.merge!({"REALTIME_COARSE" => 5, "MONOTONIC_COARSE" => 6, "BOOTTIME" => 7,
                     "REALTIME_ALARM" => 8, "BOOTTIME_ALARM" => 9, "TAI" => 11})
      limits.merge!({"SIGPENDING" => 11, "MSGQUEUE" => 12, "NICE" => 13, "RTPRIO" => 14, "RTTIME" => 15})
    clocks.each ->(key, val) @mod.constants["CLOCK_" + key] = val
    limits.each ->(key, val) @mod.constants["RLIMIT_" + key] = val
    @infinity = @darwin ? (1 << 63) - 1 : (1 << 64) - 1
    ["RLIM_INFINITY", "RLIM_SAVED_MAX", "RLIM_SAVED_CUR"].each ->(name)
      @mod.constants[name] = @infinity
    @native = rb_native_posix?()

  -> register_id(mod, name, key)
    files = @files
    fn = ->(obj, args, kw, block)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
      files.identity(key)
    @vm.singleton_class_of(mod).methods[name] = RbMethod.new(name, [], nil, nil, @vm.singleton_class_of(mod), fn)

  -> install_identity(files)
    @files = files
    @max_groups = @native ? rb_etc_sysconf(@darwin ? 4 : 3) : 32
    @max_groups = 65536 if @max_groups <= 0 || @max_groups > 65536
    sys = RbModule.new("Process::Sys")
    @mod.constants["Sys"] = sys
    ["uid", "gid"].each ->(id)
      sub = RbModule.new("Process::" + id.upcase())
      @mod.constants[id.upcase()] = sub
      register_id(sub, "rid", id)
      register_id(sub, "eid", "e" + id)
      register_id(sys, "get" + id, id)
      register_id(sys, "gete" + id, "e" + id)

  -> syscall(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || args.size > 8
    number = @vm.rb_to_int(args[0], env)
    @vm.raise_exc("NotImplementedError", "syscall needs a native host") if !@native
    # getpid, getppid, getuid, geteuid, getgid and getegid on each ABI.
    abi = rb_process_abi(0)
    ids = []
    if abi == 1
      ids = [20, 39, 24, 25, 47, 43]
    elsif abi == 2
      ids = [172, 173, 174, 175, 176, 177]
    elsif abi == 3
      ids = [39, 110, 102, 107, 104, 108]
    i = 0
    while i < ids.size
      if number == ids[i]
        return rb_current_pid(0) if i == 0
        return rb_parent_pid(0) if i == 1
        return rb_identity(i - 2)
      i += 1
    @vm.raise_exc("NotImplementedError", "unsupported syscall signature")

  -> account_id(value, group, env)
    if value.is_a?(RbString) || @vm.lookup_method_on(value, "to_str") != nil
      return RbEtc.new(@vm).dispatch(group ? 3 : 2, [value])[2]
    n = @vm.rb_to_int(value, env)
    @vm.raise_exc("RangeError", "id out of range") if n < 0 || n >= 0xffffffff
    n

  -> set_groups(values, env)
    list = @vm.try_array(values, env)
    @vm.raise_exc("TypeError", "expected Array") if list == nil
    @vm.raise_exc("ArgumentError", "too many groups") if list.size > @max_groups
    ids = []
    list.each ->(value) ids.push(account_id(value, true, env))
    data = ByteArray.new(4 * (ids.size + 1))
    i = 0
    while i < ids.size
      rb_store_group(ossl_ptr(data), i, ids[i])
      i += 1
    rc = rb_group_list(ids.size, ossl_ptr(data), 1)
    rb_process_error(@vm, -rc, "setgroups") if rc < 0
    rb_supplementary_groups(@vm)

  -> control(name, args, env)
    @vm.raise_exc("NotImplementedError", "native process required") if !@native || !@vm.stream_output
    arity = 1
    case name
    when "maxgroups", "setpgrp", "setsid" then arity = 0
    when "getsid" then arity = args.size == 0 ? 0 : 1
    when "initgroups", "setpgid", "getpriority" then arity = 2
    when "setpriority" then arity = 3
    when "setrlimit" then arity = args.size == 2 ? 2 : 3
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != arity
    case name
    when "uid=", "euid=", "gid=", "egid="
      key = name.slice(0, name.size - 1)
      id = account_id(args[0], key.ends_with?("gid"), env)
      err = rb_set_identity(RB_ID_INDEX[key], id)
      rb_process_error(@vm, err, name) if err != 0
      return id
    when "groups=" then return set_groups(args[0], env)
    when "initgroups"
      user = @vm.require_string(args[0], env).data
      @vm.raise_exc("ArgumentError", "string contains null byte") if user.include?(rb_byte_string(0))
      user += rb_byte_string(0)
      group = account_id(args[1], true, env)
      err = rb_init_groups(wvalue_bits(user), group)
      rb_process_error(@vm, err, name) if err != 0
      return rb_supplementary_groups(@vm)
    when "maxgroups" then return @max_groups
    when "maxgroups="
      n = @vm.rb_to_int(args[0], env)
      @vm.raise_exc("ArgumentError", "maxgroups must be positive") if n <= 0
      @max_groups = n > 65536 ? 65536 : n
      return @max_groups
    when "setrlimit"
      id = resource(args[0], env)
      soft = limit_value(args[1], env)
      hard = arity == 3 ? limit_value(args[2], env) : soft
      # Darwin can reject setting an already active stack limit from
      # a managed stack. Preserve an exactly matching pair as-is.
      if @darwin && id == @mod.constants["RLIMIT_STACK"] && soft == rb_process_limit(id, 0) && hard == rb_process_limit(id, 1)
        return nil
      err = rb_set_process_limit(id, soft, hard)
      rb_process_error(@vm, err, name) if err != 0
      return nil
    when "getpriority", "setpriority"
      which = @vm.rb_to_int(args[0], env)
      who = @vm.rb_to_int(args[1], env)
      priority = arity == 3 ? @vm.rb_to_int(args[2], env) : 0
      result = rb_process_priority(which, who, priority, arity == 3 ? 1 : 0)
      rb_process_error(@vm, result - 1000, name) if result >= 1000
      return result
    else
      pid = arity > 0 && args[0] != nil ? @vm.rb_to_int(args[0], env) : 0
      pgid = arity == 2 ? @vm.rb_to_int(args[1], env) : 0
      action = name == "getsid" ? 0 : (name == "setsid" ? 1 : 2)
      result = rb_process_session(action, pid, pgid)
      rb_process_error(@vm, -result, name) if result < 0
      return result

  -> limit_value(value, env)
    if value.is_a?(RbSym) || value.is_a?(RbString)
      n = @mod.constants["RLIM_" + rb_to_s(value)]
      @vm.raise_exc("ArgumentError", "invalid resource value") if n == nil
    else
      n = @vm.rb_to_int(value, env)
    @vm.raise_exc("RangeError", "limit out of range") if n > @infinity || n < -(1 << 63)
    n > (1 << 63) - 1 ? n - (1 << 64) : n

  -> resource(value, env)
    converted = value
    if !value.is_a?(Integer) && !value.is_a?(RbSym) && !value.is_a?(RbString) && @vm.lookup_method_on(value, "to_str") != nil
      converted = @vm.call_method(value, "to_str", [], RB_EMPTY_KW, nil, env)
    if converted.is_a?(RbSym) || converted.is_a?(RbString)
      id = @mod.constants["RLIMIT_" + rb_to_s(converted)]
      @vm.raise_exc("ArgumentError", "invalid resource name") if id == nil
    else
      id = @vm.rb_to_int(value, env)
    id

  -> limit(value, env)
    id = resource(value, env)
    soft = rb_process_limit(id, 0)
    hard = rb_process_limit(id, 1)
    @vm.raise_exc("Errno::EINVAL", "Invalid argument") if soft == -2 || hard == -2
    [soft == -1 ? @infinity : soft, hard == -1 ? @infinity : hard]

  -> times
    times = []
    [0, -1].each ->(children)
      times.push(rb_cpu_usage(children, 0).to_f / ~1000000.0)
      times.push(rb_cpu_usage(children, 1).to_f / ~1000000.0)
    @vm.call_method(@mod.constants["Tms"], "new", times, RB_EMPTY_KW, nil, @vm.top_env)

  -> clock_value(key, resolution, env)
    if key.is_a?(RbSym)
      case key.name
      when "GETTIMEOFDAY_BASED_CLOCK_REALTIME"
        return resolution ? 1000 : (rb_wall_clock_ns(0) / 1000) * 1000
      when "TIME_BASED_CLOCK_REALTIME"
        return resolution ? 1000000000 : (rb_wall_clock_ns(0) / 1000000000) * 1000000000
      when "GETRUSAGE_BASED_CLOCK_PROCESS_CPUTIME_ID"
        return resolution ? 1000 : (rb_cpu_usage(0, 0) + rb_cpu_usage(0, 1)) * 1000
      else
        @vm.raise_exc("Errno::EINVAL", "Invalid argument")
    id = @vm.rb_to_int(key, env)
    if !@native
      seconds = id == 0 ? @vm.clock.now().to_f : @vm.tasks.monotonic()
      return resolution ? 1000 : (seconds * ~1000000000.0).to_i
    result = rb_process_clock(id, resolution ? 1 : 0)
    @vm.raise_exc("Errno::EINVAL", "Invalid argument") if result < 0
    result

  -> clock(args, resolution, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || args.size > 2
    ns = clock_value(args[0], resolution, env)
    unit = args.size > 1 && args[1] != nil ? rb_to_s(args[1]) : "float_second"
    case unit
    when "float_second" then return ns.to_f / ~1000000000.0
    when "float_millisecond" then return ns.to_f / ~1000000.0
    when "float_microsecond" then return ns.to_f / ~1000.0
    when "second" then return ns / 1000000000
    when "millisecond" then return ns / 1000000
    when "microsecond" then return ns / 1000
    when "nanosecond" then return ns
    when "hertz"
      return ~1000000000.0 / ns.to_f if resolution
    @vm.raise_exc("ArgumentError", "unexpected unit: " + unit)
