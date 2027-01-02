# Short ARM64 instruction sequences ending at a call, return or join. Select first,
# then assign physical registers working from the next ABI boundary. No
# bytes are emitted until all constraints, including the exit copies, fit.
use ./ll_opt
use ./a64

# One definition per instruction. Inputs are earlier definitions, including
# explicit live-ins and spill reloads. A preference never pins a shared slot.
+ A64MachineInst
  ro :op, :lhs, :rhs, :imm
  rw :reg, :last, :prefer, :remaining

  -> new(@op, @lhs, @rhs, @imm)
    @reg = -1
    @last = -1
    @prefer = -1
    @remaining = 0

  -> encode(a)
    op = @op
    return nil if op == :livein
    rd = @reg
    if op == :from_fp
      a.fmov_x_d(rd, @imm)
    elsif op == :reload
      a.ldr_x(rd, R_SP, @imm, R_X17)
    elsif op == :load
      a.ldr_x(rd, @lhs.reg, @imm)
    elsif op == :mov_imm
      a.mov_imm64(rd, @imm)
    elsif op == :mov
      a.mov_r(rd, @imm)
    else
      rn = @lhs.reg
      if op == :addi
        a.add_i(rd, rn, @imm)
      elsif op == :subi
        a.sub_i(rd, rn, @imm)
      elsif op == :sbfx
        a.sbfx_x(rd, rn, 0, @imm)
      elsif op == :ubfx
        a.ubfx_x(rd, rn, 0, @imm)
      elsif op == :lsli
        a.lsl_xi(rd, rn, @imm)
      elsif op == :lsri
        a.lsr_xi(rd, rn, @imm)
      elsif op == :asri
        a.asr_xi(rd, rn, @imm)
      else
        rm = @rhs.reg
        case op
          when :add
            a.add_r(rd, rn, rm, @imm & 63, @imm >> 6)
          when :sub
            a.sub_r(rd, rn, rm, @imm & 63, @imm >> 6)
          when :mul
            a.mul_x(rd, rn, rm)
          when :umulh
            a.umulh_x(rd, rn, rm)
          when :and
            a.and_r(rd, rn, rm, @imm & 63, @imm >> 6)
          when :orr
            a.orr_r(rd, rn, rm, @imm & 63, @imm >> 6)
          when :eor
            a.eor_r(rd, rn, rm, @imm & 63, @imm >> 6)
          else
            raise "unselected ARM64 machine instruction"
    nil

# Selected instructions and a constrained exit. A call reads x0..xN and
# kills the caller-saved GPRs. A return reads x0. The function emitter
# still owns the actual call relocation, frame teardown and return edge.
+ A64MachineRegion
  ro :code, :stop, :exit_op, :reads, :clobbers

  -> new(@fc)
    @code = []
    @values = {}
    @outputs = []
    @destinations = []
    @reads = 0
    @clobbers = 0
    @stop = -1

  -> append(op, lhs, rhs, imm)
    ins = A64MachineInst.new(op, lhs, rhs, imm)
    lhs.last = @code.size() if lhs != nil
    rhs.last = @code.size() if rhs != nil
    @code.push(ins)
    ins

  -> operand(kind, val)
    if kind == LLOP_IMM
      return append(:mov_imm, nil, nil, val)
    return nil if kind != LLOP_VAL
    prior = @values[val]
    if prior != nil
      prior.remaining -= 1 if prior.remaining > 0
      return prior
    slot = @fc.fn_ir.val_slot[val]
    return nil if slot == nil || slot < 0
    reg = @fc.slot_reg_g[slot]
    if reg == nil && @fc.word_regs != nil && @fc.word_regs[slot] != nil
      src = append(:from_fp, nil, nil, @fc.word_regs[slot])
    elsif reg == nil
      src = append(:reload, nil, nil, @fc.spill_offset(slot))
    else
      src = append(:livein, nil, nil, 0)
      src.reg = reg
    @values[val] = src
    src

  -> select_integer(ins)
    op = ins.op
    # Consume a single-use constant shift before allocating its output.
    # Keep the shifted register on the right for noncommutative SUB.
    if ins.k0 == LLOP_VAL && ins.k1 == LLOP_VAL && ins.v0 != ins.v1 && !@code.empty?() && op in (:add :sub :and :or :xor)
      shift = @code.last()
      if shift.remaining == 1 && shift.op in (:lsli :lsri :asri)
        right = @values[ins.v1] == shift
        if right || (op != :sub && @values[ins.v0] == shift)
          @code.pop()
          shift.remaining = 0
          base = operand(LLOP_VAL, right ? ins.v0 : ins.v1)
          return nil if base == nil
          kind = shift.op == :lsli ? 0 : (shift.op == :lsri ? 1 : 2)
          op = :orr if op == :or
          op = :eor if op == :xor
          return append(op, base, shift.lhs, (kind << 6) | shift.imm)
    lhs = operand(ins.k0, ins.v0)
    return nil if lhs == nil
    return append(:load, lhs, nil, ins.v2) if op == :load
    if ins.k1 == LLOP_IMM
      imm = ins.v1
      if (op == :add || op == :sub) && imm > -4096 && imm < 4096
        plus = (op == :add) == (imm >= 0)
        return append(plus ? :addi : :subi, lhs, nil, imm < 0 ? 0 - imm : imm)
      return nil if imm < 0 || imm > 63
      # Preserve sign extension and zero extension when selecting a
      # call argument. The left shift has a single use in this region.
      if (op == :ashr || op == :lshr) && imm > 0 && lhs.op == :lsli && lhs.imm == imm && lhs.remaining == 0 && @code.last() == lhs
        @code.pop()
        return append(op == :ashr ? :sbfx : :ubfx, lhs.lhs, nil, 64 - imm)
      return append(:lsli, lhs, nil, imm) if op == :shl
      return append(:lsri, lhs, nil, imm) if op == :lshr
      return append(:asri, lhs, nil, imm) if op == :ashr
      # Keep the ordinary bitmask, reciprocal and strength reductions.
      return nil
    return nil if op == :shl || op == :ashr || op == :lshr
    rhs = operand(ins.k1, ins.v1)
    return nil if rhs == nil
    op = :orr if op == :or
    op = :eor if op == :xor
    append(op, lhs, rhs, 0)

  # A PHI reads just this predecessor's operand on the incoming edge.
  # All its destinations become live together. Only accept complete GPR
  # assignments here. The ordinary emitter stages mixed and spilled edges.
  -> select_edge?(pred, target)
    return false if pred < 0 || @fc.call_region != nil
    join = @fc.fn_ir.blocks[target]
    return false if join == nil || join.phis.empty?() || join.phis.size() > 8
    returned = @fc.phi_return_input(pred, join)
    if returned != nil
      @exit_op = :ret
      @outputs.push(operand(returned[1], returned[2]))
      return true
    @exit_op = :edge
    seen = 0
    i = 0
    while i < join.phis.size()
      phi = join.phis[i]
      return false if phi.ty != LLTY_I64 && phi.ty != LLTY_PTR
      arg = @fc.phi_arg(phi, pred)
      return false if arg == nil
      dest = @fc.call_inputs != nil && @fc.call_inputs[target] ? R_X0 : @fc.slot_reg_g[@fc.fn_ir.val_slot[phi.dst]]
      return false if dest == nil || (seen & (1 << dest)) != 0
      seen = seen | (1 << dest)
      @outputs.push(operand(arg[1], arg[2]))
      @destinations.push(dest)
      i += 1
    true

  -> select_exit(term, pred)
    if term.op == :br
      return false if !select_edge?(pred, term.v0)
    elsif term.op == :ret
      return false if term.ty != LLTY_I64 && term.ty != LLTY_PTR
      @exit_op = :ret
      @outputs.push(operand(term.k0, term.v0))
    else
      @exit_op = :bl
      @clobbers = 0x3FFFF  # x0..x17, never the platform register
      args = term.extra
      i = 0
      while i < args.size()
        arg = args[i]
        return false if arg[0] != LLTY_I64 && arg[0] != LLTY_PTR
        @outputs.push(operand(arg[1], arg[2]))
        i += 1
    i = 0
    while i < @outputs.size()
      value = @outputs[i]
      return false if value == nil
      value.last = @code.size()
      @destinations.push(i) if @exit_op != :edge
      dest = @destinations[i]
      value.prefer = dest if value.prefer < 0
      @reads = @reads | (1 << dest)
      i += 1
    true

  -> select?(ops, first, stop, result, pred = -1)
    @stop = stop
    if result >= 0
      input = append(:livein, nil, nil, 0)
      input.reg = R_X0
      input.remaining = @fc.fn_ir.val_uses[result]
      @values[result] = input
    i = first
    while i < stop
      ins = ops[i]
      node = select_integer(ins)
      return false if node == nil
      node.remaining = @fc.fn_ir.val_uses[ins.dst]
      @values[ins.dst] = node
      i += 1
    return false if !select_exit(ops[stop], pred)
    # Multiple reads can share one register up to the last read. Every
    # use of a selected definition must be here, including repeated
    # call arguments. Otherwise its original home is still needed.
    i = @code.size()
    while i > 0
      i -= 1
      node = @code[i]
      return false if node.last < 0 || node.remaining != 0
      if node.prefer >= 0 && node.lhs != nil && node.lhs.last == i && node.lhs.prefer < 0
        node.lhs.prefer = node.prefer
    true

  # Live-ins are reserved from entry, even if their first read is late.
  # The last read can overlap a destination on these non-writeback ops.
  # Use the proven exit destinations and the emitter's private scratch.
  -> allocate?()
    until_use = Array.new(32, -1)
    @code.each ->(node)
      if node.op == :livein && node.last > until_use[node.reg]
        until_use[node.reg] = node.last
    i = 0
    while i < @code.size()
      node = @code[i]
      if node.op != :livein
        reg = node.prefer
        if reg < 0 || (@reads & (1 << reg)) == 0 || until_use[reg] > i
          reg = R_X9
          while reg <= R_X11 && until_use[reg] > i
            reg += 1
          return false if reg > R_X11 || (@exit_op == :bl && (@clobbers & (1 << reg)) == 0)
        node.reg = reg
        until_use[reg] = node.last
      i += 1
    resolve_copies()
    true

  -> copy(rd, rs)
    ins = append(:mov, nil, nil, rs)
    ins.reg = rd

  # A copy is ready when no remaining source needs its destination.
  # Multiple reads of one register and cycles are both legal. x16 is
  # free here because indirect calls and symbol materialization are barred.
  -> resolve_copies
    pending = []
    i = 0
    while i < @outputs.size()
      src = @outputs[i].reg
      dest = @destinations[i]
      pending.push([dest, src]) if dest != src
      i += 1
    while pending.size() > 0
      live = 0
      pending.each ->(mv)
        live = live | (1 << mv[1])
      i = pending.size() - 1
      while i >= 0 && (live & (1 << pending[i][0])) != 0
        i -= 1
      if i >= 0
        mv = pending[i]
        copy(mv[0], mv[1])
        pending[i] = pending[pending.size() - 1]
        pending.pop()
      else
        saved = pending[0][0]
        copy(R_X16, saved)
        pending.each ->(mv)
          mv[1] = R_X16 if mv[1] == saved
    nil

  -> encode(a)
    @code.each ->(ins)
      ins.encode(a)
    nil

# Limit the speculative scan before allocating any machine instructions.
# Keep plain loads in order. Never cross stores, atomics, volatile accesses,
# inline assembly, hidden TLS calls or a second ABI boundary. Unsupported
# forms leave the emitter untouched.
-> lla64_machine_region(fc, ops, first, result, pred = -1)
  i = first
  while i < ops.size()
    ins = ops[i]
    if ins.op == :call || ins.op == :ret || (ins.op == :br && pred >= 0)
      return nil if result < 0 && (i == first || ins.op == :ret)
      if ins.op == :call
        return nil if ins.k0 != LLOP_SYM || ins.ty2 >= 0 || ins.extra == nil || ins.extra.empty?() || ins.extra.size() > 8
        return nil if fc.mod_info == nil
        native = fc.mod_info.native_calls
        return nil if native != nil && native[ins.v0] != nil
        name = fc.mod_info.sym_list[ins.v0]
        return nil if name == "w_strbuf_append" || name == "w_puts" || (fc.has_fp8 && ll_fp8_converter_kind(name) != 0)
      seq = A64MachineRegion.new(fc)
      return nil if !seq.select?(ops, first, i, result, pred) || !seq.allocate?()
      return seq
    return nil if i - first >= 6 || ins.dst < 0
    if ins.op == :load
      return nil if ins.ty != LLTY_I64 && ins.ty != LLTY_PTR
      return nil if ins.guarded_access?() || ins.k0 != LLOP_VAL || ins.v2 < 0 || ins.v2 > 32760 || (ins.v2 & 7) != 0
    elsif ins.ty != LLTY_I64 || !(ins.op in (:add :sub :mul :umulh :and :or :xor :shl :lshr :ashr))
      return nil
    i += 1
  nil
