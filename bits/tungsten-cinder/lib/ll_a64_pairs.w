# Pack two adjacent scalar updates into one NEON operation. Each lane
# starts with one or two loads, computes in FP and ends with a store.
# Stored pairs require private intermediate results. Register pairs
# retain both scalar results for other uses. Match after allocation
# so a live low lane protects its full FP register.
use ./ll_opt
use ./a64

+ LLA64FPPair
  -> new(@fc, @insts, @start)
    @a = @fc.a
    @uses = @fc.fn_ir.val_uses
    @used = 0
    @ops = []
    @packed = nil
    @regs = [0]

  -> adjacent?(a, b, store)
    return false if a.ty != LLTY_F64 || b.ty != LLTY_F64 || a.guarded_access?() || b.guarded_access?()
    return false if a.v2 < -256 || a.v2 > 255 || b.v2 != a.v2 + 8
    if store
      return a.k1 == LLOP_VAL && b.k1 == LLOP_VAL && a.v1 == b.v1
    a.k0 == LLOP_VAL && b.k0 == LLOP_VAL && a.v0 == b.v0

  ro :right_at, :packed_reg

  # A pair of elementwise operations may feed several consumers.
  # Delay the first scalar load past at most three integer address
  # calculations. Both bases remain live through the upper loads.
  -> match_values?
    # TLS helpers and explicit vector code can change the high lane.
    return false if @fc.has_tls_call || @fc.has_wide128 || @fc.has_returns_twice
    @right_at = @start + 1
    while @right_at < @start + 4
      ins = @insts[@right_at]
      break if ins.op == :load
      return false if ins.op != :gep && !(ins.op == :add && ins.ty == LLTY_I64)
      @right_at += 1
    return false if @right_at + 5 > @insts.size()
    @lo = @insts[@right_at + 1]
    @hi = @insts[@right_at + 4]
    op = @lo.op
    return false if op != :fsub && op != :fadd && op != :fmul
    return false if @hi.op != op || @lo.ty != LLTY_F64 || @hi.ty != LLTY_F64
    @left = @insts[@start]
    @right = @insts[@right_at]
    x = @insts[@right_at + 2]
    y = @insts[@right_at + 3]
    return false if @right.op != :load || x.op != :load || y.op != :load
    return false if !adjacent?(@left, x, false) || !adjacent?(@right, y, false)
    return false if @uses[@right.dst] != 1 || @uses[x.dst] != 1 || @uses[y.dst] != 1
    return false if @lo.k0 != LLOP_VAL || @lo.k1 != LLOP_VAL || @lo.v0 != @left.dst || @lo.v1 != @right.dst
    return false if @hi.k0 != LLOP_VAL || @hi.k1 != LLOP_VAL || @hi.v0 != x.dst || @hi.v1 != y.dst
    @packed_reg = @fc.dst_reg_fp(@lo.dst)
    @high_reg = @fc.dst_reg_fp(@hi.dst)
    @packed_reg != R_D0 && @high_reg != R_D0 && @packed_reg != @high_reg

  -> emit_values
    a = @fc.reg_op64(R_X9, LLOP_VAL, @left.v0, LLTY_PTR)
    @a.ldur_q(R_D0, a, @left.v2)
    b = @fc.reg_op64(R_X9, LLOP_VAL, @right.v0, LLTY_PTR)
    @a.ldur_q(R_D1, b, @right.v2)
    if @lo.op == :fsub
      @a.fsub_2d(@packed_reg, R_D0, R_D1)
    elsif @lo.op == :fadd
      @a.fadd_2d(@packed_reg, R_D0, R_D1)
    else
      @a.fmul_2d(@packed_reg, R_D0, R_D1)
    # Keep both scalar definitions valid for arbitrary later uses.
    @a.umov_d_lane1(@high_reg, @packed_reg)

  -> holds?(x, y)
    x == @lo.dst && y == @hi.dst

  # Match exactly (x*x) + (y*y). The scalar products must be
  # private and the original addition order remains unchanged.
  -> emit_squares?(i)
    return false if i + 3 > @insts.size()
    x = @insts[i]; y = @insts[i + 1]; sum = @insts[i + 2]
    return false if y.op != :fmul || sum.op != :fadd || sum.ty != LLTY_F64
    return false if x.k0 != LLOP_VAL || x.k1 != LLOP_VAL || x.v0 != @lo.dst || x.v1 != @lo.dst
    return false if y.k0 != LLOP_VAL || y.k1 != LLOP_VAL || y.v0 != @hi.dst || y.v1 != @hi.dst
    return false if @uses[x.dst] != 1 || @uses[y.dst] != 1
    return false if sum.k0 != LLOP_VAL || sum.k1 != LLOP_VAL || sum.v0 != x.dst || sum.v1 != y.dst
    @a.fmul_2d(R_D0, @packed_reg, @packed_reg)
    rd = @fc.dst_reg_fp(sum.dst)
    @a.faddp_d(rd, R_D0)
    @fc.store_val_f64(sum.dst, rd)
    true

  # A vector operand is either a corresponding pair of local results
  # or a pair of scalar inputs from before the first load.
  -> operand(k, x, l, y)
    return nil if k != l || (k != LLOP_VAL && k != LLOP_IMM)
    if k == LLOP_VAL
      j = 0
      while j < @width - 1
        lo = @insts[@start + j].dst
        hi = @insts[@start + @width + j].dst
        if x == lo || y == hi
          return nil if x != lo || y != hi
          @used += 1
          return [j]
        return nil if x == hi || y == lo
        j += 1
    [k, x, y]

  -> match?
    # Allow one additional load before arithmetic. Reject intervening
    # calls, control transfers and instructions with no packed lowering.
    @width = 1
    while @width <= 4
      return false if @start + 2 * (@width + 1) > @insts.size()
      ins = @insts[@start + @width]
      break if ins.op == :store
      return false if ins.ty != LLTY_F64
      if ins.op == :load
        return false if @width != 1
      elsif ins.op == :intrinsic
        return false if ins.pred != "fmuladd.f64" && ins.pred != "fma.f64"
      elsif ins.op != :fadd && ins.op != :fsub && ins.op != :fmul
        return false
      @width += 1
    return false if @width < 2 || @width > 4
    @width += 1
    mid = @start + @width
    @load = @insts[@start]
    high = @insts[mid]
    @store = @insts[mid - 1]
    last = @insts[mid + @width - 1]
    return false if high.op != :load || last.op != :store
    return false if !adjacent?(@load, high, false) || !adjacent?(@store, last, true)
    # Every second-lane load moves above the first store. Even a
    # partial overlap or an unknown alias prevents this transformation.
    return false if !ll_disjoint_bytes?(@store.v1, @store.v2, 8, high.v0, high.v2, 8)
    return false if @store.k0 != LLOP_VAL || last.k0 != LLOP_VAL
    return false if @store.v0 != @insts[mid - 2].dst || last.v0 != @insts[mid + @width - 2].dst
    return false if @uses[@load.dst] != 1 || @uses[high.dst] != 1
    j = 1
    while j < @width - 1
      lo = @insts[@start + j]
      hi = @insts[mid + j]
      return false if lo.op != hi.op || hi.ty != LLTY_F64 || @uses[lo.dst] != 1 || @uses[hi.dst] != 1
      if lo.op == :load
        return false if !adjacent?(lo, hi, false)
        return false if !ll_disjoint_bytes?(@store.v1, @store.v2, 8, hi.v0, hi.v2, 8)
        @ops.push([:load, lo])
        j += 1
        next
      z = nil
      if lo.op == :intrinsic
        return false if hi.pred != lo.pred || lo.extra.size() != 3 || hi.extra.size() != 3
        xs = lo.extra; ys = hi.extra
        x = operand(xs[0][1], xs[0][2], ys[0][1], ys[0][2])
        y = operand(xs[1][1], xs[1][2], ys[1][1], ys[1][2])
        z = operand(xs[2][1], xs[2][2], ys[2][1], ys[2][2])
        return false if z == nil
      else
        x = operand(lo.k0, lo.v0, hi.k0, hi.v0)
        y = operand(lo.k1, lo.v1, hi.k1, hi.v1)
      return false if x == nil || y == nil
      @ops.push([lo.op, x, y, z])
      j += 1
    @used == @width - 2

  # v0..v3 hold local results. v4..v6 are temporary operands.
  -> vector(arg, scratch)
    return @regs[arg[0]] if arg.size() == 1
    # FMLA writes its accumulator. Only reuse a read-only operand.
    if @packed != nil && (scratch == R_D5 || scratch == R_D6) && arg[0] == LLOP_VAL && @packed.holds?(arg[1], arg[2])
      return @packed.packed_reg
    lo = @fc.reg_op_fp(scratch, arg[0], arg[1], LLTY_F64)
    if arg[1] == arg[2]
      @a.dup_2d_elt0(scratch, lo)
    else
      hi = @fc.reg_op_fp(R_D4, arg[0], arg[2], LLTY_F64)
      @a.zip1_2d(scratch, lo, hi)
    scratch

  -> emit(packed = nil)
    @packed = packed
    addr = @fc.reg_op64(R_X9, LLOP_VAL, @load.v0, LLTY_PTR)
    @a.ldur_q(R_D0, addr, @load.v2)
    @ops.each ->(step)
      op = step[0]
      if op == :load
        load = step[1]
        ptr = @fc.reg_op64(R_X9, LLOP_VAL, load.v0, LLTY_PTR)
        @a.ldur_q(@regs.size(), ptr, load.v2)
        @regs.push(@regs.size())
        next
      x = vector(step[1], R_D5)
      right = step[2]
      scalar = (op == :fmul || op == :intrinsic) && right.size() == 3 && right[1] == right[2]
      y = scalar ? @fc.reg_op_fp(R_D6, right[0], right[1], LLTY_F64) : vector(right, R_D6)
      dst = @regs.size()
      if op == :intrinsic
        # Only an explicit fused scalar operation permits contraction.
        dst = vector(step[3], dst)
        scalar ? @a.fmla_2d_lane0(dst, x, y) : @a.fmla_2d(dst, x, y)
      elsif op == :fmul
        scalar ? @a.fmul_2d_lane0(dst, x, y) : @a.fmul_2d(dst, x, y)
      elsif op == :fadd
        @a.fadd_2d(dst, x, y)
      else
        @a.fsub_2d(dst, x, y)
      @regs.push(dst)
    dest = @fc.reg_op64(R_X9, LLOP_VAL, @store.v1, LLTY_PTR)
    @a.stur_q(@regs[@regs.size() - 1], dest, @store.v2)
    2 * @width
