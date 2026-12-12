# Lower unit-stride integer fills and reductions after SSA optimization.
# A successful match accounts for the entire loop. No memory dependence
# analysis is necessary for a loop with just one ordinary load or store.
use ./ll_parser
use ./a64

+ LLA64ArrayLoop
  ro :body

  -> new(@fc, @head)
    @ir = @fc.fn_ir
    @a = @fc.a
    @body = nil
    @iv = nil
    @acc = nil
    @cmp = nil
    @defs = {}
    @matched = 0
    @base = nil
    @offset = nil
    @bias = nil
    @scale = 1
    @map = nil
    @reduce = nil

  # A body temporary may have exactly one consumer inside the matched tree
  # (including a PHI backedge). The header PHIs themselves may be live out.
  -> take(id)
    ins = @defs[id]
    return nil if ins == nil || @ir.val_uses[id] != 1
    @matched += 1
    ins

  -> invariant?(k, v)
    return true if k == LLOP_IMM
    k == LLOP_VAL && @defs[v] == nil && v != @iv.dst && (@acc == nil || v != @acc.dst) && v != @cmp.dst

  # For a commutative binary op, return the operand paired with SSA value id.
  -> other(ins, id)
    return [ins.k1, ins.v1] if ins.k0 == LLOP_VAL && ins.v0 == id
    return [ins.k0, ins.v0] if ins.k1 == LLOP_VAL && ins.v1 == id
    nil

  -> back_value(ph)
    return -1 if ph.ty != LLTY_I64 || ph.extra.size() != 2
    a = ph.extra[0]
    b = ph.extra[1]
    edge = a[0] == @body.id ? a : b
    init = a[0] == @body.id ? b : a
    return -1 if edge[0] != @body.id || edge[1] != LLOP_VAL || init[0] == @body.id
    return -1 if ph.dst == @iv.dst && (init[1] != LLOP_IMM || init[2] != 0)
    edge[2]

  -> match_address?(id)
    gep = take(id)
    return false if gep == nil || gep.op != :gep || gep.k0 != LLOP_VAL || !invariant?(gep.k0, gep.v0)
    return false if gep.v1 != 0 || gep.extra == nil || gep.extra.size() != 1
    st = gep.extra[0]
    return false if st[0] != LLOP_VAL || st[2] != 8
    @base = gep.v0
    if st[1] != @iv.dst
      add = take(st[1])
      return false if add == nil || add.op != :add || add.ty != LLTY_I64
      @offset = other(add, @iv.dst)
      return false if @offset == nil || !invariant?(@offset[0], @offset[1])
    true

  # store base[i + offset] = i * scale + bias, including constant fills.
  -> match_fill?(store)
    return false if store == nil || store.k1 != LLOP_VAL || !match_address?(store.v1)
    if invariant?(store.k0, store.v0)
      @scale = 0
      @bias = [store.k0, store.v0]
      return true
    return false if store.k0 != LLOP_VAL
    id = store.v0
    ins = @defs[id]
    if ins != nil && ins.op == :add
      if invariant?(ins.k0, ins.v0) && ins.k1 == LLOP_VAL
        @bias = [ins.k0, ins.v0]
        id = ins.v1
      elsif invariant?(ins.k1, ins.v1) && ins.k0 == LLOP_VAL
        @bias = [ins.k1, ins.v1]
        id = ins.v0
      else
        return false
      return false if take(ins.dst) == nil
    return true if id == @iv.dst
    product = take(id)
    return false if product == nil
    if product.op == :mul
      scale = other(product, @iv.dst)
      return false if scale == nil || scale[0] != LLOP_IMM
      @scale = scale[1]
    elsif product.op == :shl && product.k0 == LLOP_VAL && product.v0 == @iv.dst && product.k1 == LLOP_IMM && product.v1 >= 0 && product.v1 < 64
      @scale = 1 << product.v1
    else
      return false
    true

  # Fold a single array stream with an optional invariant map operation.
  # Integer addition wraps modulo 2^64. Floating-point reductions cannot
  # be reordered under the default math rules.
  -> match_reduction?()
    fold = take(back_value(@acc))
    return false if fold == nil || !(fold.op == :add || fold.op == :xor || fold.op == :or)
    @reduce = fold.op
    rhs = other(fold, @acc.dst)
    return false if rhs == nil || rhs[0] != LLOP_VAL
    load = take(rhs[1])
    return false if load == nil
    if load.op == :add || load.op == :xor || load.op == :or || load.op == :and
      @map = load.op
      if invariant?(load.k0, load.v0) && load.k1 == LLOP_VAL
        @bias = [load.k0, load.v0]
        load = take(load.v1)
      elsif invariant?(load.k1, load.v1) && load.k0 == LLOP_VAL
        @bias = [load.k1, load.v1]
        load = take(load.v0)
      else
        return false
    load != nil && load.op == :load && load.k0 == LLOP_VAL && match_address?(load.v0)

  -> match?(pred_count)
    br = @head.insts[1]
    @cmp = @head.insts[0]
    return false if @cmp.op != :icmp || @cmp.ty != LLTY_I64 || @cmp.k0 != LLOP_VAL || !(@cmp.pred == :slt || @cmp.pred == :ult)
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != @cmp.dst || @ir.val_uses[@cmp.dst] != 1
    return false if br.v1 <= @head.id || br.v2 == @head.id || pred_count[br.v1] != 1 || pred_count[@head.id] != 2
    @body = @ir.blocks[br.v1]
    n = @body.insts.size()
    return false if n < 4 || n > 8 || @body.phis.size() != 0
    tail = @body.insts[n - 1]
    return false if tail.op != :br || tail.v0 != @head.id
    @head.phis.each ->(ph)
      if ph.dst == @cmp.v0
        @iv = ph
      else
        @acc = ph
    return false if @iv == nil
    store = nil
    i = 0
    while i < n - 1
      ins = @body.insts[i]
      return false if ins.guarded_access?() || (ins.ty != LLTY_I64 && ins.op != :gep)
      if ins.op == :store
        return false if store != nil
        store = ins
      else
        return false if ins.dst < 0
        @defs[ins.dst] = ins
      i += 1
    return false if !invariant?(@cmp.k1, @cmp.v1)
    return false if @cmp.k1 == LLOP_IMM && @cmp.v1 < 16
    inc = take(back_value(@iv))
    return false if inc == nil || inc.op != :add
    step = other(inc, @iv.dst)
    return false if step == nil || step[0] != LLOP_IMM || step[1] != 1
    if @acc == nil
      return false if !@fc.opt_cfg.pass_enabled?("unroll-loops") || !match_fill?(store)
    else
      return false if store != nil || !match_reduction?()
    @matched == @defs.size()

  -> vector_op(op, dst, left, right)
    @a.add_2d(dst, left, right) if op == :add
    @a.eor_16b(dst, left, right) if op == :xor
    @a.orr_16b(dst, left, right) if op == :or
    @a.and_16b(dst, left, right) if op == :and
    nil

  -> scalar_op(op, dst, left, right)
    @a.add_r(dst, left, right) if op == :add
    @a.eor_r(dst, left, right) if op == :xor
    @a.orr_r(dst, left, right) if op == :or
    @a.and_r(dst, left, right) if op == :and
    nil

  # x9 walks the array, x10 retains the original count, x11 counts groups,
  # x12 holds the bias. Only caller-saved SIMD registers are scratch.
  -> emit_reduction
    width = @fc.opt_cfg.pass_enabled?("unroll-loops") ? 8 : 1
    shift = width == 8 ? 4 : 1
    repeat_label = @a.new_label()
    finish = @a.new_label()
    @fc.load_op64(R_X11, LLOP_VAL, @acc.dst)
    @a.fmov_d_x(R_D0, R_X11)
    @a.dup_2d_g(R_D24, R_X12) if @map != nil
    i = 1
    while i < width
      @a.movi_zero_16b(i)
      i += 1
    @a.lsr_xi(R_X11, R_X10, shift)
    @a.cbz_x(R_X11, finish) if @cmp.k1 != LLOP_IMM
    @a.bind(repeat_label)
    if width == 1
      @a.ldr_q_post(R_D16, R_X9, 16)
    else
      i = 0
      while i < width
        if i == width - 2
          @a.ldp_q_post(R_D16 + i, R_D17 + i, R_X9, width * 16)
        else
          @a.ldp_q(R_D16 + i, R_D17 + i, R_X9, (i + 2) * 16)
        i += 2
    i = 0
    while i < width
      vector_op(@map, R_D16 + i, R_D16 + i, R_D24) if @map != nil
      vector_op(@reduce, i, i, R_D16 + i)
      i += 1
    @a.subs_i(R_X11, R_X11, 1)
    @a.b_cond(CC_NE, repeat_label)
    @a.bind(finish)
    half = width >> 1
    while half > 0
      i = 0
      while i < half
        vector_op(@reduce, i, i, i + half)
        i += 1
      half = half >> 1
    @a.umov_d_lane1(R_D1, R_D0)
    vector_op(@reduce, R_D0, R_D0, R_D1)
    @a.fmov_x_d(R_X16, R_D0)
    mask = width * 2 - 1
    if @cmp.k1 != LLOP_IMM || (@cmp.v1 & mask) != 0
      rest = @a.new_label()
      done = @a.new_label()
      @a.and_xi(R_X11, R_X10, mask)
      @a.cbz_x(R_X11, done)
      @a.bind(rest)
      @a.ldr_x_post(R_X17, R_X9, 8)
      scalar_op(@map, R_X17, R_X17, R_X12) if @map != nil
      scalar_op(@reduce, R_X16, R_X16, R_X17)
      @a.subs_i(R_X11, R_X11, 1)
      @a.b_cond(CC_NE, rest)
      @a.bind(done)
    @fc.commit_dst64(@acc.dst, R_X16)
    nil

  -> emit_fill
    # Generate four consecutive pairs. Advance each pair by eight strides
    # instead of multiplying an induction variable in the inner loop.
    @a.dup_2d_g(R_D0, R_X12)
    if @scale != 0
      @a.mov_imm64(R_X16, @scale)
      @a.add_r(R_X11, R_X12, R_X16)
      @a.ins_d_lane1_x(R_D0, R_X11)
      @a.lsl_xi(R_X11, R_X16, 1)
      @a.dup_2d_g(R_D4, R_X11)
      @a.add_2d(R_D1, R_D0, R_D4)
      @a.add_2d(R_D2, R_D1, R_D4)
      @a.add_2d(R_D3, R_D2, R_D4)
      @a.lsl_xi(R_X11, R_X16, 3)
      @a.dup_2d_g(R_D4, R_X11)
    repeat_label = @a.new_label()
    finish = @a.new_label()
    @a.lsr_xi(R_X11, R_X10, 3)
    @a.cbz_x(R_X11, finish) if @cmp.k1 != LLOP_IMM
    @a.bind(repeat_label)
    if @scale == 0
      @a.stp_q(R_D0, R_D0, R_X9, 32)
      @a.stp_q_post(R_D0, R_D0, R_X9, 64)
    else
      @a.stp_q(R_D2, R_D3, R_X9, 32)
      @a.stp_q_post(R_D0, R_D1, R_X9, 64)
      i = 0
      while i < 4
        @a.add_2d(i, i, R_D4)
        i += 1
    @a.subs_i(R_X11, R_X11, 1)
    @a.b_cond(CC_NE, repeat_label)
    @a.bind(finish)
    if @cmp.k1 != LLOP_IMM || (@cmp.v1 & 7) != 0
      rest = @a.new_label()
      done = @a.new_label()
      @a.and_xi(R_X11, R_X10, 7)
      @a.cbz_x(R_X11, done)
      @a.fmov_x_d(R_X12, R_D0)
      @a.bind(rest)
      @a.str_x_post(R_X12, R_X9, 8)
      @a.add_r(R_X12, R_X12, R_X16) if @scale != 0
      @a.subs_i(R_X11, R_X11, 1)
      @a.b_cond(CC_NE, rest)
      @a.bind(done)
    nil

  -> emit
    done = @fc.branch_target_label(@head.id, @head.insts[1].v2)
    @fc.load_op64(R_X10, @cmp.k1, @cmp.v1)
    if @cmp.k1 != LLOP_IMM
      @a.cmp_i(R_X10, 0)
      @a.b_cond_far(@cmp.pred == :slt ? CC_LE : CC_EQ, done)
    @fc.load_op64(R_X9, LLOP_VAL, @base, LLTY_PTR)
    if @offset != nil
      @fc.load_op64(R_X11, @offset[0], @offset[1])
      @a.add_r(R_X9, R_X9, R_X11, 3)
    if @bias != nil
      @fc.load_op64(R_X12, @bias[0], @bias[1])
    elsif @acc == nil
      @a.movz_x(R_X12, 0)
    if @acc == nil
      emit_fill()
    else
      emit_reduction()
    @fc.commit_dst64(@iv.dst, R_X10)
    @a.b(done)
    nil
