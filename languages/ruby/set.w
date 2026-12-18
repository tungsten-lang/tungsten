# Set uses the same key storage and comparison rules as Hash. Install
# methods on the class so subclasses, aliases and Method objects see them.
+ RbSetMethods
  -> new(@vm, @klass)
    @inspecting = {}
    names = "initialize each size empty? to_a to_set inspect pretty_print_cycle join add add? delete delete? clear include? compare_by_identity compare_by_identity? reset merge subtract replace union intersection difference ^ == eql? <=> subset? proper_subset? superset? proper_superset? intersect? disjoint? collect! reject! select! delete_if keep_if classify divide flatten flatten!"
    names.split(" ").each ->(name) register(name)
    aliases = {"length": "size", "member?": "include?", "===": "include?", "<<": "add", "to_s": "inspect", "map!": "collect!", "filter!": "select!", "+": "union", "|": "union", "&": "intersection", "-": "difference", "<": "proper_subset?", "<=": "subset?", ">": "proper_superset?", ">=": "superset?"}
    aliases.each ->(name, original) @klass.methods[name] = @klass.methods[original]

  -> register(name)
    fn = ->(receiver, args, kw, blk)
      dispatch(receiver, name, args, blk)
    @klass.methods[name] = RbMethod.new(name, [], nil, nil, @klass, fn)

  -> empty(klass, identity = false)
    set = RbObject.new(klass)
    set.members = RbHash.new(@vm)
    set.members.compare_by_identity() if identity
    set

  -> from_values(klass, args)
    set = empty(klass)
    args.each ->(value) set.members.set(value, true)
    set

  -> fill(table, source, blk = nil, remove = false)
    method = "each_entry"
    if @vm.lookup_method_on(source, method) == nil && !@vm.has_builtin_method?(source, method)
      method = "each"
      if @vm.lookup_method_on(source, method) == nil && !@vm.has_builtin_method?(source, method)
        @vm.raise_exc("ArgumentError", "value must be enumerable")
    visit = ->(items, kw)
      value = @vm.enum_yield_value(items)
      value = @vm.call_proc(blk, [value]) if blk != nil
      if remove
        table.delete(value)
      else
        table.set(value, true)
    iterator = RbProc.new([[:req, "item"]], nil, @vm.top_env, source, false, visit, 0)
    @vm.call_method(source, method, [], RB_EMPTY_KW, iterator, @vm.top_env)
    table

  -> is_set(value)
    value.is_a?(RbObject) && value.members != nil

  -> mutable(set)
    @vm.raise_exc("FrozenError", "can't modify frozen Set: " + describe(set).data) if set.frozen

  -> describe(set)
    oid = wvalue_bits(set) ## int
    return RbString.new(set.klass.name + '[...]') if @inspecting.has_key?(oid)
    @inspecting[oid] = true
    begin
      RbString.new(set.klass.name + @vm.described_items(set.members.keys(), @vm.top_env))
    ensure
      @inspecting.delete(oid)

  -> algebra(set, op, other)
    a = set.members
    out = empty(set.klass, a.identity)
    b = is_set(other) ? other.members : fill(RbHash.new(@vm), other)
    if op == "union" || op == "difference"
      out.members.replace(a)
      b.entries.each ->(pair)
        if op == "union"
          out.members.set(pair[0], true)
        else
          out.members.delete(pair[0])
    else
      a.entries.each ->(pair)
        out.members.set(pair[0], true) if b.has_key?(pair[0]) == (op == "intersection")
      if op == "^"
        b.entries.each ->(pair)
          out.members.set(pair[0], true) if !a.has_key?(pair[0])
    out

  -> compare(set, op, other)
    a = set.members
    if !is_set(other)
      return nil if op == "<=>"
      if op != "intersect?" && op != "disjoint?"
        @vm.raise_exc("ArgumentError", "value must be a set")
      b = fill(RbHash.new(@vm), other)
    else
      b = other.members
    case op
    when "subset?", "proper_subset?" then return a.subset?(b, op == "proper_subset?")
    when "superset?", "proper_superset?" then return b.subset?(a, op == "proper_superset?")
    when "intersect?", "disjoint?"
      i = 0
      while i < a.size
        return op == "intersect?" if b.has_key?(a.entries[i][0])
        i += 1
      return op == "disjoint?"
    return 0 if rb_eq?(a, b)
    return -1 if a.subset?(b, true)
    return 1 if b.subset?(a, true)
    nil

  -> flatten_into(out, set, seen)
    oid = wvalue_bits(set) ## int
    @vm.raise_exc("ArgumentError", "tried to flatten recursive Set") if seen.has_key?(oid)
    seen[oid] = true
    changed = false
    set.members.entries.each ->(pair)
      if is_set(pair[0])
        changed = true
        flatten_into(out, pair[0], seen)
      else
        out.members.set(pair[0], true)
    seen.delete(oid)
    changed

  -> classify(set, op, blk)
    if op == "divide" && @vm.callable_arity(blk.params, blk.is_lambda) == 2
      return RbSetComponents.new(@vm, self, set, blk).run()
    groups = RbHash.new(@vm)
    set.members.keys().each ->(key)
      group = @vm.call_proc(blk, [key])
      bucket = groups.get(group)
      if bucket == nil
        bucket = empty(set.klass, set.members.identity)
        groups.set(group, bucket)
      bucket.members.set(key, true)
    op == "classify" ? groups : from_values(@klass, groups.values())

  -> iterate(set, op, blk)
    return RbEnumerator.new(nil, set, op) if blk == nil
    h = set.members
    return classify(set, op, blk) if op == "classify" || op == "divide"
    mutable(set) if op != "each"
    before = h.size
    result = RbHash.new(@vm)
    result.compare_by_identity() if h.identity
    h.iterations += 1
    begin
      h.keys().each ->(key)
        if h.size == before || h.has_key?(key)
          value = @vm.call_proc(blk, [key])
          if op == "collect!"
            result.set(value, true)
          elsif op != "each" && rb_truthy?(value) == (op == "delete_if" || op == "reject!")
            h.delete(key)
    ensure
      h.iterations -= 1
    set.members = result if op == "collect!"
    return nil if (op == "select!" || op == "reject!") && before == h.size
    set

  -> dispatch(set, op, args, blk)
    h = set.members
    arg = args.size == 0 ? nil : args[0]
    case op
    when "initialize"
      mutable(set)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      set.members = RbHash.new(@vm)
      fill(set.members, arg, blk) if arg != nil
      return set
    when "size" then return h.size
    when "empty?" then return h.size == 0
    when "to_a" then return h.keys()
    when "to_set"
      return set if blk == nil && args.size == 0 && set.klass == @klass
      return @vm.call_method(args.size == 0 ? @klass : arg, "new", [set], RB_EMPTY_KW, blk, @vm.top_env)
    when "inspect" then return describe(set)
    when "pretty_print_cycle"
      return @vm.call_method(arg, "text", [RbString.new(set.klass.name + '[...]')], RB_EMPTY_KW, nil, @vm.top_env)
    when "join" then return @vm.call_method(h.keys(), "join", args, RB_EMPTY_KW, nil, @vm.top_env)
    when "include?" then return h.has_key?(arg)
    when "compare_by_identity?" then return h.identity
    when "==", "eql?" then return rb_value_equal?(set, arg, op == "eql?")
    when "subset?", "proper_subset?", "superset?", "proper_superset?", "intersect?", "disjoint?", "<=>"
      return compare(set, op, arg)
    when "union", "intersection", "difference", "^" then return algebra(set, op, arg)
    when "each", "classify", "divide", "collect!", "keep_if", "delete_if", "reject!", "select!"
      return iterate(set, op, blk)
    when "flatten", "flatten!"
      out = empty(set.klass, h.identity)
      changed = flatten_into(out, set, {})
      return out if op == "flatten"
      return nil if !changed
      mutable(set)
      set.members = out.members
      return set
    mutable(set)
    case op
    when "add", "add?"
      return nil if op == "add?" && h.has_key?(arg)
      h.set(arg, true)
    when "delete", "delete?"
      present = h.delete(arg)
      return nil if op == "delete?" && present == nil
    when "clear" then h.clear()
    when "compare_by_identity" then h.compare_by_identity()
    when "reset" then h.rehash()
    when "replace"
      return set if set == arg
      @vm.raise_exc("RuntimeError", "replace during iteration") if h.iterations > 0
      h.clear()
      fill(h, arg)
    when "merge", "subtract"
      args.each ->(other) fill(h, other, nil, op == "subtract")
    set

# The binary form of divide builds directed edges and groups vertices
# reachable from each other (Tarjan's strongly connected components).
+ RbSetComponents
  -> new(@vm, @sets, @set, @blk)
    @keys = @set.members.keys()
    @order = Array.new(@keys.size, -1)
    @low = Array.new(@keys.size, -1)
    @active = Array.new(@keys.size, false)
    @stack = []
    @next = 0
    @groups = @sets.empty(@set.klass)

  -> run
    i = 0
    while i < @keys.size
      visit(i) if @order[i] == -1
      i += 1
    @groups

  -> visit(i)
    @order[i] = @next
    @low[i] = @next
    @next += 1
    @stack.push(i)
    @active[i] = true
    j = 0
    while j < @keys.size
      if i != j && rb_truthy?(@vm.call_proc(@blk, [@keys[i], @keys[j]]))
        if @order[j] == -1
          visit(j)
          @low[i] = @low[j] if @low[j] < @low[i]
        elsif @active[j] && @order[j] < @low[i]
          @low[i] = @order[j]
      j += 1
    if @low[i] == @order[i]
      group = @sets.empty(@set.klass, @set.members.identity)
      while true
        v = @stack.pop()
        @active[v] = false
        group.members.set(@keys[v], true)
        break if v == i
      @groups.members.set(group, true)
