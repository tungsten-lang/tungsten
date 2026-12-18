# Guest threads are multiplexed on a native scheduler thread. A task
# that is not running has no assigned OS thread.
-> rb_current_native_thread_id(unused) (i64) i64
  on macos
    ptr = stack_alloc(8) ## i64
    rc = ccall_nobox("pthread_threadid_np", 0 ## i64, ptr ## i64) & 0xffffffff
    return -1 if rc != 0
    return ptr_load_u64(ptr) ## i64
  on linux
    return ccall_nobox("gettid") & 0xffffffff
  -1

# A Ruby thread owns a root fiber. Each suspended execution keeps its
# Tungsten stack in a goroutine, and its Ruby registers and call sites here.
# Only the task holding the VM runs Ruby code.
+ RbTask
  ro :fiber, :thread, :block, :locals, :locks, :interrupts, :masks, :comparisons
  rw :wake_count, :joining, :defer_signal, :storage, :trace_event
  rw :packet, :suspended, :return_to, :blocking
  rw :context, :sender, :running, :finished, :args, :result, :failure, :pending, :gate, :started, :waiting, :wake_at, :active

  -> new(@fiber, @thread, @block, @args)
    @suspended = nil
    @trace_event = nil
    @comparisons = []
    @wake_count = 0
    @joining = false
    @defer_signal = false
    @storage = nil
    @packet = nil
    @return_to = nil
    @blocking = false
    @gate = nil
    @started = false
    @running = false
    @finished = false
    @waiting = false
    @wake_at = nil
    @sender = nil
    @result = nil
    @failure = nil
    @pending = nil
    @interrupts = []
    @masks = []
    @context = nil
    @active = self
    @locks = []
    @locals = {}
    @fiber.ivars["__task__"] = self

+ RbTasks
  ro :current, :main, :group_class, :live

  -> new(@vm, @threads, @fibers)
    @group_class = RbClass.new("ThreadGroup", @vm.c_object)
    @group_class.constants["Default"] = RbObject.new(@group_class)
    @vm.c_object.constants["ThreadGroup"] = @group_class
    @vm.constants["ThreadGroup"] = @group_class
    @main = root(RbObject.new(@threads), nil, [])
    @main.thread.ivars["__group__"] = @group_class.constants["Default"]
    @current = @main
    @main.started = true
    @main.running = true
    @live = [@main]
    @native = rb_native_posix?()
    @ready = false
    @ticks = 0

  -> after_fork
    @live.each ->(task)
      task.finished = true if task != @current
    @live = [@current]
    @vm.scheduling = false

  -> root(thread, block, args)
    task = RbTask.new(RbObject.new(@fibers), thread, block, args)
    task.blocking = true
    thread.ivars["__task__"] = task
    thread.ivars["__vars__"] = {}
    thread.ivars["__report__"] = @threads.ivars["@report_on_exception"]
    thread.ivars["__priority__"] = 0
    task

  -> thread_task
    @current.thread.ivars["__task__"]

  -> monotonic
    clock()

  # Thread#raise belongs to the whole thread, independent of the active
  # fiber. Fiber transfers and termination still use the one-shot slot.
  -> pending_interrupt?(root_task, args)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    return root_task.interrupts.size > 0 if args.size == 0
    @vm.raise_exc("TypeError", "class or module required") if !args[0].is_a?(RbModule)
    i = 0
    while i < root_task.interrupts.size
      return true if @vm.kind_of_module?(root_task.interrupts[i].exc, args[0])
      i += 1
    false

  -> handle_interrupt(args, blk)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    @vm.raise_exc("ArgumentError", "block is needed") if blk == nil
    mask = args[0]
    @vm.raise_exc("TypeError", "expected Hash") if !mask.is_a?(RbHash)
    entries = {}
    mask.entries.each ->(pair)
      how = pair[1]
      if !how.is_a?(RbSym) || (how.name != "never" && how.name != "immediate" && how.name != "on_blocking")
        @vm.raise_exc("ArgumentError", "unknown mask signature")
      entries[pair[0]] = how.name if pair[0].is_a?(RbModule)
    stack = thread_task().masks
    stack.push(entries)
    begin
      check_signal()
      @vm.call_proc(blk, [])
    ensure
      stack.pop()
      check_signal()

  -> masked?(root_task, exc, blocking)
    i = root_task.masks.size - 1
    return false if i < 0
    ancestors = @vm.class_of(exc).ancestors()
    while i >= 0
      j = 0
      while j < ancestors.size
        how = root_task.masks[i][ancestors[j]]
        return how == "never" || (how == "on_blocking" && !blocking) if how != nil
        j += 1
      i -= 1
    false

  -> next_interrupt(root_task, blocking)
    i = 0
    while i < root_task.interrupts.size
      return i if !masked?(root_task, root_task.interrupts[i].exc, blocking)
      i += 1
    -1

  -> check_signal(blocking = false)
    return nil if @current.defer_signal
    @vm.signals.poll() if @vm.signals.armed
    signal = @current.pending
    # An earlier Thread#raise is delivered before a subsequent kill.
    if signal != nil && signal.kind == :thread_exit && next_interrupt(thread_task(), true) >= 0
      signal = nil
      blocking = true
    if signal != nil
      @current.pending = nil
    else
      owner = thread_task()
      idx = next_interrupt(owner, blocking || @current.waiting || @current.joining)
      return nil if idx < 0
      signal = owner.interrupts[idx]
      owner.interrupts.delete_at(idx)
    if signal.kind == :raise && signal.exc != nil
      if @vm.lookup_method_on(signal.exc, "exception") != nil
        @vm.call_method(signal.exc, "exception", [], RB_EMPTY_KW, nil, @vm.top_env)
      @vm.errors.capture_trace(signal.exc, true)
    raise signal

  -> run_task(task)
    task.gate.recv()
    begin
      check_signal()
      if @vm.tracing && task == thread_task()
        @vm.tracepoints.emit("thread_begin", task.block.site, task.block.env)
      begin
        task.result = @vm.call_proc(task.block, task.args, RB_EMPTY_KW, nil, true)
      ensure
        if @vm.tracing && task == thread_task()
          @vm.tracepoints.emit("thread_end", task.block.site, task.block.env)
    rescue signal
      if !signal.is_a?(RbSignal) || (signal.kind != :fiber_exit && (signal.kind != :thread_exit || task != thread_task()))
        if signal.is_a?(RbSignal) && (signal.kind == :break || signal.kind == :return)
          exc = RbException.new("LocalJumpError", "unexpected " + signal.kind.to_s, @vm.constants["LocalJumpError"])
          signal = RbSignal.new(:raise, nil, 0, exc)
        task.failure = signal
    if task == thread_task() && task.failure != nil && task.thread.ivars["__report__"] == true
      report_failure(task)
    while task.locks.size > 0
      @vm.sync_objects.unlock(task.locks.last)
    task.finished = true
    task.running = false
    if task != thread_task()
      target = task.sender == nil ? task.return_to : task.sender
      target.packet = task.result
      target.pending = task.failure if task.failure != nil
    else
      @live.delete(task)
      @vm.scheduling = @live.size > 1
      target = @main.active
      # SystemExit raised in a worker is delivered to the main thread
      # independently of the abort_on_exception setting.
      failure = task.failure
      exiting = failure.is_a?(RbSignal) && failure.exc != nil && failure.exc.exc_class == "SystemExit"
      if failure != nil && (exiting || task.thread.ivars["__abort__"] == true || @threads.ivars["@abort_on_exception"] == true)
        target.pending = task.failure
    switch_to(target, true)

  -> report_failure(task)
    signal = task.failure
    return nil if !signal.is_a?(RbSignal) || signal.exc == nil || signal.exc.exc_class == "SystemExit"
    begin
      text = on_thread(task.thread, "inspect", [], RB_EMPTY_KW, nil, @vm.top_env)[1].data
      text += " terminated with exception (report_on_exception is true):\n"
      text += @vm.errors.full_message(signal.exc, [], {"highlight": false}).data
      @vm.call_method(@vm.globals["$stderr"], "write", [RbString.new(text)], RB_EMPTY_KW, nil, @vm.top_env)
    rescue error
      # A failing diagnostic stream must not replace the original failure.
      raise error if !error.is_a?(RbSignal)

  -> switch_to(target, done = false)
    previous = @current
    return nil if previous == target
    if !@native
      @vm.raise_exc("NotImplementedError", "suspending a Ruby task needs the native scheduler")
    if !@ready
      # The scheduler takes a boxed WValue. An integer literal passed
      # straight to ccall is a raw C integer and the hint is rejected.
      stack_bytes = 4194304
      ccall("w_goroutine_stack_size_hint", stack_bytes)
      @ready = true
    previous.gate = Channel.new(1) if previous.gate == nil
    target.gate = Channel.new(1) if target.gate == nil
    if !target.started
      target.started = true
      go ->
        run_task(target)
    ctx = @vm.swap_task_context(target.context)
    previous.context = ctx if !done
    target.context = nil
    previous.thread.ivars["__last_line__"] = @vm.globals["$_"]
    @vm.globals["$_"] = target.thread.ivars["__last_line__"]
    previous.thread.ivars["__last_status__"] = @vm.globals["$?"]
    @vm.globals["$?"] = target.thread.ivars["__last_status__"]
    @current = target
    target.running = true
    target.thread.ivars["__task__"].active = target
    target.gate.send(true)
    return nil if done
    previous.gate.recv()
    check_signal()
    nil

  -> tick
    @ticks += 1
    if @ticks >= 4096
      @ticks = 0
      @vm.signals.poll() if @vm.signals.armed
      schedule()

  -> schedule
    root_task = thread_task()
    i = @live.index(root_task)
    step = 1
    while step < @live.size
      other = @live[(i + step) % @live.size]
      candidate = other.active
      if !other.finished && (!candidate.waiting || candidate.pending != nil || (!candidate.defer_signal && next_interrupt(other, true) >= 0) || (candidate.wake_at != nil && clock() >= candidate.wake_at))
        switch_to(candidate)
        return true
      step += 1
    false

  -> pass
    schedule()
    nil

  # When every Ruby thread is waiting, sleep only until the earliest
  # deadline. A long timeout on the last runnable thread must not keep
  # another thread from waking up for a short IO poll.
  -> next_deadline
    deadline = nil
    i = 0
    while i < @live.size
      task = @live[i].active
      if task.waiting && task.wake_at != nil && (deadline == nil || task.wake_at < deadline)
        deadline = task.wake_at
      i += 1
    deadline

  -> pause(seconds)
    start = clock()
    task = @current
    task.waiting = true
    task.wake_at = seconds == nil ? nil : start + seconds
    begin
      check_signal(true)
      while task.waiting && (task.wake_at == nil || clock() < task.wake_at)
        if !schedule()
          deadline = next_deadline()
          if deadline == nil
            @vm.raise_exc("ThreadError", "No live threads left. Deadlock?") if @live.size == 1 && !@vm.signals.armed && @threads.ivars["@ignore_deadlock"] != true
            sleep(~0.001)
          else
            remaining = deadline - clock()
            remaining = ~0.01 if @vm.signals.armed && remaining > ~0.01
            sleep(remaining) if remaining > ~0.0
        check_signal(true)
    ensure
      task.waiting = false
      task.wake_at = nil
    (clock() - start + ~0.5).to_i

  -> sleep_args(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    return pause(nil) if args.size == 0 || args[0] == nil
    value = args[0]
    if value.is_a?(Integer) || value.is_a?(Float) || value.is_a?(RbRational)
      seconds = value.to_f
    else
      if @vm.lookup_method_on(value, "divmod") == nil
        @vm.raise_exc("TypeError", "can't convert into time interval")
      parts = @vm.call_method(value, "divmod", [1], RB_EMPTY_KW, nil, env)
      if !parts.is_a?(Array) || parts.size != 2 || !rb_step_number?(parts[1])
        @vm.raise_exc("TypeError", "invalid divmod result")
      seconds = @vm.rb_to_int(parts[0], env).to_f + parts[1].to_f
    @vm.raise_exc("ArgumentError", "time interval must not be negative") if seconds < ~0.0
    pause(seconds)

  -> terminate(task)
    return task.thread if task.finished
    task.thread.ivars["__dying__"] = true
    signal = RbSignal.new(:thread_exit)
    raise signal if task == thread_task()
    task.active.pending = signal
    task.thread

  # Shutdown interrupts each thread's active fiber. Suspended sibling
  # fibers do not resume just to unwind their ensure clauses.
  -> shutdown
    return if !@native || @current != @main
    while @live.size > 1
      target = @live.last
      terminate(target)
      switch_to(target.active)

  -> packed(args)
    return nil if args.size == 0
    args.size == 1 ? args[0] : args

  -> local_key(key, env)
    return key.name if key.is_a?(RbSym)
    if !key.is_a?(RbString) && @vm.lookup_method_on(key, "to_str") == nil
      @vm.raise_exc("TypeError", rb_inspect(key) + " is not a symbol")
    @vm.require_string(key, env).data

  -> valid_storage(value)
    return nil if value == nil
    @vm.raise_exc("TypeError", "storage must be a hash") if !value.is_a?(RbHash)
    @vm.raise_exc("FrozenError", "storage must not be frozen") if value.frozen
    value.entries.each ->(pair)
      @vm.raise_exc("TypeError", "storage keys must be symbols") if !pair[0].is_a?(RbSym)
    value

  -> on_fiber_class(klass, nm, args, kw, blk, env)
    case nm
    when "new"
      @vm.raise_exc("ArgumentError", "tried to create Proc object without a block") if blk == nil
      task = RbTask.new(RbObject.new(klass), @current.thread, blk, [])
      if kw.has_key?("storage")
        task.storage = valid_storage(kw["storage"])
      elsif @current.storage != nil
        task.storage = @current.storage.dup()
      task.blocking = rb_truthy?(kw["blocking"])
      return [true, task.fiber]
    when "current" then return [true, @current.fiber]
    when "[]", "[]="
      key = RbSym.new(local_key(args[0], env))
      if nm == "[]="
        @current.storage = RbHash.new(@vm) if @current.storage == nil
        if args[1] == nil
          @current.storage.delete(key)
        else
          @current.storage.set(key, args[1])
        return [true, args[1]]
      return [true, @current.storage == nil ? nil : @current.storage.get(key)]
    when "blocking"
      task = @current
      was = task.blocking
      task.blocking = true
      begin
        result = @vm.call_proc(blk, [task.fiber])
      ensure
        task.blocking = was
      return [true, result]
    when "yield"
      source = @current
      target = source.sender
      @vm.raise_exc("FiberError", "attempt to yield on a not resumed fiber") if target == nil
      source.sender = nil
      source.suspended = :yield
      target.packet = packed(args)
      switch_to(target)
      return [true, source.packet]
    when "blocking?" then return [true, @current.blocking ? 1 : false]
    when "scheduler", "current_scheduler" then return [true, @current.thread.ivars["__scheduler__"]]
    else
      return [false, nil]

  -> deliver(task, args, kw, env)
    exc = @vm.errors.prepare(args, kw, env, args.size == 0 ? nil : @vm.last_exc, false)
    task.pending = RbSignal.new(:raise, nil, 0, exc)

  -> on_fiber(obj, nm, args, kw, env)
    target = obj.ivars["__task__"]
    source = @current
    case nm
    when "inspect", "to_s"
      state = target.finished ? "terminated" : (!target.started ? "created" : (target.suspended == nil ? "resumed" : "suspended"))
      site = ""
      if target.block != nil && target.block.site != nil
        node = target.block.site
        site = node.filename.to_s + ":" + node.line.to_s + " "
      return [true, RbString.new("#<Fiber:0x" + (wvalue_bits(obj) & 0xffffffffffff).to_s(16) + " " + site + "(" + state + ")>")]
    when "kill"
      if !target.started
        target.finished = true
      elsif !target.finished
        target.pending = RbSignal.new(:fiber_exit)
        check_signal() if source == target
        target.sender = source if target.suspended != nil
        switch_to(target)
      return [true, obj]
    when "storage", "storage="
      @vm.raise_exc("ArgumentError", "Fiber storage can only be accessed from the Fiber it belongs to") if source != target
      target.storage = valid_storage(args[0]) if nm == "storage="
      return [true, target.storage]
    when "alive?" then return [true, !target.finished]
    when "blocking?" then return [true, target.blocking]
    when "resume", "transfer", "raise"
      @vm.raise_exc("FiberError", "fiber called across threads") if target.thread != source.thread
      @vm.raise_exc("FiberError", "dead fiber called") if target.finished
      transferring = nm == "transfer"
      return [true, packed(args)] if transferring && source == target
      if nm == "raise" && target.started && target.suspended == nil
        exc = @vm.errors.prepare(args, kw, env, @vm.last_exc)
        raise RbSignal.new(:raise, nil, 0, exc)
      @vm.raise_exc("FiberError", "attempt to resume the current fiber") if source == target
      if target.started && target.suspended == nil
        @vm.raise_exc("FiberError", "attempt to resume a resuming fiber")
      if nm == "raise"
        @vm.raise_exc("FiberError", "cannot raise exception on unborn fiber") if !target.started
        deliver(target, args, kw, env)
      elsif transferring && target.suspended == :yield
        @vm.raise_exc("FiberError", "attempt to transfer to a yielding fiber")
      elsif !transferring && target.suspended == :transfer
        @vm.raise_exc("FiberError", "attempt to resume a transferring fiber")
      if !target.started
        target.args = args
      target.packet = packed(args)
      target.suspended = nil
      if transferring
        source.suspended = :transfer
        if target == thread_task() || source == thread_task()
          target.return_to = thread_task()
        elsif source.sender != nil
          target.return_to = source
        else
          target.return_to = source.return_to == nil ? thread_task() : source.return_to
      else
        target.sender = source
      switch_to(target)
      source.suspended = nil
      return [true, source.packet]
    else
      return [false, nil]

  -> initialize_thread(thread, args, blk)
    @vm.raise_exc("ThreadError", "already initialized thread") if thread.ivars.has_key?("__task__")
    @vm.raise_exc("ThreadError", "must be called with a block") if blk == nil
    task = root(thread, blk, args)
    thread.ivars["__group__"] = @current.thread.ivars["__group__"]
    task.storage = @current.storage.dup() if @current.storage != nil
    @live.push(task)
    @vm.scheduling = true
    thread

  -> on_group(obj, nm, args)
    case nm
    when "list"
      members = []
      @live.each ->(root) members.push(root.thread) if root.thread.ivars["__group__"] == obj
      return [true, members]
    when "enclosed?" then return [true, obj.ivars["__enclosed__"] == true]
    when "enclose"
      obj.ivars["__enclosed__"] = true
      return [true, obj]
    when "add"
      t = args[0]
      if !t.is_a?(RbObject) || !t.klass.subclass_of?(@threads)
        @vm.raise_exc("TypeError", "expected Thread")
      from = t.ivars["__group__"]
      if obj.frozen || from.frozen || obj.ivars["__enclosed__"] == true || from.ivars["__enclosed__"] == true
        @vm.raise_exc("ThreadError", "cannot move thread between enclosed groups")
      t.ivars["__group__"] = obj
      return [true, obj]
    else
      return [false, nil]

  -> status(task)
    return "dead" if task.finished
    return "sleep" if task.active.waiting || task.active.joining
    return "aborting" if task.thread.ivars["__dying__"] == true
    "run"

  -> on_thread_class(klass, nm, args, kw, blk, env)
    case nm
    when "allocate" then @vm.raise_exc("TypeError", "allocator undefined for Thread")
    when "new", "start", "fork"
      thread = RbObject.new(klass)
      init = klass.lookup_method("initialize")
      if nm == "new" && init != nil
        @vm.invoke_rb_method(init, thread, args, kw, blk)
        @vm.raise_exc("ThreadError", "uninitialized thread") if !thread.ivars.has_key?("__task__")
      else
        @vm.raise_exc("ArgumentError", "tried to create Proc object without a block") if nm != "new" && blk == nil
        initialize_thread(thread, args, blk)
      return [true, thread]
    when "report_on_exception", "abort_on_exception", "ignore_deadlock"
      return [true, @threads.ivars["@" + nm] == true]
    when "report_on_exception=", "abort_on_exception=", "ignore_deadlock="
      @threads.ivars["@" + nm.slice(0, nm.size - 1)] = rb_truthy?(args[0])
      return [true, args[0]]
    when "handle_interrupt" then return [true, handle_interrupt(args, blk)]
    when "pending_interrupt?" then return [true, pending_interrupt?(thread_task(), args)]
    when "current" then return [true, @current.thread]
    when "main" then return [true, @main.thread]
    when "each_caller_location"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0 || kw.size > 0
      @vm.raise_exc("LocalJumpError", "no block given") if blk == nil
      # Skip the native iterator frame and the Ruby call to it.
      frames = @vm.trace.read("caller_locations", [2], env)
      frames.each ->(loc) @vm.call_proc(blk, [loc])
      return [true, nil]
    when "pass" then return [true, pass()]
    when "stop" then return [true, pause(nil)]
    when "exit" then return [true, terminate(thread_task())]
    when "kill" then return [true, terminate(args[0].ivars["__task__"])]
    when "list"
      all = []
      @live.each ->(task) all.push(task.thread)
      return [true, all]
    else
      return [false, nil]

  # A joined task can be waiting on a third thread's lock, condition
  # variable or require. Any timer may make that dependency runnable.
  -> timer_pending?
    i = 0
    while i < @live.size
      return true if @live[i].active.wake_at != nil
      i += 1
    false

  -> join(task, args, value)
    @vm.raise_exc("ThreadError", "Target thread must not be current thread") if task == thread_task()
    @vm.raise_exc("ThreadError", "Target thread must not be main thread") if task == @main
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > (value ? 0 : 1)
    deadline = nil
    if args.size > 0 && args[0] != nil
      limit = args[0]
      if !limit.is_a?(Float) && !limit.is_a?(Integer) && !limit.is_a?(RbRational)
        if @vm.lookup_method_on(limit, "to_f") != nil && !limit.is_a?(RbString)
          limit = @vm.call_method(limit, "to_f", [], RB_EMPTY_KW, nil, @vm.top_env)
        @vm.raise_exc("TypeError", "no implicit conversion to float") if !limit.is_a?(Float)
      deadline = clock() + limit.to_f
    caller = @current
    caller.joining = true
    begin
      while !task.finished
        check_signal(true)
        return nil if deadline != nil && clock() >= deadline
        if !schedule()
          if deadline == nil && !timer_pending?() && @threads.ivars["@ignore_deadlock"] != true
            @vm.raise_exc("ThreadError", "No live threads left. Deadlock?")
          sleep(~0.001)
    ensure
      caller.joining = false
    raise task.failure if task.failure != nil
    value ? task.result : task.thread

  -> on_thread(obj, nm, args, kw, blk, env)
    task = obj.ivars["__task__"]
    return [false, nil] if task == nil
    case nm
    when "raise"
      return [true, nil] if task.finished
      exc = @vm.errors.prepare(args, kw, env, args.size == 0 ? nil : @vm.last_exc, false)
      task.interrupts.push(RbSignal.new(:raise, nil, 0, exc))
      check_signal() if task == thread_task()
      return [true, nil]
    when "pending_interrupt?" then return [true, pending_interrupt?(task, args)]
    when "initialize" then return [true, initialize_thread(obj, args, blk)]
    when "native_thread_id"
      return [true, nil] if task.finished || task != thread_task() || !@native
      id = rb_current_native_thread_id(0)
      return [true, id < 0 ? nil : id]
    when "group" then return [true, obj.ivars["__group__"]]
    when "inspect", "to_s"
      text = "#<" + obj.klass.name + ":0x" + (wvalue_bits(obj) & 0xffffffffffff).to_s(16)
      text += "@" + obj.ivars["__name__"].data if obj.ivars["__name__"] != nil
      if task.block != nil && task.block.site != nil
        node = task.block.site
        text += " " + node.filename.to_s + ":" + node.line.to_s
      return [true, RbString.new(text + " " + status(task) + ">", RB_ENC_BINARY)]
    when "backtrace", "backtrace_locations"
      return [true, nil] if task.finished
      active = task.active
      return [true, []] if !active.started
      frames = active == @current ? nil : active.context[8]
      return [true, @vm.trace.thread_frames(frames, nm, args, env)]
    when "join", "value" then return [true, join(task, args, nm == "value")]
    when "kill", "exit", "terminate" then return [true, terminate(task)]
    when "alive?" then return [true, !task.finished]
    when "stop?" then return [true, task.finished || task.active.waiting || task.active.joining]
    when "status"
      return [true, task.failure == nil ? false : nil] if task.finished
      return [true, RbString.new(status(task))]
    when "wakeup", "run"
      @vm.raise_exc("ThreadError", "killed thread") if task.finished
      task.active.wake_count += 1
      task.active.waiting = false
      switch_to(task.active) if nm == "run"
      return [true, obj]
    when "report_on_exception" then return [true, obj.ivars["__report__"]]
    when "report_on_exception="
      obj.ivars["__report__"] = rb_truthy?(args[0])
      return [true, args[0]]
    when "abort_on_exception" then return [true, obj.ivars["__abort__"] == true]
    when "abort_on_exception="
      obj.ivars["__abort__"] = rb_truthy?(args[0])
      return [true, args[0]]
    when "name" then return [true, obj.ivars["__name__"]]
    when "name="
      name = args[0] == nil ? nil : @vm.require_string(args[0], env)
      @vm.raise_exc("ArgumentError", "string contains null byte") if name != nil && name.data.include?(rb_byte_string(0))
      obj.ivars["__name__"] = name
      return [true, args[0]]
    when "priority" then return [true, obj.ivars["__priority__"]]
    when "priority="
      n = @vm.rb_to_int(args[0], env)
      obj.ivars["__priority__"] = n < -3 ? -3 : (n > 3 ? 3 : n)
      return [true, args[0]]
    when "fetch", "[]", "[]=", "key?", "keys", "thread_variables", "thread_variable?", "thread_variable_get", "thread_variable_set"
      vars = nm.starts_with?("thread_") ? obj.ivars["__vars__"] : task.active.locals
      if nm == "keys" || nm == "thread_variables"
        keys = []
        vars.keys.each ->(name) keys.push(RbSym.new(name))
        return [true, keys]
      if nm == "fetch"
        @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || args.size > 2
        @vm.builtin_warning("block supersedes default value argument", env) if blk != nil && args.size == 2
      k = local_key(args[0], env)
      if nm == "fetch" && vars[k] == nil
        return [true, @vm.call_proc(blk, [args[0]])] if blk != nil
        return [true, args[1]] if args.size == 2
        @vm.raise_exc("KeyError", "key not found: " + rb_inspect(args[0]))
      return [true, vars[k] != nil] if nm.ends_with?("?")
      if nm == "[]=" || nm == "thread_variable_set"
        @vm.raise_exc("FrozenError", "can't modify frozen thread locals") if obj.frozen
        if args[1] == nil && nm == "[]="
          vars.delete(k)
        else
          vars[k] = args[1]
      return [true, vars[k]]
    else
      return [false, nil]
