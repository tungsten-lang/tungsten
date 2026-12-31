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

# A straight-line raw leaf has no escaping slots, control-flow joins,
# hidden captures, external references or ABI-dependent argument types.
-> cinder_wire_leaf(f, kinds)
  return nil if f[:raw_i64_signature] != true || f[:raw_return_type] != :i64 || f[:embedded_ll] != nil
  return nil if f[:blocks].size() != 1 || (f[:extra_params] != nil && f[:extra_params].size() > 0)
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
  func.get_block("entry")
  dst = func.blocks[0].insts
  slots = {}
  ops = {add_i64: :add, sub_i64: :sub, mul_i64: :mul, and_i64: :and, or_i64: :or, xor_i64: :xor, shl_i64: :shl, ashr_i64: :ashr, lshr_i64: :lshr}
  insts = f[:blocks][0][:instructions]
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
      return func
    if op == :alloca_i64
      return nil if w[:ptr] == nil || slots[w[:ptr]] != nil
      slots[w[:ptr]] = false
    elsif op == :store_i64
      v = cinder_wire_word(values, w[:value])
      return nil if slots[w[:ptr]] == nil || v == nil
      slots[w[:ptr]] = v
    else
      return nil if op != :load_i64 && ops[op] == nil
      name = w[:temp]
      return nil if name == nil || values[name] != nil
      if op == :load_i64
        v = slots[w[:ptr]]
        return nil if !v
        values[name] = v
      else
        a = cinder_wire_word(values, w[:lhs])
        b = cinder_wire_word(values, w[:rhs])
        return nil if a == nil || b == nil
        ins = LLInst.new(ops[op], func.get_val(name), LLTY_I64)
        ins.k0 = a[0]
        ins.v0 = a[1]
        ins.k1 = b[0]
        ins.v1 = b[1]
        dst.push(ins)
        values[name] = [LLOP_VAL, ins.dst]
  nil

-> cinder_compile_wire_leaf_a64(f, kinds, cfg)
  func = cinder_wire_leaf(f, kinds)
  return nil if func == nil
  writer = MachO64Writer.new()
  ll_opt_function(func, nil, cfg, true)
  fc = LLA64FuncCompiler.new(func, LLModuleInfo.new(), true, cfg, writer.rodata)
  lla64_emit_func_to_writer(writer, true, func, fc.compile(), {}, {})
  writer
