# cinder/ll_a64_vec — 128-bit vectors (`ll_vec128.w`) on ARM64: which register each lives in, and the code.
#
# A function with such values gets its own allocation of the floating-point registers, for scalars and
# vectors together, with exact live ranges across blocks. Everything else in the backend reads a value's home
# through its stack slot, so a value in a register gets a slot number past any real frame
# (LL_REG_SLOT + 8 * register). Two values in one register then compare equal, as two in one stack slot do.
#
#   v0 v1 v2 v16   scratch, never a home
#   v17..v31       homes, lost at a call
#   v3..v7         homes in a function where nothing clobbers them, but not for its parameters
#   v8..v15        homes, saved by this function on entry
#
# A call keeps only the low halves of v8..v15. So a vector that lives across one has to stay in memory, while
# a scalar can stay in v8..v15.

use ./a64
use ./ll_parser
use ./ll_opt

LL_VEC_MAX_VALUES = 700    # past this many values (or blocks) everything stays in memory
LL_VEC_MAX_BLOCKS = 400

LL_VEC_ANY    = 0
LL_VEC_SAVED  = 1    # only v8..v15
LL_VEC_MEMORY = 2

-> ll_fp_bank?(ty)
  ty == LLTY_V2I64 || ty == LLTY_F64 || ty == LLTY_F32 || ty == LLTY_F16

# Does `ins` destroy v3..v7 and v17..v31, as a call does?
-> ll_vec_clobber?(ins)
  op = ins.op
  return false if ins.whole_vector?()
  return false if ins.ty == LLTY_V2I64 && (op == :load || op == :store || op == :copy || op == :and || op == :or || op == :xor)
  return false if op == :intrinsic && ll_hint_intrinsic?(ins.pred)
  ins.clobbers_fp_scratch?()

# Could `ins` read a symbol's address?
-> ll_symbol_operand?(ins)
  return true if ins.k0 == LLOP_SYM || ins.k1 == LLOP_SYM || ins.k2 == LLOP_SYM
  # GEP terms are [kind, index, scale]. An ordinary field offset or
  # SSA index does not invoke the thread-local address resolver.
  if ins.op == :gep && ins.extra != nil
    i = 0
    while i < ins.extra.size()
      return true if ins.extra[i][0] == LLOP_SYM
      i += 1
  false

+ LLA64VecRegs
  rw :home     # value id -> register, or -1 for memory

  -> new(@fn_ir, @owner, @tls)
    @home = nil
    @ids = []            # node -> value id
    @node = nil          # value id -> node, or -1
    @n = 0
    @adj = nil           # n * n flags
    @weight = nil
    @kind = nil          # LL_VEC_*
    @wide = nil          # holds a vector
    @param = nil
    @affinity = []       # [weight, node, node]
    @unread = []         # value ids without a node
    @leaf = true
    @conflicts = true    # `build?` fills `adj`
    @block_weight = nil

  -> run?
    blocks = @fn_ir.blocks
    return false if blocks.size() > LL_VEC_MAX_BLOCKS
    collect()
    return false if @n > LL_VEC_MAX_VALUES
    weigh_blocks()
    return false if !build?()
    best = color(true)
    if best[0] > 0
      other = color(false)
      best = other if other[0] < best[0]
    @home = Array.new(@fn_ir.n_vals, -1)
    i = 0
    while i < @n
      @home[@ids[i]] = best[1][i]
      i += 1
    # A result that nothing reads goes to a scratch register instead of a stack slot.
    @unread.each ->(id)
      @home[id] = R_D0
    true

  # For a function whose values have stack slots already: the floating-point slots (slot -> true) that no call finds
  # alive, or nil if that is not known. They can live in caller-saved registers.
  -> call_free_slots
    return nil if @fn_ir.blocks.size() > LL_VEC_MAX_BLOCKS
    collect()
    return nil if @n > LL_VEC_MAX_VALUES
    weigh_blocks()
    @conflicts = false
    return nil if !build?()
    free = {}
    i = 0
    while i < @n
      off = @fn_ir.val_slot[@ids[i]]
      free[off] = @kind[i] == LL_VEC_ANY && free[off] != false
      i += 1
    free

  # A node for every value of the bank that something reads.
  -> collect
    used = Array.new(@fn_ir.n_vals, false)
    buf = [0, 0, 0, 0]
    @fn_ir.blocks.each ->(blk)
      blk.phis.each ->(ph)
        ph.extra.each ->(arg)
          used[arg[2]] = true if arg[1] == LLOP_VAL
      blk.insts.each ->(ins)
        cnt = ins.collect_val_uses(buf, -1)
        j = 0
        while j < cnt
          used[buf[j]] = true
          j += 1
    @node = Array.new(@fn_ir.n_vals, -1)
    tys = @fn_ir.val_tys
    i = 0
    while i < @fn_ir.n_vals
      if ll_fp_bank?(tys[i])
        if used[i]
          @node[i] = @n
          @ids.push(i)
          @n += 1
        else
          @unread.push(i)
      i += 1
    nil

  # 8 per loop around a block, nothing for a block that ends in a trap.
  -> weigh_blocks
    blocks = @fn_ir.blocks
    nb = blocks.size()
    @block_weight = Array.new(nb, 1)
    @preds = ll_live_predecessors(blocks, nil)
    inside = ll_dom_tree_intervals(@fn_ir, @preds)
    tin = inside[0]
    tout = inside[1]
    mark = Array.new(nb, -1)
    h = 0
    while h < nb
      work = []
      mark[h] = h
      @preds[h].each ->(p)
        if tin[p] >= 0 && tin[h] >= 0 && tin[h] <= tin[p] && tout[p] <= tout[h]
          work.push(h) if work.size() == 0
          if mark[p] != h
            mark[p] = h
            work.push(p)
      i = 1
      while i < work.size()
        @preds[work[i]].each ->(p)
          if mark[p] != h
            mark[p] = h
            work.push(p)
        i += 1
      work.each ->(b)
        @block_weight[b] = @block_weight[b] * 8 if @block_weight[b] < 4096
      h += 1
    b = 0
    while b < nb
      insts = blocks[b].insts
      @block_weight[b] = 0 if insts.size() > 0 && insts[insts.size() - 1].op == :unreachable
      b += 1
    nil

  -> clobber?(ins)
    return true if ll_vec_clobber?(ins)
    return false if !@tls
    # Reading a thread-local's address may call its resolver.
    ll_symbol_operand?(ins)

  -> meet(a, b)
    if @conflicts && a != b
      @adj[a * @n + b] = true
      @adj[b * @n + a] = true
    nil

  # `weight` more for giving `a` and `b` (value ids) one register.
  -> prefer(weight, a, b)
    x = @node[a]
    y = @node[b]
    @affinity.push([weight, x, y]) if x >= 0 && y >= 0 && x != y && weight > 0
    nil

  # Live ranges, instruction by instruction: which values are alive when another is written.
  -> build?
    blocks = @fn_ir.blocks
    nb = blocks.size()
    n = @n
    nv = @fn_ir.n_vals
    @adj = Array.new(n * n, false) if @conflicts
    @weight = Array.new(n, 0)
    @kind = Array.new(n, LL_VEC_ANY)
    @wide = Array.new(n, false)
    @param = Array.new(n, false)
    def_blk = Array.new(n, -1)
    used_in = []         # node -> blocks that read it before any definition in the same block
    leaves = []          # block -> nodes that a PHI reads at the block's end
    enters = []          # block -> nodes alive at its start
    i = 0
    while i < n
      @wide[i] = @fn_ir.val_tys[@ids[i]] == LLTY_V2I64
      used_in.push([])
      if @ids[i] < @fn_ir.n_params
        def_blk[i] = 0
        @param[i] = true
      i += 1
    b = 0
    while b < nb
      leaves.push([])
      enters.push([])
      b += 1

    buf = [0, 0, 0, 0]
    b = 0
    while b < nb
      w = @block_weight[b]
      phis = blocks[b].phis
      k = 0
      while k < phis.size()
        ph = phis[k]
        k += 1
        d = @node[ph.dst]
        if d >= 0
          def_blk[d] = b
          @weight[d] = @weight[d] + w
        ph.extra.each ->(arg)
          return false if @tls && arg[1] == LLOP_SYM
          if arg[1] == LLOP_VAL && @node[arg[2]] >= 0
            leaves[arg[0]].push(@node[arg[2]])
            @weight[@node[arg[2]]] = @weight[@node[arg[2]]] + @block_weight[arg[0]]
            prefer(@block_weight[arg[0]], ph.dst, arg[2])
      insts = blocks[b].insts
      k = 0
      while k < insts.size()
        ins = insts[k]
        k += 1
        cnt = ins.collect_val_uses(buf, -1)
        j = 0
        while j < cnt
          u = @node[buf[j]]
          if u >= 0
            @weight[u] = @weight[u] + w
            used_in[u].push(b) if def_blk[u] != b
          j += 1
        @leaf = false if clobber?(ins)
        d = ins.dst >= 0 ? @node[ins.dst] : -1
        if d >= 0
          def_blk[d] = b
          @weight[d] = @weight[d] + w
          prefer_tied(ins, w)
      b += 1

    # From each use back to the definition.
    seen = Array.new(nb, -1)
    b = 0
    while b < nb
      leaves[b].each ->(v)
        used_in[v].push(b) if def_blk[v] != b
      b += 1
    i = 0
    while i < n
      work = []
      used_in[i].each ->(u)
        if seen[u] != i
          seen[u] = i
          work.push(u)
      k = 0
      while k < work.size()
        at = work[k]
        k += 1
        enters[at].push(i)
        @preds[at].each ->(p)
          if seen[p] != i && p != def_blk[i]
            seen[p] = i
            work.push(p)
      i += 1

    place = Array.new(n, -1)     # node -> its position in `live`
    b = 0
    while b < nb
      live = []
      insts = blocks[b].insts
      s = 0
      while insts.size() > 0
        to = insts[insts.size() - 1].succ_at(s)
        break if to < 0
        enters[to].each ->(v)
          if place[v] < 0
            place[v] = live.size()
            live.push(v)
        s += 1
      leaves[b].each ->(v)
        if place[v] < 0
          place[v] = live.size()
          live.push(v)
      k = insts.size() - 1
      while k >= 0
        ins = insts[k]
        k -= 1
        d = ins.dst >= 0 ? @node[ins.dst] : -1
        if d >= 0
          drop(live, place, d)
          # A copy may share its source's register as long as neither changes, and values never do.
          same = ins.op == :copy && ins.k0 == LLOP_VAL ? @node[ins.v0] : -1
          j = 0
          while j < live.size()
            meet(d, live[j]) if live[j] != same
            j += 1
        lost = !@leaf && clobber?(ins)
        lost_first = lost && ins.clobbers_operand_regs?()
        hold(live) if lost && !lost_first
        cnt = ins.collect_val_uses(buf, -1)
        j = 0
        while j < cnt
          u = @node[buf[j]]
          if u >= 0 && place[u] < 0
            place[u] = live.size()
            live.push(u)
          j += 1
        hold(live) if lost_first
      # The PHIs of a block, and the parameters of the function, are all written at once.
      heads = []
      blocks[b].phis.each ->(ph)
        heads.push(@node[ph.dst]) if @node[ph.dst] >= 0
      if b == 0
        i = 0
        while i < @fn_ir.n_params
          heads.push(@node[i]) if @node[i] >= 0
          i += 1
      heads.each ->(d)
        drop(live, place, d)
      i = 0
      while i < heads.size()
        j = 0
        while j < live.size()
          meet(heads[i], live[j])
          j += 1
        j = i + 1
        while j < heads.size()
          meet(heads[i], heads[j])
          j += 1
        i += 1
      live.each ->(v)
        place[v] = -1
      b += 1
    true

  -> drop(live, place, v)
    at = place[v]
    return nil if at < 0
    last = live.pop()
    if last != v
      live[at] = last
      place[last] = at
    place[v] = -1
    nil

  # A clobber with `live` alive across it.
  -> hold(live)
    i = 0
    while i < live.size()
      v = live[i]
      @kind[v] = @wide[v] ? LL_VEC_MEMORY : LL_VEC_SAVED
      i += 1
    nil

  # Operations that overwrite one of their operands, or are a plain move.
  -> prefer_tied(ins, w)
    if ins.op == :copy
      prefer(w, ins.dst, ins.v0) if ins.k0 == LLOP_VAL
    elsif ins.op == :vec
      p = ins.pred
      if p == :fma
        prefer(w, ins.dst, ins.v2) if ins.k2 == LLOP_VAL
      elsif p == :insf || p == :insi || p == :low0 || p == :lowf || p == :lanef || p == :sel
        prefer(w, ins.dst, ins.v0) if ins.k0 == LLOP_VAL && (p != :lanef || ins.ty2 == 0)
    nil

  -> registers(v)
    return [8, 9, 10, 11, 12, 13, 14, 15] if @kind[v] == LL_VEC_SAVED
    return [17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 8, 9, 10, 11, 12, 13, 14, 15] if !@leaf || @param[v]
    [17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]

  # Color the interference graph (Briggs, Cooper & Torczon, "Improvements to Graph Coloring Register
  # Allocation"). With `join`, first merge every pair that a move connects and that never meets. Return
  # [cost, register of each node], where the cost counts what stays in memory and the moves that remain.
  -> color(join)
    n = @n
    adj = @adj
    rep = Array.new(n, 0)
    i = 0
    while i < n
      rep[i] = i
      i += 1
    keep = [@kind, @wide, @param, @weight]
    if join
      adj = @adj.dup()
      @kind = @kind.dup(); @wide = @wide.dup(); @param = @param.dup(); @weight = @weight.dup()
      w = 32768
      while w > 0
        @affinity.each ->(pair)
          if pair[0] >= w && pair[0] < w * 2
            a = root(rep, pair[1])
            b = root(rep, pair[2])
            merge(adj, rep, a, b) if a != b && !adj[a * n + b] && joinable?(a, b)
        w = w / 2
    live = []
    i = 0
    while i < n
      live.push(i) if rep[i] == i && @kind[i] != LL_VEC_MEMORY
      i += 1
    degree = Array.new(n, 0)
    room = Array.new(n, 0)
    live.each ->(v)
      room[v] = registers(v).size()
      d = 0
      live.each ->(x)
        d += 1 if adj[v * n + x]
      degree[v] = d
    gone = Array.new(n, false)
    order = []
    while order.size() < live.size()
      pick = -1
      worst = -1
      j = 0
      while j < live.size()
        v = live[j]
        j += 1
        next if gone[v]
        if degree[v] < room[v]
          pick = v
          break
        worst = v if worst < 0 || @weight[v] * degree[worst] < @weight[worst] * degree[v]
      pick = worst if pick < 0
      gone[pick] = true
      order.push(pick)
      live.each ->(x)
        degree[x] = degree[x] - 1 if adj[pick * n + x]

    near = Array.new(n, nil)
    @affinity.each ->(pair)
      a = root(rep, pair[1])
      b = root(rep, pair[2])
      if a != b
        near[a] = [] if near[a] == nil
        near[b] = [] if near[b] == nil
        near[a].push(b)
        near[b].push(a)
    reg = Array.new(n, -1)
    cost = 0
    k = order.size() - 1
    while k >= 0
      v = order[k]
      k -= 1
      busy = Array.new(32, false)
      live.each ->(x)
        busy[reg[x]] = true if reg[x] >= 0 && adj[v * n + x]
      open = registers(v)
      found = -1
      j = 0
      while j < open.size() && found < 0
        found = open[j] if !busy[open[j]]
        j += 1
      if found >= 0 && near[v] != nil
        near[v].each ->(x)
          found = reg[x] if reg[x] >= 0 && !busy[reg[x]] && open.include?(reg[x])
      reg[v] = found
      cost += 4 * @weight[v] if found < 0
    out = Array.new(n, -1)
    i = 0
    while i < n
      r = root(rep, i)
      out[i] = reg[r]
      cost += 4 * @weight[i] if rep[i] == i && @kind[i] == LL_VEC_MEMORY
      i += 1
    @affinity.each ->(pair)
      cost += pair[0] if out[pair[1]] != out[pair[2]]
    @kind = keep[0]; @wide = keep[1]; @param = keep[2]; @weight = keep[3]
    [cost, out]

  -> root(rep, v)
    r = v
    while rep[r] != r
      r = rep[r]
    r

  -> joinable?(a, b)
    return false if @kind[a] == LL_VEC_MEMORY || @kind[b] == LL_VEC_MEMORY
    # Across a call a register keeps a scalar but not a vector.
    @kind[a] == LL_VEC_ANY && @kind[b] == LL_VEC_ANY || !(@wide[a] || @wide[b])

  -> merge(adj, rep, a, b)
    rep[b] = a
    n = @n
    x = 0
    while x < n
      if adj[b * n + x]
        adj[a * n + x] = true
        adj[x * n + a] = true
      x += 1
    @kind[a] = @kind[b] if @kind[b] > @kind[a]
    @wide[a] = @wide[a] || @wide[b]
    @param[a] = @param[a] || @param[b]
    @weight[a] = @weight[a] + @weight[b]
    nil

+ LLA64FuncCompiler
  # Does this function hold whole vectors?
  -> whole_vectors?
    @fn_ir.blocks.each ->(blk)
      blk.phis.each ->(ph)
        return true if ph.whole_vector?()
      blk.insts.each ->(ins)
        return true if ins.whole_vector?()
    false

  # The homes for `ll_assign_stack_slots`: value id -> slot number for each value that gets a register.
  -> assign_vector_registers
    return nil if @opt_cfg.opt_level < 2 || !@opt_cfg.pass_enabled?("reg-promote")
    return nil if @fn_ir.is_preserve_most || @has_returns_twice || @has_inline_asm
    regs = LLA64VecRegs.new(@fn_ir, self, @has_tls_call)
    return nil if !regs.run?()
    seen = Array.new(32, false)
    homes = Array.new(@fn_ir.n_vals, -1)
    i = 0
    while i < homes.size()
      r = regs.home[i]
      if r >= 0
        homes[i] = LL_REG_SLOT + r * 8
        @slot_reg_f[homes[i]] = r
        @used_cs_f.push(r) if r >= 8 && r <= 15 && !seen[r]
        seen[r] = true
      i += 1
    homes

  -> vec_home(val)
    @slot_reg_f[@fn_ir.val_slot[val]]

  -> vec_access(load, q, base, off)
    if off >= 0 && off <= 65520 && (off & 15) == 0
      load ? @a.ldr_q(q, base, off) : @a.str_q(q, base, off)
    elsif off >= -256 && off <= 255
      load ? @a.ldur_q(q, base, off) : @a.stur_q(q, base, off)
    else
      @a.add_sp_imm(R_X17, base, off, R_X17)
      load ? @a.ldr_q(q, R_X17, 0) : @a.str_q(q, R_X17, 0)
    nil

  # The register that holds a vector operand, after loading it to `scratch` if it lives in memory.
  -> vec_operand(scratch, kind, val)
    if kind == LLOP_IMM && val == 0
      @a.movi_zero_16b(scratch)
      return scratch
    raise "Cinder arm64: unsupported vector operand in " + @fn_ir.name if kind != LLOP_VAL || @fn_ir.val_tys[val] != LLTY_V2I64
    r = vec_home(val)
    return r if r != nil
    vec_access(true, scratch, R_SP, slot_sp_off(val))
    scratch

  -> vec_target(val)
    r = vec_home(val)
    r != nil ? r : R_D0

  -> vec_move(rd, rs)
    @a.orr_16b(rd, rs, rs) if rd != rs
    nil

  -> vec_commit(val, rs)
    r = vec_home(val)
    if r != nil
      vec_move(r, rs)
    else
      vec_access(false, rs, R_SP, slot_sp_off(val))
    nil

  -> emit_vec_const(ins)
    a = @a
    lo = ins.v0
    hi = ins.v1
    rd = vec_target(ins.dst)
    if lo == hi
      if lo == 0
        a.movi_zero_16b(rd)
      elsif lo == -1
        a.movi_ones_16b(rd)
      elsif !a.try_fmov_2d_imm?(rd, lo)
        a.mov_imm64(R_X9, lo)
        a.dup_2d_g(rd, R_X9)
    else
      if lo == 0
        a.movi_zero_16b(rd)
      else
        a.mov_imm64(R_X9, lo)
        a.fmov_d_x(rd, R_X9)
      if hi != 0
        a.mov_imm64(R_X9, hi)
        a.ins_d_x(rd, 1, R_X9)
    vec_commit(ins.dst, rd)
    nil

  # Lane-wise comparisons. NEON has "equal", "greater" and "greater or equal", so "less" swaps the operands
  # and the unordered forms are the complement of the opposite ordered one.
  -> emit_vec_compare?(p, rd, x, y)
    a = @a
    if p == :foeq || p == :fune
      a.fcmeq_2d(rd, x, y)
    elsif p == :fogt || p == :fule
      a.fcmgt_2d(rd, x, y)
    elsif p == :foge || p == :fult
      a.fcmge_2d(rd, x, y)
    elsif p == :folt || p == :fuge
      a.fcmgt_2d(rd, y, x)
    elsif p == :fole || p == :fugt
      a.fcmge_2d(rd, y, x)
    elsif p == :fone || p == :fueq
      a.fcmgt_2d(R_D16, x, y)
      a.fcmgt_2d(rd, y, x)
      a.orr_16b(rd, rd, R_D16)
    elsif p == :ieq || p == :ine
      a.cmeq_2d(rd, x, y)
    elsif p == :isgt
      a.cmgt_2d(rd, x, y)
    elsif p == :isge
      a.cmge_2d(rd, x, y)
    elsif p == :islt
      a.cmgt_2d(rd, y, x)
    elsif p == :isle
      a.cmge_2d(rd, y, x)
    elsif p == :iugt
      a.cmhi_2d(rd, x, y)
    elsif p == :iuge
      a.cmhs_2d(rd, x, y)
    elsif p == :iult
      a.cmhi_2d(rd, y, x)
    elsif p == :iule
      a.cmhs_2d(rd, y, x)
    else
      return false
    a.mvn_16b(rd, rd) if p in (:fune :fule :fult :fuge :fugt :fueq :ine)
    true

  -> emit_vec_binary?(p, rd, x, y)
    a = @a
    if p == :fadd
      a.fadd_2d(rd, x, y)
    elsif p == :fsub
      a.fsub_2d(rd, x, y)
    elsif p == :fmul
      a.fmul_2d(rd, x, y)
    elsif p == :fdiv
      a.fdiv_2d(rd, x, y)
    elsif p == :add
      a.add_2d(rd, x, y)
    elsif p == :sub
      a.sub_2d(rd, x, y)
    elsif p == :and
      a.and_16b(rd, x, y)
    elsif p == :or
      a.orr_16b(rd, x, y)
    elsif p == :xor
      a.eor_16b(rd, x, y)
    elsif p == :zip1
      a.zip1_2d(rd, x, y)
    elsif p == :zip2
      a.zip2_2d(rd, x, y)
    elsif p == :ext8
      a.ext8_16b(rd, x, y)
    elsif p == :fminnm
      a.fminnm_2d(rd, x, y)
    elsif p == :fmaxnm
      a.fmaxnm_2d(rd, x, y)
    elsif p == :fmin
      a.fmin_2d(rd, x, y)
    elsif p == :fmax
      a.fmax_2d(rd, x, y)
    else
      return emit_vec_compare?(p, rd, x, y)
    true

  -> emit_vec_unary?(p, rd, x, small)
    a = @a
    if p == :fneg
      a.fneg_2d(rd, x)
    elsif p == :fabs
      a.fabs_2d(rd, x)
    elsif p == :fsqrt
      a.fsqrt_2d(rd, x)
    elsif p == :ffloor
      a.frintm_2d(rd, x)
    elsif p == :fceil
      a.frintp_2d(rd, x)
    elsif p == :ftrunc
      a.frintz_2d(rd, x)
    elsif p == :fround
      a.frinta_2d(rd, x)
    elsif p == :froundeven
      a.frintn_2d(rd, x)
    elsif p == :sitofp
      a.scvtf_2d(rd, x)
    elsif p == :uitofp
      a.ucvtf_2d(rd, x)
    elsif p == :fptosi
      a.fcvtzs_2d(rd, x)
    elsif p == :fptoui
      a.fcvtzu_2d(rd, x)
    elsif p == :not
      a.mvn_16b(rd, x)
    elsif p == :dup
      a.dup_2d_elt(rd, x, small)
    elsif p == :shl
      a.shl_2d(rd, x, small)
    elsif p == :lshr
      a.ushr_2d(rd, x, small)
    elsif p == :ashr
      a.sshr_2d(rd, x, small)
    else
      return false
    true

  # A `:vec` instruction, or a load, store, copy or bitwise operation on a whole vector.
  -> emit_whole_vector(ins)
    a = @a
    op = ins.op
    dst = ins.dst
    if op == :load
      base = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
      return emit_vec_load(ins, base, ins.v2)
    if op == :store
      base = reg_op64(R_X10, ins.k1, ins.v1, LLTY_PTR)
      return emit_vec_store(ins, base, ins.v2)
    if op == :copy
      r = vec_home(dst)
      vec_commit(dst, vec_operand(r != nil ? r : R_D0, ins.k0, ins.v0))
      return nil
    if op == :extractelement
      x = vec_operand(R_D0, ins.k0, ins.v0)
      rd = dst_reg64(dst, R_X9)
      ins.v1 == 0 ? a.fmov_x_d(rd, x) : a.umov_x_lane1(rd, x)
      commit_dst64(dst, rd)
      return nil
    p = op == :vec ? ins.pred : op
    return emit_vec_const(ins) if p == :const

    if p == :lanei || p == :lanem || p == :umin4
      x = vec_operand(R_D0, ins.k0, ins.v0)
      rd = dst_reg64(dst, R_X9)
      if p == :umin4
        a.uminv_4s(R_D0, x)
        a.fmov_w_s(rd, R_D0)
      elsif ins.ty2 == 0
        a.fmov_x_d(rd, x)
      else
        a.umov_x_lane1(rd, x)
      a.and_xi(rd, rd, 1) if p == :lanem
      commit_dst64(dst, rd)
      return nil
    if p == :lanef
      x = vec_operand(R_D0, ins.k0, ins.v0)
      rd = dst_reg_fp(dst)
      ins.ty2 == 0 ? vec_move(rd, x) : a.umov_d_lane1(rd, x)
      store_val_f64(dst, rd)
      return nil

    rd = vec_target(dst)
    if p == :lowf || p == :splatf
      x = reg_op_fp(R_D0, ins.k0, ins.v0, LLTY_F64)
      p == :lowf ? vec_move(rd, x) : a.dup_2d_elt(rd, x, 0)
    elsif p == :lowi || p == :splati
      x = reg_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
      p == :lowi ? a.fmov_d_x(rd, x) : a.dup_2d_g(rd, x)
    elsif p == :insf || p == :insi || p == :low0
      if p == :insi
        s = reg_op64(R_X9, ins.k1, ins.v1, LLTY_I64)
      else
        s = p == :insf ? reg_op_fp(R_D1, ins.k1, ins.v1, LLTY_F64) : vec_operand(R_D1, ins.k1, ins.v1)
      x = vec_operand(R_D0, ins.k0, ins.v0)
      # Build in v0 when the destination still holds the lane to insert.
      rt = p != :insi && s == rd && x != rd ? R_D0 : rd
      vec_move(rt, x)
      if p == :insi
        a.ins_d_x(rt, ins.ty2, s)
      else
        a.ins_d_d(rt, p == :low0 ? 0 : ins.ty2, s)
      rd = rt
    elsif p == :fma
      x = vec_operand(R_D1, ins.k0, ins.v0)
      y = vec_operand(R_D2, ins.k1, ins.v1)
      rd = R_D0 if rd == x || rd == y
      vec_move(rd, vec_operand(rd, ins.k2, ins.v2))
      a.fmla_2d(rd, x, y)
    elsif p == :sel
      t = vec_operand(R_D1, ins.k1, ins.v1)
      f = vec_operand(R_D2, ins.k2, ins.v2)
      m = vec_operand(R_D0, ins.k0, ins.v0)
      if rd == f && rd != t
        a.bit_16b(rd, t, m)
      elsif rd == t
        a.bif_16b(rd, f, m)
      else
        vec_move(rd, m)
        a.bsl_16b(rd, t, f)
    elsif ins.k1 == LLOP_VAL || op != :vec
      x = vec_operand(R_D0, ins.k0, ins.v0)
      y = vec_operand(R_D1, ins.k1, ins.v1)
      raise "Cinder arm64: unsupported vector operation " + p.to_s() if !emit_vec_binary?(p, rd, x, y)
    else
      x = vec_operand(R_D0, ins.k0, ins.v0)
      raise "Cinder arm64: unsupported vector operation " + p.to_s() if !emit_vec_unary?(p, rd, x, ins.ty2)
    vec_commit(dst, rd)
    nil

  # The pair displacement is a signed seven-bit multiple of 16. Require
  # ordinary accesses to the same SSA base with both values in registers.
  -> vector_pair?(lo, hi)
    return false if !lo.whole_vector?() || hi.op != lo.op || !hi.whole_vector?()
    return false if lo.guarded_access?() || hi.guarded_access?()
    return false if lo.v2 < -1024 || lo.v2 > 1008 || (lo.v2 & 15) != 0 || hi.v2 != lo.v2 + 16
    if lo.op == :load
      return false if lo.k0 != LLOP_VAL || hi.k0 != LLOP_VAL || lo.v0 != hi.v0
      l = vec_home(lo.dst)
      h = vec_home(hi.dst)
      return l != nil && h != nil && l != h
    return false if lo.k1 != LLOP_VAL || hi.k1 != LLOP_VAL || lo.v1 != hi.v1
    lo.k0 == LLOP_VAL && hi.k0 == LLOP_VAL && vec_home(lo.v0) != nil && vec_home(hi.v0) != nil

  -> emit_vector_pair(lo, hi)
    if lo.op == :load
      @a.ldp_q(vec_home(lo.dst), vec_home(hi.dst), reg_op64(R_X10, lo.k0, lo.v0, LLTY_PTR), lo.v2)
    else
      @a.stp_q(vec_home(lo.v0), vec_home(hi.v0), reg_op64(R_X10, lo.k1, lo.v1, LLTY_PTR), lo.v2)

  -> adjacent_vectors(insts, i)
    first = insts[i]
    second = insts[i + 1]
    if vector_pair?(first, second)
      emit_vector_pair(first, second)
      return 2
    # Two input streams often alternate A0 B0 A1 B1. Move A1 across B0
    # only when all four are plain loads and their destinations differ.
    if first.op == :load && second.op == :load && i + 3 < insts.size()
      third = insts[i + 2]
      fourth = insts[i + 3]
      if vector_pair?(first, third) && vector_pair?(second, fourth)
        a = vec_home(first.dst)
        b = vec_home(second.dst)
        c = vec_home(third.dst)
        d = vec_home(fourth.dst)
        if a != b && a != d && c != b && c != d
          emit_vector_pair(first, third)
          emit_vector_pair(second, fourth)
          return 4
    0

  -> emit_vec_load(ins, base, off)
    rd = vec_target(ins.dst)
    vec_access(true, rd, base, off)
    vec_commit(ins.dst, rd)
    nil

  -> emit_vec_store(ins, base, off)
    vec_access(false, vec_operand(R_D0, ins.k0, ins.v0), base, off)
    nil

  # One pending PHI copy of the floating-point bank. `save` leaves the value in v1, to break a cycle.
  -> emit_vec_phi_copy(ph, kind, val, save)
    if ph.ty == LLTY_V2I64
      rd = save ? R_D1 : vec_target(ph.dst)
      rs = vec_operand(rd, kind, val)
      save ? vec_move(rd, rs) : vec_commit(ph.dst, rs)
    else
      rd = save ? R_D1 : dst_reg_fp(ph.dst)
      rs = reg_op_fp(rd, kind, val, ph.ty)
      save ? vec_move(rd, rs) : (vec_home(ph.dst) != nil ? vec_move(rd, rs) : store_val_f64(ph.dst, rs))
    nil
