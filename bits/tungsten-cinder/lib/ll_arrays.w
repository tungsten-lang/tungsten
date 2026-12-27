# Element addresses of typed arrays. An access a[i] reads two fields of the array's header, the slots pointer and
# the start index, and then the element at slots + (start + i) * size. A loop body written that way reads the
# header again on every round.
#
# A header read is worth moving in front of the loop, but the body may not run at all, and then the "array" may be
# anything. `LLArrayHeaders` allows the move only where the header is known to be readable there:
#
#   1. the value comes from a runtime call that returns a new array or raises (`maker?`), or
#   2. a block that dominates the new place reads the same value's header already.
#
# The value is an SSA name, so it is the same array in both places, and the compiler frees an array only after its
# last use on every path, which the loop body is. That nothing in the loop changes the field is for the caller to
# check (`ll_loop_load_stable?`).
use ./ll_parser

LL_ARRAY_HEADER_BYTES = 24
LL_ARRAY_POINTER_MASK = 0xFFFF_FFFF_FFF0

+ LLArrayHeaders
  # `def_blk` is LICM's: the defining block per value, kept current while it moves instructions.
  -> new(@fn_ir, @mod_info, @preds, @def_blk)
    @defs = Array.new(@fn_ir.n_vals, nil)
    @reads = {}     # value id -> the blocks that read the header it points to
    @spans = nil    # dominator tree intervals, computed on first use
    loads = []
    @fn_ir.blocks.each ->(blk)
      blk.insts.each ->(ins)
        @defs[ins.dst] = ins if ins.dst >= 0
        loads.push([ins, blk.id]) if ins.op == :load && ins.pred == :array_header && ins.k0 == LLOP_VAL
    loads.each ->(pair)
      read(pair[0], pair[1])

  # Take note of a new instruction. Its value has the next free number.
  -> define(ins)
    @defs.push(ins)
    nil

  # Take note that `load` reads its header in block `at`.
  -> read(load, at)
    from = origin(load.v0)
    @reads[from[0]] = [] if @reads[from[0]] == nil
    @reads[from[0]].push(at)
    nil

  # Take the tag mask, casts and constant offsets off an address: [value id, byte offset].
  -> origin(id)
    off = 0
    steps = 0
    while steps < 8
      ins = @defs[id]
      break if ins == nil || ins.k0 != LLOP_VAL
      if ins.op == :gep
        break if ins.extra != nil
        off += ins.v1
      elsif ins.op == :and
        break if ins.k1 != LLOP_IMM || ins.v1 != LL_ARRAY_POINTER_MASK
      elsif ins.op != :inttoptr && ins.op != :ptrtoint && ins.op != :copy
        break
      id = ins.v0
      steps += 1
    [id, off]

  # Does this runtime function always return a new array?
  -> maker?(sym)
    return false if @mod_info == nil
    name = @mod_info.sym_list[sym]
    return true if name == "w_array_zeros" || name == "w_array_new" || name == "w_array_new_empty" || name == "w_array_new_filled"
    return true if name == "w_array_new_uninit" || name == "w_array_new_uninit_sized" || name == "w_array_new_aligned"
    name == "w_array_new_inline" || name == "w_array_new_inline_uninit_sized"

  # May `load`, from a loop body, run at the end of block `at`, or on an edge out of it, even if the body never does?
  -> readable_after?(load, at)
    from = origin(load.v0)
    return false if from[1] < 0 || from[1] + ll_simple_ty_size(load.ty) > LL_ARRAY_HEADER_BYTES
    made = @defs[from[0]]
    return true if made != nil && made.op == :call && made.k0 == LLOP_SYM && maker?(made.v0)
    seen = @reads[from[0]]
    return false if seen == nil
    @spans = ll_dom_tree_intervals(@fn_ir, @preds) || [] if @spans == nil
    return false if @spans.empty?()
    tin = @spans[0]
    tout = @spans[1]
    i = 0
    while i < seen.size()
      b = seen[i]
      return true if tin[b] >= 0 && tin[b] <= tin[at] && tout[at] <= tout[b]
      i += 1
    false

  # Is value `id` a header field, or one widened, from outside the loop `in_l`?
  -> field?(id, in_l, op)
    return false if id < 0 || id >= @def_blk.size() || @def_blk[id] < 0 || in_l[@def_blk[id]]
    ins = @defs[id]
    return false if ins == nil || ins.op != op || ins.k0 != LLOP_VAL
    ins = @defs[ins.v0] if op == :sext
    ins != nil && ins.op == :load && ins.pred == :array_header

  # slots + (start + i) * size is (slots + start * size) + i * size, also when the 64-bit sums wrap. Compute the
  # first part before the loop (`pre`): one register for the array instead of two, and one add less per access.
  # The new instructions go to `out`.
  -> fold_starts(members, in_l, pre, out)
    firsts = []
    members.each ->(m)
      @fn_ir.blocks[m].insts.each ->(ins)
        if ins.op == :gep && ins.k0 == LLOP_VAL && ins.v1 == 0 && ins.extra != nil && ins.extra.size() == 1 && ins.extra[0][0] == LLOP_VAL
          sum = @defs[ins.extra[0][1]]
          if sum != nil && sum.op == :add && sum.ty == LLTY_I64 && sum.k0 == LLOP_VAL && sum.k1 == LLOP_VAL && field?(ins.v0, in_l, :load)
            start = -1
            index = sum.v0
            if field?(sum.v1, in_l, :sext)
              start = sum.v1
            elsif field?(sum.v0, in_l, :sext)
              start = sum.v0
              index = sum.v1
            if start >= 0
              size = ins.extra[0][2]
              first = nil
              firsts.each ->(f)
                first = f if f.v0 == ins.v0 && f.extra[0][1] == start && f.extra[0][2] == size
              if first == nil
                first = ins.clone()
                first.dst = @fn_ir.alloc_anon_val(LLTY_PTR)
                first.extra = [[LLOP_VAL, start, size]]
                define(first)
                @def_blk.push(pre)
                firsts.push(first)
                out.push(first)
              ins.v0 = first.dst
              ins.extra = [[LLOP_VAL, index, size]]
    nil

# Value numbering gives a load and a store of the same element one address. Where every use can take it as
# `[slots, index, lsl #n]`, compute it in each of these instead: the separate add goes away, and a load no longer
# waits for it. An address a loop idiom may want to find shared (`a[i] = f(a[i])`, one store, `i` counting the
# loop) stays.
-> ll_split_addresses(fn_ir)
  uses = nil
  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    bi += 1
    split = nil
    i = 0
    while i < blk.insts.size()
      gep = blk.insts[i]
      i += 1
      next if gep.op != :gep || gep.k0 != LLOP_VAL || gep.v1 != 0 || gep.extra == nil || gep.extra.size() != 1
      next if gep.extra[0][0] != LLOP_VAL || gep.extra[0][2] != 8
      uses = ll_count_uses(fn_ir) if uses == nil
      next if uses[gep.dst] < 2 || uses[gep.dst] > 4
      next if ll_element_accesses(blk.insts, i, gep.dst) != uses[gep.dst] || ll_idiom_address?(fn_ir, blk, gep)
      split = {} if split == nil
      split[gep.dst] = gep
    next if split == nil
    out = []
    blk.insts.each ->(ins)
      gep = nil
      gep = split[ins.v0] if ins.op == :load && ins.k0 == LLOP_VAL
      gep = split[ins.v1] if ins.op == :store && ins.k1 == LLOP_VAL
      if gep != nil
        own = gep.clone()
        own.dst = fn_ir.alloc_anon_val(LLTY_PTR)
        ins.v0 = own.dst if ins.op == :load
        ins.v1 = own.dst if ins.op == :store
        out.push(own)
      out.push(ins) if ins.op != :gep || split[ins.dst] == nil
    blk.insts = out
  nil

# How many plain loads and stores of eight bytes from position `i` on have value `addr` as their address?
-> ll_element_accesses(insts, i, addr)
  n = 0
  while i < insts.size()
    ins = insts[i]
    i += 1
    next if ins.op != :load && ins.op != :store
    next if (ins.ty != LLTY_I64 && ins.ty != LLTY_PTR && ins.ty != LLTY_F64) || ins.v2 != 0 || ins.guarded_access?()
    if ins.op == :load
      n += 1 if ins.k0 == LLOP_VAL && ins.v0 == addr
    elsif ins.k1 == LLOP_VAL && ins.v1 == addr && !(ins.k0 == LLOP_VAL && ins.v0 == addr)
      n += 1
  n

# Is `gep` the address in the body of a loop that stores once per round, indexed by a value the loop counts?
-> ll_idiom_address?(fn_ir, blk, gep)
  term = blk.insts[blk.insts.size() - 1]
  return false if term.op != :br
  head = fn_ir.blocks[term.v0]
  return false if head.phis.empty?()
  stores = 0
  index = gep.extra[0][1]
  counted = false
  blk.insts.each ->(ins)
    stores += 1 if ins.op == :store
    counted = true if ins.dst == index && ins.op == :add
  head.phis.each ->(ph)
    counted = true if ph.dst == index
  counted && stores == 1
