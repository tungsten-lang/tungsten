# Enumerable trait
#
# Include in classes that implement each(block) to get map, select, reduce, etc.
# Most iterators yield one value. Hash keeps its established two-argument
# `(key, value)` each contract and overrides the two internal adapter methods
# below; public combinator bodies still have one source of truth in this trait.

trait Enumerable
  # Hot combinators select one storage shape once per call: ordinary
  # single-yield iterator (0), integer-indexed sequence (1), or pair-yielding
  # iterator (2). The public algorithms remain here in the trait.
  -> __enumerable_iteration_mode
    0

  -> __enumerable_yields_pair?
    false

  # Normalize the storage iterator to a two-slot internal callback. This
  # wrapper is intentionally arity-correct: forwarding a two-parameter
  # closure directly to Array#each would call it through the one-argument C
  # closure ABI. Hot combinators below use branch-specific direct iterators;
  # the adapter remains the safe generic path for the rest of the trait.
  -> __enumerable_each(block)
    each -> (item)
      block.call(item, nil)

  # Iterate until the internal callback returns false.  This is the one
  # cancellation protocol used by predicate/prefix combinators: true means
  # "keep going", false means "the answer is final".  A unique per-call object
  # is raised as a private control signal, then caught by identity here.  Using
  # the ordinary exception unwind is deliberate: an arbitrary user-defined
  # `each` may have `ensure` cleanup that must run when iteration stops.  A
  # block-level non-local return is cheaper, but currently jumps past ensure
  # frames in intervening methods.  Indexed and pair-yielding stores retain
  # their direct iteration shapes and avoid the generic two-slot adapter.
  #
  # This stays private by convention: public `each` still returns exactly what
  # its implementing collection returned before this protocol existed.
  -> __enumerable_each_until(block)
    mode = __enumerable_iteration_mode
    # Indexed stores own their loop here, so they can stop with an ordinary
    # return and pay neither a signal allocation nor an exception-frame push.
    if mode == 1
      i = 0
      n = self.size
      while i < n
        if !block.call(self[i], nil)
          return false
        i++
      return true

    stop = EnumerableStopSignal.new
    completed = true
    begin
      if mode == 2
        self.each -> (first, second)
          if !block.call(first, second)
            raise stop
      else
        self.each -> (item)
          if !block.call(item, nil)
            raise stop
    rescue signal
      if signal == stop
        completed = false
      else
        raise signal
    completed

  -> to_a() []
    pairs = __enumerable_yields_pair?
    consumer = -> (first, second)
      if pairs
        out.push([first, second])
      else
        out.push(first)

    __enumerable_each(consumer)
  # @todo initialize size and type of array
  # &[$size]
  -> map(&block) []
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        out.push block(first, second)
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        out.push block(self[i])
        i++
    else
      self.each -> (item)
        out.push block(item)
  # @todo initialize type of array
  # &[]
  -> select(&block) []
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        if block(first, second)
          out.push([first, second])
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        if block(item)
          out.push(item)
        i++
    else
      self.each -> (item)
        if block(item)
          out.push(item)
  # @todo initialize type of array
  # &[]
  -> reject(&block) []
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        if !block(first, second)
          out.push([first, second])
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        if !block(item)
          out.push(item)
        i++
    else
      self.each -> (item)
        if !block(item)
          out.push(item)
  # @todo initialize type of array
  -> find(&block)
    mode = __enumerable_iteration_mode
    if mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        if block(item)
          return item
        i++
      return nil
    pairs = __enumerable_yields_pair?
    found = nil
    consumer = -> (first, second)
      if pairs
        if block(first, second)
          found = [first, second]
          false
        else
          true
      elsif block(first)
        found = first
        false
      else
        true
    __enumerable_each_until(consumer)
    found

  -> detect(&block)
    find(block)

  # Pair-yielding collections pass their canonical `[first, second]` entry as
  # reduce's item so the accumulator + item callback remains a two-arg call.
  -> reduce(init, &block)
    acc = init
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        acc = block(acc, [first, second])
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        acc = block(acc, self[i])
        i++
    else
      self.each -> (item)
        acc = block(acc, item)
    acc

  -> all?/&
    pairs = __enumerable_yields_pair?
    answer = true
    consumer = -> (first, second)
      if pairs
        answer = &(first, second)
      else
        answer = &(first)
      answer
    __enumerable_each_until(consumer)
    answer

  -> any?
    pairs = __enumerable_yields_pair?
    answer = false
    consumer = -> (first, second)
      answer = pairs || first
      !answer
    __enumerable_each_until(consumer)
    answer

  -> any?/&
    pairs = __enumerable_yields_pair?
    answer = false
    consumer = -> (first, second)
      if pairs
        answer = &(first, second)
      else
        answer = &(first)
      !answer
    __enumerable_each_until(consumer)
    answer

  -> none?
    !any?

  -> none?/&
    pairs = __enumerable_yields_pair?
    answer = true
    consumer = -> (first, second)
      if pairs
        answer = !&(first, second)
      else
        answer = !&(first)
      answer
    __enumerable_each_until(consumer)
    answer

  -> count() 0
    consumer = -> (first, second)
      acc++

    __enumerable_each(consumer)
  -> count/& 0
    pairs = __enumerable_yields_pair?
    consumer = -> (first, second)
      matched = false
      if pairs
        matched = &(first, second)
      else
        matched = &(first)
      acc++ if matched

    __enumerable_each(consumer)
  -> sum() 0
    pairs = __enumerable_yields_pair?
    consumer = -> (first, second)
      if pairs
        acc += [first, second]
      else
        acc += first

    __enumerable_each(consumer)
  -> sum(init) init
    pairs = __enumerable_yields_pair?
    consumer = -> (first, second)
      if pairs
        acc += [first, second]
      else
        acc += first

    __enumerable_each(consumer)
  -> min() nil
    pairs = __enumerable_yields_pair?
    consumer = -> (first, second)
      item = first
      if pairs
        item = [first, second]
      out = item if out == nil || item < out

    __enumerable_each(consumer)
  -> max() nil
    pairs = __enumerable_yields_pair?
    consumer = -> (first, second)
      item = first
      if pairs
        item = [first, second]
      out = item if out == nil || item > out

    __enumerable_each(consumer)
  -> minmax
    [min, max]

  # Element for which the block returns the smallest / largest value. The key
  # block runs once per element; comparison is on the keys via `<` / `>`. A
  # `seen` flag (not `best == nil`) so an enumerable containing nil elements
  # still compares correctly. Returns nil when empty.
  -> min_by(&block)
    best = nil
    best_key = nil
    seen = false
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        k = block(first, second)
        if !seen || k < best_key
          best = [first, second]
          best_key = k
          seen = true
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        k = block(item)
        if !seen || k < best_key
          best = item
          best_key = k
          seen = true
        i++
    else
      self.each -> (item)
        k = block(item)
        if !seen || k < best_key
          best = item
          best_key = k
          seen = true
    best

  -> max_by(&block)
    best = nil
    best_key = nil
    seen = false
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        k = block(first, second)
        if !seen || k > best_key
          best = [first, second]
          best_key = k
          seen = true
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        k = block(item)
        if !seen || k > best_key
          best = item
          best_key = k
          seen = true
        i++
    else
      self.each -> (item)
        k = block(item)
        if !seen || k > best_key
          best = item
          best_key = k
          seen = true
    best

  # [element with the smallest key, element with the largest key], computed in
  # a single pass (Ruby Enumerable#minmax_by). Empty enumerable -> [nil, nil].
  -> minmax_by(&block)
    lo = nil
    hi = nil
    lo_key = nil
    hi_key = nil
    seen = false
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        k = block(first, second)
        it = [first, second]
        if !seen || k < lo_key
          lo = it
          lo_key = k
        if !seen || k > hi_key
          hi = it
          hi_key = k
        seen = true
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        k = block(item)
        if !seen || k < lo_key
          lo = item
          lo_key = k
        if !seen || k > hi_key
          hi = item
          hi_key = k
        seen = true
        i++
    else
      self.each -> (item)
        k = block(item)
        if !seen || k < lo_key
          lo = item
          lo_key = k
        if !seen || k > hi_key
          hi = item
          hi_key = k
        seen = true
    [lo, hi]

  # Sort ascending by the key each element maps to under the block. Decorate
  # each element as [key, index, item], sort by the natural (lexicographic)
  # order of those triples, then undecorate. The key block runs once per
  # element (O(n)), not once per comparison. The index makes it STABLE (equal
  # keys keep input order) and guarantees the item itself is never compared,
  # so elements need no ordering of their own — only the keys must be
  # comparable. Relies on Array#<=> / w_value_compare ordering arrays by
  # content (the [key, index, …] prefix).
  -> sort_by(&block)
    mode = __enumerable_iteration_mode
    if mode == 1
      n = self.size
      if n == 0
        return []
      k0 = block(self[0])
      if n == 1
        return [self[0]]
      if n <= 65536 && type(k0) == "Int" && k0 >= -2147483648 && k0 <= 2147483647
        packed = Array.new(n)
        packed[0] = (k0 << 16) + 0
        all_small_int = true
        i = 1
        while i < n
          ki = block(self[i])
          if type(ki) == "Int" && ki >= -2147483648 && ki <= 2147483647
            packed[i] = (ki << 16) + i
            i += 1
          else
            all_small_int = false
            break
        if all_small_int
          sorted_packed = packed.sort
          out = Array.new(n)
          j = 0
          while j < n
            out[j] = self[sorted_packed[j] & 65535]
            j += 1
          return out
        decorated = Array.new(n)
        j = 0
        while j < i
          orig_k = packed[j] >> 16
          decorated[j] = [orig_k, j, self[j]]
          j += 1
        decorated[i] = [ki, i, self[i]]
        i += 1
        while i < n
          decorated[i] = [block(self[i]), i, self[i]]
          i += 1
        sorted = decorated.sort
        out = Array.new(n)
        j = 0
        while j < n
          out[j] = sorted[j][2]
          j += 1
        return out
      decorated = Array.new(n)
      decorated[0] = [k0, 0, self[0]]
      i = 1
      while i < n
        decorated[i] = [block(self[i]), i, self[i]]
        i += 1
      sorted = decorated.sort
      out = Array.new(n)
      j = 0
      while j < n
        out[j] = sorted[j][2]
        j += 1
      return out
    decorated = []
    idx = 0
    if mode == 2
      self.each -> (first, second)
        decorated.push([block(first, second), idx, [first, second]])
        idx = idx + 1
    else
      self.each -> (item)
        decorated.push([block(item), idx, item])
        idx = idx + 1
    sorted = decorated.sort
    out = []
    sorted.each -> (triple)
      out.push(triple[2])
    out

  -> first
    pairs = __enumerable_yields_pair?
    out = nil
    consumer = -> (first, second)
      if pairs
        out = [first, second]
      else
        out = first
      false
    __enumerable_each_until(consumer)
    out

  -> include?(value)
    pairs = __enumerable_yields_pair?
    found = false
    consumer = -> (first, second)
      if pairs
        if value.class_name == "Array" && value.size == 2
          found = (
            first == value[0] && second == value[1])
      else
        found = first == value
      !found
    __enumerable_each_until(consumer)
    found

  -> flat_map(&block) []
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        sub = block(first, second)
        if type(sub) == "Array"
          sub.__enumerable_append_to(out)
        else
          out.push(sub)
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        sub = block(self[i])
        if type(sub) == "Array"
          sub.__enumerable_append_to(out)
        else
          out.push(sub)
        i++
    else
      self.each -> (item)
        sub = block(item)
        if type(sub) == "Array"
          sub.__enumerable_append_to(out)
        else
          out.push(sub)
  # A pair-yielding collection uses `[first, second]` as the item so index
  # remains the callback's second argument.
  -> each_with_index(&block)
    mode = __enumerable_iteration_mode
    if mode == 2
      i = 0
      self.each -> (first, second)
        block([first, second], i)
        i++
    elsif mode == 1
      i = 0 ## i64
      n = self.size ## i64
      while i < n
        block(self[i], i)
        i++
    else
      i = 0
      self.each -> (item)
        block(item, i)
        i++
    self
  -> map_with_index(&block) []
    mode = __enumerable_iteration_mode
    if mode == 2
      i = 0
      self.each -> (first, second)
        out.push(block([first, second], i))
        i++
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        out.push(block(self[i], i))
        i++
    else
      i = 0
      self.each -> (item)
        out.push(block(item, i))
        i++
  -> join(sep = "") ""
    pairs = __enumerable_yields_pair?
    first_item = true
    consumer = -> (first, second)
      if first_item
        first_item = false
      else
        out += sep
      if pairs
        out += [first, second].to_s
      else
        out += first.to_s

    __enumerable_each(consumer)
  # @todo initialize size and type of array
  -> take(n) []
    return out if n <= 0
    pairs = __enumerable_yields_pair?
    i = 0
    consumer = -> (first, second)
      if pairs
        out.push([first, second])
      else
        out.push(first)
      i++
      i < n

    __enumerable_each_until(consumer)
  # @todo initialize size and type of array
  -> drop(n) []
    pairs = __enumerable_yields_pair?
    i = 0
    consumer = -> (first, second)
      if i >= n
        if pairs
          out.push([first, second])
        else
          out.push(first)
      i++

    __enumerable_each(consumer)

  # Prefix of elements for which the block holds; stops collecting at the
  # first element that fails (the `taking` latch mirrors Ruby's take_while).
  -> take_while(&block) []
    mode = __enumerable_iteration_mode
    if mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        if block(item)
          out.push(item)
          i++
        else
          return out
      return out
    pairs = __enumerable_yields_pair?
    consumer = -> (first, second)
      item = first
      if pairs
        item = [first, second]
      if block(item)
        out.push(item)
        true
      else
        false

    __enumerable_each_until(consumer)

  # Suffix of elements from the first one that fails the block onward. Drops
  # while the block holds, then keeps everything (Ruby drop_while).
  -> drop_while(&block) []
    mode = __enumerable_iteration_mode
    if mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        if !block(item)
          while i < n
            out.push(self[i])
            i++
          return out
        i++
      return out
    pairs = __enumerable_yields_pair?
    dropping = true
    consumer = -> (first, second)
      item = first
      if pairs
        item = [first, second]
      if !dropping
        out.push(item)
      elsif !block(item)
        dropping = false
        out.push(item)

    __enumerable_each(consumer)

  # Call block(element, memo) for each element and return memo — the standard
  # accumulate-into-a-mutable-object fold (Ruby each_with_object).
  -> each_with_object(memo, &block)
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        block([first, second], memo)
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        block(self[i], memo)
        i++
    else
      self.each -> (item)
        block(item, memo)
    memo

  # Map, then keep only truthy results, in a single pass (Ruby filter_map).
  # A block result of nil or false is dropped; everything else (incl. 0, "",
  # []) is kept, matching Tungsten's nil/false-only falsiness.
  -> filter_map(&block) []
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        fm_r = block([first, second])
        if fm_r
          out.push(fm_r)
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        fm_r = block(self[i])
        if fm_r
          out.push(fm_r)
        i++
    else
      self.each -> (item)
        fm_r = block(item)
        if fm_r
          out.push(fm_r)

  -> empty?
    found = false
    consumer = -> (first, second)
      found = true
      false
    __enumerable_each_until(consumer)
    !found

  -> sort
    to_a.sort

  -> uniq() []
    pairs = __enumerable_yields_pair?
    seen = {}
    consumer = -> (first, second)
      item = first
      if pairs
        item = [first, second]
      if !seen.has_key?(item)
        seen[item] = true
        out.push(item)

    __enumerable_each(consumer)

  # Like uniq, but two elements are duplicates when the block maps them to
  # the same key. Keeps the first element seen for each key (order-preserving).
  # The key block runs once per element; keys are compared via the seen hash.
  -> uniq_by(&block) []
    seen = {}
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        item = [first, second]
        k = block(item)
        if !seen.has_key?(k)
          seen[k] = true
          out.push(item)
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        k = block(item)
        if !seen.has_key?(k)
          seen[k] = true
          out.push(item)
        i++
    else
      self.each -> (item)
        k = block(item)
        if !seen.has_key?(k)
          seen[k] = true
          out.push(item)
  -> group_by(&block) groups={}
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        key = block(first, second)
        item = [first, second]
        bucket = groups[key]
        if bucket == nil
          bucket = []
          groups[key] = bucket
        bucket.push(item)
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        key = block(item)
        bucket = groups[key]
        if bucket == nil
          bucket = []
          groups[key] = bucket
        bucket.push(item)
        i++
    else
      self.each -> (item)
        key = block(item)
        bucket = groups[key]
        if bucket == nil
          bucket = []
          groups[key] = bucket
        bucket.push(item)
  # @todo initialize type of arrays
  -> partition(&block)
    mode = __enumerable_iteration_mode
    yes = []
    no  = []
    if mode == 2
      self.each -> (first, second)
        matched = block(first, second)
        item = [first, second]
        if matched
          yes.push(item)
        else
          no.push(item)
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        if block(item)
          yes.push(item)
        else
          no.push(item)
        i++
    else
      self.each -> (item)
        if block(item)
          yes.push(item)
        else
          no.push(item)
    [yes, no]

  -> zip/1 []
    if __enumerable_iteration_mode == 1
      b = @1.to_a
      na = self.size ## i64
      nb = b.size ## i64
      maxsize = na > nb ? na : nb
      if maxsize == 0
        return []
      res = Array.new(maxsize)
      i = 0
      while i < maxsize
        res[i] = [self[i], b[i]]
        i += 1
      return res
    a = to_a
    b = @1.to_a
    maxsize = [a.size, b.size].max
    (0...maxsize).each -> (i)
      out.push [a[i], b[i]]

  -> reverse() []
    arr = to_a
    i = arr.size - 1
    while i >= 0
      out.push arr[i]
      i--

  -> each_slice(n, &block)
    if __enumerable_iteration_mode == 1
      i = 0
      sz = self.size
      while i < sz
        block(self.copy(i, n))
        i += n
      return nil
    pairs = __enumerable_yields_pair?
    slice = []
    consumer = -> (first, second)
      if pairs
        slice.push([first, second])
      else
        slice.push(first)
      if slice.size == n
        block(slice)
        slice = []
    __enumerable_each(consumer)
    if slice.size > 0
      block(slice)

  -> each_cons(n, &block)
    if __enumerable_iteration_mode == 1
      i = 0
      stop = self.size - n
      while i <= stop
        block(self.copy(i, n))
        i += 1
      return nil
    pairs = __enumerable_yields_pair?
    buf = []
    consumer = -> (first, second)
      if pairs
        buf.push([first, second])
      else
        buf.push(first)
      if buf.size > n
        buf = buf.drop(1)
      if buf.size == n
        block(buf.to_a)

    __enumerable_each(consumer)
  -> tally() counts={}
    mode = __enumerable_iteration_mode
    if mode == 2
      self.each -> (first, second)
        item = [first, second]
        count = counts[item]
        if count == nil
          counts[item] = 1
        else
          counts[item] = count + 1
    elsif mode == 1
      i = 0
      n = self.size
      while i < n
        item = self[i]
        count = counts[item]
        if count == nil
          counts[item] = 1
        else
          counts[item] = count + 1
        i++
    else
      self.each -> (item)
        count = counts[item]
        if count == nil
          counts[item] = 1
        else
          counts[item] = count + 1

# Identity-bearing control token for Enumerable's private early-stop protocol.
# It is intentionally not in core/tungsten.w's autoload manifest: loading the
# Enumerable trait defines it as an implementation detail, and callers never
# receive an instance. Keep it after the trait so generated Core documentation
# identifies this file by its public declaration.
+ EnumerableStopSignal
