# Vectorize independent, bounded searches. The outer loop sums how
# many iterations each inner loop took. The inner loop has FP state
# and exits on a comparison or an integer limit. Only the counts are
# reduced: each lane computes the original sequence of FP operations.
use ./ll_opt
use ./a64

+ LLA64CountLoop
  ro :region

  -> new(@fc, @head)
    @ir = @fc.fn_ir
    @a = @fc.a
    @publish = nil

  -> counter(head)
    return nil if head.insts.size() != 2
    cmp = head.insts[0]; br = head.insts[1]
    return nil if cmp.op != :icmp || cmp.ty != LLTY_I64 || (cmp.pred != :slt && cmp.pred != :ult)
    return nil if cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_IMM || cmp.v1 <= 0
    return nil if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst || @ir.val_uses[cmp.dst] != 1
    found = nil
    head.phis.each ->(ph)
      found = ph if ph.dst == cmp.v0 && ph.ty == LLTY_I64
    found

  -> initial(ph, back, value)
    return nil if ph.extra.size() != 2
    i = ph.extra[0][0] == back.id ? 0 : 1
    edge = ph.extra[i]
    return nil if ph.extra[1 - i][0] == back.id || edge[0] != back.id || edge[1] != LLOP_VAL || edge[2] != value
    ph.extra[1 - i]

  -> unit_step?(ph, back)
    ins = back.insts[back.insts.size() - 2]
    return false if !ll_increments?(ins, ph.dst)
    start = initial(ph, back, ins.dst)
    start != nil && start[1] == LLOP_IMM && start[2] == 0

  # Besides the reduction and the induction variable, no definition
  # in the nest can be used on an exit. Include all PHI edge uses.
  -> private_values?()
    uses = Array.new(@ir.n_vals, 0)
    @head.add_uses(uses)
    @region.each ->(block)
      block.add_uses(uses)
    @local = {}
    i = 0
    while i < @region.size()
      blk = @region[i]
      j = 0
      while j < blk.phis.size()
        id = blk.phis[j].dst
        return false if uses[id] != @ir.val_uses[id]
        @local[id] = true
        j += 1
      j = 0
      while j < blk.insts.size()
        id = blk.insts[j].dst
        if id >= 0
          return false if uses[id] != @ir.val_uses[id]
          @local[id] = true
        j += 1
      i += 1
    true

  -> match?(incoming)
    # Inactive lanes may do extra FP work before the whole group exits.
    return false if @fc.opt_cfg.strict_math
    return false if @fc.has_wide128 || @fc.has_tls_call || @fc.has_inline_asm || @fc.has_returns_twice
    @iv = counter(@head)
    return false if @iv == nil || @head.id == 0 || @head.insts[1].v2 == @head.id || incoming[@head.id] != 2
    @width = @head.insts[0].v1
    return false if @width < 4 || @width > 2147483647 || (@width & 1) != 0
    blocks = @ir.blocks
    @setup = blocks[@head.insts[1].v1]
    n = @setup.insts.size()
    return false if n < 2 || n > 12 || @setup.insts[n - 1].op != :br
    @inner = blocks[@setup.insts[n - 1].v0]
    return false if @inner.phis.size() < 2 || @inner.phis.size() > 5
    @count = counter(@inner)
    return false if @count == nil
    @limit = @inner.insts[0].v1
    return false if @limit > 2147483647
    @test = blocks[@inner.insts[1].v1]
    @finish = blocks[@inner.insts[1].v2]
    nt = @test.insts.size()
    return false if nt < 2 || nt > 16
    pred = @test.insts[nt - 2]; br = @test.insts[nt - 1]
    return false if pred.op != :fcmp || pred.ty != LLTY_F64 || (pred.pred != :ogt && pred.pred != :olt)
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != pred.dst || br.v1 != @finish.id
    @step = blocks[br.v2]
    ns = @step.insts.size()
    return false if ns < 3 || ns > 18 || @step.insts[ns - 1].op != :br || @step.insts[ns - 1].v0 != @inner.id
    nf = @finish.insts.size()
    return false if nf < 3 || nf > 4 || @finish.insts[nf - 1].op != :br || @finish.insts[nf - 1].v0 != @head.id
    @region = [@setup, @inner, @test, @step, @finish]
    seen = [@head.id, @head.insts[1].v2]
    i = 0
    while i < @region.size()
      blk = @region[i]
      return false if blk.id <= @head.id || seen.include?(blk.id)
      seen.push(blk.id)
      return false if blk.id != @inner.id && blk.phis.size() != 0
      need = blk.id == @inner.id || blk.id == @finish.id ? 2 : 1
      return false if incoming[blk.id] != need
      i += 1
    return false if !unit_step?(@iv, @finish) || !unit_step?(@count, @step)
    @acc = @head.phis[@head.phis[0].dst == @iv.dst ? 1 : 0]
    sum = @finish.insts[0]
    return false if @acc.ty != LLTY_I64 || initial(@acc, @finish, sum.dst) == nil
    return false if sum.op != :add || sum.ty != LLTY_I64 || sum.k0 != LLOP_VAL || sum.k1 != LLOP_VAL
    return false if !(sum.v0 == @acc.dst && sum.v1 == @count.dst) && !(sum.v1 == @acc.dst && sum.v0 == @count.dst)
    if nf == 4
      # All paths run a positive, finite number of outer iterations.
      # No other memory or calls are permitted anywhere in the nest.
      st = @finish.insts[1]
      return false if st.op != :store || st.ty != LLTY_I64 || st.guarded_access?() || st.k0 != LLOP_VAL || st.v0 != sum.dst
      return false if st.k1 != LLOP_SYM || @fc.mod_info.sym_kind[st.v1] != LLSYM_DEF_DATA || st.v2 != 0
      @publish = st.v1
    return false if !private_values?()
    if @fc.opt_cfg.pass_enabled?("unroll-loops") && (@width & 3) == 0 && plan?(2)
      return true
    plan?(1)

  # Build the vector operations before emitting any bytes. External
  # values and literals are splatted once, before the outer loop.
  -> fresh
    @nv += 1
    @nv

  -> input(kind, value)
    tbl = @constants
    if kind == LLOP_VAL
      return @values[value] if @values[value] != nil
      return nil if @local[value] || @ir.val_tys[value] != LLTY_F64
      tbl = @external
    elsif kind != LLOP_IMM
      return nil
    if tbl[value] == nil
      tbl[value] = fresh()
      @loads.push([tbl[value], kind, value])
    tbl[value]

  -> arithmetic?(seq, blk, n)
    i = 0
    while i < n
      ins = blk.insts[i]
      return false if ins.ty != LLTY_F64 || ins.dst < 0
      op = ins.op
      dst = fresh()
      if op == :sitofp && blk.id == @setup.id && ins.k0 == LLOP_VAL && ins.v0 == @iv.dst && ins.ty2 == LLTY_I64
        seq.push([:index, dst])
      elsif op == :intrinsic && (ins.pred == "fmuladd.f64" || ins.pred == "fma.f64") && ins.extra.size() == 3
        args = ins.extra
        x = input(args[0][1], args[0][2])
        y = input(args[1][1], args[1][2])
        z = input(args[2][1], args[2][2])
        return false if x == nil || y == nil || z == nil
        seq.push([:fma, dst, x, y, z])
      elsif op == :fmul || op == :fadd || op == :fsub || (op == :fdiv && blk.id == @setup.id) || op == :fcmp
        x = input(ins.k0, ins.v0)
        y = input(ins.k1, ins.v1)
        return false if x == nil || y == nil
        if op == :fcmp
          return false if blk.id != @test.id || i != n - 1
          if ins.pred == :olt
            seq.push([op, dst, y, x])
          else
            seq.push([op, dst, x, y])
        else
          seq.push([op, dst, x, y])
      else
        return false
      @values[ins.dst] = dst
      i += 1
    true

  -> group?()
    @values = {}
    return false if !arithmetic?(@init, @setup, @setup.insts.size() - 1)
    mask = fresh()
    @init.push([:active, mask])
    updates = []
    i = 0
    while i < @inner.phis.size()
      ph = @inner.phis[i]
      i += 1
      next if ph.dst == @count.dst
      return false if ph.ty != LLTY_F64 || ph.extra.size() != 2
      j = ph.extra[0][0] == @setup.id ? 0 : 1
      init = ph.extra[j]; back = ph.extra[1 - j]
      return false if init[0] != @setup.id || back[0] != @step.id || back[1] != LLOP_VAL
      src = input(init[1], init[2])
      return false if src == nil
      dst = fresh()
      @init.push([:copy, dst, src])
      @values[ph.dst] = dst
      updates.push([dst, back[2]])
    return false if !arithmetic?(@body, @test, @test.insts.size() - 1)
    @body.push([:clear, mask, mask, @values[@test.insts[@test.insts.size() - 2].dst]])
    @body.push([:sum, @total, @total, mask])
    step_start = @nv
    return false if !arithmetic?(@body, @step, @step.insts.size() - 2)
    i = 0
    while i < updates.size()
      # Only fresh results of the step may feed the backedge. This
      # makes the PHI moves independent, including swaps of old inputs.
      update = updates[i]
      src = @values[update[1]]
      return false if src == nil || src <= step_start
      @body.push([:copy, update[0], src])
      i += 1
    @masks.push(mask)
    true

  # Assign scratch vectors by last use. Inputs from before a loop
  # stay reserved throughout it. Use fewer groups rather than spill.
  -> allocate?(seq)
    last = {}
    i = 0
    while i < seq.size()
      op = seq[i]
      j = 1
      while j < op.size()
        last[op[j]] = i
        j += 1
      i += 1
    i = 0
    while i < seq.size()
      op = seq[i]
      dst = op[1]
      if @regs[dst] == nil
        return false if @pool.size() == 0
        @regs[dst] = @pool.pop()
      j = 1
      while j < op.size()
        id = op[j]
        if last[id] == i && !@pinned[id]
          @pool.push(@regs[id])
          last[id] = -1
        j += 1
      i += 1
    true

  -> plan?(groups)
    @nv = 0
    @loads = []; @init = []; @body = []; @masks = []
    @constants = {}; @external = {}
    @total = fresh()
    i = 0
    while i < groups
      return false if !group?()
      i += 1
    @pool = [0, 1, 2, 3, 4, 5, 6, 7, 17, 18, 19, 20, 21, 22, 23, 24]
    # v16 tests the active lanes. The leaf pool can hold live-through
    # values, so only borrow unused registers from it.
    occupied = @fc.slot_reg_f.values()
    i = 25
    while i <= 31
      @pool.push(i) if !occupied.include?(i)
      i += 1
    @regs = Array.new(@nv + 1, nil)
    @pinned = Array.new(@nv + 1, false)
    @regs[@total] = @pool.pop()
    i = 0
    while i < @loads.size()
      return false if @pool.size() == 0
      @regs[@loads[i][0]] = @pool.pop()
      @pinned[@loads[i][0]] = true
      i += 1
    @body.each ->(op)
      j = 1
      while j < op.size()
        @pinned[op[j]] = true
        j += 1
    return false if !allocate?(@init)
    i = 1
    while i <= @nv
      @pinned[i] = @regs[i] != nil
      i += 1
    allocate?(@body)

  -> emit_ops(seq)
    seq.each ->(op)
      kind = op[0]
      dst = @regs[op[1]]
      if kind == :index
        @a.dup_2d_g(dst, R_X9)
        @a.add_i(R_X12, R_X9, 1)
        @a.ins_d_lane1_x(dst, R_X12)
        @a.scvtf_2d(dst, dst)
      elsif kind == :active
        @a.cmeq_2d(dst, dst, dst)
        @a.add_i(R_X9, R_X9, 2)
      else
        x = @regs[op[2]]
        y = op.size() > 3 ? @regs[op[3]] : x
        if kind == :fadd
          @a.fadd_2d(dst, x, y)
        elsif kind == :fsub
          @a.fsub_2d(dst, x, y)
        elsif kind == :fmul
          @a.fmul_2d(dst, x, y)
        elsif kind == :fdiv
          @a.fdiv_2d(dst, x, y)
        elsif kind == :fma
          z = @regs[op[4]]
          @a.orr_16b(dst, z, z)
          @a.fmla_2d(dst, x, y)
        elsif kind == :copy
          @a.orr_16b(dst, x, x)
        elsif kind == :fcmp
          @a.fcmgt_2d(dst, x, y)
        elsif kind == :clear
          @a.bic_16b(dst, x, y)
        elsif kind == :sum
          @a.sub_2d(dst, x, y)
    nil

  -> emit
    done = @fc.branch_target_label(@head.id, @head.insts[1].v2)
    @loads.each ->(item)
      reg = @regs[item[0]]
      @fc.load_op_f64(reg, item[1], item[2])
      @a.dup_2d_elt0(reg, reg)
    sum = @regs[@total]
    @a.movi_zero_16b(sum)
    @a.mov_imm64(R_X11, @width)
    @a.movz_x(R_X9, 0)
    outer = @a.new_label()
    inner = @a.new_label()
    next_group = @a.new_label()
    @a.bind_loop(outer)
    emit_ops(@init)
    @a.mov_imm64(R_X10, @limit)
    @a.bind_loop(inner)
    emit_ops(@body)
    # A lane contributes one until its first successful exit test.
    # The sum of two all-ones/zero masks is zero only if both are off.
    test = @regs[@masks[0]]
    if @masks.size() == 2
      @a.orr_16b(R_D16, test, @regs[@masks[1]])
      test = R_D16
    @a.addp_d(R_D16, test)
    @a.fmov_x_d(R_X12, R_D16)
    @a.cbz_x(R_X12, next_group)
    @a.subs_i(R_X10, R_X10, 1)
    @a.b_cond(CC_NE, inner)
    @a.bind(next_group)
    @a.cmp_r(R_X9, R_X11)
    @a.b_cond(CC_NE, outer)
    @a.addp_d(R_D16, sum)
    @a.fmov_x_d(R_X10, R_D16)
    @fc.load_op64(R_X12, LLOP_VAL, @acc.dst)
    @a.add_r(R_X10, R_X10, R_X12)
    if @publish != nil
      @fc.load_op64(R_X12, LLOP_SYM, @publish, LLTY_PTR)
      @a.str_x(R_X10, R_X12, 0)
    @fc.commit_dst64(@acc.dst, R_X10)
    @fc.commit_dst64(@iv.dst, R_X11)
    @a.b(done)
    nil
