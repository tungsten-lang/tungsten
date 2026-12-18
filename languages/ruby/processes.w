# IO.popen has one or two live, unidirectional pipes. Closing the last
# endpoint reaps the child. No bytes of its output double as status data.
+ RbProcesses
  rw :argv0

  -> new(@vm, @files, @status_class)
    @argv0 = RbString.new("tungsten-ruby", RB_ENC_UTF8, true)
    @children = {}
    @title_address = 0
    @title_capacity = nil

  -> quote(text)
    @vm.raise_exc("ArgumentError", "string contains null byte") if text.include?(rb_byte_string(0))
    "'" + text.gsub("'", "'\\''") + "'"

  -> unpack_options(hash, opts)
    hash.keys().each ->(key) opts[rb_to_s(key)] = hash.get(key)

  -> command(args, opts, env)
    variables = {}
    if args.size > 0 && args[0].is_a?(RbHash)
      unpack_options(args.shift(), variables)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
    input = args.shift()
    if input.is_a?(Array)
      parts = input.dup()
      unpack_options(parts.shift(), variables) if parts.size > 0 && parts[0].is_a?(RbHash)
      unpack_options(parts.pop(), opts) if parts.size > 0 && parts.last.is_a?(RbHash)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if parts.size == 0
      parts[0] = parts[0][0] if parts[0].is_a?(Array)
      words = []
      parts.each ->(part) words.push(quote(@vm.require_string(part, env).data))
      cmd = "exec " + words.join(" ")
    else
      cmd = @vm.require_string(input, env).data
      @vm.raise_exc("ArgumentError", "string contains null byte") if cmd.include?(rb_byte_string(0))
      return nil if cmd == "-"
      # The shell sets up redirections and the environment. Replace it for
      # simple commands so IO#pid and wait status belong to the program.
      words = rb_command_words(cmd)
      cmd = "exec " + cmd if words != nil && words.size > 0
    if args.size > 0 && args.last.is_a?(RbHash)
      unpack_options(args.pop(), opts)
    prefix = ""
    variables.each ->(key, value)
      @vm.raise_exc("ArgumentError", "invalid environment name") if key.include?("=")
      if value == nil
        prefix += "unset " + quote(key) + " || exit 1; "
      else
        prefix += "export " + quote(key + "=" + @vm.require_string(value, env).data) + " || exit 1; "
    if opts["chdir"] != nil
      prefix += "cd " + quote(@files.path(opts["chdir"], env)) + " || exit 1; "
    err = opts["err"]
    if err.is_a?(Array) && err.size == 2 && rb_to_s(err[1]) == "out"
      prefix += "exec 2>&1; "
    elsif err.is_a?(RbString)
      prefix += "exec 2>" + quote(@files.path(err, env)) + "; "
    prefix + cmd

  -> popen(klass, args, kw, blk, env)
    @vm.raise_exc("NotImplementedError", "native process pipes unavailable") if !rb_native_posix?()
    opts = kw.dup()
    rest = args.dup()
    cmd = command(rest, opts, env)
    if cmd == nil && (@vm.scheduling || !@vm.stream_output)
      @vm.raise_exc("NotImplementedError", "fork requires a single-threaded native Ruby process")
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if rest.size > 1
    raw = rest.size > 0 ? rest[0] : opts["mode"]
    mode = @files.mode_string(raw, env)
    reading = @files.readable?(mode)
    writing = @files.writable?(mode)
    encoding = @files.encodings(raw, mode, opts, env)
    input = writing ? rb_pipe_pair(0) : -1
    output = reading ? rb_pipe_pair(0) : -1
    rin = input < 0 ? -1 : input >> 24
    win = input < 0 ? -1 : input & 0xffffff
    rout = output < 0 ? -1 : output >> 24
    wout = output < 0 ? -1 : output & 0xffffff
    pid = -1
    if (!writing || input >= 0) && (!reading || output >= 0)
      if cmd == nil
        pid = rb_fork_pipe(rin, win, rout, wout)
        if pid == 0
          @children = {}
          @vm.globals["$$"] = nil
          return nil if blk == nil
          @vm.call_proc(blk, [nil])
          exit(0)
      else
        cmd += rb_byte_string(0)
        pid = rb_spawn_pipe(wvalue_bits(cmd), rin, win, rout, wout, 0)
    rb_close_fd(rin) if rin >= 0
    rb_close_fd(wout) if wout >= 0
    if pid <= 0
      rb_close_fd(win) if win >= 0
      rb_close_fd(rout) if rout >= 0
      @vm.raise_exc("IOError", "could not start subprocess")
    @children[pid] = true
    reader = reading ? RbPipeEnd.new(@vm, rout) : nil
    writer = writing ? RbPipeEnd.new(@vm, win) : nil
    io = @files.attach_child(klass, pid, reader, writer, mode, encoding, env)
    return io if blk == nil
    begin
      result = @vm.call_proc(blk, [io])
    ensure
      @files.close(io)
    result

  -> exec_direct(rest, pair, env)
    executable = pair == nil ? rest[0] : pair[0]
    rest[0] = pair[1] if pair != nil
    words = [@vm.require_string(executable, env).data]
    rest.each ->(arg) words.push(@vm.require_string(arg, env).data)
    nul = rb_byte_string(0)
    words.each ->(word) @vm.raise_exc("ArgumentError", "string contains null byte") if word.include?(nul)
    packed = words.join(nul) + nul
    rc = rb_exec_words(wvalue_bits(packed), words.size)
    @vm.raise_exc("Errno::EACCES", "Permission denied - " + words[0]) if rc == 13
    @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + words[0])

  -> run(name, args, kw, env)
    opts = kw.dup()
    rest = args.dup()
    variables = rest.size > 0 ? @vm.try_hash(rest[0], env) : nil
    rest.shift() if variables != nil
    unpack_options(rest.pop(), opts) if rest.size > 0 && rest.last.is_a?(RbHash)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if rest.size == 0
    replace = name == "exec"
    pair = @vm.try_array(rest[0], env)
    @vm.raise_exc("ArgumentError", "wrong first argument") if pair != nil && pair.size != 2
    if replace
      opts.each ->(key, value)
        text = key.to_s
        @files.exec_redirect(text.to_i, value, env) if text.to_i.to_s == text
      if variables == nil && opts["chdir"] == nil && !rb_truthy?(opts["unsetenv_others"]) && (rest.size > 1 || pair != nil)
        return exec_direct(rest, pair, env)
    raw = rest.size == 1 ? @vm.require_string(rest[0], env) : rest
    inputs = variables == nil ? [raw] : [variables, raw]
    cmd = command(inputs, opts, env)
    @vm.raise_exc("Errno::ENOENT", "No such file or directory") if cmd == nil
    # A bare program name has no shell syntax. Check lookup in the child's
    # environment, so a missing executable generates no shell diagnostic.
    simple = raw.is_a?(RbString) && raw.data.size > 0
    i = 0
    while simple && i < raw.data.size
      c = raw.data.byte_at(i)
      simple = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 45 || c == 46 || c == 47
      i += 1
    if replace && variables == nil && opts["chdir"] == nil && !rb_truthy?(opts["unsetenv_others"]) && (simple || raw.data.size == 0)
      return exec_direct(rest, nil, env)
    if rb_truthy?(opts["unsetenv_others"])
      cmd = "exec /usr/bin/env -i /bin/sh -c " + quote(cmd)
    missing = false
    if simple && variables == nil && opts["chdir"] == nil
      program = raw.data
      found = false
      paths = program.include?("/") ? [""] : Env.get("PATH", "/usr/bin:/bin").split(":")
      paths.each ->(dir)
        path = dir.size > 0 ? dir + "/" + program : program
        found = true if File.exists?(path) && !File.directory?(path)
      missing = !found
    if missing
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + raw.data) if replace || name == "`"
      cmd = "exit 127"
    if name == "`"
      io = popen(@vm.c_io, [RbString.new(cmd)], RB_EMPTY_KW, nil, env)
      begin
        output = @files.read_bytes(io, "read", [], RB_EMPTY_KW, env)
      ensure
        @files.close(io)
      return output
    cmd += rb_byte_string(0)
    pid = rb_spawn_pipe(wvalue_bits(cmd), -1, -1, -1, -1, replace ? 1 : 0)
    @vm.raise_exc("Errno::ENOENT", "could not start subprocess") if pid < 0
    @children[pid] = true
    status = wait(pid)
    code = status.ivars["__exitstatus__"]
    if rb_truthy?(opts["exception"]) && code != 0
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + raw.data) if missing
      @vm.raise_exc("RuntimeError", "Command failed with exit " + code.to_s)
    missing ? nil : code == 0

  -> title(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    text = @vm.require_string(args[0], env)
    @vm.raise_exc("ArgumentError", "string contains null byte") if text.data.include?(rb_byte_string(0))
    if @vm.stream_output && rb_native_posix?()
      if @title_capacity == nil
        @title_address = rb_title_address(wvalue_bits("program_invocation_name"))
        @title_capacity = @title_address == 0 ? 0 : rb_cstr_length(@title_address)
      if @title_capacity > 0
        rb_set_title(@title_address, wvalue_bits(text.data), text.data.size, @title_capacity)
    text

  -> daemon(args)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
    if !@vm.stream_output || !rb_native_posix?() || @vm.tasks.current != @vm.tasks.main
      @vm.raise_exc("NotImplementedError", "daemon needs the native main thread")
    stay = args.size > 0 && rb_truthy?(args[0])
    keep = args.size > 1 && rb_truthy?(args[1])
    err = rb_daemonize(stay ? 1 : 0, keep ? 1 : 0)
    rb_process_error(@vm, err, "daemon") if err != 0
    reset_child()

  -> signal(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 2
    @vm.raise_exc("NotImplementedError", "signals require a native process") if !@vm.stream_output
    value = args[0]
    group = false
    if value.is_a?(Integer) && value < 0
      group = true
      value = 0 - value
    elsif (value.is_a?(RbString) || value.is_a?(RbSym)) && rb_to_s(value).starts_with?("-")
      group = true
      text = rb_to_s(value)
      value = RbString.new(text.slice(1, text.size - 1))
    signal = @vm.signals.number(value, env)
    i = 1
    while i < args.size
      pid = @vm.rb_to_int(args[i], env)
      if group || pid <= 0
        # Never signal the caller's shell or an unrelated process group.
        # Only a private session led by this process or its parent is safe.
        pgid = pid == 0 ? rb_group_id(0) : pid.abs()
        sid = rb_process_session(0, 0, 0)
        if pgid <= 1 || pgid != sid || (sid != @vm.process_id() && sid != rb_parent_pid(0))
          @vm.raise_exc("Errno::ESRCH", "No such process group")
        pid = 0 - pgid
      elsif !@children.has_key?(pid) && pid != @vm.process_id()
        @vm.raise_exc("Errno::ESRCH", "No such process")
      if pid != @vm.process_id() || !@vm.signals.send_to_self(signal)
        rc = rb_child_signal(pid, signal)
        rb_process_error(@vm, rb_posix_errno(0), "kill") if rc != 0
        @vm.signals.poll() if pid == @vm.process_id()
      i += 1
    args.size - 1

  -> wait_status(pid, raw)
    status = RbObject.new(@status_class)
    fields = status.ivars
    fields["__pid__"] = pid
    fields["__status_word__"] = raw
    signal = raw & 127
    if signal == 0
      fields["__exitstatus__"] = (raw >> 8) & 255
    elsif signal == 127
      fields["__stopsig__"] = (raw >> 8) & 255
    else
      fields["__termsig__"] = signal
    status.frozen = true
    status

  -> wait(pid, flags = 0, publish = true)
    # getpgid no longer sees exited children on Darwin. Use the kernel
    # process-group selector for wait(0) and wait(-pgid), including zombies.
    grouped = pid == 0 || pid < -1
    while true
      pending = false
      return nil if @children.size == 0
      children = pid == -1 ? @children.keys() : [pid]
      i = 0
      while i < children.size
        child = children[i]
        i += 1
        next if !grouped && !@children.has_key?(child)
        result = rb_wait_child(child, flags)
        if result < 0
          @children.delete(child)
        elsif result == 0
          pending = true
        else
          child = result >> 16
          raw = result & 65535
          @children.delete(child) if (raw & 127) != 127
          status = wait_status(child, raw)
          @vm.globals["$?"] = status if publish
          return status
      return nil if !pending
      if (flags & 1) != 0
        @vm.globals["$?"] = nil if publish
        return false
      @vm.tasks.pause(~0.001)

  -> wait_for(name, args, env)
    if name == "waitall"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
      pairs = []
      while true
        result = wait(-1)
        break if result == nil
        pairs.push([result.ivars["__pid__"], result])
      return pairs
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
    pid = args.size > 0 ? @vm.rb_to_int(args[0], env) : -1
    flags = args.size > 1 && args[1] != nil ? @vm.rb_to_int(args[1], env) : 0
    @vm.raise_exc("Errno::EINVAL", "Invalid argument") if flags < 0 || flags > 3
    item = wait(pid, flags, name != "status")
    return nil if item == false
    return item == nil ? wait_status(-1, 0) : item if name == "status"
    @vm.raise_exc("Errno::ECHILD", "No child processes") if item == nil
    found = item.ivars["__pid__"]
    name.ends_with?("2") ? [found, item] : found

  -> detach(value, env)
    pid = @vm.rb_to_int(value, env)
    job = ->(values, options) wait(pid)
    thread = RbObject.new(@vm.constants["Thread"])
    blk = RbProc.new([], nil, env, thread, false, job, 0)
    @vm.tasks.initialize_thread(thread, [], blk)
    thread.ivars["__task__"].locals["pid"] = pid
    owner = @vm.singleton_class_of(thread)
    getter = ->(recv, args, kw, block) pid
    owner.methods["pid"] = RbMethod.new("pid", [], nil, nil, owner, getter)
    thread

  -> launch(args, kw, env)
    @vm.raise_exc("NotImplementedError", "spawn requires a native process") if !@vm.stream_output
    child = RbSpawn.new(@vm, @files, env).launch(args, kw)
    @children[child] = true
    child

  -> fork_child(raw, blk)
    if !raw
      child = @vm.call_method(@vm.constants["Process"], "_fork", [], RB_EMPTY_KW, nil, @vm.top_env)
      return child if child != 0
      return nil if blk == nil
      failure = nil
      begin
        @vm.call_proc(blk, [])
      rescue signal
        failure = signal
      exit(@vm.run_at_exit(failure))
    if !@vm.stream_output || !rb_native_posix?() || @vm.tasks.current != @vm.tasks.main
      @vm.raise_exc("NotImplementedError", "fork needs the native main thread")
    child = rb_fork_pipe(-1, -1, -1, -1)
    @vm.raise_exc("SystemCallError", "fork failed") if child < 0
    if child > 0
      @children[child] = true
      return child
    reset_child()

  -> reset_child
    @children = {}
    @vm.globals["$$"] = rb_current_pid(0)
    @vm.globals["$?"] = nil
    @vm.tasks.after_fork()
    0
