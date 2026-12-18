# Range boundary queries must work even when the interval has no first
# or last element. Only discrete membership and iteration require #succ.
+ RbRange
  ro :lo, :hi, :excl, :klass, :initialized
  rw :frozen

  -> new(@lo, @hi, @excl = false, @klass = nil, @initialized = true)
    @frozen = @initialized && (@klass == nil || @klass.name == "Range")

  -> copy_from(other)
    @lo = other.lo
    @hi = other.hi
    @excl = other.excl
    @initialized = other.initialized
    @frozen = other.frozen
    self

  -> to_s
    rb_to_s(@lo) + (@excl ? "..." : "..") + rb_to_s(@hi)

  -> inspect
    left = @lo == nil && @hi != nil ? "" : rb_inspect(@lo)
    right = @hi == nil && @lo != nil ? "" : rb_inspect(@hi)
    left + (@excl ? "..." : "..") + right

  -> equal_range?(other, strict, vm)
    return false if !other.is_a?(RbRange) || other.excl != @excl
    rb_value_equal?(@lo, other.lo, strict, nil, vm) && rb_value_equal?(@hi, other.hi, strict, nil, vm)

  -> ==(other)
    equal_range?(other, false, nil)

+ RbRangeMethods
  -> new(@vm)

  -> compare(a, b, env)
    if a.is_a?(RbObject) && a.time_value != nil
      return @vm.call_method(a, "<=>", [b], RB_EMPTY_KW, nil, env)
    if rb_step_number?(a) && b.is_a?(RbObject) && @vm.lookup_method_on(b, "coerce") != nil
      pair = @vm.call_method(b, "coerce", [a], RB_EMPTY_KW, nil, env)
      return @vm.rb_cmp_any(pair[0], pair[1], env)
    @vm.rb_cmp_any(a, b, env)

  -> ordered?(a, b, exclusive, env)
    return true if a == nil || b == nil
    c = compare(a, b, env)
    c != nil && (exclusive ? c < 0 : c <= 0)

  -> overlap?(range, other, env)
    if !other.is_a?(RbRange)
      @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(other).name + " (expected Range)")
    return false if !ordered?(range.lo, range.hi, range.excl, env) || !ordered?(other.lo, other.hi, other.excl, env)
    ordered?(range.lo, other.hi, other.excl, env) && ordered?(other.lo, range.hi, range.excl, env)

  -> cover?(range, v, env)
    lo = range.lo
    hi = range.hi
    if v.is_a?(RbRange)
      return false if (lo != nil && v.lo == nil) || (hi != nil && v.hi == nil)
      return false if !ordered?(lo, v.lo, false, env) || !ordered?(v.lo, v.hi, v.excl, env)
      return true if hi == nil
      return true if ordered?(v.hi, hi, range.excl && !v.excl, env)
      # An inclusive upper bound can also cover a larger exclusive end
      # when the final discrete member still lies inside this range.
      if !range.excl && v.excl && !v.hi.is_a?(Float)
        last = @vm.call_method(v, "max", [], RB_EMPTY_KW, nil, env)
        return last != nil && ordered?(last, hi, false, env)
      return false
    return lo == nil && hi == nil if v == nil
    ordered?(lo, v, false, env) && ordered?(v, hi, range.excl, env)

  -> linear?(value)
    return true if rb_step_number?(value)
    value.is_a?(RbObject) && (value.time_value != nil || @vm.lookup_method_on(value, "to_int") != nil)

  -> iterable(value)
    return if value.is_a?(Integer) || value.is_a?(RbString) || value.is_a?(RbSym)
    return if @vm.lookup_method_on(value, "succ") != nil
    @vm.raise_exc("TypeError", "can't iterate from " + @vm.class_of(value).name)

  -> size(range)
    iterable(range.lo)
    return nil if !range.lo.is_a?(Integer)
    return ~1.0 / ~0.0 if range.hi == nil
    return nil if !rb_step_number?(range.hi)
    RbProgression.new(range.lo, range.hi, 1, range.excl, "").length

  -> tick
    if @vm.max_steps > 0
      @vm.steps += 1
      @vm.raise_exc("RuntimeError", "step limit exceeded") if @vm.steps > @vm.max_steps

  # One traversal for #each, bounded #first, splats and #to_a. Stop on
  # the final inclusive value without calling its successor.
  -> walk(range, block, env, limit = nil)
    cur = range.lo
    last = range.hi
    output = []
    return output if limit == 0
    iterable(cur)
    text = cur.is_a?(RbString) || cur.is_a?(RbSym)
    single = false
    if text && last != nil
      finish = rb_to_s(last)
      single = rb_to_s(cur).size == 1 && finish.size == 1
    while true
      tick()
      if last != nil
        break if text && rb_to_s(cur).size > finish.size
        c = compare(cur, last, env)
        break if c == nil || c > 0 || (range.excl && c == 0)
      if block == nil
        output.push(cur)
        break if limit != nil && output.size >= limit
      else
        @vm.call_proc(block, [cur])
      break if last != nil && c == 0
      if cur.is_a?(Integer)
        cur += 1
      elsif single
        next_s = rb_byte_string(rb_to_s(cur).byte_at(0) + 1)
        cur = cur.is_a?(RbSym) ? RbSym.new(next_s) : RbString.new(next_s, cur.encoding)
      else
        cur = @vm.call_method(cur, "succ", [], RB_EMPTY_KW, nil, env)
    block == nil ? output : range

  -> array(range, env)
    if range.hi == nil || (range.hi.is_a?(Float) && range.hi == ~1.0 / ~0.0)
      @vm.raise_exc("RangeError", "cannot convert endless range to an array")
    if range.lo.is_a?(Integer) && range.hi.is_a?(Integer)
      n = size(range)
      @vm.raise_exc("RangeError", "range too large for to_a") if n > 2000000
      out = Array.new(n, nil)
      i = 0
      while i < n
        out[i] = range.lo + i
        i += 1
      return out
    walk(range, nil, env)

  -> reverse_each(range, block, env)
    if block == nil
      en = RbEnumerator.new(nil, range, "reverse_each")
      en.size_arg = ~1.0 / ~0.0 if range.lo == nil && range.hi.is_a?(Integer)
      return en
    iterable(nil) if range.hi == nil
    if range.hi.is_a?(Integer) && (range.lo == nil || range.lo.is_a?(Integer))
      i = range.hi - (range.excl ? 1 : 0)
      while range.lo == nil || i >= range.lo
        tick()
        @vm.call_proc(block, [i])
        i -= 1
    else
      values = array(range, env)
      while values.size > 0
        @vm.call_proc(block, [values.pop()])
    range

  -> ends(range, op, args, env)
    first = op == "first"
    if first && range.lo == nil
      @vm.raise_exc("RangeError", "cannot get the first element of beginless range")
    if !first && range.hi == nil
      @vm.raise_exc("RangeError", "cannot get the last element of endless range")
    return first ? range.lo : range.hi if args.size == 0
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    n = @vm.rb_to_long(args[0], env)
    @vm.raise_exc("ArgumentError", "negative array size") if n < 0
    return walk(range, nil, env, n) if first
    if range.lo.is_a?(Integer) && range.hi.is_a?(Integer)
      start = range.hi - n + (range.excl ? 0 : 1)
      start = range.lo if start < range.lo
      return array(RbRange.new(start, range.hi, range.excl), env)
    @vm.call_method(array(range, env), "last", [n], RB_EMPTY_KW, nil, env)

  -> extrema(range, op, args, block, env)
    lo = range.lo
    hi = range.hi
    if lo == nil && (op != "max" || block != nil)
      @vm.raise_exc("RangeError", "cannot get the minimum of beginless range")
    if hi == nil && (op != "min" || block != nil)
      @vm.raise_exc("RangeError", "cannot get the maximum of endless range")
    # Delegate block comparisons and non-numeric exclusive maxima to
    # Enumerable, which has to visit the actual elements.
    return [false, nil] if block != nil
    if args.size > 0
      return [true, ends(range, "first", args, env)] if op == "min"
      if op == "max" && lo.is_a?(Integer) && hi.is_a?(Integer)
        return [true, ends(range, "last", args, env).reverse()]
      return [false, nil]
    if !ordered?(lo, hi, range.excl, env)
      return [true, op == "minmax" ? [nil, nil] : nil]
    return [true, lo] if op == "min"
    if range.excl
      if hi.is_a?(Integer)
        if lo != nil && !lo.is_a?(Integer)
          @vm.raise_exc("TypeError", "cannot exclude end value with non Integer begin value")
        hi -= 1
      elsif rb_step_number?(hi)
        @vm.raise_exc("TypeError", "cannot exclude non Integer end value")
      else
        return [false, nil]
    [true, op == "max" ? hi : [lo, hi]]

  -> dispatch(range, name, args, kw, block, env)
    case name
    when "initialize"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 2 || args.size > 3
      @vm.raise_exc("FrozenError", "can't modify frozen Range") if range.frozen
      @vm.raise_exc("NameError", "initialize called twice") if range.initialized
      return [true, range.copy_from(@vm.make_range(args[0], args[1], args.size == 3 && rb_truthy?(args[2]), env, range.klass))]
    when "dup", "clone"
      copy = RbRange.new(range.lo, range.hi, range.excl, range.klass, range.initialized)
      copy.frozen = name == "clone" && (kw.has_key?("freeze") ? kw["freeze"] : range.frozen)
      return [true, copy]
    when "==", "eql?"
      return [true, range.equal_range?(args[0], name == "eql?", @vm)]
    when "step", "%" then return [true, @vm.step_sequence(range, args, kw, block, env, name)]
    when "begin" then return [true, range.lo]
    when "end" then return [true, range.hi]
    when "first", "last" then return [true, ends(range, name, args, env)]
    when "exclude_end?" then return [true, range.excl]
    when "include?", "member?", "cover?", "===", "overlap?"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, overlap?(range, args[0], env)] if name == "overlap?"
      if name == "include?" || name == "member?"
        lo = range.lo
        if !linear?(lo) && !linear?(range.hi) && lo != nil && range.hi != nil
          return [false, nil]
        return [true, false] if args[0].is_a?(RbRange)
      return [true, cover?(range, args[0], env)]
    when "size" then return [true, size(range)]
    when "count"
      if block == nil && args.size == 0
        return [true, ~1.0 / ~0.0] if range.lo == nil || range.hi == nil
        return [true, size(range)] if range.lo.is_a?(Integer) && range.hi.is_a?(Integer)
      return [false, nil]
    when "min", "max", "minmax" then return extrema(range, name, args, block, env)
    when "to_a", "entries" then return [true, array(range, env)]
    when "reverse_each" then return [true, reverse_each(range, block, env)]
    when "each"
      return [true, RbEnumerator.new(nil, range, name)] if block == nil
      return [true, walk(range, block, env)]
    else
      return [false, nil]
