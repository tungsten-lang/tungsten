# A row of independent strided dot products. Only vectorize across
# columns. Every lane runs the original increasing-k recurrence, with
# the original rounding point and the beta == 0 no-read contract.
use ./ll_opt
use ./a64

+ LLA64DotRow
  -> new(@ir, @a)
    @bits = @ir.param_tys[8] == LLTY_I64

  -> binary?(ins, op, ty, x, y)
    ins.op == op && ins.ty == ty && ins.k0 == LLOP_VAL && ins.v0 == x && ins.k1 == LLOP_VAL && ins.v1 == y

  -> index?(ins, base, index)
    return false if ins.op != :gep || ins.k0 != LLOP_VAL || ins.v0 != base || ins.v1 != 0 || ins.extra == nil || ins.extra.size() != 1
    term = ins.extra[0]
    term[0] == LLOP_VAL && term[1] == index && term[2] == (1 << @shift)

  -> load?(ins, ptr)
    ins.op == :load && ins.ty == @ty && ins.k0 == LLOP_VAL && ins.v0 == ptr && ins.v2 == 0 && !ins.guarded_access?()

  -> cast?(ins, op, ty, v)
    ins.op == op && ins.ty == ty && ins.k0 == LLOP_VAL && ins.v0 == v && ins.ty2 == (ty == LLTY_F64 ? LLTY_F32 : LLTY_F64)

  -> incoming?(ph, ty, pred, kind, start, latch, value)
    return false if ph.ty != ty || ph.extra.size() != 2
    x = ph.extra[0]; y = ph.extra[1]
    if x[0] != pred
      x = ph.extra[1]; y = ph.extra[0]
    x[0] == pred && x[1] == kind && x[2] == start && y[0] == latch && y[1] == LLOP_VAL && y[2] == value

  -> counted?(head, pred, latch, bound)
    return false if head.insts.size() != 2 || latch.insts.size() < 2
    tail = latch.insts
    inc = tail[tail.size() - 2]; back = tail[tail.size() - 1]
    return false if back.op != :br || back.v0 != head.id
    ph = head.phis[0]
    return false if !incoming?(ph, LLTY_I64, pred, LLOP_IMM, 0, latch.id, inc.dst)
    return false if inc.op != :add || inc.ty != LLTY_I64 || inc.k0 != LLOP_VAL || inc.v0 != ph.dst || inc.k1 != LLOP_IMM || inc.v1 != 1
    cmp = head.insts[0]; br = head.insts[1]
    return false if !binary?(cmp, :icmp, LLTY_I64, ph.dst, bound) || cmp.pred != :slt
    br.op == :cond_br && br.k0 == LLOP_VAL && br.v0 == cmp.dst

  -> dot?(ops, p, sum, base)
    return false if ops.size() != (@single ? 13 : 9)
    return false if !binary?(ops[0], :mul, LLTY_I64, p, 5) || !binary?(ops[1], :mul, LLTY_I64, p, 6)
    return false if !index?(ops[2], 0, ops[0].dst) || !index?(ops[3], base, ops[1].dst)
    return false if !load?(ops[4], ops[2].dst) || !load?(ops[5], ops[3].dst)
    args = [ops[4].dst, ops[5].dst, sum]
    fma = ops[@single ? 9 : 6]
    return false if fma.op != :intrinsic || fma.ty != LLTY_F64 || (fma.pred != "fmuladd.f64" && fma.pred != "fma.f64")
    return false if fma.extra == nil || fma.extra.size() != 3
    i = 0
    while i < 3
      v = args[i]
      if @single
        return false if !cast?(ops[6 + i], :fpext, LLTY_F64, v)
        v = ops[6 + i].dst
      arg = fma.extra[i]
      return false if arg[0] != LLTY_F64 || arg[1] != LLOP_VAL || arg[2] != v
      i += 1
    !@single || cast?(ops[10], :fptrunc, LLTY_F32, fma.dst)

  # Walk edges, independent of the order of blocks and SSA numbers.
  # Check every instruction, including the scale/add and store arms.
  -> match?()
    blocks = @ir.blocks
    return false if @ir.is_preserve_most || @ir.ret_ty != LLTY_I64 || blocks.size() != 9
    return false if @ir.param_tys[8] != @ir.param_tys[9]
    i = 0
    while i < 8
      t = @ir.param_tys[i]
      return false if t != LLTY_I64 && (i >= 3 || t != LLTY_PTR)
      i += 1
    e = blocks[0].insts
    return false if e.size() < 2 || e[e.size() - 1].op != :br
    outer = blocks[e[e.size() - 1].v0]
    return false if outer.phis.size() != 1 || outer.insts.size() != 2 || outer.insts[1].op != :cond_br
    j = outer.phis[0].dst
    start = blocks[outer.insts[1].v1]
    done = blocks[outer.insts[1].v2]
    return false if done.insts.size() != 1 || done.insts[0].op != :ret || done.insts[0].k0 != LLOP_IMM || done.insts[0].v0 != 0
    s = start.insts
    return false if s.size() != 3 || s[2].op != :br || !binary?(s[0], :mul, LLTY_I64, j, 7)
    inner = blocks[s[2].v0]
    return false if inner.phis.size() != 2 || inner.insts.size() != 2 || inner.insts[1].op != :cond_br
    @ty = inner.phis[1].ty
    @single = @ty == LLTY_F32
    @shift = @single ? 2 : 3
    return false if !@single && @ty != LLTY_F64
    return false if !index?(s[1], 1, s[0].dst)
    alpha = 8; beta = 9
    if @bits
      return false if e.size() != 4
      i = 0
      while i < 2
        cast = e[i]
        return false if cast.op != :bitcast || cast.ty != LLTY_F64 || cast.ty2 != LLTY_I64 || cast.k0 != LLOP_VAL || cast.v0 != 8 + i
        i += 1
      alpha = e[0].dst; beta = e[1].dst
    else
      return false if @ir.param_tys[8] != @ty || e.size() != (@single ? 4 : 2)
    zero = e[@bits ? 2 : 0]
    return false if zero.op != :fcmp || zero.ty != (@bits ? LLTY_F64 : @ty) || zero.pred != :oeq || zero.k0 != LLOP_VAL || zero.v0 != beta || zero.k1 != LLOP_IMM || zero.v1 != 0
    if @single && !@bits
      return false if !cast?(e[1], :fpext, LLTY_F64, alpha) || !cast?(e[2], :fpext, LLTY_F64, beta)
      alpha = e[1].dst; beta = e[2].dst
    step = blocks[inner.insts[1].v1]
    finish = blocks[inner.insts[1].v2]
    sum = inner.phis[1].dst
    return false if !counted?(inner, start.id, step, 4) || !dot?(step.insts, inner.phis[0].dst, sum, s[1].dst)
    return false if !incoming?(inner.phis[1], @ty, start.id, LLOP_IMM, 0, step.id, step.insts[step.insts.size() - 3].dst)
    f = finish.insts
    off = @single ? 1 : 0
    return false if f.size() != 3 + off || !index?(f[0], 2, j)
    if @single
      return false if !cast?(f[1], :fpext, LLTY_F64, sum)
      sum = f[1].dst
    scaled = f[1 + off]
    return false if !binary?(scaled, :fmul, LLTY_F64, alpha, sum)
    br = f[2 + off]
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != zero.dst
    write = blocks[br.v1]
    extra = blocks[br.v2]
    g = extra.insts
    return false if g.size() != 4 + off || !load?(g[0], f[0].dst) || g[3 + off].op != :br || g[3 + off].v0 != write.id
    return false if @single && !cast?(g[1], :fpext, LLTY_F64, g[0].dst)
    return false if !binary?(g[1 + off], :fmul, LLTY_F64, beta, g[off].dst) || !binary?(g[2 + off], :fadd, LLTY_F64, scaled.dst, g[1 + off].dst)
    return false if write.phis.size() != 1 || write.insts.size() != 3 + off || !counted?(outer, 0, write, 3)
    result = write.phis[0]
    return false if !incoming?(result, LLTY_F64, finish.id, LLOP_VAL, scaled.dst, extra.id, g[2 + off].dst)
    value = result.dst
    if @single
      return false if !cast?(write.insts[0], :fptrunc, LLTY_F32, value)
      value = write.insts[0].dst
    store = write.insts[off]
    return false if !binary?(store, :store, @ty, value, f[0].dst) || store.guarded_access?() || store.v2 != 0
    blocks[0].phis.size() == 0 && start.phis.size() == 0 && step.phis.size() == 0 && finish.phis.size() == 0 && extra.phis.size() == 0 && done.phis.size() == 0

  # End addresses are exclusive. Bound dimensions and strides to
  # 28 bits before multiplying, and reject wrapping pointer additions.
  -> disjoint(base, stride, columns, slow)
    a = @a
    ok = a.new_label()
    a.sub_i(10, 4, 1)
    a.mul_x(10, 10, stride)
    if columns
      a.sub_i(11, 3, 1)
      a.madd_x(10, 11, 7, 10)
    a.add_i(10, 10, 1)
    a.adds_r(10, base, 10, @shift)
    a.b_cond(CC_HS, slow)
    a.cmp_r(9, base)
    a.b_cond(CC_LS, ok)
    a.cmp_r(10, 2)
    a.b_cond(CC_HI, slow)
    a.bind(ok)

  -> load_columns(base)
    i = 0
    while i < (@single ? 4 : 8)
      @a.ldp_q(24 + i, 25 + i, base, i * 16)
      i += 2
    # Widen backwards so the unpacked columns reuse the packed registers.
    if @single
      i = 3
      while i >= 0
        @a.fcvtl2_2d_4s(25 + i * 2, 24 + i)
        @a.fcvtl_2d_2s(24 + i * 2, 24 + i)
        i -= 1

  -> round_pair(reg)
    @a.fcvtn_2s_2d(reg, reg)
    @a.fcvtl_2d_2s(reg, reg)

  # A transposed right operand has adjacent k samples. Load two
  # samples from each of two columns, transpose this 2x2 block, and
  # accumulate the two contributions in sequence. Four address
  # chains keep independent loads available while the FMAs run.
  -> transpose_dot
    a = @a
    pair = a.new_label()
    a.bind_loop(pair)
    if @single
      a.ldr_d(2, 9)
      a.fcvtl_2d_2s(2, 2)
    else
      a.ldr_q(2, 9)
    a.add_i(9, 9, 2 << @shift)
    a.mov_r(12, 10)
    a.add_r(13, 12, 7, @shift + 2)
    a.add_r(14, 13, 7, @shift + 2)
    a.add_r(15, 14, 7, @shift + 2)
    i = 0
    while i < 8
      base = 12 + (i % 4)
      acc = 16 + (i % 4) * 2 + i / 4
      j = 0
      while j < 2
        if @single
          a.ldr_d(5 + j, base)
          a.fcvtl_2d_2s(5 + j, 5 + j)
        else
          a.ldr_q(5 + j, base)
        a.add_r(base, base, 7, @shift) if i < 4 || j == 0
        j += 1
      a.zip1_2d(7, 5, 6)
      a.zip2_2d(5, 5, 6)
      a.fmla_2d_lane0(acc, 7, 2)
      round_pair(acc) if @single
      a.fmla_2d_lane1(acc, 5, 2)
      round_pair(acc) if @single
      i += 1
    a.add_i(10, 10, 2 << @shift)
    a.subs_i(11, 11, 2)
    a.b_cond(CC_NE, pair)

  # Emit before the frame. Keep all incoming arguments live for the
  # original scalar path. After each complete stripe, only the B and
  # C pointers and remaining column count change.
  -> emit
    a = @a
    slow = a.new_label()
    stripe = a.new_label()
    dot = a.new_label()
    save = a.new_label()
    valid = a.new_label()
    scale = a.new_label()
    a.cmp_i(7, 1)
    a.b_cond(CC_EQ, valid)
    a.tbnz(4, 0, slow)
    a.cmp_i(5, 1)
    a.b_cond(CC_NE, slow)
    a.cmp_i(6, 1)
    a.b_cond(CC_NE, slow)
    a.bind(valid)
    a.cmp_i(3, 16)
    a.b_cond(CC_LT, slow)
    a.cbz_x(4, slow)
    a.orr_r(10, 3, 4)
    a.orr_r(10, 10, 5)
    a.orr_r(10, 10, 6)
    a.orr_r(10, 10, 7)
    a.lsr_xi(10, 10, 28)
    a.cbnz_x(10, slow)
    a.adds_r(9, 2, 3, @shift)
    a.b_cond(CC_HS, slow)
    disjoint(0, 5, false, slow)
    disjoint(1, 6, true, slow)
    if @bits
      # The two raw i64 scale factors follow the eight GPR arguments.
      a.ldp_x(12, 13, R_SP, 0)
      a.fmov_d_x(3, 12)
      a.fmov_d_x(4, 13)
    elsif @single
      a.fcvt_d_s(3, 0)
      a.fcvt_d_s(4, 1)
    else
      a.fmov_d(3, 0)
      a.fmov_d(4, 1)
    a.bind_loop(stripe)
    a.mov_r(9, 0)
    a.mov_r(10, 1)
    a.mov_r(11, 4)
    i = 0
    while i < 8
      a.movi_zero_16b(16 + i)
      i += 1
    a.cmp_i(7, 1)
    a.b_cond(CC_EQ, dot)
    transpose_dot()
    a.b(scale)
    a.bind_loop(dot)
    if @single
      a.ldr_s(2, 9)
      a.fcvt_d_s(2, 2)
    else
      a.ldr_d(2, 9)
    load_columns(10)
    a.add_r(9, 9, 5, @shift)
    a.add_r(10, 10, 6, @shift)
    i = 0
    while i < 8
      a.fmla_2d_lane0(16 + i, 24 + i, 2)
      i += 1
    if @single
      # A float product is exact in double. Round the new sum to
      # float *each step*, including the last one before scaling.
      i = 0
      while i < 8
        round_pair(16 + i)
        i += 1
    a.subs_i(11, 11, 1)
    a.b_cond(CC_NE, dot)
    a.bind(scale)
    i = 0
    while i < 8
      a.fmul_2d_lane0(16 + i, 16 + i, 3)
      i += 1
    a.fcmp_d0(4)
    a.b_cond(CC_EQ, save)
    load_columns(2)
    i = 0
    while i < 8
      a.fmul_2d_lane0(24 + i, 24 + i, 4)
      a.fadd_2d(16 + i, 16 + i, 24 + i)
      i += 1
    a.bind(save)
    if @single
      i = 0
      while i < 4
        a.fcvtn_2s_2d(16 + i, 16 + 2 * i)
        a.fcvtn2_4s_2d(16 + i, 17 + 2 * i)
        i += 1
    i = 0
    while i < (@single ? 4 : 8)
      a.stp_q(16 + i, 17 + i, 2, i * 16)
      i += 2
    a.add_r(1, 1, 7, @shift + 4)
    a.add_i(2, 2, 16 << @shift)
    a.sub_i(3, 3, 16)
    a.cmp_i(3, 16)
    a.b_cond(CC_GE, stripe)
    a.cbnz_x(3, slow)
    a.mov_r(0, R_XZR)
    a.ret()
    a.bind(slow)
