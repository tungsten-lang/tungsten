# Lower integer fills, reductions and arithmetic maps
# after SSA optimization. Account for every operation in the loop and
# guard dependencies at runtime when the array bases can alias.
use ./ll_parser
use ./ll_opt
use ./a64

+ LLA64ArrayLoop
  ro :body

  -> new(@fc, @head)
    @ir = @fc.fn_ir
    @a = @fc.a
    @body = nil
    @iv = nil
    @inc = nil
    @inc_refs = 1
    @acc = nil
    @cmp = nil
    @defs = {}
    @matched = 0
    @base = nil
    @offset = nil
    @bias = nil
    @scale = 1
    @map = nil
    @mask_op = nil
    @negate_mask = false
    @stream = false
    @reduce = nil
    @byte_sum = false
    @byte_stride = nil
    @header = false
    @ahead = nil
    @fp_steps = nil
    @cycle_ops = nil
    @ordered_dot = false
    @peer = nil
    @peer_address = nil
    @peer_is_dst = false
    @fp_single = false
    @shared_gep = false
    @src_bytes = 0
    @dst_bytes = 0
    @fp_width = 1
    @dst_address = nil

  # After a match: will the code write x0..x6? The other forms write only x0..x2.
  -> writes_arg_regs?
    @cycle_ops != nil

  # Require the exact number of consumers inside the matched tree
  # (including a PHI backedge). The header PHIs themselves may be live out.
  -> take(id, refs = 1)
    ins = @defs[id]
    return nil if ins == nil || @ir.val_uses[id] != refs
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

  -> back_value(ph, ty = LLTY_I64, any_start = false)
    return -1 if ph.ty != ty || ph.extra.size() != 2
    a = ph.extra[0]
    b = ph.extra[1]
    edge = a[0] == @body.id ? a : b
    init = a[0] == @body.id ? b : a
    return -1 if edge[0] != @body.id || edge[1] != LLOP_VAL || init[0] == @body.id
    return -1 if !any_start && ph.dst == @iv.dst && (init[1] != LLOP_IMM || init[2] != 0)
    edge[2]

  -> match_address?(id, stride = 8, refs = 1)
    @offset = nil
    gep = take(id, refs)
    return false if gep == nil || gep.op != :gep || gep.k0 != LLOP_VAL || !invariant?(gep.k0, gep.v0)
    return false if gep.v1 != 0 || gep.extra == nil || gep.extra.size() != 1
    st = gep.extra[0]
    return false if st[0] != LLOP_VAL || st[2] != stride
    @base = gep.v0
    if st[1] == @inc.dst
      # GVN may share i + 1 with the backedge of the induction PHI.
      @inc_refs += 1
      @offset = [LLOP_IMM, 1]
    elsif st[1] != @iv.dst
      add = take(st[1])
      return false if add == nil || add.op != :add || add.ty != LLTY_I64
      @offset = other(add, @iv.dst)
      return false if @offset == nil || !invariant?(@offset[0], @offset[1])
    true

  # Typed arrays can still have their slots pointer and signed start
  # index inside the loop. Read them once, after the zero-trip guard.
  # Only a read-only reduction or a tagged element store can use this.
  -> array_address?(id, refs, store = nil, stride = 8)
    @header = false
    gep = @defs[id]
    return false if gep == nil || gep.op != :gep || gep.k0 != LLOP_VAL
    return match_address?(id, stride, refs) if invariant?(gep.k0, gep.v0)
    return false if store != nil && store.pred != :array_data
    return false if take(id, refs) == nil || gep.v1 != 0 || gep.extra == nil || gep.extra.size() != 1
    st = gep.extra[0]
    return false if st[0] != LLOP_VAL || st[2] != stride
    index = take(st[1])
    return false if index == nil || index.op != :add || index.ty != LLTY_I64
    start = other(index, @iv.dst)
    return false if start == nil || start[0] != LLOP_VAL
    ext = take(start[1])
    return false if ext == nil || ext.op != :sext || ext.ty2 != LLTY_I32 || ext.k0 != LLOP_VAL
    slots = take(gep.v0)
    offset = take(ext.v0)
    return false if slots == nil || offset == nil || slots.ty != LLTY_PTR || offset.ty != LLTY_I32
    [slots, offset].each ->(load)
      return false if load.op != :load || load.pred != :array_header || load.v2 != 0
      return false if load.k0 != LLOP_VAL || !invariant?(load.k0, load.v0)
    @base = slots.v0
    @offset = [LLOP_VAL, offset.v0]
    @header = true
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

  # Split (word OP bias) & mask before matching the inner map. A mask
  # formed as -stride can remain inside the loop when the preheader
  # has two successors. Only take a private, invariant negation.
  -> masked_input(ins)
    return ins if ins.op != :and
    side = 0
    while side < 2
      k = side == 0 ? ins.k1 : ins.k0
      v = side == 0 ? ins.v1 : ins.v0
      id = side == 0 ? ins.v0 : ins.v1
      if (side == 0 ? ins.k0 : ins.k1) == LLOP_VAL && @defs[id] != nil
        if invariant?(k, v)
          return ins if @defs[id].op == :load
          @mask_op = [k, v]
          return take(id)
        neg = k == LLOP_VAL ? @defs[v] : nil
        if neg != nil && neg.op == :sub && neg.k0 == LLOP_IMM && neg.v0 == 0 && invariant?(neg.k1, neg.v1)
          return nil if take(v) == nil
          @mask_op = [neg.k1, neg.v1]
          @negate_mask = true
          return take(id)
      side += 1
    ins

  # Fold a single array stream with an optional invariant map and mask.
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
    if @reduce == :add && load.op == :zext && load.ty == LLTY_I64 && load.ty2 == LLTY_I8 && load.k0 == LLOP_VAL
      byte = take(load.v0)
      @byte_sum = true
      return byte != nil && byte.op == :load && byte.ty == LLTY_I8 && byte.k0 == LLOP_VAL && byte.v2 == 0 && array_address?(byte.v0, 1, nil, 1)
    load = masked_input(load)
    return false if load == nil
    if load.op == :add || load.op == :sub || load.op == :xor || load.op == :or || load.op == :and
      @map = load.op
      if load.op != :sub && invariant?(load.k0, load.v0) && load.k1 == LLOP_VAL
        @bias = [load.k0, load.v0]
        load = take(load.v1)
      elsif invariant?(load.k1, load.v1) && load.k0 == LLOP_VAL
        @bias = [load.k1, load.v1]
        load = take(load.v0)
      else
        return false
    load != nil && load.op == :load && load.ty == LLTY_I64 && load.k0 == LLOP_VAL && load.v2 == 0 && array_address?(load.v0, 1)

  # In-place modular addition of two i64 streams. Match the full wrapping
  # expression z + ((z >> 63) & m), z = a[i] + a[i+d] - m. Only read
  # ahead of the destination, never across a loop-carried dependence.
  -> match_modular_add?(store)
    return false if @fc.opt_cfg.opt_level < 3 || store.ty != LLTY_I64 || store.v2 != 0
    return false if store.k0 != LLOP_VAL || store.k1 != LLOP_VAL
    result = take(store.v0)
    return false if result == nil || result.op != :add || result.k0 != LLOP_VAL || result.k1 != LLOP_VAL
    z = take(result.v0, 2)
    mask = take(result.v1)
    return false if z == nil || z.op != :sub || z.k0 != LLOP_VAL || !invariant?(z.k1, z.v1)
    return false if mask == nil || mask.op != :and || mask.k0 != LLOP_VAL || mask.k1 != z.k1 || mask.v1 != z.v1
    shift = take(mask.v0)
    return false if shift == nil || shift.op != :ashr || shift.k0 != LLOP_VAL || shift.v0 != z.dst || shift.k1 != LLOP_IMM || shift.v1 != 63
    sum = take(z.v0)
    return false if sum == nil || sum.op != :add || sum.k0 != LLOP_VAL || sum.k1 != LLOP_VAL
    first = take(sum.v0)
    second = take(sum.v1)
    return false if first == nil || second == nil || first.dst == second.dst
    [first, second].each ->(load)
      return false if load.op != :load || load.ty != LLTY_I64 || load.k0 != LLOP_VAL || load.v2 != 0
    next_ptr = take(second.v0)
    return false if next_ptr == nil || next_ptr.op != :gep || next_ptr.extra != nil || next_ptr.k0 != LLOP_VAL || next_ptr.v0 != first.v0
    # The displacement is in bytes and must fit ADD's immediate field.
    return false if next_ptr.v1 <= 0 || next_ptr.v1 > 4095 || (next_ptr.v1 & 7) != 0
    # The store may have a zero byte displacement of its own.
    if store.v1 != first.v0
      dest = take(store.v1)
      return false if dest == nil || dest.op != :gep || dest.extra != nil || dest.k0 != LLOP_VAL || dest.v0 != first.v0 || dest.v1 != 0
    return false if !array_address?(first.v0, 3, store)
    @ahead = next_ptr.v1
    @bias = [z.k1, z.v1]
    true

  # Walk backwards from a scalar store to one or two loads. Each stage
  # must use its predecessor exactly once. Keep the original operand
  # order, including on subtraction and the multiplicands of FMA.
  -> match_float_map?(store)
    return false if @fc.opt_cfg.opt_level < 3 || store.k0 != LLOP_VAL || store.k1 != LLOP_VAL
    @fp_single = store.ty == LLTY_F32
    @fp_steps = []
    op = take(store.v0)
    while op != nil && op.op != :load
      return false if op.ty != store.ty || @fp_steps.size() >= 2
      addend = nil
      if op.op == :intrinsic
        return false if @fp_steps.size() != 0 || !op.fp_multiply_add?()
        args = op.extra
        addend = args[2]
        if !invariant?(addend[1], addend[2])
          return false if addend[1] != LLOP_VAL
          @peer = take(addend[2])
          return false if @peer == nil || @peer.op != :load || @peer.ty != store.ty || @peer.k0 != LLOP_VAL
        lk = args[0][1]; lv = args[0][2]
        rk = args[1][1]; rv = args[1][2]
      else
        return false if op.op != :fmul && op.op != :fadd && op.op != :fsub
        lk = op.k0; lv = op.v0
        rk = op.k1; rv = op.v1
      if lk == LLOP_VAL && invariant?(rk, rv)
        @fp_steps.push([op.op, rk, rv, false, addend])
        op = take(lv)
      elsif rk == LLOP_VAL && invariant?(lk, lv)
        @fp_steps.push([op.op, lk, lv, true, addend])
        op = take(rv)
      elsif @peer == nil && lk == LLOP_VAL && rk == LLOP_VAL && addend == nil
        # Follow the expression down one side. The other input must be
        # a private load. Keep operand order, including for subtraction.
        left = @defs[lv]
        flip = left != nil && left.op == :load
        @peer = take(flip ? lv : rv)
        return false if @peer == nil || @peer.op != :load || @peer.ty != store.ty || @peer.k0 != LLOP_VAL
        @fp_steps.push([op.op, nil, nil, flip, nil])
        op = take(flip ? rv : lv)
      else
        return false
      return false if addend != nil && (op == nil || op.op != :load)
    return false if @fp_steps.size() == 0 || op == nil || op.ty != store.ty || op.k0 != LLOP_VAL
    stride = @fp_single ? 4 : 8
    @src_bytes = op.v2
    @dst_bytes = store.v2
    @fp_width = @fc.opt_cfg.pass_enabled?("unroll-loops") ? 4 : 1
    @shared_gep = op.v0 == store.v1
    if @peer != nil
      return false if @peer.v0 == op.v0
      @peer_is_dst = @peer.v0 == store.v1
      return false if !array_address?(@peer.v0, @peer_is_dst ? 2 : 1, store, stride)
      @peer_address = [@base, @offset, @header]
    if @shared_gep
      # ll_fold_memory can leave two byte offsets on one indexed
      # address. A forward dependence must span a whole load group.
      distance = @dst_bytes - @src_bytes
      if distance > 0
        return false if distance < 16
        @fp_width = 2 if @fp_width == 4 && distance < 64
        @fp_width = 1 if distance < 32
    elsif @peer_is_dst
      @dst_address = @peer_address
    else
      return false if !array_address?(store.v1, 1, store, stride)
      @dst_address = [@base, @offset, @header]
    array_address?(op.v0, @shared_gep ? 2 : 1, store, stride)


  # A masked recurrence T(x) = (m*x + b) mod 2^k, stored once per
  # iteration. The product can have its own wider low-bit mask.
  -> match_stream?(store)
    return false if @fc.opt_cfg.opt_level < 3 || !@fc.opt_cfg.pass_enabled?("unroll-loops")
    return false if @cmp.k1 != LLOP_IMM || @cmp.v1 < 64 || (@cmp.v1 & 3) != 0
    return false if store.ty != LLTY_I32 || store.k0 != LLOP_VAL || store.k1 != LLOP_VAL
    # The late memory fold may already have combined the truncation
    # with the store. In either form it must write this very update.
    update = take(back_value(@acc), 2)
    return false if update == nil || update.op != :and || update.k0 != LLOP_VAL || update.k1 != LLOP_IMM
    if store.v0 != update.dst
      narrow = take(store.v0)
      return false if narrow == nil || narrow.op != :trunc || narrow.ty2 != LLTY_I64 || narrow.k0 != LLOP_VAL || narrow.v0 != update.dst
    @mask = update.v1
    return false if @mask < 1 || @mask > 4294967295 || (@mask & (@mask + 1)) != 0
    add = take(update.v0)
    return false if add == nil || add.op != :add || add.k0 != LLOP_VAL || add.k1 != LLOP_IMM
    product = take(add.v0)
    if product != nil && product.op == :and
      return false if product.k0 != LLOP_VAL || product.k1 != LLOP_IMM || (product.v1 & @mask) != @mask
      product = take(product.v0)
    return false if product == nil || product.op != :mul
    scale = other(product, @acc.dst)
    return false if scale == nil || scale[0] != LLOP_IMM || !match_address?(store.v1, 4)
    @scale = scale[1] & @mask
    @bias = add.v1 & @mask
    @stream = true
    true

  # Seed adjacent lanes in order. If T^w(x) = a*x + c, then
  # T^(w+1)(x) = m*a*x + m*c + b. Compute the stride coefficients
  # at compile time and run independent vectors with that stride.
  -> emit_stream
    width = (@cmp.v1 & 15) == 0 ? 4 : 1
    @fc.load_op64(R_X11, LLOP_VAL, @acc.dst)
    @a.mov_imm64(R_X12, @scale)
    @a.mov_imm64(R_X16, @bias)
    @a.mov_imm64(R_X17, @mask)
    @a.dup_4s_g(R_D6, R_X17)
    m = 1; b = 0; i = 0
    while i < width * 4
      @a.madd_w(R_X11, R_X11, R_X12, R_X16)
      @a.ins_s_w(R_D0 + (i >> 2), i & 3, R_X11)
      m = (m * @scale) & @mask
      b = (b * @scale + @bias) & @mask
      i += 1
    @a.mov_imm64(R_X12, m)
    @a.dup_4s_g(R_D4, R_X12)
    @a.mov_imm64(R_X16, b)
    @a.dup_4s_g(R_D5, R_X16)
    @a.lsr_xi(R_X12, R_X10, width == 4 ? 4 : 2)
    advance = @a.new_label()
    save = @a.new_label()
    @a.b(save)
    @a.bind_loop(advance)
    i = 0
    while i < width
      @a.mul_4s(R_D0 + i, R_D0 + i, R_D4)
      @a.add_4s(R_D0 + i, R_D0 + i, R_D5)
      i += 1
    @a.bind(save)
    i = 0
    while i < width
      @a.and_16b(R_D0 + i, R_D0 + i, R_D6)
      i += 1
    if width == 4
      @a.stp_q(R_D2, R_D3, R_X9, 32)
      @a.stp_q_post(R_D0, R_D1, R_X9, 64)
    else
      @a.str_q_post(R_D0, R_X9, 16)
    @a.subs_i(R_X12, R_X12, 1)
    @a.b_cond(CC_NE, advance)
    @a.umov_w_s(R_X11, R_D0 + width - 1, 3)
    @fc.commit_dst64(@acc.dst, R_X11)
    nil

  # Accept only sum += a[i] * b[i] with separate multiplication and
  # addition. Keep the additions ordered unless exactness is proven,
  # including the initial sum.
  -> match_ordered_dot?()
    return false if @acc.ty != LLTY_F64 || @fc.opt_cfg.strict_math || @fc.opt_cfg.opt_level < 3
    fold = take(back_value(@acc, LLTY_F64))
    return false if fold == nil || fold.op != :fadd || fold.k0 != LLOP_VAL || fold.v0 != @acc.dst || fold.k1 != LLOP_VAL
    mul = take(fold.v1)
    return false if mul == nil || mul.op != :fmul || mul.k0 != LLOP_VAL || mul.k1 != LLOP_VAL
    left = take(mul.v0)
    right = take(mul.v1)
    return false if left == nil || right == nil
    [left, right].each ->(load)
      return false if load.op != :load || load.ty != LLTY_F64 || load.k0 != LLOP_VAL || load.v2 != 0
    return false if !array_address?(right.v0, 1)
    @peer_address = [@base, @offset, @header]
    return false if !array_address?(left.v0, 1)
    return false if take(@inc.dst, @inc_refs) == nil || @matched != @defs.size()
    @ordered_dot = true
    true

  -> match?(pred_count)
    br = @head.insts[1]
    @cmp = @head.insts[0]
    return false if @cmp.op != :icmp || @cmp.ty != LLTY_I64 || @cmp.k0 != LLOP_VAL || !(@cmp.pred == :slt || @cmp.pred == :ult)
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != @cmp.dst || @ir.val_uses[@cmp.dst] != 1
    return false if br.v1 <= @head.id || br.v2 == @head.id || pred_count[br.v1] != 1 || pred_count[@head.id] != 2
    @body = @ir.blocks[br.v1]
    n = @body.insts.size()
    return false if n < 4 || n > 23 || @body.phis.size() != 0
    tail = @body.insts[n - 1]
    return false if tail.op != :br || tail.v0 != @head.id
    @head.phis.each ->(ph)
      if ph.dst == @cmp.v0
        @iv = ph
      else
        @acc = ph
    return false if @iv == nil
    store = nil
    fp = false
    word_input = false
    i = 0
    while i < n - 1
      ins = @body.insts[i]
      return false if ins.guarded_access?()
      if ins.ty == LLTY_F32 || ins.ty == LLTY_F64
        fp = true
      elsif ins.ty == LLTY_I64
        word_input = true if ins.op == :load
      elsif ins.op != :gep
        header = ins.op == :load && ins.pred == :array_header && (ins.ty == LLTY_PTR || ins.ty == LLTY_I32)
        stream = ins.ty == LLTY_I32 && @acc != nil && (ins.op == :trunc || ins.op == :store)
        byte = ins.ty == LLTY_I8 && ((ins.op == :load && @acc != nil) || (ins.op == :store && @acc == nil))
        return false if !header && !stream && !byte
      if ins.op == :store
        return false if store != nil
        store = ins
      else
        return false if ins.dst < 0
        @defs[ins.dst] = ins
      i += 1
    return false if !invariant?(@cmp.k1, @cmp.v1)
    return false if @cmp.k1 == LLOP_IMM && @cmp.v1 < 16
    byte_fill = store != nil && store.ty == LLTY_I8
    @inc = @defs[back_value(@iv, LLTY_I64, byte_fill)]
    return false if @inc == nil || @inc.op != :add || @inc.ty != LLTY_I64
    step = other(@inc, @iv.dst)
    if byte_fill
      return false if @fc.opt_cfg.opt_level < 3 || !@fc.opt_cfg.pass_enabled?("unroll-loops") || !@fc.opt_cfg.apple_m3_schedule?(@fc.is_macho)
      return false if step == nil || !invariant?(step[0], step[1]) || !invariant?(store.k0, store.v0)
      return false if store.v2 != 0 || store.k1 != LLOP_VAL || !array_address?(store.v1, 1, store, 1)
      # match_address? treats an index shared with the backedge as
      # i + 1. Here the increment need not be one.
      return false if @inc_refs != 1 || take(@inc.dst) == nil || @matched != @defs.size()
      @byte_stride = step
      @bias = [store.k0, store.v0]
      return true
    return false if step == nil || step[0] != LLOP_IMM || step[1] != 1
    if fp && @acc != nil && store == nil
      return true if match_ordered_dot?()
      return match_fp_cycle?()
    if fp
      return false if @acc != nil || store == nil || (store.ty != LLTY_F32 && store.ty != LLTY_F64) || !match_float_map?(store)
    elsif @acc == nil && store != nil && word_input
      return false if !match_modular_add?(store)
    elsif @acc == nil
      return false if !@fc.opt_cfg.pass_enabled?("unroll-loops") || !match_fill?(store)
    elsif store != nil
      return false if !match_stream?(store)
    else
      return false if !match_reduction?()
    return false if take(@inc.dst, @inc_refs) == nil || @matched != @defs.size()
    # A tagged slots pointer and start index are read after the entry
    # guard. The reduction has no stores, and repeated_bound checks both
    # field addresses against the outer PHIs before combining scans.
    @repeats = store == nil ? repeated_bound(pred_count) : nil
    true

  # A deterministic scalar recurrence x' = F(x) can skip whole periods
  # after seeing an identical bit pattern. Reserve d0 for the state and
  # d1..d7 for its expression. No input may depend on the trip counter.
  -> cycle_operand(kind, value, regs, uses)
    if kind == LLOP_VAL && regs[value] != nil
      uses[value] = uses[value] + 1
      return regs[value]
    return -1 if !invariant?(kind, value)
    reg = @cycle_ops.size() + @cycle_inputs.size() + 1
    @cycle_inputs.push([reg, kind, value])
    reg

  -> match_fp_cycle?()
    cfg = @fc.opt_cfg
    return false if cfg.opt_level < 3 || cfg.strict_math || !cfg.pass_enabled?("strength-reduce")
    return false if @acc.ty != LLTY_F32 && @acc.ty != LLTY_F64
    return false if @cmp.k1 == LLOP_IMM && @cmp.v1 < 256
    return false if @ir.val_uses[@inc.dst] != 1 || @defs.size() < 3 || @defs.size() > 8
    update = back_value(@acc, @acc.ty)
    return false if update < 0
    @fp_single = @acc.ty == LLTY_F32
    @cycle_ops = []
    @cycle_inputs = []
    regs = {}
    uses = {}
    regs[@acc.dst] = R_D0
    uses[@acc.dst] = 0
    product = false
    fp_ops = 0
    i = 0
    while i < @body.insts.size() - 1
      ins = @body.insts[i]
      i += 1
      next if ins.dst == @inc.dst
      return false if ins.ty != @acc.ty
      addend = nil
      if ins.op == :intrinsic
        return false if !ins.fp_multiply_add?()
        args = ins.extra
        left = cycle_operand(args[0][1], args[0][2], regs, uses)
        right = cycle_operand(args[1][1], args[1][2], regs, uses)
        addend = cycle_operand(args[2][1], args[2][2], regs, uses)
        return false if addend < 0 || addend > R_D7
        product = true
        fp_ops += 2
      else
        return false if ins.op != :fadd && ins.op != :fsub && ins.op != :fmul && ins.op != :fdiv
        product = true if ins.op == :fmul
        left = cycle_operand(ins.k0, ins.v0, regs, uses)
        right = cycle_operand(ins.k1, ins.v1, regs, uses)
        fp_ops += 1
      return false if left < 0 || right < 0
      dst = @cycle_ops.size() + @cycle_inputs.size() + 1
      if ins.dst == update
        return false if @cycle_ops.size() + 2 != @defs.size()
        dst = R_D0
      return false if left > R_D7 || right > R_D7 || dst > R_D7
      regs[ins.dst] = dst
      uses[ins.dst] = 0
      @cycle_ops.push([ins.op, dst, left, right, addend])
    return false if fp_ops < 3 || !product || uses[@acc.dst] == 0 || regs[update] != R_D0
    uses[update] = uses[update] + 1
    # Only the PHIs may be live on exit. Account for every use of
    # every intermediate, including the update on the backedge.
    uses.keys.each ->(id)
      return false if id != @acc.dst && @ir.val_uses[id] != uses[id]
    true

  -> cycle_bits(reg)
    if @fp_single
      @a.fmov_w_s(reg, R_D0)
    else
      @a.fmov_x_d(reg, R_D0)

  -> emit_cycle_step
    @cycle_ops.each ->(op)
      if op[0] == :intrinsic
        @fp_single ? @a.fmadd_s(op[1], op[2], op[3], op[4]) : @a.fmadd_d(op[1], op[2], op[3], op[4])
      else
        fp_scalar(op[0], op[1], op[2], op[3])

  -> emit_fp_cycle
    a = @a
    again = a.new_label()
    save = a.new_label()
    middle = a.new_label()
    check = a.new_label()
    repeat = a.new_label()
    skip = a.new_label()
    rest = a.new_label()
    tail = a.new_label()
    finish = a.new_label()
    @fc.load_op_fp_any(R_D0, LLOP_VAL, @acc.dst, @acc.ty)
    @cycle_inputs.each ->(arg)
      @fc.load_op_fp_any(arg[0], arg[1], arg[2], @acc.ty)
    # Keep the latest power of two P in x12. x9, x0, x1 hold the
    # exact bits at P, P/2 and P/4, initially all at iteration zero.
    # Comparing both P and P/4 catches periods longer than P/2.
    cycle_bits(R_X9)
    a.mov_r(R_X0, R_X9)
    a.mov_r(R_X1, R_X9)
    a.mov_r(R_X3, R_X9)
    a.mov_r(R_X4, R_X9)
    a.movz_x(R_X5, 1)
    a.movz_x(R_X11, 0)
    a.movz_x(R_X12, 0)
    a.bind_loop(again)
    emit_cycle_step()
    a.add_i(R_X16, R_X11, 1)
    cycle_bits(R_X17)
    a.cmp_r(R_X17, R_X9)
    a.ccmp_xr(R_X17, R_X1, 4, CC_NE)
    a.b_cond(CC_EQ, repeat)
    a.cmp_r(R_X16, R_X5)
    a.b_cond(CC_EQ, save)
    a.bind(check)
    a.mov_r(R_X11, R_X16)
    a.cmp_r(R_X11, R_X10)
    a.b_cond(CC_NE, again)
    a.b(finish)

    # Rotate checkpoints only at powers of two. Between them save a
    # midpoint at P + ceil(P/2). The next power may wrap to zero, which
    # cannot be reached before the unsigned trip count is exhausted.
    a.bind(save)
    a.tst_r(R_X16, R_X11)
    a.b_cond(CC_NE, middle)
    a.mov_r(R_X1, R_X0)
    a.mov_r(R_X0, R_X9)
    a.mov_r(R_X9, R_X17)
    a.mov_r(R_X2, R_X3)
    a.mov_r(R_X3, R_X4)
    a.mov_r(R_X12, R_X16)
    a.add_i(R_X5, R_X16, 1)
    a.add_r(R_X5, R_X16, R_X5, 1, 1)
    a.b(check)
    a.bind(middle)
    a.mov_r(R_X4, R_X17)
    a.add_r(R_X5, R_X12, R_X12)
    a.b(check)

    # On an older match, x2 is the already computed state P/8 steps
    # later, at 3P/8. It can shorten even a partial final period.
    a.bind(repeat)
    a.movz_x(R_X6, 0)
    a.cmp_r(R_X17, R_X9)
    a.b_cond(CC_EQ, skip)
    a.lsr_xi(R_X12, R_X12, 2)
    a.lsr_xi(R_X6, R_X12, 1)
    a.bind(skip)
    # period = i - checkpoint > 0. Jump to n - ((n - i) % period)
    # without rounding any FP value or overflowing the trip counter.
    a.sub_r(R_X11, R_X16, R_X12)
    a.sub_r(R_X17, R_X10, R_X16)
    a.udiv_x(R_X17, R_X17, R_X11)
    a.madd_x(R_X11, R_X17, R_X11, R_X16)
    a.cbz_x(R_X6, rest)
    a.sub_r(R_X17, R_X10, R_X11)
    a.cmp_r(R_X17, R_X6)
    a.b_cond(CC_LO, rest)
    @fp_single ? a.fmov_s_w(R_D0, R_X2) : a.fmov_d_x(R_D0, R_X2)
    a.add_r(R_X11, R_X11, R_X6)
    a.bind(rest)
    a.cmp_r(R_X11, R_X10)
    a.b_cond(CC_EQ, finish)
    a.bind(tail)
    emit_cycle_step()
    a.add_i(R_X11, R_X11, 1)
    a.cmp_r(R_X11, R_X10)
    a.b_cond(CC_NE, tail)
    a.bind(finish)
    @fc.store_val_f64(@acc.dst, R_D0)

  -> vector_op(op, dst, left, right)
    @a.add_2d(dst, left, right) if op == :add
    @a.sub_2d(dst, left, right) if op == :sub
    @a.eor_16b(dst, left, right) if op == :xor
    @a.orr_16b(dst, left, right) if op == :or
    @a.and_16b(dst, left, right) if op == :and
    nil

  -> scalar_op(op, dst, left, right)
    @a.add_r(dst, left, right) if op == :add
    @a.sub_r(dst, left, right) if op == :sub
    @a.eor_r(dst, left, right) if op == :xor
    @a.orr_r(dst, left, right) if op == :or
    @a.and_r(dst, left, right) if op == :and
    nil

  # A repeated read-only reduction over x[k] + r, r = 0 .. n-1.
  # The inner matcher has accounted for every address and operation.
  # Check that the address is also independent of the outer loop and
  # that the only carried state is the accumulator and unit counter.
  -> repeated_bound(incoming)
    return nil if @mask_op != nil
    return nil if @reduce != :xor && @reduce != :add
    return nil if @map != :add || @bias[0] != LLOP_VAL || @cmp.k1 != LLOP_IMM
    return nil if @fc.opt_cfg.opt_level < 3 || !@fc.opt_cfg.pass_enabled?("strength-reduce")
    start = @acc.extra[@acc.extra[0][0] == @body.id ? 1 : 0]
    return nil if start[1] != LLOP_VAL
    outer = @ir.blocks[start[0]]
    return nil if outer.id == 0 || outer.phis.size() != 2 || incoming[outer.id] != 2 || outer.insts.size() != 2
    test = outer.insts[0]; br = outer.insts[1]
    return nil if test.op != :icmp || test.ty != LLTY_I64 || (test.pred != :slt && test.pred != :ult)
    return nil if test.k0 != LLOP_VAL || test.v0 != @bias[1] || (test.k1 != LLOP_IMM && test.k1 != LLOP_VAL)
    return nil if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != test.dst || br.v1 != @head.id || @ir.val_uses[test.dst] != 1
    latch = @ir.blocks[@head.insts[1].v2]
    return nil if latch.phis.size() != 0 || latch.insts.size() != 2 || incoming[latch.id] != 1
    step = latch.insts[0]; tail = latch.insts[1]
    return nil if tail.op != :br || tail.v0 != outer.id || !ll_increments?(step, test.v0)
    return nil if br.v2 == outer.id || br.v2 == @head.id || @ir.val_uses[step.dst] != 1
    i = 0
    while i < 2
      ph = outer.phis[i]
      return nil if ph.ty != LLTY_I64 || ph.extra.size() != 2
      return nil if ph.dst != test.v0 && ph.dst != start[2]
      return nil if ph.dst == @base || (@offset != nil && @offset[0] == LLOP_VAL && @offset[1] == ph.dst)
      return nil if test.k1 == LLOP_VAL && test.v1 == ph.dst
      j = ph.extra[0][0] == latch.id ? 0 : 1
      edge = ph.extra[j]; init = ph.extra[1 - j]
      return nil if edge[0] != latch.id || edge[1] != LLOP_VAL || init[0] == latch.id
      if ph.dst == test.v0
        return nil if init[1] != LLOP_IMM || init[2] != 0 || edge[2] != step.dst
      elsif edge[2] != @acc.dst
        return nil
      i += 1
    [test.k1, test.v1]

  # XOR of [0, x). Each complete pair (2j, 2j+1) contributes 1.
  # The unpaired last value x-1 contributes only for odd x.
  -> xor_prefix(x)
    @a.ubfx_x(R_X16, x, 1, 1)
    @a.eor_r(R_X12, R_X12, R_X16)
    @a.and_xi(R_X16, x, 1)
    @a.neg_x(R_X16, R_X16)
    @a.sub_i(R_X17, x, 1)
    @a.and_r(R_X16, R_X16, R_X17)
    @a.eor_r(R_X12, R_X12, R_X16)
    nil

  -> emit_repeated(done)
    normal = @a.new_label()
    @a.cbnz_x(R_X12, normal)
    @fc.load_op64(R_X11, @repeats[0], @repeats[1])
    @a.cmp_i(R_X11, 32)
    @a.b_cond(CC_LO, normal)
    @fc.load_op64(R_X12, LLOP_VAL, @acc.dst)
    @a.mov_r(R_X0, R_X10)
    # n(n-1)/2 = (n >> 1) * ((n-1) | 1). Divide the even
    # factor before multiplication to keep the high carry.
    if @reduce == :add
      @a.lsr_xi(R_X16, R_X11, 1)
      @a.sub_i(R_X17, R_X11, 1)
      @a.orr_xi(R_X17, R_X17, 1)
      @a.mul_x(R_X2, R_X16, R_X17)
    repeat_label = @a.new_label()
    @a.bind_loop(repeat_label)
    @a.ldr_x_post(R_X1, R_X9, 8)
    if @reduce == :xor
      # The XOR of an entire 64-bit cycle is zero, so the prefix
      # difference works even when x+n wraps.
      xor_prefix(R_X1)
      @a.add_r(R_X1, R_X1, R_X11)
      xor_prefix(R_X1)
    else
      @a.madd_x(R_X12, R_X1, R_X11, R_X12)
      @a.add_r(R_X12, R_X12, R_X2)
    @a.subs_i(R_X0, R_X0, 1)
    @a.b_cond(CC_NE, repeat_label)
    # Resume at the last outer increment. Both counters and the
    # accumulated value are exactly those of the last inner exit.
    @a.sub_i(R_X11, R_X11, 1)
    @fc.commit_dst64(@bias[1], R_X11)
    @fc.commit_dst64(@acc.dst, R_X12)
    @fc.commit_dst64(@iv.dst, R_X10)
    @a.b(done)
    @a.bind(normal)
    nil

  # x9 walks the array, x10 retains the original count, x11 counts groups,
  # x12 holds the bias. Scratch SIMD registers are v0..v7 and v16..v24, since v25..v31 can hold values that live
  # through the loop.
  -> emit_modular_add
    width = @fc.opt_cfg.pass_enabled?("unroll-loops") ? 4 : 1
    @a.dup_2d_g(R_D24, R_X12)
    @a.add_i(R_X17, R_X9, @ahead)
    @a.lsr_xi(R_X11, R_X10, width == 4 ? 3 : 1)
    repeat_label = @a.new_label()
    finish = @a.new_label()
    @a.cbz_x(R_X11, finish) if @cmp.k1 != LLOP_IMM
    @a.bind_loop(repeat_label)
    if width == 4
      @a.ldp_q(R_D0, R_D1, R_X9)
      @a.ldp_q(R_D2, R_D3, R_X9, 32)
      @a.ldp_q(R_D18, R_D19, R_X17, 32)
      @a.ldp_q_post(R_D16, R_D17, R_X17, 64)
    else
      @a.ldr_q(R_D0, R_X9)
      @a.ldr_q_post(R_D16, R_X17, 16)
    i = 0
    while i < width
      # If the difference is negative, adding the modulus back
      # recovers the sum even on wraparound. Keep that lane intact.
      @a.add_2d(i, i, R_D16 + i)
      @a.sub_2d(R_D16 + i, i, R_D24)
      @a.sshr_2d(R_D4 + i, R_D16 + i, 63)
      @a.bif_16b(i, R_D16 + i, R_D4 + i)
      i += 1
    if width == 4
      @a.stp_q(R_D2, R_D3, R_X9, 32)
      @a.stp_q_post(R_D0, R_D1, R_X9, 64)
    else
      @a.str_q_post(R_D0, R_X9, 16)
    @a.subs_i(R_X11, R_X11, 1)
    @a.b_cond(CC_NE, repeat_label)
    @a.bind(finish)
    mask = width * 2 - 1
    if @cmp.k1 != LLOP_IMM || (@cmp.v1 & mask) != 0
      rest = @a.new_label()
      done = @a.new_label()
      @a.and_xi(R_X11, R_X10, mask)
      @a.cbz_x(R_X11, done)
      @a.bind(rest)
      @a.ldr_x(R_X16, R_X9)
      @a.ldr_x(R_X17, R_X9, @ahead)
      @a.add_r(R_X16, R_X16, R_X17)
      @a.sub_r(R_X16, R_X16, R_X12)
      @a.and_r(R_X17, R_X12, R_X16, 63, 2)
      @a.add_r(R_X16, R_X16, R_X17)
      @a.str_x_post(R_X16, R_X9, 8)
      @a.subs_i(R_X11, R_X11, 1)
      @a.b_cond(CC_NE, rest)
      @a.bind(done)
    nil

  # Each UADDLV sums sixteen bytes (at most 4080). Accumulate each
  # widened subtotal in a 64-bit lane so even very long scans wrap
  # exactly like the scalar loop. The final partial group is scalar.
  -> emit_byte_sum
    width = @fc.opt_cfg.pass_enabled?("unroll-loops") ? 4 : 1
    loop_label = @a.new_label()
    tail = @a.new_label()
    scalar = @a.new_label()
    done = @a.new_label()
    @fc.load_op64(R_X16, LLOP_VAL, @acc.dst)
    @a.lsr_xi(R_X11, R_X10, width == 4 ? 6 : 4)
    @a.cbz_x(R_X11, tail)
    @a.fmov_d_x(R_D0, R_X16)
    @a.bind_loop(loop_label)
    if width == 4
      @a.ldp_q(R_D18, R_D19, R_X9, 32)
      @a.ldp_q_post(R_D16, R_D17, R_X9, 64)
    else
      @a.ldr_q_post(R_D16, R_X9, 16)
    i = 0
    while i < width
      @a.uaddlv_16b(R_D16 + i, R_D16 + i)
      i += 1
    if width == 4
      @a.add_2d(R_D16, R_D16, R_D17)
      @a.add_2d(R_D18, R_D18, R_D19)
      @a.add_2d(R_D16, R_D16, R_D18)
    @a.add_2d(R_D0, R_D0, R_D16)
    @a.subs_i(R_X11, R_X11, 1)
    @a.b_cond(CC_NE, loop_label)
    @a.fmov_x_d(R_X16, R_D0)
    @a.bind(tail)
    @a.and_xi(R_X11, R_X10, 16 * width - 1)
    @a.cbz_x(R_X11, done)
    @a.bind(scalar)
    @a.ldrb(R_X17, R_X9)
    @a.add_i(R_X9, R_X9, 1)
    @a.add_r(R_X16, R_X16, R_X17)
    @a.subs_i(R_X11, R_X11, 1)
    @a.b_cond(CC_NE, scalar)
    @a.bind(done)
    @fc.commit_dst64(@acc.dst, R_X16)
    nil

  -> emit_reduction
    return emit_byte_sum() if @byte_sum
    width = @fc.opt_cfg.pass_enabled?("unroll-loops") ? 8 : 1
    # Leave v23 for the second broadcast. v25..v31 can hold live
    # floating-point values across the reduction in leaf functions.
    width = 4 if width == 8 && @mask_op != nil
    # The schedule only orders already legal NEON instructions.
    # Unmeasured kernels retain the target's existing load order.
    lead = @fc.opt_cfg.apple_m3_schedule?(@fc.is_macho) ? 1 : 4
    paired = true
    if width == 8 && @reduce == :add && (@map == nil || @map == :xor)
      plan = @fc.opt_cfg.tuning().reduction_schedule(@fc.is_macho, @map != nil)
      lead = plan[0]
      paired = plan[1]
    lead = 2 if width == 4
    shift = width == 8 ? 4 : (width == 4 ? 3 : 1)
    repeat_label = @a.new_label()
    finish = @a.new_label()
    @fc.load_op64(R_X11, LLOP_VAL, @acc.dst)
    @a.fmov_d_x(R_D0, R_X11)
    @a.dup_2d_g(R_D24, R_X12) if @map != nil
    if @mask_op != nil
      @fc.load_op64(R_X11, @mask_op[0], @mask_op[1])
      @a.neg_x(R_X11, R_X11) if @negate_mask
      @a.dup_2d_g(R_D23, R_X11)
    i = 1
    while i < width
      @a.movi_zero_16b(i)
      i += 1
    @a.lsr_xi(R_X11, R_X10, shift)
    @a.cbz_x(R_X11, finish) if @cmp.k1 != LLOP_IMM
    @a.bind_loop(repeat_label)
    loaded = 0
    if width == 1
      @a.ldr_q_post(R_D16, R_X9, 16)
      loaded = 1
    else
      while loaded < 2 * lead
        load_reduction_pair(loaded, width, paired)
        loaded += 2
    i = 0
    while i < width
      vector_op(@map, R_D16 + i, R_D16 + i, R_D24) if @map != nil
      @a.and_16b(R_D16 + i, R_D16 + i, R_D23) if @mask_op != nil
      vector_op(@reduce, i, i, R_D16 + i)
      i += 1
      if (i & 1) == 0 && loaded < width
        load_reduction_pair(loaded, width, paired)
        loaded += 2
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
      if @mask_op != nil
        @a.fmov_x_d(R_X12, R_D23)
        @a.and_r(R_X17, R_X17, R_X12)
        @a.fmov_x_d(R_X12, R_D24) if @map != nil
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
    @a.bind_loop(repeat_label)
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

  # D4 and D5 hold the broadcast factors, D6 the explicit FMA
  # addend. Scalar iterations use the low lanes of the same registers.
  -> fp_step(step, r, factor, vector)
    op = step[0]
    left = step[3] ? factor : r
    right = step[3] ? r : factor
    if vector
      if op == :intrinsic
        # FMLA overwrites the addend. Store each accumulator directly
        # instead of copying the result back into the input register.
        dst = (@peer == nil ? R_D16 : R_D4) + r
        @a.orr_16b(dst, R_D6, R_D6) if @peer == nil
        @fp_single ? @a.fmla_4s(dst, left, right) : @a.fmla_2d(dst, left, right)
      elsif op == :fmul
        @fp_single ? @a.fmul_4s(r, left, right) : @a.fmul_2d(r, left, right)
      elsif op == :fadd
        @fp_single ? @a.fadd_4s(r, left, right) : @a.fadd_2d(r, left, right)
      else
        @fp_single ? @a.fsub_4s(r, left, right) : @a.fsub_2d(r, left, right)
    elsif op == :intrinsic
      acc = @peer == nil ? R_D6 : R_D4
      @fp_single ? @a.fmadd_s(r, left, right, acc) : @a.fmadd_d(r, left, right, acc)
    else
      fp_scalar(op, r, left, right)
    nil

  -> fp_scalar(op, dst, left, right)
    if op == :fmul
      @fp_single ? @a.fmul_s(dst, left, right) : @a.fmul_d(dst, left, right)
    elsif op == :fadd
      @fp_single ? @a.fadd_s(dst, left, right) : @a.fadd_d(dst, left, right)
    elsif op == :fsub
      @fp_single ? @a.fsub_s(dst, left, right) : @a.fsub_d(dst, left, right)
    else
      @fp_single ? @a.fdiv_s(dst, left, right) : @a.fdiv_d(dst, left, right)

  -> broadcast(reg, arg)
    @fc.load_op_fp_any(reg, arg[1], arg[2], @fp_single ? LLTY_F32 : LLTY_F64)
    @fp_single ? @a.dup_4s_elt0(reg, reg) : @a.dup_2d_elt0(reg, reg)
    nil

  # For a single input, v4 and v5 hold broadcast factors. With two
  # inputs v4..v7 hold the second group and at most one invariant
  # remains. Leave v8..v15 and the allocator's v17..v31 untouched.
  -> fp_factor(i, lane)
    return R_D4 + i if @peer == nil
    @fp_steps[i][1] == nil ? R_D4 + lane : R_D16

  # A store ahead of either input by less than a load group can feed a
  # later lane. Exact in-place updates are safe. Ignore the address tag.
  -> check_distance(src, width, scalar)
    safe = @a.new_label()
    @a.sub_r(R_X16, R_X12, src)
    @a.and_xi(R_X16, R_X16, 0x00FFFFFFFFFFFFFF)
    @a.cbz_x(R_X16, safe)
    @a.cmp_i(R_X16, width * 16)
    @a.b_cond(CC_LO, scalar)
    @a.bind(safe)
    nil

  -> load_reduction_pair(i, width, paired)
    if !paired
      # The final group owns the post-increment. Load its high half
      # first so both addresses still refer to this iteration.
      off = i == width - 2 ? 0 : (i + 2) * 16
      @a.ldr_q(R_D17 + i, R_X9, off + 16)
      if i == width - 2
        @a.ldr_q_post(R_D16 + i, R_X9, width * 16)
      else
        @a.ldr_q(R_D16 + i, R_X9, off)
    elsif i == width - 2
      @a.ldp_q_post(R_D16 + i, R_D17 + i, R_X9, width * 16)
    else
      @a.ldp_q(R_D16 + i, R_D17 + i, R_X9, (i + 2) * 16)
    nil

  -> load_group(first, base, width)
    if width >= 2
      @a.ldp_q(first + 2, first + 3, base, 32) if width == 4
      @a.ldp_q_post(first, first + 1, base, width * 16)
    else
      @a.ldr_q_post(first, base, 16)
    nil

  # Compute effective addresses only after the entry guard. Load the
  # offset first since a spilled operand can use x17 as scratch.
  -> load_address(reg, base, offset, header)
    if offset != nil
      @fc.load_op64(R_X11, offset[0], offset[1], header ? LLTY_PTR : LLTY_I64)
    @fc.load_op64(reg, LLOP_VAL, base, LLTY_PTR)
    if header
      @a.ldr_x(reg, reg)
      @a.ldrsw(R_X11, R_X11)
    if offset != nil
      @a.add_r(reg, reg, R_X11, (@byte_sum || @byte_stride != nil) ? 0 : ((@fp_single || @stream) ? 2 : 3))
    nil

  # Two independent cursors issue adjacent pairs of strided stores.
  # Prove that limit - 7 * step and the complete group (including
  # its next cursors) fit signed i64. Keep the original comparison
  # for negative or very large operands and the final 0..7 stores.
  -> emit_byte_fill(done)
    signed_cmp = @cmp.pred == :slt
    @fc.load_op64(R_X12, LLOP_VAL, @iv.dst)
    @a.cmp_r(R_X12, R_X10)
    @a.b_cond_far(signed_cmp ? CC_GE : CC_HS, done)
    load_address(R_X9, @base, @offset, @header)
    @fc.load_op64(R_X11, @byte_stride[0], @byte_stride[1])
    @fc.load_op64(R_X16, @bias[0], @bias[1])
    scalar = @a.new_label()
    groups = @a.new_label()
    tail = @a.new_label()
    finish = @a.new_label()
    @a.orr_r(R_X17, R_X10, R_X11)
    @a.orr_r(R_X17, R_X17, R_X12)
    @a.lsr_xi(R_X17, R_X17, 59)
    @a.cbnz_x(R_X17, scalar)
    @a.sub_r(R_X10, R_X10, R_X11, 3)
    @a.add_r(R_X10, R_X10, R_X11)
    @a.cmp_r(R_X12, R_X10)
    @a.b_cond(CC_GE, tail)
    @a.add_r(R_X17, R_X12, R_X11)
    @a.bind_loop(groups)
    i = 0
    while i < 4
      @a.strb_idx(R_X16, R_X9, R_X12)
      @a.strb_idx(R_X16, R_X9, R_X17)
      @a.add_r(R_X12, R_X12, R_X11, 1)
      @a.add_r(R_X17, R_X17, R_X11, 1)
      i += 1
    @a.cmp_r(R_X12, R_X10)
    @a.b_cond(CC_LT, groups)
    @a.bind(tail)
    @a.add_r(R_X10, R_X10, R_X11, 3)
    @a.sub_r(R_X10, R_X10, R_X11)
    @a.cmp_r(R_X12, R_X10)
    @a.b_cond(CC_GE, finish)
    @a.bind(scalar)
    @a.strb_idx(R_X16, R_X9, R_X12)
    @a.add_r(R_X12, R_X12, R_X11)
    @a.cmp_r(R_X12, R_X10)
    @a.b_cond(signed_cmp ? CC_LT : CC_LO, scalar)
    @a.bind(finish)
    # The final index may overshoot the upper bound.
    @fc.commit_dst64(@iv.dst, R_X12)
    @a.b(done)
    nil

  -> emit_float_map
    stride = @fp_single ? 4 : 8
    if @shared_gep
      @a.mov_r(R_X12, R_X9)
    else
      load_address(R_X12, @dst_address[0], @dst_address[1], @dst_address[2])
    # Compare and advance the effective addresses, including any
    # signed byte displacements left by address folding.
    @a.add_sp_imm(R_X9, R_X9, @src_bytes)
    @a.add_sp_imm(R_X12, R_X12, @dst_bytes)
    i = 0
    while i < @fp_steps.size()
      step = @fp_steps[i]
      broadcast(fp_factor(i, 0), step) if step[1] != nil
      broadcast(R_D6, step[4]) if step[4] != nil && @peer == nil
      i += 1

    width = @fp_width
    shift = (@fp_single ? 2 : 1) + (width == 4 ? 2 : (width == 2 ? 1 : 0))
    # When the store writes exactly the next load group, keep the
    # results in registers across the backedge. The zero-group test
    # must precede the initial load for short inputs.
    carry = @peer == nil && @shared_gep && @dst_bytes - @src_bytes == width * 16
    batch = @a.new_label()
    tail = @a.new_label()
    scalar = @a.new_label()
    done = @a.new_label()
    if @peer_is_dst
      @a.add_sp_imm(R_X17, R_X12, @peer.v2 - @dst_bytes)
    elsif @peer != nil
      load_address(R_X17, @peer_address[0], @peer_address[1], @peer_address[2])
      @a.add_sp_imm(R_X17, R_X17, @peer.v2)
    if !@shared_gep || @peer != nil
      @a.mov_r(R_X11, R_X10)
      check_distance(R_X9, width, scalar) if !@shared_gep
      check_distance(R_X17, width, scalar) if @peer != nil && (!@peer_is_dst || @peer.v2 != @dst_bytes)
    @a.lsr_xi(R_X11, R_X10, shift)
    @a.cbz_x(R_X11, tail)
    @a.bind_loop(batch) if !carry
    load_group(R_D0, R_X9, width)
    load_group(R_D4, R_X17, width) if @peer != nil
    @a.bind_loop(batch) if carry
    i = @fp_steps.size() - 1
    while i >= 0
      lane = 0
      while lane < width
        fp_step(@fp_steps[i], lane, fp_factor(i, lane), true)
        lane += 1
      i -= 1
    first = R_D0
    first = @peer == nil ? R_D16 : R_D4 if @fp_steps[0][0] == :intrinsic
    if width >= 2
      @a.stp_q(first + 2, first + 3, R_X12, 32) if width == 4
      @a.stp_q_post(first, first + 1, R_X12, width * 16)
    else
      @a.str_q_post(first, R_X12, 16)
    if carry && first != R_D0
      # FMLA writes its addend register, unlike the other operations.
      lane = 0
      while lane < width
        @a.orr_16b(lane, first + lane, first + lane)
        lane += 1
    @a.subs_i(R_X11, R_X11, 1)
    @a.b_cond(CC_NE, batch)
    # The scalar tail reads the last group we just stored.
    @a.sub_i(R_X9, R_X12, width * 16) if carry
    @a.bind(tail)
    @a.and_xi(R_X11, R_X10, (1 << shift) - 1)
    @a.cbz_x(R_X11, done)
    @a.bind(scalar)
    @fp_single ? @a.ldr_s(R_D0, R_X9) : @a.ldr_d(R_D0, R_X9)
    if @peer != nil
      @fp_single ? @a.ldr_s(R_D4, R_X17) : @a.ldr_d(R_D4, R_X17)
      @a.add_i(R_X17, R_X17, stride)
    i = @fp_steps.size() - 1
    while i >= 0
      fp_step(@fp_steps[i], R_D0, fp_factor(i, 0), false)
      i -= 1
    @fp_single ? @a.str_s(R_D0, R_X12) : @a.str_d(R_D0, R_X12)
    @a.add_i(R_X9, R_X9, stride)
    @a.add_i(R_X12, R_X12, stride)
    @a.subs_i(R_X11, R_X11, 1)
    @a.b_cond(CC_NE, scalar)
    @a.bind(done)
    nil


  # Each rounded product must be integral and have magnitude < 2^30.
  # With at most 2^20 terms and an integral seed in [0, 2^52), every
  # partial sum, in any grouping, fits exactly in the 53-bit significand.
  # Check eight products at a time before committing a group. If any
  # check fails, resume the ordered loop at the *start* of that group.
  # The unsigned seed test also rejects -0.0, infinities and NaNs.
  -> emit_exact_groups(ordered)
    @a.cmp_i(R_X11, 32)
    @a.b_cond(CC_LO, ordered)
    @a.cmp_i(R_X11, 256, 1)
    @a.b_cond(CC_HI, ordered)
    @a.fmov_x_d(R_X16, R_D0)
    @a.lsr_xi(R_X16, R_X16, 52)
    @a.cmp_i(R_X16, 1023 + 52)
    @a.b_cond(CC_HS, ordered)
    @a.frintn_d(R_D4, R_D0)
    @a.fcmp_d(R_D4, R_D0)
    @a.b_cond(CC_NE, ordered)
    @a.movz_x(R_X16, (1023 + 30) << 4, 3)
    # Keep four products independent and reduce the validation masks
    # as a tree. Only a fully checked group advances the pointers.
    @a.dup_2d_g(R_D1, R_X16)
    @a.movi_zero_16b(R_D6)
    @a.movi_zero_16b(R_D7)
    group = @a.new_label()
    finish = @a.new_label()
    @a.bind_loop(group)
    lane = 0
    while lane < 4
      @a.ldp_q(R_D2 + lane, R_D3 + lane, R_X9, lane * 16)
      @a.ldp_q(R_D16 + lane, R_D17 + lane, R_X12, lane * 16)
      @a.fmul_2d(R_D2 + lane, R_D2 + lane, R_D16 + lane)
      @a.fmul_2d(R_D3 + lane, R_D3 + lane, R_D17 + lane)
      lane += 2
    lane = 0
    while lane < 4
      @a.frintn_2d(R_D16 + lane, R_D2 + lane)
      @a.facgt_2d(R_D20 + lane, R_D1, R_D2 + lane)
      lane += 1
    lane = 0
    while lane < 4
      @a.fcmeq_2d(R_D16 + lane, R_D16 + lane, R_D2 + lane)
      @a.and_16b(R_D16 + lane, R_D16 + lane, R_D20 + lane)
      lane += 1
    @a.and_16b(R_D16, R_D16, R_D17)
    @a.and_16b(R_D18, R_D18, R_D19)
    @a.and_16b(R_D16, R_D16, R_D18)
    @a.uminv_16b(R_D16, R_D16)
    @a.fmov_x_d(R_X16, R_D16)
    @a.cbz_x(R_X16, finish)
    @a.fadd_2d(R_D2, R_D2, R_D4)
    @a.fadd_2d(R_D3, R_D3, R_D5)
    @a.fadd_2d(R_D6, R_D6, R_D2)
    @a.fadd_2d(R_D7, R_D7, R_D3)
    @a.add_i(R_X9, R_X9, 64)
    @a.add_i(R_X12, R_X12, 64)
    @a.sub_i(R_X11, R_X11, 8)
    @a.cmp_i(R_X11, 8)
    @a.b_cond(CC_HS, group)
    @a.bind(finish)
    @a.fadd_2d(R_D6, R_D6, R_D7)
    @a.faddp_d(R_D6, R_D6)
    @a.fadd_d(R_D0, R_D0, R_D6)

  -> emit_ordered_dot
    @fc.load_op_fp_any(R_D0, LLOP_VAL, @acc.dst, LLTY_F64)
    load_address(R_X12, @peer_address[0], @peer_address[1], @peer_address[2])
    # Paired loads keep the products scalar without changing the
    # order or contracting either add with its multiply.
    pairs = @a.new_label()
    tail = @a.new_label()
    done = @a.new_label()
    ordered = @a.new_label()
    @a.mov_r(R_X11, R_X10)
    emit_exact_groups(ordered) if @cmp.k1 != LLOP_IMM || (@cmp.v1 >= 32 && @cmp.v1 <= 1048576)
    @a.bind(ordered)
    @a.lsr_xi(R_X11, R_X11, 1)
    @a.cbz_x(R_X11, tail)
    @a.bind_loop(pairs)
    @a.ldp_d(R_D1, R_D3, R_X9)
    @a.ldp_d(R_D2, R_D4, R_X12)
    @a.fmul_d(R_D1, R_D1, R_D2)
    @a.fmul_d(R_D3, R_D3, R_D4)
    @a.add_i(R_X9, R_X9, 16)
    @a.add_i(R_X12, R_X12, 16)
    @a.fadd_d(R_D0, R_D0, R_D1)
    @a.fadd_d(R_D0, R_D0, R_D3)
    @a.subs_i(R_X11, R_X11, 1)
    @a.b_cond(CC_NE, pairs)
    @a.bind(tail)
    @a.tbz(R_X10, 0, done)
    @a.ldr_d(R_D1, R_X9)
    @a.ldr_d(R_D2, R_X12)
    @a.fmul_d(R_D1, R_D1, R_D2)
    @a.fadd_d(R_D0, R_D0, R_D1)
    @a.bind(done)
    @fc.store_val_f64(@acc.dst, R_D0)

  -> emit
    done = @fc.branch_target_label(@head.id, @head.insts[1].v2)
    @fc.load_op64(R_X10, @cmp.k1, @cmp.v1)
    return emit_byte_fill(done) if @byte_stride != nil
    if @cmp.k1 != LLOP_IMM
      @a.cmp_i(R_X10, 0)
      @a.b_cond_far(@cmp.pred == :slt ? CC_LE : CC_EQ, done)
    load_address(R_X9, @base, @offset, @header) if @cycle_ops == nil
    if @cycle_ops != nil
      emit_fp_cycle()
    elsif @ordered_dot
      emit_ordered_dot()
    elsif @stream
      emit_stream()
    elsif @fp_steps != nil
      emit_float_map()
    else
      if @bias != nil
        @fc.load_op64(R_X12, @bias[0], @bias[1])
      elsif @acc == nil
        @a.movz_x(R_X12, 0)
      if @ahead != nil
        emit_modular_add()
      elsif @acc == nil
        emit_fill()
      else
        emit_repeated(done) if @repeats != nil
        emit_reduction()
    @fc.commit_dst64(@iv.dst, R_X10)
    @a.b(done)
    nil
