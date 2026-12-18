# Kernel#warn formats its arguments and dispatches to Warning.warn. The
# latter writes exactly the supplied bytes, even when $VERBOSE is nil.
+ RbWarnings
  -> new(@vm, @mod, @trace, @files)
    kernel = @vm.c_kernel
    emit = ->(receiver, args, kw, block)
      kernel_warn(receiver, args, kw)
    method = RbMethod.new("warn", [[:splat, "messages"], [:kw_splat, "options"]], nil, nil, kernel, emit)
    @vm.singleton_class_of(kernel).methods["warn"] = method
    kernel.methods["warn"] = method.visible_as("private")
    writer = ->(receiver, args, kw, block)
      warning_warn(args, kw)
    @mod.methods["warn"] = RbMethod.new("warn", [[:req, "message"], [:kw_opt, "category"]], nil, nil, @mod, writer)
    @vm.singleton_class_of(@mod).includes.push(@mod)

  -> enabled?(category)
    return true if category == nil
    @vm.raise_exc("TypeError", "category must be a Symbol") if !category.is_a?(RbSym)
    key = category.name
    @vm.raise_exc("ArgumentError", "unknown category: " + key) if !@vm.warnings.has_key?(key)
    @vm.warnings[key]

  -> write(text)
    @vm.call_method(@vm.globals["$stderr"], "write", [text], RB_EMPTY_KW, nil, @vm.top_env)
    nil

  -> warning_warn(args, kw)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    text = args[0]
    @vm.raise_exc("TypeError", "expected String") if !text.is_a?(RbString)
    write(text) if enabled?(kw["category"])
    nil

  -> append(lines, item, active)
    if item.is_a?(Array)
      key = wvalue_bits(item) ## int
      if !active.has_key?(key)
        active[key] = true
        item.each ->(value) append(lines, value, active)
        active.delete(key)
        return nil
      item = RbString.new('[...]')
    text = @files.as_string(item, @vm.top_env).data
    lines.push(text)
    lines.push("\n") if !text.ends_with?("\n")

  -> dispatch(text, category = nil)
    # Older overrides of Warning.warn accept only one positional argument.
    method = @vm.lookup_method_on(@mod, "warn")
    keywords = method != nil && @vm.callable_arity(method.params, true) != 1
    options = keywords ? {"category" => category} : RB_EMPTY_KW
    @vm.call_method(@mod, "warn", [RbString.new(text)], options, nil, @vm.top_env)
    nil

  -> kernel_warn(receiver, args, kw)
    category = kw["category"]
    if category != nil && !category.is_a?(RbSym)
      if category.is_a?(RbString)
        category = RbSym.new(category.data)
      elsif @vm.lookup_method_on(category, "to_sym") != nil
        category = @vm.call_method(category, "to_sym", [], RB_EMPTY_KW, nil, @vm.top_env)
      else
        @vm.raise_exc("TypeError", "no implicit conversion into Symbol")
    return nil if !enabled?(category) || args.size == 0 || @vm.globals["$VERBOSE"] == nil
    lines = []
    if kw["uplevel"] != nil
      level = @vm.rb_to_int(kw["uplevel"], @vm.top_env)
      @vm.raise_exc("ArgumentError", "negative level") if level < 0
      site = @trace.site_at(level)
      if site != nil && site.filename != nil
        lines.push(site.filename + ":" + site.line.to_s + ": ")
      lines.push("warning: ")
    append(lines, args, {})
    out = StringBuffer()
    lines.each ->(line) out << line
    if receiver == @mod
      write(RbString.new(out.to_s))
    else
      dispatch(out.to_s, category)
