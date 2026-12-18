# Values that cannot be observed between visits to the same bytecode.
# This analysis runs after specialization, only for callback-free loops.
# Ordinary exits and failing guards both return through the same wrapper.
+ RbWireLoopValues
  ro :creation, :local, :append, :memo, :keyed

  -> new(@ops, @region, @locals)
    @memo = {}
    @keyed = {}
    @writes = {}
    @first = @region.first
    @stop = @region.stop

  -> analyze
    return nil if @region.exits.size != 0
    @body = @ops[@stop - 1].target
    return nil if @body <= @first || @body >= @stop - 1
    entry = @ops[@body - 1]
    return nil if entry.kind != :jump || entry.target != @stop - 1
    producer = -1
    append = nil
    texts = 0
    pc = @first
    while pc < @stop
      ins = @ops[pc]
      # Only the final test may go backwards. The preheader cannot
      # jump into the body, and has no per-iteration work to eliminate.
      if ins.target >= 0 && pc != @stop - 1
        return nil if pc < @body - 1 || ins.target <= pc
      if ins.dst >= 0
        @writes[ins.dst] = @writes.has_key?(ins.dst) ? -1 : pc
      if ins.kind == :text || ins.kind == :construct
        return nil if pc < @body
        if ins.kind == :text
          texts += 1
          append = ins if ins.literal.name == "<<"
        if ins.kind == :construct || ins.literal.string_result?()
          return nil if producer >= 0
          producer = pc
      pc += 1
    if append != nil
      if texts == 1 && invariant?(append.left) && invariant?(append.right)
        @append = append
      return nil
    if producer >= 0
      ins = @ops[producer]
      if ins.kind == :construct
        @creation = ins if texts == 0 && private_local?(producer)
        return nil
      if invariant?(ins.left) && invariant?(ins.right) && private_local?(producer)
        @memo[producer] = true
    pc = @body
    while pc < @stop
      ins = @ops[pc]
      if ins.kind == :text && !ins.literal.string_result?()
        if invariant?(ins.left) || (@memo.has_key?(producer) && ins.left == @local)
          @memo[pc] = true
        elsif producer < 0 && ins.left < @locals
          # Local assignments may change the receiver, but no operation
          # here can create a new string, modify one or call Ruby.
          @keyed[pc] = true
      pc += 1

  -> invariant?(reg)
    reg < 0 || (reg < @locals && !@writes.has_key?(reg))

  # Accept an unconditional definition, either directly into a local
  # or through the bytecode compiler's temporary and immediate MOV.
  # That local cannot escape, feed the next constructor or have a use
  # before the definition. No guard can split the definition and MOV.
  -> private_local?(at)
    ins = @ops[at]
    object = ins.kind == :construct
    dst = ins.dst
    store = at
    if dst >= @locals
      copy = @ops[at + 1]
      return false if copy.left != dst
      direct = object && copy.kind == :reader
      return false if !direct && (copy.kind != :mov || copy.dst >= @locals)
      store += 1
      # A temporary isn't live across the back edge. Check all its
      # uses before the next definition, rejecting joins while live.
      pc = store + 1
      while copy.dst != dst && pc < @stop
        op = @ops[pc]
        return false if op.reads?(ins.dst)
        break if op.dst == ins.dst
        return false if op.target >= 0 && pc != @stop - 1
        pc += 1
      # A direct reader consumes the only reference without a guard.
      # In this case even the last object is unobservable on exit.
      return true if direct
      dst = copy.dst
    return false if @writes[dst] != store
    if object
      site = ins.literal
      return false if dst >= site.base && dst < site.base + site.argc
    pc = @first
    while pc < @stop
      op = @ops[pc]
      return false if pc >= @body && pc < store && op.target >= 0
      if op.reads?(dst)
        return false if pc <= store || op.right == dst
        if object
          return false if op.kind != :reader
        elsif op.kind == :mov && op.dst >= @locals
          # A folded literal append may leave an unused result copy.
          following = @ops[pc + 1]
          return false if following.dst != op.dst || following.reads?(op.dst)
        elsif op.kind != :text || op.literal.string_result?()
          return false
      pc += 1
    @local = dst
    true
