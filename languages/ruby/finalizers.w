# Run remaining Ruby finalizers after at_exit, including any registered by
# a finalizer itself. The host collector does not call into the Ruby VM.
+ RbFinalizers
  ro :pending

  -> new(@vm)
    @pending = {}

  -> update(name, args, block, env)
    remove = name == "undefine_finalizer"
    if args.size < 1 || args.size > (remove ? 1 : 2)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    obj = args[0]
    if obj == nil || obj == true || obj == false || obj.is_a?(RbSym) || obj.is_a?(Integer) || obj.is_a?(Float)
      @vm.raise_exc("ArgumentError", "cannot define finalizer for " + @vm.class_of(obj).name)
    @vm.check_ivar_write(obj)
    id = wvalue_bits(obj) ## int
    if remove
      @pending.delete(id)
      return obj
    fn = args.size > 1 ? args[1] : block
    if !fn.is_a?(RbProc) && !@vm.has_builtin_method?(fn, "call") && @vm.lookup_method_on(fn, "call") == nil
      @vm.raise_exc("ArgumentError", "wrong type argument " + @vm.class_of(fn).name + " (should be callable)")
    receiver = fn.is_a?(RbProc) ? fn.self_obj : nil
    receiver = fn.ivars["__receiver__"] if fn.is_a?(RbObject) && fn.klass == @vm.c_method
    if wvalue_bits(receiver) == wvalue_bits(obj)
      @vm.builtin_warning("finalizer references object to be finalized", env)
    @pending[id] = [] if !@pending.has_key?(id)
    callbacks = @pending[id]
    i = 0
    while i < callbacks.size
      existing = callbacks[i]
      return [0, existing] if rb_value_equal?(existing, fn, false, nil, @vm)
      i += 1
    callbacks.push(fn)
    [0, fn]

  -> copy(source, target)
    entries = @pending[wvalue_bits(source) ## int]
    if entries != nil && wvalue_bits(source) != wvalue_bits(target)
      @pending[wvalue_bits(target) ## int] = entries.dup()

  -> drain
    while @pending.size > 0
      ids = @pending.keys
      ids.each ->(id)
        callbacks = @pending.delete(id)
        if callbacks != nil
          callbacks.each ->(handler)
            begin
              @vm.call_method(handler, "call", [id], RB_EMPTY_KW, nil, @vm.top_env)
            rescue e
              @vm.builtin_warning("Exception in finalizer: " + e.to_s, @vm.top_env)
