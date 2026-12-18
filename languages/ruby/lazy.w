# A lazy stage retains its upstream enumerable, arguments and block. State
# such as a running index, the uniq set or a pending chunk belongs to one
# traversal, so the same lazy enumerator can be reused.
RB_LAZY_METHODS = "chunk chunk_while collect collect_concat compact drop drop_while eager enum_for filter filter_map find_all flat_map force grep grep_v lazy map reject select slice_after slice_before slice_when take take_while to_enum uniq with_index zip".split(" ")
RB_GROUP_METHODS = "chunk chunk_while slice_before slice_after slice_when".split(" ")
RB_LAZY_ENUMS = "each_with_index each_with_object with_object each_cons each_slice each_entry cycle".split(" ")

+ RbLazy
  -> new(@vm, @yielder)

  -> stage(source, name, params, fn)
    en = RbEnumerator.new(nil, source)
    en.lazy_op = name
    en.lazy_args = params
    en.lazy_fn = fn
    en

  -> init(en, args, blk)
    @vm.raise_exc("FrozenError", "can't modify frozen Enumerator::Lazy") if en.frozen
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    @vm.raise_exc("ArgumentError", "tried to call lazy new without a block") if blk == nil
    en.recv_obj = args[0]
    en.lazy_op = "initialize"
    en.lazy_args = []
    en.lazy_fn = blk
    en.size_arg = args.size > 1 ? args[1] : nil
    en

  -> size(en, env)
    op = en.lazy_op
    return nil if op == "initialize" || op == "to_enum" || op == "enum_for"
    if !["lazy", "map", "collect", "take", "drop", "with_index", "zip", "each_with_index", "each_with_object", "with_object", "each_entry", "each_slice", "each_cons", "cycle"].include?(op)
      return nil
    source = en.recv_obj
    if !source.is_a?(RbEnumerator) && !source.is_a?(Array) && !source.is_a?(RbRange) && !source.is_a?(RbHash) && @vm.lookup_method_on(source, "size") == nil
      return nil
    n = @vm.call_method(source, "size", [], RB_EMPTY_KW, nil, env)
    return nil if n == nil
    params = en.lazy_args
    case op
    when "take" then return n > params[0] ? params[0] : n
    when "drop" then return n > params[0] ? n - params[0] : 0
    when "cycle"
      return 0 if n == 0
      return @vm.c_float.constants["INFINITY"] if params.size == 0 || params[0] == nil
      reps = @vm.rb_to_int(params[0], env)
      return reps <= 0 ? 0 : n * reps
    when "each_slice", "each_cons"
      length = @vm.rb_to_long(params[0], env)
      return (n + length - 1) / length if op == "each_slice"
      return n < length ? 0 : n - length + 1
    n

  -> build(source, op, args, blk, env)
    case op
    when "initialize" then return init(source, args, blk)
    when "lazy" then return source
    when "force" then return @vm.enum_collect(source, args, RB_EMPTY_KW, env)
    when "eager" then return RbEnumerator.new(nil, source)
    when "map", "collect", "flat_map", "collect_concat", "filter_map", "select", "filter", "reject", "find_all", "take_while", "drop_while", "slice_when", "chunk_while"
      @vm.raise_exc("ArgumentError", "tried to call lazy " + op + " without a block") if blk == nil
    when "grep", "grep_v"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    when "take", "drop", "each_cons", "each_slice"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      n = @vm.rb_to_long(args[0], env)
      @vm.raise_exc("ArgumentError", "invalid size") if n < 0 || (n == 0 && (op == "each_cons" || op == "each_slice"))
      args = [n]
    when "with_index", "each_with_index"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      args = [args.size == 0 || args[0] == nil ? 0 : @vm.rb_to_int(args[0], env)]
    when "zip"
      cols = []
      args.each ->(arg)
        column = @vm.try_array(arg, env)
        if column == nil && @vm.lookup_method_on(arg, "to_enum") != nil
          column = @vm.call_method(arg, "to_enum", [RbSym.new("each")], RB_EMPTY_KW, nil, env)
        if column == nil
          if !arg.is_a?(RbRange) && !arg.is_a?(RbEnumerator) && !@vm.has_builtin_method?(arg, "each") && @vm.lookup_method_on(arg, "each") == nil
            @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(arg).name + " (must respond to :each)")
          column = arg
        cols.push(column)
      args = cols
    when "to_enum", "enum_for"
      en = stage(source, op, args, nil)
      en.size_arg = blk
      return en
    en = stage(source, op, args, blk)
    if op == "zip" && blk != nil
      each(en, [], RB_EMPTY_KW, blk, env)
      return nil
    en

  -> each(en, args, kw, out, env)
    op = en.lazy_op
    source = en.recv_obj
    fn = en.lazy_fn
    params = en.lazy_args
    if op == "lazy"
      return @vm.call_method(source, "each", args, kw, out, env)
    if op == "chunk" && fn == nil
      return stage(source, "chunk", [], out)
    if op == "cycle"
      count = params.size == 0 || params[0] == nil ? nil : @vm.rb_to_int(params[0], env)
      return nil if count != nil && count <= 0
      cache = []
      save = ->(items, keywords)
        cache.push(items)
        @vm.call_proc(out, items, keywords)
      @vm.call_method(source, "each", [], RB_EMPTY_KW, RbProc.new([], nil, env, source, false, save, 0), env)
      return nil if cache.size == 0
      pass = 1
      while count == nil || pass < count
        cache.each ->(items) @vm.call_proc(out, items)
        pass += 1
      return nil
    if op == "to_enum" || op == "enum_for"
      name = params.size == 0 ? "each" : rb_to_s(params[0])
      rest = params.size < 2 ? [] : params.slice(1, params.size - 1)
      if name == "with_index" || name == "each_with_index" || name == "with_object" || name == "each_with_object"
        return @vm.enum_pair(source, name, rest, out, env)
      return @vm.call_method(source, name, rest + args, kw, out, env)
    return nil if op == "take" && params[0] == 0
    state = RbLazyTraversal.new(@vm, en, out, env)
    if op == "initialize"
      y = RbObject.new(@yielder)
      y.ivars["__block__"] = out
      state.yielder = y
    visit = ->(items, keywords)
      state.accept(items, keywords)
    iterator = RbProc.new([], nil, env, source, false, visit, 0)
    begin
      result = @vm.call_method(source, "each", args, kw, iterator, env)
    rescue sig
      return nil if sig.is_a?(RbSignal) && sig.kind == :lazy_done && sig.val == state
      raise sig
    state.finish()
    result

+ RbLazyTraversal
  rw :yielder

  -> new(@vm, en, @out, @env)
    @op = en.lazy_op
    @lazy_source = en.recv_obj.is_a?(RbEnumerator) && en.recv_obj.lazy_op != nil
    @fn = en.lazy_fn
    @params = en.lazy_args
    @count = 0
    @dropping = true
    @seen = RbHash.new(@vm) if @op == "uniq"
    @group = []
    @key = nil
    if @op == "zip"
      @columns = []
      @params.each ->(param) @columns.push(RbEnumCursor.new(@vm, param, @env))

  -> emit(v)
    @vm.call_proc(@out, [v])

  -> finish
    if @group.size > 0 && @op != "each_cons"
      emit(@op == "chunk" ? [@key, @group] : @group)
      @group = []

  -> group_value(v)
    if @op == "chunk"
      key = @vm.call_proc(@fn, [v])
      if key == nil || (key.is_a?(RbSym) && key.name == "_separator")
        finish()
        return nil
      if key.is_a?(RbSym) && key.name.starts_with?("_")
        @vm.raise_exc("RuntimeError", "symbols beginning with an underscore are reserved") if key.name != "_alone"
        finish()
        return emit([key, [v]])
      finish() if !rb_eq?(@key, key)
      @key = key
      @group.push(v)
    elsif @op == "chunk_while" || @op == "slice_when"
      if @group.size > 0
        hit = rb_truthy?(@vm.call_proc(@fn, [@group[@group.size - 1], v]))
        finish() if hit == (@op == "slice_when")
      @group.push(v)
    else
      hit = @fn == nil ? rb_truthy?(@vm.eval_case_eq(@params[0], v, @env)) : rb_truthy?(@vm.call_proc(@fn, [v]))
      finish() if hit && @op == "slice_before"
      @group.push(v)
      finish() if hit && @op == "slice_after"
    nil

  -> zip_value(v)
    row = [v]
    i = 0
    while i < @columns.size
      items = @columns[i].pull()
      row.push(items == nil ? nil : @vm.enum_yield_value(items))
      i += 1
    @count += 1
    emit(row)

  -> accept(items, kw)
    v = @vm.enum_yield_value(items)
    case @op
    when "initialize" then return @vm.call_proc(@fn, [@yielder] + items, kw)
    when "map", "collect" then return emit(@vm.call_proc(@fn, items, kw))
    when "filter_map"
      mapped = @vm.call_proc(@fn, items, kw)
      return rb_truthy?(mapped) ? emit(mapped) : nil
    when "flat_map", "collect_concat"
      mapped = @vm.call_proc(@fn, items, kw)
      ary = @vm.try_array(mapped, @env)
      if ary != nil
        ary.each ->(elem) emit(elem)
      elsif (mapped.is_a?(RbEnumerator) && mapped.lazy_op != nil) || (@vm.lookup_method_on(mapped, "force") != nil && @vm.lookup_method_on(mapped, "each") != nil)
        @vm.call_method(mapped, "each", [], RB_EMPTY_KW, @out, @env)
      else
        emit(mapped)
      return nil
    when "select", "filter", "find_all", "reject"
      return nil if rb_truthy?(@vm.call_proc(@fn, [v])) == (@op == "reject")
    when "compact" then return nil if v == nil
    when "drop"
      @count += 1
      return nil if @count <= @params[0]
    when "take"
      @count += 1
      emit(v)
      raise RbSignal.new(:lazy_done, self) if @count >= @params[0]
      return nil
    when "take_while"
      raise RbSignal.new(:lazy_done, self) if !rb_truthy?(@vm.call_proc(@fn, items, kw))
    when "drop_while"
      @dropping = rb_truthy?(@vm.call_proc(@fn, items, kw)) if @dropping
      return nil if @dropping
    when "grep", "grep_v"
      target = @fn != nil && @fn.env != nil ? @fn.env : @env
      saved = target.match_cell[0]
      hit = rb_truthy?(@vm.eval_case_eq(@params[0], v, target))
      target.match_cell[0] = saved if @fn == nil && !@lazy_source
      return nil if hit == (@op == "grep_v")
      return emit(@vm.call_proc(@fn, [v])) if @fn != nil
    when "uniq"
      key = @fn == nil ? v : @vm.call_proc(@fn, items, kw)
      return nil if @seen.has_key?(key)
      @seen.set(key, true)
    when "with_index", "each_with_index"
      pair = [v, @count + @params[0]]
      @count += 1
      if @fn != nil
        @vm.call_proc(@fn, pair)
        return @vm.call_proc(@out, items, kw)
      return @vm.call_proc(@out, pair)
    when "each_with_object", "with_object" then return @vm.call_proc(@out, [v, @params[0]])
    when "each_cons", "each_slice"
      @group.push(v)
      if @group.size == @params[0]
        if @op == "each_cons"
          emit(@group.dup)
          @group.shift()
        else
          finish()
      return nil
    when "zip" then return zip_value(v)
    when "chunk", "slice_after", "slice_before", "chunk_while", "slice_when" then return group_value(v)
    emit(v)

# External iteration uses a pull cursor for indexed sources and lazy chains.
# Each pull returns an argument vector (including [] for a bare yield).
# Only nil signals the end. Peeking caches one vector without re-running
# the source or any user block.
+ RbEnumCursor
  ro :result

  -> new(@vm, @source, @env)
    @index = 0
    @started = false
    @done = false
    @parent = nil
    @stage = nil
    @seq = nil
    @start = nil
    @limit = nil
    @step = nil
    @exclude = false
    @looping = false
    @producer = nil
    @composite = nil
    @pending = []
    @result = @source
    if @source.is_a?(RbEnumerator)
      obj = @source.recv_obj
      op = @source.lazy_op
      if @source.composition != nil
        @composite = @source.composition.cursor(@env)
      elsif op == "lazy" || (op == nil && @source.meth_name == "each" && obj != nil && (@source.enum_args == nil || @source.enum_args.size == 0) && @vm.lookup_method_on(obj, "each") == nil)
        @parent = RbEnumCursor.new(@vm, obj, @env)
      elsif op != nil && op != "initialize" && op != "to_enum" && op != "enum_for" && op != "cycle"
        @parent = RbEnumCursor.new(@vm, obj, @env)
        pending = @pending
        store = ->(items, keywords)
          pending.push(items)
          nil
        sink = RbProc.new([], nil, @env, obj, false, store, 0)
        @stage = RbLazyTraversal.new(@vm, @source, sink, @env)
        @done = true if op == "take" && @source.lazy_args[0] == 0
      elsif obj.is_a?(Integer) && (@source.meth_name == "times" || @source.meth_name == "upto" || @source.meth_name == "downto")
        @result = obj
        @start = @source.meth_name == "times" ? 0 : obj
        @step = @source.meth_name == "downto" ? -1 : 1
        @limit = @source.meth_name == "times" ? obj - 1 : @source.enum_args[0]
      elsif @source.sequence != nil
        @seq = @source.sequence
      elsif @source.meth_name == "loop"
        @looping = true
      elsif @source.items != nil && obj == nil
        @parent = RbEnumCursor.new(@vm, @source.items, @env)
      elsif op == nil
        @producer = rb_enum_producer(@vm, @source)
    elsif @source.is_a?(RbRange) && @source.lo.is_a?(Integer)
      @start = @source.lo
      @limit = @source.hi
      @step = 1
      @exclude = @source.excl

  -> pull(peek = false)
    while !@done && @pending.size == 0
      if @started && @producer == nil && @source.is_a?(RbEnumerator)
        @source.feed_set = false
        @source.feed_value = nil
      @started = true
      advance()
    return nil if @pending.size == 0
    peek ? @pending[0] : @pending.shift()

  -> advance
    if @parent != nil
      items = @parent.pull()
      if items == nil
        @done = true
        @result = @parent.result
        @stage.finish() if @stage != nil
      elsif @stage == nil
        @pending.push(items)
      else
        begin
          @stage.accept(items, RB_EMPTY_KW)
        rescue sig
          raise sig if !sig.is_a?(RbSignal) || sig.kind != :lazy_done || sig.val != @stage
          @done = true
      return nil
    if @composite != nil
      items = @composite.pull()
      @done = items == nil
      @pending.push(items) if !@done
    elsif @producer != nil
      items = @producer.resume()
      if items == nil
        @done = true
        @result = @producer.result
      else
        @pending.push(items)
    elsif @source.is_a?(Array)
      @done = @index >= @source.size
      @pending.push([@source[@index]]) if !@done
    elsif @seq != nil
      @done = @index >= @seq.length
      @pending.push([@seq.at(@index)]) if !@done
    elsif @start != nil
      value = @start + @index * @step
      if @limit != nil
        @done = @step < 0 ? value < @limit : (value > @limit || (@exclude && value == @limit))
      @pending.push([value]) if !@done
    elsif @looping
      @pending.push([])
    else
      # Arbitrary guest #each bodies cannot yet suspend the AST/VM stack.
      # Preserve their individual yields and the producer's return value.
      collected = []
      visit = ->(items, keywords)
        collected.push(items)
        nil
      iterator = RbProc.new([], nil, @env, @source, false, visit, 0)
      @result = @vm.call_method(@source, "each", [], RB_EMPTY_KW, iterator, @env)
      @pending = collected
      @done = true
    @index += 1

# A producer keeps its registers between next calls. It never holds a
# reservation on the caller's VM stack while suspended.
+ RbProducer
  ro :registers, :pc, :yielder, :result

  -> new(@vm, @en, @bc, @recv, @env, @yielder, args)
    @pc = 0
    @registers = Array.new(@bc.frame_size, nil)
    i = 0
    while i < args.size
      @registers[i] = args[i]
      i += 1

  -> suspend(next_pc, dst, items, append)
    @pc = next_pc
    @dst = dst
    @items = items
    @append = append
    nil

  -> resume
    if @pc != 0
      @registers[@dst] = @append ? @yielder : @en.feed_value
      @en.feed_value = nil
      @en.feed_set = false
    @items = nil
    @result = @vm.run_frame(@bc, @recv, 0, @env, self)
    @items

-> rb_enum_producer(vm, en)
  args = en.enum_args == nil ? [] : en.enum_args
  if en.gen_proc != nil
    pr = en.gen_proc
    return nil if pr.params.size != args.size + 1
    bc = rb_compile_block_bytecode(pr)
    return nil if bc == nil
    y = RbObject.new(vm.c_enumerator.constants["Yielder"])
    return RbProducer.new(vm, en, bc, pr.self_obj, pr.env, y, [y] + args)
  return nil if en.recv_obj == nil
  m = vm.lookup_method_on(en.recv_obj, en.meth_name)
  return nil if m == nil || m.params.size != args.size
  bc = rb_compile_method_bytecode(m, true)
  return nil if bc == nil
  frame = vm.bytecode_scope(bc, en.recv_obj)
  # RB_OP_YIELD suspends directly, but block_given? still needs to see
  # the implicit block supplied by Enumerator#next.
  frame.block = RbProc.new([], nil, frame, en.recv_obj, false)
  RbProducer.new(vm, en, bc, en.recv_obj, frame, nil, args)
