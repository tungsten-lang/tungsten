# Guest reachability is distinct from Tungsten reachability. In particular,
# a weak table's backing hash owns host references, but its weak edges must
# never make a guest object live. Keep the worklist iterative for cycles and
# very long lists. Only visit active registers, not reusable stack capacity.
-> rb_immediate?(obj)
  obj == nil || obj == true || obj == false || obj.is_a?(RbSym) || obj.is_a?(Integer) || obj.is_a?(Float)

+ RbReachability
  ro :seen, :objects, :tables

  -> new(@vm, env)
    @seen = {}
    @objects = []
    @tables = []
    @todo = []
    add(env)
    add(@vm.top_env)
    add(@vm.last_exc)
    add(@vm.main_obj)
    add(@vm.loader.extensions.objects) if @vm.loader != nil
    add(@vm.globals)
    add(@vm.constants)
    items(@vm.at_exit_blocks)
    add(@vm.finalizers.pending)
    items(@vm.trace.callers())
    items(@vm.tasks.live)
    add(@vm.tasks.current)
    registers(@vm.reg_stack, @vm.stack_top)
    while @todo.size > 0
      visit(@todo.pop())

  # Arrays used as host worklists must not be yielded as Ruby arrays.
  -> items(values)
    return nil if values == nil
    values.each ->(item) add(item)

  -> registers(stack, limit)
    i = 0
    while i < limit
      add(stack[i])
      i += 1

  -> add(obj)
    return nil if rb_immediate?(obj) || obj.is_a?(String) || obj.is_a?(Symbol)
    id = wvalue_bits(obj) ## int
    return nil if @seen.has_key?(id)
    @seen[id] = obj
    @todo.push(obj)

  -> visit(obj)
    if obj.is_a?(Hash)
      obj.each ->(k, val) add(val)
      return nil
    if obj.is_a?(RbEnv)
      add(obj.self_obj)
      add(obj.parent)
      add(obj.block)
      items(obj.cref)
      add(obj.def_target)
      add(obj.vars)
      add(obj.match_cell[0])
      return nil
    if obj.is_a?(RbMethod)
      add(obj.owner)
      add(obj.def_env) if obj.is_closure
      return nil
    if obj.is_a?(RbTask)
      add(obj.thread)
      add(obj.fiber)
      items(obj.args)
      add(obj.block)
      add(obj.locals)
      add(obj.storage)
      add(obj.result)
      add(obj.active)
      if obj.context != nil
        registers(obj.context[0], obj.context[1])
        add(obj.context[3])
        items(@vm.trace.callers(obj.context[8]))
      return nil
    if obj.is_a?(RbWeakTable)
      @tables.push(obj)
      # WeakKeyMap holds values strongly, including paths back to its keys.
      if !obj.weak_values
        obj.store.entries.each ->(pair) add(pair[1])
      return nil
    if obj.is_a?(RbClass)
      add(obj.superclass)
    if obj.is_a?(RbModule)
      add(obj.attached)
      add(obj.singleton_cls)
      add(obj.methods)
      add(obj.constants)
      add(obj.cvars)
      items(obj.includes)
      items(obj.prepends)
    elsif obj.is_a?(RbObject)
      add(obj.klass)
      add(obj.singleton_cls)
      if obj.members != nil
        obj.members.entries.each ->(pair) add(pair[0])
      if obj.is_a?(RbException)
        add(obj.cause)
        # A collection must not force lazy exception backtraces.
        views = obj.trace_data
        if views.is_a?(RbTraceViews)
          lines = views.lines
          locations = views.locations
          locations = locations.result if locations.is_a?(RbSharedLocations)
          add(lines) if lines.is_a?(Array)
          add(locations) if locations.is_a?(Array)
      if obj.inline_keys != nil
        # Both slots contain ordinary Ruby values, including any arrays.
        add(obj.first_value)
        add(obj.second_value)
        @objects.push(obj)
        return nil
    elsif obj.is_a?(RbProc)
      add(obj.self_obj)
      add(obj.env)
      add(obj.bound_method)
    elsif obj.is_a?(RbBinding)
      add(obj.env)
    elsif obj.is_a?(Array)
      obj.each ->(item) add(item)
    elsif obj.is_a?(RbHash)
      add(obj.default_val)
      add(obj.default_proc)
      obj.entries.each ->(pair)
        add(pair[0])
        add(pair[1])
    elsif obj.is_a?(RbEnumerator)
      add(obj.recv_obj)
      add(obj.items)
      add(obj.gen_proc)
      items(obj.enum_args)
      add(obj.lazy_fn)
    elsif obj.is_a?(RbRange)
      add(obj.lo)
      add(obj.hi)
    elsif obj.is_a?(RbMatchData)
      add(obj.regexp)
    elsif !obj.is_a?(RbString) && !obj.is_a?(RbRegexp) && !obj.is_a?(RbRational) && !obj.is_a?(RbComplex) && !obj.is_a?(RbEncoding)
      return nil
    @vm.ivars_for(obj).each ->(name, value)
      if name.starts_with?("__") && !name.starts_with?("__field__") && value.is_a?(Array)
        items(value)
      else
        add(value)
    @objects.push(obj)

RB_WEAK_KEYS = '[] []= key? delete getkey clear inspect'.split(" ")
RB_WEAK_PAIRS = '[] []= key? member? include? delete inspect keys values length size each each_pair each_key each_value'.split(" ")

+ RbWeakTable
  ro :store, :weak_values

  -> new(@vm, @weak_values)
    @store = RbHash.new(@vm)
    @store.compare_by_identity() if @weak_values

  -> sweep(seen)
    @store.retain_live(seen, @weak_values)

  -> pointer(obj)
    return rb_inspect(obj) if rb_immediate?(obj)
    "#<" + @vm.class_of(obj).name + ":0x" + (wvalue_bits(obj) & 0xffffffffffff).to_s(16) + ">"

  -> describe(recv)
    label = pointer(recv)
    label = label.slice(0, label.size - 1)
    if !@weak_values
      label += " size=" + @store.size.to_s
    elsif @store.size > 0
      parts = []
      @store.entries.each ->(pair) parts.push(pointer(pair[0]) + " => " + pointer(pair[1]))
      label += ": " + parts.join(", ")
    RbString.new(label + ">")

  -> dispatch(recv, name, args, block, env)
    count = 0
    case name
    when '[]=' then count = 2
    when '[]', "key?", "member?", "include?", "getkey", "delete" then count = 1
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != count
    key = args[0] if count > 0
    if count > 0 && !@weak_values
      if rb_immediate?(key)
        @vm.raise_exc("ArgumentError", "WeakKeyMap keys must be garbage collectable") if name == '[]='
    case name
    when '[]=' then return @store.set(key, args[1], false)
    when '[]' then return @store.get(key)
    when "key?", "member?", "include?" then return @store.has_key?(key)
    when "getkey"
      index = @store.find_idx(key)
      return index < 0 ? nil : @store.entries[index][0]
    when "delete"
      index = @store.find_idx(key)
      return @store.delete_idx(index) if index >= 0
      return block == nil ? nil : @vm.call_proc(block, [key])
    when "clear"
      @store.clear()
      return recv
    when "inspect" then return describe(recv)
    when "keys" then return @store.keys()
    when "values" then return @store.values()
    when "length", "size" then return @store.size
    pairs = @store.entries.dup()
    i = 0
    while i < pairs.size
      @vm.raise_exc("LocalJumpError", "no block given") if block == nil
      pair = pairs[i]
      values = name == "each_key" ? [pair[0]] : (name == "each_value" ? [pair[1]] : pair.dup())
      @vm.call_proc(block, values)
      i += 1
    recv

RB_SPACE_METHODS = "memsize_of reachable_objects_from trace_object_allocations trace_object_allocations_start trace_object_allocations_stop trace_object_allocations_clear allocation_sourcefile allocation_sourceline allocation_generation allocation_class_path allocation_method_id".split(" ")
RB_GC_METHODS = "start garbage_collect enable disable auto_compact auto_compact= stress stress= stat latest_gc_info count total_time measure_total_time measure_total_time=".split(" ")
RB_GC_PROFILER_METHODS = "clear result report enable disable enabled? total_time".split(" ")

# Per-VM guest allocation accounting. Retain no extra host roots just
# for statistics. Weak tables and tracing records keep their own entries
# until the guest sweep. Guest GC settings never change the host collector.
+ RbObjectSpace
  ro :profiler, :weak_map, :weak_key_map, :tracing
  rw :extended

  -> new(@vm, gc, space)
    @profiler = RbModule.new("GC::Profiler")
    gc.constants["Profiler"] = @profiler
    @weak_map = RbClass.new("ObjectSpace::WeakMap", @vm.c_object)
    @weak_map.includes.push(@vm.c_enumerable)
    @weak_key_map = RbClass.new("ObjectSpace::WeakKeyMap", @vm.c_object)
    space.constants["WeakMap"] = @weak_map
    space.constants["WeakKeyMap"] = @weak_key_map
    @disabled = false
    @stress = false
    @measuring = true
    @compact = false
    @profiling = false
    @extended = false
    @tracing = false
    @trace_depth = 0
    @locations = {}
    @total = 0
    @profile = ~0.0
    @events = []
    @count = 0
    @external = 0
    @last_full = false
    @major = 0
    @allocated = 0
    @freed = 0
    @available = 0
    @epoch = 1
    @live_count = 0
    @threshold = 16384
    @collecting = false

  # A scalar-replaced object is dead by the next construction. Keep
  # logical allocation counts, but don't put dead objects in the heap.
  -> can_elide?
    !@disabled && !@profiling && !@tracing && !rb_truthy?(@stress)

  -> elided(count)
    @allocated += count
    @freed += count

  -> track(obj, env)
    if !@disabled && !@collecting && (rb_truthy?(@stress) || (@live_count >= @threshold && @live_count == @available))
      collect(env, true, false)
    record(obj, env.call_site, env) if @tracing && env != nil
    value = obj ## RbObject
    value.heap_epoch = @epoch
    @live_count += 1
    @available = @live_count if @live_count > @available
    @allocated += 1
    obj

  -> collect(env, full, compact)
    return nil if @collecting
    @vm.wire.clear_copy_storage() if @vm.wire != nil
    @collecting = true
    begin
      start = clock()
      graph = RbReachability.new(@vm, env)
      graph.tables.each ->(table) table.sweep(graph.seen)
      if @locations.size > 0
        @locations.keys.each ->(id) @locations.delete(id) if !graph.seen.has_key?(id)
      # Only tracked objects in the current generation count. The
      # guest graph already visited each survivor once. Advance its
      # stamp instead of retaining and probing a list of dead objects.
      objects = graph.objects ## array
      epoch = @epoch
      fresh = epoch + 1
      kept = 0 ## i64
      i = 0 ## i64
      while i < objects.size
        obj = objects[i]
        if obj.is_a?(RbObject) && obj.heap_epoch == epoch
          obj.heap_epoch = fresh
          kept += 1
        i += 1
      @epoch = fresh
      @freed += @live_count - kept
      @live_count = kept
      @available = kept if compact || (@compact && full)
      @threshold = kept * 2 + 16384
      @count += 1
      @last_full = full
      @major += 1 if full
      duration = clock() - start
      @total += (duration * 1000000000).to_i if @measuring
      if @profiling
        @profile += duration
        @events.push(@count.to_s + " " + duration.to_s + " " + @live_count.to_s)
    ensure
      @collecting = false
    nil

  -> record(obj, site, env = nil)
    return obj if !@tracing || site == nil || rb_immediate?(obj)
    id = wvalue_bits(obj) ## int
    return obj if @locations.has_key?(id)
    file = site.filename == nil ? @vm.file_stack.last : site.filename
    method = env == nil ? nil : env.trace_body
    owner = nil
    name = nil
    if method.is_a?(RbMethod)
      owner = RbString.new(method.owner.name, RB_ENC_UTF8, true)
      name = RbSym.new(method.name)
    @locations[id] = [obj, RbString.new(file, RB_ENC_UTF8, true), site.line, @count, owner, name]
    obj

  -> trace_change(delta)
    @trace_depth += delta
    @trace_depth = 0 if @trace_depth < 0
    @tracing = @trace_depth > 0
    nil

  # The size of the guest payload in machine words, excluding the host's
  # allocator overhead and other objects reached through references.
  -> memsize(obj)
    return 0 if rb_immediate?(obj)
    size = 16 + @vm.ivars_for(obj).size * 16
    size += @vm.loader.extensions.memsize(obj) if obj.is_a?(RbObject)
    size += obj.data.size if obj.is_a?(RbString)
    size += obj.size * 8 if obj.is_a?(Array)
    size += obj.size * 24 if obj.is_a?(RbHash)
    if obj.is_a?(RbModule)
      size += (obj.methods.size + obj.constants.size + obj.cvars.size) * 16
    size

  -> direct(obj)
    return nil if rb_immediate?(obj)
    values = [@vm.class_of(obj)]
    if obj.is_a?(Array)
      values += obj
    elsif obj.is_a?(RbHash)
      values += obj.keys() + obj.values() + [obj.default_val, obj.default_proc]
    elsif obj.is_a?(RbRange)
      values += [obj.lo, obj.hi]
    elsif obj.is_a?(RbModule)
      values += obj.constants.values + obj.cvars.values + obj.includes + obj.prepends
      values.push(obj.superclass) if obj.is_a?(RbClass)
    elsif obj.is_a?(RbObject) && obj.members != nil
      values += obj.members.keys()
    @vm.ivars_for(obj).each ->(name, value)
      values.push(value) if !name.starts_with?("__") || name == "__queue__" || name.starts_with?("__field__")
    result = []
    seen = {}
    values.each ->(value)
      id = wvalue_bits(value) ## int
      if !rb_immediate?(value) && !seen.has_key?(id)
        seen[id] = true
        result.push(value)
    result

  -> extension(name, args, block)
    if name.starts_with?("trace_object_allocations")
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
      case name
      when "trace_object_allocations_start" then return trace_change(1)
      when "trace_object_allocations_stop" then return trace_change(-1)
      when "trace_object_allocations_clear"
        @locations = {}
        return nil
      @vm.raise_exc("LocalJumpError", "no block given") if block == nil
      trace_change(1)
      begin
        return @vm.call_proc(block, [])
      ensure
        trace_change(-1)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    obj = args[0]
    return memsize(obj) if name == "memsize_of"
    return direct(obj) if name == "reachable_objects_from"
    info = @locations[wvalue_bits(obj) ## int]
    return nil if info == nil
    case name
    when "allocation_sourcefile" then return info[1]
    when "allocation_sourceline" then return info[2]
    when "allocation_generation" then return info[3]
    when "allocation_class_path" then return info[4]
    when "allocation_method_id" then return info[5]

  -> adjust_memory(bytes)
    @external += bytes
    @external = 0 if @external < 0

  -> latest_gc_info(key)
    values = {"state" => RbSym.new(@collecting ? "marking" : "none"), "major_by" => @last_full ? RbSym.new("force") : nil, "immediate_sweep" => true, "have_finalizer" => @vm.finalizers.pending.size > 0}
    report_values(values, key)

  -> stat(key)
    values = {"malloc_increase_bytes" => @external, "count" => @count, "major_gc_count" => @major, "minor_gc_count" => @count - @major, "total_allocated_objects" => @allocated, "total_freed_objects" => @freed, "heap_free_slots" => @available - @live_count, "heap_available_slots" => @available, "heap_live_slots" => @live_count, "time" => @total / 1000000}
    report_values(values, key)

  -> report_values(values, key)
    if key.is_a?(RbSym)
      @vm.raise_exc("ArgumentError", "unknown key: " + key.name) if !values.has_key?(key.name)
      return values[key.name]
    @vm.raise_exc("TypeError", "non-hash or symbol given") if key != nil && !key.is_a?(RbHash)
    out = key == nil ? RbHash.new(@vm) : key
    @vm.check_ivar_write(out)
    values.each ->(name, value) out.set(RbSym.new(name), value)
    out

  -> gc(name, args, kw, env)
    setter = name.ends_with?("=")
    if args.size > (setter || name == "stat" || name == "latest_gc_info" ? 1 : 0) || (setter && args.size != 1)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    case name
    when "start", "garbage_collect"
      return collect(env, !kw.has_key?("full_mark") || rb_truthy?(kw["full_mark"]), false)
    when "disable", "enable"
      old = @disabled
      @disabled = name == "disable"
      return old
    when "latest_gc_info" then return latest_gc_info(args.size > 0 ? args[0] : nil)
    when "stat" then return stat(args.size > 0 ? args[0] : nil)
    when "count" then return @count
    when "total_time" then return @total
    when "auto_compact" then return @compact
    when "auto_compact=" then @compact = rb_truthy?(args[0])
    when "measure_total_time" then return @measuring
    when "measure_total_time=" then @measuring = rb_truthy?(args[0])
    when "stress" then return @stress
    when "stress=" then @stress = args[0]
    args[0]

  -> profile(name, args, env)
    case name
    when "clear"
      @events = []
      @profile = ~0.0
    when "enable", "disable" then @profiling = name == "enable"
    when "enabled?" then return @profiling
    when "total_time" then return @profile
    when "result", "report"
      report = RbString.new(@events.size == 0 ? "" : "GC seconds live_objects\n" + @events.join("\n") + "\n")
      return report if name == "result"
      stream = args.size > 0 ? args[0] : @vm.globals["$stdout"]
      @vm.call_method(stream, "write", [report], RB_EMPTY_KW, nil, env)
    nil

  -> each_object(recv, args, block, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    return RbEnumerator.new(nil, recv, "each_object", args) if block == nil
    filter = args.size == 0 ? nil : args[0]
    if args.size > 0 && !filter.is_a?(RbModule)
      @vm.raise_exc("TypeError", "class or module required")
    graph = RbReachability.new(@vm, env)
    count = 0
    i = 0
    while i < graph.objects.size
      obj = graph.objects[i]
      i += 1
      next if obj.is_a?(RbClass) && obj.attached.is_a?(RbClass) && obj.attached.attached != nil
      if filter == nil || @vm.kind_of_module?(obj, filter)
        @vm.call_proc(block, [obj])
        count += 1
    count

  -> id_to_ref(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    @vm.builtin_warning("ObjectSpace._id2ref is deprecated", env)
    id = @vm.rb_to_int(args[0], env)
    return nil if wvalue_bits(nil) == id
    return false if wvalue_bits(false) == id
    return true if wvalue_bits(true) == id
    graph = RbReachability.new(@vm, env)
    i = 0
    while i < graph.objects.size
      value = graph.objects[i]
      return value if wvalue_bits(value) == id
      i += 1
    @vm.raise_exc("RangeError", id.to_s + " is not id value")

  -> weak(recv, name, args, block, env)
    weak_values = recv.klass == @weak_map
    methods = weak_values ? RB_WEAK_PAIRS : RB_WEAK_KEYS
    return [false, nil] if !methods.include?(name)
    table = recv.ivars["__weak_table__"]
    if table == nil
      table = RbWeakTable.new(@vm, weak_values)
      recv.ivars["__weak_table__"] = table
    [true, table.dispatch(recv, name, args, block, env)]
