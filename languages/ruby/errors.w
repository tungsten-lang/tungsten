# Plain raises share the immutable layout, never the guest string.
RB_EXCEPTION_MESSAGE_KEYS = ["__message__"]

# Use the host C library for localized system messages. Copy its borrowed
# bytes before invoking guest code or crossing a thread boundary.
-> rb_error_text(number) (i64) i64
  address = ccall_nobox("strerror", number) ## i64
  return 0 if address == 0
  rb_pages_read(address, 0, ccall_nobox("strlen", address) ## i64)

# Index by errno. Holes in the Linux ABI retain their numeric positions.
-> rb_errno_names(darwin)
  common = "NOERROR EPERM ENOENT ESRCH EINTR EIO ENXIO E2BIG ENOEXEC EBADF ECHILD "
  middle = "ENOMEM EACCES EFAULT ENOTBLK EBUSY EEXIST EXDEV ENODEV ENOTDIR EISDIR EINVAL ENFILE EMFILE " +
           "ENOTTY ETXTBSY EFBIG ENOSPC ESPIPE EROFS EMLINK EPIPE EDOM ERANGE "
  if darwin
    suffix = "EAGAIN EINPROGRESS EALREADY ENOTSOCK EDESTADDRREQ EMSGSIZE EPROTOTYPE ENOPROTOOPT EPROTONOSUPPORT " +
             "ESOCKTNOSUPPORT ENOTSUP EPFNOSUPPORT EAFNOSUPPORT EADDRINUSE EADDRNOTAVAIL ENETDOWN ENETUNREACH " +
             "ENETRESET ECONNABORTED ECONNRESET ENOBUFS EISCONN ENOTCONN ESHUTDOWN ETOOMANYREFS ETIMEDOUT " +
             "ECONNREFUSED ELOOP ENAMETOOLONG EHOSTDOWN EHOSTUNREACH ENOTEMPTY EPROCLIM EUSERS EDQUOT ESTALE " +
             "EREMOTE EBADRPC ERPCMISMATCH EPROGUNAVAIL EPROGMISMATCH EPROCUNAVAIL ENOLCK ENOSYS EFTYPE EAUTH " +
             "ENEEDAUTH EPWROFF EDEVERR EOVERFLOW EBADEXEC EBADARCH ESHLIBVERS EBADMACHO ECANCELED EIDRM ENOMSG " +
             "EILSEQ ENOATTR EBADMSG EMULTIHOP ENODATA ENOLINK ENOSR ENOSTR EPROTO ETIME EOPNOTSUPP ENOPOLICY " +
             "ENOTRECOVERABLE EOWNERDEAD EQFULL ENOTCAPABLE"
    return (common + "EDEADLK " + middle + suffix).split(" ")
  suffix = "EDEADLK ENAMETOOLONG ENOLCK ENOSYS ENOTEMPTY ELOOP - ENOMSG EIDRM ECHRNG EL2NSYNC EL3HLT EL3RST " +
           "ELNRNG EUNATCH ENOCSI EL2HLT EBADE EBADR EXFULL ENOANO EBADRQC EBADSLT - EBFONT ENOSTR ENODATA " +
           "ETIME ENOSR ENONET ENOPKG EREMOTE ENOLINK EADV ESRMNT ECOMM EPROTO EMULTIHOP EDOTDOT EBADMSG EOVERFLOW " +
           "ENOTUNIQ EBADFD EREMCHG ELIBACC ELIBBAD ELIBSCN ELIBMAX ELIBEXEC EILSEQ ERESTART ESTRPIPE EUSERS " +
           "ENOTSOCK EDESTADDRREQ EMSGSIZE EPROTOTYPE ENOPROTOOPT EPROTONOSUPPORT ESOCKTNOSUPPORT EOPNOTSUPP " +
           "EPFNOSUPPORT EAFNOSUPPORT EADDRINUSE EADDRNOTAVAIL ENETDOWN ENETUNREACH ENETRESET ECONNABORTED " +
           "ECONNRESET ENOBUFS EISCONN ENOTCONN ESHUTDOWN ETOOMANYREFS ETIMEDOUT ECONNREFUSED EHOSTDOWN EHOSTUNREACH " +
           "EALREADY EINPROGRESS ESTALE EUCLEAN ENOTNAM ENAVAIL EISNAM EREMOTEIO EDQUOT ENOMEDIUM EMEDIUMTYPE " +
           "ECANCELED ENOKEY EKEYEXPIRED EKEYREVOKED EKEYREJECTED EOWNERDEAD ENOTRECOVERABLE ERFKILL EHWPOISON"
  (common + "EAGAIN " + middle + suffix).split(" ")

# Shared exception construction for raise/fail and cross-context delivery.
+ RbErrors
  rw :backtrace_limit

  -> new(@vm, @trace)
    @backtrace_limit = -1
    @plain_class = nil
    @plain_epoch = -1
    cls = @vm.c_exception
    detail = ->(exc, args, kw, blk) detailed_message(exc, args, kw)
    full = ->(exc, args, kw, blk) full_message(exc, args, kw)
    cls.methods["detailed_message"] = RbMethod.new("detailed_message", [], nil, nil, cls, detail)
    cls.methods["full_message"] = RbMethod.new("full_message", [], nil, nil, cls, full)

  -> display_name(mod)
    if @vm.lookup_method_on(mod, "name") != nil
      value = @vm.call_method(mod, "name", [], RB_EMPTY_KW, nil, @vm.top_env)
      return value.data if value.is_a?(RbString)
    mod.name

  -> receiver_description(obj)
    return rb_inspect(obj) if obj == nil || obj == true || obj == false
    return "class " + display_name(obj) if obj.is_a?(RbClass)
    return "module " + display_name(obj) if obj.is_a?(RbModule)
    return obj.to_s if obj.is_a?(RbObject) && obj.singleton_cls != nil
    "an instance of " + display_name(@vm.class_of(obj))

  -> system_error(klass, args, env)
    generic = klass == @vm.constants["SystemCallError"]
    if args.size > (generic ? 3 : 2) || (generic && args.size == 0)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    message = args.size > 0 ? args[0] : nil
    where = args.size > (generic ? 2 : 1) ? args.last : nil
    if generic
      number = args.size > 1 ? args[1] : nil
      if args.size == 1 && message.is_a?(Integer)
        number = message
        message = nil
      if number != nil
        number = @vm.rb_to_int(number, env)
        klass = @vm.errno_classes[number] if @vm.errno_classes.has_key?(number)
    else
      number = errno(klass)
    label = "unknown error"
    if number != nil
      if rb_native_posix?()
        raw = rb_error_text(number)
        label = wvalue_from_bits(raw) if raw != 0
      else
        label = number == 22 ? "Invalid argument" : "Unknown error " + number.to_s
    label += " @ " + rb_to_s(where) if where != nil
    label += " - " + @vm.require_string(message, env).data if message != nil
    exc = RbException.new(klass.name, label, klass)
    exc.ivars["__errno__"] = number
    exc

  -> errno(klass)
    cls = klass
    while cls != nil
      return cls.constants["Errno"] if cls.constants.has_key?("Errno")
      cls = cls.superclass
    nil

  -> tty?
    rb_native_posix?() && rb_is_tty(2) != 0

  -> highlight?(kw, default)
    value = kw["highlight"]
    return default if value == nil
    @vm.raise_exc("ArgumentError", "expected true or false as highlight") if value != true && value != false
    value

  -> heading(name, highlight)
    highlight ? rb_byte_string(27) + "\[1;4m" + name + rb_byte_string(27) + "\[m" : name

  -> detailed_message(exc, args, kw)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 0
    highlight = highlight?(kw, false)
    name = exc.klass == nil ? exc.exc_class : exc.klass.name
    text = @vm.call_method(exc, "message", [], RB_EMPTY_KW, nil, @vm.top_env)
    message = rb_to_s(text)
    if message.size == 0
      return RbString.new(heading(name == "RuntimeError" ? "unhandled exception" : name, highlight))
    bold = highlight ? rb_byte_string(27) + "\[1m" : ""
    normal = highlight ? rb_byte_string(27) + "\[m" : ""
    suffix = name.starts_with?("#<") ? "" : " (" + heading(name, highlight) + bold + ")"
    first = message.index("\n")
    if first == nil
      result = bold + message + suffix + normal
    else
      result = bold + message.slice(0, first) + suffix + normal
      rest = message.slice(first + 1, message.size - first - 1)
      if rest.size > 0
        result += "\n" + bold + rest.gsub("\n", normal + "\n" + bold) + normal
    RbString.new(result, text.is_a?(RbString) ? text.encoding : RB_ENC_UTF8)

  -> formatted_exception(exc, options, bottom)
    method = @vm.lookup_method_on(exc, "detailed_message")
    detail = nil
    if method != nil && !method.undefined
      detail = @vm.call_method(exc, "detailed_message", [], options, nil, @vm.top_env)
    if detail == nil
      detail = RbString.new(heading(exc.exc_class, options["highlight"]))
    elsif !detail.is_a?(RbString)
      detail = @vm.require_string(detail, @vm.top_env)
    frames = exc.backtrace
    if frames == nil
      frames = @trace.read("caller", [0], nil)
    head = frames.size > 0 ? frames[0].data + ": " : ""
    lines = [head + detail.data + (detail.data.ends_with?("\n") ? "" : "\n")]
    i = 1
    while i < frames.size
      if @backtrace_limit >= 0 && i > @backtrace_limit
        lines.push("\t ... " + (frames.size - i).to_s + " levels...\n")
        break
      marker = bottom ? i.to_s + ": " : ""
      lines.push("\t" + marker + "from " + frames[i].data + "\n")
      i += 1
    bottom ? lines.reverse().join("") : lines.join("")

  -> full_message(exc, args, kw)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 0
    options = kw.dup()
    highlight = highlight?(options, tty?())
    options["highlight"] = highlight
    order = kw["order"]
    if order != nil && (!order.is_a?(RbSym) || (order.name != "top" && order.name != "bottom"))
      @vm.raise_exc("ArgumentError", "expected :top or :bottom as order")
    bottom = order != nil && order.name == "bottom"
    parts = []
    seen = []
    current = exc
    while current != nil && !seen.include?(current)
      seen.push(current)
      parts.push(formatted_exception(current, options, bottom))
      current = current.cause
    if bottom
      title = highlight ? rb_byte_string(27) + "\[1mTraceback" + rb_byte_string(27) + "\[m" : "Traceback"
      return RbString.new(title + " (most recent call last):\n" + parts.reverse().join(""))
    RbString.new(parts.join(""))

  -> system_exit(status, message)
    exc = RbException.new("SystemExit", message.data, @vm.constants["SystemExit"])
    exc.ivars["__status__"] = status
    exc.ivars["__message__"] = message
    attach(exc, @vm.last_exc)
    capture_trace(exc)
    raise RbSignal.new(:raise, nil, 0, exc)

  -> initialize_exception(exc, args, env)
    if exc.klass != nil && exc.klass.subclass_of?(@vm.constants["Interrupt"])
      exc.ivars["__signo__"] = 2
    elsif exc.klass != nil && exc.klass.subclass_of?(@vm.constants["SignalException"])
      if args.size < 1 || args.size > 2 || (args.size == 2 && !args[0].is_a?(Integer))
        @vm.raise_exc("ArgumentError", "wrong number of arguments")
      n = @vm.signals.number(args[0], env)
      exc.ivars["__signo__"] = n
      signal_name = @vm.signals.name(n)
      label = signal_name == nil ? n.to_s : signal_name.data
      args = [args.size == 2 ? args[1] : RbString.new("SIG" + label)]
    elsif exc.klass != nil && exc.klass.subclass_of?(@vm.constants["SystemExit"])
      status = 0
      if args.size > 0
        first = args[0]
        if first == true || first == false || rb_step_number?(first) || @vm.lookup_method_on(first, "to_int") != nil
          status = first == true ? 0 : (first == false ? 1 : @vm.rb_to_int(first, env))
          args = args.slice(1, args.size - 1)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      exc.ivars["__status__"] = status
    exc.ivars["__message__"] = args.size > 0 ? args[0] : nil
    exc.message = args.size == 0 || args[0] == nil ? exc.exc_class : rb_to_s(args[0])
    nil

  -> construct(klass, args, kw, blk, env)
    exc = RbException.new(klass.name, klass.name, klass)
    init = klass.lookup_method("initialize")
    if init == nil && klass.subclass_of?(@vm.constants["SystemCallError"])
      return system_error(klass, args, env)
    if init != nil
      @vm.invoke_rb_method(init, exc, args, kw, blk)
    else
      initialize_exception(exc, args, env)
      if klass.subclass_of?(@vm.constants["NameError"])
        exc.ivars["__name__"] = args[1] if args.size > 1
        exc.ivars["__args__"] = args[2] if args.size > 2
      if klass.subclass_of?(@vm.constants["NameError"]) || klass.subclass_of?(@vm.constants["FrozenError"])
        exc.ivars["__receiver__"] = kw["receiver"] if kw.has_key?("receiver")
      if klass.subclass_of?(@vm.constants["KeyError"])
        exc.ivars["@key"] = kw["key"] if kw.has_key?("key")
        exc.ivars["@receiver"] = kw["receiver"] if kw.has_key?("receiver")
    exc

  -> attach(exc, cause)
    if cause != nil && !cause.is_a?(RbException)
      @vm.raise_exc("TypeError", "exception object expected")
    return if cause == exc
    parent = cause
    while parent != nil
      @vm.raise_exc("ArgumentError", "circular causes") if parent == exc
      parent = parent.cause
    exc.cause = cause

  -> capture_trace(exc, interrupted = false)
    exc.trace_data = @trace.snapshot(interrupted) if !exc.has_trace?

  -> set_trace(exc, value)
    value = [value] if value.is_a?(RbString)
    return exc.replace_lines(nil) if value == nil
    message = "backtrace must be an Array of String or an Array of Thread::Backtrace::Location"
    @vm.raise_exc("TypeError", message) if !value.is_a?(Array)
    locs = value.size > 0 && value[0].is_a?(RbTraceLocation)
    if locs
      lines = []
      locations = []
    value.each ->(item)
      if locs
        @vm.raise_exc("TypeError", message) if !item.is_a?(RbTraceLocation)
        locations.push(item.copy_location())
        lines.push(@trace.render(item))
      else
        @vm.raise_exc("TypeError", message) if !item.is_a?(RbString)
    return exc.replace_lines(value) if !locs
    exc.trace_data = RbTraceViews.new(lines, locations)
    lines

  # A default StandardError with a string message needs no callback.
  # Recheck the factory and initializer after any method edit.
  -> plain_constructor?(klass)
    if @plain_epoch == @vm.method_epoch && @plain_class == klass
      return true
    return false if !klass.is_a?(RbClass) || !klass.subclass_of?(@vm.c_standard_error)
    return false if @vm.lookup_method_on(klass, "exception") != nil
    return false if klass.lookup_method("initialize") != nil
    # construct supplies additional fields for these families.
    return false if klass.subclass_of?(@vm.constants["SystemCallError"]) || klass.subclass_of?(@vm.constants["NameError"])
    return false if klass.subclass_of?(@vm.constants["FrozenError"]) || klass.subclass_of?(@vm.constants["KeyError"])
    @plain_class = klass
    @plain_epoch = @vm.method_epoch
    true

  -> plain_exception(klass, message)
    exc = RbException.new(klass.name, message.data, klass)
    exc.init_fields(RB_EXCEPTION_MESSAGE_KEYS, message, nil)

  -> plain_raise(klass, message, previous)
    exc = plain_exception(klass, message)
    attach(exc, previous) if previous != nil
    exc.trace_data = @trace.snapshot(false)
    exc

  -> prepare(args, kw, env, previous, capture = true)
    if kw.size > 0
      extra = {}
      kw.each ->(k, v) extra[k] = v if k != "cause"
      args = @vm.with_keyword_hash(args, extra) if extra.size > 0
    if args.size == 0
      @vm.raise_exc("ArgumentError", "only cause is given with no arguments") if kw.has_key?("cause")
      return previous if previous != nil
      exc = RbException.new("RuntimeError", "", @vm.constants["RuntimeError"])
    else
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 3
      candidate = args[0]
      if candidate.is_a?(RbString) && args.size == 1
        exc = RbException.new("RuntimeError", candidate.data, @vm.constants["RuntimeError"])
      else
        klass = candidate.is_a?(RbClass) && candidate.subclass_of?(@vm.c_exception)
        if !klass && !candidate.is_a?(RbException) && @vm.lookup_method_on(candidate, "exception") == nil
          @vm.raise_exc("TypeError", "exception class/object expected")
        if klass && args.size > 1 && args[1].is_a?(RbString) && !@vm.tracing &&
           (env == nil || env.activated == nil) && plain_constructor?(candidate)
          exc = plain_exception(candidate, args[1])
        else
          params = args.size > 1 ? [args[1]] : []
          exc = @vm.call_method(candidate, "exception", params, RB_EMPTY_KW, nil, env)
        @vm.raise_exc("TypeError", "exception object expected") if !exc.is_a?(RbException)
      set_trace(exc, args[2]) if args.size == 3
    if kw.has_key?("cause")
      attach(exc, kw["cause"]) if kw["cause"] != nil || !exc.has_trace?
    elsif exc.cause == nil && !exc.has_trace?
      attach(exc, previous)
    capture_trace(exc) if capture
    exc

  -> dispatch(exc, name, args, env)
    if (name == "signo" || name == "signm") && exc.ivars.has_key?("__signo__")
      return [true, name == "signo" ? exc.ivars["__signo__"] : RbString.new(exc.message)]
    if name == "errno" && exc.klass != nil && exc.klass.subclass_of?(@vm.constants["SystemCallError"])
      return [true, exc.ivars.has_key?("__errno__") ? exc.ivars["__errno__"] : errno(exc.klass)]
    if exc.exc_class == "LocalJumpError"
      return [true, exc.ivars["__reason__"]] if name == "reason"
      return [true, exc.ivars["__value__"]] if name == "exit_value"
    if exc.exc_class == "UncaughtThrowError"
      return [true, exc.ivars["__tag__"]] if name == "tag"
      return [true, exc.ivars["__value__"]] if name == "value"
    if name == "path" && exc.klass != nil && (exc.klass.subclass_of?(@vm.constants["LoadError"]) || exc.exc_class == "SyntaxError")
      return [true, exc.ivars["@path"]]
    if (name == "status" || name == "success?") && exc.klass != nil && exc.klass.subclass_of?(@vm.constants["SystemExit"])
      status = exc.ivars["__status__"]
      return [true, name == "status" ? status : status == 0]
    case name
    when "exception"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      return [true, exc] if args.size == 0 || args[0] == exc
      other = RbException.new(exc.exc_class, exc.message, exc.klass)
      other.ivars = exc.ivars.dup()
      other.trace_data = exc.trace_views()
      other.cause = exc.cause
      initialize_exception(other, args, env)
      return [true, other]
    when "=="
      other = args[0]
      return [true, false] if !other.is_a?(RbException) || @vm.class_of(other) != @vm.class_of(exc)
      left = @vm.call_method(exc, "message", [], RB_EMPTY_KW, nil, env)
      right = @vm.call_method(other, "message", [], RB_EMPTY_KW, nil, env)
      return [true, rb_eq?(left, right) && rb_eq?(exc.backtrace, other.backtrace)]
    when "inspect"
      msg = rb_to_s(@vm.call_method(exc, "to_s", [], RB_EMPTY_KW, nil, env))
      return [true, RbString.new(msg.size == 0 ? exc.exc_class : "#<" + exc.exc_class + ": " + msg + ">")]
    when "cause" then return [true, exc.cause]
    when "message" then return [true, @vm.call_method(exc, "to_s", [], RB_EMPTY_KW, nil, env)]
    when "to_s"
      msg = exc.read_field("__message__")
      return [true, msg] if msg.is_a?(RbString)
      return [true, RbString.new(exc.message)] if msg == nil
      return [true, @vm.call_method(msg, "to_s", [], RB_EMPTY_KW, nil, env)]
    when "backtrace" then return [true, exc.backtrace]
    when "backtrace_locations" then return [true, exc.locations]
    when "set_backtrace"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, set_trace(exc, args[0])]
    else
      return [false, nil]
