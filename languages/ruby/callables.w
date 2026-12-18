# Proc and Method composition/currying. Keep the block separate from
# positional arguments so the first callable receives it unchanged.
+ RbCallableAdapter
  -> new(@vm, @first, @second, @bound, @arity, @env)

  -> invoke(args, kw, blk)
    if @second != nil
      result = @vm.call_method(@first, "call", args, kw, blk, @env)
      return @vm.call_method(@second, "call", [result], RB_EMPTY_KW, nil, @env)
    all = @bound + args
    if all.size + (kw.size > 0 ? 1 : 0) >= @arity
      return @vm.call_proc(@first, all, kw, blk)
    make(@vm.with_keyword_hash(all, kw))

  -> make(bound = nil)
    strict = !@first.is_a?(RbProc) || @first.is_lambda
    proc = RbProc.new([[:splat, nil]], nil, @env, @env.self_obj, strict)
    proc.adapter = bound == nil ? self : RbCallableAdapter.new(@vm, @first, nil, bound, @arity, @env)
    proc

+ RbCallables
  -> new(@vm)

  -> compose(recv, op, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    other = args[0]
    if !@vm.has_builtin_method?(other, "call") && @vm.lookup_method_on(other, "call") == nil
      @vm.raise_exc("TypeError", "callable object is expected")
    first = op == "<<" ? other : recv
    second = op == "<<" ? recv : other
    RbCallableAdapter.new(@vm, first, second, nil, 0, env).make()

  -> curry(recv, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    signed = @vm.call_method(recv, "arity", [], RB_EMPTY_KW, nil, env)
    required = signed < 0 ? -1 - signed : signed
    count = args.size == 0 ? required : @vm.rb_to_int(args[0], env)
    maximum = required
    unlimited = false
    if signed < 0
      if recv.params.size == 0
        unlimited = true
      else
        keyword = false
        required_keyword = false
        recv.params.each ->(param)
          if param[0] == :splat || param[0] == :forward
            unlimited = true
          elsif param[0] == :opt
            maximum += 1
          elsif param[0] == :kw_req
            required_keyword = true
          elsif param[0] == :kw_opt || param[0] == :kw_splat
            keyword = true
        maximum += 1 if keyword && !required_keyword
    if recv.is_lambda && (count < required || (!unlimited && count > maximum))
      @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + count.to_s + ", expected " + required.to_s + ")")
    RbCallableAdapter.new(@vm, recv, nil, [], count, env).make()

  -> mark_keywords(callable, env)
    proc = callable.is_a?(RbProc)
    @vm.check_ivar_write(callable) if proc
    rest = false
    compatible = callable.native_fn == nil && (!proc || callable.adapter == nil)
    callable.params.each ->(item)
      if item[0] == :splat
        rest = true
      elsif item[0] != :block && item[0] != :block_local && (rest || item[0] == :kw_req || item[0] == :kw_opt || item[0] == :kw_splat)
        compatible = false
    if compatible && rest
      callable.definition.ruby2_kw = true
    else
      label = proc ? "proc" : callable.name
      @vm.builtin_warning("Skipping set of ruby2_keywords flag for " + label + " (method accepts keywords or method does not accept argument splat)", env)
    callable

  -> copy(proc, clone, kw, env = nil)
    copy = RbProc.new(proc.params, proc.body, proc.env, proc.self_obj, proc.is_lambda, proc.native_fn, proc.def_frame_id)
    copy.definition = proc.definition
    copy.klass = proc.klass
    copy.site = proc.site
    copy.break_id = proc.break_id
    copy.activated = proc.activated
    copy.bound_method = proc.bound_method
    copy.symbol_name = proc.symbol_name
    copy.adapter = proc.adapter
    @vm.ivars_for(proc).each ->(key, value) @vm.ivars_for(copy, true)[key] = value
    if env != nil
      hook = clone ? "initialize_clone" : "initialize_dup"
      if @vm.lookup_method_on(copy, hook) != nil
        @vm.call_method(copy, hook, [proc], kw, nil, env)
      elsif @vm.lookup_method_on(copy, "initialize_copy") != nil
        @vm.call_method(copy, "initialize_copy", [proc], RB_EMPTY_KW, nil, env)
    copy.frozen = clone && (kw["freeze"] == nil ? proc.frozen : kw["freeze"])
    copy

  -> signature(method)
    return "" if method == nil || method.builtin_name != nil
    names = []
    method.params.each ->(item)
      kind = item[0]
      name = item[1] == nil ? "" : item[1].to_s
      case kind
      when :opt then name += "=..."
      when :kw_opt, :kw then name += ": ..."
      when :kw_req then name += ":"
      when :splat then name = "*" + name if name != "*"
      when :block then name = "&" + name if name != "&"
      when :kw_splat then name = "**" + name if name != "**"
      when :destruct then name = "..."
      names.push(name) if kind != :block_local && kind != :trailing_comma
    "(" + names.join(", ") + ")"

  -> describe_method(type, target, name, method, owner, unbound)
    label = owner.name + "#"
    if !unbound
      if owner.attached != nil
        label = rb_inspect(owner.attached) + "."
      else
        origin = target.is_a?(RbModule) ? @vm.singleton_class_of(target) : @vm.class_of(target)
        label = origin.name + "(" + owner.name + ")#" if owner != origin
    description = "#<" + type + ": " + label + name + signature(method)
    if method != nil && method.source_node != nil && method.source_node.filename != nil
      description += " " + method.source_node.filename + ":" + method.source_node.line.to_s
    RbString.new(description + ">")

  -> describe(proc)
    text = "#<Proc:0x" + (wvalue_bits(proc) & 0xffffffffffff).to_s(16)
    if proc.symbol_name != nil
      text += " (&:" + proc.symbol_name + ")"
    elsif proc.site != nil
      text += " " + proc.site.filename + ":" + proc.site.line.to_s
    text += " (lambda)" if proc.is_lambda
    RbString.new(text + ">", RB_ENC_BINARY)

# Copies share the definition and its keyword forwarding flag. The
# object's instance variables and frozen state belong to each copy.
+ RbProcDefinition
  rw :ruby2_kw

  -> new
    @ruby2_kw = false
