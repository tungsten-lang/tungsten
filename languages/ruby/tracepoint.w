# Each activation captures its own filters. The active event belongs to
# the task, so a callback that yields doesn't suppress another thread.
RB_TRACE_EVENTS = ("line class end call return c_call c_return b_call b_return " +
                   "raise rescue thread_begin thread_end fiber_switch script_compiled").split(" ")
RB_TRACE_READERS = ("event lineno path method_id callee_id defined_class binding self " +
                    "return_value raised_exception parameters eval_script").split(" ")

+ RbTraceHook
  ro :object, :callback, :events, :legacy
  rw :active

  -> new(@object, @callback, @events, @legacy = false)
    @active = nil

+ RbTraceActivation
  ro :hook, :thread, :target, :line

  -> new(@hook, @thread, @target, @line)

  -> matches?(event, thread, env, line)
    return false if @hook.active != self || !@hook.events.include?(event)
    return false if @thread != nil && thread != @thread
    return false if @line != nil && event == "line" && @line != line
    if @target != nil
      frame = env
      while frame != nil
        return true if frame.trace_body == @target
        break if frame.trace_body.is_a?(RbMethod)
        frame = frame.parent
      return false
    true

+ RbTraceEvent
  ro :event, :site, :env, :value, :method_name, :callee, :owner, :receiver, :line

  -> new(@event, @site, @env, @value, native, receiver, @line, vm)
    if native != nil
      @receiver = receiver
      @method_name = native
      @callee = native
      @owner = vm.reflected_owner(receiver, native, nil, false)
    else
      @receiver = @env.self_obj
      @method_name = @env.get("__super_name__")
      @callee = @env.get("__callee_name__")
      @owner = @env.get("__super_owner__")

  -> path
    @site == nil ? nil : @site.filename

+ RbTracePoints
  ro :klass

  -> new(@vm, @symbols)
    @klass = RbClass.new("TracePoint", @vm.c_object)
    @vm.c_object.constants["TracePoint"] = @klass
    @vm.constants["TracePoint"] = @klass
    @listeners = []
    @legacy = nil

  -> supports?(recv, nm)
    if recv == @klass
      return nm == "new" || nm == "trace" || nm == "allow_reentry"
    recv.is_a?(RbObject) && recv.klass == @klass && (nm == "enable" || nm == "disable" || nm == "enabled?" || RB_TRACE_READERS.include?(nm))

  -> build(args, blk, env)
    events = []
    args.each ->(name)
      sym = name
      if !sym.is_a?(RbSym) && !sym.is_a?(RbString)
        if @vm.lookup_method_on(name, "to_sym") == nil
          @vm.raise_exc("TypeError", "expected a symbol")
        sym = @vm.call_method(name, "to_sym", [], RB_EMPTY_KW, nil, env)
        @vm.raise_exc("TypeError", "expected a symbol") if !sym.is_a?(RbSym)
      event = rb_to_s(sym)
      @vm.raise_exc("ArgumentError", "unknown event: " + event) if !RB_TRACE_EVENTS.include?(event)
      events.push(event)
    @vm.raise_exc("ArgumentError", "must be called with a block") if blk == nil
    obj = RbObject.new(@klass)
    hook = RbTraceHook.new(obj, blk, args.size == 0 ? RB_TRACE_EVENTS : events)
    obj.ivars["__trace_hook__"] = hook
    hook

  # Replace the list so enable/disable inside callbacks cannot disturb
  # iteration over the current event. Global hooks precede local hooks.
  -> install(hook, active)
    listeners = []
    listeners.push(active) if active != nil && active.target == nil
    @listeners.each ->(entry)
      listeners.push(entry) if entry.hook != hook && entry.target == nil
    listeners.push(active) if active != nil && active.target != nil
    @listeners.each ->(entry)
      listeners.push(entry) if entry.hook != hook && entry.target != nil
    @listeners = listeners
    hook.active = active
    @vm.tracing = listeners.size > 0

  -> set_function(proc)
    if proc != nil && !proc.is_a?(RbProc)
      @vm.raise_exc("TypeError", "trace_func needs to be Proc")
    install(@legacy, nil) if @legacy != nil
    @legacy = nil
    if proc != nil
      events = "line call return c_call c_return class end raise".split(" ")
      @legacy = RbTraceHook.new(nil, proc, events, true)
      install(@legacy, RbTraceActivation.new(@legacy, nil, nil, nil))
    proc

  -> activation(hook, kw, blk, env)
    target = kw["target"]
    line = kw["target_line"]
    thread = blk == nil ? nil : @vm.tasks.current.thread
    thread = kw["target_thread"] if kw.has_key?("target_thread")
    if thread != nil && @vm.class_of(thread) != @vm.constants["Thread"]
      @vm.raise_exc("TypeError", "expected Thread")
    if hook.active != nil && (target != nil || hook.active.target != nil)
      @vm.raise_exc("ArgumentError", "can't nest-enable a targeting TracePoint")
    if line != nil
      @vm.raise_exc("ArgumentError", "only target_line is specified") if target == nil
      if !hook.events.include?("line")
        @vm.raise_exc("ArgumentError", "target_line is specified, but line event is not specified")
      line = @vm.rb_to_int(line, env)
    if target != nil
      site = nil
      if target.is_a?(RbProc)
        site = target.site
        possible = hook.events.include?("b_call") || hook.events.include?("b_return") || hook.events.include?("line")
        @vm.raise_exc("ArgumentError", "can not enable any hooks") if !possible
        target = target.definition
      elsif target.is_a?(RbObject) && (target.klass == @vm.c_method || target.klass == @vm.c_unbound_method)
        target = target.ivars["__method__"]
        site = target.source_node if target != nil
      if site == nil
        @vm.raise_exc("ArgumentError", "specified target is not supported")
      if line != nil && (line < site.line || (site.end_line != nil && line > site.end_line))
        @vm.raise_exc("ArgumentError", "can not enable any hooks")
    RbTraceActivation.new(hook, thread, target, line)

  -> toggle(hook, enable, kw, blk, env)
    previous = hook.active
    if !enable && previous != nil && previous.target != nil && blk != nil
      @vm.raise_exc("ArgumentError", "can't disable a targeting TracePoint in a block")
    install(hook, enable ? activation(hook, kw, blk, env) : nil)
    return previous != nil if blk == nil
    begin
      return @vm.call_proc(blk, [])
    ensure
      install(hook, previous)

  -> allow_reentry(blk)
    task = @vm.tasks.current
    previous = task.trace_event
    @vm.raise_exc("RuntimeError", "no need to allow reentrance") if previous == nil
    task.trace_event = nil
    begin
      return @vm.call_proc(blk, [])
    ensure
      task.trace_event = previous

  -> emit(event, site, env, value = nil, native = nil, receiver = nil)
    task = @vm.tasks.current
    return nil if task.trace_event != nil || env == nil
    line = site == nil ? 0 : site.line
    if (event == "return" || event == "b_return" || event == "end") && site != nil && site.end_line != nil
      line = site.end_line
    listeners = @listeners
    record = nil
    i = 0
    while i < listeners.size
      entry = listeners[i]
      if entry.matches?(event, task.thread, env, line)
        record = RbTraceEvent.new(event, site, env, value, native, receiver, line, @vm) if record == nil
        task.trace_event = record
        begin
          hook = entry.hook
          if hook.legacy
            label = RbString.new(event.replace("_", "-"))
            args = [label, read(record, "path"), line, read(record, "method_id"), read(record, "binding"), record.owner]
            @vm.call_proc(hook.callback, args)
          else
            @vm.call_proc(hook.callback, [hook.object])
        ensure
          task.trace_event = nil
      i += 1
    nil

  -> describe(hook, record, env)
    if record == nil
      return hook.active == nil ? "#<TracePoint:disabled>" : "#<TracePoint:enabled>"
    event = record.event
    text = "#<TracePoint:" + event
    if event == "thread_begin" || event == "thread_end"
      thread = @vm.tasks.current.thread
      return text + " " + @vm.call_method(thread, "inspect", [], RB_EMPTY_KW, nil, env).data + ">"
    if event == "call" || event == "return" || event == "c_call" || event == "c_return"
      text += " '" + record.method_name.to_s + "'"
    text + " " + record.path().to_s + ":" + record.line.to_s + ">"

  -> read(record, name)
    @vm.raise_exc("RuntimeError", "access from outside") if record == nil
    event = record.event
    case name
    when "event" then return @symbols.intern(event)
    when "path" then return record.path() == nil ? nil : RbString.new(record.path())
    when "lineno" then return record.line
    when "method_id" then return record.method_name == nil ? nil : @symbols.intern(record.method_name)
    when "callee_id" then return record.callee == nil ? nil : @symbols.intern(record.callee)
    when "defined_class" then return record.owner
    when "binding" then return RbBinding.new(record.env, record.site)
    when "self" then return record.receiver
    when "parameters"
      if event == "b_call" || event == "b_return"
        pr = record.env.trace_proc
        return @vm.parameter_names(pr.params, pr.is_lambda)
      if event == "call" || event == "return"
        return @vm.parameter_names(record.env.trace_body.params, true)
      return [[@symbols.intern("rest")]] if event == "c_call" || event == "c_return"
    when "raised_exception" then return record.value if event == "raise" || event == "rescue"
    when "return_value" then return record.value if event == "return" || event == "b_return" || event == "c_return"
    when "eval_script" then return record.value if event == "script_compiled"
    @vm.raise_exc("RuntimeError", "not supported by this event")

  -> dispatch(recv, nm, args, kw, blk, env)
    if recv == @klass
      if nm == "new" || nm == "trace"
        hook = build(args, blk, env)
        install(hook, activation(hook, kw, nil, env)) if nm == "trace"
        return [true, hook.object]
      return [true, allow_reentry(blk)] if nm == "allow_reentry"
    else
      hook = recv.ivars["__trace_hook__"]
      if nm == "enable" || nm == "disable"
        @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
        return [true, toggle(hook, nm == "enable", kw, blk, env)]
      return [true, hook.active != nil] if nm == "enabled?"
      record = @vm.tasks.current.trace_event
      return [true, RbString.new(describe(hook, record, env))] if nm == "inspect" || nm == "to_s"
      return [true, read(record, nm)] if RB_TRACE_READERS.include?(nm)
    return [false, nil]
