# Ruby uses MT19937. Keep the state as unsigned 32-bit words. Masking after
# each product also makes the recurrence independent of host integer width.
RB_MT_MASK = 0xffffffff

# Distribution and rejection sampling work with either the seeded MT
# generator or a guest-supplied stream of bytes.
+ RbRandomSource
  -> word

  -> real(inclusive = false)
    a = word()
    b = word()
    if inclusive
      # High 64 bits of ((a << 32) | b) * (2**53 + 1).
      return (a * ~2097152.0 + ((b + (a >> 21)) >> 11)) / ~9007199254740992.0
    ((a >> 5) * ~67108864.0 + (b >> 6)) / ~9007199254740992.0

  # Draw an integer in [0, bound). Reject a too-large prefix immediately
  # so subsequent calls consume the same words as Ruby for large bounds.
  -> below(bound)
    return 0 if bound == 1
    limit = bound - 1
    bits = limit.bit_length
    top = ((bits - 1) / 32) * 32
    mask = (1 << (bits - top)) - 1
    while true
      shift = top
      x = word() & mask
      while x <= (limit >> shift)
        return x if shift == 0
        shift -= 32
        x = (x << 32) | word()

+ RbFormatterSource < RbRandomSource
  -> new(@vm, @receiver, @env)

  -> word
    str = @vm.call_method(@receiver, "bytes", [4], RB_EMPTY_KW, nil, @env)
    if !str.is_a?(RbString) || str.data.size != 4
      @vm.raise_exc("RangeError", "random data source must return the requested number of bytes")
    bytes = str.data
    bytes.byte_at(0) | (bytes.byte_at(1) << 8) | (bytes.byte_at(2) << 16) | (bytes.byte_at(3) << 24)

+ RbRandomState < RbRandomSource
  ro :seed
  rw :words, :index

  -> new(@seed, @words = nil, @index = 624)
    if @words == nil
      @words = []
      n = @seed.abs
      if n <= RB_MT_MASK
        init_word(n)
      else
        key = []
        while n > 0
          key.push(n & RB_MT_MASK)
          n = n >> 32
        # A leading one guards the zeros at the top of a multiword seed.
        key.pop() if key.last == 1
        init_word(19650218)
        mix(key)

  -> copy
    RbRandomState.new(@seed, @words.dup(), @index)

  -> init_word(x)
    @words.push(x)
    i = 1
    while i < 624
      x = (1812433253 * (x ^ (x >> 30)) + i) & RB_MT_MASK
      @words.push(x)
      i += 1

  -> mix(key)
    i = 1
    j = 0
    left = key.size > 624 ? key.size : 624
    while left > -623
      prev = @words[i - 1]
      factor = left > 0 ? 1664525 : 1566083941
      x = @words[i] ^ ((prev ^ (prev >> 30)) * factor)
      if left > 0
        x += key[j] + j
        j = (j + 1) % key.size
      else
        x -= i
      @words[i] = x & RB_MT_MASK
      i += 1
      if i == 624
        @words[0] = @words[623]
        i = 1
      left -= 1

    @words[0] = 0x80000000

  -> twist
    i = 0
    while i < 624
      x = (@words[i] & 0x80000000) | (@words[(i + 1) % 624] & 0x7fffffff)
      @words[i] = @words[(i + 397) % 624] ^ (x >> 1) ^ ((x & 1) == 0 ? 0 : 0x9908b0df)
      i += 1
    @index = 0

  -> word
    twist() if @index == 624
    x = @words[@index]
    @index += 1
    x = x ^ (x >> 11)
    x = x ^ ((x << 7) & 0x9d2c5680)
    x = x ^ ((x << 15) & 0xefc60000)
    x ^ (x >> 18)

  -> state
    i = @words.size
    value = 0
    while i > 0
      i -= 1
      value = (value << 32) | @words[i]
    value

+ RbRandomMethods
  -> new(@vm, @klass)
    @default = nil
    formatter = RbModule.new("Random::Formatter")
    @klass.constants["Formatter"] = formatter
    @klass.includes.push(formatter)
    @vm.singleton_class_of(@klass).includes.push(formatter)
    fn = ->(receiver, args, kw, blk)
      source = RbFormatterSource.new(@vm, receiver, @vm.top_env)
      number(source, args, "random_number", false, @vm.top_env)
    "rand random_number".split(" ").each ->(name)
      formatter.methods[name] = RbMethod.new(name, [[:splat, nil]], nil, nil, formatter, fn)
      register_class(name)
    "initialize seed state rand random_number bytes == marshal_dump marshal_load".split(" ").each ->(name) register(name)

  -> register_class(name)
    owner = @vm.singleton_class_of(@klass)
    fn = ->(receiver, args, kw, blk)
      dispatch(receiver, name, args, @vm.top_env)
    owner.methods[name] = RbMethod.new(name, [[:splat, nil]], nil, nil, owner, fn)

  -> register(name)
    fn = ->(receiver, args, kw, blk)
      dispatch(receiver, name, args, @vm.top_env)
    @klass.methods[name] = RbMethod.new(name, [], nil, nil, @klass, fn)

  -> new_seed
    seed = 0
    Random.bytes(16).each ->(byte) seed = (seed << 8) | byte
    seed

  -> default
    @default = RbRandomState.new(new_seed()) if @default == nil
    @default

  -> bytes(state, count)
    @vm.raise_exc("ArgumentError", "negative string size") if count < 0
    buf = u8[count]
    i = 0
    if state == nil
      Random.bytes(count).each ->(byte)
        buf[i] = byte
        i += 1
    else
      x = 0
      while i < count
        x = state.word() if (i & 3) == 0
        buf[i] = x & 255
        x = x >> 8
        i += 1
    RbString.new(ccall("w_string_from_byte_array", buf), RB_ENC_BINARY)

  -> invalid(kernel)
    return nil if kernel
    @vm.raise_exc("ArgumentError", "invalid argument")

  -> from_range(rng, range, kernel, env)
    lo = range.lo
    hi = range.hi
    return invalid(kernel) if lo == nil || hi == nil
    span = @vm.eval_binop("-", hi, lo, env)
    if span.is_a?(Float)
      return invalid(kernel) if span < ~0.0 || (range.excl && span == ~0.0)
      offset = span == ~0.0 ? ~0.0 : rng.real(!range.excl) * span
      return @vm.eval_binop("+", lo, offset, env)
    bound = @vm.rb_to_int(span, env) + (range.excl ? 0 : 1)
    return invalid(kernel) if bound <= 0
    @vm.eval_binop("+", lo, rng.below(bound), env)

  -> dispatch(recv, name, args, env)
    if name == "marshal_load"
      payload = args[0]
      if !payload.is_a?(Array) || payload.size < 1 || payload.size > 3 || !payload[0].is_a?(Integer)
        @vm.raise_exc("ArgumentError", "wrong dump data")
      left = payload.size > 1 ? @vm.rb_to_int(payload[1], env) : 1
      seed = payload.size > 2 ? @vm.rb_to_int(payload[2], env) : 0
      @vm.raise_exc("ArgumentError", "wrong value") if left < 1 || left > 624
      @vm.check_ivar_write(recv)
      state = payload[0]
      words = []
      624.times ->
        words.push(state & RB_MT_MASK)
        state = state >> 32
      recv.random_state = RbRandomState.new(seed, words, 625 - left)
      return recv
    required = name == "==" || name == "bytes" || name == "urandom"
    optional = name == "rand" || name == "random_number" || name == "initialize" || name == "srand"
    if args.size > 1 || (required && args.size != 1) || (!required && !optional && args.size > 0)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    if name == "initialize" || name == "srand"
      seed = args.size == 0 ? new_seed() : @vm.rb_to_int(args[0], env)
      if name == "initialize"
        recv.random_state = RbRandomState.new(seed)
        return recv
      old = default().seed
      @default = RbRandomState.new(seed)
      return old
    return new_seed() if name == "new_seed"
    return bytes(nil, @vm.rb_to_long(args[0], env)) if name == "urandom"
    rng = recv == nil || recv == @klass ? default() : recv.random_state
    if name == "=="
      other = args[0]
      return false if !other.is_a?(RbObject) || other.klass != recv.klass
      b = other.random_state
      return b != nil && rng.seed == b.seed && rng.index == b.index && rng.words == b.words
    return [rng.state(), 625 - rng.index, rng.seed] if name == "marshal_dump"
    return rng.seed if name == "seed"
    return rng.state() if name == "state"
    return bytes(rng, @vm.rb_to_long(args[0], env)) if name == "bytes"
    number(rng, args, name, recv == nil, env)

  -> number(rng, args, name, kernel, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    return rng.real() if args.size == 0
    arg = args[0]
    return from_range(rng, arg, kernel, env) if arg.is_a?(RbRange)
    return rng.real() if kernel && arg == nil
    if !kernel && arg.is_a?(Float)
      return rng.real() if name == "random_number" && arg <= ~0.0
      return invalid(kernel) if arg <= ~0.0
      @vm.raise_exc("FloatDomainError", "Numerical argument is out of domain") if arg != arg || arg == raw_bits_to_f64(RB_FLOAT_INF_RANK)
      return rng.real() * arg
    if name == "random_number" && !arg.is_a?(Integer) && !@vm.has_builtin_method?(arg, "to_int") && @vm.lookup_method_on(arg, "to_int") == nil
      return invalid(false)
    n = @vm.rb_to_int(arg, env)
    n = n.abs if kernel
    return rng.real() if n <= 0 && (kernel || name == "random_number")
    return invalid(kernel) if n <= 0
    rng.below(n)

  -> draw(generator, width, env)
    return default().below(width) if generator == @klass
    v = @vm.call_method(generator, "rand", [width], RB_EMPTY_KW, nil, env)
    index = @vm.rb_to_int(v, env)
    @vm.raise_exc("RangeError", "random number too small") if index < 0
    @vm.raise_exc("RangeError", "random number too big") if index >= width
    index

  -> array(source, op, args, kw, env)
    generator = kw.has_key?("random") ? kw["random"] : @klass
    len = source.size
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > (op == "sample" ? 1 : 0)
    kw.each ->(k, v) @vm.raise_exc("ArgumentError", "unknown keyword: :" + k) if k != "random"
    if op != "sample"
      out = op == "shuffle!" ? source : source.dup()
      @vm.check_array_mutable(out)
      n = len
      while n > 0
        idx = draw(generator, n, env)
        @vm.raise_exc("RuntimeError", "modified during shuffle") if out.size != len
        n -= 1
        @vm.detach_shared_array(out) if op == "shuffle!"
        tmp = out[n]
        out[n] = out[idx]
        out[idx] = tmp
      return out
    if args.size == 0
      return nil if len == 0
      return source[len == 1 ? 0 : draw(generator, len, env)]
    count = @vm.rb_to_long(args[0], env)
    @vm.raise_exc("ArgumentError", "negative sample number") if count < 0
    count = len if count > len
    chosen = []
    i = 0
    if count <= 10
      # For short draws Ruby ranks the remaining elements in original order.
      sorted = []
      while i < count
        index = draw(generator, len - i, env)
        j = 0
        while j < sorted.size && sorted[j] <= index
          index += 1
          j += 1
        sorted.insert(j, index)
        chosen.push(source[index])
        i += 1
    else
      # Sparse partial Fisher-Yates. Only keep indices moved into the tail.
      moved = {}
      while i < count
        j = i + draw(generator, len - i, env)
        chosen.push(source[moved.has_key?(j) ? moved[j] : j])
        moved[j] = moved.has_key?(i) ? moved[i] : i
        i += 1
    chosen
