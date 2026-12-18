# IO.select preserves the supplied objects and their order. Resolve #to_io
# once, then poll the underlying handles while yielding to other Ruby tasks.
+ RbIOWait
  -> new(@vm, @files, @env)
    @native = rb_native_posix?()

  -> deadline(timeout)
    return nil if timeout == nil
    if !timeout.is_a?(Integer) && !timeout.is_a?(Float) && !timeout.is_a?(RbRational)
      @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(timeout).name + " into time interval")
    seconds = timeout.to_f
    @vm.raise_exc("ArgumentError", "time interval must not be negative") if seconds < ~0.0
    @vm.tasks.monotonic() + seconds

  -> ready?(io, flag)
    fields = io.ivars
    if fields.has_key?("__file__")
      @vm.raise_exc("IOError", "closed stream") if fields["__fd__"] == nil
      return true if flag == 1 && fields["__buffer__"].size > 0
      fh = fields["__file__"]
      fh = fields["__writer__"] if flag == 4 && fields["__writer__"] != nil
      if fh.is_a?(RbPipeEnd)
        return fh.event?(flag)
      @vm.raise_exc("Errno::EBADF", "Bad file descriptor") if fh.closed?()
      return true if flag == 1 || flag == 4
      return false
    fd = fields["__fileno__"]
    @vm.raise_exc("IOError", "uninitialized stream") if fd != 0 && fd != 1 && fd != 2
    @native && (rb_poll_fd(fd, flag, 0) & flag) != 0

  -> pause(until_time)
    remaining = until_time == nil ? ~0.001 : until_time - @vm.tasks.monotonic()
    return false if remaining <= ~0.0
    @vm.tasks.pause(remaining < ~0.001 ? remaining : ~0.001)
    true

  -> select(args)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 4
    until_time = deadline(args.size == 4 ? args[3] : nil)
    events = [1,4,2]
    watches = []
    i = 0
    while i < 3 && i < args.size
      group = args[i]
      if group != nil
        @vm.raise_exc("TypeError", "wrong argument type (expected Array)") if !group.is_a?(Array)
        group.each ->(original)
          io = @files.try_io(original, @env)
          @vm.raise_exc("TypeError", "no implicit conversion into IO") if io == nil
          watches.push([original, io, i, events[i]])
      i += 1
    result = [[],[],[]]
    while true
      found = false
      j = 0
      while j < watches.size
        watch = watches[j]
        if ready?(watch[1], watch[3])
          result[watch[2]].push(watch[0])
          found = true
        j += 1
      return result if found
      return nil if !pause(until_time)

  -> wait(io, name, args)
    mask = 0
    timeout = nil
    numeric = name == "wait" && args.size == 2 && !args[0].is_a?(RbSym) && !args[1].is_a?(RbSym)
    if numeric
      mask = @vm.rb_to_int(args[0], @env)
      @vm.raise_exc("ArgumentError", "Events must be positive integer!") if mask <= 0
      timeout = args[1]
    elsif name != "wait"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      mask = name == "wait_writable" ? 4 : (name == "wait_priority" ? 2 : 1)
      timeout = args[0] if args.size == 1
    else
      args.each ->(val)
        if val.is_a?(RbSym)
          case val.name
          when "r", "read", "readable" then mask |= 1
          when "w", "write", "writable" then mask |= 4
          when "rw", "read_write", "readable_writable" then mask |= 5
          else
            @vm.raise_exc("ArgumentError", "unsupported mode: " + val.name)
        else
          @vm.raise_exc("ArgumentError", "timeout given more than once") if timeout != nil
          timeout = val
      mask = 1 if mask == 0
    until_time = deadline(timeout)
    while true
      flags = 0
      flags |= 1 if (mask & 1) != 0 && ready?(io, 1)
      flags |= 4 if (mask & 4) != 0 && ready?(io, 4)
      flags |= 2 if (mask & 2) != 0 && ready?(io, 2)
      return numeric ? flags : io if flags != 0
      return nil if !pause(until_time)
