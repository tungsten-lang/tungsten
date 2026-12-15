# Split closed i128 arithmetic into two i64 SSA streams before folding.
# Low halves keep their IDs. Preassign the high halves so back edges
# and forward references never depend on the block traversal order.
use ./ll_parser

+ LLLimbSplit
  -> new(@ir)
    @high = {}
    @zero_high = {}
    @zero = [LLOP_IMM, 0]

  # Leave calls, memory, variable shifts and the wide ABI untouched.
  # Validate the entire graph before changing any definition.
  -> eligible?()
    return false if @ir.ret_ty == LLTY_I128 || @ir.param_tys.include?(LLTY_I128)
    buf = [0, 0, 0]
    useful = false
    bi = 0
    while bi < @ir.blocks.size()
      blk = @ir.blocks[bi]
      bi += 1
      ii = 0
      while ii < blk.insts.size()
        ins = blk.insts[ii]
        ii += 1
        op = ins.op
        if ins.ty == LLTY_I128
          if op == :zext
            return false if ins.ty2 != LLTY_I64
            @zero_high[ins.dst] = true
          elsif op == :shl || op == :lshr
            return false if ins.k1 != LLOP_IMM || ins.v1 != 64
          elsif op == :icmp
            return false if ins.pred != :uge && ins.pred != :ult
          elsif op == :add || op == :sub || op == :mul
            useful = true
          elsif op != :or && op != :and && op != :xor && op != :copy
            return false
        elsif op == :trunc && ins.ty2 == LLTY_I128
          return false if ins.ty != LLTY_I64
        else
          count = ins.collect_val_uses(buf, -1)
          return false if count < 0
          while count > 0
            count -= 1
            return false if @ir.val_tys[buf[count]] == LLTY_I128
    useful

  -> half(kind, v, high)
    if kind == LLOP_VAL
      return @zero if high && @zero_high[v]
      return [kind, high ? @high[v] : v]
    bits = (high ? (v >> 64) : v) & 0xFFFFFFFFFFFFFFFF
    [LLOP_IMM, bits > 0x7FFFFFFFFFFFFFFF ? bits - ((1 ## int) << 64) : bits]

  -> emit(op, dst, x, y = nil, pred = nil)
    id = dst == nil ? @ir.alloc_anon_val(op == :icmp ? LLTY_I1 : LLTY_I64) : dst
    ins = LLInst.new(op, id, LLTY_I64)
    ins.ty2 = LLTY_I1 if op == :zext
    ins.pred = pred
    ins.k0 = x[0]; ins.v0 = x[1]
    if y != nil
      ins.k1 = y[0]; ins.v1 = y[1]
    @out.push(ins)
    [LLOP_VAL, id]

  -> split(ins)
    dst = ins.dst
    op = ins.op
    if op == :trunc
      emit(:copy, dst, half(ins.k0, ins.v0, false))
      return nil
    hi = @high[dst]
    if op == :zext
      emit(:copy, dst, [ins.k0, ins.v0])
      return nil
    x = half(ins.k0, ins.v0, false)
    u = half(ins.k0, ins.v0, true)
    if op == :copy || op == :shl || op == :lshr
      emit(:copy, dst, op == :shl ? @zero : (op == :lshr ? u : x))
      emit(:copy, hi, op == :lshr ? @zero : (op == :shl ? x : u))
      return nil
    y = half(ins.k1, ins.v1, false)
    v = half(ins.k1, ins.v1, true)
    if op == :icmp
      equal = emit(:icmp, nil, u, v, :eq)
      low = emit(:icmp, nil, x, y, ins.pred)
      high = emit(:icmp, nil, u, v, ins.pred)
      sel = LLInst.new(:select, dst, LLTY_I1)
      sel.k0 = equal[0]; sel.v0 = equal[1]
      sel.k1 = low[0]; sel.v1 = low[1]
      sel.k2 = high[0]; sel.v2 = high[1]
      @out.push(sel)
      return nil
    if op == :add || op == :sub
      lower = emit(op, dst, x, y)
      flag = op == :add ? emit(:icmp, nil, lower, x, :ult) : emit(:icmp, nil, x, y, :ult)
      carry = emit(:zext, nil, flag)
      # Keep the high operands live across the low-word result, so
      # ADC/SBC can consume them directly after the carry test.
      upper = emit(op, nil, u, v)
      emit(op, hi, upper, carry)
    elsif op == :mul
      emit(:mul, dst, x, y)
      # Do not create dead multiplies and temporaries for a widened
      # word. Full-width inputs still need both cross products.
      uz = u[0] == LLOP_IMM && u[1] == 0
      vz = v[0] == LLOP_IMM && v[1] == 0
      if uz && vz
        emit(:umulh, hi, x, y)
      else
        upper = emit(:umulh, nil, x, y)
        if uz
          cross = emit(:mul, nil, x, v)
        elsif vz
          cross = emit(:mul, nil, y, u)
        else
          cross = emit(:add, nil, emit(:mul, nil, x, v), emit(:mul, nil, y, u))
        emit(:add, hi, upper, cross)
    else
      emit(op, dst, x, y)
      emit(op, hi, u, v)
    nil

  -> run()
    return false if !eligible?()
    i = 0
    n = @ir.n_vals
    while i < n
      if @ir.val_tys[i] == LLTY_I128
        @high[i] = @ir.alloc_anon_val(LLTY_I64) if !@zero_high[i]
        @ir.val_tys[i] = LLTY_I64
      i += 1
    @ir.blocks.each ->(blk)
      phis = []
      blk.phis.each ->(ph)
        phis.push(ph)
        if ph.ty == LLTY_I128
          ph.ty = LLTY_I64
          h = ph.clone()
          h.dst = @high[ph.dst]
          phis.push(h)
          j = 0
          while j < ph.extra.size()
            e = ph.extra[j]
            low = half(e[1], e[2], false)
            high = half(e[1], e[2], true)
            ph.extra[j] = [e[0], low[0], low[1]]
            h.extra[j] = [e[0], high[0], high[1]]
            j += 1
      blk.phis = phis
      @out = []
      blk.insts.each ->(ins)
        if ins.ty == LLTY_I128 || (ins.op == :trunc && ins.ty2 == LLTY_I128)
          split(ins)
        else
          @out.push(ins)
      blk.insts = @out
    true
