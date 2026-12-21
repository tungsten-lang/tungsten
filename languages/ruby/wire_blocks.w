# Both helpers are linked into the host runtime. The generated caller
# reaches them directly, without a callback into the Ruby VM.
fn rb_wire_views_address(copy) (i64) i64
  ll <<~IR
    %views = icmp eq i64 %copy, 0
    %fn = select i1 %views, ptr @w_array_fill_views, ptr @w_array_copy_range
    %address = ptrtoint ptr %fn to i64
    ret i64 %address
  IR

# Straight-line blocks use WIRE values directly. A forward branch needs
# slots for live registers and a type check at each join. A register with
# conflicting incoming types is unusable until the bytecode redefines it.
+ RbWireBlockFrame
  ro :types, :branched

  -> new(@wf, code, argument)
    bc = code ## RbBytecode
    @types = Array.new(bc.frame_size, nil)
    @regs = Array.new(bc.frame_size, nil)
    @branched = false
    words = bc.instructions ## i64[]
    pc = 0
    while pc < bc.nops
      kind = words[pc * 4]
      # JLE_IMM was added after the original jump range in vm.w.
      if (kind >= RB_OP_JMP && kind <= RB_OP_JLT_IMM) || kind == RB_OP_JLE_IMM
        @branched = true
        @entries = {}
        @incoming = {}
        break
      pc += 1
    put(0, :int, argument) if bc.arity == 1

  -> put(reg, ty, value)
    @types[reg] = ty
    return nil if ty != :int && ty != :bool
    if @branched
      @regs[reg] = @wf.new_slot(:i64) if @regs[reg] == nil
      @wf.emit_store_slot(@regs[reg], value)
    else
      @regs[reg] = value

  -> get(reg)
    return nil if @types[reg] != :int && @types[reg] != :bool
    @branched ? @wf.emit_load_slot(@regs[reg]) : @regs[reg]

  -> truth(reg)
    return get(reg) if @types[reg] == :bool
    return nil if @types[reg] == nil
    # In particular, zero is truthy in Ruby.
    @wf.emit_const_i64(@types[reg] == :absent ? 0 : 1)

  -> merge(pc)
    types = @incoming[pc]
    if types == nil
      @incoming[pc] = @types.copy(0, @types.size)
    else
      i = 0
      while i < types.size
        types[i] = nil if types[i] != @types[i]
        i += 1

  -> enter(pc)
    return true if !@branched
    dest = @entries[pc]
    if dest != nil
      if @types != nil
        merge(pc)
        @wf.emit_br(dest)
      @types = @incoming[pc]
      @wf.set_block(dest)
    @types != nil

  -> jump(pc, op, test, limit)
    target = op.target
    return false if !@branched || target <= pc || target >= limit
    merge(target)
    dest = @entries[target]
    if dest == nil
      dest = @wf.new_block("jump" + @wf.blocks.size.to_s)
      @entries[target] = dest
    if op.kind == :jump
      @wf.emit_br(dest)
      @types = nil
    else
      return false if test == nil
      fall = @wf.new_block("fall" + @wf.blocks.size.to_s)
      @wf.emit_cond_br(test, op.invert ? fall : dest, op.invert ? dest : fall)
      @wf.set_block(fall)
    true

# Straight-line appends of fresh duplicates. Track register provenance
# through moves. Each dup must be consumed exactly once, in order, by an
# append to the same captured array. Nothing else may escape or call Ruby.
+ RbWireCopyPlan
  ro :output, :sources, :writer

  -> new(@output, @sources, @writer)
    nil

  -> .scan(code)
    bc = code ## RbBytecode
    return nil if !bc.profile_sends || bc.nops > 48 || bc.frame_size > 32 || bc.needs_scope
    words = bc.instructions ## i64[]
    regs = Array.new(bc.frame_size, nil)
    regs[0] = :item if bc.arity == 1
    output = nil
    writer = nil
    sources = []
    pending = nil
    pc = 0
    while pc < bc.nops
      op = words[4 * pc]
      a = words[4 * pc + 1]
      b = words[4 * pc + 2]
      c = words[4 * pc + 3]
      case op
      when RB_OP_RET
        return nil if pc + 1 != bc.nops || pending != nil || sources.size == 0
        return RbWireCopyPlan.new(output, sources, writer)
      when RB_OP_ENV_GET
        regs[a] = bc.names[b]
      when RB_OP_MOV
        regs[a] = regs[b]
      when RB_OP_SEND, RB_OP_SHL
        name = op == RB_OP_SHL ? "<<" : bc.names[c]
        if name == "dup"
          return nil if pending != nil || bc.aux[pc][1] != 0 || regs[b] == nil || regs[b].is_a?(Integer)
          pending = regs[b]
          regs[a] = sources.size
        else
          return nil if !(name in ("<<" "push" "append")) || pending == nil || !regs[b].is_a?(String)
          return nil if op == RB_OP_SEND && bc.aux[pc][1] != 1
          value = op == RB_OP_SHL ? c : bc.aux[pc][0]
          return nil if regs[value] != sources.size || (writer != nil && (writer != name || output != regs[b]))
          output = regs[b]
          writer = name
          sources.push(pending)
          pending = nil
          regs[a] = output
      else
        return nil
      pc += 1
    nil

# Cache names and guarded bytecode identities, never a Proc, its binding
# or an output array. Check the actual receiver again on every entry.
+ RbWireBlockPlan
  ro :captures, :writes, :callable, :relay, :inner, :helper, :arguments
  ro :output, :writer, :single, :branched, :source, :rows, :column
  rw :address, :array_address, :work

  -> new(@captures, @writes, @callable, @relay, @output, @writer, @source, @rows, @column)
    @work = 0
    @single = @writer == nil && @captures.size == 1

  # Find a candidate binding. The compiler also requires this exact
  # receiver type on every path reaching the write or Proc call.
  -> .receiver(bc, pc, reg)
    words = bc.instructions ## i64[]
    while pc > 0
      pc -= 1
      if words[4 * pc] == RB_OP_ENV_GET && words[4 * pc + 1] == reg
        return bc.names[words[4 * pc + 2]]
    nil

  -> .scan(code)
    bc = code ## RbBytecode
    return nil if bc.arity > 1 || bc.nops > 48 || bc.frame_size > 32
    words = bc.instructions ## i64[]
    names = []
    source = nil
    column = nil
    reads = false
    writes = {}
    relay = false
    callable = nil
    writer = nil
    output = nil
    pc = 0
    while pc < bc.nops
      op = words[4 * pc]
      a = words[4 * pc + 1]
      b = words[4 * pc + 2]
      if op == RB_OP_ENV_SET || op == RB_OP_ENV_GET
        name = bc.names[b]
        names.push(name) if !names.include?(name)
        writes[name] = true if op == RB_OP_ENV_SET
      elsif op == RB_OP_IDX_GET && pc == 1 && bc.arity == 1 && words[0] == RB_OP_ENV_GET &&
            words[1] == b && words[7] == 0 && bc.nops >= 5 && words[8] == RB_OP_INT && words[10] >= 0
        # rows[i][constant] = expression. The compiler verifies that
        # these exact row and index values reach the single store.
        column = words[10]
      elsif op == RB_OP_IDX_GET || op == RB_OP_SIZE
        reads = true
      elsif op == RB_OP_SEND && bc.names[words[4 * pc + 3]] == "dup"
        return nil if bc.aux[pc][1] != 0
        receiver = RbWireBlockPlan.receiver(bc, pc, b)
        return nil if receiver == nil || (source != nil && source != receiver)
        source = receiver
      elsif op == RB_OP_YIELD
        return nil if relay || callable != nil
        relay = true
      elsif op == RB_OP_SEND || op == RB_OP_SHL || op == RB_OP_IDX_SET
        name = op == RB_OP_SEND ? bc.names[words[4 * pc + 3]] : (op == RB_OP_SHL ? "<<" : "[]=")
        # Only IDX_SET has both operands of an indexed assignment.
        return nil if op == RB_OP_SEND && (bc.aux[pc][1] != 1 || name == "[]=")
        receiver = RbWireBlockPlan.receiver(bc, pc, op == RB_OP_IDX_SET ? a : b)
        receiver = bc.names[words[2]] if column != nil && op == RB_OP_IDX_SET
        return nil if receiver == nil
        if name == "call"
          return nil if relay || callable != nil
          callable = receiver
        else
          # One forward-only write site bounds the private buffer to
          # at most one append per iteration, even with nested branches.
          return nil if writer != nil || !(name in ("<<" "push" "append" "[]="))
          writer = name
          output = receiver
      elsif op == RB_OP_CALL_SELF
        return nil
      pc += 1
    return nil if writer == nil && writes.size == 0
    return nil if output != nil && (output == callable || writes.has_key?(output))
    return nil if callable != nil && writes.has_key?(callable)
    return nil if column != nil && (reads || writer != "[]=" || relay || callable != nil)
    return nil if !reads && (source != nil || bc.arity != 1)
    return nil if reads && (relay || callable != nil || writer != nil || writes.has_key?(source))
    captures = []
    names.each ->(name) captures.push(name) if name != callable && name != output && name != source
    return nil if captures.size > 8
    RbWireBlockPlan.new(captures, writes, callable, relay, output, writer, source, reads && source == nil, column)

  -> install(compiler, inner)
    @inner = inner
    @helper = compiler.helper
    @arguments = compiler.arguments
    @branched = compiler.branched

# A block batch has no Ruby-visible stores until every operation succeeds.
# Keep captures in WIRE slots, including across control flow joins.
+ RbWireBlockCompiler < RbWireCompiler
  ro :helper, :arguments, :branched

  -> new(@outer, @inner, @plan)
    @helper = nil
    @branched = false
    @captures = {}

  -> write_array(index, value)
    count = @wf.emit_load_slot(@cursor)
    if index == nil
      index = count
    else
      negative = @wf.emit_cmp(:icmp_i64, :slt, index, @wf.emit_const_i64(0))
      index = @wf.emit_sel(:select_i64, negative, @wf.emit_bin(:add_i64, index, @length), index, :i64)
      guard(@wf.emit_cmp(:icmp_i64, :ult, index, @length))
    @wf.emit_ta_set(@output, index, box_int(value), 64)
    @wf.emit_store_slot(@cursor, @wf.emit_bin(:add_i64, count, @wf.emit_const_i64(1)))

  -> expression(code, argument, outer)
    bc = code ## RbBytecode
    return nil if bc.nops > 48 || bc.frame_size > 32 || (bc.arity != 1 && (!outer || @plan.source == nil))
    words = bc.instructions ## i64[]
    frame = RbWireBlockFrame.new(@wf, bc, argument)
    @branched = true if frame.branched
    return nil if outer && @plan.column != nil && frame.branched
    if outer && (@plan.rows || @plan.source != nil)
      return nil if frame.branched
      # Array tokens have no numeric register. They can only be moved
      # or read. ENV_SET, arithmetic and indexed stores reject them.
      frame.put(0, :row, nil) if @plan.rows
    pc = 0
    while pc < bc.nops
      return nil if !frame.enter(pc)
      types = frame.types
      kind = words[4 * pc]
      a = words[4 * pc + 1]
      b = words[4 * pc + 2]
      c = words[4 * pc + 3]
      case kind
      when RB_OP_RET
        return nil if pc + 1 != bc.nops
        # times and each discard the block result. A missing else
        # arm can return nil even when every live capture is numeric.
        return argument if outer
        return types[a] == :int ? frame.get(a) : nil
      when RB_OP_ENV_GET
        return nil if !outer
        name = bc.names[b]
        if name == @plan.source
          frame.put(a, :source, nil)
        elsif name == @plan.output
          frame.put(a, :output, nil)
        elsif name == @plan.callable
          frame.put(a, :proc, nil)
        else
          return nil if @captures[name] == nil
          frame.put(a, :int, @wf.emit_load_slot(@captures[name]))
      when RB_OP_ENV_SET
        return nil if !outer || types[a] != :int || @captures[bc.names[b]] == nil
        @wf.emit_store_slot(@captures[bc.names[b]], frame.get(a))
      when RB_OP_IDX_GET, RB_OP_SIZE
        if outer && @plan.column != nil && pc == 1 && types[b] == :output
          frame.put(a, :row_dest, nil)
          pc += 1
          next
        return nil if !outer || !(types[b] in (:row :source))
        row = types[b] == :row ? argument : 3
        if kind == RB_OP_SIZE
          frame.put(a, :int, @wf.emit_arr_len(row))
        else
          return nil if types[c] != :int
          pos = checked_index(row, frame.get(c))
          frame.put(a, :int, int_value(@wf.emit_ta_get(@wf.emit_arr_ptr(row, 64), pos, 64)))
      when RB_OP_IDX_SET
        return nil if !outer || types[c] != :int
        if @plan.column != nil
          return nil if types[a] != :row_dest || types[b] != :column
          if @private_row != nil
            @wf.emit_ta_set(@private_row, @wf.emit_const_i64(@plan.column), box_int(frame.get(c)), 64)
          else
            write_array(nil, frame.get(c))
        else
          return nil if types[a] != :output || types[b] != :int
          write_array(frame.get(b), frame.get(c))
      when RB_OP_SHL, RB_OP_SEND, RB_OP_YIELD
        return nil if !outer
        if kind == RB_OP_SEND && bc.names[c] == "dup"
          return nil if types[b] != :source || bc.aux[pc][1] != 0
          frame.put(a, :source, nil)
          pc += 1
          next
        if kind == RB_OP_YIELD
          return nil if c != 1
          src = b
        else
          src = kind == RB_OP_SHL ? c : bc.aux[pc][0]
        return nil if types[src] != :int
        if kind == RB_OP_SHL || (kind == RB_OP_SEND && bc.names[c] != "call")
          return nil if types[b] != :output
          write_array(nil, frame.get(src))
          frame.put(a, :output, nil)
        else
          return nil if @inner == nil || (kind == RB_OP_SEND && types[b] != :proc)
          value = expression(@inner, frame.get(src), false)
          return nil if value == nil
          frame.put(a, :int, value)
      when RB_OP_CALL_SELF
        # Never hoist a call across a branch, including in a nested body.
        return nil if outer || @inner == nil || @helper != nil || @branched || @plan.writer != nil
        argc = bc.aux[pc]
        return nil if argc > pc
        @helper = bc.names[b]
        @arguments = []
        i = 0
        while i < argc
          at = 4 * (pc - argc + i)
          return nil if words[at] != RB_OP_INT || words[at + 1] != c + i
          @arguments.push(words[at + 2])
          i += 1
        frame.put(a, :int, 3)
      when RB_OP_INT, RB_OP_BOOL
        if outer && @plan.column != nil && pc == 2
          frame.put(a, :column, nil)
        else
          frame.put(a, kind == RB_OP_INT ? :int : :bool, @wf.emit_const_i64(b))
      when RB_OP_NIL
        frame.put(a, :absent, nil)
      when RB_OP_MOV
        frame.put(a, types[b], frame.get(b))
      when RB_OP_NEG
        return nil if types[b] != :int
        frame.put(a, :int, checked(@wf.emit_bin(:sub_i64, @wf.emit_const_i64(0), frame.get(b))))
      when RB_OP_NOT
        return nil if !(types[b] in (:int :bool :absent))
        truth = frame.truth(b)
        frame.put(a, :bool, @wf.emit_bin(:xor_i64, truth, @wf.emit_const_i64(1)))
      else
        op = RbWireOp.decode(bc, pc)
        return nil if op == nil
        if op.kind == :test || op.kind == :jump
          test = op.kind == :test ? frame.truth(op.left) : nil
          return nil if !frame.jump(pc, op, test, bc.nops)
        else
          comparison = op.kind in (:lt :le :gt :ge :eq :ne)
          return nil if !comparison && !(op.kind in (:add :sub :mul :div :mod :band :bor :bxor))
          return nil if types[op.left] != :int || (op.right >= 0 && types[op.right] != :int)
          rhs = op.right < 0 ? @wf.emit_const_i64(op.literal) : frame.get(op.right)
          value = binary(op, frame.get(op.left), rhs, false)
          if op.target >= 0
            return nil if !frame.jump(pc, op, value, bc.nops)
          else
            frame.put(a, comparison ? :bool : :int, value)
      pc += 1
    nil

  # Compile the producer and consumer as one WIRE function. Arguments are
  # the private result array, pinned owners, repetition count and length of
  # the written prefix. Never expose any of the rows before all guards pass.
  -> lower_copies(width, seed, seed_owner, update)
    wire_register_jit_sym("ruby_wire_views", rb_wire_views_address(0))
    @wf = WireFunc.new("ruby_copy_loop", ["rows", "owners", "count", "changes"],
                       [:i64, :i64, :i64, :i64], [0, 0, 0, 0], :i64, :raw)
    @miss = block()
    zero = @wf.emit_const_i64(0)
    one = @wf.emit_const_i64(1)
    stride = @wf.emit_const_i64(width)
    owners = @wf.emit_arr_ptr(1, 64)
    rows = @wf.emit_arr_ptr(0, 64)
    initial = @wf.emit_const_i64(seed)
    if seed_owner != nil
      input = @wf.emit_ta_get(owners, @wf.emit_const_i64(seed_owner), 64)
      pos = checked_index(input, initial)
      initial = int_value(@wf.emit_ta_get(@wf.emit_arr_ptr(input, 64), pos, 64))
    sum = @wf.new_slot(:i64)
    @wf.emit_store_slot(sum, initial)
    @captures[@plan.captures[0]] = sum
    index = @wf.new_slot(:i64)
    if update != nil
      # Only one source and a straight-line, unconditional column store
      # qualify. Allocate the written prefix privately from the start.
      wire_register_jit_sym("ruby_wire_range", rb_wire_views_address(1))
      owner = @wf.emit_ta_get(owners, zero, 64)
      length = @wf.emit_arr_len(owner)
      column = @wf.emit_const_i64(update.block_plan.column)
      guard(@wf.emit_cmp(:icmp_i64, :ult, column, length))
      write = block()
      share = block()
      read = block()
      @wf.emit_store_slot(index, zero)
      @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :sgt, 3, zero), write, share)
      @wf.set_block(write)
      i = @wf.emit_load_slot(index)
      args = [owner, box_int(zero), box_int(length), @wf.emit_const_i64(2)]
      row = @wf.emit_call_c("ruby_wire_range", args, :i64)
      @wf.emit_ta_set(rows, i, row, 64)
      @private_row = @wf.emit_arr_ptr(row, 64)
      reduction = @plan
      @plan = update.block_plan
      return nil if expression(update, i, true) == nil
      @plan = reduction
      @private_row = nil
      following = @wf.emit_bin(:add_i64, i, one)
      @wf.emit_store_slot(index, following)
      finished = block()
      @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :slt, following, 3), write, finished)
      @wf.set_block(finished)
      @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :eq, 3, 2), read, share)
      @wf.set_block(share)
    if width == 0
      # One copy per input. The VM checked each owner before entry.
      @wf.emit_store_slot(index, zero)
      copy = block()
      copied = block()
      @wf.emit_br(copy)
      @wf.set_block(copy)
      i = @wf.emit_load_slot(index)
      owner = @wf.emit_ta_get(owners, i, 64)
      made = @wf.emit_call_c("ruby_wire_views", [owner, 0, i, one, one], :i64)
      guard(@wf.emit_cmp(:icmp_i64, :eq, made, one))
      following = @wf.emit_bin(:add_i64, i, one)
      @wf.emit_store_slot(index, following)
      @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :slt, following, @wf.emit_arr_len(0)), copy, copied)
      @wf.set_block(copied)
    j = 0
    while j < width
      offset = @wf.emit_const_i64(j)
      owner = @wf.emit_ta_get(owners, offset, 64)
      start = update == nil ? offset : 3
      count = update == nil ? 2 : @wf.emit_bin(:sub_i64, 2, 3)
      made = @wf.emit_call_c("ruby_wire_views", [owner, 0, start, stride, count], :i64)
      guard(@wf.emit_cmp(:icmp_i64, :eq, made, count))
      j += 1
    if update != nil
      @wf.emit_br(read)
      @wf.set_block(read)
    # All rows were allocated here, so they have no subclass or singleton
    # methods. Element type, bounds and arithmetic guards still apply.
    limit = @wf.emit_arr_len(0)
    @wf.emit_store_slot(index, zero)
    body = block()
    done = block()
    @wf.emit_br(body)
    @wf.set_block(body)
    i = @wf.emit_load_slot(index)
    item = @wf.emit_ta_get(rows, i, 64)
    return nil if expression(@outer, item, true) == nil
    following = @wf.emit_bin(:add_i64, i, one)
    @wf.emit_store_slot(index, following)
    @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :slt, following, limit), body, done)
    @wf.set_block(done)
    @wf.emit_ret(box_int(@wf.emit_load_slot(sum)))
    @wf.set_block(@miss)
    @wf.emit_ret(zero)
    @wf

  -> lower(array)
    mapping = array && @plan == nil
    scalar = !array && @plan == nil
    args = scalar ? ["arg"] : ["start", "limit", "state", "aux"]
    @wf = WireFunc.new("ruby_block", args, Array.new(args.size, :i64), Array.new(args.size, 0), :i64, :raw)
    @miss = block()
    if scalar
      result = expression(@outer, 0, false)
      return nil if result == nil
      @wf.emit_ret(box_int(result))
    else
      one = @wf.emit_const_i64(1)
      index = @wf.new_slot(:i64)
      data = @wf.emit_arr_ptr(0, 64) if array
      @wf.emit_store_slot(index, array ? @wf.emit_const_i64(0) : 0)
      if mapping
        output = @wf.emit_arr_ptr(2, 64)
      else
        # One accumulator uses the raw argument and return registers.
        # Additional captures share a private boxed input/output array.
        state = @wf.emit_arr_ptr(2, 64) if !@plan.single && @plan.captures.size > 0
        j = 0
        while j < @plan.captures.size
          name = @plan.captures[j]
          slot = @wf.new_slot(:i64)
          @captures[name] = slot
          initial = @plan.single ? 2 : int_value(@wf.emit_ta_get(state, @wf.emit_const_i64(j), 64))
          @wf.emit_store_slot(slot, initial)
          j += 1
        if @plan.writer != nil
          @output = @wf.emit_arr_ptr(3, 64)
          @length = @wf.emit_arr_len(3) if @plan.writer == "[]=" && @plan.column == nil
          @cursor = @wf.new_slot(:i64)
          @wf.emit_store_slot(@cursor, @wf.emit_const_i64(0))
      body = block()
      done = block()
      @wf.emit_br(body)
      @wf.set_block(body)
      i = @wf.emit_load_slot(index)
      item = i
      if array
        raw = @wf.emit_ta_get(data, i, 64)
        if !mapping && @plan.rows
          # Check the WValue tag before touching a nested header. Only
          # normal (non-BigArray) boxed arrays have this slot layout.
          tag = @wf.emit_bin(:lshr_i64, raw, @wf.emit_const_i64(48))
          guard(@wf.emit_cmp(:icmp_i64, :eq, tag, @wf.emit_const_i64(65524)))
          guard(@wf.emit_cmp(:icmp_i64, :ne, raw, 3))
          header = @wf.emit_bin(:and_i64, raw, @wf.emit_const_i64(281474976710640))
          layout = @wf.emit_bin(:and_i64, hash_word(header, 0), @wf.emit_const_i64(0xff10))
          guard(@wf.emit_cmp(:icmp_i64, :eq, layout, @wf.emit_const_i64(0x4100)))
          item = raw
        else
          item = int_value(raw)
      value = expression(@outer, item, !mapping)
      return nil if value == nil
      @wf.emit_ta_set(output, i, box_int(value), 64) if mapping
      following = @wf.emit_bin(:add_i64, i, one)
      @wf.emit_store_slot(index, following)
      @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :slt, following, 1), body, done)
      @wf.set_block(done)
      if mapping
        @wf.emit_ret(one)
      elsif @plan.single
        @wf.emit_ret(box_int(@wf.emit_load_slot(@captures[@plan.captures[0]])))
      else
        j = 0
        while j < @plan.captures.size
          name = @plan.captures[j]
          if @plan.writes.has_key?(name)
            @wf.emit_ta_set(state, @wf.emit_const_i64(j), box_int(@wf.emit_load_slot(@captures[name])), 64)
          j += 1
        @wf.emit_ret(box_int(@cursor == nil ? one : @wf.emit_load_slot(@cursor)))
    @wf.set_block(@miss)
    @wf.emit_ret(@wf.emit_const_i64(0))
    @wf

# A method and its literal block share a single native loop. The input
# prefix is private to the call. Only a successful return publishes it.
+ RbWireYieldPlan
  ro :body, :indexes, :names, :writes, :returns_nil
  rw :address

  -> new(code, @body)
    @indexes = {}
    @names = []
    @writes = {}
    @body.outer_names.each ->(name, present)
      if present
        @indexes[name] = @names.size
        @names.push(name)
    # A while statement in tail position normally returns nil. A break
    # jumping straight to RET, or an earlier return, can supply a value.
    bc = code ## RbBytecode
    words = bc.instructions ## i64[]
    last = bc.nops - 1
    @returns_nil = last > 0 && words[4 * last] == RB_OP_RET && words[4 * (last - 1)] == RB_OP_NIL &&
                   words[4 * (last - 1) + 1] == words[4 * last + 1]
    if @returns_nil
      pc = 0
      while pc < last
        op = RbWireOp.decode(bc, pc)
        if op != nil && (op.kind == :ret || op.target == last)
          @returns_nil = false
          break
        pc += 1

  -> lower(vm, code, args)
    return nil if @names.size > 8 || code.nops > 128 || @body.nops > 48
    types = Array.new(@names.size, :i64)
    i = 0
    while i < args.size
      types.push(rb_wire_type(args[i]))
      i += 1
    compiler = RbWireCompiler.new(vm, code, types, nil, nil, 0, nil, self)
    wf = compiler.lower()
    compiler.register_args ? wf : nil

  -> run(env, args)
    inputs = args
    if @names.size > 0
      inputs = []
      i = 0
      while i < @names.size
        inputs.push(env.get(@names[i]))
        i += 1
      i = 0
      while i < args.size
        inputs.push(args[i])
        i += 1
    return nil if inputs.size > 0 && raw_load_u8(rb_array_key(inputs) & -16, 1) != 65
    result = wvalue_from_bits(cinder_raw_call2(@address, wvalue_bits(inputs) ## i64, 0))
    return nil if result == nil
    if @writes.size > 0
      @writes.each ->(index, _) env.set(@names[index], inputs[index])
    @returns_nil ? :nil_value : result
