# cinder/ll_a64_int — which caller-saved integer registers can hold a value that lives across blocks, on ARM64.
#
#   x0..x3           never a home of such a value: results, call arguments, instruction selection and loop idioms
#   x9..x12 x16 x17  never a home: scratch
#   x4..x8 x13..x15  homes of a block's own temporaries (`fast_slots`), and of other values where none of these
#                    writes them while the value is alive:
#                      - a call, an atomic, a 128-bit operation or inline assembly (`clobbers_scratch_regs?`)
#                      - the address of a thread-local, which may call its resolver
#                      - the loading of a call's arguments into x0..x7, for the call's own operands
#                      - the prologue, for parameters
#                      - a temporary of a block in which the value is alive
#                      - a loop that becomes a search for a cycle (`LLA64ArrayLoop#writes_arg_regs?`)
#   x19..x28         homes, saved by this function on entry
#
# Code that writes one of x4..x8 or x13..x15 anywhere else has to be added here.

use ./a64
use ./ll_parser
use ./ll_opt
use ./ll_a64_loops

LL_INT_MAX_BLOCKS = 2000
LL_INT_MAX_ROUNDS = 12
LL_INT_MAX_SLOTS = 46    # one bit each in a small integer
LL_INT_ARG_REGS = 0xFF
LL_INT_CYCLE_REGS = 0x7F

# The first of the caller-saved registers that the bit mask `busy` leaves free, or -1.
-> lla64_free_caller_reg(busy)
  [R_X8, R_X7, R_X15, R_X14, R_X13, R_X6, R_X5, R_X4].each ->(r)
    return r if (busy & (1 << r)) == 0
  -1

# Works on sets of slots, as bit masks: first the slots of block temporaries, then the most used of the others.
+ LLA64IntRegs
  -> new(@fn_ir, @owner, @tls)
    @bits = nil          # value -> the bit of its slot, or 0
    @kills = nil         # block -> slots written in it, its own PHIs included
    @enters = nil        # block -> slots alive at its start
    @phi_bits = nil      # block -> slots of its PHIs
    @clobbers = nil      # block -> does it destroy the caller-saved registers?
    @lost = 0            # slots that a clobber finds alive
    @staged = 0          # slots that a clobber reads

  # For each of `cands` ([slot, uses], most used first) a bit mask of the registers it cannot live in, or nil if that
  # is not known. The list may be shorter than `cands`. `homes` has the registers of the slots that have one already.
  # The function's arguments arrive in the first `n_args` registers.
  -> busy_registers(cands, homes, n_args)
    blocks = @fn_ir.blocks
    nb = blocks.size()
    return nil if nb == 1 || nb > LL_INT_MAX_BLOCKS
    by_slot = {}
    temps = []           # register of each of the first bits
    homes.keys.each ->(off)
      if homes[off] <= R_X15
        by_slot[off] = 1 << temps.size()
        temps.push(homes[off])
    count = LL_INT_MAX_SLOTS - temps.size()
    count = cands.size() if cands.size() < count
    i = 0
    while i < count
      by_slot[cands[i][0]] = 1 << (temps.size() + i)
      i += 1
    bits = i64[@fn_ir.n_vals]
    slots = @fn_ir.val_slot
    i = 0
    while i < @fn_ir.n_vals
      one = by_slot[slots[i]]
      bits[i] = one if one != nil
      i += 1
    @bits = bits
    return nil if !flow?()

    # A temporary's register is taken in all of a block that writes or keeps it.
    beside = Array.new(temps.size(), 0)
    cycle = 0
    indexed = false
    counts = nil
    b = 0
    while b < nb
      here = slots_in(b)
      i = 0
      while i < temps.size()
        beside[i] = beside[i] | here if (here & (1 << i)) != 0
        i += 1
      # `compile` replaces this loop by code that writes x0..x6.
      head = blocks[b]
      # An indexed loop uses the low argument registers for its PHIs,
      # bound and scratch. Leave them available when such a loop may
      # replace an integer header with several live recurrences.
      if @owner.do_peephole && @owner.opt_cfg.opt_level >= 3 && head.phis.size() >= 2 && head.phis.size() <= 6 && head.insts.size() == 2 && head.insts[0].op == :icmp && head.phis[0].ty == LLTY_I64 && head.phis[1].ty == LLTY_I64
        indexed = true
      if head.phis.size() == 2 && head.insts.size() == 2 && ll_fp_bank?(head.phis[0].ty) != ll_fp_bank?(head.phis[1].ty)
        counts = ll_incoming_counts(blocks) if counts == nil
        kernel = LLA64ArrayLoop.new(@owner, head)
        cycle = cycle | here | slots_in(kernel.body.id) if kernel.match?(counts) && kernel.writes_arg_regs?()
      b += 1

    arriving = 0
    i = 0
    while i < @fn_ir.n_params
      arriving = arriving | @bits[i]
      i += 1
    # After the parameters the prologue may call the resolver for the inline cache.
    if @fn_ir.uses_ic
      @lost = @lost | arriving
    busy = []
    i = 0
    while i < count
      one = 1 << (temps.size() + i)
      mask = (@lost & one) != 0 ? -1 : 0
      mask = mask | LL_INT_ARG_REGS if indexed || (@staged & one) != 0
      mask = mask | LL_INT_CYCLE_REGS if (cycle & one) != 0
      mask = mask | ((1 << n_args) - 1) if (arriving & one) != 0
      j = 0
      while j < temps.size()
        mask = mask | (1 << temps[j]) if (beside[j] & one) != 0
        j += 1
      busy.push(mask)
      i += 1
    busy

  # The slots that block `b` writes, or that are alive in it. The copies into the PHIs of a successor run at its end.
  -> slots_in(b)
    here = @enters[b] | @kills[b]
    insts = @fn_ir.blocks[b].insts
    s = 0
    while insts.size() > 0 && insts[insts.size() - 1].succ_at(s) >= 0
      here = here | @phi_bits[insts[insts.size() - 1].succ_at(s)]
      s += 1
    here

  -> clobber?(ins)
    return true if ins.clobbers_scratch_regs?()
    @tls && ll_symbol_operand?(ins)

  # Which slots are alive where. False if it takes too long, or if an edge between blocks may call a resolver.
  -> flow?
    blocks = @fn_ir.blocks
    bits = @bits ## i64[]
    nb = blocks.size()
    kills = i64[nb]
    enters = i64[nb]       # in the first loop: read before any write in the block
    leaves = i64[nb]       # in the first loop: read by a PHI at the end of the block
    phi_bits = i64[nb]
    first_next = i64[nb]   # the first two successors, or -1
    second_next = i64[nb]
    @clobbers = Array.new(nb, false)
    i = 0
    while i < @fn_ir.n_params
      kills[0] = kills[0] | bits[i]
      i += 1
    buf = [0, 0, 0, 0]
    b = 0
    while b < nb
      phis = 0 ## i64
      blocks[b].phis.each ->(ph)
        phis = phis | bits[ph.dst]
        ph.extra.each ->(arg)
          return false if @tls && arg[1] == LLOP_SYM
          leaves[arg[0]] = leaves[arg[0]] | bits[arg[2]] if arg[1] == LLOP_VAL
      phi_bits[b] = phis
      written = kills[b] | phis ## i64
      read = 0 ## i64
      clobbers = false
      insts = blocks[b].insts
      k = 0
      n = insts.size()
      while k < n
        ins = insts[k]
        k += 1
        cnt = ins.collect_val_uses(buf, -1)
        j = 0
        while j < cnt
          read = read | (bits[buf[j]] & (-1 ^ written))
          j += 1
        written = written | bits[ins.dst] if ins.dst >= 0
        clobbers = true if !clobbers && clobber?(ins)
      kills[b] = written
      enters[b] = read
      @clobbers[b] = clobbers
      first_next[b] = n > 0 ? insts[n - 1].succ_at(0) : -1
      second_next[b] = first_next[b] >= 0 ? insts[n - 1].succ_at(1) : -1
      b += 1

    changed = true
    round = 0
    while changed
      return false if round == LL_INT_MAX_ROUNDS
      round += 1
      changed = false
      b = nb - 1
      while b >= 0
        live = leaves[b] ## i64
        if first_next[b] >= 0
          live = live | enters[first_next[b]]
          if second_next[b] >= 0
            live = live | enters[second_next[b]]
            insts = blocks[b].insts
            term = insts[insts.size() - 1]
            if term.op == :switch
              s = 2
              while term.succ_at(s) >= 0
                live = live | enters[term.succ_at(s)]
                s += 1
        leaves[b] = live
        enter = enters[b] | (live & (-1 ^ kills[b])) ## i64
        if enter != enters[b]
          enters[b] = enter
          changed = true
        b -= 1
    @kills = kills
    @enters = enters
    @phi_bits = phi_bits

    b = 0
    while b < nb
      walk_clobbers(blocks[b].insts, leaves[b], buf) if @clobbers[b]
      b += 1
    true

  -> walk_clobbers(insts, live, buf)
    bits = @bits ## i64[]
    k = insts.size() - 1
    while k >= 0
      ins = insts[k]
      k -= 1
      live = live & (-1 ^ bits[ins.dst]) if ins.dst >= 0
      reads = 0
      cnt = ins.collect_val_uses(buf, -1)
      j = 0
      while j < cnt
        reads = reads | bits[buf[j]]
        j += 1
      if clobber?(ins)
        @lost = @lost | live
        @staged = @staged | reads
        @lost = @lost | reads if ins.clobbers_operand_regs?()
      live = live | reads
    nil
