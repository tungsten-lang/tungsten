# A signed rank keeps adjacent binary64 values one step apart. Both
# encodings of zero have rank zero. Convert the unsigned IEEE magnitude
# to signed i64 before negation (the magnitude of infinity fits).
RB_FLOAT_INF_RANK = 0x7ff0000000000000

-> rb_float_index(x)
  return 0 if x == ~0.0
  bits = raw_f64_to_bits(x.abs) ## i64
  x < ~0.0 ? 0 - bits : bits

-> rb_float_at(index)
  return -raw_bits_to_f64(0 - index) if index < 0
  raw_bits_to_f64(index)

-> rb_adjacent_float(x, direction)
  return x if x != x
  index = rb_float_index(x)
  return x if index == direction * RB_FLOAT_INF_RANK
  return raw_bits_to_f64(1 << 63) if index == -1 && direction == 1
  rb_float_at(index + direction)

+ RbBinarySearch
  -> new(@vm, @source, @op, @block)
    @array = @source.is_a?(Array)
    @floats = false
    @answer = nil
    @exact = false

  -> run
    if @array
      lo = 0
      hi = @source.size - 1
    else
      lo = @source.lo
      hi = @source.hi
      @floats = lo.is_a?(Float) || hi.is_a?(Float)
      if @floats
        lo = lo == nil ? -RB_FLOAT_INF_RANK : rb_float_index(rb_to_f(lo))
        hi = hi == nil ? RB_FLOAT_INF_RANK : rb_float_index(rb_to_f(hi))
      elsif (lo != nil && !lo.is_a?(Integer)) || (hi != nil && !hi.is_a?(Integer)) || (lo == nil && hi == nil)
        boundary = lo == nil ? hi : lo
        @vm.raise_exc("TypeError", "can't do binary search for " + @vm.class_of(boundary).name)
      hi -= 1 if hi != nil && @source.excl
    return RbEnumerator.new(nil, @source, @op) if @block == nil
    # Exponential search establishes a finite bracket for one-sided
    # integer ranges. Float endpoints already have finite indices.
    if hi == nil
      step = 1
      while right?(lo + step)
        step *= 2
      hi = lo + step - 1
    elsif lo == nil
      step = 1
      while !right?(hi - step) && !@exact
        step *= 2
      lo = hi - step + 1
    while lo <= hi && !@exact
      mid = lo + (hi - lo) / 2
      if right?(mid)
        lo = mid + 1
      else
        hi = mid - 1
    @answer

  -> right?(index)
    value = index
    value = @source[index] if @array
    value = rb_float_at(index) if @floats
    test = @vm.call_proc(@block, [value])
    return true if test == false || test == nil
    if test != true
      if !rb_step_number?(test)
        @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(test).name + " (must be numeric, true, false or nil)")
      sign = rb_cmp(test, 0)
      @vm.raise_exc("ArgumentError", "comparison failed") if sign == nil
      return sign > 0 if sign != 0
      @exact = true
    @answer = @op == "bsearch_index" ? index : value
    false
