# Each active call has one slot. Reuse the slots at a given depth,
# releasing their references when the call returns or unwinds.
+ RbTraceFrame
  ro :site, :label
  rw :caller, :code

  -> set(site, label, caller, code)
    @site = site
    @label = label
    @caller = caller
    @code = code

+ RbBacktrace
  ro :location, :backtrace, :depth
  rw :root_label

  -> new(@vm, thread)
    @root_label = "<main>"
    @frames = []
    @depth = 0
    bt = RbClass.new("Thread::Backtrace", @vm.c_object)
    @location = RbClass.new("Thread::Backtrace::Location", @vm.c_object)
    @backtrace = bt
    thread.constants["Backtrace"] = bt
    bt.constants["Location"] = @location

  -> swap(context)
    old = [@frames, @depth, @root_label]
    @frames = context == nil ? [] : context[0]
    @depth = context == nil ? 0 : context[1]
    @root_label = context == nil ? "block in <main>" : context[2]
    old

  # ObjectSpace visits only live callers, including those of suspended tasks.
  -> callers(context = nil)
    frames = context == nil ? @frames : context[0]
    count = context == nil ? @depth : context[1]
    roots = []
    i = 0
    while i < count
      roots.push(frames[i].caller)
      i += 1
    roots

  -> enter(site, label, env = nil)
    enter_frame(site, label, env, nil)

  -> enter_frame(site, label, caller, code)
    frames = @frames ## array
    index = @depth ## i64
    frames.push(RbTraceFrame.new()) if index == frames.size
    entry = frames[index] ## RbTraceFrame
    entry.set(site, label, caller, code)
    @depth = index + 1

  # Only the debugger needs an actual environment for a deferred caller.
  -> caller_at(index)
    entry = @frames[index]
    if entry.code != nil
      entry.caller = @vm.bytecode_scope(entry.code, entry.caller)
      entry.code = nil
    entry.caller

  -> site_at(level)
    level < @depth ? @frames[@depth - 1 - level].site : nil

  -> leaf
    @depth == 0 ? nil : @frames[@depth - 1].label

  -> leave
    frames = @frames ## array
    index = (@depth ## i64) - 1
    entry = frames[index] ## RbTraceFrame
    entry.set(nil, nil, nil, nil)
    @depth = index

  -> unwind_to(depth)
    while @depth > depth
      leave()

  -> frame(index, as_string = false)
    frames = @frames ## array
    entry = frames[index] ## RbTraceFrame
    site = entry.site ## RbNode
    file = site.filename == nil ? @vm.file_stack[@vm.file_stack.size - 1] : site.filename
    owner = nil
    depth = 0
    if entry.code != nil
      # A compiled method already knows its definition and lexical owner.
      # Reading a backtrace need not allocate a binding for every caller.
      bc = entry.code ## RbBytecode
      base_name = bc.name
      owner = bc.owner
      eval_source = false
      definition = bc.def_env ## RbEnv
      canonical = definition == nil ? nil : definition.real_path
    else
      caller = entry.caller
      eval_source = caller != nil && caller.eval_source
      canonical = caller == nil ? nil : caller.real_path
      while caller != nil && caller.parent != nil && !caller.vars.has_key?("__super_name__")
        depth += 1
        caller = caller.parent
      if caller != nil && caller.vars.has_key?("__super_name__")
        base_name = caller.vars["__super_name__"]
        owner = caller.vars["__super_owner__"]
      elsif caller != nil && caller.trace_label != nil
        base_name = caller.trace_label
      elsif depth > 0
        base_name = "<main>"
      else
        base_name = index > 0 ? frames[index - 1].label : @root_label
    label = base_name
    if owner != nil && owner.attached == nil && !owner.name.starts_with?("#<")
      label = owner.name + "#" + base_name
    elsif owner != nil && owner.attached.is_a?(RbModule)
      label = owner.attached.name + "." + base_name
    if depth > 0
      label = (depth == 1 ? "block in " : "block ([depth] levels) in ") + label
    return render_line(file, site.line, label) if as_string
    loc = RbObject.new(@location)
    fields = loc.ivars ## hash
    fields["base_label"] = base_name
    fields["path"] = file
    if !eval_source && !file.starts_with?("(") && !file.starts_with?("<") && file != "-e"
      if canonical == nil
        path = @vm.source_path(file)
        canonical = File.realpath(path)
        canonical = File.expand_path(path) if canonical == nil
      fields["absolute_path"] = canonical
    fields["lineno"] = site.line
    fields["label"] = label
    loc

  -> render_line(file, line, label)
    RbString.new(file + ":" + line.to_s + ":in '" + label + "'")

  -> render(loc)
    fields = loc.ivars ## hash
    render_line(fields["path"], fields["lineno"], fields["label"])

  -> dispatch(loc, name)
    fields = loc.ivars
    case name
    when "lineno" then return [true, fields["lineno"]]
    when "path" then return [true, RbString.new(fields["path"])]
    when "absolute_path"
      path = fields["absolute_path"]
      return [true, path == nil ? nil : RbString.new(path)]
    when "label", "base_label" then return [true, RbString.new(fields[name])]
    when "to_s" then return [true, render(loc)]
    when "inspect" then return [true, RbString.new(render(loc).inspect())]
    else
      return [false, nil]

  -> thread_frames(frames, nm, args, env)
    current = swap(frames) if frames != nil
    # The native method itself is also on a Thread backtrace.
    extra = @depth > 0
    enter(site_at(0), leaf()) if extra
    begin
      locations = read(nm == "backtrace" ? "caller" : "caller_locations", args.size == 0 ? [0] : args, env)
    ensure
      leave() if extra
      swap(current) if frames != nil
    locations

  -> read(name, args, env)
    total = @depth
    start = 1
    stop = total
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
    if args.size == 1 && args[0].is_a?(RbRange)
      r = args[0]
      start = r.lo == nil ? 0 : @vm.rb_to_int(r.lo, env)
      start += total if start < 0
      return nil if start < 0
      if r.hi != nil
        stop = @vm.rb_to_int(r.hi, env)
        stop += total if stop < 0
        stop += 1 if !r.excl
    elsif args.size > 0
      start = @vm.rb_to_int(args[0], env)
      @vm.raise_exc("ArgumentError", "negative level") if start < 0
      if args.size == 2 && args[1] != nil
        count = @vm.rb_to_int(args[1], env)
        @vm.raise_exc("ArgumentError", "negative size") if count < 0
        stop = start + count
    return nil if start > total
    result = []
    as_string = name == "caller"
    while start < total && start < stop
      result.push(frame(total - start - 1, as_string))
      start += 1
    result
