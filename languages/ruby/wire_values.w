# A loop-private array or hash can keep its last operands instead of
# allocating on every trip. Slot zero records whether it ran at all.
# Materialize once, including on an exit through a failed guard.
+ RbWireLiteral
  ro :base, :count, :local, :table, :reads

  -> new(@base, @count, @table)
    @reads = 0

  # Follow only dominating integer constants within this basic block.
  -> key(ops, targets, first, pc, reg)
    while pc > first
      return nil if targets.has_key?(pc)
      pc -= 1
      op = ops[pc]
      return nil if op == nil || op.target >= 0
      if op.dst == reg
        return nil if op.kind != :literal || rb_wire_type(op.literal) != :i64
        return op.literal
    nil

  -> lower(ops, targets, region, locals, at, tmp)
    first = region.first
    stop = region.stop
    return false if region.exits.size > 0 || @count > 16 || tmp < locals || at + 2 >= stop
    test = ops[stop - 1]
    return false if test == nil || test.target <= first || test.target > at
    body = test.target
    entry = ops[body - 1]
    return false if entry == nil || entry.kind != :jump || entry.target != stop - 1
    store = ops[at + 1]
    return false if store == nil || store.kind != :mov || store.left != tmp || store.dst >= locals
    return false if targets.has_key?(at + 1)
    @local = store.dst
    return false if @local >= @base && @local < @base + @count
    positions = {}
    if @table
      i = 0
      while i < @count
        k = key(ops, targets, first, at, @base + i)
        return false if k == nil
        positions[k] = i + 1
        i += 2
    # No callbacks, other allocations, aliases or writes to this local.
    # A conditional construction is safe only if no instruction in the
    # loop reads it. Delay all changes to the plan until proven safe.
    edits = {}
    conditional = false
    live = false
    pc = first
    while pc < stop
      if pc == at
        pc += 2
        live = true
        next
      op = ops[pc]
      return false if op == nil || op.kind == :array || op.dst == @local
      if live
        return false if op.reads?(tmp)
        live = false if op.dst == tmp
        return false if live && op.target >= 0 && pc != stop - 1
      if op.target >= 0 && pc != stop - 1
        return false if pc < body - 1 || op.target <= pc
        conditional = true if pc >= body && pc < at
      if op.reads?(@local)
        return false if pc <= at || conditional || op.right == @local
        if op.kind == :size
          edits[pc] = RbWireOp.new(:literal, op.dst, -1, -1, @table ? positions.size : @count)
        elsif op.kind == :get
          k = key(ops, targets, first, pc, op.right)
          return false if k == nil
          if @table
            index = positions[k]
          else
            index = k < 0 ? k + @count : k
            index = nil if index < 0 || index >= @count
          if index == nil
            edits[pc] = RbWireOp.new(:literal, op.dst, -1, -1, nil)
          else
            edits[pc] = RbWireOp.new(:saved_item, op.dst, -1, -1, index)
        else
          return false
      elsif op.kind == :get || op.kind == :size
        return false
      pc += 1
    @reads = edits.size
    ops[at] = RbWireOp.new(:capture, tmp)
    edits.keys.each ->(pc) ops[pc] = edits[pc]
    true

  -> materialize(vm, state)
    if @table
      result = RbHash.new(vm)
      result.insert_pairs(state, 1, @count)
      return result
    result = []
    i = 0
    while i < @count
      result.push(state[i + 1])
      i += 1
    result

# Values that cannot be observed between visits to the same bytecode.
# This analysis runs after specialization, only for callback-free loops.
# Ordinary exits and failing guards both return through the same wrapper.
+ RbWireLoopValues
  ro :creation, :local, :append, :memo, :keyed, :observed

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
      return nil if !invariant?(append.left) || !invariant?(append.right)
      # Lengths can observe growth without reading the bytes. Queries
      # through other locals might see an alias or an unrelated string.
      if texts > 1
        mode = :bytes
        pc = @body
        while pc < @stop
          op = @ops[pc]
          if op.kind == :text && op != append
            return nil if op.left != append.left
            case op.literal.name
            when "length", "size" then mode = :characters
            when "bytesize", "empty?" then nil
            else
              return nil
          pc += 1
        @observed = mode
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
