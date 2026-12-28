# Copy the first round of a loop in front of it, where that lets a value go straight from its store to a load.
#
#   while more
#     i = 0
#     while i < n
#       a[i] = ...
#       i += 1
#     x = a[0]
#
# The load of a[0] needs what the first round stored. Measured on an Apple M6, it gets the value sooner if that store
# is an instruction of its own and has its address in the same form as the load, the pointer plus a constant. In a
# loop, one store serves all rounds and its address contains the counter. The copy's store has the form of the load.
#
# The copy runs the same instructions in the same order as the loop did: the entry test, then the body. It moves
# nothing past a check, and a loop that runs zero times still runs nothing. A loop qualifies only if
#
#   - it is one block, or a test and a body without branches, entered from one place and left only by its test
#     (so no early exits and no loops inside);
#   - it has no calls (frees are calls), volatile or atomic accesses, fences or inline assembly;
#   - its number of rounds is not a constant, and no array idiom can take it: the idioms count from 0. They have
#     at most one store and never store just what the loop loaded, so two stores or a plain copy rule them out;
#   - a loop around it reads the address one of its stores writes in the first round, outside of this loop, and the
#     pointer in that address does not change in the loop around it;
#   - it is small, and the copies in one function do not add up to more than LL_FIRST_ROUND_TOTAL instructions.
use ./ll_parser

LL_FIRST_ROUND_SIZE = 24
LL_FIRST_ROUND_TOTAL = 72

+ LLFirstRound
  -> new(@fn_ir)
    @blocks = @fn_ir.blocks
    @incoming = nil
    @preds = nil
    @defs = nil       # value id -> its instruction, PHIs excepted
    @def_blk = nil    # value id -> its block, -1 for a parameter
    @head = nil
    @body = nil       # nil if the loop is one block
    @from = -1        # the block that enters the loop
    @out = -1         # the block after it
    @first = nil      # PHI of the loop -> what it is in the first round, [kind, value]
    @stores = nil
    @before = {}      # block -> the new blocks that belong in front of it
    @made = []

  # Returns whether anything was copied.
  -> run
    n = @blocks.size()
    return false if n < 3 || @fn_ir.has_returns_twice
    total = 0
    bi = 1
    while bi < n
      if @blocks[bi].phis.size() > 0 && loop_at?(@blocks[bi])
        size = @head.insts.size() + (@body == nil ? 0 : @body.insts.size())
        if total + size <= LL_FIRST_ROUND_TOTAL && worth_it?()
          copy()
          total += size
      bi += 1
    place(n) if total > 0
    total > 0

  # The emitter lays blocks out by number. Move the new ones from the end to where they run, and renumber.
  -> place(n)
    order = []
    bi = 0
    while bi <= n
      if @before[bi] != nil
        @before[bi].each ->(id)
          order.push(id)
      order.push(bi) if bi < n
      bi += 1
    now = Array.new(@blocks.size(), 0)
    bi = 0
    while bi < order.size()
      now[order[bi]] = bi
      bi += 1
    moved = []
    order.each ->(id)
      blk = @blocks[id]
      blk.id = now[id]
      moved.push(blk)
      blk.phis.each ->(ph)
        ph.extra.each ->(way)
          way[0] = now[way[0]]
      next if blk.insts.empty?()
      term = blk.insts[blk.insts.size() - 1]
      if term.op == :br
        term.v0 = now[term.v0]
      elsif term.op == :cond_br || term.op == :switch
        term.v1 = now[term.v1]
        if term.op == :cond_br
          term.v2 = now[term.v2]
        else
          term.extra.each ->(arm)
            arm[1] = now[arm[1]]
    @fn_ir.blocks = moved

  # Once constants are folded, most addresses in a copy are a pointer plus a constant. Write them that way, and a
  # pointer plus 0 as the pointer, so that the store and the load agree in their form.
  -> fold_addresses
    same = {}
    fixed = {}
    @made.each ->(blk)
      blk.insts.each ->(ins)
        if ins.op == :gep && ins.k0 == LLOP_VAL
          if ins.extra != nil && ins.extra.size() == 1 && ins.extra[0][0] == LLOP_IMM
            ins.v1 = ins.v1 + ins.extra[0][1] * ins.extra[0][2]
            ins.extra = nil
          if ins.extra == nil
            under = fixed[ins.v0]
            if under != nil
              ins.v0 = under[0]
              ins.v1 = ins.v1 + under[1]
            fixed[ins.dst] = [ins.v0, ins.v1]
            same[ins.dst] = [LLOP_VAL, ins.v0] if ins.v1 == 0
    ll_apply_subst_to_func(@fn_ir, same)

  # Is there a loop at `head` that qualifies by its form?
  -> loop_at?(head)
    n = head.insts.size()
    return false if n < 2 || n > LL_FIRST_ROUND_SIZE
    test = head.insts[n - 1]
    return false if test.op != :cond_br || test.k0 != LLOP_VAL || test.v1 == test.v2
    @head = head
    @body = nil
    if test.v1 == head.id || test.v2 == head.id
      @out = test.v1 == head.id ? test.v2 : test.v1
    elsif body?(test.v1)
      @body = @blocks[test.v1]
      @out = test.v2
      return false if body?(test.v2)
    elsif body?(test.v2)
      @body = @blocks[test.v2]
      @out = test.v1
    else
      return false
    return false if @out == 0 || !plain_accesses?()
    @incoming = ll_incoming_counts(@blocks) if @incoming == nil
    return false if @incoming[head.id] != 2 || (@body != nil && @incoming[@body.id] != 1)
    entry?()

  -> body?(id)
    blk = @blocks[id]
    return false if id == 0 || blk.phis.size() != 0 || blk.insts.size() < 2
    last = blk.insts[blk.insts.size() - 1]
    last.op == :br && last.v0 == @head.id

  # Collect the stores. False if an instruction may not be copied, or if the loop may be an idiom.
  -> plain_accesses?
    @stores = []
    loaded = {}
    n = @head.insts.size() + (@body == nil ? 0 : @body.insts.size())
    return false if n > LL_FIRST_ROUND_SIZE
    copies = true
    i = 0
    while i < n
      ins = i < @head.insts.size() ? @head.insts[i] : @body.insts[i - @head.insts.size()]
      i += 1
      op = ins.op
      if op == :store
        return false if ins.guarded_access?()
        copies = false if ins.k0 != LLOP_VAL || loaded[ins.v0] == nil
        @stores.push(ins)
      elsif op == :load
        return false if ins.guarded_access?()
        loaded[ins.dst] = true
      elsif op != :br && op != :cond_br
        return false if op == :alloca || op == :phi || !ll_is_pure_inst?(ins)
    @stores.size() > 1 || (@stores.size() == 1 && copies)

  # Find the one way in and the first values of the PHIs.
  -> entry?
    last = @body == nil ? @head.id : @body.id
    @first = {}
    @from = -1
    i = 0
    while i < @head.phis.size()
      ph = @head.phis[i]
      i += 1
      return false if ph.extra.size() != 2
      way = ph.extra[0][0] == last ? ph.extra[1] : ph.extra[0]
      return false if way[0] == last || (@from >= 0 && way[0] != @from)
      @from = way[0]
      @first[ph.dst] = [way[1], way[2]]
    insts = @blocks[@from].insts
    op = insts[insts.size() - 1].op
    op == :br || op == :cond_br

  # `i < 10` with `i` from a constant: such loops are for unrolling and the short idioms.
  -> constant_rounds?
    test = @head.insts[@head.insts.size() - 1]
    cmp = @defs[test.v0]
    cmp != nil && cmp.op == :icmp && cmp.k1 == LLOP_IMM && constant(cmp.k0, cmp.v0, true, 0) != nil

  # Is an address that the first round stores to read by the loop around this one?
  -> worth_it?
    note_defs() if @defs == nil
    return false if constant_rounds?()
    wanted = []
    @stores.each ->(store)
      if store.k1 == LLOP_VAL
        to = fixed_address(store.v1, true)
        wanted.push([to[0], to[1] + store.v2, ll_simple_ty_size(store.ty)]) if to != nil
    return false if wanted.empty?()
    around = loop_around()
    return false if around == nil
    i = 0
    while i < around.size()
      insts = @blocks[around[i]].insts
      i += 1
      j = 0
      while j < insts.size()
        ins = insts[j]
        j += 1
        next if ins.op != :load || ins.k0 != LLOP_VAL || ins.guarded_access?()
        at = fixed_address(ins.v0, false)
        next if at == nil
        k = 0
        while k < wanted.size()
          w = wanted[k]
          k += 1
          next if w[0] != at[0] || w[1] != at[1] + ins.v2 || w[2] != ll_simple_ty_size(ins.ty)
          return true if !around.include?(@def_blk[w[0]])
    false

  -> note_defs
    @defs = Array.new(@fn_ir.n_vals, nil)
    @def_blk = Array.new(@fn_ir.n_vals, -1)
    @blocks.each ->(blk)
      blk.note_defs(blk.id, @def_blk, @defs)

  # [value, byte offset] of address `id`, or nil if it is not a value plus a constant. In the loop, take the PHIs at
  # their first values.
  -> fixed_address(id, inside)
    off = 0
    steps = 0
    while steps < 8
      steps += 1
      if inside && @first[id] != nil
        return nil if @first[id][0] != LLOP_VAL
        id = @first[id][1]
        inside = false
      gep = @defs[id]
      break if gep == nil || gep.op != :gep || gep.k0 != LLOP_VAL
      more = gep.v1
      steps_of = gep.extra == nil ? [] : gep.extra
      i = 0
      while i < steps_of.size() && more != nil
        at = constant(steps_of[i][0], steps_of[i][1], inside, 0)
        more = at == nil ? nil : more + at * steps_of[i][2]
        i += 1
      break if more == nil
      off += more
      id = gep.v0
    # A pointer that is computed in the loop has no name outside of it
    return nil if inside && (@def_blk[id] == @head.id || (@body != nil && @def_blk[id] == @body.id))
    [id, off]

  -> constant(kind, v, inside, depth)
    return v if kind == LLOP_IMM
    return nil if kind != LLOP_VAL || depth > 3
    if inside && @first[v] != nil
      return @first[v][0] == LLOP_IMM ? @first[v][1] : nil
    ins = @defs[v]
    return nil if ins == nil || ins.ty != LLTY_I64 || (ins.op != :add && ins.op != :sub && ins.op != :mul && ins.op != :shl)
    x = constant(ins.k0, ins.v0, inside, depth + 1)
    return nil if x == nil
    y = constant(ins.k1, ins.v1, inside, depth + 1)
    return nil if y == nil
    return ll_wrap_i64(x + y) if ins.op == :add
    return ll_wrap_i64(x - y) if ins.op == :sub
    return ll_wrap_i64(x * y) if ins.op == :mul
    y < 0 || y > 63 ? nil : ll_wrap_i64(x << y)

  # The blocks from which control can come back to this loop after leaving it, without the loop itself. nil if there
  # are none.
  -> loop_around
    ahead = Array.new(@blocks.size(), false)
    ahead[@head.id] = true
    ahead[@body.id] = true if @body != nil
    ahead[@out] = true
    queue = [@out]
    i = 0
    while i < queue.size()
      insts = @blocks[queue[i]].insts
      i += 1
      term = insts[insts.size() - 1]
      si = 0
      while term.succ_at(si) >= 0
        to = term.succ_at(si)
        si += 1
        if !ahead[to]
          ahead[to] = true
          queue.push(to)
    return nil if !ahead[@from]
    @preds = ll_live_predecessors(@blocks, nil) if @preds == nil
    back = [@from]
    ahead[@from] = false
    i = 0
    while i < back.size()
      if back[i] != @out
        @preds[back[i]].each ->(p)
          if ahead[p] && p != @head.id && (@body == nil || p != @body.id)
            ahead[p] = false
            back.push(p)
      i += 1
    back

  # Put a copy of the test and the body, with the PHIs' first values, between `from` and the loop. The loop starts
  # with its second round.
  -> copy
    blocks = @blocks
    region = @body == nil ? [@head] : [@head, @body]
    names = Array.new(@fn_ir.n_vals, nil)
    ids = Array.new(blocks.size(), nil)
    region.each ->(blk)
      blk.insts.each ->(ins)
        names[ins.dst] = @fn_ir.alloc_anon_val(@fn_ir.val_tys[ins.dst]) if ins.dst >= 0
    test2 = @fn_ir.alloc_anon_block()
    last2 = @body == nil ? test2 : @fn_ir.alloc_anon_block()
    @before[@head.id] = [] if @before[@head.id] == nil
    @before[@head.id].push(test2)
    @before[@head.id].push(last2) if last2 != test2
    @made.push(blocks[test2])
    @made.push(blocks[last2]) if last2 != test2
    ids[@head.id] = @head.id    # the copy goes on to the loop
    ids[@out] = @out
    ids[@body.id] = last2 if @body != nil
    maps = [[], names, ids]
    first = @first
    region.each ->(blk)
      dup = blocks[blk.id == @head.id ? test2 : last2]
      blk.insts.each ->(ins)
        own = ins.clone().remap_for_inline(maps, 0)
        own.apply_subst(first, [], 0)
        dup.insts.push(own)

    # What a value of the loop is after the first round
    last = @body == nil ? @head.id : @body.id
    @head.phis.each ->(ph)
      way = ph.extra[0][0] == last ? ph.extra[1] : ph.extra[0]
      back = ph.extra[0][0] == last ? ph.extra[0] : ph.extra[1]
      now = in_copy(back[1], back[2], names)
      way[0] = last2; way[1] = now[0]; way[2] = now[1]
    insts = blocks[@from].insts
    go = insts[insts.size() - 1]
    if go.op == :br
      go.v0 = test2
    else
      go.v1 = test2 if go.v1 == @head.id
      go.v2 = test2 if go.v2 == @head.id
    leave(region, test2, names)
    @incoming = nil
    @preds = nil
    @defs = nil

  -> in_copy(kind, v, names)
    return [kind, v] if kind != LLOP_VAL
    return @first[v] if @first[v] != nil
    v < names.size() && names[v] != nil ? [LLOP_VAL, names[v]] : [kind, v]

  # Now there are two ways out. A value of the loop that is used after it gets a PHI, in a block of its own that both
  # ways lead through.
  -> leave(region, test2, names)
    uses = ll_count_uses(@fn_ir)
    local = Array.new(@fn_ir.n_vals, 0)
    region.each ->(blk)
      blk.add_uses(local)
    after = {}
    join = nil
    region.each ->(blk)
      own = []
      blk.phis.each ->(ph)
        own.push(ph)
      blk.insts.each ->(ins)
        own.push(ins) if ins.dst >= 0
      own.each ->(ins)
        if uses[ins.dst] != local[ins.dst]
          ty = @fn_ir.val_tys[ins.dst]
          join = @blocks[@fn_ir.alloc_anon_block()] if join == nil
          ph = LLInst.new(:phi, @fn_ir.alloc_anon_val(ty), ty)
          now = in_copy(LLOP_VAL, ins.dst, names)
          ph.extra = [[@head.id, LLOP_VAL, ins.dst], [test2, now[0], now[1]]]
          join.phis.push(ph)
          after[ins.dst] = [LLOP_VAL, ph.dst]
    past = @blocks[@out]
    if join == nil
      past.phis.each ->(ph)
        more = nil
        ph.extra.each ->(way)
          more = [test2, way[1], way[2]] if way[0] == @head.id
        ph.extra.push(more)
      return nil
    # Right behind the loop, which may be in front of the copies of the next one
    at = @head.id + 1
    at = @body.id + 1 if @body != nil && @body.id > @head.id
    @before[at] = [] if @before[at] == nil
    @before[at].unshift(join.id)
    go = LLInst.new(:br, -1, LLTY_VOID)
    go.v0 = @out
    join.insts.push(go)
    @blocks.each ->(blk)
      blk.apply_subst(after, [], 0) if blk.id != join.id && blk.id != test2 && !region.include?(blk)
    [@head.id, test2].each ->(id)
      insts = @blocks[id].insts
      test = insts[insts.size() - 1]
      test.v1 = join.id if test.v1 == @out
      test.v2 = join.id if test.v2 == @out
    past.phis.each ->(ph)
      ph.extra.each ->(way)
        way[0] = join.id if way[0] == @head.id
    nil

-> ll_copy_first_rounds(fn_ir, cfg, info)
  rounds = LLFirstRound.new(fn_ir)
  return false if !rounds.run()
  ll_pass_const_fold(fn_ir, cfg, info)
  rounds.fold_addresses()
  ll_pass_dce(fn_ir)
  true
