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

# Raw i64 leaves only. No captures, heap slots, calls or implicit ABI changes.
# Reserve the labels up front so a failed lookup never invents a new block.
-> cinder_wire_leaf(f, kinds)
  return nil if f[:raw_i64_signature] != true || f[:raw_return_type] != :i64 || f[:embedded_ll] != nil
  return nil if f[:blocks].size() == 0 || (f[:extra_params] != nil && f[:extra_params].size() > 0)
  params = f[:params]
  types = f[:llvm_param_types]
  func = LLFunc.new(f[:name], false, false, LLTY_I64, Array.new(params.size(), LLTY_I64))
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
  initialized = {}
  i = 0
  while i < blocks.size()
    # Only parameters and initialized entry slots cross block boundaries.
    local = i == 0 && blocks.size() == 1 ? values : values.dup()
    if !cinder_wire_block(func, i, blocks[i][:instructions], kinds, local, slots, initialized, ops)
      return nil
    i += 1
  func

-> cinder_wire_alloca(func, ptr)
  ins = LLInst.new(:alloca, func.get_val(ptr, LLTY_PTR), LLTY_PTR)
  ins.v0 = func.reserve_alloca(8, 8)
  func.blocks[0].insts.push(ins)
  ins.dst

-> cinder_wire_block(func, bid, insts, kinds, values, slots, initialized, ops)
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
    if op == :alloca_i64
      return nil if bid != 0 || w[:ptr] == nil || func.val_map[w[:ptr]] != nil
      slots[w[:ptr]] = cinder_wire_alloca(func, w[:ptr])
    elsif op == :store_i64
      v = cinder_wire_word(values, w[:value])
      return nil if slots[w[:ptr]] == nil || v == nil
      initialized[w[:ptr]] = true if bid == 0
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
        return nil if !initialized[w[:ptr]]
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
  func = cinder_wire_leaf(f, kinds)
  return nil if func == nil
  writer = MachO64Writer.new()
  ll_opt_function(func, nil, cfg, true)
  fc = LLA64FuncCompiler.new(func, LLModuleInfo.new(), true, cfg, writer.rodata)
  lla64_emit_func_to_writer(writer, true, func, fc.compile(), {}, {})
  writer
