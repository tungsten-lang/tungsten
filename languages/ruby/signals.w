use core/atomic

# The scheduler's native trampoline only sets a flag. Ruby code must run
# on the main thread with its own stack, outside the OS signal handler.
-> rb_install_signal(number, callback) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  if callback == 0 || callback == 1
    ccall_nobox("signal", number, callback)
  else
    ccall_nobox("w_signal_trap", number, callback)
  0

+ RbSignals
  ro :armed

  -> new(@vm)
    @names = "EXIT HUP INT QUIT ILL TRAP ABRT BUS FPE KILL USR1 SEGV USR2 PIPE ALRM TERM STKFLT CHLD CONT STOP TSTP TTIN TTOU URG XCPU XFSZ VTALRM PROF WINCH IO PWR SYS".split(" ")
    if rb_native_posix?() && rb_net_is_darwin(0) == 1
      @names = "EXIT HUP INT QUIT ILL TRAP ABRT EMT FPE KILL BUS SEGV SYS PIPE ALRM TERM URG STOP TSTP CONT CHLD TTIN TTOU IO XCPU XFSZ VTALRM PROF WINCH INFO USR1 USR2".split(" ")
    @numbers = {}
    i = 0
    while i < @names.size
      @numbers[@names[i]] = i if @names[i] != "STKFLT"
      i += 1
    @numbers["IOT"] = @numbers["ABRT"]
    @numbers["CLD"] = @numbers["CHLD"]
    @handlers = {}
    @pending = {}
    @callbacks = {}
    @armed = false
    @delivering = false

  -> list
    result = RbHash.new(@vm)
    @numbers.each ->(key, n)
      result.set(RbString.new(key, RB_ENC_ASCII, true), n)
    result

  -> name(number)
    return nil if number < 0 || number >= @names.size || @names[number] == "STKFLT"
    RbString.new(@names[number], RB_ENC_ASCII)

  -> number(value, env)
    if value.is_a?(Integer)
      @vm.raise_exc("ArgumentError", "invalid signal number (" + value.to_s + ")") if value < 0 || value >= @names.size
      return value
    if value.is_a?(RbSym) || value.is_a?(RbString)
      key = rb_to_s(value)
    elsif @vm.lookup_method_on(value, "to_str") != nil
      key = @vm.require_string(value, env).data
    else
      @vm.raise_exc("ArgumentError", "bad signal type " + @vm.class_of(value).name)
    key = key.slice(3, key.size - 3) if key.starts_with?("SIG")
    @vm.raise_exc("ArgumentError", "unsupported signal 'SIG" + key + "'") if !@numbers.has_key?(key)
    @numbers[key]

  -> default_value(n)
    return nil if n == 0 || n == 13
    if ["HUP", "INT", "QUIT", "TERM", "ALRM", "USR1", "USR2"].include?(@names[n])
      return RbString.new("DEFAULT")
    RbString.new("SYSTEM_DEFAULT")

  -> register(n)
    flag = Atomic.new(0)
    notify = ->() flag.store(1)
    @callbacks[n] = notify
    @pending[n] = flag
    rb_install_signal(n, wvalue_bits(notify))
    @armed = true

  -> trap(args, blk, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2 || (args.size == 1 && blk == nil)
    n = number(args[0], env)
    key = @names[n]
    if ["SEGV", "BUS", "ILL", "FPE", "VTALRM"].include?(key)
      @vm.raise_exc("ArgumentError", "can't trap reserved signal: SIG" + key)
    @vm.raise_exc("Errno::EINVAL", "Invalid argument") if key == "KILL" || key == "STOP"
    previous = @handlers.has_key?(n) ? @handlers[n] : default_value(n)
    handler = args.size == 2 ? args[1] : blk
    if handler.is_a?(RbSym) || handler.is_a?(RbString)
      text = rb_to_s(handler)
      text = "DEFAULT" if text == "SIG_DFL"
      text = "IGNORE" if text == "SIG_IGN" || text.size == 0
      handler = RbString.new(text)
    @handlers[n] = handler
    if @vm.stream_output && n != 0
      if handler == nil || (handler.is_a?(RbString) && handler.data == "IGNORE")
        rb_install_signal(n, 1)
        @pending.delete(n)
      elsif handler.is_a?(RbString) && (handler.data == "SYSTEM_DEFAULT" || (handler.data == "DEFAULT" && !ruby_default?(n)))
        rb_install_signal(n, 0)
        @pending.delete(n)
      else
        register(n)
      @armed = @pending.size > 0
    previous

  -> ruby_default?(n)
    value = default_value(n)
    value != nil && value.data == "DEFAULT"

  -> poll
    return if !@armed || @delivering || @vm.tasks.current != @vm.tasks.main
    @delivering = true
    begin
      @pending.keys.each ->(n)
        cell = @pending[n]
        deliver(n) if cell != nil && cell.exchange(0) != 0
    ensure
      @delivering = false

  -> deliver(n)
    handler = @handlers.has_key?(n) ? @handlers[n] : default_value(n)
    return nil if handler == nil
    if handler.is_a?(RbString)
      return nil if n == 0 || handler.data == "IGNORE"
      @vm.errors.system_exit(0, RbString.new("exit")) if handler.data == "EXIT"
      if handler.data == "DEFAULT"
        klass = @vm.constants[n == 2 ? "Interrupt" : "SignalException"]
        values = n == 2 ? [] : [n]
        exc = @vm.errors.construct(klass, values, RB_EMPTY_KW, nil, @vm.top_env)
        # A signal can interrupt a native call. Preserve both that frame
        # and the Ruby source location that invoked it.
        site = @vm.trace.site_at(0)
        if site != nil
          @vm.trace.enter(site, @vm.trace.leaf)
          begin
            @vm.errors.capture_trace(exc)
          ensure
            @vm.trace.leave()
        raise RbSignal.new(:raise, nil, 0, exc)
    @vm.tasks.current.wake_count += 1
    values = n == 0 ? [] : [n]
    @vm.call_method(handler, "call", values, RB_EMPTY_KW, nil, @vm.top_env)

  -> send_to_self(n)
    return false if !@vm.stream_output || n == 0
    if !@handlers.has_key?(n) && ruby_default?(n)
      deliver(n)
      return true
    false

  -> terminate(n)
    return if !@vm.stream_output || n == nil || n <= 0 || n >= @names.size
    rb_install_signal(n, 0)
    rb_child_signal(rb_current_pid(0), n)

  -> broken_pipe
    handler = @handlers[13]
    terminate(13) if handler.is_a?(RbString) && handler.data == "SYSTEM_DEFAULT"
    deliver(13) if handler != nil && !handler.is_a?(RbString)
    @vm.raise_exc("Errno::EPIPE", "Broken pipe")
