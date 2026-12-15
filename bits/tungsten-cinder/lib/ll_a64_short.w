# Vectorize short loops that accumulate contributions into memory.
# Only the independent expressions run in parallel. Apply each pair
# of updates in the original order, including repeated destinations.
use ./ll_opt
use ./a64

+ LLA64ShortFP
  ro :body, :rows, :shape, :inputs, :region, :entry
  ro :base, :slots, :slots_addr, :start_addr

  -> new(@fc, @head)
    @ir = @fc.fn_ir
    @a = @fc.a
    @ops = []
    # Nonnegative IDs are SSA operands. Negative IDs index stores.
    @writes = []
    @mem = {}
    @terms = {}
    @ptrs = {}
    @defined = {}
    @values = {}
    @base = -1
    @slots = -1
    @offset = -1
    @start_addr = -1
    @costly = false
    @rows = []
    @shape = []
    @inputs = []
    @region = []

  -> scan?(incoming)
    return false if @head.phis.size() != 1 || @head.insts.size() != 2 || @head.id == 0
    return false if @ir.val_uses == nil || @ir.n_vals > 4096 || @ir.is_preserve_most || @fc.omit_frame
    return false if @fc.opt_cfg.strict_math || @fc.has_wide128 || @fc.has_tls_call || @fc.has_inline_asm || @fc.has_returns_twice
    cmp = @head.insts[0]; br = @head.insts[1]
    return false if cmp.k1 != LLOP_IMM || cmp.v1 < 2 || cmp.v1 > 64 || br.op != :cond_br
    return false if br.v2 == 0 || br.v1 <= @head.id || br.v1 == br.v2 || br.v2 == @head.id || incoming[br.v1] != 1 || incoming[@head.id] != 2
    @body = @ir.blocks[br.v1]
    n = @body.insts.size()
    return false if n < 6 || n > 80 || @body.phis.size() != 0
    start = ll_counted_init(@head, @body, cmp.v1)
    return false if start == nil || start[1] != LLOP_IMM || start[2] < 0
    @entry = start[0]
    return false if @entry == @head.id || @entry == @body.id
    @lo = start[2]
    @end = cmp.v1
    # Limit matching costs and the amount of straight-line code.
    return false if @end - @lo < 1 || @end - @lo > 6 || (@end - @lo) * n > 240

    # Only the store effects may leave the loop.
    iv = @head.phis[0]
    local = Array.new(@ir.n_vals, 0)
    @head.add_uses(local)
    @body.add_uses(local)
    return false if @ir.val_uses[cmp.dst] != 1 || local[iv.dst] != @ir.val_uses[iv.dst]
    @terms[iv.dst] = [1, 0, 0]
    @defined[iv.dst] = true
    @defined[cmp.dst] = true
    i = 0
    while i < n
      ins = @body.insts[i]
      i += 1
      if ins.dst >= 0
        return false if local[ins.dst] != @ir.val_uses[ins.dst]
        @defined[ins.dst] = true
    i = 0
    while i < n - 2
      return false if !step?(@body.insts[i])
      i += 1
    return false if @writes.size() == 0 || @base < 0
    normalize?()

  # Each integer term is stride * iv + bias + factor * array_start.
  # Bounded coefficients keep all byte offsets in immediate range.
  -> step?(ins)
    op = ins.op
    if op == :load || op == :store
      return false if ins.guarded_access?()
      # Only array-data stores are disjoint from the tagged slot
      # pointer and signed start field. A raw base needs no header.
      if op == :load && ins.pred == :array_header
        return false if @writes.size() != 0 || ins.k0 != LLOP_VAL || @defined[ins.v0] || ins.v2 != 0
        if ins.ty == LLTY_PTR && @slots < 0 && @base < 0
          @slots = ins.dst
          @slots_addr = ins.v0
          return true
        if ins.ty == LLTY_I32 && @offset < 0 && @base < 0
          @offset = ins.dst
          @start_addr = ins.v0
          return true
        return false
      return false if ins.ty != LLTY_F64 || (op == :load ? ins.k0 : ins.k1) != LLOP_VAL
      ref = @ptrs[op == :load ? ins.v0 : ins.v1]
      return false if ref == nil || ins.v2 < -256 || ins.v2 > 255
      addr = [ref[0], ref[1] + ins.v2]
      return false if addr[1] < 0 || addr[1] % 8 != 0 || addr[0] * (@end - 1) + addr[1] > 32760
      if op == :load
        @mem[ins.dst] = addr
        @values[ins.dst] = true
        @ops.push([:load, ins.dst])
      else
        return false if (@slots >= 0 && ins.pred != :array_data) || ins.k0 != LLOP_VAL || !@values[ins.v0]
        @writes.push(addr)
        @ops.push([:store, -@writes.size(), ins.v0])
      return true
    if op == :sext && ins.ty == LLTY_I64 && ins.ty2 == LLTY_I32 && ins.k0 == LLOP_VAL && ins.v0 == @offset
      @terms[ins.dst] = [0, 0, 1]
      return true
    if (op == :add || op == :mul || op == :shl) && ins.ty == LLTY_I64 && ins.k0 == LLOP_VAL
      x = @terms[ins.v0]
      return false if x == nil
      if ins.k1 == LLOP_IMM && ins.v1 >= 0 && ins.v1 <= 4095
        if op == :add
          t = [x[0], x[1] + ins.v1, x[2]]
        else
          # Strength reduction already replaced power-of-two strides.
          return false if op == :shl && ins.v1 > 11
          scale = op == :shl ? 1 << ins.v1 : ins.v1
          t = [x[0] * scale, x[1] * scale, x[2] * scale]
      elsif op == :add && ins.k1 == LLOP_VAL && @terms[ins.v1] != nil
        y = @terms[ins.v1]
        t = [x[0] + y[0], x[1] + y[1], x[2] + y[2]]
      else
        return false
      return false if t[0] > 4095 || t[1] > 4095 || t[2] > 1
      @terms[ins.dst] = t
      return true
    if op == :gep && ins.k0 == LLOP_VAL && ins.extra != nil && ins.extra.size() == 1 && ins.v1 == 0
      arg = ins.extra[0]
      return false if arg[0] != LLOP_VAL || arg[2] != 8
      t = @terms[arg[1]]
      return false if t == nil
      if @slots >= 0
        return false if ins.v0 != @slots || @offset < 0 || t[2] != 1
      elsif @defined[ins.v0] || @offset >= 0
        return false
      @base = ins.v0 if @base < 0
      return false if @base != ins.v0
      @ptrs[ins.dst] = [8 * t[0], 8 * t[1]]
      return true

    return false if ins.ty != LLTY_F64 || ins.dst < 0
    if op == :fadd || op == :fsub || op == :fmul || op == :fdiv
      return false if !operand?(ins.k0, ins.v0) || !operand?(ins.k1, ins.v1)
      @costly = true if op == :fdiv
      @ops.push([op, ins.dst, ins.v0, ins.v1])
    elsif op == :intrinsic
      root = ins.pred == "sqrt.f64"
      return false if !root && ins.pred != "fmuladd.f64" && ins.pred != "fma.f64"
      return false if ins.extra == nil || ins.extra.size() != (root ? 1 : 3)
      args = [root ? :sqrt : :fma, ins.dst]
      i = 0
      while i < ins.extra.size()
        arg = ins.extra[i]
        i += 1
        return false if arg[0] != LLTY_F64 || !operand?(arg[1], arg[2])
        args.push(arg[2])
      @costly = true if root
      @ops.push(args)
    else
      return false
    @values[ins.dst] = true
    true

  -> operand?(k, id)
    return false if k != LLOP_VAL
    return true if @values[id]
    return false if @defined[id]
    @ops.push([:splat, id])
    @inputs.push(id)
    @values[id] = true
    true

  # Replace each private load/update/store by a single ordered
  # update. The loads used by other operations must refer to a
  # disjoint read-only set over the entire region.
  -> normalize?
    defs = {}
    skip = {}
    refs = {}
    i = 0
    while i < @ops.size()
      op = @ops[i]
      if op[0] == :store
        addr = @writes[-op[1] - 1]
        update = defs[op[2]]
        return false if update == nil || @ir.val_uses[op[2]] != 1
        kind = update[0]
        return false if kind != :fadd && kind != :fsub && kind != :fma
        src = kind == :fma ? update[4] : update[2]
        old = @mem[src]
        return false if old == nil || old[0] != addr[0] || old[1] != addr[1] || @ir.val_uses[src] != 1
        skip[src] = true
        skip[op[2]] = true
        @ops[i] = kind == :fma ? [:mac, op[1], update[2], update[3]] : [kind == :fadd ? :plus : :minus, op[1], update[3]]
      else
        defs[op[1]] = op
      i += 1
    # Number operations in program order. Each shape entry holds
    # an opcode followed by indices of earlier operations. Row i
    # gives the byte offset of each memory operation on trip i.
    ids = {}
    i = 0
    while i < @ops.size()
      op = @ops[i]
      if !skip[op[1]]
        k = @shape.size()
        ids[op[1]] = k
        refs[k] = @mem[op[1]] if op[0] == :load
        refs[k] = @writes[-op[1] - 1] if op[1] < 0
        item = [op[0]]
        j = 2
        while j < op.size()
          return false if ids[op[j]] == nil
          item.push(ids[op[j]])
          j += 1
        @shape.push(item)
      i += 1
    i = @lo
    while i < @end
      row = []
      j = 0
      while j < @shape.size()
        ref = refs[j]
        row.push(ref == nil ? -1 : ref[0] * i + ref[1])
        j += 1
      @rows.push(row)
      i += 1
    true

  -> same?(other)
    if @slots >= 0
      return false if other.slots < 0 || @slots_addr != other.slots_addr || @start_addr != other.start_addr
    elsif other.slots >= 0 || @base != other.base
      return false
    @inputs == other.inputs && @shape == other.shape

  # A strided scale-and-add can also use consecutive fields of
  # one iteration as its lanes. Never cross an intervening write.
  -> fields?
    return false if @inputs.size() != 1 || @shape.size() < 5 || @shape.size() % 2 == 0
    # Require a scale factor followed by alternating loads and FMAs.
    # The scale can first appear as an operand of the first FMA.
    scale = @shape[0][0] == :splat ? 0 : 1
    return false if @shape[scale][0] != :splat
    j = 2
    while j < @shape.size()
      src = j == 2 ? 1 - scale : j - 1
      op = @shape[j]
      return false if @shape[src][0] != :load || op[0] != :mac || op[1] != scale || op[2] != src
      j += 2
    i = 0
    while i < @rows.size()
      row = @rows[i]
      row[1] = row[0] if scale == 1
      j = 1
      while j + 3 < @shape.size()
        return false if row[j] > 255 || row[j + 1] > 255
        return false if row[j] + 8 != row[j + 2] || row[j + 1] + 8 != row[j + 3]
        j += 4
      i += 1
    true

  -> emit_fields
    a = @a
    @fc.load_op_f64(R_D0, LLOP_VAL, @inputs[0])
    @rows.each ->(row)
      j = 1
      while j + 3 < @shape.size()
        a.ldur_q(R_D1, R_X12, row[j + 1])
        a.ldur_q(R_D2, R_X12, row[j])
        a.fmla_2d_lane0(R_D1, R_D2, R_D0)
        a.stur_q(R_D1, R_X12, row[j + 1])
        j += 4
      if j < @shape.size()
        a.ldr_d(R_D1, R_X12, row[j + 1])
        a.ldr_d(R_D2, R_X12, row[j])
        a.fmadd_d(R_D1, R_D0, R_D2, R_D1)
        a.str_d(R_D1, R_X12, row[j + 1])

  -> match?(incoming)
    return false if !scan?(incoming)
    @region.push(@body)
    @last_head = @head
    # For plain multiply-adds, vectorize fields within an iteration.
    # Reserve cross-iteration packing for divide or square root.
    if !@costly
      @adj_store = {}
      return independent?() && fields?()
    # Consecutive loops can have different trip counts and offsets
    # but must have the same operation graph and invariant inputs.
    while @rows.size() < 12
      next_id = @last_head.insts[1].v2
      break if next_id <= @last_head.id
      head = @ir.blocks[next_id]
      other = LLA64ShortFP.new(@fc, head)
      break if !other.scan?(incoming) || other.entry != @last_head.id || !same?(other)
      break if @rows.size() + other.rows.size() > 12
      @region.push(head)
      @region.push(other.body)
      @last_head = head
      other.rows.each ->(row)
        @rows.push(row)
    return false if @rows.size() < 2 || @rows.size() % 2 != 0
    return false if @shape.size() * @rows.size() > 480
    pair_accesses()
    independent?() && allocate?()

  # Pair adjacent doubles only when a single unscaled Q load or
  # store covers both addresses in every iteration.
  -> adjacent?(lo, hi)
    i = 0
    while i < @rows.size()
      row = @rows[i]
      return false if row[lo] > 255 || row[lo] + 8 != row[hi]
      i += 1
    true

  -> pair_accesses
    @adj_load = {}
    @adj_store = {}
    prev = -1
    j = 0
    while j < @shape.size()
      item = @shape[j]
      if item[0] == :load && @adj_load[j] == nil
        k = j + 1
        while k < @shape.size()
          if @shape[k][0] == :load && @adj_load[k] == nil && adjacent?(j, k)
            @adj_load[j] = k
            @adj_load[k] = -1
            break
          k += 1
      elsif @rows[0][j] >= 0 && item[0] != :load
        same = prev >= 0 && @shape[prev][0] == item[0]
        if same && (item[0] != :mac || @shape[prev][2] == item[2]) && adjacent?(prev, j)
          # Delay the first update. Keep its operand live through
          # the second, so both contributions can be transposed.
          @adj_store[prev] = -1
          @adj_store[j] = prev
          item.push(@shape[prev][1])
          prev = -1
        else
          prev = j
      j += 1

  # Every offset is an exact multiple of eight from one common
  # pointer. Immutable reads cannot intersect an accumulator. Every
  # accumulator must always be scalar or the same half of a pair.
  # Across two lanes a repeated address must occur at the same
  # update, where lane zero is applied first.
  -> independent?
    reads = {}
    layout = {}
    @final = {}
    @accumulators = 0
    i = 0
    while i < @rows.size()
      row = @rows[i]
      j = 0
      while j < @shape.size()
        off = row[j]
        if @shape[j][0] == :load
          return false if @final[off] != nil
          reads[off] = true
        elsif off >= 0
          return false if reads[off] || @final[off] == i
          return false if i % 2 == 1 && @final[off] == i - 1 && @rows[i - 1][j] != off
          side = @adj_store[j] == nil ? 0 : (@adj_store[j] < 0 ? -1 : 1)
          return false if layout[off] != nil && layout[off] != side
          @accumulators += 1 if layout[off] == nil && side != -1
          layout[off] = side
          @final[off] = i
        j += 1
      i += 1
    true

  # The normal allocator reserves v0..v7 and v16 for scratch and
  # only gives v17..v24 to block-local values. In a leaf, v25..v31
  # may also contain live arguments or PHIs. Keep those intact.
  -> allocate?
    last = {}
    j = 0
    while j < @shape.size()
      item = @shape[j]
      k = 1
      while k < item.size()
        last[item[k]] = j
        k += 1
      j += 1
    pool = [1, 2, 3, 4, 5, 6, 7, 17, 18, 19, 20, 21, 22, 23, 24]
    occupied = @fc.slot_reg_f.values()
    r = 25
    while r <= 31
      pool.push(r) if @fc.has_any_call || !occupied.include?(r)
      r += 1
    # The same expression repeats for each pair. Assign registers
    # once, reusing dying inputs (the addend for destructive FMLA).
    @regs = {}
    j = 0
    while j < @shape.size()
      item = @shape[j]
      if @adj_load[j] != nil
        if @adj_load[j] >= 0
          return false if pool.size() < 2 || last[j] == nil || last[@adj_load[j]] == nil
          @regs[j] = pool.pop()
          @regs[@adj_load[j]] = pool.pop()
      elsif @rows[0][j] < 0 || item[0] == :load
        return false if pool.size() == 0 || last[j] == nil
        idx = item[0] == :fma ? 3 : 1
        if item.size() > idx && last[item[idx]] == j
          @regs[j] = @regs[item[idx]]
          last[item[idx]] = -1
        elsif item.size() == 3 && last[item[2]] == j
          @regs[j] = @regs[item[2]]
          last[item[2]] = -1
        else
          @regs[j] = pool.pop()
      k = 1
      while k < item.size()
        id = item[k]
        if last[id] == j
          pool.push(@regs[id])
          last[id] = -1
        k += 1
      j += 1
    @free = []
    used = @regs.values()
    pool.each ->(r)
      @free.push(r) if !used.include?(r)
    # Keep invariant broadcasts across all pairs when there are
    # registers left after reserving space for every accumulator.
    @broadcast = {}
    if @rows.size() > 2 && @inputs.size() > 0
      j = 0
      while j < @shape.size() && @free.size() > @accumulators
        if @shape[j][0] == :splat
          @regs[j] = @free.pop()
          @broadcast[j] = true
        j += 1
    @cache = {}
    true

  # Use registers left over after allocating the expression for
  # ordered accumulators. On exhaustion, update memory directly.
  # A cached value is written back on its final update only.
  -> update(kind, off, i, x, y, z, hi)
    a = @a
    pair = z >= 0
    reg = @cache[off]
    if reg == nil
      reg = @free.size() == 0 ? R_D0 : @free.pop()
      pair ? a.ldur_q(reg, R_X12, off) : a.ldr_d(reg, R_X12, off)
      @cache[off] = reg if reg != R_D0
    if pair
      hi ? a.zip2_2d(R_D16, z, x) : a.zip1_2d(R_D16, z, x)
      if kind == :mac
        hi ? a.fmla_2d_lane1(reg, R_D16, y) : a.fmla_2d_lane0(reg, R_D16, y)
      elsif kind == :minus
        a.fsub_2d(reg, reg, R_D16)
      else
        a.fadd_2d(reg, reg, R_D16)
    else
      if hi
        a.umov_d_lane1(R_D16, x)
        x = R_D16
      if kind == :mac
        hi ? a.fmla_d_lane1(reg, x, y) : a.fmadd_d(reg, x, y, reg)
      elsif kind == :minus
        a.fsub_d(reg, reg, x)
      else
        a.fadd_d(reg, reg, x)
    if @final[off] == i || reg == R_D0
      pair ? a.stur_q(reg, R_X12, off) : a.str_d(reg, R_X12, off)
      @free.push(reg) if reg != R_D0

  -> emit_pair(i)
    a = @a
    lo = @rows[i]; hi = @rows[i + 1]
    splat = 0
    j = 0
    while j < @shape.size()
      item = @shape[j]; op = item[0]
      rd = @regs[j]
      x = item.size() > 1 ? @regs[item[1]] : 0
      y = item.size() > 2 ? @regs[item[2]] : 0
      if @adj_load[j] != nil
        if @adj_load[j] >= 0
          a.ldur_q(R_D0, R_X12, lo[j])
          r = R_D0
          if lo[j] != hi[j]
            r = R_D16
            a.ldur_q(r, R_X12, hi[j])
          a.zip1_2d(rd, R_D0, r)
          a.zip2_2d(@regs[@adj_load[j]], R_D0, r)
      elsif op == :load
        a.ldr_d(rd, R_X12, lo[j])
        if lo[j] == hi[j]
          a.dup_2d_elt0(rd, rd)
        else
          a.ldr_d(R_D0, R_X12, hi[j])
          a.zip1_2d(rd, rd, R_D0)
      elsif op == :splat
        if i == 0 || @broadcast[j] == nil
          src = @fc.reg_op_fp(rd, LLOP_VAL, @inputs[splat], LLTY_F64)
          a.dup_2d_elt0(rd, src)
        splat += 1
      elsif op == :fma
        z = @regs[item[3]]
        a.orr_16b(rd, z, z) if rd != z
        a.fmla_2d(rd, x, y)
      elsif op == :sqrt
        a.fsqrt_2d(rd, x)
      elsif op == :fmul
        a.fmul_2d(rd, x, y)
      elsif op == :fadd
        a.fadd_2d(rd, x, y)
      elsif op == :fsub
        a.fsub_2d(rd, x, y)
      elsif op == :fdiv
        a.fdiv_2d(rd, x, y)
      elsif @adj_store[j] != nil
        prev = @adj_store[j]
        if prev >= 0
          z = @regs[@shape[prev][1]]
          update(op, lo[prev], i, x, y, z, false)
          update(op, hi[prev], i + 1, x, y, z, true)
      else
        update(op, lo[j], i, x, y, -1, false)
        update(op, hi[j], i + 1, x, y, -1, true)
      j += 1

  -> emit
    if @slots >= 0
      @fc.load_op64(R_X12, LLOP_VAL, @slots_addr, LLTY_PTR)
      @a.ldr_x(R_X12, R_X12)
      @fc.load_op64(R_X11, LLOP_VAL, @start_addr, LLTY_PTR)
      @a.ldrsw(R_X11, R_X11, 0)
      @a.add_r(R_X12, R_X12, R_X11, 3)
    else
      @fc.load_op64(R_X12, LLOP_VAL, @base, LLTY_PTR)
    if !@costly
      emit_fields()
    else
      i = 0
      while i < @rows.size()
        emit_pair(i)
        i += 2
    @a.b(@fc.branch_target_label(@last_head.id, @last_head.insts[1].v2))
