# Common Array operations that work on Ruby values, including the guest
# method calls used by implicit conversions and equality.
+ RbArrayMethods
  -> new(@vm)
    @inspecting = {}

  -> arity(args, min, max)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < min || args.size > max

  -> replace(a, values)
    @vm.check_array_mutable(a)
    a.clear()
    values.each ->(v) a.push(v)
    a

  -> inspect(a, env)
    id = wvalue_bits(a) ## int
    return '[...]' if @inspecting.has_key?(id)
    @inspecting[id] = a
    begin
      parts = []
      i = 0
      while i < a.size
        parts.push(@vm.hash_inspect_item(a[i], env))
        i += 1
      '[' + parts.join(", ") + ']'
    ensure
      @inspecting.delete(id)

  -> assoc(a, op, key, env)
    field = op == "assoc" ? 0 : 1
    i = 0
    while i < a.size
      pair = a[i]
      pair = @vm.try_array(pair, env) if !pair.is_a?(Array)
      if pair.is_a?(Array) && pair.size > field && rb_truthy?(@vm.eval_binop("==", pair[field], key, env))
        return pair
      i += 1
    nil

  -> search(a, op, args, block, env)
    arity(args, op == "include?" ? 1 : 0, 1)
    if args.size == 0
      return RbEnumerator.new(nil, a, op) if block == nil
    elsif block != nil && op != "include?"
      @vm.builtin_warning("given block not used", env)
    reverse = op == "rindex"
    i = reverse ? a.size - 1 : 0
    while i >= 0 && i < a.size
      test = args.size == 0 ? @vm.call_proc(block, [a[i]]) : @vm.eval_binop("==", a[i], args[0], env)
      return op == "include?" ? true : i if rb_truthy?(test)
      i += reverse ? -1 : 1
      i = a.size - 1 if reverse && i >= a.size
    op == "include?" ? false : nil

  -> rotate(a, op, args, env)
    arity(args, 0, op.starts_with?("rotate") ? 1 : 0)
    if op.starts_with?("rotate")
      offset = args.size == 0 ? 1 : @vm.rb_to_long(args[0], env)
      offset = rb_int_mod(offset, a.size) if a.size > 0
      out = a.size == 0 ? [] : a.slice(offset, a.size - offset) + a.slice(0, offset)
    else
      out = a.reverse()
    op.ends_with?("!") ? replace(a, out) : out

  # A host slice followed by dup leaves a registered alias of the
  # source until collection. Copy the requested range directly so the
  # next Ruby dup can still transfer ownership of the source.
  -> copy_range(a, start, length)
    return a.slice(start, length).dup() if @vm.wire == nil
    ccall("w_array_copy_range", a, start, start + length, true)

  -> pop(a, op, args, env)
    arity(args, 0, 1)
    if args.size == 0
      return nil if a.size == 0
      return op == "pop" ? a.pop() : a.shift()
    n = @vm.rb_to_long(args[0], env)
    @vm.raise_exc("ArgumentError", "negative array size") if n < 0
    n = a.size if n > a.size
    start = op == "pop" ? a.size - n : 0
    vals = copy_range(a, start, n)
    if op == "pop"
      while n > 0
        a.pop()
        n -= 1
    else
      while n > 0
        a.shift()
        n -= 1
    vals

  -> sets(a, op, args, env)
    single = op == "-" || op == "|" || op == "&" || op == "intersect?"
    arity(args, 1, 1) if single
    union = op == "|" || op == "union"
    difference = op == "-" || op == "difference"
    return a.dup() if !union && args.size == 0
    result = []
    if union
      seen = RbHash.new(@vm)
      ([a] + args).each ->(values)
        @vm.rb_to_ary(values, env).each ->(v)
          if !seen.has_key?(v)
            seen.set(v, true)
            result.push(v)
      return result
    values = a
    i = 0
    while i < args.size
      other = @vm.rb_to_ary(args[i], env)
      members = RbHash.new(@vm)
      other.each ->(x) members.set(x, true)
      result = []
      j = 0
      while j < values.size
        v = values[j]
        if difference
          result.push(v) if !members.has_key?(v)
        elsif members.get(v) == true
          return true if op == "intersect?"
          members.set(v, false)
          result.push(v)
        j += 1
      values = result
      i += 1
    op == "intersect?" ? false : result

  -> filter(a, op, block)
    return RbEnumerator.new(nil, a, op) if block == nil
    @vm.check_array_mutable(a)
    reject = op == "delete_if" || op == "reject!"
    read = 0
    write = 0
    begin
      while read < a.size
        value = a[read]
        discard = rb_truthy?(@vm.call_proc(block, [value])) == reject
        if !discard
          if write != read && write < a.size
            # The block can dup the array after the entry guard.
            @vm.detach_shared_array(a)
            a[write] = value
          write += 1
        read += 1
    ensure
      if read != write
        @vm.check_array_mutable(a)
        tail = read < a.size ? copy_range(a, read, a.size - read) : []
        while a.size > write
          a.pop()
        tail.each ->(v) a.push(v)
    read == write && op.ends_with?("!") ? nil : a

  -> position(value, len, env)
    n = @vm.rb_to_long(value, env)
    n < 0 ? n + len : n

  -> bounds(range, len, env)
    start = range.lo == nil ? 0 : position(range.lo, len, env)
    stop = len
    if range.hi != nil
      stop = position(range.hi, len, env) + (range.excl ? 0 : 1)
    [start, stop > start ? stop - start : 0]

  -> checked_size(n)
    @vm.raise_exc("ArgumentError", "array size too big") if n >= (1 << 47) - 1
    n

  -> splice(a, start, length, values)
    checked_size(start + values.size)
    @vm.check_array_mutable(a)
    prefix = start < a.size ? a.slice(0, start) : a.dup()
    while prefix.size < start
      prefix.push(nil)
    stop = start + length
    suffix = stop < a.size ? a.slice(stop, a.size - stop) : []
    replace(a, prefix + values + suffix)

  -> set(a, args, env)
    arity(args, 2, 3)
    value = args.last
    key = args[0]
    if args.size == 2 && key.is_a?(RbRange)
      span = bounds(key, a.size, env)
      start = span[0]
      length = span[1]
      @vm.raise_exc("RangeError", key.inspect + " out of range") if start < 0
    else
      start = position(key, a.size, env)
      @vm.raise_exc("IndexError", "index too small") if start < 0
      if args.size == 2
        checked_size(start + 1)
        @vm.detach_shared_array(a) if !key.is_a?(Integer)
        while a.size <= start
          a.push(nil)
        a[start] = value
        return value
      length = @vm.rb_to_long(args[1], env)
      @vm.raise_exc("IndexError", "negative length") if length < 0
    values = @vm.try_array(value, env)
    splice(a, start, length, values == nil ? [value] : values)
    value

  -> insert(a, args, env)
    @vm.check_array_mutable(a)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
    return a if args.size == 1
    start = position(args[0], a.size + 1, env)
    @vm.raise_exc("IndexError", "index too small") if start < 0
    splice(a, start, 0, args.slice(1, args.size - 1))

  -> progression(a, seq, env)
    step = @vm.rb_to_long(seq.stride, env)
    @vm.raise_exc("ArgumentError", "step can't be 0") if step == 0
    n = a.size
    start = seq.start == nil ? (step > 0 ? 0 : n - 1) : position(seq.start, n, env)
    finish = step > 0 ? n - 1 : 0
    if seq.limit != nil
      finish = position(seq.limit, n, env)
      finish -= (step > 0 ? 1 : -1) if seq.exclude
    # Ruby validates the width of the whole interval before clamping the
    # endpoints when the step skips one or more elements.
    low = step > 0 ? start : finish
    high = step > 0 ? finish : start
    if step == 1 || step == -1
      return nil if low < 0 || low > n
    elsif low < 0 || low > n || high - low + 1 > n
      @vm.raise_exc("RangeError", seq.description + " out of range")
    finish = n - 1 if step > 0 && finish >= n
    start = n - 1 if step < 0 && start >= n
    out = []
    while start >= 0 && start < n && (step > 0 ? start <= finish : start >= finish)
      out.push(a[start])
      start += step
    out

  -> slice(a, args, remove, env)
    arity(args, 1, 2)
    @vm.check_array_mutable(a) if remove
    key = args[0]
    if args.size == 1 && key.is_a?(RbRange)
      span = bounds(key, a.size, env)
      start = span[0]
      length = span[1]
    elsif !remove && args.size == 1 && key.is_a?(RbEnumerator) && key.sequence != nil
      return progression(a, key.sequence, env)
    else
      start = position(key, a.size, env)
      if args.size == 1
        return nil if start < 0 || start >= a.size
        @vm.detach_shared_array(a) if remove
        return remove ? a.delete_at(start) : a[start]
      length = @vm.rb_to_long(args[1], env)
    return nil if length < 0 || start < 0 || start > a.size
    length = a.size - start if length > a.size - start
    values = copy_range(a, start, length)
    splice(a, start, length, []) if remove && length > 0
    values

  -> fill(a, args, block, env)
    base = block == nil ? 1 : 0
    arity(args, base, base + 2)
    @vm.check_array_mutable(a)
    arg = args.size == base ? nil : args[base]
    if arg.is_a?(RbRange) && args.size == base + 1
      span = bounds(arg, a.size, env)
      start = span[0]
      length = span[1]
      @vm.raise_exc("RangeError", arg.inspect + " out of range") if start < 0
    else
      start = arg == nil ? 0 : position(arg, a.size, env)
      start = 0 if start < 0
      len = args.size == base + 2 ? args[base + 1] : nil
      length = len == nil ? a.size - start : @vm.rb_to_long(len, env)
    return a if length < 0
    stop = checked_size(start + length)
    while a.size < stop
      a.push(nil)
    i = start
    while i < stop
      v = block == nil ? args[0] : @vm.call_proc(block, [i])
      break if i >= a.size
      @vm.check_array_mutable(a)
      a[i] = v
      i += 1
    a

  -> fetch(a, key, block, env, fallback = nil, provided = false)
    raw = @vm.rb_to_long(key, env)
    index = raw < 0 ? a.size + raw : raw
    return a[index] if index >= 0 && index < a.size
    return @vm.call_proc(block, [key]) if block != nil
    return fallback if provided
    @vm.raise_exc("IndexError", "index " + raw.to_s + " outside of array bounds: -" + a.size.to_s + "..." + a.size.to_s)

  -> values(a, op, args, block, env)
    out = []
    args.each ->(key)
      if op == "fetch_values"
        out.push(fetch(a, key, block, env))
      elsif key.is_a?(RbRange)
        span = bounds(key, a.size, env)
        i = span[0]
        @vm.raise_exc("RangeError", key.inspect + " out of range") if i < 0
        checked_size(out.size + span[1])
        while i < span[0] + span[1]
          out.push(i < a.size ? a[i] : nil)
          i += 1
      else
        pos = position(key, a.size, env)
        out.push(pos < 0 || pos >= a.size ? nil : a[pos])
    out

  -> compare(a, b, env, stack = nil)
    b = @vm.try_array(b, env)
    return nil if b == nil
    return 0 if wvalue_bits(a) == wvalue_bits(b)
    stack = [] if stack == nil
    i = 0
    while i < stack.size
      return 0 if wvalue_bits(stack[i][0]) == wvalue_bits(a) && wvalue_bits(stack[i][1]) == wvalue_bits(b)
      i += 1
    stack.push([a, b])
    i = 0
    while i < a.size && i < b.size
      x = a[i]
      y = b[i]
      if x.is_a?(Array)
        result = compare(x, y, env, stack)
      else
        result = @vm.rb_cmp_any(x, y, env)
      return result if result != 0
      i += 1
    stack.pop()
    a.size == b.size ? 0 : (a.size < b.size ? -1 : 1)

  -> product(a, args, block, env)
    columns = [a.dup()]
    args.each ->(arg) columns.push(@vm.rb_to_ary(arg, env).dup())
    total = 1
    columns.each ->(col) total *= col.size
    @vm.raise_exc("RangeError", "too big to product") if total > 0x7fffffffffffffff
    out = []
    indices = Array.new(columns.size, 0)
    while total > 0
      row = []
      i = 0
      while i < columns.size
        row.push(columns[i][indices[i]])
        i += 1
      if block == nil
        out.push(row)
      else
        @vm.call_proc(block, [row])
      while i > 0
        i -= 1
        indices[i] += 1
        break if indices[i] < columns[i].size
        indices[i] = 0
      total -= 1
    block == nil ? out : a

  -> tuple_length(n, name, args, env)
    arity(args, name == "permutation" ? 0 : 1, 1)
    return n if name == "permutation" && (args.size == 0 || args[0] == nil)
    @vm.rb_to_long(args[0], env)

  -> tuple_count(n, name, args, env)
    k = tuple_length(n, name, args, env)
    return 1 if k == 0
    return 0 if n == 0 || k < 0
    return rb_num_pow(n, k) if name == "repeated_permutation"
    n += k - 1 if name == "repeated_combination"
    return 0 if k > n
    ordered = name == "permutation"
    k = n - k if !ordered && k > n - k
    result = 1
    i = 0
    while i < k
      result *= n - i
      i += 1
      result = result / i if !ordered
    result

  # Backtrack over indices, never materializing the entire tuple space.
  # Distinct positions can hold equal objects. A snapshot makes mutation
  # of the original array inside a block independent of the traversal.
  -> tuples(a, name, args, block, env)
    return RbEnumerator.new(nil, a, name, args) if block == nil
    n = a.size
    k = tuple_length(n, name, args, env)
    repeated = name.starts_with?("repeated_")
    ordered = name.ends_with?("permutation")
    return a if k < 0 || (k > n && !repeated) || (k > 0 && n == 0)
    if k == 0
      @vm.call_proc(block, [[]])
      return a
    source = a.dup()
    indices = Array.new(k, 0)
    used = Array.new(n, false)
    depth = 0
    while depth >= 0
      index = indices[depth]
      if index >= n || (!ordered && !repeated && n - index < k - depth)
        depth -= 1
        if depth >= 0
          used[indices[depth]] = false
          indices[depth] += 1
      elsif ordered && !repeated && used[index]
        indices[depth] += 1
      elsif depth + 1 == k
        row = []
        indices.each ->(pos) row.push(source[pos])
        @vm.call_proc(block, [row])
        indices[depth] += 1
      else
        used[index] = true
        depth += 1
        indices[depth] = ordered ? 0 : index + (repeated ? 0 : 1)
    a
