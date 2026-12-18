# Enumerable receives argument vectors from #each. Only methods that take
# one entry pack multiple yielded arguments into an Array.
RB_ENUM_SIZED = "map collect flat_map collect_concat filter_map select find_all filter reject group_by partition sort_by min_by max_by minmax_by reverse_each each_with_object each_with_index each_entry".split(" ")
RB_ENUM_METHODS = RB_ENUM_SIZED + "inject reduce count to_a entries sum tally to_h min max minmax sort any? all? one? none? first take drop include? member? find detect find_index lazy compact grep grep_v uniq drop_while take_while zip".split(" ") + RB_GROUP_METHODS + RB_LAZY_ENUMS

+ RbEnumerable
  ro :interrupted

  -> new(@vm, @source, @op, @args, @kw, @block, @env)
    @interrupted = false
    @n = 0
    @out = []
    @found = false
    @acc = nil
    @error = ~0.0
    @limit = nil
    @method = nil
    @hash = nil
    @min_value = nil
    @max_value = nil

  -> arity(min, max)
    if @args.size < min || @args.size > max
      @vm.raise_exc("ArgumentError", "wrong number of arguments")

  -> iterator
    RbEnumerator.new(nil, @source, @op, @args)

  -> stop(value)
    raise RbSignal.new(:enum_done, value, self)

  # A user break belongs to this invocation, even if a guest #each
  # delegates the yield to another iterator.
  -> invoke(items, keywords = RB_EMPTY_KW)
    begin
      @vm.call_proc(@block, items, keywords)
    rescue sig
      stop(sig.val) if sig.is_a?(RbSignal) && sig.kind == :break
      raise sig

  -> run(lazy)
    begin
      dispatch(lazy)
    rescue sig
      if sig.is_a?(RbSignal)
        @interrupted = true
        return sig.val if sig.kind == :enum_done && sig.target_id == self
        return sig.val if sig.kind == :break
      raise sig

  -> dispatch(lazy)
    if @op == "lazy"
      return lazy.stage(@source, "lazy", [], nil)
    if RB_GROUP_METHODS.include?(@op)
      if @op == "slice_before" || @op == "slice_after"
        n = @block == nil ? 1 : 0
        arity(n, n)
      else
        arity(0, 0)
      return RbEnumerator.new(nil, lazy.build(@source, @op, @args, @block, @env))
    if RB_LAZY_ENUMS.include?(@op)
      return grouped(lazy)
    if @op == "compact" || @op == "grep" || @op == "grep_v" || @op == "uniq" || @op == "drop_while" || @op == "take_while" || @op == "zip" || @op == "drop"
      return iterator() if @block == nil && (@op == "drop_while" || @op == "take_while")
      fn = nil
      if @block != nil
        forward = ->(items, keywords)
          invoke(@op == "drop_while" ? [@vm.enum_yield_value(items)] : items, keywords)
        fn = RbProc.new(@block.params, nil, @block.env, @source, false, forward, 0)
      iter = lazy.build(@source, @op, @args, fn, @env)
      return iter == nil ? nil : @vm.enum_collect(iter, [], RB_EMPTY_KW, @env)
    each_args = []
    each_kw = RB_EMPTY_KW
    case @op
    when "to_a", "entries", "reverse_each", "to_h"
      each_args = @args
      each_kw = @kw
    when "take", "first"
      arity(@op == "first" ? 0 : 1, 1)
      if @args.size > 0
        @limit = @vm.rb_to_long(@args[0], @env)
        @vm.raise_exc("ArgumentError", "attempt to take negative size") if @limit < 0
        return [] if @limit == 0
    when "include?", "member?" then arity(1, 1)
    when "find", "detect" then arity(0, 1)
    when "any?", "all?", "one?", "none?", "count", "find_index"
      arity(0, 1)
      @vm.builtin_warning("given block not used", @env) if @block != nil && @args.size > 0
    when "sum"
      arity(0, 1)
      @acc = @args.size == 0 ? 0 : @args[0]
    when "inject", "reduce"
      prepare_reduce()
    when "tally"
      arity(0, 1)
      if @args.size > 0
        @hash = @vm.try_hash(@args[0], @env)
        @vm.raise_exc("TypeError", "expected Hash") if @hash == nil
        @vm.raise_exc("FrozenError", "can't modify frozen Hash") if @hash.frozen
    when "min", "max", "min_by", "max_by"
      arity(0, 1)
      if @args.size > 0 && @args[0] != nil
        @limit = @vm.rb_to_long(@args[0], @env)
        @vm.raise_exc("ArgumentError", "negative size") if @limit < 0
        return [] if @limit == 0 && (@block != nil || !@op.ends_with?("_by"))
    else
      arity(0, 0)
    if @block == nil
      if RB_ENUM_SIZED.include?(@op) || @op == "find" || @op == "detect" || (@op == "find_index" && @args.size == 0)
        return iterator()
    @hash = RbHash.new(@vm) if @op == "to_h" || @op == "group_by" || (@op == "tally" && @hash == nil)
    @out = [[], []] if @op == "partition"
    visit = ->(items, keywords)
      accept(items, keywords)
    params = (@op == "map" || @op == "collect") ? @block.params : [[:splat, nil]]
    fn = RbProc.new(params, nil, @env, @source, false, visit, 0)
    @vm.call_method(@source, "each", each_args, each_kw, fn, @env)
    finish()

  -> grouped(lazy)
    params = @args
    each_args = []
    case @op
    when "each_entry", "each_with_index"
      each_args = @args
      params = []
    when "cycle" then arity(0, 1)
    else
      arity(1, 1)
    stage = lazy.build(@source, @op, params, nil, @env)
    return iterator() if @block == nil
    forward = ->(items, keywords)
      invoke(items, keywords)
    sink = RbProc.new(@block.params, nil, @env, @source, false, forward, 0)
    lazy.each(stage, each_args, @kw, sink, @env)
    return nil if @op == "cycle"
    return @args[0] if @op == "each_with_object" || @op == "with_object"
    @source

  -> prepare_reduce
    arity(@block == nil ? 1 : 0, 2)
    if @args.size == 2 || @block == nil
      @vm.builtin_warning("given block not used", @env) if @block != nil
      name = @args[@args.size - 1]
      if !name.is_a?(RbSym) && !name.is_a?(RbString)
        if @vm.lookup_method_on(name, "to_str") == nil
          @vm.raise_exc("TypeError", rb_inspect(name) + " is not a symbol nor a string")
        name = @vm.require_string(name, @env)
      @method = rb_to_s(name)
    @found = @args.size == 2 || (@args.size == 1 && @block != nil)
    @acc = @args[0] if @found

  -> accept(items, keywords)
    value = @vm.enum_yield_value(items)
    case @op
    when "to_a", "entries" then @out.push(value)
    when "reverse_each" then @out.push(value)
    when "map", "collect"
      result = invoke(items, keywords)
      @out.push(result)
      return result
    when "filter_map"
      result = invoke(items, keywords)
      @out.push(result) if rb_truthy?(result)
    when "flat_map", "collect_concat"
      result = invoke(items, keywords)
      converted = @vm.try_array(result, @env)
      if converted == nil
        @out.push(result)
      else
        converted.each ->(elem) @out.push(elem)
    when "select", "filter", "find_all", "reject"
      @out.push(value) if rb_truthy?(invoke([value])) != (@op == "reject")
    when "partition"
      @out[rb_truthy?(invoke([value])) ? 0 : 1].push(value)
    when "first", "take"
      stop(value) if @limit == nil
      @out.push(value)
      stop(@out) if @out.size == @limit
    when "include?", "member?"
      stop(true) if rb_truthy?(@vm.eval_binop("==", value, @args[0], @env))
    when "find", "detect"
      stop(value) if rb_truthy?(invoke([value]))
    when "find_index", "count"
      if @args.size > 0
        hit = rb_truthy?(@vm.eval_binop("==", value, @args[0], @env))
      else
        hit = @block == nil || rb_truthy?(invoke(items, keywords))
      stop(@n) if hit && @op == "find_index"
      @n += 1 if hit || @op == "find_index"
    when "all?", "any?", "none?", "one?"
      if @args.size > 0
        hit = rb_truthy?(@vm.eval_case_eq(@args[0], value, @env))
      else
        hit = rb_truthy?(@block == nil ? value : invoke(items, keywords))
      stop(false) if @op == "all?" && !hit
      if hit && @op != "all?"
        stop(@op == "any?") if @op != "one?" || @found
        @found = true
    when "group_by"
      key = invoke([value])
      group = @hash.get(key)
      if group == nil
        group = []
        @hash.set(key, group)
      group.push(value)
    when "tally"
      count = @hash.has_key?(value) ? @hash.get(value) : 0
      @vm.raise_exc("TypeError", "expected Integer") if !count.is_a?(Integer)
      @hash.set(value, count + 1)
    when "to_h"
      entry = @block == nil ? value : invoke(items, keywords)
      if @source.is_a?(Array)
        pair = @vm.try_array(entry, @env)
        if !pair.is_a?(Array)
          @vm.raise_exc("TypeError", "wrong element type " + @vm.class_of(entry).name + " at " + @n.to_s + " (expected array)")
        @vm.raise_exc("ArgumentError", "wrong array length at " + @n.to_s + " (expected 2, was " + pair.size.to_s + ")") if pair.size != 2
      else
        pair = @vm.try_array(entry, @env)
      @vm.raise_exc("TypeError", "wrong element type " + @vm.class_of(entry).name + " (expected array)") if pair == nil
      @vm.raise_exc("ArgumentError", "element has wrong array length (expected 2, was " + pair.size.to_s + ")") if pair.size != 2
      @hash.set(pair[0], pair[1])
      @n += 1
    when "inject", "reduce"
      if !@found
        @found = true
        @acc = value
      elsif @method != nil
        @acc = @vm.call_method(@acc, @method, [value], RB_EMPTY_KW, nil, @env)
      else
        @acc = invoke([@acc, value])
    when "sum"
      add(@block == nil ? value : invoke([value]))
    when "sort", "sort_by", "min", "min_by", "max", "max_by", "minmax", "minmax_by"
      ordered(value)
    nil

  -> add(value)
    if (@acc.is_a?(Float) || value.is_a?(Float)) && rb_step_number?(@acc) && rb_step_number?(value)
      a = rb_to_f(@acc)
      b = rb_to_f(value)
      total = a + b
      if total - total == ~0.0
        @error += a.abs >= b.abs ? (a - total) + b : (b - total) + a
      @acc = total
    else
      @acc = @vm.eval_binop("+", @acc, value, @env)

  -> compare(a, b)
    if @block != nil && !@op.ends_with?("_by")
      c = invoke([a, b])
    else
      c = @vm.rb_cmp_any(a, b, @env)
    @vm.comparison_sign(c, @env)

  -> ordered(value)
    key = @op.ends_with?("_by") ? invoke([value]) : value
    if @limit != nil || @op == "sort" || @op == "sort_by"
      @out.push([key, value])
      return nil
    if @op != "max" && @op != "max_by" && (!@found || compare(key, @min_key) < 0)
      @min_key = key
      @min_value = value
    if @op != "min" && @op != "min_by" && (!@found || compare(key, @max_key) > 0)
      @max_key = key
      @max_value = value
    @found = true

  # Merge runs of cached [key, entry] pairs. A sort_by block runs once
  # per entry and equal keys retain their original order.
  -> sorted
    desc = @op == "max" || @op == "max_by"
    n = @out.size
    buffer = Array.new(n, nil)
    width = 1
    while width < n
      start = 0
      while start < n
        mid = start + width
        mid = n if mid > n
        stop_at = mid + width
        stop_at = n if stop_at > n
        i = start
        j = mid
        k = start
        while k < stop_at
          left = j == stop_at
          if i < mid && j < stop_at
            c = compare(@out[i][0], @out[j][0])
            left = desc ? c >= 0 : c <= 0
          if left
            buffer[k] = @out[i]
            i += 1
          else
            buffer[k] = @out[j]
            j += 1
          k += 1
        start = stop_at
      tmp = @out
      @out = buffer
      buffer = tmp
      width *= 2
    n = @limit if @limit != nil && @limit < n
    @out.slice(0, n).map ->(pair) pair[1]

  -> finish
    case @op
    when "reverse_each"
      i = @out.size
      while i > 0
        i -= 1
        invoke([@out[i]])
      return @source
    when "first" then return @limit == nil ? nil : @out
    when "find", "detect"
      return nil if @args.size == 0 || @args[0] == nil
      return @vm.call_method(@args[0], "call", [], RB_EMPTY_KW, nil, @env)
    when "find_index" then return nil
    when "count" then return @n
    when "all?", "none?" then return true
    when "include?", "member?", "any?" then return false
    when "one?" then return @found
    when "group_by", "tally", "to_h" then return @hash
    when "inject", "reduce" then return @acc
    when "sum" then return @acc.is_a?(Float) ? @acc + @error : @acc
    when "minmax", "minmax_by" then return [@min_value, @max_value]
    when "min", "min_by" then return @limit == nil ? @min_value : sorted()
    when "max", "max_by" then return @limit == nil ? @max_value : sorted()
    when "sort", "sort_by" then return sorted()
    @out
