RB_EXTERNAL_ITERATION = "next peek next_values peek_values feed".split(" ")

# Chains and Cartesian products keep their inputs, not their output.
# Internal iteration delegates to each / each_entry. External iteration
# owns separate cursors, so even an endless first dimension can be read.
+ RbComposition
  ro :klass, :kind, :sources
  rw :visited

  -> new(@vm, @klass, @kind, @sources, @fn = nil)
    @visited = 0

  -> initialize_enum(en, args)
    @vm.raise_exc("FrozenError", "can't modify frozen Enumerator") if en.frozen
    @sources = args
    @visited = 0
    en.cursor = nil
    en

  -> copy_from(en, other)
    return en if en == other
    if @vm.class_of(other) != @klass
      @vm.raise_exc("TypeError", "initialize_copy should take same class object")
    @vm.raise_exc("ArgumentError", "uninitialized " + @kind) if other.composition.sources == nil
    initialize_enum(en, other.composition.sources.dup)

  -> size(env)
    inf = @vm.c_float.constants["INFINITY"]
    return inf if @kind == "produce"
    total = @kind == "chain" ? 0 : 1
    i = 0
    while i < @sources.size
      obj = @sources[i]
      return nil if @vm.lookup_method_on(obj, "size") == nil && !@vm.has_builtin_method?(obj, "size")
      sz = @vm.call_method(obj, "size", [], RB_EMPTY_KW, nil, env)
      return inf if sz == inf
      return nil if !sz.is_a?(Integer)
      total = @kind == "chain" ? total + sz : total * sz
      i += 1
    total

  -> rewind(env)
    count = @kind == "chain" ? @visited : (@kind == "product" ? @sources.size : 0)
    i = 0
    while i < count
      obj = @sources[@kind == "chain" ? count - i - 1 : i]
      if @vm.lookup_method_on(obj, "rewind") != nil || @vm.has_builtin_method?(obj, "rewind")
        @vm.call_method(obj, "rewind", [], RB_EMPTY_KW, nil, env)
      i += 1
    @visited = 0

  -> each(en, args, kw, blk, env)
    if @kind == "produce"
      iter = RbProduceCursor.new(@vm, @sources, @fn)
      while true
        items = iter.pull()
        return nil if items == nil
        @vm.call_proc(blk, items)
    if @kind == "product"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 0
      dimension([], blk, env)
    else
      i = 0
      while i < @sources.size
        @visited = i + 1
        @vm.call_method(@sources[i], "each", args, kw, blk, env)
        i += 1
    en

  -> dimension(prefix, blk, env)
    return @vm.call_proc(blk, [prefix]) if prefix.size == @sources.size
    visit = ->(items, kw)
      dimension(prefix + [@vm.enum_yield_value(items)], blk, env)
    iterator = RbProc.new([[:req, "entry"]], nil, env, @sources[prefix.size], false, visit, 0)
    @vm.call_method(@sources[prefix.size], "each_entry", [], RB_EMPTY_KW, iterator, env)

  -> cursor(env)
    return RbProduceCursor.new(@vm, @sources, @fn) if @kind == "produce"
    RbCompositeCursor.new(@vm, self, env)

+ RbProduceCursor
  -> new(@vm, @args, @fn)
    @initial = @args.size > 0
    @previous = nil

  -> pull
    if @initial
      @initial = false
      @previous = @args[0]
    else
      begin
        @previous = @vm.call_proc(@fn, [@previous])
      rescue sig
        return nil if sig.is_a?(RbSignal) && sig.kind == :raise && sig.exc.exc_class == "StopIteration"
        raise sig
    return [@previous]

+ RbCompositeCursor
  -> new(@vm, @plan, @env)
    @inputs = @plan.sources
    @cursors = []
    @prefix = []
    @index = 0
    @current = nil
    @done = false

  -> pull
    if @plan.kind == "chain"
      while @index < @inputs.size
        if @current == nil
          @plan.visited = @index + 1
          @current = RbEnumCursor.new(@vm, @inputs[@index], @env)
        items = @current.pull()
        return items if items != nil
        @index += 1
        @current = nil
      return nil
    return nil if @done
    if @inputs.size == 0
      @done = true
      return [[]]
    while true
      depth = @prefix.size
      if depth == @cursors.size
        source = @inputs[depth]
        if @vm.lookup_method_on(source, "each_entry") != nil
          source = RbEnumerator.new(nil, source, "each_entry")
        @cursors.push(RbEnumCursor.new(@vm, source, @env))
      next_items = @cursors[depth].pull()
      if next_items == nil
        @cursors.pop()
        if depth == 0
          @done = true
          return nil
        @prefix.pop()
      else
        entry = @vm.enum_yield_value(next_items)
        return [@prefix + [entry]] if depth + 1 == @inputs.size
        @prefix.push(entry)
