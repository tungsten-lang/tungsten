# Direct input from the compiler's packed WIRE arena. Keep the opcode
# table with the producer. A nil result asks it to use normal emission.
use ./ll_a64

-> cinder_wire_word(values, token)
  return nil if type(token) != "String" || token.empty?()
  return values[token] if token.starts_with?("%")
  i = token.starts_with?("-") ? 1 : 0
  return nil if i == token.size()
  while i < token.size()
    byte = token.byte_at(i)
    return nil if byte < 48 || byte > 57
    i += 1
  [LLOP_IMM, ll_parse_i64(token)]

# Raw i64 signatures only. Calls must resolve within the same checked batch.
# Reserve the labels up front so a failed lookup never invents a new block.
-> cinder_wire_leaf(f, kinds, signatures = nil, info = nil)
  return nil if f[:raw_i64_signature] != true || f[:raw_return_type] != :i64 || f[:embedded_ll] != nil
  return nil if f[:blocks].size() == 0 || (f[:extra_params] != nil && f[:extra_params].size() > 0)
  params = f[:params]
  types = f[:llvm_param_types]
  func = LLFunc.new(f[:name], false, false, LLTY_I64, Array.new(params.size(), LLTY_I64))
  func.inline_hint = :always if f[:alwaysinline] == true
  func.inline_hint = :never if f[:noinline] == true || f[:cold] == true
  values = {}
  i = 0
  while i < params.size()
    return nil if types != nil && types[i] != nil && types[i] != "i64"
    name = "%." + params[i]
    return nil if values[name] != nil
    values[name] = [LLOP_VAL, func.get_val(name)]
    i += 1
  blocks = f[:blocks]
  i = 0
  while i < blocks.size()
    label = blocks[i][:label]
    label = "entry" if label == nil && blocks.size() == 1
    return nil if label == nil || func.get_block(label) != i
    i += 1
  slots = {}
  if f[:var_slots] != nil
    names = f[:var_slots].keys()
    i = 0
    while i < names.size()
      key = names[i]
      i += 1
      return nil if f[:heap_slot_names] != nil && f[:heap_slot_names][key] == true
      ty = f[:var_slot_types] == nil ? nil : f[:var_slot_types][key]
      return nil if ty != nil && ty != "i64"
      ptr = f[:var_slots][key]
      return nil if ptr == nil || func.val_map[ptr] != nil
      slots[ptr] = cinder_wire_alloca(func, ptr)
  ops = {add_i64: :add, sub_i64: :sub, mul_i64: :mul, and_i64: :and, or_i64: :or, xor_i64: :xor, shl_i64: :shl, ashr_i64: :ashr, lshr_i64: :lshr}
  i = 0
  while i < blocks.size()
    if !cinder_wire_block(func, i, blocks[i][:instructions], kinds, values, slots, ops, signatures, info)
      return nil
    i += 1
  return nil if !cinder_wire_joins?(func, values)
  func

# Walk backwards only as far as the first definition on each path.
# A back edge cannot by itself initialize a first-iteration load.
-> cinder_wire_initialized?(slot, block, writes, preds)
  pending = [block]
  seen = {}
  while !pending.empty?()
    b = pending.pop()
    return false if b == 0
    next if seen[b]
    seen[b] = true
    preds[b].each ->(pred)
      pending.push(pred) if !writes[pred][slot]
  true

-> cinder_wire_visible?(defs, idom, bid, value)
  origin = defs[value]
  return false if origin == nil
  while bid != origin
    return false if bid <= 0
    bid = idom[bid]
  true

-> cinder_wire_joins?(func, values)
  blocks = func.blocks
  preds = ll_live_predecessors(blocks, nil)
  idom = ll_immediate_dominators(func, preds)[0]
  defs = Array.new(func.n_vals, nil)
  i = 0
  while i < func.n_params
    defs[i] = 0
    i += 1
  writes = []
  loads = []
  blocks.each ->(blk)
    bid = blk.id
    return false if idom[bid] < 0
    here = {}
    writes.push(here)
    blk.phis.each ->(ph)
      defs[ph.dst] = bid
    blk.insts.each ->(ins)
      return false if ins.k0 == LLOP_VAL && !cinder_wire_visible?(defs, idom, bid, ins.v0)
      return false if ins.k1 == LLOP_VAL && !cinder_wire_visible?(defs, idom, bid, ins.v1)
      if ins.op == :call
        ins.extra.each ->(arg)
          return false if arg[1] == LLOP_VAL && !cinder_wire_visible?(defs, idom, bid, arg[2])
      if ins.op == :store
        here[ins.v1] = true
      elsif ins.op == :load && !here[ins.v0]
        loads.push([ins.v0, bid])
      defs[ins.dst] = bid if ins.dst >= 0
  loads.each ->(load)
    return false if !cinder_wire_initialized?(load[0], load[1], writes, preds)
  # Resolve loop-carried values only once all definitions are available.
  blocks.each ->(blk)
    blk.phis.each ->(ph)
      remaining = preds[blk.id].dup()
      return false if remaining.empty?() || ph.extra.size() != remaining.size()
      ph.extra.each ->(edge)
        pred = func.blk_map[edge[0]]
        return false if pred == nil || !remaining.include?(pred)
        remaining.delete(pred)
        v = cinder_wire_word(values, edge[2])
        return false if v == nil || (v[0] == LLOP_VAL && !cinder_wire_visible?(defs, idom, pred, v[1]))
        edge[0] = pred
        edge[1] = v[0]
        edge[2] = v[1]
  true

-> cinder_wire_alloca(func, ptr)
  ins = LLInst.new(:alloca, func.get_val(ptr, LLTY_PTR), LLTY_PTR)
  ins.v0 = func.reserve_alloca(8, 8)
  func.blocks[0].insts.push(ins)
  ins.dst

-> cinder_wire_block(func, bid, insts, kinds, values, slots, ops, signatures, info)
  dst = func.blocks[bid].insts
  conditions = {}
  i = 0
  while i < insts.size()
    w = insts[i]
    i += 1
    op = ccall_rawargs("w_wire_kind_sym", w, kinds)
    if op == :ret_i64
      return nil if i != insts.size() || (w[:ret_llvm_type] != nil && w[:ret_llvm_type] != "i64")
      v = cinder_wire_word(values, w[:value])
      return nil if v == nil
      ret = LLInst.new(:ret, -1, LLTY_I64)
      ret.k0 = v[0]
      ret.v0 = v[1]
      dst.push(ret)
      return true
    if op == :br || op == :cond_br
      return nil if i != insts.size()
      if op == :br
        ins = LLInst.new(:br, -1, LLTY_VOID)
        ins.v0 = func.blk_map[w[:label]]
        return nil if ins.v0 == nil || ins.v0 == 0
      else
        ins = LLInst.new(:cond_br, -1, LLTY_I1)
        ins.k0 = LLOP_VAL
        ins.v0 = conditions[w[:cond]]
        ins.v1 = func.blk_map[w[:then_label]]
        ins.v2 = func.blk_map[w[:else_label]]
        return nil if ins.v0 == nil || ins.v1 == nil || ins.v2 == nil || ins.v1 == 0 || ins.v2 == 0
      dst.push(ins)
      return true
    next if op == :scope_push || op == :scope_pop
    if op == :phi_i64 || op == :phi_ssa
      name = w[:temp]
      return nil if bid == 0 || !dst.empty?() || name == nil || func.val_map[name] != nil
      phi = LLInst.new(:phi, func.get_val(name), LLTY_I64)
      if op == :phi_i64
        phi.extra = [[w[:a_label], 0, w[:a_value]], [w[:b_label], 0, w[:b_value]]]
      else
        inc = w[:incoming]
        n = ccall_nobox("w_wire_sequence_size", inc)
        return nil if n == 0 || (n & 1) != 0
        phi.extra = []
        j = 0
        while j < n
          phi.extra.push([inc[j + 1], 0, inc[j]])
          j += 2
      func.blocks[bid].phis.push(phi)
      values[name] = [LLOP_VAL, phi.dst]
    elsif op == :alloca_i64
      return nil if bid != 0 || w[:ptr] == nil || func.val_map[w[:ptr]] != nil
      slots[w[:ptr]] = cinder_wire_alloca(func, w[:ptr])
    elsif op == :call_direct_i64
      return nil if signatures == nil
      callee = w[:name]
      argc = signatures[callee]
      args = w[:args]
      types = w[:arg_types]
      name = w[:temp]
      return nil if argc == nil || name == nil || func.val_map[name] != nil
      return nil if (args == nil ? 0 : ccall_nobox("w_wire_sequence_size", args)) != argc
      return nil if types != nil && ccall_nobox("w_wire_sequence_size", types) != argc
      ins = LLInst.new(:call, func.get_val(name), LLTY_I64)
      ins.k0 = LLOP_SYM
      ins.v0 = info.sym_to_id[callee]
      ins.ty2 = -1
      ins.extra = []
      ai = 0
      while ai < argc
        if types != nil
          ty = types[ai]
          return nil if ty != nil && ty != "i64"
        v = cinder_wire_word(values, args[ai])
        return nil if v == nil
        ins.extra.push([LLTY_I64, v[0], v[1]])
        ai += 1
      dst.push(ins)
      values[name] = [LLOP_VAL, ins.dst]
    elsif op == :store_i64
      v = cinder_wire_word(values, w[:value])
      return nil if slots[w[:ptr]] == nil || v == nil
      ins = LLInst.new(:store, -1, LLTY_I64)
      ins.k0 = v[0]
      ins.v0 = v[1]
      ins.k1 = LLOP_VAL
      ins.v1 = slots[w[:ptr]]
      dst.push(ins)
    else
      return nil if op != :load_i64 && op != :icmp_i64 && ops[op] == nil
      name = w[:temp]
      return nil if name == nil || func.val_map[name] != nil
      if op == :load_i64
        return nil if slots[w[:ptr]] == nil
        ins = LLInst.new(:load, func.get_val(name), LLTY_I64)
        ins.k0 = LLOP_VAL
        ins.v0 = slots[w[:ptr]]
        dst.push(ins)
        values[name] = [LLOP_VAL, ins.dst]
      else
        a = cinder_wire_word(values, w[:lhs])
        b = cinder_wire_word(values, w[:rhs])
        return nil if a == nil || b == nil
        if op == :icmp_i64
          ins = LLInst.new(:icmp, func.get_val(name, LLTY_I1), LLTY_I64)
          pred = nil
          LL_ICMP_PRED_SYMS.each ->(sym)
            pred = sym if sym.to_s() == w[:pred]
          return nil if pred == nil
          ins.pred = pred
          conditions[name] = ins.dst
        else
          ins = LLInst.new(ops[op], func.get_val(name), LLTY_I64)
          values[name] = [LLOP_VAL, ins.dst]
        ins.k0 = a[0]
        ins.v0 = a[1]
        ins.k1 = b[0]
        ins.v1 = b[1]
        dst.push(ins)
  nil

-> cinder_compile_wire_leaf_a64(f, kinds, cfg)
  cinder_compile_wire_batch_a64([f], kinds, cfg)

-> cinder_compile_wire_batch_a64(functions, kinds, cfg)
  return nil if functions.empty?()
  info = LLModuleInfo.new()
  signatures = {}
  functions.each ->(f)
    return nil if signatures[f[:name]] != nil
    signatures[f[:name]] = f[:params].size()
    info.intern_sym(f[:name], LLSYM_DEF_FN)
  bodies = []
  functions.each ->(f)
    func = cinder_wire_leaf(f, kinds, signatures, info)
    return nil if func == nil
    bodies.push(func)
  writer = MachO64Writer.new()
  offsets = {}
  refs = {}
  ctx = nil
  if bodies.size() > 1
    # The inliner must see original bodies regardless of emission order.
    ctx = LLInlineContext.new("", 0, info, cfg)
    bodies.each ->(func)
      sid = info.sym_to_id[func.name]
      ctx.callee_cache[sid] = func.inline_hint == :never ? :skip : func.clone_parsed()
  bodies.each ->(func)
    ll_opt_function(func, ctx, cfg, true)
    fc = LLA64FuncCompiler.new(func, info, true, cfg, writer.rodata)
    lla64_emit_func_to_writer(writer, true, func, fc.compile(), offsets, refs)
  writer
