# A local allocation for short, call-free indexed loops. Global home
# slots can be shared by unrelated loops. Split the ranges at entry and
# exit instead of increasing their weights throughout the function.
use ./ll_opt
use ./a64

+ LLA64IndexedLoop
  ro :region, :receiver

  -> new(@fc, @head)
    @ir = @fc.fn_ir
    @a = @fc.a
    @defs = {}
    @back = {}
    @regs = {}
    @constants = {}
    @setup = []
    @steps = []

  # Collect a single-entry path to one latch. A guarded store may be
  # skipped, but a load must never be speculated from a conditional arm.
  # Check both incoming counts and the actual labels: layout may differ
  # from parser order. Leave the CFG untouched until the whole plan fits.
  -> collect?(id, exit_id, incoming)
    @region = []
    @ops = []
    @skip_true = {}
    expected = 1
    while id != @head.id
      return false if id == exit_id || @region.size() >= 8 || incoming[id] != expected
      part = @ir.blocks[id]
      return false if !part.phis.empty?() || part.insts.empty?() || @region.include?(part)
      return false if @a.labels[@fc.blk_labels[id]] >= 0
      @region.push(part)
      n = part.insts.size()
      return false if @ops.size() + n > 49
      i = 0
      while i < n - 1
        @ops.push(part.insts[i])
        i += 1
      last = part.insts[n - 1]
      if last.op == :br
        @latch = id
        id = last.v0
        expected = 1
      elsif last.op == :cond_br && last.k0 == LLOP_VAL
        # A triangle. The taken arm contains just the guarded store.
        skip = incoming[last.v2] == 1
        target = skip ? last.v2 : last.v1
        id = skip ? last.v1 : last.v2
        return false if id == @head.id || target == exit_id || target == @head.id || incoming[target] != 1
        arm = @ir.blocks[target]
        return false if @region.include?(arm) || @a.labels[@fc.blk_labels[target]] >= 0
        return false if !arm.phis.empty?() || arm.insts.size() != 2 || arm.insts[0].op != :store
        return false if arm.insts[1].op != :br || arm.insts[1].v0 != id
        @region.push(arm)
        @skip_true[last.v0] = skip
        @ops.push(last)
        @ops.push(arm.insts[0])
        expected = 2
      else
        return false
    !@region.empty?() && @ops.size() >= 3

  # Version a single integer lookup in an otherwise pure loop. The
  # ordinary loop stays intact for a failed table guard or conversion.
  # Substitute only in this plan, leaving the fallback IR untouched.
  -> prepare_lookup?
    return true if @region.size() != 1 || !@region[0].has_call?()
    calls = @fc.mod_info.native_calls
    pair = ll_array_word_pair(@ops, calls)
    if pair != nil
      get = pair[0]
      cast = pair[1]
      return false if get.pred != :loop_word || cast.pred != :loop_word || @ir.val_uses[get.dst] != 1
      @receiver = get.extra[0][2]
      @word_index = get.extra[1][2]
      @period = pair[2] + 1
      probe = ll_make_copy_inst(cast.dst, LLTY_I64, LLOP_VAL, @word_index)
      probe.op = :ordinal
      plan = []
      @ops.each ->(op)
        next if op == get
        plan.push(op == cast ? probe : op)
      @ops = plan
    i = 0
    while i < @ops.size()
      ins = @ops[i]
      if ins.op == :call
        return false if @receiver != nil || ins.pred != :loop_index || ins.k0 != LLOP_SYM
        return false if calls == nil || calls[ins.v0] != :index_i64 || ins.ty2 >= 0
        args = ins.extra
        return false if args == nil || args.size() != 2 || args[0][1] != LLOP_VAL
        return false if args[0][0] != LLTY_I64 || args[1][0] != LLTY_I64 || ins.ty != LLTY_I64
        return false if !@fc.tagged_integer_key?(args[1], @ops, i + 1)
        @receiver = args[0][2]
        probe = ll_make_copy_inst(ins.dst, LLTY_I64, LLOP_VAL, args[1][2])
        probe.op = :ordinal
        @ops[i] = probe
      elsif ins.op == :load || ins.op == :store || ins.op == :cond_br
        return false
      elsif ins.op == :add && ins.k0 == LLOP_IMM && ins.k1 == LLOP_VAL
        rev = LLInst.new(:add, ins.dst, ins.ty)
        rev.k0 = ins.k1; rev.v0 = ins.v1
        rev.k1 = ins.k0; rev.v1 = ins.v0
        @ops[i] = rev
      i += 1
    true

  # Turn a zero-based unit-stride scan into advancing load addresses.
  # The counter and the pointers must have no other use inside the
  # loop. Inputs get private registers and only live PHIs are copied out.
  -> post_index_plan
    return nil if @region.size() != 1 || @receiver != nil || @outputs.include?(@cmp.v0)
    return nil if @again != CC_LT && @again != CC_LO
    return nil if @uses[@cmp.v0] != 2 || (@cmp.k1 == LLOP_VAL && @uses[@cmp.v1] != 0)
    @head.phis.each ->(ph)
      next if ph.dst != @cmp.v0
      ph.extra.each ->(edge)
        next if edge[0] == @latch
        return nil if edge[1] != LLOP_IMM || edge[2] != 0
    scale = @ops[0]
    step = @ops.last()
    return nil if scale.op != :shl || scale.ty != LLTY_I64 || scale.k0 != LLOP_VAL || scale.v0 != @cmp.v0 || scale.k1 != LLOP_IMM || scale.v1 != 3
    return nil if step.op != :add || step.k0 != LLOP_VAL || step.v0 != @cmp.v0 || step.k1 != LLOP_IMM || step.v1 != 1 || @back[step.dst] != @cmp.v0
    bases = {}
    local = {}
    @ops.each ->(op)
      local[op.dst] = true if op.dst >= 0
    i = 0
    while i < @ops.size()
      ins = @ops[i]
      i += 1
      return nil if ins.op == :store || ins.op == :cond_br
      if ins.op == :load
        return nil if bases[ins.dst] == nil
      next if ins.op != :gep
      return nil if ins.k0 != LLOP_VAL || local[ins.v0] || @regs[ins.v0] != nil || @uses[ins.v0] != 1 || @uses[ins.dst] != 1 || i == @ops.size()
      return nil if ins.extra == nil || ins.extra.size() != 1 || ins.v1 != 0
      off = ins.extra[0]
      return nil if off[0] != LLOP_VAL || off[1] != scale.dst || off[2] != 1
      load = @ops[i]
      return nil if load.op != :load || load.v0 != ins.dst || load.ty != LLTY_I64 || load.v2 != 0 || load.guarded_access?()
      bases[load.dst] = ins.v0
    return nil if bases.empty?() || bases.size() != @uses[scale.dst]
    bases

  -> match?(incoming)
    return false if @fc.has_returns_twice || @ir.is_preserve_most
    # Both the induction variables and the comparison bound need a
    # register below any function-wide caller-saved home.
    return false if @head.phis.size() > @fc.loop_arg_limit
    @cmp = @head.insts[0]
    br = @head.insts[1]
    return false if @cmp.ty != LLTY_I64 || @cmp.k0 != LLOP_VAL
    return false if @cmp.k1 != LLOP_VAL && @cmp.k1 != LLOP_IMM
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != @cmp.dst || @ir.val_uses[@cmp.dst] != 1
    return false if br.v1 == br.v2 || br.v1 == @head.id || br.v2 == @head.id
    @again = lla64_icmp_cc(@cmp.pred)
    @exit = br.v2
    if !collect?(br.v1, br.v2, incoming)
      return false if !collect?(br.v2, br.v1, incoming)
      @exit = br.v1
      @again = @again ^ 1
    return false if !prepare_lookup?()
    p = 0
    @head.phis.each ->(ph)
      return false if ph.ty != LLTY_I64 || (@cmp.k1 == LLOP_VAL && ph.dst == @cmp.v1)
      @regs[ph.dst] = p
      p += 1
      found = false
      ph.extra.each ->(edge)
        if edge[0] == @latch
          return false if found || edge[1] != LLOP_VAL || @back[edge[2]] != nil
          @back[edge[2]] = ph.dst
          found = true
      return false if !found
    return false if @regs[@cmp.v0] == nil
    @limit = p
    @regs[@cmp.v1] = @limit if @cmp.k1 == LLOP_VAL
    @uses = Array.new(@ir.n_vals, 0)
    @ops.each ->(ins)
      ins.add_uses(@uses)
    @back.keys().each ->(id)
      @uses[id] += 1
    @outputs = []
    @head.phis.each ->(ph)
      local = @uses[ph.dst] + (ph.dst == @cmp.v0 ? 1 : 0)
      @outputs.push(ph.dst) if @ir.val_uses[ph.dst] > local
    # Header reads can cross only typed element stores. No speculative
    # loads on a zero trip, even if the descriptor is null.
    @post = post_index_plan()
    has_data = false
    invariant = {}
    i = 0
    while i < @ops.size()
      ins = @ops[i]
      i += 1
      op = ins.op
      return false if ins.guarded_access?() || ins.k0 != LLOP_VAL
      if op == :cond_br || op == :select || op == :zext
        # Keep the compare and its sole consumer adjacent, using NZCV
        # directly instead of allocating a register to hold a boolean.
        return false if @steps.empty?() || @steps[@steps.size() - 1].op != :icmp || @steps[@steps.size() - 1].dst != ins.v0
        return false if @ir.val_uses[ins.v0] != 1
        if op == :cond_br
          @steps.push(ins)
          next
        return false if ins.ty != LLTY_I64
        if op == :zext
          return false if @post == nil || ins.ty2 != LLTY_I1 || @ir.val_uses[ins.dst] != @uses[ins.dst]
          @defs[ins.dst] = ins
          @steps.push(ins)
          next
        return false if ins.k1 != LLOP_VAL && (ins.k1 != LLOP_IMM || ins.v1 != 0)
        return false if ins.k2 != LLOP_VAL && (ins.k2 != LLOP_IMM || ins.v2 != 0)
      if op != :store
        return false if ins.dst < 0 || @uses[ins.dst] != @ir.val_uses[ins.dst]
        @defs[ins.dst] = ins
      fixed = @regs[ins.v0] == nil && (@defs[ins.v0] == nil || invariant[ins.v0])
      if op == :ordinal
        fixed = false
        has_data = true
      elsif op == :icmp
        return false if ins.ty != LLTY_I64 || i == @ops.size()
        return false if @ops[i].op != :cond_br && @ops[i].op != :select && @ops[i].op != :zext
        return false if ins.k1 != LLOP_VAL && (ins.k1 != LLOP_IMM || ins.v1 < 0 || ins.v1 > 4095)
        fixed = false
      elsif op == :select
        fixed = false
      elsif op == :load || op == :store
        return false if ins.v2 != 0
        if op == :load && ins.pred == :array_header
          return false if !fixed || (ins.ty != LLTY_PTR && ins.ty != LLTY_I32)
        else
          return false if (@post == nil && ins.pred != :array_data) || ins.ty != LLTY_I64
          return false if op == :store && ins.k1 != LLOP_VAL
          fixed = false
          has_data = true
      elsif op == :gep
        if ins.extra != nil
          return false if ins.extra.size() != 1 || ins.extra[0][0] != LLOP_VAL || ins.extra[0][2] != (@post == nil ? 8 : 1) || ins.v1 != 0
          fixed = false
        elsif ins.v1 < 0 || ins.v1 > 4095
          return false
      elsif op == :sext
        return false if ins.ty != LLTY_I64 || ins.ty2 != LLTY_I32
      else
        return false if ins.ty != LLTY_I64 || (ins.k1 != LLOP_IMM && ins.k1 != LLOP_VAL)
        if op == :ashr || op == :lshr || op == :shl
          if ins.k1 == LLOP_IMM
            return false if ins.v1 < 0 || ins.v1 >= 64
          elsif op != :shl
            return false
        elsif op != :mul && op != :add && op != :sub && op != :and && op != :xor && op != :or && (op != :umulh || @post == nil)
          return false
        if ins.k1 == LLOP_VAL && (@regs[ins.v1] != nil || (@defs[ins.v1] != nil && !invariant[ins.v1]))
          fixed = false
      if fixed
        return false if @back[ins.dst] != nil
        invariant[ins.dst] = true
        @setup.push(ins)
      else
        @steps.push(ins)
    return false if !has_data
    @back.keys().each ->(id)
      return false if @defs[id] == nil || @defs[id].ty != LLTY_I64
    if @receiver != nil
      return false if @defs[@receiver] != nil || @regs[@receiver] != nil
      if @period != nil
        # A full period of (i & mask) visits every slot exactly once,
        # even from a negative start. No other memory operation or call
        # is permitted in this version. Failed guards restart at entry.
        return false if @again != CC_LT && @again != CC_LO
        idx = @defs[@word_index]
        return false if idx == nil || idx.k0 != LLOP_VAL || idx.v0 != @cmp.v0
        step = nil
        @back.keys().each ->(id)
          step = @defs[id] if @back[id] == @cmp.v0
        return false if step == nil || step.op != :add || step.v0 != @cmp.v0 || step.k1 != LLOP_IMM || step.v1 != 1
      # Keep every incoming PHI live until the lookup succeeds. A slow
      # conversion can run user code. Resume at this iteration exactly
      # once, with all its original inputs, and abandon cached pointers.
      @head.phis.each ->(ph)
        @uses[ph.dst] += 1
    else
      @deferred = masked_state()
    allocate()

  # Low k bits of a multiply-add depend only on low k input bits.
  # If the only other use extracts an index, carry the unmasked
  # register across the backedge and mask once on loop exit.
  -> masked_state
    return nil if @steps.size() < 4
    mul = @steps[0]; add = @steps[1]; mask = @steps[2]; shift = @steps[3]
    ph = @back[mask.dst]
    return nil if ph == nil || ph == @cmp.v0 || @uses[ph] != 1
    return nil if mul.op != :mul || mul.v0 != ph || mul.k1 != LLOP_IMM || @uses[mul.dst] != 1
    return nil if add.op != :add || add.v0 != mul.dst || add.k1 != LLOP_IMM || @uses[add.dst] != 1
    return nil if mask.op != :and || mask.v0 != add.dst || mask.k1 != LLOP_IMM || @uses[mask.dst] != 2
    return nil if mask.v1 <= 0 || (mask.v1 & (mask.v1 + 1)) != 0
    return nil if (shift.op != :ashr && shift.op != :lshr) || shift.v0 != mask.dst
    width = BitOps.count_ones_u64(mask.v1 ## u64) - shift.v1
    return nil if width <= 0
    [ph, width]

  # A function-wide home can be live even if this loop never reads it.
  # Leave x8 and x13..x15 alone and keep x17 for stack offsets.
  -> allocate
    @free = [R_X16, R_X12, R_X11, R_X10, R_X9]
    r = @fc.loop_arg_limit
    while r > @limit
      @free.push(r)
      r -= 1
    @moves = []
    @inputs = {}
    @invariant = {}
    @setup.each ->(ins)
      @invariant[ins.dst] = true
    prefer_latch_registers()
    # Reserve external inputs up front, before any temporary dies.
    @ops.each ->(ins)
      return false if ins.k0 == LLOP_VAL && !input?(ins.v0)
      return false if ins.k1 == LLOP_VAL && !input?(ins.v1)
      return false if ins.k2 == LLOP_VAL && !input?(ins.v2)
      return false if ins.op == :gep && ins.extra != nil && !input?(ins.extra[0][1])
    @setup.each ->(ins)
      return false if !assign?(ins, true)
    @steps.each ->(ins)
      # MADD needs a register even if the addend would fit ADD-immediate.
      fused = @deferred != nil && ins.dst == @steps[1].dst
      if ins.k1 == LLOP_IMM && (ins.op == :mul || (ins.op == :add && (fused || ins.v1 < 0 || ins.v1 >= 4096)))
        if @constants[ins.v1] == nil
          return false if @free.empty?()
          @constants[ins.v1] = @free.pop()
    @steps.each ->(ins)
      return false if !assign?(ins, false)
    if @receiver != nil
      # Additional versions only when the ordinary plan leaves their
      # scratch registers free throughout the loop.
      used = {}
      @regs.keys().each ->(id)
        used[@regs[id]] = true
      @constants.keys().each ->(id)
        used[@constants[id]] = true
      @direct = !used[R_X16]
      @shifted = @direct && !used[R_X12]
      @group = @shifted && !used[R_X11] && @fc.integer_probe() != :scalar
    true

  -> input?(id)
    if @regs[id] == nil && @defs[id] == nil
      return false if @free.empty?()
      @regs[id] = @free.pop()
      @inputs[id] = @regs[id]
    true

  -> read?(id, setup)
    return false if @regs[id] == nil
    @uses[id] -= 1
    if @uses[id] == 0 && @regs[id] > @limit
      @free.push(@regs[id]) if setup || (@invariant[id] == nil && @inputs[id] == nil)
    true

  # Trace a one-use chain back from its next iteration's destination.
  # Prefer an operand on the same recurrence. Reuse the PHI home only
  # after the previous iteration's last read. A cross-dependent update
  # whose target is still live stays in a temporary until the latch.
  -> prefer_latch_registers
    @preferred = {}
    @back.keys().each ->(id)
      ph = @back[id]
      node = @defs[id]
      while node != nil && @invariant[node.dst] == nil
        break if node.op == :ordinal || node.op == :icmp || node.op == :select
        child = node.v0
        if node.k1 == LLOP_VAL && @defs[node.v1] != nil && @defs[child] == nil
          child = node.v1
        break if @defs[child] == nil || @uses[child] != 1 || @invariant[child] != nil
        @preferred[child] = ph
        node = @defs[child]
    nil

  -> assign?(ins, setup)
    if ins.op != :select && ins.op != :cond_br && ins.op != :zext
      return false if !read?(ins.v0, setup)
    if ins.k1 == LLOP_VAL
      return false if !read?(ins.v1, setup)
    elsif ins.op == :gep && ins.extra != nil
      return false if !read?(ins.extra[0][1], setup)
    return false if ins.k2 == LLOP_VAL && !read?(ins.v2, setup)
    return true if ins.op == :store || ins.op == :icmp || ins.op == :cond_br
    if ins.op == :ordinal
      @head.phis.each ->(input)
        @uses[input.dst] -= 1
    ph = @back[ins.dst]
    hint = ph == nil ? @preferred[ins.dst] : ph
    if ins.op != :ordinal && hint != nil && @uses[hint] == 0
      @regs[ins.dst] = @regs[hint]
    else
      return false if @free.empty?()
      @regs[ins.dst] = @free.pop()
      @moves.push([@regs[ph], @regs[ins.dst]]) if ph != nil
    true

  -> stable?(id)
    @inputs[id] != nil || @invariant[id] != nil || @regs[id] == @limit

  -> emit_op(ins)
    op = ins.op
    dst = @regs[ins.dst]
    x = @regs[ins.v0]
    y = @regs[ins.v1]
    v = ins.v1
    if op == :ordinal
      if @lookup == :words
        @a.ldr_x_idx(dst, R_SP, x)
        return nil
      elsif @lookup == :direct || @lookup == :shifted || @lookup == :partial
        # A unique directory slot is only a candidate. A missing slot
        # (-1) safely reads row zero. Check the full key before using
        # its value, including when the absent key aliases a live one.
        if @lookup != :direct
          # LSRV uses only the low six bits, ignoring the mode flag.
          @a.lsr_x(R_X17, x, R_X12)
          @a.and_r(R_X17, R_X17, R_X8)
        else
          @a.and_r(R_X17, x, R_X8)
        partial = @lookup == :partial
        if partial
          ambiguous = @a.new_label()
          resolved = @a.new_label()
          @a.ldrsh_x_idx(R_X17, R_X11, R_X17)
          @a.cmn_i(R_X17, 2)
          @a.b_cond(CC_EQ, ambiguous)
        else
          @a.ldrsh_x_idx(R_X17, R_X14, R_X17)
        @a.eor_r(R_X17, R_X17, R_X17, 63, 2)
        @a.ldr_x_idx(R_X16, R_X13, R_X17)
        @a.ldr_x_idx(R_X17, partial ? R_X14 : R_X15, R_X17)
        @a.cmp_r(R_X16, x)
        @a.movz_x(dst, 0xFFFA, 3)
        @a.csel_x(dst, R_X17, dst, CC_EQ)
        if partial
          @a.b(resolved)
          @a.bind(ambiguous)
          # Only the ambiguous bucket pays for a full group probe.
          # Restore both loop invariants on every probe exit.
          @a.fmov_d_x(R_D6, R_X12)
          @a.fmov_d_x(R_D7, R_X11)
          @a.mov_imm64(R_X12, -4658895280553007687)
          emit_group(dst, x)
          @a.fmov_x_d(R_X12, R_D6)
          @a.fmov_x_d(R_X11, R_D7)
          @a.bind(resolved)
      elsif @lookup == :paired
        emit_paired(dst, x)
      elsif @lookup == :group
        emit_group(dst, x)
      else
        # Rotate the discarded low bits up. An off-stride key or one
        # below the origin is then outside the unsigned ordinal range.
        @a.sub_r(R_X17, x, R_X13)
        @a.rorv(R_X17, R_X17, R_X14, 64)
        @a.cmp_r(R_X17, R_X8)
        @a.csel_x(R_X17, R_X17, R_XZR, CC_LO)
        @a.ldr_x_idx(R_X17, R_X15, R_X17)
        # Ignore entry zero completely on a miss, even its type tag.
        @a.movz_x(dst, 0xFFFA, 3)
        @a.csel_x(dst, R_X17, dst, CC_LO)
      @a.asr_xi(R_X17, dst, 48)
      @a.cmn_i(R_X17, 6)
      @a.b_cond(CC_NE, @resume)
      @a.sbfx_x(dst, dst, 0, 48)
    elsif op == :icmp
      if ins.k1 == LLOP_IMM
        @a.cmp_i(x, v)
      else
        @a.cmp_r(x, y)
      @condition = lla64_icmp_cc(ins.pred)
      # Loop-invariant tests are predictable. A comparison involving
      # data or carried state gets the measured variable-input cost.
      @stable_guard = stable?(ins.v0) && (ins.k1 == LLOP_IMM || stable?(ins.v1))
    elsif op == :select
      yes = ins.k1 == LLOP_IMM ? R_XZR : y
      no = ins.k2 == LLOP_IMM ? R_XZR : @regs[ins.v2]
      @a.csel_x(dst, yes, no, @condition)
    elsif op == :cond_br
      skip_cc = @skip_true[ins.v0] ? @condition : (@condition ^ 1)
      profile = @stable_guard ? "stable" : "data"
      if @sink && @tune.prefer?(@fc.is_macho, profile + "-select", profile + "-branch")
        @skip_cc = skip_cc
      else
        @skip = @a.new_label()
        @a.b_cond(skip_cc, @skip)
    elsif op == :zext
      @a.cset_w(dst, @condition)
    elsif op == :load
      if @post != nil
        @a.ldr_x_post(dst, @regs[@post[ins.dst]], 8)
      elsif ins.ty == LLTY_I32
        @a.ldr_w(dst, x)
      else
        @a.ldr_x(dst, x)
    elsif op == :store
      if @skip_cc != nil
        # A false predicate must not touch the array, even to write
        # the same value. Redirect that store to private scratch.
        @a.add_i(R_X17, R_SP, 0)
        @a.csel_x(R_X17, R_X17, y, @skip_cc)
        @a.str_x(x, R_X17)
        @skip_cc = nil
      else
        @a.str_x(x, y)
      if @skip != nil
        @a.bind(@skip)
        @skip = nil
    elsif op == :gep
      if ins.extra == nil
        @a.add_i(dst, x, v)
      else
        @a.add_r(dst, x, @regs[ins.extra[0][1]], 3)
    elsif op == :sext
      @a.sbfx_x(dst, x, 0, 32)
    elsif op == :ashr
      @a.asr_xi(dst, x, v)
    elsif op == :lshr
      @a.lsr_xi(dst, x, v)
    elsif op == :shl
      ins.k1 == LLOP_VAL ? @a.lsl_x(dst, x, y) : @a.lsl_xi(dst, x, v)
    elsif ins.k1 == LLOP_IMM && op == :add && v >= 0 && v < 4096
      @a.add_i(dst, x, v)
    elsif ins.k1 == LLOP_IMM && op == :sub && v >= 0 && v < 4096
      @a.sub_i(dst, x, v)
    elsif ins.k1 == LLOP_IMM && op == :and
      @a.and_xi(dst, x, v)
    else
      if ins.k1 == LLOP_IMM
        y = @constants[v]
        if y == nil
          y = R_X17
          @a.mov_imm64(y, v)
      if op == :umulh
        @a.umulh_x(dst, x, y)
      elsif op == :mul
        @a.mul_x(dst, x, y)
      elsif op == :add
        @a.add_r(dst, x, y)
      elsif op == :sub
        @a.sub_r(dst, x, y)
      elsif op == :and
        @a.and_r(dst, x, y)
      elsif op == :xor
        @a.eor_r(dst, x, y)
      else
        @a.orr_r(dst, x, y)

  # Match __hash_place_pair. The two projections of the same product
  # can be loaded independently. Empty slots (-1) map to row zero,
  # which is safe to read and still has to match the complete key.
  -> emit_paired(dst, key)
    @a.mul_x(R_X16, key, R_X12)
    @a.and_r(R_X17, R_X8, R_X16, 32, 1)
    @a.and_r(R_X16, R_X8, R_X16, 49, 1)
    @a.ldrsh_x_idx(R_X17, R_X15, R_X17)
    @a.ldrsh_x_idx(R_X16, R_X11, R_X16)
    @a.eor_r(R_X17, R_X17, R_X17, 63, 2)
    @a.eor_r(R_X16, R_X16, R_X16, 63, 2)
    @a.ldr_x_idx(R_X11, R_X13, R_X17)
    @a.cmp_r(R_X11, key)
    @a.ldr_x_idx(R_X11, R_X13, R_X16)
    # Z means either key matched. A first match forces C clear, a
    # second match sets C. On a miss both rows are in bounds.
    @a.ccmp_xr(R_X11, key, 4, CC_NE)
    @a.csel_x(R_X17, R_X16, R_X17, CC_HS)
    @a.ldr_x_idx(R_X17, R_X14, R_X17)
    @a.fmov_x_d(R_X11, R_D5)
    @a.movz_x(dst, 0xFFFA, 3)
    @a.csel_x(dst, R_X17, dst, CC_EQ)

  # Probe a tagged integer table without repeating receiver checks
  # and dense guesses. x8 is the capacity mask, x13..15 the row bases
  # and index. Keep the same SplitMix64 as insertion. A full group or
  # a fingerprint collision continues with the original key and tag.
  -> emit_group(dst, key)
    next_group = @a.new_label()
    collision = @a.new_label()
    matched = @a.new_label()
    @a.eor_r(R_X17, key, key, 30, 1)
    @a.fmov_x_d(R_X16, R_D4)
    @a.mul_x(R_X17, R_X17, R_X12)
    @a.eor_r(R_X17, R_X17, R_X17, 27, 1)
    @a.mul_x(R_X17, R_X17, R_X16)
    @a.eor_r(R_X17, R_X17, R_X17, 31, 1)
    @a.lsr_xi(R_X16, R_X17, 57)
    @a.dup_16b_g(R_D1, R_X16)
    @a.bind(next_group)
    @a.and_r(R_X17, R_X17, R_X8)
    @a.fmov_x_d(R_X11, R_D5)
    @a.ldr_q_idx(R_D0, R_X11, R_X17)
    @a.cmeq_16b(R_D3, R_D0, R_D2)
    @a.cmeq_16b(R_D0, R_D0, R_D1)
    @a.orr_16b(R_D0, R_D0, R_D3)
    @a.shrn_8b_8h(R_D0, R_D0, 4)
    @a.fmov_x_d(R_X16, R_D0)
    if @fc.has_cssc
      @a.ctz_x(R_X16, R_X16)
    else
      @a.rbit_x(R_X16, R_X16)
      @a.clz_x(R_X16, R_X16)
    @a.add_r(R_X17, R_X17, R_X16, 2, 1)
    @a.tbnz(R_X16, 6, next_group)
    @a.and_r(R_X17, R_X17, R_X8)
    @a.ldrsw_idx(R_X16, R_X15, R_X17)
    @a.cmp_i(R_X16, 0)
    @a.eor_r(R_X16, R_X16, R_X16, 63, 2)
    @a.ldr_x_idx(R_X11, R_X13, R_X16)
    @a.ldr_x_idx(R_X16, R_X14, R_X16)
    # CCMP on an empty slot sets Z and clears carry. A real hit
    # sets both. A false tag match retries at the following slot.
    @a.ccmp_xr(R_X11, key, 4, CC_GE)
    @a.b_cond(CC_NE, collision)
    @a.movz_x(dst, 0xFFFA, 3)
    @a.csel_x(dst, R_X16, dst, CC_HS)
    @a.b(matched)
    @a.bind(collision)
    @a.add_i(R_X17, R_X17, 1)
    @a.b(next_group)
    @a.bind(matched)

  -> emit_directory(done, indexed, kind)
    @a.sub_r(R_X14, R_X14, R_X8, 1)
    @a.sub_i(R_X8, R_X8, 1)
    @a.ldp_x(R_X13, R_X15, R_X13, 16)
    emit_body(done, indexed, kind)

  -> emit_group_setup
    @a.mov_r(R_X15, R_X14)
    @a.add_r(R_X11, R_X15, R_X8, 2)
    @a.fmov_d_x(R_D5, R_X11)
    @a.ldp_x(R_X13, R_X14, R_X13, 16)
    @a.sub_i(R_X8, R_X8, 1)
    @a.mov_imm64(R_X16, -7723592293110705685)
    @a.fmov_d_x(R_D4, R_X16)
    @a.cmeq_16b(R_D2, R_D2, R_D2)

  # Decode one complete period of a read-only boxed array. A tag miss,
  # short array, or non-integer leaves conversion to the original loop.
  # Only the call-free region borrows stack space (at most 256 bytes).
  -> emit_words(done, indexed)
    @a.sub_r(R_X17, @limit, @regs[@cmp.v0])
    @a.cmp_i(R_X17, @period)
    @a.b_cond(CC_LO, @fallback)
    @a.asr_xi(R_X17, R_X13, 48)
    @a.cmn_i(R_X17, 12)
    @a.b_cond(CC_NE, @fallback)
    @a.and_xi(R_X13, R_X13, (0x0000_FFFF_FFFF_FFF0 ## i64))
    @a.cbz_x(R_X13, @fallback)
    @a.ldrb(R_X17, R_X13, 1)
    @a.cmp_i(R_X17, 65)
    @a.b_cond(CC_NE, @fallback)
    @a.ldrsw(R_X8, R_X13, 8)
    @a.cmp_i(R_X8, @period)
    @a.b_cond(CC_LT, @fallback)
    @a.ldrsw(R_X8, R_X13, 4)
    @a.ldr_x(R_X15, R_X13, 16)
    @a.add_r(R_X15, R_X15, R_X8, 3)
    @a.sub_i(R_SP, R_SP, @period * 8)
    @a.mov_imm64(R_X17, 0)
    decode = @a.new_label()
    small = @a.new_label()
    save = @a.new_label()
    bail = @a.new_label()
    @a.bind(decode)
    @a.ldr_x_idx(R_X13, R_X15, R_X17)
    @a.asr_xi(R_X14, R_X13, 48)
    @a.cmn_i(R_X14, 5)
    @a.b_cond(CC_NE, small)
    @a.and_xi(R_X8, R_X13, (0x0000_FFFF_FFFF_FFF8 ## i64))
    @a.cbz_x(R_X8, bail)
    @a.ldrsw(R_X14, R_X8, 4)
    @a.cbz_x(R_X14, bail)
    # A sign view flips the sign of the signed limb count.
    @a.eor_r(R_X14, R_X14, R_X13, 63)
    @a.ldr_x(R_X13, R_X8, 16)
    @a.cmp_i(R_X14, 0)
    @a.cneg_x(R_X13, R_X13, CC_LT)
    @a.b(save)
    @a.bind(small)
    @a.cmn_i(R_X14, 6)
    @a.b_cond(CC_NE, bail)
    @a.sbfx_x(R_X13, R_X13, 0, 48)
    @a.bind(save)
    @a.str_x_idx(R_X13, R_SP, R_X17)
    @a.add_i(R_X17, R_X17, 1)
    @a.cmp_i(R_X17, @period)
    @a.b_cond(CC_LO, decode)
    emit_body(done, indexed, :words)
    @a.bind(bail)
    @a.add_i(R_SP, R_SP, @period * 8)
    @a.bind(@fallback)

  -> emit
    # No calls occur in this region. Outgoing arguments are dead.
    @tune = @fc.opt_cfg.tuning()
    @sink = @fc.out_arg_bytes >= 8 && !@fc.omit_frame && @fc.opt_cfg.pass_enabled?("if-conversion")
    indexed = @tune.prefer?(@fc.is_macho, "address-index", "address-pair")
    done = @fc.branch_target_label(@head.id, @exit)
    @head.phis.each ->(ph)
      @fc.load_op64(@regs[ph.dst], LLOP_VAL, ph.dst)
    @fc.load_op64(@limit, @cmp.k1, @cmp.v1)
    @a.cmp_r(@regs[@cmp.v0], @limit)
    @a.b_cond_far(@again ^ 1, done)
    @inputs.keys().each ->(id)
      @fc.load_op64(@inputs[id], LLOP_VAL, id)
    @setup.each ->(ins)
      emit_op(ins)
    @constants.keys().each ->(v)
      @a.mov_imm64(@constants[v], v)
    if @receiver != nil
      # This region crosses a call in the original IR. Its local
      # scratch registers cannot contain values live through that call.
      @fallback = @a.new_label()
      @fc.load_op64(R_X13, LLOP_VAL, @receiver)
      return emit_words(done, indexed) if @period != nil
      @resume = @a.new_label()
      @a.sub_i(R_X13, R_X13, 5)
      @a.and_xi(R_X17, R_X13, (0xFFFF_0000_0000_000F ## i64))
      @a.cbnz_x(R_X17, @fallback)
      @a.cbz_x(R_X13, @fallback)
      @a.ldrb(R_X17, R_X13, 8)
      @a.ldr_w(R_X8, R_X13, 12)
      @a.cmp_i(R_X8, 2)
      @a.b_cond(CC_LO, @fallback)
      irregular = @direct ? @a.new_label() : @fallback
      @a.tbz(R_X17, 4, irregular)
      @a.ldp_x(R_X17, R_X15, R_X13, 16)
      @a.ldp_x(R_X13, R_X14, R_X17, 0)
      @a.sub_r(R_X14, R_X14, R_X13)
      @a.rbit_x(R_X14, R_X14)
      @a.clz_x(R_X14, R_X14)
    emit_body(done, indexed, :ordinal)
    if @receiver == nil
      return
    if @direct
      @a.bind(irregular)
      @a.tbz(R_X17, 3, @fallback)
      @a.ldr_w(R_X8, R_X13, 4)
      @a.ldr_x(R_X14, R_X13, 32)
      grouped = @group ? @a.new_label() : @fallback
      partial = @group ? @a.new_label() : @fallback
      paired = @group ? @a.new_label() : @fallback
      # Keep mode checks outside the direct and shifted loops. A
      # scalar-only reader must never interpret -2 as an ordinal.
      check_shift = @shifted ? @a.new_label() : grouped
      @a.tbz(R_X17, 5, check_shift)
      emit_directory(done, indexed, :direct)
      if @shifted
        @a.bind(check_shift)
        @a.ldrb(R_X12, R_X13, 11)
        @a.cbz_x(R_X12, grouped)
        @a.tbnz(R_X12, 7, partial)
        @a.tbnz(R_X12, 6, paired)
        emit_directory(done, indexed, :shifted)
      if @group
        @a.bind(partial)
        emit_group_setup()
        @a.add_i(R_X11, R_X8, 1)
        @a.sub_r(R_X11, R_X15, R_X11, 1)
        emit_body(done, indexed, :partial)
        @a.bind(grouped)
        emit_group_setup()
        @a.mov_imm64(R_X12, -4658895280553007687)
        emit_body(done, indexed, :group)
        @a.bind(paired)
        @a.sub_r(R_X15, R_X14, R_X8, 1)
        @a.ldp_x(R_X13, R_X14, R_X13, 16)
        @a.sub_r(R_X11, R_X14, R_X8, 1)
        @a.fmov_d_x(R_D5, R_X11)
        @a.mov_imm64(R_X12, -7046029254386353131)
        @a.sub_i(R_X8, R_X8, 1)
        emit_body(done, indexed, :paired)
    @a.bind(@resume)
    @head.phis.each ->(ph)
      @fc.store_val64(ph.dst, @regs[ph.dst])
    @a.bind(@fallback)

  -> emit_body(done, indexed, lookup)
    @lookup = lookup
    repeat = @a.new_label()
    @a.bind_loop(repeat)
    i = 0
    if @deferred != nil
      state = @regs[@deferred[0]]
      shift = @steps[3]
      if @tune.prefer?(@fc.is_macho, "mul1-madd", "mul1-split", true)
        @a.madd_x(state, state, @constants[@steps[0].v1], @constants[@steps[1].v1])
      else
        @a.mul_x(state, state, @constants[@steps[0].v1])
        @a.add_r(state, state, @constants[@steps[1].v1])
      @a.ubfx_x(@regs[shift.dst], state, shift.v1, @deferred[1])
      i = 4
    while i < @steps.size()
      ins = @steps[i]
      i += 1
      if @post != nil
        next if ins.op == :gep || ins == @ops[0] || ins == @ops.last()
        # ADD followed by unsigned overflow and a widened carry-in.
        if ins.op == :add && ins.k1 == LLOP_VAL && i + 2 < @steps.size()
          cmp = @steps[i]
          ext = @steps[i + 1]
          high = @steps[i + 2]
          if cmp.op == :icmp && cmp.pred == :ult && cmp.v0 == ins.dst && cmp.k1 == LLOP_VAL && (cmp.v1 == ins.v0 || cmp.v1 == ins.v1) && ext.op == :zext && @ir.val_uses[ext.dst] == 1 && high.op == :add && high.k1 == LLOP_VAL && high.v1 == ext.dst && high.v0 != ext.dst
            @a.adds_r(@regs[ins.dst], @regs[ins.v0], @regs[ins.v1])
            @a.adc_x(@regs[high.dst], @regs[high.v0], R_XZR)
            i += 3
            next
        if ins.op == :zext && i < @steps.size() && @ir.val_uses[ins.dst] == 1
          add = @steps[i]
          if add.op == :add && add.k1 == LLOP_VAL && add.v1 == ins.dst && add.v0 != ins.dst
            @a.cinc_x(@regs[add.dst], @regs[add.v0], @condition)
            i += 1
            next
      # Adjacent sole consumer only. Reusing the address register
      # across a second access would lose the base or the index.
      if indexed && ins.op == :gep && ins.extra != nil && @ir.val_uses[ins.dst] == 1 && i < @steps.size()
        load = @steps[i]
        if load.op == :load && load.v0 == ins.dst && load.ty == LLTY_I64
          @a.ldr_x_idx(@regs[load.dst], @regs[ins.v0], @regs[ins.extra[0][1]])
          i += 1
          next
      if ins.op == :mul && ins.k1 == LLOP_IMM && @ir.val_uses[ins.dst] == 1 && i < @steps.size()
        add = @steps[i]
        form = @regs[ins.v0] < @limit ? "mul1" : "mul4"
        if add.op == :add && add.v0 == ins.dst && add.k1 == LLOP_IMM && @constants[add.v1] != nil && @tune.prefer?(@fc.is_macho, form + "-madd", form + "-split", true)
          @a.madd_x(@regs[add.dst], @regs[ins.v0], @constants[ins.v1], @constants[add.v1])
          i += 1
          next
      emit_op(ins)
    @moves.each ->(pair)
      @a.mov_r(pair[0], pair[1])
    if @post != nil
      @a.subs_i(@limit, @limit, 1)
      @a.b_cond(CC_NE, repeat)
    else
      @a.cmp_r(@regs[@cmp.v0], @limit)
      @a.b_cond(@again, repeat)
    @a.add_i(R_SP, R_SP, @period * 8) if lookup == :words
    if @deferred != nil
      state = @regs[@deferred[0]]
      @a.and_xi(state, state, @steps[2].v1)
    @outputs.each ->(id)
      @fc.store_val64(id, @regs[id])
    @a.b(done)

# Borrow callee-saved homes already paid for by this function but idle
# throughout a single-entry loop. Internal edges use the regional bank.
# Every exit restores the global mapping before its parallel copies.
+ LLA64CallLoop
  ro :region, :append_state, :append_misses

  -> new(@fc, @head)
    @ir = @fc.fn_ir
    @a = @fc.a
    @slots = @ir.val_slot
    @bank = @fc.slot_reg_g

  # A preheader can be emitted later than the loop. Walk backwards
  # separately from each pending predecessor. Commit only a complete
  # region whose incoming paths all lead back to the bound header.
  -> collect_latch?(latch, preds)
    queue = [latch]
    pending = {}
    blocks = []
    while !queue.empty?()
      id = queue.pop()
      next if @inside[id] || pending[id]
      return false if id == 0 || @a.labels[@fc.blk_labels[id]] >= 0 || preds[id].empty?()
      return false unless @fc.region_block_available?(id)
      pending[id] = true
      blocks.push(@ir.blocks[id])
      preds[id].each ->(pred)
        queue.push(pred) if !@inside[pred]
    blocks.each ->(block)
      @inside[block.id] = true
      @region.push(block)
    true

  -> collect?
    preds = @fc.call_predecessors()
    @inside = {}
    @inside[@head.id] = true
    @region = []
    found = false
    preds[@head.id].each ->(id)
      next if id != @head.id && @a.labels[@fc.blk_labels[id]] >= 0
      found = true if collect_latch?(id, preds)
    return false if !found
    @region = @region.reverse()
    @exits = 0
    @parts = [@head] + @region
    @parts.each ->(part)
      return false if part.insts.empty?()
      term = part.insts.last()
      return false if term.op != :br && term.op != :cond_br && term.op != :switch
      i = 0
      while term.succ_at(i) >= 0
        @exits += 1 if !@inside[term.succ_at(i)]
        i += 1
    @exits > 0

  # A simple pre-test can bypass the entire save/restore on zero
  # trips. Other headers execute once per visit under the new mapping.
  -> pretest?
    return false if @head.insts.size() != 2 || @region.empty?()
    @cmp = @head.insts[0]
    br = @head.insts[1]
    return false if @cmp.op != :icmp || @cmp.ty != LLTY_I64 || @cmp.k0 != LLOP_VAL
    return false if @cmp.k1 != LLOP_VAL && @cmp.k1 != LLOP_IMM
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != @cmp.dst || @ir.val_uses[@cmp.dst] != 1
    return false if @inside[br.v1] == @inside[br.v2]
    @entry = @inside[br.v1] ? br.v1 : br.v2
    @exit = @inside[br.v1] ? br.v2 : br.v1
    return false if @entry == @head.id
    @again = lla64_icmp_cc(@cmp.pred)
    @again = @again ^ 1 if @entry == br.v2
    # A diamond can put an arm before the entry in reverse walk order.
    if @region[0].id != @entry
      i = 1
      while @region[i].id != @entry
        i += 1
      @region[i] = @region[0]
      @region[0] = @ir.blocks[@entry]
    true

  -> touch(id, weight, write = false)
    sl = @slots[id]
    # Even another SSA value sharing the limit's slot rules it out.
    @bound = nil if sl == @bound && @used[sl]
    @used[sl] = true
    return if sl < 0 || @bank[sl] != nil || @ir.slot_is_fp[sl] != false
    # Count reads by SSA value, including narrower values sharing this
    # home. The regional register is restored by slot on every exit.
    if write
      @defined[id] = true
    else
      @reads[id] = (@reads[id] || 0) + 1
    ty = @ir.val_tys[id]
    return if ty != LLTY_I64 && ty != LLTY_PTR
    @costs[sl] = 0 if @costs[sl] == nil
    @costs[sl] += weight

  # Cache the header only if every effect is an inline literal append
  # to one loop-invariant SSA value. A PHI can change the receiver on a
  # backedge even when all calls name the same operand.
  -> literal_appends?()
    return false if !@fc.do_peephole || !@fc.opt_cfg.pass_enabled?("licm")
    receiver = nil
    @parts.each ->(part)
      part.insts.each ->(ins)
        next if ins.op == :br || ins.op == :cond_br || ins.op == :switch || ins.pure?()
        return false if ins.op != :call || ins.k0 != LLOP_SYM || @fc.mod_info.sym_list[ins.v0] != "w_strbuf_append"
        return false if !@fc.direct_gpr_args?(ins) || @fc.append_literal_bytes(ins) == nil
        arg = ins.extra[0]
        return false if arg[1] != LLOP_VAL || (receiver != nil && receiver != arg[2])
        receiver = arg[2]
    return false if receiver == nil
    @parts.each ->(part)
      part.phis.each ->(ph)
        return false if ph.dst == receiver
      part.insts.each ->(ins)
        return false if ins.dst == receiver
    true

  # The scalar result of a call is already in the first argument
  # register. Keep it there around a single-call backedge if all PHI
  # moves coalesce and nothing else needs it until the next iteration.
  -> feedback_value
    return nil if !@pretest || @region.size() != 1 || @head.phis.size() != 2
    part = @region[0]
    return nil if !part.phis.empty?() || !@fc.identity_edge?(part.id, @head)
    code = part.insts
    n = code.size()
    return nil if n < 3 || code[n - 1].op != :br || code[n - 1].succ_at(0) != @head.id
    call = code[0]
    return nil if call.op != :call || call.k0 != LLOP_SYM || call.ty != LLTY_I64 || call.dst < 0
    return nil if call.extra == nil || call.extra.size() != 1 || !@fc.direct_gpr_args?(call)
    arg = call.extra[0]
    return nil if arg[0] != LLTY_I64 || arg[1] != LLOP_VAL
    state = @head.phis[0]
    iv = @head.phis[1]
    if state.dst != arg[2]
      state = @head.phis[1]
      iv = @head.phis[0]
    return nil if state.dst != arg[2] || iv.dst != @cmp.v0 || state.ty != LLTY_I64
    slot = @slots[state.dst]
    return nil if slot == @slots[iv.dst] || (@cmp.k1 == LLOP_VAL && @slots[@cmp.v1] == slot)
    next_iv = code[n - 2]
    return nil if !(next_iv.op in (:add :sub)) || next_iv.k0 != LLOP_VAL || next_iv.v0 != iv.dst || next_iv.k1 != LLOP_IMM
    return nil if next_iv.dst != @fc.phi_arg(iv, part.id)[2]
    update = @fc.phi_arg(state, part.id)[2]
    return nil if update != code[n - 3].dst || @ir.val_uses[update] != 1
    # Other operations must not refer to the pre-call value. Avoid
    # calls, out-of-line helpers and instructions with fixed registers.
    buf = [0, 0, 0, 0]
    i = 1
    while i < n - 2
      ins = code[i]
      return nil if !(ins.op in (:and :or :xor :icmp :select :add :sub))
      return nil if ins.ty != LLTY_I64 || ins.dst < 0 || (@slots[ins.dst] == slot && ins.dst != update)
      count = ins.collect_val_uses(buf, -1)
      return nil if count < 0
      j = 0
      while j < count
        return nil if @slots[buf[j]] == slot
        j += 1
      i += 1
    state.dst

  -> match?
    return false if @head.id == 0 || @fc.has_returns_twice || @ir.is_preserve_most || @fc.omit_frame
    return false if @fc.used_cs_g.empty?() || @fc.save_off < @fc.local_base + @ir.phi_stage_off
    return false unless collect?()
    @pretest = pretest?()
    @bound = @pretest && @cmp.k1 == LLOP_VAL ? @slots[@cmp.v1] : nil
    # Estimate four iterations of actual reads and writes, including
    # invariants and local temporaries. A nested recurrence earns extra
    # weight. Never displace a home used anywhere on an internal edge.
    @used = {}
    @costs = {}
    @defined = {}
    @reads = {}
    buf = [0, 0, 0, 0]
    @parts.each ->(part)
      part.phis.each ->(ph)
        touch(ph.dst, 0, true)
        ph.extra.each ->(edge)
          next if !@inside[edge[0]]
          touch(edge[2], 4) if edge[1] == LLOP_VAL
          touch(ph.dst, part.id != @head.id && edge[0] >= part.id ? 8 : 4, true)
      part.insts.each ->(ins)
        return false if ins.op == :call_asm
        touch(ins.dst, 4, true) if ins.dst >= 0
        n = ins.collect_val_uses(buf, -1)
        return false if n < 0
        i = 0
        while i < n
          touch(buf[i], 4)
          i += 1
    wanted = []
    @costs.keys().each ->(sl)
      net = @costs[sl] - 4 - (@exits - 1)
      wanted.push([sl, net]) if net > 0
    wanted = lla64_sort_slot_candidates(wanted)
    @moves = []
    spare = []
    @bank.keys().each ->(sl)
      r = @bank[sl]
      next if r == nil || r < R_X19 || r > R_X27 || @used[sl] || !@fc.used_cs_g.include?(r)
      if @moves.size() < wanted.size()
        @moves.push([sl, wanted[@moves.size()][0], r])
      else
        spare.push([sl, nil, r])
        break if spare.size() == 2
    if spare.size() == 2 && @pretest && literal_appends?()
      @append_state = [spare[0][2], spare[1][2]]
      @append_misses = []
      @moves.push(spare[0])
      @moves.push(spare[1])
    # In an already promoted loop, trade a single independent load
    # at the latch for keeping another hot value live through calls.
    # The zero-trip check still reads the original register.
    if !@moves.empty?() && @bound != nil && @moves.size() < wanted.size()
      reg = @bank[@bound]
      if reg != nil && reg >= R_X19 && reg <= R_X27 && @fc.used_cs_g.include?(reg)
        @moves.push([@bound, wanted[@moves.size()][0], reg])
        @displaced = reg
    @feedback = feedback_value()
    if !@moves.empty?()
      # A read-only input or a definition consumed entirely in the
      # loop never needs a writeback. An outgoing PHI operand counts
      # as an external use, including on an early exit. Keep the entry
      # load for any escaping slot that a path might leave unchanged.
      @writeback = {}
      @reload = {}
      @defined.keys().each ->(id)
        if @ir.val_uses[id] != (@reads[id] || 0)
          @writeback[@slots[id]] = true
          @reload[@slots[id]] = true
      @reads.keys().each ->(id)
        @reload[@slots[id]] = true if !@defined[id]
      @head.phis.each ->(ph)
        @reload[@slots[ph.dst]] = true
    @feedback != nil || !@moves.empty?()

  -> compare
    lhs = @fc.reg_op64(R_X9, @cmp.k0, @cmp.v0)
    if @cmp.k1 == LLOP_IMM && @cmp.v1 >= 0 && @cmp.v1 < 4096
      @a.cmp_i(lhs, @cmp.v1)
    else
      @a.cmp_r(lhs, @fc.reg_op64(R_X10, @cmp.k1, @cmp.v1))

  # Do not defer a regional copy to the function's PHI thunks.
  -> target(pred, succ)
    if @inside[succ] && @fc.identity_edge?(pred, @ir.blocks[succ])
      return @labels[succ]
    label = @a.new_label()
    @edges.push([pred, succ, label])
    label

  -> restore
    @moves.each ->(pair)
      @fc.store_word_slot(pair[2], pair[1]) if pair[1] != nil && @writeback[pair[1]]
      @a.ldr_x(pair[2], R_SP, @fc.local_base + pair[0])

  -> emit
    if @pretest
      done = @fc.branch_target_label(@head.id, @exit)
      compare()
      @a.b_cond_far(@again ^ 1, done)
    @moves.each ->(pair)
      @a.str_x(pair[2], R_SP, @fc.local_base + pair[0])
      if pair[1] == nil
        # Zero capacity forces the first real append to populate both
        # fields. Do not dereference a buffer on an untaken path.
        @a.movz_x(pair[2], 0)
      else
        @fc.load_word_slot(pair[2], pair[1]) if @reload[pair[1]]
        @bank[pair[1]] = pair[2]
    @bank[@bound] = nil if @displaced != nil
    if @feedback != nil
      slot = @slots[@feedback]
      @fc.load_op64(R_X0, LLOP_VAL, @feedback)
      @feedback_home = @bank[slot]
      @bank[slot] = R_X0
    @edges = []
    @labels = {}
    @parts.each ->(part)
      @labels[part.id] = @a.new_label()
    saved = @fc.fallthrough_bid
    @fc.call_region = self
    @fc.emit_phi_moves_for_edge(@head.id, @entry) if @pretest
    body = @pretest ? @region : @parts
    i = 0
    body.each ->(part)
      i += 1
      # A rotated loop jumps to the first body block, bypassing the
      # header's one-time test and register saves.
      if i == 1
        @a.bind_loop(@labels[part.id])
      else
        @a.bind(@labels[part.id])
      # The final block may fall through only to an emitted pre-test.
      @fc.fallthrough_bid = i < body.size() ? body[i].id : (@pretest ? @head.id : -1)
      @fc.emit_block(part.id, part)
    if @pretest
      @a.bind(@labels[@head.id])
      compare()
      @a.b_cond(@again, target(@head.id, @entry))
      if @feedback != nil
        @bank[@slots[@feedback]] = @feedback_home
        @fc.store_val64(@feedback, R_X0)
      restore()
      @a.b(done)
    # The initial append and growth both return the buffer in x0.
    # Reload after the call since reallocation may change capacity.
    if @append_state != nil
      @append_misses.each ->(miss)
        @a.bind(miss[0])
        @a.mov_imm64(R_X1, miss[2])
        @a.bl_sym(miss[3])
        @a.and_xi(R_X2, R_X0, -16)
        @a.ldp_x(@append_state[0], @append_state[1], R_X2, 16)
        @a.b(miss[1])
    @edges.each ->(edge)
      next if !@inside[edge[1]]
      @a.bind(edge[2])
      @fc.emit_phi_moves_for_edge(edge[0], edge[1])
      @a.b(@labels[edge[1]])
    @bank[@bound] = @displaced if @displaced != nil
    @fc.call_region = nil
    @fc.fallthrough_bid = saved
    @moves.each ->(pair)
      @bank[pair[1]] = nil if pair[1] != nil
    @edges.each ->(edge)
      next if @inside[edge[1]]
      @a.bind(edge[2])
      restore()
      @a.b(@fc.branch_target_label(edge[0], edge[1]))
