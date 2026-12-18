# Waiting always releases the guest VM. A wakeup makes a task eligible to
# run again, so consumers recheck the predicate after reacquiring control.
+ RbSync
  ro :queue, :bounded, :condition, :mutex

  -> new(@vm, @tasks, thread, @mutex)
    @queue = RbClass.new("Thread::Queue", @vm.c_object)
    @bounded = RbClass.new("Thread::SizedQueue", @queue)
    @condition = RbClass.new("Thread::ConditionVariable", @vm.c_object)
    closed = RbClass.new("ClosedQueueError", @vm.constants["StopIteration"])
    @vm.constants["ClosedQueueError"] = closed
    @vm.c_object.constants["ClosedQueueError"] = closed
    classes = {"Queue" => @queue, "SizedQueue" => @bounded, "ConditionVariable" => @condition, "Mutex" => @mutex}
    classes.each ->(name, klass)
      thread.constants[name] = klass
      @vm.c_object.constants[name] = klass
      @vm.constants[name] = klass

  -> capacity(value, env)
    n = @vm.rb_to_int(value, env)
    @vm.raise_exc("ArgumentError", "queue size must be positive") if n <= 0
    n

  -> construct(klass, args, env)
    obj = RbObject.new(klass)
    state = obj.ivars
    state["__readers__"] = []
    if klass == @mutex || klass == @condition
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 0
      return obj
    state["__writers__"] = []
    state["__queue__"] = []
    state["__closed__"] = false
    if klass == @bounded
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      state["__max__"] = capacity(args[0], env)
    elsif args.size > 0
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      source = args[0]
      if !source.is_a?(Array)
        if @vm.lookup_method_on(source, "to_a") == nil && !@vm.has_builtin_method?(source, "to_a")
          @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(source).name + " into Array")
        klass_name = @vm.class_of(source).name
        source = @vm.call_method(source, "to_a", [], RB_EMPTY_KW, nil, env)
        @vm.raise_exc("TypeError", "can't convert " + klass_name + " to Array (" + klass_name + "#to_a gives " + @vm.class_of(source).name + ")") if !source.is_a?(Array)
      state["__queue__"] = source.dup()
    obj

  -> wake(list, all = false)
    while list.size > 0
      task = list.shift()
      task.waiting = false
      break if !all

  -> wait_for(list, duration)
    task = @tasks.current
    list.push(task)
    begin
      elapsed = @tasks.pause(duration)
    ensure
      list.delete(task)
    elapsed

  -> unlock(obj)
    state = obj.ivars
    owner = state["__owner__"]
    @vm.raise_exc("ThreadError", "Attempt to unlock a mutex which is not locked") if owner == nil
    @vm.raise_exc("ThreadError", "Attempt to unlock a mutex which is locked by another thread") if owner != @tasks.current
    owner.locks.delete(obj)
    state["__owner__"] = nil
    wake(state["__readers__"])
    obj

  -> lock(obj)
    state = obj.ivars
    while state["__owner__"] != nil
      @vm.raise_exc("ThreadError", "deadlock; recursive locking") if state["__owner__"] == @tasks.current
      wait_for(state["__readers__"], nil)
    state["__owner__"] = @tasks.current
    @tasks.current.locks.push(obj)
    obj

  # A killed or interrupted waiter must own the lock in its ensure block.
  -> reacquire(mutex)
    task = @tasks.current
    task.defer_signal = true
    begin
      lock(mutex)
    ensure
      task.defer_signal = false
    @tasks.check_signal()

  -> on_mutex(obj, nm, args, blk)
    owner = obj.ivars["__owner__"]
    case nm
    when "owned?" then return [true, owner == @tasks.current]
    when "locked?" then return [true, owner != nil]
    when "unlock" then return [true, unlock(obj)]
    when "lock" then return [true, lock(obj)]
    when "try_lock"
      return [true, false] if owner != nil
      lock(obj)
      return [true, true]
    when "synchronize"
      @vm.raise_exc("ThreadError", "must be called with a block") if blk == nil
      lock(obj)
      begin
        result = @vm.call_proc(blk, [])
      ensure
        unlock(obj) if obj.ivars["__owner__"] == @tasks.current
      return [true, result]
    when "sleep"
      duration = args.size == 0 || args[0] == nil ? nil : interval(args[0])
      unlock(obj)
      begin
        elapsed = @tasks.pause(duration)
      ensure
        reacquire(obj)
      return [true, elapsed]
    else
      return [false, nil]

  -> interval(value)
    if !value.is_a?(Integer) && !value.is_a?(Float) && !value.is_a?(RbRational)
      type = value.is_a?(RbString) ? "string" : rb_to_s(value)
      @vm.raise_exc("TypeError", "no implicit conversion to float from " + type)
    seconds = value.to_f
    @vm.raise_exc("ArgumentError", "time interval must not be negative") if seconds < ~0.0
    seconds

  -> on_condition(obj, nm, args)
    @vm.raise_exc("TypeError", "can't dump " + obj.klass.name) if nm == "marshal_dump"
    readers = obj.ivars["__readers__"]
    if nm == "broadcast" || nm == "signal"
      wake(readers, nm == "broadcast")
      return [true, obj]
    if nm == "wait"
      mutex = args[0]
      duration = args.size < 2 || args[1] == nil ? nil : interval(args[1])
      if !mutex.is_a?(RbObject) || mutex.klass != @mutex
        @vm.call_method(mutex, "sleep", args.size > 1 ? [args[1]] : [], RB_EMPTY_KW, nil, @vm.top_env)
        return [true, obj]
      unlock(mutex)
      begin
        wait_for(readers, duration)
      ensure
        reacquire(mutex)
      return [true, obj]
    return [false, nil]

  -> on_queue(obj, nm, args, kw, env)
    state = obj.ivars
    items = state["__queue__"]
    readers = state["__readers__"]
    writers = state["__writers__"]
    case nm
    when "size", "length" then return [true, items.size]
    when "empty?" then return [true, items.size == 0]
    when "max" then return [true, state["__max__"]]
    when "max="
      state["__max__"] = capacity(args[0], env)
      wake(writers, true)
      return [true, args[0]]
    when "num_waiting" then return [true, readers.size + writers.size]
    when "freeze" then @vm.raise_exc("TypeError", "cannot freeze " + rb_to_s(obj))
    when "closed?" then return [true, state["__closed__"]]
    when "close", "clear"
      if nm == "close"
        state["__closed__"] = true
        wake(readers, true)
      else
        items.clear()
      wake(writers, true)
      return [true, obj]
    when "pop", "deq", "shift", "push", "enq", "<<"
      push = nm == "push" || nm == "enq" || nm == "<<"
      count = push ? 1 : 0
      limited = obj.klass == @bounded
      if args.size < count || args.size > count + (push && !limited ? 0 : 1)
        @vm.raise_exc("ArgumentError", "wrong number of arguments")
      nonblock = args.size > count && rb_truthy?(args[count])
      deadline = nil
      if kw["timeout"] != nil
        @vm.raise_exc("ArgumentError", "can't set a timeout if non_block is enabled") if nonblock
        deadline = clock() + interval(kw["timeout"])
      while true
        if push
          @vm.raise_exc("ClosedQueueError", "queue closed") if state["__closed__"]
          if !limited || items.size < state["__max__"]
            items.push(args[0])
            wake(readers)
            return [true, obj]
        else
          if items.size > 0
            value = items.shift()
            wake(writers)
            return [true, value]
          return [true, nil] if state["__closed__"] && !nonblock
        @vm.raise_exc("ThreadError", push ? "queue full" : "queue empty") if nonblock
        wait = deadline == nil ? nil : deadline - clock()
        return [true, nil] if wait != nil && wait <= ~0.0
        wait_for(push ? writers : readers, wait)
    else
      return [false, nil]
