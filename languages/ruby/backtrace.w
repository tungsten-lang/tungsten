# Each active call has one slot. Reuse the slots at a given depth,
# releasing their references when the call returns or unwinds.
+ RbTraceFrame
  ro :site, :label
  rw :caller, :code, :builtin_owner, :metadata

  -> set(site, label, caller, code)
    @site = site
    @label = label
    @caller = caller
    @code = code
    @builtin_owner = nil

# Cache only immutable host values. Never retain the AST, receiver or
# environment in a captured frame. The two derived strings are private.
+ RbTraceMetadata
  ro :path, :lineno, :base_label, :absolute_path

  -> new(@path, @lineno, @base_label, @qualifier, @separator, @depth, @absolute_path, @label)
    @text = nil

  -> with_label(name)
    RbTraceMetadata.new(@path, @lineno, @base_label, nil, nil, 0, @absolute_path, name)

  -> matches?(file, line, base, owner, separator, depth, path)
    wvalue_bits(@path) == wvalue_bits(file) && wvalue_bits(@lineno) == wvalue_bits(line) &&
      wvalue_bits(@base_label) == wvalue_bits(base) && wvalue_bits(@qualifier) == wvalue_bits(owner) &&
      wvalue_bits(@separator) == wvalue_bits(separator) && wvalue_bits(@depth) == wvalue_bits(depth) &&
      wvalue_bits(@absolute_path) == wvalue_bits(path)

  -> label
    @label = rb_trace_label(@base_label, @qualifier, @separator, @depth) if @label == nil
    @label

  -> text
    @text = @path + ":" + @lineno.to_s + ":in '" + label() + "'" if @text == nil
    @text

# The vector is immutable after capture. A new raise can share it even
# if an earlier exception's strings or locations have been edited.
+ RbTraceSnapshot
  ro :frames, :interrupted

  -> new(@location, @frames, @interrupted)
    nil

  -> materialize(strings)
    frames = @frames ## array
    result = Array.new(frames.size, nil)
    i = 0 ## i64
    while i < frames.size
      info = frames[i] ## RbTraceMetadata
      if i == 0 && @interrupted != nil
        if strings
          result[i] = rb_trace_line(info.path, info.lineno, @interrupted)
        else
          result[i] = RbTraceLocation.new(@location, info.with_label(@interrupted))
      elsif strings
        result[i] = RbString.new(info.text())
      else
        result[i] = RbTraceLocation.new(@location, info)
      i += 1
    result

# A retained exception needs just one pointer to a snapshot. Allocate
# this mutable state on first observation or copy. Copies share it until
# set_backtrace replaces a view on one exception.
+ RbTraceViews
  ro :lines, :locations

  -> new(@lines, @locations)
    nil

  -> strings
    @lines = @lines.materialize(true) if @lines.is_a?(RbTraceSnapshot)
    @lines

  -> objects
    if @locations.is_a?(RbTraceSnapshot)
      @locations = @locations.materialize(false)
    elsif @locations.is_a?(RbSharedLocations)
      @locations = @locations.objects()
    @locations

  # A replacement string array leaves the existing locations shared,
  # including when neither copy has asked for locations yet.
  -> with_lines(lines)
    @locations = RbSharedLocations.new(@locations) if @locations.is_a?(RbTraceSnapshot)
    RbTraceViews.new(lines, @locations)

+ RbSharedLocations
  ro :result

  -> new(@snapshot)
    @result = nil

  -> objects
    if @result == nil
      @result = @snapshot.materialize(false)
      @snapshot = nil
    @result

-> rb_trace_label(base_name, owner, separator, depth)
  owner = nil if separator == "#" && owner.starts_with?("#<")
  label = owner == nil ? base_name : owner + separator + base_name
  depth == 0 ? label : (depth == 1 ? "block in " : "block ([depth] levels) in ") + label

-> rb_trace_line(file, line, label)
  RbString.new(file + ":" + line.to_s + ":in '" + label + "'")

+ RbBacktrace
  ro :location, :backtrace, :depth
  rw :root_label

  -> new(@vm, thread)
    @root_label = "<main>"
    @frames = []
    @depth = 0
    @recent = nil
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

  -> enter(site, label, env = nil, owner = nil)
    enter_frame(site, label, env, nil)
    @frames[@depth - 1].builtin_owner = owner if owner != nil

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

  # Keep only the latest immutable vector. Repeated raises need no
  # allocation for frame storage. Slots also reuse unchanged metadata
  # when just part of the stack changes.
  -> snapshot(interrupted)
    label = interrupted ? leaf() : nil
    prior = @recent ## RbTraceSnapshot
    n = @depth ## i64
    same = prior != nil && prior.frames.size == n && prior.interrupted == label
    data = (same ? prior.frames : Array.new(n, nil)) ## array
    i = 0 ## i64
    while i < n
      info = metadata(n - 1 - i, false)
      if same && wvalue_bits(info) != wvalue_bits(data[i])
        data = data.dup()
        same = false
      data[i] = info if !same
      i += 1
    return prior if same
    @recent = RbTraceSnapshot.new(@location, data, label)
    @recent

  -> metadata(index, as_string)
    frames = @frames ## array
    entry = frames[index] ## RbTraceFrame
    site = entry.site ## RbNode
    file = site.filename == nil ? @vm.file_stack[@vm.file_stack.size - 1] : site.filename
    owner = nil
    depth = 0
    if entry.builtin_owner != nil
      owner = entry.builtin_owner
      base_name = entry.label
      eval_source = false
      canonical = nil
    elsif entry.code != nil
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
        depth += 1 if caller.trace_label != :eval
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
    qualifier = nil
    separator = nil
    if owner != nil && owner.attached == nil
      qualifier = owner.name
      separator = "#"
    elsif owner != nil && owner.attached.is_a?(RbModule)
      qualifier = owner.attached.name
      separator = "."
    # Resolve relative names while the raising frame's cwd still applies.
    # caller only needs the display path.
    info = entry.metadata ## RbTraceMetadata
    # An existing absolute path proves this filename is a real source.
    # Resolve it again if the current frame has no lexical real path.
    known_file = info != nil && info.absolute_path != nil && wvalue_bits(info.path) == wvalue_bits(file)
    if eval_source || (!known_file && (file.starts_with?("(") || file.starts_with?("<") || file == "-e"))
      canonical = nil
    elsif canonical == nil && !as_string
      canonical = @vm.trace_path(file)
    if info != nil && info.matches?(file, site.line, base_name, qualifier, separator, depth, canonical)
      return info
    info = RbTraceMetadata.new(file, site.line, base_name, qualifier, separator, depth, canonical, nil)
    entry.metadata = info
    info

  -> frame(index)
    RbTraceLocation.new(@location, metadata(index, false))

  -> render(loc)
    RbString.new(loc.metadata.text())

  -> dispatch(loc, name)
    info = loc.metadata ## RbTraceMetadata
    case name
    when "lineno" then return [true, info.lineno]
    when "path" then return [true, RbString.new(info.path)]
    when "absolute_path"
      path = info.absolute_path
      return [true, path == nil ? nil : RbString.new(path)]
    when "label" then return [true, RbString.new(info.label)]
    when "base_label" then return [true, RbString.new(info.base_label)]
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
    stop = total if stop > total
    return [] if start >= stop
    result = Array.new(stop - start, nil)
    as_string = name == "caller"
    previous = nil
    info = nil
    i = 0 ## i64
    while start < stop
      index = total - start - 1
      entry = @frames[index] ## RbTraceFrame
      # Recursion through the same call site has the same source data.
      if previous == nil || entry.code == nil || wvalue_bits(previous.code) != wvalue_bits(entry.code) ||
         wvalue_bits(previous.site) != wvalue_bits(entry.site)
        info = metadata(index, as_string)
      result[i] = as_string ? RbString.new(info.text()) : RbTraceLocation.new(@location, info)
      previous = entry
      start += 1
      i += 1
    result
