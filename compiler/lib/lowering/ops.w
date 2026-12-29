# Lowering / ops — operator lowering: binary, unary, short-circuit
# logic, compound assignment, and the machine-int / float typed-op
# infrastructure.
#
# Depends on pass_registry.w, types.w, literals.w. This file
# deliberately has no `use` directives — see pass_registry.w.


# -- Machine-int + float typed ops --

-> infer_lchs_return_type(args)
  bits = 64
  known = true
  if args != nil && args.size() > 0
    last = args[args.size() - 1]
    if ast_kind(last) == :hash_literal
      entries = last.entries
      i = 0
      while i < entries.size()
        key = entries[i][0]
        value = entries[i][1]
        if ast_kind(key) == :symbol && key.value == "bits"
          if ast_kind(value) == :int
            bits = value.value
          else
            known = false
        i += 1
  if !known
    return nil
  if bits == 16
    return :typed_array_u16
  if bits == 32
    return :typed_array_u32
  :typed_array_w64

-> machine_int_result_type(lt, rt)
  if is_u128_type(lt) || is_u128_type(rt)
    return :u128
  if is_i128_type(lt) || is_i128_type(rt)
    return :i128
  if is_u64_type(lt) || is_u64_type(rt)
    return :u64
  if is_i64_type(lt) || is_i64_type(rt)
    return :i64
  # :char + int / int + :char → :char (character offset stays a char).
  # :char + :char → :char too (machine-level same as u8 + u8, but kept
  # as :char so downstream typing preserves the character context).
  if is_char_type(lt) || is_char_type(rt)
    return :char
  # Small int types (u8, u16, etc.) promote to i64
  if is_small_int_type(lt) || is_small_int_type(rt)
    return :i64
  nil

-> machine_slot_type(t)
  if is_machine_int128_type(t)
    return "i128"
  "i64"

-> machine_load_op(t)
  if is_machine_int128_type(t)
    return :load_i128
  :load_i64

-> emit_machine_load(wfn, t, ptr, temp)
  if is_machine_int128_type(t)
    emit_wire_load_i128(wfn, ptr, temp)
  else
    emit_wire_load_i64(wfn, ptr, temp)

-> machine_store_op(t)
  if is_machine_int128_type(t)
    return :store_i128
  :store_i64

-> emit_machine_store(wfn, t, ptr, value)
  if is_machine_int128_type(t)
    emit_wire_store_i128(wfn, ptr, value)
  else
    emit_wire_store_i64(wfn, ptr, value)

-> machine_cmp_op(t)
  if is_machine_int128_type(t)
    return :icmp_i128
  :icmp_i64

-> emit_machine_cmp(wfn, t, lhs, pred, rhs, temp)
  if is_machine_int128_type(t)
    emit_wire_icmp_i128(wfn, lhs, pred, rhs, temp)
  else
    emit_wire_icmp_i64(wfn, lhs, pred, rhs, temp)

-> machine_box_fn(t)
  case t
  when :u64
    "w_u64"
  when :raw_u64
    "w_u64"
  when :i128
    "w_i128"
  when :raw_i128
    "w_i128"
  when :u128
    "w_u128"
  when :raw_u128
    "w_u128"
  else
    "__w_int_fast"

-> machine_unbox_fn(t)
  case t
  when :i128
    "w_to_i128"
  when :raw_i128
    "w_to_i128"
  when :u128
    "w_to_u128"
  when :raw_u128
    "w_to_u128"
  else
    "__w_to_i64_fast"

-> machine_call_return_op(t)
  if is_machine_int128_type(t)
    return :call_direct_i128
  :call_direct_i64

-> emit_machine_call_return(wfn, t, arg_types, args, name, temp)
  if is_machine_int128_type(t)
    emit_wire_call_direct_i128(wfn, arg_types, args, nil, name, temp)
  else
    emit_wire_call_direct_i64(wfn, arg_types, args, nil, nil, name, nil, nil, temp)
    if t in (:f64 :raw_f64)
      wire_set(last_emitted_instruction(wfn), :ret_llvm_type, "double")
    elsif t in (:f32 :raw_f32)
      wire_set(last_emitted_instruction(wfn), :ret_llvm_type, "float")

-> machine_int_to_i128_ext_op(from_type)
  if is_u64_type(from_type)
    return :zext_i64_i128
  :sext_i64_i128

-> emit_machine_int_to_i128_ext(wfn, from_type, temp, value)
  if is_u64_type(from_type)
    emit_wire_zext_i64_i128(wfn, temp, value)
  else
    emit_wire_sext_i64_i128(wfn, temp, value)

# A literal shift count of the word's width or more: LLVM leaves the result
# undefined and the processor takes the count modulo the width. All bits are
# shifted out, so the result is 0, or the sign for `>>`.
-> literal_count_past_word?(op, rhs)
  width = op in (:shl_i128 :ashr_i128) ? 128 : 64
  if !(op in (:shl_i64 :ashr_i64 :lshr_i64 :shl_i128 :ashr_i128)) || rhs.size() < 2 || !("0" <= rhs.slice(0, 1) && rhs.slice(0, 1) <= "9")
    return false
  rhs.to_i() >= width

-> emit_wire_int_binop(wfn, op, lhs, rhs, temp)
  if literal_count_past_word?(op, rhs)
    if op == :ashr_i64
      return emit_wire_ashr_i64(wfn, lhs, "63", temp)
    if op == :ashr_i128
      return emit_wire_ashr_i128(wfn, lhs, "127", temp)
    if op == :shl_i128
      return emit_wire_and_i128(wfn, lhs, "0", temp)
    return emit_wire_and_i64(wfn, lhs, "0", temp)
  case op
  when :add_i64
    emit_wire_add_i64(wfn, lhs, rhs, temp)
  when :sub_i64
    emit_wire_sub_i64(wfn, lhs, rhs, temp)
  when :mul_i64
    emit_wire_mul_i64(wfn, lhs, rhs, temp)
  when :sdiv_i64
    emit_wire_sdiv_i64(wfn, lhs, rhs, temp)
  when :udiv_i64
    emit_wire_udiv_i64(wfn, lhs, rhs, temp)
  when :srem_i64
    emit_wire_srem_i64(wfn, lhs, rhs, temp)
  when :urem_i64
    emit_wire_urem_i64(wfn, lhs, rhs, temp)
  when :and_i64
    emit_wire_and_i64(wfn, lhs, rhs, temp)
  when :or_i64
    emit_wire_or_i64(wfn, lhs, rhs, temp)
  when :xor_i64
    emit_wire_xor_i64(wfn, lhs, rhs, temp)
  when :shl_i64
    emit_wire_shl_i64(wfn, lhs, rhs, temp)
  when :ashr_i64
    emit_wire_ashr_i64(wfn, lhs, rhs, temp)
  when :lshr_i64
    emit_wire_lshr_i64(wfn, lhs, rhs, temp)
  when :add_i128
    emit_wire_add_i128(wfn, lhs, rhs, temp)
  when :sub_i128
    emit_wire_sub_i128(wfn, lhs, rhs, temp)
  when :mul_i128
    emit_wire_mul_i128(wfn, lhs, rhs, temp)
  when :sdiv_i128
    emit_wire_sdiv_i128(wfn, lhs, rhs, temp)
  when :udiv_i128
    emit_wire_udiv_i128(wfn, lhs, rhs, temp)
  when :srem_i128
    emit_wire_srem_i128(wfn, lhs, rhs, temp)
  when :urem_i128
    emit_wire_urem_i128(wfn, lhs, rhs, temp)
  when :and_i128
    emit_wire_and_i128(wfn, lhs, rhs, temp)
  when :or_i128
    emit_wire_or_i128(wfn, lhs, rhs, temp)
  when :xor_i128
    emit_wire_xor_i128(wfn, lhs, rhs, temp)
  when :shl_i128
    emit_wire_shl_i128(wfn, lhs, rhs, temp)
  when :ashr_i128
    emit_wire_ashr_i128(wfn, lhs, rhs, temp)
  else
    emit_wire_dynamic_3(wfn, op, :lhs, lhs, :rhs, rhs, :temp, temp)

# -- Integer division --
#
# LLVM's integer division is undefined for a zero divisor and for INT_MIN / -1.
# Every raw `/` and `%` goes through emit_int_binop, which raises
# ZeroDivisionError for the first and wraps the second like the other machine
# integer operators (quotient INT_MIN, remainder 0). Both are one test on the
# hot path, `(divisor + 1) <u 2`; a nonzero literal divisor needs none.
-> int_division_op?(op)
  op in (:sdiv_i64 :udiv_i64 :srem_i64 :urem_i64 :sdiv_i128 :udiv_i128 :srem_i128 :urem_i128)

# `node` is the division, for its source position; `divisor` its right operand.
-> emit_int_binop(ctx, node, divisor, op, lhs, rhs, temp)
  wfn = ctx[:func]
  if !int_division_op?(op) || nonzero_int_divisor?(divisor, rhs)
    emit_wire_int_binop(wfn, op, lhs, rhs, temp)
    return nil
  wide = op in (:sdiv_i128 :udiv_i128 :srem_i128 :urem_i128)
  signed = op in (:sdiv_i64 :srem_i64 :sdiv_i128 :srem_i128)
  zero_label = next_label(wfn, "div.zero")
  ok_label = next_label(wfn, "div.ok")
  is_zero = next_temp(wfn)
  if !signed
    if wide
      emit_wire_icmp_i128(wfn, rhs, "eq", "0", is_zero)
    else
      emit_wire_icmp_i64(wfn, rhs, "eq", "0", is_zero)
    emit_wire_cond_br(wfn, is_zero, ok_label, :unlikely, zero_label)
    start_block(wfn, zero_label)
    emit_zero_division(ctx, node)
    start_block(wfn, ok_label)
    emit_wire_int_binop(wfn, op, lhs, rhs, temp)
    return nil

  # Signed: a divisor of 0 or -1 leaves the hot path together.
  special_label = next_label(wfn, "div.special")
  negate_label = next_label(wfn, "div.negate")
  done_label = next_label(wfn, "div.done")
  slot = ensure_var_slot(wfn, "__div." + done_label, wide ? "i128" : "i64")
  bumped = next_temp(wfn)
  special = next_temp(wfn)
  if wide
    emit_wire_add_i128(wfn, rhs, "1", bumped)
    emit_wire_icmp_i128(wfn, bumped, "ult", "2", special)
  else
    emit_wire_add_i64(wfn, rhs, "1", bumped)
    emit_wire_icmp_i64(wfn, bumped, "ult", "2", special)
  emit_wire_cond_br(wfn, special, ok_label, :unlikely, special_label)

  start_block(wfn, special_label)
  if wide
    emit_wire_icmp_i128(wfn, rhs, "eq", "0", is_zero)
  else
    emit_wire_icmp_i64(wfn, rhs, "eq", "0", is_zero)
  emit_wire_cond_br(wfn, is_zero, negate_label, nil, zero_label)

  start_block(wfn, zero_label)
  emit_zero_division(ctx, node)

  start_block(wfn, negate_label)
  negated = "0"
  if op == :sdiv_i64
    negated = next_temp(wfn)
    emit_wire_sub_i64(wfn, "0", lhs, negated)
  elsif op == :sdiv_i128
    negated = next_temp(wfn)
    emit_wire_sub_i128(wfn, "0", lhs, negated)
  emit_division_slot_store(wfn, wide, slot, negated)
  emit_wire_br(wfn, done_label, nil, nil)

  start_block(wfn, ok_label)
  divided = next_temp(wfn)
  emit_wire_int_binop(wfn, op, lhs, rhs, divided)
  emit_division_slot_store(wfn, wide, slot, divided)
  emit_wire_br(wfn, done_label, nil, nil)

  start_block(wfn, done_label)
  if wide
    emit_wire_load_i128(wfn, slot, temp)
  else
    emit_wire_load_i64(wfn, slot, temp)
  nil

-> emit_division_slot_store(wfn, wide, slot, value)
  if wide
    emit_wire_store_i128(wfn, slot, value)
  else
    emit_wire_store_i64(wfn, slot, value)

# A divisor known to be neither 0 nor -1: the immediate it lowered to, or an
# integer literal in the source. (-1 is left to the checked form, which
# negates.)
-> nonzero_int_divisor?(divisor, rhs)
  if type(rhs) == "String" && rhs.size() > 0 && rhs.byte_at(0) != 37
    return !(rhs in ("0" "-1"))
  if divisor == nil || !is_ast_node?(divisor) || ast_kind(divisor) != :int
    return false
  type(divisor.value) == "Int" && divisor.value != 0

# Leave a cold block that raises ZeroDivisionError at `node`.
-> emit_zero_division(ctx, node)
  wfn = ctx[:func]
  emit_error_place(ctx, node)
  emit_wire_call_direct_void(wfn, [], "w_zero_division")
  emit_wire_unreachable(wfn)
  nil

# Record where the runtime error raised right after this happened. Only for a
# raise that is certain: the place would otherwise show for a later error.
-> emit_error_place(ctx, node)
  if node == nil || !is_ast_node?(node) || node.line == nil || ctx[:source_path] == nil
    return nil
  wfn = ctx[:func]
  # Top-level code of a used file runs in main: name the file it is in.
  file = location_path(node.loc)
  file = ctx[:source_path] if file == nil
  file = recorded_path(file)
  file_id = module_string_constant(ctx[:mod], file)
  col = node.col == nil ? 0 : node.col
  emit_wire_call_loc_set_col(wfn, col, utf8_byte_length(file) + 1, file_id, node.line, next_temp(wfn))
  nil

-> emit_wire_float_binop(wfn, op, fp_flags, lhs, rhs, temp)
  case op
  when :fadd_f64
    emit_wire_fadd_f64(wfn, fp_flags, lhs, rhs, temp)
  when :fsub_f64
    emit_wire_fsub_f64(wfn, fp_flags, lhs, rhs, temp)
  when :fmul_f64
    emit_wire_fmul_f64(wfn, fp_flags, lhs, rhs, temp)
  when :fdiv_f64
    emit_wire_fdiv_f64(wfn, fp_flags, lhs, rhs, temp)
  when :frem_f64
    emit_wire_frem_f64(wfn, fp_flags, lhs, rhs, temp)
  else
    emit_wire_dynamic_4(wfn, op, :fp_flags, fp_flags, :lhs, lhs, :rhs, rhs, :temp, temp)

-> emit_machine_int_to_f64(wfn, type, temp, value)
  case type
  when :u128
    emit_wire_uitofp_i128_f64(wfn, temp, value)
  when :i128
    emit_wire_sitofp_i128_f64(wfn, temp, value)
  when :u64
    emit_wire_uitofp_i64_f64(wfn, temp, value)
  else
    emit_wire_sitofp_i64_f64(wfn, temp, value)

-> emit_f64_to_machine_int(wfn, type, temp, value)
  case type
  when :i128, :u128
    # The runtime stops at the limits of the type; fptosi does not.
    boxed = ensure_i64_value(wfn, typed_value(:raw_f64, value))
    emit_machine_call_return(wfn, type, ["i64"], [boxed], machine_unbox_fn(type), temp)
  when :u64
    emit_wire_fptoui_f64_i64(wfn, temp, value)
  else
    emit_wire_fptosi_f64_i64(wfn, temp, value)

-> emit_float_load(wfn, t, ptr, temp)
  if t in (:f32 :raw_f32)
    emit_wire_load_float(wfn, ptr, temp)
  else
    emit_wire_load_double(wfn, ptr, temp)

-> emit_float_store(wfn, t, ptr, value)
  if t in (:f32 :raw_f32)
    emit_wire_store_float(wfn, ptr, value)
  else
    emit_wire_store_double(wfn, ptr, value)

-> machine_int_op(type, op)
  wide = is_machine_int128_type(type)
  unsigned = type in (:u64 :u128)
  case op
  when :PLUS
    if wide
      :add_i128
    else
      :add_i64
  when :MINUS
    if wide
      :sub_i128
    else
      :sub_i64
  when :STAR
    if wide
      :mul_i128
    else
      :mul_i64
  when :SLASH
    if wide
      if unsigned
        :udiv_i128
      else
        :sdiv_i128
    elsif unsigned
      :udiv_i64
    else
      :sdiv_i64
  when :PERCENT
    if wide
      if unsigned
        :urem_i128
      else
        :srem_i128
    elsif unsigned
      :urem_i64
    else
      :srem_i64
  when :AMPERSAND
    if wide
      :and_i128
    else
      :and_i64
  when :PIPE
    if wide
      :or_i128
    else
      :or_i64
  when :CARET
    if wide
      :xor_i128
    else
      :xor_i64
  when :LSHIFT
    if wide
      :shl_i128
    else
      :shl_i64
  when :RSHIFT
    if wide
      if type == :u128
        :lshr_i128
      else
        :ashr_i128
    elsif type == :u64
      :lshr_i64
    else
      :ashr_i64
  else
    nil

-> machine_cmp_pred(type, op)
  unsigned = type in (:u64 :u128)
  case op
  when :EQ
    "eq"
  when :NEQ
    "ne"
  when :LT
    if unsigned
      "ult"
    else
      "slt"
  when :GT
    if unsigned
      "ugt"
    else
      "sgt"
  when :LTE
    if unsigned
      "ule"
    else
      "sle"
  when :GTE
    if unsigned
      "uge"
    else
      "sge"
  else
    nil

-> machine_int_to_f64_op(type)
  case type
  when :u128
    :uitofp_i128_f64
  when :i128
    :sitofp_i128_f64
  when :u64
    :uitofp_i64_f64
  else
    :sitofp_i64_f64

-> f64_to_machine_int_op(type)
  case type
  when :u128
    :fptoui_f64_i128
  when :i128
    :fptosi_f64_i128
  when :u64
    :fptoui_f64_i64
  else
    :fptosi_f64_i64

-> raw_machine_source_type(tv, inferred_type = nil)
  case tv[:type]
  when :raw_int
    return :int
  when :raw_i64
    return :i64
  when :raw_u64
    return :u64
  when :raw_i128
    return :i128
  when :raw_u128
    return :u128
  when :char
    return :i64
  if inferred_type != nil && is_raw_int_storage_type(inferred_type)
    return inferred_type
  if inferred_type == :int
    return :int
  nil

-> overflow_mode_guards_machine_int_arith?(mode, op)
  if mode != :promote && mode != :trap
    return false
  op == :PLUS || op == :MINUS || op == :STAR

-> is_raw_float_value_type(t)
  t in (:raw_f32 :raw_f64)

-> is_machine_float_type(t)
  t in (:float :f32 :f64 :raw_f32 :raw_f64)

-> raw_float_value_type(t)
  if t in (:f32 :raw_f32)
    return :raw_f32
  :raw_f64

-> float_slot_type(t)
  if t in (:f32 :raw_f32)
    return "float"
  "double"

-> float_load_op(t)
  if t in (:f32 :raw_f32)
    return :load_float
  :load_double

-> float_store_op(t)
  if t in (:f32 :raw_f32)
    return :store_float
  :store_double

-> cast_raw_machine_int(wfn, value, from_type, to_type)
  if from_type == to_type
    return value
  if is_machine_int128_type(to_type)
    if is_machine_int128_type(from_type)
      return value
    temp = next_temp(wfn)
    emit_machine_int_to_i128_ext(wfn, from_type, temp, value)
    return temp
  if is_machine_int128_type(from_type)
    temp = next_temp(wfn)
    emit_wire_trunc_i128_i64(wfn, temp, value)
    return temp
  value

-> machine_int_literal_bits(val, type, raw = nil)
  if raw != nil
    clean = raw
    if raw.index("_") != nil
      clean = raw.replace("_", "")
    if !clean.starts_with?("0x") && !clean.starts_with?("0X") && !clean.starts_with?("0b") && !clean.starts_with?("0B") && !clean.starts_with?("0o") && !clean.starts_with?("0O")
      return clean
    # Hex/bin/oct literal of a u64 type. Its bit pattern can have the high bit
    # set (e.g. `0xe7037ed1a0b428db ## u64`), which is a NEGATIVE i64. Neither
    # decimal form is stage-consistent: the signed form (val.to_s()) differs
    # because stage 0 stores the literal in int64_t (negative) while the
    # compiled bignum runtime keeps it positive, and the unsigned form
    # (val + 2^64) overflows int64_t to a wrong value in stage 0. Emit the
    # low-64-bit pattern as a `u0x` immediate instead — wvalue_literal_text
    # extracts each nibble with `(u >> shift) & 15`, which reads the SAME bits
    # in both stages regardless of sign/bignum representation. The emitter
    # accepts u0x immediates as call args. (Reached once such a literal is
    # boxed, which escape analysis now triggers in hashing.w's wyhash.)
    if type == :u64 || val < 0 || (val >> 32) > 2147483647
      return wvalue_literal_text(val)
  val.to_s()

-> wvalue_literal_text(value)
  bits = value.to_i() ## u64
  "u0x" + ccall("w_int_to_hex_str", bits)

# The 128-bit machine type a binary op must be evaluated at when its
# declared 64-bit context is narrower than one of its operands (u128 wins
# over i128, as in machine_int_result_type); nil when the context is
# already 128-bit or neither operand is statically 128-bit.
-> machine_int128_operand_type(ctx, node, type)
  if is_machine_int128_type(type)
    return nil
  lt = canonical_machine_int_type(infer_type(node.left, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))
  rt = canonical_machine_int_type(infer_type(node.right, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))
  if is_u128_type(lt) || is_u128_type(rt)
    return :u128
  if is_i128_type(lt) || is_i128_type(rt)
    return :i128
  nil

# True when `node` evaluates to a float: a float literal, a value the
# inferencer types f64/f32, or arithmetic (+ - * / % **, unary -) with such
# an operand. Bitwise and shift operators have no float form, so a machine-int
# context still reaches through them and converts each operand on its own.
-> machine_int_context_float_expression?(ctx, node)
  if node == nil || !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k == :float
    return true
  if k == :binary_op
    if !(node.op in (:PLUS :MINUS :STAR :SLASH :PERCENT :POW))
      return false
    return machine_int_context_float_expression?(ctx, node.left) || machine_int_context_float_expression?(ctx, node.right)
  if k == :unary_op
    if node.op != :MINUS
      return false
    return machine_int_context_float_expression?(ctx, node.operand)
  if k in (:int :char :if)
    return false
  is_machine_float_type(infer_type(node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))

# True when a machine-int context must not convert the operands of `node`,
# an arithmetic operator or a right shift: one of them has no static integer
# type. It may hold a fraction, and for `/`, `%` and `>>`, whose result
# depends on the high bits, more than 64 bits. `(x * 10) ## i64` of 2.5 is
# 25, not 20, and `(x >> 64) ## i64` of 2 ** 70 is 64, not 0.
-> converts_whole_value?(ctx, node)
  if !(node.op in (:PLUS :MINUS :STAR :SLASH :PERCENT :RSHIFT))
    return false
  wide = node.op in (:SLASH :PERCENT :RSHIFT)
  not_a_machine_word?(ctx, node.left, wide) || (node.op != :RSHIFT && not_a_machine_word?(ctx, node.right, wide))

# May the value of `node` differ from the word its cast gives? With `wide`
# false, only as far as a sum, difference or product modulo 2^64 notices it.
-> not_a_machine_word?(ctx, node, wide)
  if node == nil || !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k == :char
    return false
  if k == :int
    return wide && (node.value > 9223372036854775807 || node.value < -9223372036854775808)
  if k == :type_ascription && canonical_machine_int_type(normalize_type_symbol(node.type_hint)) != nil
    return false
  if k == :unary_op && node.op in (:MINUS :PLUS)
    return not_a_machine_word?(ctx, node.operand, wide)
  if k == :binary_op
    if node.op in (:AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT) && !wide
      return false
    if node.op in (:PLUS :MINUS :STAR :SLASH :PERCENT :AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT)
      return not_a_machine_word?(ctx, node.left, wide) || not_a_machine_word?(ctx, node.right, wide)
  inferred = infer_type(node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  if inferred == :int
    return wide
  inferred == nil || inferred in (:bigint :decimal :rational)

# `x.to_i`, `x.floor`, `x.ceil` or `x.round`, without arguments.
-> float_to_int_call?(node)
  ast_kind(node) == :call && node.receiver != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && node.name in ("to_i" "floor" "ceil" "round")

# The double that such a call on a float converts, rounded already.
-> lower_float_to_int_operand(ctx, node)
  wfn = ctx[:func]
  raw = ensure_raw_f64(wfn, lower_expression(ctx, node.receiver))
  if node.name == "to_i"
    return raw
  rounded = next_temp(wfn)
  emit_wire_call_libm_f64(wfn, nil, node.name, nil, rounded, raw)
  rounded

# The Int a raw double stands for, with every digit: a BigInt past 48 bits.
-> f64_to_int_emit(wfn, raw)
  bits = next_temp(wfn)
  emit_wire_bitcast_f64_i64(wfn, bits, raw)
  temp = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [bits], nil, nil, "__w_f64_to_int_fast", nil, nil, temp)
  typed_value(:int, temp)

-> lower_machine_int_expression(ctx, node, type)
  # An assignment hint belongs to the target, so a conditional RHS reaches
  # this helper without an inner TypeAscription node. Merge its arms in a raw
  # machine slot instead of first producing a boxed WValue and unboxing it.
  if ast_kind(node) == :if && node.else_body != nil && node.else_body.size() > 0
    materialize_bindings(ctx)
    return lower_if_expr(ctx, node, type)[:value]
  if ast_kind(node) == :int
    return machine_int_literal_bits(node.value, type, node.raw)
  # `:-X` char literals flow as raw integer immediates so ARM64 can
  # fold them into `cmp Wn, #imm` without going through nanbox/unbox.
  if ast_kind(node) == :char
    return node.value.to_s()
  # Floating-point arithmetic converts its VALUE, once, truncating toward
  # zero as `.to_i` does; the context never converts the operands. Recursing
  # into `(a * ~48000.0) ## i64` multiplied trunc(a) by 48000 (0 for
  # a = ~0.279; the interpreter computes trunc(13392.0) = 13392).
  if machine_int_context_float_expression?(ctx, node)
    wfn = ctx[:func]
    raw = ensure_raw_f64(wfn, lower_expression(ctx, node))
    converted = next_temp(wfn)
    emit_f64_to_machine_int(wfn, type, converted, raw)
    return converted
  # `x.floor ## i64` converts the float to the machine integer directly.
  if float_to_int_call?(node) && is_machine_float_type(infer_type(node.receiver, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))
    wfn = ctx[:func]
    raw = lower_float_to_int_operand(ctx, node)
    converted = next_temp(wfn)
    emit_f64_to_machine_int(wfn, type, converted, raw)
    return converted
  # Negative literals are represented as unary MINUS over an Int node. Keep
  # that operand in the same raw context too; otherwise a large tag constant
  # is first materialized as a heap BigInt on every execution of the compiled
  # function, then unboxed. Array#size alone made that mistake millions of
  # times while the compiler encoded its metadata.
  if ast_kind(node) == :unary_op && node.op == :MINUS
    if node.operand != nil && is_ast_node?(node.operand) && ast_kind(node.operand) == :int
      ov = node.operand.value
      if ov >= 0 && ov <= 9223372036854775807
        return (0 - ov).to_s()
    wfn = ctx[:func]
    operand = lower_machine_int_expression(ctx, node.operand, type)
    temp = next_temp(wfn)
    emit_wire_int_binop(wfn, machine_int_op(type, :MINUS), "0", operand, temp)
    return temp
  # An explicit machine-int context applies to the WHOLE expression tree,
  # not only its outermost result.  Falling through to lower_expression here
  # let a nested arm box an intermediate before the final unbox.  For raw
  # WValue construction this is catastrophic: e.g. `(string_tag | flags |
  # payload) ## i64` boxed `string_tag | flags` as an Int, promoted it to a
  # BigInt, then treated the BigInt pointer as the requested raw bits.
  # Recurse under the target type so every arithmetic/bitwise link stays in
  # the declared machine representation.
  # That holds for operands known to be integers of machine width.
  if ast_kind(node) == :binary_op && !converts_whole_value?(ctx, node)
    int_op = machine_int_op(type, node.op)
    if int_op != nil
      if node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int && node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int
        lv = node.left.value
        rv = node.right.value
        if lv >= 0 && lv <= 140737488355327 && rv >= 0 && rv <= 140737488355327
          case node.op
          when :LSHIFT
            if rv <= 46 && lv <= (140737488355327 >> rv)
              return (lv << rv).to_s()
          when :RSHIFT
            if rv <= 46
              return (lv >> rv).to_s()
          when :AMP
            return (lv & rv).to_s()
          when :PIPE
            return (lv | rv).to_s()
          when :CARET
            return (lv ^ rv).to_s()
          when :PLUS
            if lv + rv <= 140737488355327
              return (lv + rv).to_s()
          when :MINUS
            if lv >= rv
              return (lv - rv).to_s()
          when :STAR
            if rv == 0 || lv <= (140737488355327 / rv)
              return (lv * rv).to_s()
      wfn = ctx[:func]
      # The context narrows the RESULT, never an operand wider than it. A
      # 64-bit context over a 128-bit operand — `(product >> 64) ## u64`,
      # the high half of a u128 product — must shift at 128 bits and
      # truncate after. Recursing under :u64 truncated `product` first and
      # then shifted the i64 by 64: poison in LLVM, folded into a trap
      # (BigInt#lcm SIGTRAP) or, through unreachable-propagation, into a
      # mis-folded branch upstream of the shift. Lower the whole tree at
      # the widest operand width, then cast down once.
      wide = machine_int128_operand_type(ctx, node, type)
      if wide != nil
        wide_reg = lower_machine_int_expression(ctx, node, wide)
        return cast_raw_machine_int(wfn, wide_reg, wide, type)
      op_type = type
      if node.op == :RSHIFT
        lt_inf = infer_type(node.left, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
        if lt_inf == :u128 || lt_inf == :raw_u128
          op_type = :u128
        elsif lt_inf == :i128 || lt_inf == :raw_i128
          op_type = :i128
        elsif lt_inf in (:u64 :u32 :u16 :u8)
          op_type = :u64
        elsif lt_inf in (:i64 :i32 :i16 :i8)
          op_type = :i64
      elsif node.op == :SLASH || node.op == :PERCENT
        self_inf = infer_type(node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
        if self_inf == :u128 || self_inf == :raw_u128
          op_type = :u128
        elsif self_inf == :i128 || self_inf == :raw_i128
          op_type = :i128
        elsif self_inf in (:u64 :u32 :u16 :u8)
          op_type = :u64
        elsif self_inf in (:i64 :i32 :i16 :i8)
          op_type = :i64
      int_op = machine_int_op(op_type, node.op)
      if node.op == :LSHIFT && !is_machine_int128_type(op_type) && node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int && node.right.value >= 64
        return "0"
      lhs = lower_machine_int_expression(ctx, node.left, op_type)
      rhs_type = ((node.op == :LSHIFT || node.op == :RSHIFT) && !is_machine_int128_type(op_type)) ? :i64 : op_type
      rhs = lower_machine_int_expression(ctx, node.right, rhs_type)
      temp = next_temp(wfn)
      emit_int_binop(ctx, node, node.right, int_op, lhs, rhs, temp)
      return cast_raw_machine_int(wfn, temp, op_type, type)
  # Carry-primitive intrinsic: `mulhi(a, b)` = high 64 bits of the unsigned
  # 64x64->128 product. Lowers to a single UMULH (arm64) / MULX (x86). It's a
  # builtin because the surface language can't express the high half of a wide
  # multiply — this is the keystone for fast multi-word bignum (SSA/Montgomery).
  if ast_kind(node) == :call && node.receiver == nil && node.name == "mulhi" && node.args != nil && node.args.size() == 2
    wfn = ctx[:func]
    a_raw = lower_machine_int_expression(ctx, node.args[0], type)
    b_raw = lower_machine_int_expression(ctx, node.args[1], type)
    t = next_temp(wfn)
    emit_wire_mulhi_u64(wfn, a_raw, b_raw, t)
    return t
  # Carry-primitives addcarry/subborrow (see calls.w) — carry/borrow out of a+b/a-b.
  if ast_kind(node) == :call && node.receiver == nil && node.name == "addcarry" && node.args != nil && node.args.size() == 2
    wfn = ctx[:func]
    a_raw = lower_machine_int_expression(ctx, node.args[0], type)
    b_raw = lower_machine_int_expression(ctx, node.args[1], type)
    t = next_temp(wfn)
    emit_wire_addcarry_u64(wfn, a_raw, b_raw, t)
    return t
  if ast_kind(node) == :call && node.receiver == nil && node.name == "subborrow" && node.args != nil && node.args.size() == 2
    wfn = ctx[:func]
    a_raw = lower_machine_int_expression(ctx, node.args[0], type)
    b_raw = lower_machine_int_expression(ctx, node.args[1], type)
    t = next_temp(wfn)
    emit_wire_subborrow_u64(wfn, a_raw, b_raw, t)
    return t
  # Fused subscript capture: `x = recv[i] ## i64/u64` on a receiver WITHOUT
  # static typed-array identity would lower to generic dispatch returning a
  # boxed value whose fresh bignum box (element > 2^48) leaked — one bignum
  # per read (2026-07-22). Emit the raw-returning runtime read instead:
  # typed integer arrays load raw inside the helper (no box at all); other
  # receivers take the identical dynamic dispatch + coercion. Receivers the
  # compiler already types as typed arrays keep the inline raw path below.
  # Restricted to plain :var receivers (locals/params — the leak class):
  # :gvar `$field` receivers are packed VIEW FIELDS whose subscript lowers
  # through the view-aware inline path, not a boxed WValue — feeding one to
  # the dispatch helper segfaults (caught by network_native_spec, whose
  # binary compiles core/ipv6.w's `$bytes[0] ## i64` sites).
  if ast_kind(node) == :call && node.name == "\[]" && node.args != nil && node.args.size() == 1 && node.receiver != nil && is_ast_node?(node.receiver) && ast_kind(node.receiver) == :var && type in (:i64 :u64)
    # receiver_static_type also sees a module-level typed array (`TAB =
    # i32[256]` read inside a typed fn), which then takes the inline path.
    recv_t = receiver_static_type(ctx, node.receiver)
    # Small/big-array receivers have their own inline element ops
    # (small_array_get_inline / big_array_get_inline) — fall through to the
    # inline path below rather than the boxed w_index_raw_i64 CALL, so element
    # reads in a loop stay call-free and can vectorize. Only genuinely untyped /
    # poly (:array) receivers use the runtime raw-read helper.
    if !is_typed_array_type?(recv_t) && !is_small_array_type?(recv_t) && !is_big_array_type?(recv_t)
      wfn = ctx[:func]
      recv_tv = lower_expression(ctx, node.receiver)
      recv_reg = ensure_i64_value(wfn, recv_tv)
      idx_tv = lower_expression(ctx, node.args[0])
      idx_reg = ensure_i64_value(wfn, idx_tv)
      t = next_temp(wfn)
      fused_fn = "w_index_raw_i64"
      if type == :u64
        fused_fn = "w_index_raw_u64"
      emit_wire_call_direct_i64(wfn, nil, [recv_reg, idx_reg], nil, nil, fused_fn, nil, nil, t)
      return t
  tv = lower_expression(ctx, node)
  inferred = infer_type(node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  wfn = ctx[:func]
  # A comparison converts to 1 / 0.
  if tv[:type] == :i1
    selected = next_temp(wfn)
    emit_wire_select_i64(wfn, tv[:value], "0", selected, "1")
    return cast_raw_machine_int(wfn, selected, :i64, type)
  # A boxed value of no statically known integer type is converted, not
  # merely unboxed: a Float (a local assigned from mixed arithmetic) truncates
  # toward zero and a boolean becomes 1 / 0, as the interpreter does. Values
  # that are integers at run time cost the same type test as the plain unbox.
  if tv[:type] == :i64 && !is_machine_int128_type(type) && raw_machine_source_type(tv, inferred) == nil && !(inferred in (:string :array :hash :nil))
    boxed = ensure_i64_value(wfn, tv)
    converted = next_temp(wfn)
    if type == :u64
      # A float of 2^63 or more fits u64, and a negative one gives 0.
      emit_wire_call_direct_i64(wfn, nil, [boxed], nil, nil, "w_to_u64", nil, nil, converted)
      return converted
    emit_wire_call_direct_i64(wfn, nil, [boxed], nil, nil, "__w_cast_i64_fast", nil, nil, converted)
    return cast_raw_machine_int(wfn, converted, :i64, type)
  ensure_raw_machine_int(wfn, tv, type, inferred)

-> is_safe_inline_int_op(op, left_node, right_node)
  # Only safe for +0 or *0/*1 — even +1/-1 can overflow at i48 boundary
  if left_node != nil && ast_kind(left_node) == :int && left_node.value == 0
    return true
  if right_node != nil && ast_kind(right_node) == :int && right_node.value == 0
    return true
  false

-> ast_equiv?(a, b)
  if a == nil && b == nil
    return true
  if a == nil || b == nil
    return false
  if !is_ast_node?(a) || !is_ast_node?(b)
    return a == b
  if ast_kind(a) != ast_kind(b)
    return false
  case ast_kind(a)
  when :var
    return a.name == b.name
  when :int
    return a.value == b.value
  when :ivar, :cvar, :gvar
    return a.name == b.name
  when :boolean, :string_literal, :float, :nil
    return a.value == b.value
  when :binary_op
    if a.op != b.op
      return false
    return ast_equiv?(a.left, b.left) && ast_equiv?(a.right, b.right)
  when :unary_op
    if a.op != b.op
      return false
    return ast_equiv?(a.operand, b.operand)
  else
    return false

-> init_int_op_map
  m = {}
  m[:PLUS] = :add_i64
  m[:MINUS] = :sub_i64
  m[:STAR] = :mul_i64
  m[:SLASH] = :sdiv_i64
  m[:PERCENT] = :srem_i64
  m[:AMPERSAND] = :and_i64
  m[:PIPE] = :or_i64
  m[:CARET] = :xor_i64
  m[:LSHIFT] = :shl_i64
  m[:RSHIFT] = :ashr_i64
  m

-> init_cmp_op_map
  m = {}
  m[:LT] = "slt"
  m[:GT] = "sgt"
  m[:LTE] = "sle"
  m[:GTE] = "sge"
  m[:EQ] = "eq"
  m[:NEQ] = "ne"
  m

-> init_float_op_map
  m = {}
  m[:PLUS] = :fadd_f64
  m[:MINUS] = :fsub_f64
  m[:STAR] = :fmul_f64
  m[:SLASH] = :fdiv_f64
  m[:PERCENT] = :frem_f64
  m

-> init_fcmp_op_map
  m = {}
  m[:LT] = "olt"
  m[:GT] = "ogt"
  m[:LTE] = "ole"
  m[:GTE] = "oge"
  m[:EQ] = "oeq"
  m[:NEQ] = "une"
  m

# -- Type inference --

-> build_infer_maps(int_op_map, cmp_op_map, float_op_map, fcmp_op_map)
  {
    int_op_map: int_op_map,
    cmp_op_map: cmp_op_map,
    float_op_map: float_op_map,
    fcmp_op_map: fcmp_op_map,
    boxed_mode: env("TUNGSTEN_INFER") == "boxed",
    typed_fn_return_names: {}
  }

lowering_op_map = init_op_map()
lowering_int_op_map = init_int_op_map()
lowering_cmp_op_map = init_cmp_op_map()
lowering_float_op_map = init_float_op_map()
lowering_fcmp_op_map = init_fcmp_op_map()
lowering_infer_maps = build_infer_maps(lowering_int_op_map, lowering_cmp_op_map, lowering_float_op_map, lowering_fcmp_op_map)

# Compute the LLVM fast-math flag string for the current lowering context.
# Respects @fastmath / @strictmath block overrides (ctx[:math_mode_override])
# over the module-level math_mode. Returns "fast " or "".
# Note: precise mode returns "" here — FMA is emitted via the fmuladd peephole
# in lower_binary_op, not via a blanket flag on all operations.
-> float_inst_flags(ctx)
  mode = ctx[:math_mode_override]
  if mode == nil
    mode = ctx[:mod][:math_mode]
  if mode == :fast
    return "fast "
  ""


# -- Compound assign, binary/unary ops, short-circuit, in-test --

-> rebind_local_i64(ctx, name, value_reg, type_hint = nil)
  wfn = ctx[:func]
  ptr = wfn[:var_slots][name]
  if ptr != nil
    emit_wire_store_i64(wfn, ptr, value_reg)
  else
    ctx[:bindings][name] = value_reg
  if type_hint != nil
    ctx[:var_types][name] = type_hint
  if stores_top_level?(ctx, name)
    ctx[:mod][:top_level_vars][name] = true
    ctx[:mod][:top_level_var_types][name] = nil
    if ctx[:mod][:top_level_static_types] != nil
      ctx[:mod][:top_level_static_types][name] = type_hint
    emit_store_global_unless_const(wfn, ctx, name, value_reg)
  typed_value(:i64, value_reg)

-> bigint_linear_word_shape(node, op)
  if env("TUNGSTEN_BIGINT_ADDMUL_FUSION") == "0" || !(op in (:PLUS :MINUS))
    return nil
  if node == nil || !is_ast_node?(node) || ast_kind(node) != :binary_op || node.op != :STAR
    return nil
  {multiplicand: node.left, word: node.right}

-> emit_bigint_linear_word_mut(ctx, cur, shape, subtract)
  wfn = ctx[:func]
  x_tv = lower_expression(ctx, shape[:multiplicand])
  word_tv = lower_expression(ctx, shape[:word])
  x_reg = ensure_i64_value(wfn, x_tv)
  word_reg = ensure_i64_value(wfn, word_tv)
  result = next_temp(wfn)
  fn_name = subtract ? "w_bigint_submul_mut" : "w_bigint_addmul_mut"
  emit_wire_call_direct_i64(wfn, nil, [cur, x_reg, word_reg], "preserve_mostcc", nil, fn_name, nil, nil, result)
  result

-> lower_bigint_linear_word_mut(ctx, name, cur, ptr, shape, subtract)
  wfn = ctx[:func]
  result = emit_bigint_linear_word_mut(ctx, cur, shape, subtract)
  # Operand lowering may materialize bindings and make the original
  # binding-only write-back decision stale (same hazard as ordinary compound
  # assignment below).
  if ptr == nil && ctx[:bindings][name] == nil
    ptr = ensure_var_slot(wfn, name)
  if ptr != nil
    emit_wire_store_i64(wfn, ptr, result)
  else
    ctx[:bindings][name] = result
  typed_value(:i64, result)

# Fuse the exact adjacent context
#
#   r += value
#   r %= 1 << literal_bits
#
# after the existing liveness analysis proved r's old binding consumable.
# There is no reordering across statements and the runtime entry retains a
# complete add-then-mod fallback for every guard-refused dynamic shape.
-> try_lower_bigint_modular_pair(ctx, add_node, mod_node)
  if env("TUNGSTEN_BIGINT_MOD_RING_FUSION") == "0"
    return false
  if add_node == nil || mod_node == nil || ast_kind(add_node) != :compound_assign || ast_kind(mod_node) != :compound_assign
    return false
  if add_node.op != :PLUS || mod_node.op != :PERCENT
    return false
  if add_node.target == nil || mod_node.target == nil || ast_kind(add_node.target) != :var || ast_kind(mod_node.target) != :var
    return false
  name = add_node.target.name
  if mod_node.target.name != name || ctx[:var_types][name] != :bigint
    return false
  if ctx[:mut_accumulators] == nil || ctx[:mut_accumulators][name] != true
    return false
  if ctx[:sum_chunk] != nil && name == ctx[:sum_chunk][:var]
    return false
  bits = bigint_pow2_modulus_bits(mod_node.value)
  if bits == nil
    return false

  wfn = ctx[:func]
  range_binding_invalidate(ctx, name)
  binding = ctx[:bindings][name]
  if binding != nil
    cur = binding
    ptr = nil
  else
    ptr = ensure_var_slot(wfn, name)
    cur = next_temp(wfn)
    emit_wire_load_i64(wfn, ptr, cur)

  rhs_tv = lower_expression(ctx, add_node.value)
  rhs_reg = ensure_i64_value(wfn, rhs_tv)
  if ptr == nil && ctx[:bindings][name] == nil
    ptr = ensure_var_slot(wfn, name)
  bits_reg = ensure_i64_value(wfn, typed_value(:raw_int, bits.to_s()))
  result = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [cur, rhs_reg, bits_reg], "preserve_mostcc", nil, "w_bigint_add_mod_pow2_mut", nil, nil, result)
  if ptr != nil
    emit_wire_store_i64(wfn, ptr, result)
  else
    ctx[:bindings][name] = result
  true

# Raw-magnitude consumed entry selector. Deliberately accepts only the two
# positive literal spellings measured by the small-delta tranche: preserving
# the original PLUS/MINUS opcode avoids changing overload semantics by
# normalizing subtraction into addition of a negative value.
-> bigint_small_mut_magnitude(node)
  if env("TUNGSTEN_BIGINT_SMALL_MUT") == "0"
    return nil
  if node == nil || !is_ast_node?(node) || ast_kind(node) != :int
    return nil
  magnitude = node.value
  if magnitude == 1 || magnitude == 2
    return magnitude.to_s()
  nil

# The operation of `target op= value`, at the assignment's place.
-> compound_assign_operation(node)
  operation = Tungsten:AST:BinaryOp.new(node.target, node.op, node.value)
  loc = ast_get(node, :loc)
  operation.loc = loc if loc != nil && loc != 0
  operation

-> lower_compound_assign(ctx, node)
  # Desugar: x += val  →  x = x op val
  target = node.target
  wfn = ctx[:func]

  # Tag facts: compound writes void entry-condition facts the
  # same way lower_assign_expr's plain writes do.
  if ctx[:tag_facts] != nil && target != nil && is_ast_node?(target) && ast_kind(target) == :var
    ctx[:tag_facts][target.name] = nil

  # Method/index compound assignment must dispatch through the setter while
  # preserving the target's original arguments:
  #
  #   values[i] += rhs  →  values.[]=(i, values[i] + rhs)
  #
  # Treating a call target like a local variable creates a slot named `[]`
  # and reads it before initialization.  Keeping the getter in the synthetic
  # binary expression also lets typed-array lowering recognize its existing
  # single-load compound-op fast path, so receiver and index are evaluated
  # once for that path.
  if ast_kind(target) == :call && target.receiver != nil
    setter_args = []
    ai = 0
    while ai < target.args.size()
      setter_args.push(target.args[ai])
      ai += 1
    setter_args.push(compound_assign_operation(node))
    setter_call = Tungsten:AST:Call.new(target.receiver, target.name + "=", setter_args, nil)
    setter_call.loc = ast_get(target, :loc)
    return lower_method_call(ctx, setter_call)

  if ast_kind(target) == :view_field_var
    result = lower_binary_op(ctx, compound_assign_operation(node))
    return lower_view_field_var_set(ctx, target, result)

  name = target.name
  # A compound rebind invalidates range stashes exactly like a plain assign
  # (the var itself, and any recorded range whose bounds read it).
  range_binding_invalidate(ctx, name)

  # Sum-chunking: a qualifying accumulator's `r ±= e` feeds the raw
  # partial (see lower_while_sum_chunked).
  if ctx[:sum_chunk] != nil && name == ctx[:sum_chunk][:var] && node.op in (:PLUS :MINUS)
    return lower_sum_chunk_step(ctx, node.op, node.value)

  # Ivar compound assignment: @name += val → @name = @name op val
  if ast_kind(target) == :ivar
    cur_tv = lower_ivar(ctx, target)
    cur = ensure_i64_value(wfn, cur_tv)
    rhs = lower_expression(ctx, node.value)
    rhs_reg = ensure_i64_value(wfn, rhs)
    op = node.op
    rt_op = lowering_op_map[op]
    if rt_op != nil
      result = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [cur, rhs_reg], nil, nil, rt_op, nil, nil, result)
      return lower_ivar_set_expr(ctx, target.name, typed_value(:i64, result))
    return typed_value(:i64, cur)

  # Class variable compound assignment: @@name += val
  if ast_kind(target) == :cvar
    cur_tv = lower_cvar(ctx, target)
    cur = ensure_i64_value(wfn, cur_tv)
    rhs = lower_expression(ctx, node.value)
    rhs_reg = ensure_i64_value(wfn, rhs)
    op = node.op
    rt_op = lowering_op_map[op]
    if rt_op != nil
      result = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [cur, rhs_reg], nil, nil, rt_op, nil, nil, result)
      return lower_cvar_set(ctx, target, typed_value(:i64, result))
    return typed_value(:i64, cur)

  # Global variable compound assignment: $name += val → $name = $name op val.
  # Always the generic boxed path (lower_gvar/lower_gvar_set), regardless
  # of which function/method body this is in — see lower_gvar's doc
  # comment.
  if ast_kind(target) == :gvar
    cur_tv = lower_gvar(ctx, target)
    cur = ensure_i64_value(wfn, cur_tv)
    rhs = lower_expression(ctx, node.value)
    rhs_reg = ensure_i64_value(wfn, rhs)
    op = node.op
    rt_op = lowering_op_map[op]
    if rt_op != nil
      result = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [cur, rhs_reg], nil, nil, rt_op, nil, nil, result)
      return lower_gvar_set(ctx, target.name, typed_value(:i64, result))
    return typed_value(:i64, cur)

  # Fast path: unboxed loop variable — operate on raw i64 directly.
  #
  # As of 2026-04-15: +/-/* now emit native add_i64/sub_i64/
  # mul_i64 directly, NOT through the w_add/w_sub/w_mul runtime helpers.
  # Silent-wrap overflow semantics per the plan decision — the old path
  # boxed both operands, called the runtime for bigint-promotion on
  # i48 overflow, then unboxed. That's ~5-10x slower than native and
  # was the primary thing keeping hot-loop integer arithmetic slow.
  #
  # Users who explicitly want bigint promotion can annotate with ## int
  # which routes through the boxed path instead of this fast path.
  if ctx[:unboxed_vars] != nil && ctx[:unboxed_vars][name] != nil
    raw_slot = ctx[:unboxed_vars][name]
    cur_raw = next_temp(wfn)
    emit_wire_load_i64(wfn, raw_slot, cur_raw)

    rhs = lower_expression(ctx, node.value)
    rhs_raw = ensure_raw_int(wfn, rhs)

    op = node.op
    int_op = lowering_int_op_map[op]

    # All inline int ops (+/-/*, div, mod, bitwise) use native LLVM i64
    # arithmetic. No runtime fallback, no overflow guard. Return as
    # :raw_i64 so boundary-crossing boxing goes through w_int (which
    # correctly handles values outside the 48-bit nanbox range). If we
    # returned :raw_int here, a sum like 0..99999999 → 4999999950000000
    # would be truncated to 48 bits at the return site and produce
    # garbage. :raw_i64 is the safe, correct shape.
    if int_op != nil
      result_raw = next_temp(wfn)
      emit_int_binop(ctx, node, node.value, int_op, cur_raw, rhs_raw, result_raw)
      emit_wire_store_i64(wfn, raw_slot, result_raw)
      return typed_value(:raw_i64, result_raw)

    # Fallback: rebox, use runtime, unbox result
    cur_boxed_tv = nanbox_int_emit(wfn, cur_raw)
    rhs_reg = ensure_i64_value(wfn, rhs)
    rt_op = lowering_op_map[op]
    if rt_op != nil
      result = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [cur_boxed_tv[:value], rhs_reg], nil, nil, rt_op, nil, nil, result)
      result_raw = nanunbox_int_emit(wfn, result)
      emit_wire_store_i64(wfn, raw_slot, result_raw)
      return typed_value(:i64, result)
    return cur_boxed_tv

  if is_raw_int_storage_type(ctx[:var_types][name])
    machine_type = ctx[:var_types][name]
    ptr = ensure_var_slot(wfn, name, machine_slot_type(machine_type))
    cur_raw = next_temp(wfn)
    emit_machine_load(wfn, machine_type, ptr, cur_raw)

    rhs_raw = lower_machine_int_expression(ctx, node.value, machine_type)

    op = node.op
    int_op = machine_int_op(machine_type, op)
    rt_op = lowering_op_map[op]

    if int_op != nil
      result_raw = next_temp(wfn)
      emit_int_binop(ctx, node, node.value, int_op, cur_raw, rhs_raw, result_raw)
      emit_machine_store(wfn, machine_type, ptr, result_raw)
      return typed_value(raw_machine_value_type(machine_type), result_raw)

    cur_boxed = ensure_i64_value(wfn, typed_value(raw_machine_value_type(machine_type), cur_raw))
    rhs = lower_expression(ctx, node.value)
    rhs_reg = ensure_i64_value(wfn, rhs)
    if rt_op != nil
      result = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [cur_boxed, rhs_reg], nil, nil, rt_op, nil, nil, result)
      result_raw = ensure_raw_machine_int(wfn, typed_value(:i64, result), machine_type, machine_type)
      emit_machine_store(wfn, machine_type, ptr, result_raw)
      return typed_value(raw_machine_value_type(machine_type), result_raw)
    emit_machine_store(wfn, machine_type, ptr, rhs_raw)
    return typed_value(raw_machine_value_type(machine_type), rhs_raw)

  if is_machine_float_type(ctx[:var_types][name])
    float_type = ctx[:var_types][name]
    ptr = ensure_var_slot(wfn, name, float_slot_type(float_type))
    cur_raw = next_temp(wfn)
    emit_float_load(wfn, float_type, ptr, cur_raw)

    rhs = lower_expression(ctx, node.value)
    # A Decimal RHS (bare `3.5` parses as a Decimal, so `f64var += 3.5`) is
    # coerced to a real double here by ensure_raw_f64 → w_num_to_f64; a bitcast-
    # unbox would produce garbage (see ensure_raw_f64's fallback comment).
    rhs_raw = nil
    if float_type in (:f32 :raw_f32)
      rhs_raw = ensure_raw_f32(wfn, rhs)
    else
      rhs_raw = ensure_raw_f64(wfn, rhs)

    op = node.op
    float_op = lowering_float_op_map[op]
    rt_op = lowering_op_map[op]

    if float_op != nil
      lhs64 = cur_raw
      rhs64 = rhs_raw
      if float_type in (:f32 :raw_f32)
        lhs64 = next_temp(wfn)
        rhs64_wide = next_temp(wfn)
        emit_wire_fpext_f32_f64(wfn, lhs64, cur_raw)
        emit_wire_fpext_f32_f64(wfn, rhs64_wide, rhs_raw)
        rhs64 = rhs64_wide
      result_raw = next_temp(wfn)
      emit_wire_float_binop(wfn, float_op, nil, lhs64, rhs64, result_raw)
      store_raw = result_raw
      if float_type in (:f32 :raw_f32)
        store_raw = next_temp(wfn)
        emit_wire_fptrunc_f64_f32(wfn, store_raw, result_raw)
        emit_wire_store_float(wfn, ptr, store_raw)
        return typed_value(:raw_f32, store_raw)
      emit_wire_store_double(wfn, ptr, store_raw)
      return typed_value(:raw_f64, store_raw)

    cur_boxed = ensure_i64_value(wfn, typed_value(raw_float_value_type(float_type), cur_raw))
    rhs_reg = ensure_i64_value(wfn, rhs)
    if rt_op != nil
      result = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [cur_boxed, rhs_reg], nil, nil, rt_op, nil, nil, result)
      result_raw = nil
      if float_type in (:f32 :raw_f32)
        result_raw = ensure_raw_f32(wfn, typed_value(:i64, result))
        emit_wire_store_float(wfn, ptr, result_raw)
        return typed_value(:raw_f32, result_raw)
      result_raw = ensure_raw_f64(wfn, typed_value(:i64, result))
      emit_wire_store_double(wfn, ptr, result_raw)
      return typed_value(:raw_f64, result_raw)
    emit_float_store(wfn, float_type, ptr, rhs_raw)
    return typed_value(raw_float_value_type(float_type), rhs_raw)

  # Read current value: check binding first, then var slot
  binding = ctx[:bindings][name]
  if binding != nil
    cur = binding
    ptr = nil
  else
    ptr = ensure_var_slot(wfn, name)
    cur = next_temp(wfn)
    emit_wire_load_i64(wfn, ptr, cur)

  # A proven-dead boxed accumulator does not need to materialize the
  # intermediate product in `r += x * word` / `r -= x * word`.  The runtime
  # entry validates the dynamic integer/one-limb/capacity shape and otherwise
  # performs the original two operators, so this remains fail-closed.
  if ctx[:mut_accumulators] != nil && ctx[:mut_accumulators][name] == true
    linear_shape = bigint_linear_word_shape(node.value, node.op)
    if linear_shape != nil
      return lower_bigint_linear_word_mut(
        ctx, name, cur, ptr, linear_shape, node.op == :MINUS)

  # A literal power-of-two modulus carries its complete arithmetic context in
  # the syntax. Avoid materializing `1 << k` and route BigInt `%=` directly to
  # the low-limb truncation entry — and `/=` to the truncated magnitude-shift
  # entry (w_bigint_div_pow2, NOT `>>`: shifts floor negatives, `/`
  # truncates). Only the liveness-proved form may consume the receiver;
  # ordinary compound assignment keeps the immutable entries.
  pow2_bits = node.op in (:PERCENT :SLASH) ? bigint_pow2_modulus_bits(node.value) : nil
  pow2_env_on = node.op == :PERCENT ? env("TUNGSTEN_BIGINT_MOD_POW2") != "0" : env("TUNGSTEN_BIGINT_DIV_POW2") != "0"
  if pow2_bits != nil && pow2_env_on && ctx[:var_types][name] == :bigint
    bits_tv = typed_value(:raw_int, pow2_bits.to_s())
    bits_reg = ensure_i64_value(wfn, bits_tv)
    can_mutate = ctx[:mut_accumulators] != nil && ctx[:mut_accumulators][name] == true
    rt_name = nil
    if node.op == :PERCENT
      rt_name = can_mutate ? "w_bigint_mod_pow2_mut" : "w_bigint_mod_pow2"
    else
      rt_name = can_mutate ? "w_bigint_div_pow2_mut" : "w_bigint_div_pow2"
    rt_cc = can_mutate ? "preserve_mostcc" : nil
    result_temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [cur, bits_reg], rt_cc, nil, rt_name, nil, nil, result_temp)
    if ptr != nil
      emit_wire_store_i64(wfn, ptr, result_temp)
    else
      ctx[:bindings][name] = result_temp
    return typed_value(:i64, result_temp)

  # Evaluate RHS
  rhs = lower_expression(ctx, node.value)
  rhs_reg = ensure_i64_value(wfn, rhs)

  # Re-resolve the write-back target: lowering the RHS may have MATERIALIZED
  # bindings. Any :map / :calc (a fused pipeline), :or, :case, … calls
  # materialize_bindings, which spills every live binding into a var_slot and
  # clears ctx[:bindings]. The `ptr = nil` decision above is then stale —
  # storing the result into the now-cleared binding leaves the slot, which
  # every later read of this variable uses, still holding the pre-op value.
  # That silently DROPPED the compound assignment and desynchronized the
  # variable for the rest of the body: `t = 0` then `t += range/Σ(x)` returned
  # 0, and a following `t += 1` was lost too. `cur` stays valid either way —
  # materialize only copies binding registers into slots, and those registers
  # still dominate this point.
  if ptr == nil && ctx[:bindings][name] == nil
    ptr = ensure_var_slot(wfn, name)

  # Map compound op to binary op
  op = node.op
  int_op = lowering_int_op_map[op]
  rt_op = lowering_op_map[op]
  small_mut_magnitude = op in (:PLUS :MINUS) ? bigint_small_mut_magnitude(node.value) : nil
  self_square = op == :STAR && node.value != nil && is_ast_node?(node.value) && ast_kind(node.value) == :var && node.value.name == name

  # Check if both sides are int for inline op
  lt = ctx[:var_types][name]
  vt = infer_type(node.value, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)

  # Inside `Math.wrap -> ...` / `Math.trap -> ...`, compound assignment on a
  # boxed integer target must honor the lexical overflow mode just like an
  # explicit `x = x op val` binary op does.
  ovf_ca_mode = ctx[:overflow_mode]
  if ovf_ca_mode == :wrap && op in (:PLUS :MINUS :STAR) && int_op != nil && is_integer_like_type(lt) && is_integer_like_type(vt)
    cur_raw = ensure_raw_i64(wfn, typed_value(:i64, cur))
    rhs_raw = ensure_raw_i64(wfn, rhs)
    result_raw = next_temp(wfn)
    emit_wire_int_binop(wfn, int_op, cur_raw, rhs_raw, result_raw)
    result_tv = typed_value(:raw_i64, result_raw)
    boxed_reg = ensure_i64_value(wfn, result_tv)
    if ptr != nil
      emit_wire_store_i64(wfn, ptr, boxed_reg)
    else
      ctx[:bindings][name] = boxed_reg
    return result_tv
  if ovf_ca_mode == :trap && op in (:PLUS :MINUS :STAR) && is_integer_like_type(lt) && is_integer_like_type(vt)
    ca_block_id = lowering_next_block_id(ctx, 4)
    result_temp = next_temp(wfn)
    if op == :PLUS
      emit_wire_add_i48_guarded(wfn, ca_block_id, cur, rhs_reg, "w_add", result_temp, true)
    elsif op == :MINUS
      emit_wire_sub_i48_guarded(wfn, ca_block_id, cur, rhs_reg, "w_sub", result_temp, true)
    else
      emit_wire_mul_i48_guarded(wfn, ca_block_id, cur, rhs_reg, "w_mul", result_temp, true)
    if ptr != nil
      emit_wire_store_i64(wfn, ptr, result_temp)
    else
      ctx[:bindings][name] = result_temp
    return typed_value(:i64, result_temp)

  # For boxed integer compound assignment, use runtime calls because the
  # accumulator may already be a bigint and raw i48 operations would consume
  # pointer bits. Machine-declared i64/u64 variables take the earlier typed
  # path; this arm preserves arbitrary-precision promotion.
  if lt == :int && vt == :int && op in (:PLUS :MINUS :STAR :SLASH :PERCENT :AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT)
    rt_fb = nil
    if op == :PLUS
      rt_fb = "w_add"
    elsif op == :MINUS
      rt_fb = "w_sub"
    elsif op == :STAR
      rt_fb = "w_mul"
    elsif op == :SLASH
      rt_fb = "w_div"
    elsif op == :PERCENT
      rt_fb = "w_mod"
    elsif op == :AMPERSAND
      rt_fb = "__w_band_fast"
    elsif op == :PIPE
      rt_fb = "__w_bor_fast"
    elsif op == :CARET
      rt_fb = "__w_bxor_fast"
    elsif op == :LSHIFT
      rt_fb = "__w_shl_fast"
    elsif op == :RSHIFT
      rt_fb = "__w_shr_fast"
    # Mutate-if-unique (E4 stage 1): compound arithmetic on a proven-dead
    # accumulator takes the consumed seam; its guards fall back immutably.
    mut_cc = nil
    rt_rhs = rhs_reg
    if ctx[:mut_accumulators] != nil && ctx[:mut_accumulators][name] == true && op in (:PLUS :MINUS :STAR :SLASH :PERCENT :AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT)
      if self_square && env("TUNGSTEN_BIGINT_SQR_MUT") == "0"
        rt_fb = "w_mul"
      elsif op == :PERCENT
        rt_fb = env("TUNGSTEN_BIGINT_MOD_MUT") == "0" ? "w_mod" : "w_bigint_mod_mut"
      elsif op == :AMPERSAND && env("TUNGSTEN_BIGINT_BITWISE_MUT") != "0"
        rt_fb = "__w_bigint_and_mut_src"
      elsif op == :PIPE && env("TUNGSTEN_BIGINT_BITWISE_MUT") != "0"
        rt_fb = "__w_bigint_or_mut_src"
      elsif op == :CARET && env("TUNGSTEN_BIGINT_BITWISE_MUT") != "0"
        rt_fb = "__w_bigint_xor_mut_src"
      elsif op == :LSHIFT && env("TUNGSTEN_BIGINT_SHIFT_MUT") != "0"
        rt_fb = "w_bigint_shl_mut"
      elsif op == :RSHIFT && env("TUNGSTEN_BIGINT_SHIFT_MUT") != "0"
        rt_fb = "w_bigint_shr_mut"
      elsif op in (:AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT)
        # Benchmark control: retain the immutable fast wrapper.
        nil
      else
        rt_fb = op == :PLUS ? "w_bigint_add_mut" : (op == :MINUS ? "w_bigint_sub_mut" : (op == :STAR ? "w_bigint_mul_mut" : "w_bigint_div_mut"))
      if small_mut_magnitude != nil && rt_fb in ("w_bigint_add_mut" "w_bigint_sub_mut")
        rt_fb = rt_fb == "w_bigint_add_mut" ? "w_bigint_add_small_mut" : "w_bigint_sub_small_mut"
        rt_rhs = small_mut_magnitude
      # must match the preserve_mostcc declaration/definition or the call is UB
      if rt_fb in ("w_bigint_add_mut" "w_bigint_sub_mut" "w_bigint_mul_mut" "w_bigint_div_mut" "w_bigint_mod_mut" "__w_bigint_and_mut_src" "__w_bigint_or_mut_src" "__w_bigint_xor_mut_src" "w_bigint_shl_mut" "w_bigint_shr_mut")
        mut_cc = "preserve_mostcc"
    result_temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [cur, rt_rhs], mut_cc, nil, rt_fb, nil, nil, result_temp)
    if ptr != nil
      emit_wire_store_i64(wfn, ptr, result_temp)
    else
      ctx[:bindings][name] = result_temp
    return typed_value(:i64, result_temp)

  if lt == :int && vt == :int && int_op != nil
    cur_raw = nanunbox_int_emit(wfn, cur)
    rhs_raw = nanunbox_int_emit(wfn, rhs_reg)
    result = next_temp(wfn)
    emit_int_binop(ctx, node, node.value, int_op, cur_raw, rhs_raw, result)
    boxed = nanbox_int_emit(wfn, result)
    boxed_reg = boxed[:value]
    if ptr != nil
      emit_wire_store_i64(wfn, ptr, boxed_reg)
    else
      ctx[:bindings][name] = boxed_reg
    return boxed

  # Float compound assign: inline fadd/fsub/fmul/fdiv
  float_op = lowering_float_op_map[op]
  if lt == :float && vt == :float && float_op != nil
    cur_raw = ensure_raw_f64(wfn, typed_value(:i64, cur))
    rhs_raw = ensure_raw_f64(wfn, rhs)
    result = next_temp(wfn)
    emit_wire_float_binop(wfn, float_op, nil, cur_raw, rhs_raw, result)
    boxed = typed_value(:raw_f64, result)
    boxed_reg = boxed[:value]
    if ptr != nil
      stored = ensure_i64_value(wfn, boxed)
      emit_wire_store_i64(wfn, ptr, stored)
    else
      ctx[:bindings][name] = boxed_reg
    return boxed

  # String self-append: s += "x" → w_str_append(s, "x")
  # Uses mutable in-place append (realloc) instead of rope allocation.
  # Only triggered when we know the LHS is a string — an unknown (nil) type
  # used to trigger this path, which wrongly promoted integer parameters
  # to string-append semantics and hung loops like `while n < 3; n += 1`.
  # The RHS must be provably text too: strict `+` means s += 3 is a
  # TypeError, so non-text and unknown RHS fall to the generic w_add,
  # which concatenates text and raises for everything else.
  if op == :PLUS && lt == :string && vt in (:string :char)
    result = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [cur, rhs_reg], nil, nil, "w_str_append", nil, nil, result)
    if ptr != nil
      emit_wire_store_i64(wfn, ptr, result)
    else
      ctx[:bindings][name] = result
    ctx[:var_types][name] = :string
    return typed_value(:i64, result)

  # Fallback: runtime call. Unknown-typed compound accumulators reach this
  # arm, so preserve their mutate-if-unique routing too.
  if rt_op != nil
    rt_call_conv = nil
    rt_rhs = rhs_reg
    if ctx[:mut_accumulators] != nil && ctx[:mut_accumulators][name] == true && op in (:PLUS :MINUS :STAR :SLASH :PERCENT :AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT)
      if self_square && env("TUNGSTEN_BIGINT_SQR_MUT") == "0"
        rt_op = "w_mul"
      elsif op == :PERCENT
        rt_op = env("TUNGSTEN_BIGINT_MOD_MUT") == "0" ? "w_mod" : "w_bigint_mod_mut"
      elsif op == :AMPERSAND && env("TUNGSTEN_BIGINT_BITWISE_MUT") != "0"
        rt_op = "__w_bigint_and_mut_src"
      elsif op == :PIPE && env("TUNGSTEN_BIGINT_BITWISE_MUT") != "0"
        rt_op = "__w_bigint_or_mut_src"
      elsif op == :CARET && env("TUNGSTEN_BIGINT_BITWISE_MUT") != "0"
        rt_op = "__w_bigint_xor_mut_src"
      elsif op == :LSHIFT && env("TUNGSTEN_BIGINT_SHIFT_MUT") != "0"
        rt_op = "w_bigint_shl_mut"
      elsif op == :RSHIFT && env("TUNGSTEN_BIGINT_SHIFT_MUT") != "0"
        rt_op = "w_bigint_shr_mut"
      elsif op in (:AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT)
        nil
      else
        rt_op = op == :PLUS ? "w_bigint_add_mut" : (op == :MINUS ? "w_bigint_sub_mut" : (op == :STAR ? "w_bigint_mul_mut" : "w_bigint_div_mut"))
      if small_mut_magnitude != nil && rt_op in ("w_bigint_add_mut" "w_bigint_sub_mut")
        rt_op = rt_op == "w_bigint_add_mut" ? "w_bigint_add_small_mut" : "w_bigint_sub_small_mut"
        rt_rhs = small_mut_magnitude
      if rt_op in ("w_bigint_add_mut" "w_bigint_sub_mut" "w_bigint_mul_mut" "w_bigint_div_mut" "w_bigint_mod_mut" "__w_bigint_and_mut_src" "__w_bigint_or_mut_src" "__w_bigint_xor_mut_src" "w_bigint_shl_mut" "w_bigint_shr_mut")
        rt_call_conv = "preserve_mostcc"
    result = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [cur, rt_rhs], rt_call_conv, nil, rt_op, nil, nil, result)
    if ptr != nil
      emit_wire_store_i64(wfn, ptr, result)
    else
      ctx[:bindings][name] = result
    return typed_value(:i64, result)

  # Unknown op — just store RHS
  if ptr != nil
    emit_wire_store_i64(wfn, ptr, rhs_reg)
  else
    ctx[:bindings][name] = rhs_reg
  typed_value(:i64, rhs_reg)

# -- Binary ops --

# Returns the bit-value (as a string for IR emission) if `n` is a sentinel
# literal — nil (W_NIL=0), false (W_FALSE=1), true (W_TRUE=2) — otherwise
# nil. Used by the eq/neq fast path to emit single-instruction checks
# instead of polymorphic w_eq/w_neq dispatch.
-> sentinel_value_of(n)
  if n == nil
    return nil
  if ast_kind(n) == :nil_lit
    return "0"
  if ast_kind(n) == :bool
    if n.value == true
      return "2"
    return "1"
  nil

# Return k for the exact compile-time modulus shape `1 << k`. Restricting
# the fold to a literal exponent keeps operator dispatch and evaluation order
# unchanged for every dynamic expression.
-> bigint_pow2_modulus_bits(n)
  if n == nil || !is_ast_node?(n) || ast_kind(n) != :binary_op || n.op != :LSHIFT
    return nil
  if n.left == nil || !is_ast_node?(n.left) || ast_kind(n.left) != :int || n.left.value != 1
    return nil
  if n.right == nil || !is_ast_node?(n.right) || ast_kind(n.right) != :int
    return nil
  bits = n.right.value
  if bits < 0 || bits > 140737488355327
    return nil
  bits

# A top-level literal constant (collect_top_level_static_types) named by a
# bare name that nothing in this function shadows (a slot, binding, typed
# local, parameter, function, or any assignment in the body), as a fresh
# literal node; otherwise nil. Top-level code keeps reading the global.
-> literal_const_node(ctx, nm, allow_wide = false)
  if ctx[:func][:name] == "main"
    return nil
  mod = ctx[:mod]
  fl = mod[:top_level_float_literals]
  il = mod[:top_level_int_literals]
  wl = mod[:top_level_wide_int_literals]
  isf = fl != nil && fl[nm] != nil
  isi = il != nil && il.has_key?(nm)
  isw = allow_wide && !isi && wl != nil && wl.has_key?(nm)
  if !isf && !isi && !isw
    return nil
  if pipe_ident_shadowed?(ctx, nm)
    return nil
  lac = ctx[:local_assignment_counts]
  if lac != nil && lac[nm] != nil
    return nil
  if isf
    return Tungsten:AST:Float.new(fl[nm].value.to_s())
  if isw
    return Tungsten:AST:Int.new(wl[nm])
  Tungsten:AST:Int.new(il[nm])

# Replace such names inside an arithmetic subtree (binary and unary
# operators, type ascriptions) with their literals before the subtree is
# typed, so `a[j] * KF` infers and lowers exactly like `a[j] * ~0.97`.
-> inline_literal_consts(ctx, node)
  if node == nil || !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  if k == :binary_op
    l = node.left
    r = node.right
    if l != nil && is_ast_node?(l) && ast_kind(l) == :var
      rl = literal_const_node(ctx, l.name, literal_const_machine_operand?(ctx, r))
      if rl != nil
        node.left = rl
    else
      inline_literal_consts(ctx, l)
    if r != nil && is_ast_node?(r) && ast_kind(r) == :var
      rr = literal_const_node(ctx, r.name, literal_const_machine_operand?(ctx, node.left))
      if rr != nil
        node.right = rr
    else
      inline_literal_consts(ctx, r)
  elsif k == :unary_op
    o = node.operand
    if o != nil && is_ast_node?(o) && ast_kind(o) == :var
      ro = literal_const_node(ctx, o.name)
      if ro != nil
        node.operand = ro
    else
      inline_literal_consts(ctx, o)
  elsif k == :type_ascription
    inline_literal_consts(ctx, node.expression)
  nil

# A wide (past-i48) literal constant folds only beside an operand typed as a
# machine int, where it lowers as an immediate. Beside a boxed operand the
# literal would be boxed into a fresh BigInt on every evaluation, while the
# global it replaces holds one shared box.
-> literal_const_machine_operand?(ctx, other)
  if other == nil || !is_ast_node?(other)
    return false
  t = infer_type(other, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  is_machine_int_type(canonical_machine_int_type(t))

# True when `nm` names a local slot, binding, typed var or function parameter.
-> local_name?(ctx, nm)
  if ctx[:func][:var_slots][nm] != nil || ctx[:bindings][nm] != nil || (ctx[:var_types] != nil && ctx[:var_types][nm] != nil)
    return true
  # A parameter of a callback whose body is lowered in place.
  if ctx[:callback_values] != nil && ctx[:callback_values][nm] != nil
    return true
  params = ctx[:func][:params]
  params != nil && params.include?(nm)

# True when `nm` is such a name or a known fn/call — i.e. the identifier
# refers to real code, not a unit name.
-> pipe_ident_shadowed?(ctx, nm)
  if local_name?(ctx, nm)
    return true
  if ctx[:mod][:known_calls][nm] != nil || ctx[:mod][:known_fn_param_counts][nm] != nil
    return true
  false

# Rebuild a bare unit spelling from the expression shape a compound or
# mixed-case conversion target parses to: `km/h` is a `/`-map, `J·s` a
# DOT_PRODUCT, `W/m²` a POW over a map, and a mixed-case name like `eV` or
# `mmHg` is a juxtaposition call `e(V)`. Leaves that name real locals or fns
# stay expressions; the caller validates the joined spelling against the unit
# registry. Mirrors interpreter.w interp_pipe_unit_spelling.
-> pipe_unit_spelling(ctx, rhs)
  if !is_ast_node?(rhs)
    return nil
  k = ast_kind(rhs)
  if k == :var || k == :class_ref
    nm = ast_get(rhs, :name)
    if nm == nil
      return nil
    if pipe_ident_shadowed?(ctx, nm)
      return nil
    return nm
  if k == :binary_op
    bop = rhs.op
    if bop == :SLASH || bop == :DOT_PRODUCT
      lsp = pipe_unit_spelling(ctx, rhs.left)
      if lsp == nil
        return nil
      rsp = pipe_unit_spelling(ctx, rhs.right)
      if rsp == nil
        return nil
      if bop == :SLASH
        return lsp + "/" + rsp
      return lsp + "·" + rsp
    if bop == :POW
      ex = rhs.right
      if is_ast_node?(ex) && ast_kind(ex) == :int
        lsp = pipe_unit_spelling(ctx, rhs.left)
        if lsp == nil
          return nil
        sup = unit_superscript_for_power(ast_get(ex, :value))
        if sup == nil
          return nil
        return lsp + sup
    return nil
  if k == :map
    src = ast_get(rhs, :source)
    fnode = ast_get(rhs, :func)
    if !is_ast_node?(src) || !is_ast_node?(fnode)
      return nil
    fname = nil
    fk = ast_kind(fnode)
    if fk == :call && fnode.receiver == nil
      fargs = fnode.args
      if fargs == nil || fargs.size() == 0
        fname = ast_get(fnode, :name)
    elsif fk == :var || fk == :class_ref
      fname = ast_get(fnode, :name)
    if fname == nil
      return nil
    if pipe_ident_shadowed?(ctx, fname)
      return nil
    lsp = pipe_unit_spelling(ctx, src)
    if lsp == nil
      return nil
    return lsp + "/" + fname
  if k == :call
    cname = ast_get(rhs, :name)
    if cname != nil && (ctx[:mod][:known_calls][cname] != nil || ctx[:mod][:known_fn_param_counts][cname] != nil)
      return nil
    jt = pipe_juxta_target(rhs)
    if jt == nil
      return nil
    if jt[:digits] >= 0
      return nil
    return jt[:name]
  nil

# `eV` lexes as ident + Constant and parses as the juxtaposition call `e(V)`;
# `mmHg` and `kWh` nest the same way, and rounding digits ride the innermost
# call — `eV(3)` is `e(V(3))`. Rejoin the pieces — the parts are lexer
# artifacts, not identifiers, so only the joined spelling is meaningful (and
# is registry-checked by the caller). Returns {name, digits}; digits is -1
# when absent. Mirrors interpreter.w interp_pipe_juxta_target.
-> pipe_juxta_target(rhs)
  if !is_ast_node?(rhs)
    return nil
  k = ast_kind(rhs)
  if k == :var || k == :class_ref
    nm = ast_get(rhs, :name)
    if nm == nil
      return nil
    return {name: nm, digits: 0 - 1}
  if k != :call
    return nil
  if rhs.receiver != nil
    return nil
  nm = ast_get(rhs, :name)
  if nm == nil
    return nil
  cargs = rhs.args
  if cargs == nil || cargs.size() != 1
    return nil
  if !is_ast_node?(cargs[0])
    return nil
  if ast_kind(cargs[0]) == :int
    return {name: nm, digits: ast_get(cargs[0], :value)}
  inner = pipe_juxta_target(cargs[0])
  if inner == nil
    return nil
  {name: nm + inner[:name], digits: inner[:digits]}

# Conversion-pipe target: `| lb`, `| lb(2)`, `| J`, or a quoted registry
# spelling such as `| "metric cup"`. Returns
# {name, digits} when the RHS is a quoted spelling or a bare known-unit name —
# a var, PascalCase class_ref, one-int-arg call, or a compound spelling that
# parsed as an expression shape (see pipe_unit_spelling). Anything a local/fn
# shadows lowers as ordinary bitwise-or / division instead; quoted spellings
# are always explicit.
-> pipe_unit_target(ctx, rhs)
  if !is_ast_node?(rhs)
    return nil
  name = nil
  digits = 0 - 1
  quoted = false
  k = ast_kind(rhs)
  if k == :string
    name = ast_get(rhs, :value)
    quoted = true
  elsif k == :var || k == :class_ref
    name = ast_get(rhs, :name)
  elsif k == :call && rhs.receiver == nil
    cargs = rhs.args
    if cargs != nil && cargs.size() == 1 && is_ast_node?(cargs[0]) && ast_kind(cargs[0]) == :int
      name = ast_get(rhs, :name)
      digits = ast_get(cargs[0], :value)
    else
      # `eV` / `mmHg` / `eV(3)`: mixed-case juxtaposition, digits riding the
      # innermost call. A name that resolves to real code stays a call.
      cname = ast_get(rhs, :name)
      if cname == nil || (ctx[:mod][:known_calls][cname] == nil && ctx[:mod][:known_fn_param_counts][cname] == nil)
        jt = pipe_juxta_target(rhs)
        if jt != nil
          name = jt[:name]
          digits = jt[:digits]
  elsif k == :map
    # `km/h` lexes as a `/`-map: source `km`, func the bare call `h`; the
    # rounding form `km/h(2)` carries one int arg on the func call. Rebuild
    # the compound name and require the components to be unshadowed — else
    # `x | a/b` with a real variable a or b stays a division.
    src = ast_get(rhs, :source)
    fnode = ast_get(rhs, :func)
    if is_ast_node?(src) && is_ast_node?(fnode) && ast_kind(fnode) == :call && fnode.receiver == nil
      fargs = fnode.args
      fdigits = 0 - 1
      fok = fargs == nil || fargs.size() == 0
      if !fok && fargs.size() == 1 && is_ast_node?(fargs[0]) && ast_kind(fargs[0]) == :int
        fok = true
        fdigits = ast_get(fargs[0], :value)
      if fok
        sname = pipe_unit_spelling(ctx, src)
        fname = ast_get(fnode, :name)
        if sname != nil && fname != nil && !pipe_ident_shadowed?(ctx, fname)
          name = sname + "/" + fname
          digits = fdigits
  if name == nil
    name = pipe_unit_spelling(ctx, rhs)
  if name == nil
    return nil
  if !known_unit_name?(name)
    return nil
  if !quoted && pipe_ident_shadowed?(ctx, name)
    return nil
  {name: name, digits: digits}

# Range#/ (step): `(a..b) / n` → an Array of a, a+n, a+2n, ... while < b
# (or <= b for an inclusive range). Bounds aren't known at compile time in
# general (e.g. `pass.prev..100`), so this desugars to real statements —
# an empty array, a counter, and a while-loop — lowered through the normal
# statement pipeline rather than hand-emitted IR.
# `range.step(n)` (block_node == nil) is parsed identically to any other
# no-block call, so a trailing arrow-block instead attaches directly to
# `step` itself — `step` is on the block-taking exclusion list in
# method_takes_no_block? (types.w), same as Ruby's Numeric#step. Honor
# that: with a block, dispatch it per stepped value (like .each); without
# one, return the materialized array.
-> lower_range_step(ctx, range_node, step_node, block_node = nil)
  uid = lowering_next_block_id(ctx, 1)
  arr_name = "__step_arr_" + uid.to_s()
  i_name = "__step_i_" + uid.to_s()
  lim_name = "__step_lim_" + uid.to_s()

  lower_statement(ctx, Tungsten:AST:Assign.new(Tungsten:AST:Var.new(arr_name), Tungsten:AST:Array.new([])))
  lower_statement(ctx, Tungsten:AST:Assign.new(Tungsten:AST:Var.new(i_name), range_node.from))

  limit_expr = range_node.to
  if range_node.exclusive != true
    limit_expr = Tungsten:AST:BinaryOp.new(range_node.to, :PLUS, Tungsten:AST:Int.new(1))
  lower_statement(ctx, Tungsten:AST:Assign.new(Tungsten:AST:Var.new(lim_name), limit_expr))

  cond = Tungsten:AST:BinaryOp.new(Tungsten:AST:Var.new(i_name), :LT, Tungsten:AST:Var.new(lim_name))
  push_call = Tungsten:AST:Call.new(Tungsten:AST:Var.new(arr_name), "push", [Tungsten:AST:Var.new(i_name)])
  if ast_kind(step_node) != :int || step_node.value <= 0
    # Any other step is evaluated once, and must move the counter on.
    n_name = "__step_n_" + uid.to_s()
    lower_statement(ctx, Tungsten:AST:Assign.new(Tungsten:AST:Var.new(n_name), step_node))
    step_node = Tungsten:AST:Var.new(n_name)
    stuck = Tungsten:AST:BinaryOp.new(step_node, :LTE, Tungsten:AST:Int.new(0))
    lower_statement(ctx, Tungsten:AST:If.new(stuck, [Tungsten:AST:Raise.new(Tungsten:AST:String.new("range step must be positive"))], [], nil))
  incr = Tungsten:AST:CompoundAssign.new(Tungsten:AST:Var.new(i_name), :PLUS, step_node)
  lower_statement(ctx, Tungsten:AST:While.new(cond, [push_call, incr]))

  if block_node != nil
    lower_statement(ctx, Tungsten:AST:Call.new(Tungsten:AST:Var.new(arr_name), "each", [], block_node))
    return typed_value(:i64, w_nil.to_s())

  lower_expression(ctx, Tungsten:AST:Var.new(arr_name))

# -- Tag-guard folding (with the assert lever) --
#
# Known-bits abstract evaluation of NaN-box tag expressions. The only
# base fact is `wvalue_bits(X)` where X carries a :structural tag fact
# (from infer_tag): a :top_tag entry fixes bits 48..63 and nothing
# else — bit 0 (the sign overlay) stays a runtime value, so sign reads
# never fold. The guard idioms in core sources are
# `(bits >> 48) & 0xFFFF` and `bits & TAG_MASK` against a tag constant;
# RSHIFT, AND and integer literals are the whole expression language,
# evaluated through a {known-mask, bits} lattice with bits normalized to
# known positions. `fact` marks that a tag fact fed the value — the
# engagement condition, so plain integer compares lower exactly as
# before (no drive-by constant folding, no byte drift off the fact path).
-> tag_known_bits(ctx, node)
  if node == nil || !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  if k == :int
    return {known: 0 - 1, bits: node.value, fact: false}
  # Negative literals parse as unary MINUS over an int; a fully-known
  # operand negates to a fully-known constant (mask-compare guards spell
  # TAG_MASK/BIGINT_TAG as signed literals).
  if k == :unary_op && node.op == :MINUS
    uk = tag_known_bits(ctx, node.operand)
    if uk != nil && uk[:known] == 0 - 1
      return {known: 0 - 1, bits: 0 - uk[:bits], fact: uk[:fact]}
    return nil
  if k == :var || k == :gvar
    # `$value` is the receiver's own 64-bit content (parsed as a GVar in
    # expression position, a Var in others; lower_gvar/lower_var both
    # expose it raw for any class) — exactly wvalue_bits(self), so it
    # carries the same __self fact.
    if node.name == "$value"
      facts = ctx[:tag_facts]
      if facts != nil
        f = facts["__self"]
        if f != nil && tag_fact_structural?(f)
          entry = f[:entry]
          if entry != nil && entry[:shape] == :top_tag
            m = entry[:mask].to_i
            return {known: m, bits: entry[:tag].to_i & m, fact: true}
      return nil
    # A single-assignment `## i64` top-level constant with a literal RHS
    # (mod[:top_level_const_values]) loads as its literal — resolve it so
    # named tag constants (`__W_BI_TAG`) fold exactly like immediates.
    cvals = ctx[:mod][:top_level_const_values]
    if cvals != nil
      cv = cvals[node.name]
      # Values outside the inline i48 payload live as BigInts in compiler
      # arithmetic (the tag constants themselves do) — both spellings of
      # integer are table-valid.
      if cv != nil && type(cv) in ("Int" "BigInt")
        return {known: 0 - 1, bits: cv, fact: false}
    return nil
  if k == :call && node.name == "wvalue_bits" && node.receiver == nil && node.args != nil && node.args.size() == 1
    f = infer_tag(node.args[0], ctx)
    if f != nil && tag_fact_structural?(f)
      entry = f[:entry]
      if entry != nil && entry[:shape] == :top_tag
        m = entry[:mask].to_i
        return {known: m, bits: entry[:tag].to_i & m, fact: true}
    return nil
  if k == :binary_op
    if node.op == :RSHIFT
      rk = tag_known_bits(ctx, node.right)
      if rk == nil || rk[:known] != 0 - 1 || rk[:bits] < 0 || rk[:bits] > 63
        return nil
      lk = tag_known_bits(ctx, node.left)
      if lk == nil
        return nil
      sh = rk[:bits]
      # Arithmetic shift of both fields: fill positions inherit bit 63's
      # known-ness and value; re-normalize bits to the known mask.
      known2 = lk[:known] >> sh
      return {known: known2, bits: (lk[:bits] >> sh) & known2, fact: lk[:fact]}
    if node.op == :AMPERSAND
      lk = tag_known_bits(ctx, node.left)
      rk = tag_known_bits(ctx, node.right)
      if lk == nil || rk == nil
        return nil
      allb = 0 - 1
      # Known where both are known, or where either side is a known zero.
      known2 = (lk[:known] & rk[:known]) | (lk[:known] & (lk[:bits] ^ allb)) | (rk[:known] & (rk[:bits] ^ allb))
      return {known: known2, bits: (lk[:bits] & rk[:bits]) & known2, fact: lk[:fact] || rk[:fact]}
  nil

# Decide an EQ/NEQ over tag bits: :true_const, :false_const, or nil
# (lower normally). A known-bit mismatch decides inequality even under
# partial knowledge; equality needs both sides fully known.
-> fold_tag_compare(ctx, node)
  if ctx[:tag_assert_skip] == true
    return nil
  lk = tag_known_bits(ctx, node.left)
  if lk == nil
    return nil
  rk = tag_known_bits(ctx, node.right)
  if rk == nil
    return nil
  if lk[:fact] == false && rk[:fact] == false
    return nil
  common = lk[:known] & rk[:known]
  differs = ((lk[:bits] ^ rk[:bits]) & common) != 0
  allb = 0 - 1
  eq_val = nil
  if differs
    eq_val = false
  elsif lk[:known] == allb && rk[:known] == allb
    eq_val = true
  if eq_val == nil
    return nil
  want = node.op == :EQ ? eq_val : !eq_val
  want ? :true_const : :false_const

# Operator selector spelling for the class-method registry keys.
-> binary_op_selector_name(op)
  if op == :PLUS
    return "+"
  if op == :MINUS
    return "-"
  if op == :STAR
    return "*"
  if op == :SLASH
    return "/"
  if op == :PERCENT
    return "%"
  if op == :AMPERSAND
    return "&"
  if op == :PIPE
    return "|"
  if op == :CARET
    return "^"
  if op == :LSHIFT
    return "<<"
  if op == :RSHIFT
    return ">>"
  nil

# True when every registered definition of `Class#selector` comes from Core:
# a program reopen or overload would be reachable only through the source
# seam, so a direct C entry may replace the seam only when none exists.
-> core_operator_untouched?(mod, class_name, selector)
  if selector == nil
    return false
  cache = mod[:core_operator_untouched_cache]
  if cache == nil
    cache = {}
    mod[:core_operator_untouched_cache] = cache
  key = class_name + "#" + selector
  cached = cache[key]
  if cached != nil
    return cached
  prefix = class_name + "." + selector + "/"
  untouched = true
  asts = mod[:class_method_asts]
  if asts != nil
    asts.keys().each -> (k)
      if k.starts_with?(prefix)
        if !definition_from_core?(asts[k]) && ast_get(asts[k], :overload_dispatcher) != true
          untouched = false
  cache[key] = untouched
  untouched

# Recognize only pure, nonnegative literal factorials. The inline bound keeps
# the parser's value identical in the bootstrap VM and self-hosted compiler;
# larger decimal literals can already have wrapped in node.value.
-> factorial_literal_bound(node)
  if node == nil || !is_ast_node?(node) || ast_kind(node) != :call
    return nil
  if node.name != "factorial" || node.block != nil || (node.args != nil && node.args.size() != 0)
    return nil
  recv = node.receiver
  if recv == nil || !is_ast_node?(recv) || ast_kind(recv) != :int
    return nil
  if int_literal_exceeds_i64?(recv) || recv.value < 0 || recv.value > 140737488355327
    return nil
  recv.value

# Cancellation assumes the Core implementations all the way through numeric
# comparison/arithmetic and Range's Enumerable machinery. Conservatively
# disable it for any user method on those classes, including inherited and
# overloaded entries. Cache per module, just like core_operator_untouched?.
-> factorial_quotient_core_untouched?(mod)
  cached = mod[:factorial_quotient_core_untouched]
  if cached != nil
    return cached
  asts = mod[:class_method_asts]
  if asts == nil || asts["Int.factorial/0"] == nil || !definition_from_core?(asts["Int.factorial/0"])
    return false
  classes = ["BigInt", "Int", "Integer", "Real", "Number", "Object", "Range", "Enumerable"]
  keys = asts.keys()
  ki = 0
  while ki < keys.size()
    key = keys[ki]
    # Generated overload gates have no source path. Their cloned source
    # workers are separate entries below and must all pass the Core check.
    if !definition_from_core?(asts[key]) && ast_get(asts[key], :overload_dispatcher) != true
      ci = 0
      while ci < classes.size()
        if key.starts_with?(classes[ci] + ".")
          mod[:factorial_quotient_core_untouched] = false
          return false
        ci += 1
    ki += 1
  mod[:factorial_quotient_core_untouched] = true
  true

# n! / m! cancels to the product of m+1..n before either factorial is
# evaluated. Emit a reduce so its boxed accumulator retains exact BigInt
# promotion; expanding a tree of literal multiplications would infer machine
# arithmetic and wrap. Runtime work depends on the surviving interval and
# code size stays bounded. Variables and reversed quotients stay ordinary
# calls, preserving evaluation, errors, and integer division semantics.
-> cancel_literal_factorial_quotient(ctx, node)
  if node.op != :SLASH || ctx[:overflow_mode] != nil
    return nil
  n = factorial_literal_bound(node.left)
  m = factorial_literal_bound(node.right)
  if n == nil || m == nil || (n < m && m > 1)
    return nil
  if !factorial_quotient_core_untouched?(ctx[:mod])
    return nil
  if n == m || n <= 1
    return Tungsten:AST:Int.new(1)
  first = m + 1
  if first < 2
    first = 2
  if first == n
    return Tungsten:AST:Int.new(n)
  bounds = Tungsten:AST:Range.new(Tungsten:AST:Int.new(first), Tungsten:AST:Int.new(n), false)
  product = Tungsten:AST:BinaryOp.new(Tungsten:AST:Var.new("__factorial_acc"), :STAR, Tungsten:AST:Var.new("__factorial_item"))
  block = Tungsten:AST:Block.new(["__factorial_acc", "__factorial_item"], [product])
  Tungsten:AST:Call.new(bounds, "reduce", [Tungsten:AST:Int.new(1)], block)

# Both operands have already passed their heap tag checks. One mask
# suffices to rule out a sign overlay on either payload.
-> emit_bigint_no_sign_overlays(wfn, lhs, rhs)
  pair = next_temp(wfn)
  emit_wire_or_i64(wfn, lhs, rhs, pair)
  sign = next_temp(wfn)
  emit_wire_and_i64(wfn, pair, "1", sign)
  clear = next_temp(wfn)
  emit_wire_icmp_i64(wfn, sign, "eq", "0", clear)
  clear

-> lower_binary_op(ctx, node)
  wfn = ctx[:func]
  op = node.op
  inline_literal_consts(ctx, node)

  cancelled = cancel_literal_factorial_quotient(ctx, node)
  if cancelled != nil
    return lower_expression(ctx, cancelled)

  # `add/2` — a method reference: a bare source-function name over an
  # integer literal denotes the function as a closure of that arity
  # (`->(a, b) add(a, b)`), the value form of the `-> add/2` declaration
  # spelling. Only a name that is NOT a local variable and IS a known
  # source function qualifies, so `x/2` on a variable stays a division.
  # The arity must be one the definition accepts (E_LOWER_ARITY otherwise).
  if op == :SLASH && node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :var && node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int
    ref_name = node.left.name
    ref_def = ctx[:mod][:known_fn_defs][ref_name]
    ref_is_local = local_name?(ctx, ref_name) || (ctx[:local_assignment_counts] != nil && ctx[:local_assignment_counts][ref_name] != nil)
    if ref_def != nil && !ref_is_local
      ref_arity = node.right.value
      check_static_call_arity(ctx, node, ref_def, "'" + ref_name + "/" + ref_arity.to_s() + "'", ref_arity)
      ref_params = []
      ref_args = []
      ri = 0
      while ri < ref_arity
        pname = "__mr" + (ri + 1).to_s()
        ref_params.push(pname)
        ref_args.push(Tungsten:AST:Var.new(pname))
        ri += 1
      ref_call = Tungsten:AST:Call.new(nil, ref_name, ref_args, nil)
      return lower_expression(ctx, Tungsten:AST:Block.new(ref_params, [ref_call]))

  # Tag-guard fold: a comparison over NaN-box tag bits decided by a
  # :structural fact folds to its constant. An undecided or fact-free
  # compare falls through unchanged — the nil path is the load-bearing
  # safe default.
  if op in (:EQ :NEQ)
    tfold = fold_tag_compare(ctx, node)
    if tfold != nil
      fold_rhs = tfold == :true_const ? "0" : "1"
      tconst = next_temp(wfn)
      emit_wire_icmp_i64(wfn, "0", "eq", fold_rhs, tconst)
      return typed_value(:i1, tconst)

  # Reject dimensionally impossible additions/subtractions while compiling
  # when both sides are statically known quantities. Dynamic and user-defined
  # unit expressions retain the existing runtime check.
  if op in (:PLUS :MINUS)
    qleft = static_quantity_signature(ctx, node.left)
    qright = static_quantity_signature(ctx, node.right)
    pbj = false
    if op == :PLUS && ast_kind(node.left) == :quantity && ast_kind(node.right) == :quantity
      lu = node.left.unit
      ru = node.right.unit
      one_each = node.left.number_str.replace("_", "") == "1" && node.right.number_str.replace("_", "") == "1"
      pbj = one_each && ((lu == "PB" && ru == "J") || (lu == "J" && ru == "PB"))
    if qleft != nil && qright != nil && !static_quantity_add_compatible?(qleft, qright) && !pbj
      raise compile_error_for_node(:E_LOWER_QUANTITY_DIMENSION, "cannot " + (op == :PLUS ? "add " : "subtract ") + static_quantity_unit(ctx, node.left) + " and " + static_quantity_unit(ctx, node.right) + " (dimension mismatch)", ctx[:source_path], node)

  # Assignment spelling of the same fused shape handled by compound
  # assignment above: `r = r +/- x * word`.  lower_assign_expr scopes the
  # marker to a fail-closed mutate-if-unique proof for this exact RHS.
  mut_name = ctx[:mut_accum_target]
  if mut_name != nil && op in (:PLUS :MINUS)
    if node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :var && node.left.name == mut_name
      linear_shape = bigint_linear_word_shape(node.right, op)
      if linear_shape != nil
        acc_tv = lower_expression(ctx, node.left)
        acc_reg = ensure_i64_value(wfn, acc_tv)
        result = emit_bigint_linear_word_mut(
          ctx, acc_reg, linear_shape, op == :MINUS)
        return typed_value(:i64, result)

  if op == :SLASH && ast_kind(node.left) == :range
    return lower_range_step(ctx, node.left, node.right)

  # Conversion pipe on quantities: `5 kg + 3 kg | lb(2)` — converts into the
  # named unit, optionally rounding. Syntactic: the RHS names a unit rather
  # than evaluating to a value.
  if op == :PIPE
    pu = pipe_unit_target(ctx, node.right)
    if pu != nil
      lhs_tv = lower_expression(ctx, node.left)
      lhs_reg = ensure_i64_value(wfn, lhs_tv)
      uname_tv = lower_string(ctx, Tungsten:AST:String.new(pu[:name]))
      uname_reg = ensure_i64_value(wfn, uname_tv)
      dig_tv = lower_expression(ctx, Tungsten:AST:Int.new(pu[:digits]))
      dig_reg = ensure_i64_value(wfn, dig_tv)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [lhs_reg, uname_reg, dig_reg], nil, nil, "w_quantity_pipe", nil, nil, temp)
      return typed_value(:i64, temp)

  # Dot-prefix elementwise operators — `lhs .+ rhs` etc. The
  # lexer guards whitespace at scan time so these never collide with
  # method-call dot syntax. Runtime helpers handle the float/int/w64
  # ebits split internally and broadcast scalar rhs. A future SIMD pass will
  # rewrite the float and 32-bit-integer paths to use NEON/AVX intrinsics.
  if op in (:DOT_PLUS :DOT_MINUS :DOT_STAR :DOT_SLASH :DOT_PIPE :DOT_AMP :DOT_CARET :DOT_LSHIFT :DOT_RSHIFT)
    # f64 elementwise trees fuse into a single loop (see try_fuse_
    # elementwise below); everything else keeps the runtime kernels.
    fused = try_fuse_elementwise(ctx, node)
    if fused != nil
      return fused
    lhs_tv = lower_expression(ctx, node.left)
    rhs_tv = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs_tv)
    rhs_reg = ensure_i64_value(wfn, rhs_tv)
    fn_name = "w_array_add_elem"
    if op == :DOT_MINUS
      fn_name = "w_array_sub_elem"
    elsif op == :DOT_STAR
      fn_name = "w_array_mul_elem"
    elsif op == :DOT_SLASH
      fn_name = "w_array_div_elem"
    elsif op == :DOT_PIPE
      fn_name = "w_array_bor_elem"
    elsif op == :DOT_AMP
      fn_name = "w_array_band_elem"
    elsif op == :DOT_CARET
      fn_name = "w_array_bxor_elem"
    elsif op == :DOT_LSHIFT
      fn_name = "w_array_shl_elem"
    elsif op == :DOT_RSHIFT
      fn_name = "w_array_shr_elem"
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, fn_name, nil, nil, temp)
    return typed_value(:i64, temp)

  if op == :MATCH
    if ast_kind(node.left) == :regex
      return lower_regex_match(ctx, Tungsten:AST:RegexMatch.new(node.left, node.right))
    if ast_kind(node.right) == :regex
      return lower_regex_match(ctx, Tungsten:AST:RegexMatch.new(node.right, node.left))
    return lower_expression(ctx, Tungsten:AST:Call.new(node.left, "=~", [node.right], nil))

  if op == :NMATCH
    m_expr = nil
    if ast_kind(node.left) == :regex
      m_expr = Tungsten:AST:RegexMatch.new(node.left, node.right)
    elsif ast_kind(node.right) == :regex
      m_expr = Tungsten:AST:RegexMatch.new(node.right, node.left)
    else
      m_expr = Tungsten:AST:Call.new(node.left, "=~", [node.right], nil)
    return lower_expression(ctx, Tungsten:AST:Not.new(m_expr))

  if op == :TRIPLE_EQ
    return lower_expression(ctx, Tungsten:AST:Call.new(node.left, "===", [node.right], nil))

  # Sentinel fast path: `x == nil|true|false` / `x != nil|true|false`
  # → inline icmp against the sentinel bit value. W_NIL=0, W_FALSE=1,
  # W_TRUE=2 are unique WValue bit patterns, so equality to any of them
  # is a single icmp — no polymorphic w_eq / w_neq dispatch.
  if op in (:EQ :NEQ)
    sentinel = nil
    lhs_is = sentinel_value_of(node.left)
    rhs_is = sentinel_value_of(node.right)
    if lhs_is != nil
      sentinel = lhs_is
      other = node.right
    elsif rhs_is != nil
      sentinel = rhs_is
      other = node.left
    if sentinel != nil
      other_val = lower_expression(ctx, other)
      other_reg = ensure_i64_value(wfn, other_val)
      pred = op == :EQ ? "eq" : "ne"
      temp = next_temp(wfn)
      emit_wire_icmp_i64(wfn, other_reg, pred, sentinel, temp)
      return typed_value(:i1, temp)

  # String/symbol-LITERAL fast path: `x == "when"` / `x != :sym` is three
  # inline instructions in the common case instead of a w_eq call. Sound by
  # the representation invariants (wvalue.h): modes 0-5 pack the content in
  # the box (length = mode, 0-5 bytes), while modes 6 and 7 both start at six
  # bytes. Only modes 0-5 are canonical by full bit pattern; mode-6 aliases
  # may differ in cached-length bits and mode 7 can equal slab content.
  # Everything else (mode-7 heap/rope strings, non-strings, user objects
  # with == overloads) falls to the runtime call, preserving dispatch. Only
  # literals that lowered to a compile-time constant qualify (>61-byte
  # literals and no-static-slab builds lower to calls and are skipped).
  if op in (:EQ :NEQ)
    slit = nil
    sother = nil
    if node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) in (:string :symbol)
      slit = node.left
      sother = node.right
    elsif node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) in (:string :symbol)
      slit = node.right
      sother = node.left
    if slit != nil
      s_val = slit.value.to_s()
      s_len = utf8_byte_length(s_val)
      if s_len <= 5 || (s_len <= 61 && ctx[:mod][:no_static_slab] != true)
        lit_tv = lower_expression(ctx, slit)
        lit_reg = ensure_i64_value(wfn, lit_tv)
        other_val = lower_expression(ctx, sother)
        other_reg = ensure_i64_value(wfn, other_val)
        sv = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [other_reg, lit_reg], nil, nil, "__w_streq_fast", nil, nil, sv)
        temp = next_temp(wfn)
        pred = op == :EQ ? "eq" : "ne"
        emit_wire_icmp_i64(wfn, sv, pred, w_true.to_s(), temp)
        return typed_value(:i1, temp)

  # Type-directed: if both sides are int, emit inline LLVM ops
  lt = infer_type(node.left, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  rt = infer_type(node.right, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)

  # Compile-time modular context: `big % (1 << k)` needs neither construction
  # of the modulus nor general division. Keep this type-directed so a
  # user-defined `%` method on an unknown/non-BigInt receiver still dispatches
  # normally. A proven-dead assignment may consume its receiver buffer.
  pow2_bits = op == :PERCENT ? bigint_pow2_modulus_bits(node.right) : nil
  if pow2_bits != nil && env("TUNGSTEN_BIGINT_MOD_POW2") != "0" && is_bigint_type(lt)
    lhs_tv = lower_expression(ctx, node.left)
    lhs_reg = ensure_i64_value(wfn, lhs_tv)
    bits_reg = ensure_i64_value(wfn, typed_value(:raw_int, pow2_bits.to_s()))
    can_mutate = ctx[:mut_accum_target] != nil && node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :var && node.left.name == ctx[:mut_accum_target]
    rt_name = can_mutate ? "w_bigint_mod_pow2_mut" : "w_bigint_mod_pow2"
    rt_cc = can_mutate ? "preserve_mostcc" : nil
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, bits_reg], rt_cc, nil, rt_name, nil, nil, temp)
    return typed_value(:i64, temp)

  # Compile-time power-of-two divisor: `big / (1 << k)` needs neither the
  # divisor's construction nor general division — truncated `/` on a
  # sign-magnitude value is exactly a magnitude shift with the dividend's
  # sign, which w_bigint_div_pow2 implements (deliberately NOT the `>>`
  # operator: arithmetic shift floors negatives, `/` truncates). Same
  # type-directed gate and mutate-if-unique consume rule as the `%` arm
  # above; the runtime entry's guarded fallback keeps stale facts on the
  # ordinary `/` dispatch.
  div_pow2_bits = op == :SLASH ? bigint_pow2_modulus_bits(node.right) : nil
  if div_pow2_bits != nil && env("TUNGSTEN_BIGINT_DIV_POW2") != "0" && is_bigint_type(lt)
    lhs_tv = lower_expression(ctx, node.left)
    lhs_reg = ensure_i64_value(wfn, lhs_tv)
    bits_reg = ensure_i64_value(wfn, typed_value(:raw_int, div_pow2_bits.to_s()))
    can_mutate = ctx[:mut_accum_target] != nil && node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :var && node.left.name == ctx[:mut_accum_target]
    rt_name = can_mutate ? "w_bigint_div_pow2_mut" : "w_bigint_div_pow2"
    rt_cc = can_mutate ? "preserve_mostcc" : nil
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, bits_reg], rt_cc, nil, rt_name, nil, nil, temp)
    return typed_value(:i64, temp)

  # O(1) zero/sign compares for statically-BigInt operands: any boxed
  # integer's sign lives entirely in the tag (inline payload sign) or the
  # header signed size composed with the tag-sign overlay, which the
  # __w_*0_big_fast helpers read directly (emitter
  # bigint_zero_cmp_fast_helper_ir). Non-integer shapes tail-call the
  # ordinary comparison inside the helper, so stale facts keep full
  # dispatch semantics. Only a literal-0 operand qualifies — any other
  # literal needs magnitude — and inline-int statics keep their existing
  # __w_*_fast route (this arm requires a :bigint side).
  if op in (:EQ :NEQ :LT :GT :LTE :GTE) && env("TUNGSTEN_BIGINT_CMP0") != "0"
    z_left = node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int && node.left.value == 0
    z_right = node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int && node.right.value == 0
    cmp0_operand = nil
    cmp0_zero = nil
    cmp0_op = op
    if z_right && !z_left && is_bigint_type(lt)
      cmp0_operand = node.left
      cmp0_zero = node.right
    elsif z_left && !z_right && is_bigint_type(rt)
      # Mirror the relation onto the non-literal side: `0 < x` is `x > 0`.
      cmp0_operand = node.right
      cmp0_zero = node.left
      if op == :LT
        cmp0_op = :GT
      elsif op == :GT
        cmp0_op = :LT
      elsif op == :LTE
        cmp0_op = :GTE
      elsif op == :GTE
        cmp0_op = :LTE
    if cmp0_operand != nil
      cmp0_helper = "__w_eq0_big_fast"
      if cmp0_op == :LT
        cmp0_helper = "__w_lt0_big_fast"
      elsif cmp0_op == :GT
        cmp0_helper = "__w_gt0_big_fast"
      elsif cmp0_op == :LTE
        cmp0_helper = "__w_lte0_big_fast"
      elsif cmp0_op == :GTE
        cmp0_helper = "__w_gte0_big_fast"
      cmp0_x_tv = lower_expression(ctx, cmp0_operand)
      cmp0_x_reg = ensure_i64_value(wfn, cmp0_x_tv)
      cmp0_z_tv = lower_expression(ctx, cmp0_zero)
      cmp0_z_reg = ensure_i64_value(wfn, cmp0_z_tv)
      cmp0_call = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [cmp0_x_reg, cmp0_z_reg], nil, nil, cmp0_helper, nil, nil, cmp0_call)
      cmp0_pred = cmp0_op == :NEQ ? "ne" : "eq"
      cmp0_res = next_temp(wfn)
      emit_wire_icmp_i64(wfn, cmp0_call, cmp0_pred, w_true.to_s(), cmp0_res)
      return typed_value(:i1, cmp0_res)

  # Var-var string == / != under a :string type fact on either side: route
  # through __w_streq2_fast — bits equal -> true, BOTH inline stringy
  # (tag 0xFFF9, mode 0-5) -> false, anything else (slab/heap, ropes,
  # stale facts, non-strings) -> w_eq. Semantics-preserving for every
  # value, so a stale/wrong fact only costs the two inline checks; the
  # fact just picks the sites where the fold PAYS (w_eq was the compiler
  # self-profile's #1 leaf at ~15%, dominated by canonical-key compares).
  # The literal arm above already took every site with a constant operand.
  if op in (:EQ :NEQ) && (lt == :string || rt == :string)
    lhs_tv2 = lower_expression(ctx, node.left)
    lhs_reg2 = ensure_i64_value(wfn, lhs_tv2)
    rhs_tv2 = lower_expression(ctx, node.right)
    rhs_reg2 = ensure_i64_value(wfn, rhs_tv2)
    sv2 = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg2, rhs_reg2], nil, nil, "__w_streq2_fast", nil, nil, sv2)
    temp2 = next_temp(wfn)
    pred2 = op == :EQ ? "eq" : "ne"
    emit_wire_icmp_i64(wfn, sv2, pred2, w_true.to_s(), temp2)
    return typed_value(:i1, temp2)

  # Unicode vector / matrix products. For known WArray-backed receivers,
  # lower straight to the float kernels. Otherwise preserve normal method
  # dispatch so user-defined `-> ·(other)` / `-> ×(other)` / `-> ⊙(other)`
  # / `-> ⊗(other)` methods still work.
  #
  # ·   DOT_PRODUCT   — inner product (vectors)
  # ×   CROSS_PRODUCT — cross product (Vec3)
  # ⊙   HADAMARD      — componentwise / element-wise product (Vec, Mat)
  # ⊗   KRONECKER     — Kronecker / tensor / outer product (Mat, Vec→Mat)
  if op in (:DOT_PRODUCT :CROSS_PRODUCT :HADAMARD :KRONECKER)
    lhs_tv = lower_expression(ctx, node.left)
    rhs_tv = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs_tv)
    rhs_reg = ensure_i64_value(wfn, rhs_tv)

    if op == :DOT_PRODUCT && lt in (:typed_array_i8 :typed_array_u8) && rt in (:typed_array_i8 :typed_array_u8)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_array_dot_i8", nil, nil, temp)
      return typed_value(:i64, temp)

    if op in (:DOT_PRODUCT :CROSS_PRODUCT) && (lt == :array || is_typed_array_type?(lt)) && (rt == :array || is_typed_array_type?(rt))
      fn_name = op == :DOT_PRODUCT ? "w_array_dot_float" : "w_array_cross_float"
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, fn_name, nil, nil, temp)
      return typed_value(:i64, temp)

    method_name = "·"
    if op == :CROSS_PRODUCT
      method_name = "×"
    if op == :HADAMARD
      method_name = "⊙"
    if op == :KRONECKER
      method_name = "⊗"
    method_name_tv = lower_string(ctx, Tungsten:AST:String.new(method_name))
    method_name_val = ensure_i64_value(wfn, method_name_tv)
    temp_args_val = next_temp(wfn)
    temp = next_temp(wfn)
    ic_id = ctx[:mod][:next_ic]
    ctx[:mod][:next_ic] = ic_id + 1
    wire_record_dynamic_method_call(wfn, method_name, 1)
    emit_wire_call_method_i64(wfn, [rhs_reg], nil, nil, nil, nil, ic_id, method_name_val, lhs_reg, nil, nil, node.col, node.line, temp, temp_args_val)
    return typed_value(:i64, temp)

  # StringBuffer#<<: static typed receiver dispatch. Avoids __w_shl_fast /
  # w_bit_shl and lets chained appends stay :string_buffer.
  if op == :LSHIFT && lt == :string_buffer && rt == :string
    lhs = lower_expression(ctx, node.left)
    rhs = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_strbuf_append", nil, nil, temp)
    return typed_value(:i64, temp)

  if op == :LSHIFT && lt == :string_buffer && core_operator_untouched?(ctx[:mod], "StringBuffer", "<<")
    lhs = lower_expression(ctx, node.left)
    rhs = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_strbuf_append_any", nil, nil, temp)
    return typed_value(:i64, temp)

  # Array#<<: in-place push returning the array itself.
  if op == :LSHIFT && lt == :array && core_operator_untouched?(ctx[:mod], "Array", "<<")
    lhs = lower_expression(ctx, node.left)
    rhs = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_array_push", nil, nil, temp)
    return typed_value(:i64, temp)

  # String#<< mutates at the language level. Runtime strings are immutable
  # WValues, so compile the common variable form as a rebinding append.
  if op == :LSHIFT && lt == :string && node.left != nil && ast_kind(node.left) == :var
    lhs = lower_expression(ctx, node.left)
    rhs = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_str_append", nil, nil, temp)
    return rebind_local_i64(ctx, node.left.name, temp, :string)

  # Unknown-receiver `x << str` (e.g. an untyped StringBuffer parameter):
  # RHS is statically :string so integer shift is impossible. Bypass
  # __w_shl_fast (dead int-tag IR + bogus int_temp_release) and w_to_s.
  if op == :LSHIFT && rt == :string && lt != :string && core_operator_untouched?(ctx[:mod], "StringBuffer", "<<") && core_operator_untouched?(ctx[:mod], "Array", "<<") && core_operator_untouched?(ctx[:mod], "String", "<<")
    lhs = lower_expression(ctx, node.left)
    rhs = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_fast_append_str", nil, nil, temp)
    return typed_value(:i64, temp)

  # String * Int: statically text × integer → direct w_string_repeat (the
  # runtime the `.repeat(n)` method route already uses). The generic path
  # (__w_mul_fast → w_mul) re-discovers stringiness per call and, being an
  # opaque call, hides the fresh heap string from the ownership pass —
  # `s = "x" * 200` in a loop leaked every iteration (1.1 GB at 2M).
  if op == :STAR && lt == :string && is_integer_like_type(rt)
    lhs = lower_expression(ctx, node.left)
    rhs = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_string_repeat", nil, nil, temp)
    return typed_value(:i64, temp)

  # String + String: both sides statically text → direct w_str_concat.
  # The generic path (__w_add_fast → w_add) re-discovers stringiness per
  # call and coerces the RHS through w_to_s; with both types known that
  # whole preamble is a no-op. Concat semantics (rope over 61 bytes,
  # canonical w_string_n below) are w_add's own string arm.
  if op == :PLUS && lt == :string && rt == :string
    r_int_recv = fused_int_to_s_receiver(node.right, ctx)
    if r_int_recv != nil
      lhs = lower_expression(ctx, node.left)
      lhs_reg = ensure_i64_value(wfn, lhs)
      lhs_last = last_emitted_instruction(wfn)
      own_lhs = 0
      if env("TUNGSTEN_FREE") != "0" && fresh_string_operand?(node.left, lhs_last, lhs_reg)
        own_lhs = 1
      int_tv = lower_expression(ctx, r_int_recv)
      temp = next_temp(wfn)
      if int_tv[:type] in (:raw_int :raw_i64)
        emit_wire_call_direct_i64(wfn, nil, [lhs_reg, int_tv[:value], own_lhs.to_s()], nil, nil, "w_str_concat_i64", nil, nil, temp)
      else
        int_reg = ensure_i64_value(wfn, int_tv)
        emit_wire_call_direct_i64(wfn, nil, [lhs_reg, int_reg, own_lhs.to_s()], nil, nil, "w_str_concat_int_wv", nil, nil, temp)
      return typed_value(:i64, temp)
    l_int_recv = fused_int_to_s_receiver(node.left, ctx)
    if l_int_recv != nil
      int_tv = lower_expression(ctx, l_int_recv)
      int_is_raw = int_tv[:type] in (:raw_int :raw_i64)
      int_arg = int_is_raw ? int_tv[:value] : ensure_i64_value(wfn, int_tv)
      rhs = lower_expression(ctx, node.right)
      rhs_reg = ensure_i64_value(wfn, rhs)
      rhs_last = last_emitted_instruction(wfn)
      own_rhs = 0
      if env("TUNGSTEN_FREE") != "0" && fresh_string_operand?(node.right, rhs_last, rhs_reg)
        own_rhs = 1
      temp = next_temp(wfn)
      cname = int_is_raw ? "w_i64_concat_str" : "w_int_wv_concat_str"
      emit_wire_call_direct_i64(wfn, nil, [int_arg, rhs_reg, own_rhs.to_s()], nil, nil, cname, nil, nil, temp)
      return typed_value(:i64, temp)
    lhs = lower_expression(ctx, node.left)
    lhs_reg = ensure_i64_value(wfn, lhs)
    lhs_last = last_emitted_instruction(wfn)
    rhs = lower_expression(ctx, node.right)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    # Owned operands: an operand that is syntactically anonymous (no name
    # can alias it) AND whose lowering's last emitted instruction is a
    # guaranteed-fresh string producer with that very temp is consumed by
    # this concat alone, so the concat may take ownership and release it —
    # the generalization of the w_int_to_s trick below to both sides and
    # every fresh producer. Past 61 bytes w_str_concat would build a rope
    # retaining both leaves (unfreeable); w_str_concat_own flattens instead.
    own_mask = 0
    if env("TUNGSTEN_FREE") != "0"
      if fresh_string_operand?(node.left, lhs_last, lhs_reg)
        own_mask += 1
      if fresh_string_operand?(node.right, last_emitted_instruction(wfn), rhs_reg)
        own_mask += 2
    if own_mask != 0
      emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg, own_mask.to_s()], nil, nil, "w_str_concat_own", nil, nil, temp)
      return typed_value(:i64, temp)
    cname = "w_str_concat"
    if env("TUNGSTEN_FREE") != "0" && node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :call
      li = last_emitted_instruction(wfn)
      if li != nil && wire_kind(li) == :call_direct_i64 && wire_get(li, :name) == "w_int_to_s" && wire_get(li, :temp) == rhs_reg
        cname = "w_str_concat_free_rhs"
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, cname, nil, nil, temp)
    return typed_value(:i64, temp)

  # One-sided String `+`: the pair cannot be two inline ints, so bypass
  # __w_add_fast (dead int-tag IR + bogus int_temp_release) and w_add's
  # 15-branch numeric waterfall. Preserves exact slow-path semantics for
  # Char/Rope/WObject#+/TypeError.
  if op == :PLUS && lt == :string && rt != :string && core_operator_untouched?(ctx[:mod], "String", "+")
    lhs = lower_expression(ctx, node.left)
    lhs_reg = ensure_i64_value(wfn, lhs)
    lhs_last = last_emitted_instruction(wfn)
    rhs = lower_expression(ctx, node.right)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    cname = "w_str_add_rhs"
    if env("TUNGSTEN_FREE") != "0" && fresh_string_operand?(node.left, lhs_last, lhs_reg)
      cname = "w_str_add_rhs_own"
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, cname, nil, nil, temp)
    return typed_value(:i64, temp)

  if op == :PLUS && lt != :string && rt == :string && core_operator_untouched?(ctx[:mod], "String", "+")
    lhs = lower_expression(ctx, node.left)
    rhs = lower_expression(ctx, node.right)
    lhs_reg = ensure_i64_value(wfn, lhs)
    rhs_reg = ensure_i64_value(wfn, rhs)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_str_add_lhs", nil, nil, temp)
    return typed_value(:i64, temp)

  # Untyped shift-left must keep arbitrary-precision semantics. Integer
  # literals infer :i64 and int-shaped locals ride raw slots, so the machine
  # and inline arms below would emit a bare `shl` that silently wraps past
  # 63 bits: `1 << 200` compiled to 0 while the interpreter promotes to
  # BigInt. A literal base folds when the shifted value provably fits the
  # inline i48 payload (mask idioms stay free); every other literal-based
  # shift routes to the boxed __w_shl_fast fallback, whose inline fast path
  # is itself a checked shl that promotes on overflow. A non-literal base
  # keeps the machine arm: a machine-typed operand chose wrap semantics.
  # The fold guard only accepts 0 <= lv < 2^47, where the stage-0 C VM's
  # wrapped i64 view of a literal agrees exactly with the self-hosted
  # BigInt view, so the fold decision cannot diverge between stages.
  shl_literal_base = op == :LSHIFT && node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int
  # A machine-typed amount (`1 << n`, n an i64 param) opts into the wrapping
  # machine shift, as infer_type's LSHIFT arm types it.
  if shl_literal_base && lowering_infer_maps[:typed_def] == true && node.left.format != :dec_big && !(node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int) && rt != :int && (is_machine_int64_type(rt) || is_small_int_type(rt) || rt in (:raw_int :raw_i64 :raw_u64))
    shl_literal_base = false
  lhs_machine_shift64 = !(node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int) && lt != nil && lt != :int && is_machine_int64_type(lt)
  if op == :LSHIFT && node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int && (node.right.value < 0 || node.right.value > (lhs_machine_shift64 ? 63 : 62))
    shl_literal_base = true
  if node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int && node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int
    lv = node.left.value
    rv = node.right.value
    if lv >= 0 && lv <= 140737488355327 && rv >= 0 && rv <= 140737488355327
      case op
      when :LSHIFT
        if rv <= 46 && lv <= (140737488355327 >> rv)
          return typed_value(:raw_int, (lv << rv).to_s())
      when :RSHIFT
        if rv <= 46
          return typed_value(:raw_int, (lv >> rv).to_s())
      when :AMP
        return typed_value(:raw_int, (lv & rv).to_s())
      when :PIPE
        return typed_value(:raw_int, (lv | rv).to_s())
      when :CARET
        return typed_value(:raw_int, (lv ^ rv).to_s())

  machine_type = machine_int_result_type(lt, rt)
  # `:int` is a BOXED integer that may have promoted to a heap BigInt at
  # runtime -- that is exactly what distinguishes `## int` from `## i64`. It
  # must never be unboxed as a raw i48: `shl 16 / ashr 16` on a BigInt WValue
  # sign-extends POINTER bits, and everything downstream then computes on the
  # pointer. A plain integer literal infers :i64, so `big + 1` satisfied
  # machine_int_result_type through the literal alone and took the raw path --
  # printing garbage for +, -, *, & and >>, and answering `==` wrong.
  # Suppressing the machine path drops these to the guarded i48 path
  # (tag-checked, with a w_add/w_sub/w_mul fallback) and to the boxed runtime
  # ops, both of which handle promotion correctly. This mirrors the
  # compound-assign path above, which already refuses the checked i48 ops for
  # `:int` operands for exactly this reason.
  promotable_int_operand = lt == :int || rt == :int
  if machine_type != nil && !promotable_int_operand && !shl_literal_base && is_integer_like_type(lt) && is_integer_like_type(rt)
    int_op = machine_int_op(machine_type, op)
    cmp_pred = machine_cmp_pred(machine_type, op)

    # In a `Math.promote` / `Math.trap` block, integer +/-/* must reach the
    # guarded i48 path below even when inference has classified operands as
    # machine ints. Plain integer literals infer as :i64, and default raw locals
    # are also stored as machine ints; letting them take this fast path would
    # silently wrap before the lexical mode can promote or trap. `Math.wrap`
    # and the default mode keep this native path unchanged.
    ovf_mode_mi = ctx[:overflow_mode]
    ovf_guard_machine = overflow_mode_guards_machine_int_arith?(ovf_mode_mi, op)

    if int_op != nil && !ovf_guard_machine
      lhs_raw = lower_machine_int_expression(ctx, node.left, machine_type)
      rhs_raw = lower_machine_int_expression(ctx, node.right, machine_type)
      temp = next_temp(wfn)
      emit_int_binop(ctx, node, node.right, int_op, lhs_raw, rhs_raw, temp)
      return typed_value(raw_machine_value_type(machine_type), temp)

    if cmp_pred != nil
      lhs_raw = lower_machine_int_expression(ctx, node.left, machine_type)
      rhs_raw = lower_machine_int_expression(ctx, node.right, machine_type)
      temp = next_temp(wfn)
      emit_machine_cmp(wfn, machine_type, lhs_raw, cmp_pred, rhs_raw, temp)
      return typed_value(:i1, temp)

  lhs_unboxed = node.left != nil && ast_kind(node.left) == :var && ctx[:unboxed_vars][node.left.name] != nil
  rhs_unboxed = node.right != nil && ast_kind(node.right) == :var && ctx[:unboxed_vars][node.right.name] != nil
  # Opt-in BigInt accumulator (`## big`): if either operand is a BigInt-typed
  # var, do NOT take the native-i64 unbox shortcut — `ensure_raw_int` would
  # truncate the boxed accumulator to 48/64 bits and silently wrap. Fall
  # through to the runtime fallback (w_add/w_mul), which boxes the other
  # (possibly unboxed loop-counter) operand and auto-promotes to BigInt.
  #
  # Same for an active `Math.promote` / `Math.trap` block: +/-/* must reach
  # the guarded path so overflow promotes (or traps) instead of natively
  # wrapping. This covers an outer unboxed loop-counter referenced inside the
  # block. `Math.wrap` and the default (nil) keep this native fast path.
  ovf_mode_bo = ctx[:overflow_mode]
  # In a promote/trap block an unboxed operand may hold a BigInt promoted by an
  # earlier +/-/*; the native shortcut would truncate it. Suppress the shortcut
  # for ALL arithmetic/bitwise int ops (not just +/-/*), so +/-/* reach the
  # guarded path and div/mod/bitwise fall through to the runtime fallback
  # (w_div/w_mod/w_bit_*), which dispatches BigInt-correctly.
  ovf_guard_arith = (ovf_mode_bo == :promote || ovf_mode_bo == :trap) && (lowering_int_op_map[op] != nil || lowering_cmp_op_map[op] != nil)
  # A float (or decimal) operand must NOT take this raw-int shortcut:
  # ensure_raw_int on a boxed float nanunbox-INTs it — `i + ~1.0` inside a
  # loop silently became `i + 0`. Known-float operands fall through to the
  # type-directed int×float path below (sitofp + fadd).
  mixed_float_operand = is_machine_float_type(lt) || is_machine_float_type(rt) || lt == :decimal || rt == :decimal
  # Shift-left is excluded from the raw-unbox shortcut outright: an unboxed
  # slot's inferred raw type carries no wrap opt-in (`## i64` operands take
  # the machine arm above instead), and `x << k` overflows i64 with tiny
  # operands, so it must reach __w_shl_fast's checked shl to promote.
  #
  # The NON-unboxed side must have a KNOWN inline-int-safe type before this
  # arm may ensure_raw_int it: an nil-typed operand can hold anything —
  # `r = 1 << 4096` infers nil and holds a heap BigInt, and nanunboxing it
  # fed pointer bits to `add i64` (accumulate checksum diverged from the
  # interpreter). `:int` is excluded for the same reason as everywhere
  # else: it may have promoted at runtime.
  lhs_raw_safe = lhs_unboxed || (lt != nil && lt != :int && is_integer_like_type(lt) && !is_bigint_type(lt))
  rhs_raw_safe = rhs_unboxed || (rt != nil && rt != :int && is_integer_like_type(rt) && !is_bigint_type(rt))
  if (lhs_unboxed || rhs_unboxed) && lhs_raw_safe && rhs_raw_safe && op != :LSHIFT && !mixed_float_operand && !is_bigint_type(lt) && !is_bigint_type(rt) && !ovf_guard_arith
    int_op = lowering_int_op_map[op]
    cmp_pred = lowering_cmp_op_map[op]
    if int_op != nil || cmp_pred != nil
      lhs = lower_expression(ctx, node.left)
      rhs = lower_expression(ctx, node.right)
      lhs_raw = ensure_raw_int(wfn, lhs)
      rhs_raw = ensure_raw_int(wfn, rhs)
      temp = next_temp(wfn)
      if int_op != nil
        emit_int_binop(ctx, node, node.right, int_op, lhs_raw, rhs_raw, temp)
        return typed_value(:raw_i64, temp)
      emit_wire_icmp_i64(wfn, lhs_raw, cmp_pred, rhs_raw, temp)
      return typed_value(:i1, temp)

  if is_integer_like_type(lt) && is_integer_like_type(rt)
    int_op = lowering_int_op_map[op]
    cmp_pred = lowering_cmp_op_map[op]

    # Arithmetic: guarded inline i48 with bigint/overflow fallback to runtime
    if int_op != nil && op in (:PLUS :MINUS :STAR)
      ovf_mode = ctx[:overflow_mode]
      # `Math.wrap -> ...`: explicit native silent-wrap on (boxed) ints — no
      # overflow guard, mirroring the default unboxed fast path. Returns
      # :raw_i64 so a >48-bit result isn't re-truncated at the box site.
      if ovf_mode == :wrap
        lhs = lower_expression(ctx, node.left)
        rhs = lower_expression(ctx, node.right)
        # Use ensure_raw_i64 (routes boxed operands through w_to_i64 = low 64
        # bits), NOT ensure_raw_int (nanunbox_int, which assumes a NaN-boxed
        # i48 and reads garbage from a BigInt heap pointer — non-deterministic
        # corruption for a bare `>2^48` literal). w_to_i64 gives the defined
        # i64-wrap of any integer; raw `## i64` operands pass straight through.
        lhs_raw = ensure_raw_i64(wfn, lhs)
        rhs_raw = ensure_raw_i64(wfn, rhs)
        temp = next_temp(wfn)
        emit_wire_int_binop(wfn, int_op, lhs_raw, rhs_raw, temp)
        return typed_value(:raw_i64, temp)
      guarded_op = nil
      rt_fn = nil
      if op == :PLUS
        guarded_op = :add_i48_guarded
        rt_fn = "w_add"
      elsif op == :MINUS
        guarded_op = :sub_i48_guarded
        rt_fn = "w_sub"
      elsif op == :STAR
        guarded_op = :mul_i48_guarded
        rt_fn = "w_mul"
      # Mutate-if-unique (E4 stage 1): this binary op is the RHS of
      # `r = r ± e` for a proven-dead accumulator (lower_assign_expr set
      # the marker). The i48 fast path is untouched — only the overflow/
      # boxed fallback becomes the in-place entry, whose runtime guards
      # (alias count, overlay bit, capacity) fall back to w_add/w_sub.
      if ctx[:mut_accum_target] != nil && node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :var && node.left.name == ctx[:mut_accum_target] && op in (:PLUS :MINUS :STAR)
        rt_fn = op == :PLUS ? "w_bigint_add_mut" : (op == :MINUS ? "w_bigint_sub_mut" : "w_bigint_mul_mut")
      lhs = lower_expression(ctx, node.left)
      rhs = lower_expression(ctx, node.right)
      lhs_reg = ensure_i64_value(wfn, lhs)
      rhs_reg = ensure_i64_value(wfn, rhs)
      block_id = lowering_next_block_id(ctx, 4)
      temp = next_temp(wfn)
      # `Math.trap -> ...`: on i48 overflow, branch to llvm.trap (abort) in
      # the guarded emitter instead of the BigInt-promoting runtime call.
      # `Math.promote` (and the default boxed path) keep the w_add/w_sub/w_mul
      # fallback, which auto-promotes to BigInt. The `:trap` key is added ONLY
      # in trap mode, so the promote/default guarded instruction is byte-
      # identical to before this feature (no codegen drift on the fast path).
      trap_flag = ovf_mode == :trap ? true : nil
      if guarded_op == :add_i48_guarded
        emit_wire_add_i48_guarded(wfn, block_id, lhs_reg, rhs_reg, rt_fn, temp, trap_flag)
      elsif guarded_op == :sub_i48_guarded
        emit_wire_sub_i48_guarded(wfn, block_id, lhs_reg, rhs_reg, rt_fn, temp, trap_flag)
      else
        emit_wire_mul_i48_guarded(wfn, block_id, lhs_reg, rhs_reg, rt_fn, temp, trap_flag)
      return typed_value(:i64, temp)

    # Non-overflowing int ops (div, mod, bitwise): inline without check.
    # Exception: inside a `Math.promote`/`Math.trap` block an operand may have
    # been promoted to BigInt by an earlier +/-/*; the inline path's
    # `ensure_raw_int` would truncate it to i64 and silently corrupt the result.
    # Skip to the runtime fallback (w_div/w_mod/w_bit_*), which keeps operands
    # boxed (ensure_i64_value) and dispatches BigInt-correctly. `wrap` and the
    # default (nil) keep the native inline path — div/mod don't overflow-promote
    # and there's no boxed bignum to mishandle.
    om_dm = ctx[:overflow_mode]
    # A `:int` operand carries the same hazard the promote/trap note above
    # describes, but unconditionally: it may ALREADY hold a BigInt (`big =
    # a + b` promoted it), and ensure_raw_int nanunbox-INTs a heap pointer.
    # `b2 & 255` and `b2 >> 8` returned pointer-derived garbage in the
    # default mode too, so `:int` skips this inline path regardless of the
    # lexical overflow mode.
    # :LSHIFT is excluded here for the same reason as the raw-unbox shortcut
    # above: this inline path wraps at i64, and operands landing here carry
    # no machine-type wrap opt-in.
    if int_op != nil && op != :LSHIFT && om_dm != :promote && om_dm != :trap && !promotable_int_operand
      lhs = lower_expression(ctx, node.left)
      rhs = lower_expression(ctx, node.right)
      lhs_raw = ensure_raw_int(wfn, lhs)
      rhs_raw = ensure_raw_int(wfn, rhs)
      temp = next_temp(wfn)
      emit_int_binop(ctx, node, node.right, int_op, lhs_raw, rhs_raw, temp)
      return typed_value(:raw_int, temp)

    # Comparisons: inline icmp, return as i1 (avoids box/unbox when used in branch).
    # In a `Math.promote`/`Math.trap` block an operand may be a boxed BigInt (loop
    # var with unboxing suppressed, or one promoted by an earlier +/-/*); the inline
    # path's `ensure_raw_int` would TRUNCATE it to i64 and compare garbage. Skip to
    # the runtime fallback (w_eq/w_neq/w_lt/...), which keeps operands boxed and
    # compares BigInt-correctly (returning a boxed bool the branch lowering handles).
    # Same for comparisons: a promoted `:int` compared through ensure_raw_int
    # compares pointer bits, which made `b2 == 281474976710654` answer FALSE.
    if cmp_pred != nil && om_dm != :promote && om_dm != :trap && !promotable_int_operand
      lhs = lower_expression(ctx, node.left)
      rhs = lower_expression(ctx, node.right)
      lhs_raw = ensure_raw_int(wfn, lhs)
      rhs_raw = ensure_raw_int(wfn, rhs)
      temp = next_temp(wfn)
      emit_wire_icmp_i64(wfn, lhs_raw, cmp_pred, rhs_raw, temp)
      return typed_value(:i1, temp)

  # Float arithmetic: inline fadd/fsub/fmul/fdiv
  if (lt == :float || lt == :f64) && (rt == :float || rt == :f64)
    float_op = lowering_float_op_map[op]
    fcmp_pred = lowering_fcmp_op_map[op]

    # fmuladd peephole — precise mode only (not strict, not fast).
    # Emits llvm.fmuladd.f64 for *direct* `a*b + c` / `a*b - c` patterns, where
    # the addend `c` is NOT itself a product. This is a deliberately SAFER
    # variant of C's -ffp-contract=on, which would also contract `a*b - c*d`.
    #
    # The carve-out is the whole point of precise mode: contracting
    # `x1*y2 - x2*y1` to fmuladd(x1, y2, -(x2*y1)) makes a cross product /
    # 2x2 determinant come out NON-ZERO when x1==x2, y1==y2 (the inner
    # x2*y1 rounds first, while x1*y2 stays exact inside the FMA). That sign
    # surprise is exactly what we refuse here — when both sides of the
    # add/sub are products we fall through to bare fmul/fmul/fadd, so the
    # determinant is exactly 0. Direct `a*b ± scalar` (Horner, accumulation)
    # still contracts. See doc/specification/floating-point-math.md.
    #
    # `addend_is_product` gates both branches: left-multiply (`a*b ± c`) and
    # the commuted add (`c + a*b`).
    if float_op in (:fadd_f64 :fsub_f64)
      effective_mode = ctx[:math_mode_override]
      if effective_mode == nil
        effective_mode = ctx[:mod][:math_mode]
      left_is_product = ast_kind(node.left) == :binary_op && node.left.op == :STAR
      right_is_product = ast_kind(node.right) == :binary_op && node.right.op == :STAR
      both_products = left_is_product && right_is_product
      if effective_mode == :precise && !both_products
        # Detect lhs = a*b (left-multiply): a*b + c  or  a*b - c  (c not a product)
        if left_is_product
          c_tv = lower_expression(ctx, node.right)
          c_raw = ensure_raw_f64(wfn, c_tv)
          a_tv = lower_expression(ctx, node.left.left)
          a_raw = ensure_raw_f64(wfn, a_tv)
          b_tv = lower_expression(ctx, node.left.right)
          b_raw = ensure_raw_f64(wfn, b_tv)
          if float_op == :fsub_f64
            neg_c = next_temp(wfn)
            emit_wire_fneg_f64(wfn, neg_c, c_raw)
            c_raw = neg_c
          temp = next_temp(wfn)
          # Operands ride on lhs/rhs/value (a*b+c) — the field names apply_subst
          # and content_hash already rewrite, so mem2reg promotion of the a/b/c
          # loads stays correct. See the :fmuladd_f64 emitter case for why.
          emit_wire_fmuladd_f64(wfn, a_raw, b_raw, temp, c_raw)
          return typed_value(:raw_f64, temp)
        # Detect rhs = a*b (right-multiply, commuted add only): c + a*b.
        # `both_products` already excluded above, so reaching here means the
        # left addend is not a product — safe to contract.
        if float_op == :fadd_f64 && right_is_product
          c_tv = lower_expression(ctx, node.left)
          c_raw = ensure_raw_f64(wfn, c_tv)
          a_tv = lower_expression(ctx, node.right.left)
          a_raw = ensure_raw_f64(wfn, a_tv)
          b_tv = lower_expression(ctx, node.right.right)
          b_raw = ensure_raw_f64(wfn, b_tv)
          temp = next_temp(wfn)
          emit_wire_fmuladd_f64(wfn, a_raw, b_raw, temp, c_raw)
          return typed_value(:raw_f64, temp)

    if float_op != nil
      lhs = lower_expression(ctx, node.left)
      rhs = lower_expression(ctx, node.right)
      lhs_raw = ensure_raw_f64(wfn, lhs)
      rhs_raw = ensure_raw_f64(wfn, rhs)
      temp = next_temp(wfn)
      inst_flags = float_inst_flags(ctx)
      emit_wire_float_binop(wfn, float_op, inst_flags, lhs_raw, rhs_raw, temp)
      return typed_value(:raw_f64, temp)

    if fcmp_pred != nil
      lhs = lower_expression(ctx, node.left)
      rhs = lower_expression(ctx, node.right)
      lhs_raw = ensure_raw_f64(wfn, lhs)
      rhs_raw = ensure_raw_f64(wfn, rhs)
      temp = next_temp(wfn)
      emit_wire_fcmp_f64(wfn, lhs_raw, fcmp_pred, rhs_raw, temp)
      return typed_value(:i1, temp)

  # Mixed int×float: promote int to double, then inline float op.
  # Equality promotes ONLY for an int LITERAL whose value is exactly
  # representable (|n| ≤ 2^47 covers every inline literal) — the
  # exactness-gated adaptation rule. A non-literal int operand falls to
  # the runtime call and stays strict (Floats equal only Float VALUES).
  lt_flt = lt == :float || lt == :f64
  rt_flt = rt == :float || rt == :f64
  if (lt_flt && is_integer_like_type(rt)) || (is_integer_like_type(lt) && rt_flt)
    float_op = lowering_float_op_map[op]
    fcmp_pred = lowering_fcmp_op_map[op]
    if op in (:EQ :NEQ)
      eq_lit_node = lt_flt ? node.right : node.left
      eq_lit_ok = eq_lit_node != nil && is_ast_node?(eq_lit_node) && ast_kind(eq_lit_node) == :int
      if eq_lit_ok
        eq_lit_v = eq_lit_node.value
        eq_lit_ok = eq_lit_v > 0 - 140737488355328 && eq_lit_v < 140737488355328
      if !eq_lit_ok
        fcmp_pred = nil

    if float_op != nil || fcmp_pred != nil
      lhs = lower_expression(ctx, node.left)
      rhs = lower_expression(ctx, node.right)

      # Unbox each operand according to its type
      # A boxed integer may be past 64 bits: only the runtime can convert it.
      if lt_flt || lhs[:type] == :i64
        lhs_f = ensure_raw_f64(wfn, lhs)
      else
        lhs_raw = ensure_raw_machine_int(wfn, lhs, lt, lt)
        lhs_f = next_temp(wfn)
        emit_machine_int_to_f64(wfn, lt, lhs_f, lhs_raw)

      if rt_flt || rhs[:type] == :i64
        rhs_f = ensure_raw_f64(wfn, rhs)
      else
        rhs_raw = ensure_raw_machine_int(wfn, rhs, rt, rt)
        rhs_f = next_temp(wfn)
        emit_machine_int_to_f64(wfn, rt, rhs_f, rhs_raw)

      if float_op != nil
        temp = next_temp(wfn)
        inst_flags = float_inst_flags(ctx)
        emit_wire_float_binop(wfn, float_op, inst_flags, lhs_f, rhs_f, temp)
        return typed_value(:raw_f64, temp)

      if fcmp_pred != nil
        temp = next_temp(wfn)
        emit_wire_fcmp_f64(wfn, lhs_f, fcmp_pred, rhs_f, temp)
        return typed_value(:i1, temp)

  # Compile-time type algebra: detect invalid literal type combinations
  if lt != nil && rt != nil
    check_type_algebra(lt, rt, op, node)

  # Lowering may know more than inference, e.g. a guarded machine
  # integer conversion. Preserve the already evaluated order and the
  # separate operations of the dynamic path (no extra contraction).
  lhs = lower_expression(ctx, node.left)
  rhs = lower_expression(ctx, node.right)
  if lhs[:type] == :raw_f64 && rhs[:type] == :raw_f64 && lowering_float_op_map[op] != nil && core_operator_untouched?(ctx[:mod], "Float", binary_op_selector_name(op))
    temp = next_temp(wfn)
    emit_wire_float_binop(wfn, lowering_float_op_map[op], float_inst_flags(ctx), lhs[:value], rhs[:value], temp)
    return typed_value(:raw_f64, temp)
  lhs_reg = ensure_i64_value(wfn, lhs)
  rhs_reg = ensure_i64_value(wfn, rhs)

  rt_name = lowering_op_map[op]
  if rt_name == nil
    rt_name = "w_add"  # fallback, should not happen

  # Static typed dispatch (DEFAULT): a call site whose operand types both
  # infer bigint lowers to a tag-GUARDED direct call to the operator
  # worker through its stable alias (`__w_bigint_{plus,minus,times}_src`,
  # strong when the program compiles BigInt, weak C kernel otherwise) —
  # w_add/w_sub/w_mul stay the slow path for types the compiler cannot
  # see. The two masked compares are load-bearing, not paranoia: a bigint
  # RESULT demotes to an inline int whenever it fits i48 (`d = a - b` of
  # near-equal bigints), so an inferred-bigint slot can legally hold an
  # int at runtime, and the worker bodies carry NO tag checks of their
  # own. A failed test falls to the polymorphic entry. The worker itself
  # re-routes the C-favored strata (equal-length same-raw-sign, squaring)
  # to the direct C entries, so this path keeps the measured per-shape
  # routing. Mutate-if-unique accumulator sites keep their in-place
  # entries (the marker check below mirrors the fallback rewrite).
  bidir_mut = ctx[:mut_accum_target] != nil && node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :var && node.left.name == ctx[:mut_accum_target]
  # --tags report: classify this infix arithmetic site. :static_direct
  # takes the guarded direct-worker call below; :near_miss has exactly
  # one bigint-inferred operand (typing the other would upgrade it);
  # :polymorphic is everything else reaching the runtime entry. Side
  # data only — never read by hashing or emission.
  # An exact `(BigInt)` signature retains its class-name symbol rather than
  # the `## big` local's internal :bigint spelling.  Admit that fact only for
  # `+`, whose one-limb C-favored shapes now have an immediate in-body return
  # and whose 2x1/3x1/4x1 positive arms are actually native.  Broadly
  # treating :BigInt as :bigint also redirected typed `-`, `*`, and untouched
  # add shapes and regressed their controls, so those remain polymorphic until
  # their own specialization arms migrate.
  # `/` and `%` join: their seams route the whole positive 2n/n and 1-limb
  # divisor shapes natively and have no one-limb C-favored arm to protect.
  declared_bigint_op = op in (:PLUS :SLASH :PERCENT)
  if !declared_bigint_op && op == :MINUS && env("TUNGSTEN_BIGINT_DECLARED_MINUS") != "0"
    declared_bigint_op = true
  if !declared_bigint_op && op in (:AMPERSAND :PIPE :CARET) && env("TUNGSTEN_BIGINT_DECLARED_BITWISE") != "0"
    declared_bigint_op = true
  declared_bigint_add = declared_bigint_op && lt == :BigInt && rt == :BigInt
  closed_mul1_square = node.left != nil && node.right != nil && is_ast_node?(node.left) && is_ast_node?(node.right) && ast_kind(node.left) == :var && ast_kind(node.right) == :var && node.left.name == node.right.name
  # Protected, locked BigInt pairs may enter Core's exact kernels.
  # The generic runtime multiply handles all other proven BigInt shapes.
  # Keep the polymorphic fallback until both heap tags are verified.
  # Both the full dispatcher (including a * a) and the one-limb
  # fallback call mul1_1_src. Use the same target gate that registers
  # that family of fixed leaves. Other targets keep ordinary dispatch.
  # A local inferred as big may still hold an immediate integer. The
  # square route below guards that one value before reading its size.
  # Keep distinct inferred operands on the normal multiplication path.
  locked_pair = (lt == :BigInt && rt == :BigInt) || (closed_mul1_square && is_bigint_type(lt) && is_bigint_type(rt))
  can_lock_mul = op == :STAR && !bidir_mut && locked_pair && ctx[:mod][:protect_core] == true && (ctx[:mod][:method_tables_locked] == true || ctx[:mod][:auto_closed_world_devirt] == true) && ctx[:mod][:require_bigint_mul1_1_src] == true
  closed_bigint_mul = can_lock_mul && env("TUNGSTEN_BIGINT_MUL_LOCKED_DIRECT") != "0"
  if op in (:PLUS :MINUS :STAR :AMPERSAND :PIPE :CARET :SLASH :PERCENT)
    bidir_report = :polymorphic
    inferred_bigint_pair = is_bigint_type(lt) && is_bigint_type(rt)
    static_bigint_pair = inferred_bigint_pair || declared_bigint_add || closed_bigint_mul
    if !bidir_mut && static_bigint_pair
      bidir_report = :static_direct
    elsif !bidir_mut && (is_bigint_type(lt) || is_bigint_type(rt))
      bidir_report = :near_miss
    if ctx[:mod][:tag_report_infix] == nil
      ctx[:mod][:tag_report_infix] = []
    ctx[:mod][:tag_report_infix].push({op: op, route: bidir_report, fname: wfn[:source_method], class_name: ctx[:class_name]})

  # At a protected+locked syntactic `a * a` site, identity is a compile-time fact:
  # prove the sole receiver tag once, load its raw header once, and dispatch
  # available square leaves directly. Every other width enters the
  # generic square boundary. A stale type fact still falls
  # to polymorphic w_mul before any header load. Keep an independent switch
  # so this integration can be measured against the exact checkpoint without
  # disabling the already-retained general locked-multiply optimization.
  closed_sqr2_direct = closed_bigint_mul && closed_mul1_square && env("TUNGSTEN_BIGINT_SQR2_LOCKED_DIRECT") != "0"
  closed_sqr3_direct = closed_sqr2_direct && env("TUNGSTEN_BIGINT_SQR3_LOCKED_DIRECT") != "0"
  closed_sqr4_direct = closed_sqr3_direct && env("TUNGSTEN_BIGINT_SQR4_LOCKED_DIRECT") != "0"
  closed_sqr5_direct = closed_sqr4_direct && env("TUNGSTEN_BIGINT_SQR5_LOCKED_DIRECT") != "0"
  if closed_sqr2_direct
    cs_entry = overload_exact_tag_entry("BigInt")
    cs_shape_label = next_label(wfn, "sqr_locked.shape")
    cs_workers = ["__w_bigint_mul1_1_src", "__w_bigint_sqr2_src"]
    cs_cases = [
      {value: 1, label: next_label(wfn, "sqr_locked.one")},
      {value: 2, label: next_label(wfn, "sqr_locked.two")}
    ]
    if closed_sqr3_direct
      cs_cases.push({value: 3, label: next_label(wfn, "sqr_locked.three")})
      cs_workers.push("__w_bigint_sqr3_src")
    if closed_sqr4_direct
      cs_cases.push({value: 4, label: next_label(wfn, "sqr_locked.four")})
      cs_workers.push("__w_bigint_sqr4_src")
    cs_exact_label = next_label(wfn, "sqr_locked.exact")
    cs_slow_label = next_label(wfn, "sqr_locked.slow")
    cs_done_label = next_label(wfn, "sqr_locked.done")
    cs_slot = ensure_var_slot(wfn, "__sqr_locked." + cs_done_label)

    cs_mask = next_temp(wfn)
    emit_wire_and_i64(wfn, lhs_reg, cs_entry[:mask], cs_mask)
    cs_tag = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cs_mask, "eq", cs_entry[:tag], cs_tag)
    emit_wire_cond_br(wfn, cs_tag, cs_slow_label, nil, cs_shape_label)

    start_block(wfn, cs_shape_label)
    cs_ptr = next_temp(wfn)
    emit_wire_and_i64(wfn, lhs_reg, "281474976710654", cs_ptr)
    cs_size = next_temp(wfn)
    emit_wire_load_u32_ptr(wfn, "4", cs_ptr, cs_size)
    emit_wire_switch_i64(wfn, cs_cases, cs_exact_label, false, cs_size)

    # The four-limb square now ends in a compact assembly leaf. Call it
    # from the size switch directly, like the smaller fixed kernels.
    cs_i = 0
    while cs_i < cs_cases.size()
      start_block(wfn, cs_cases[cs_i][:label])
      cs_product = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, cs_workers[cs_i], nil, nil, cs_product)
      emit_wire_store_i64(wfn, cs_slot, cs_product)
      emit_wire_br(wfn, cs_done_label, nil, nil)
      cs_i += 1

    start_block(wfn, cs_exact_label)
    cs_exact = next_temp(wfn)
    cs_exact_name = "w_bigint_mul_builtin_exact"
    cs_exact_args = [lhs_reg, rhs_reg]
    if closed_sqr5_direct
      # Keep larger leaves behind the outlined default path.
      cs_exact_name = "__w_bigint_sqr5_locked_exact"
      cs_exact_args.push(cs_size)
    emit_wire_call_direct_i64(wfn, nil, cs_exact_args, nil, nil, cs_exact_name, nil, nil, cs_exact)
    emit_wire_store_i64(wfn, cs_slot, cs_exact)
    emit_wire_br(wfn, cs_done_label, nil, nil)

    start_block(wfn, cs_slow_label)
    cs_slow = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_mul", nil, nil, cs_slow)
    emit_wire_store_i64(wfn, cs_slot, cs_slow)
    emit_wire_br(wfn, cs_done_label, nil, nil)

    start_block(wfn, cs_done_label)
    cs_result = next_temp(wfn)
    emit_wire_load_i64(wfn, cs_slot, cs_result)
    return typed_value(:i64, cs_result)

  # Native-only follow-up after the exact positive mul1@1 leaf was
  # checkpointed: a protected+locked program with an exact `(BigInt BigInt)`
  # signature may test that leaf's complete shape contract at the call site.
  # No method table can change after lowering and PROTECT_THE_CORE forbids a
  # BigInt#* replacement, so the admitted call can bypass w_mul. Keep two
  # stages: tag/overlay/identity tests are payload-only; header loads execute
  # only after both values are proved heap BigInts. Every near miss falls to
  # the unmodified polymorphic dispatcher.
  if closed_bigint_mul
    cm_entry = overload_exact_tag_entry("BigInt")
    cm_left_shape_label = next_label(wfn, "mul.left_shape")
    cm_exact_right_tag_label = next_label(wfn, "mul.exact_right_tag")
    cm_right_tag_label = next_label(wfn, "mul.right_tag")
    cm_right_shape_label = next_label(wfn, "mul.right_shape")
    cm_one_payload_label = next_label(wfn, "mul.one_payload")
    cm_leaf_label = next_label(wfn, "mul.leaf")
    cm_exact_label = next_label(wfn, "mul.exact")
    cm_slow_label = next_label(wfn, "mul.slow")
    cm_done_label = next_label(wfn, "mul.done")
    cm_slot = ensure_var_slot(wfn, "__mul_locked." + cm_done_label)

    # Preserve the profitable 1x1 instruction order exactly. Wider values
    # prove the other heap tag before entering the exact built-in boundary.
    # A tag miss alone retains w_mul.
    cm_lmask = next_temp(wfn)
    emit_wire_and_i64(wfn, lhs_reg, cm_entry[:mask], cm_lmask)
    cm_ltag = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_lmask, "eq", cm_entry[:tag], cm_ltag)
    emit_wire_cond_br(wfn, cm_ltag, cm_slow_label, nil, cm_left_shape_label)

    start_block(wfn, cm_left_shape_label)
    cm_lptr = next_temp(wfn)
    emit_wire_and_i64(wfn, lhs_reg, "281474976710654", cm_lptr)
    cm_lsize = next_temp(wfn)
    emit_wire_load_u32_ptr(wfn, "4", cm_lptr, cm_lsize)
    cm_lone = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_lsize, "eq", "1", cm_lone)
    emit_wire_cond_br(wfn, cm_lone, cm_exact_right_tag_label, nil, cm_right_tag_label)

    # Only targets with the exact Core kernels can specialize wider
    # pairs. Keep one-limb products on their original path below.
    start_block(wfn, cm_exact_right_tag_label)
    cm_rmask = next_temp(wfn)
    emit_wire_and_i64(wfn, rhs_reg, cm_entry[:mask], cm_rmask)
    cm_rtag = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_rmask, "eq", cm_entry[:tag], cm_rtag)
    if ctx[:mod][:require_bigint_mul2_src] == true
      cm_range_label = next_label(wfn, "mul.range")
      cm_pair_label = next_label(wfn, "mul.pair")
      cm_select_label = next_label(wfn, "mul.select")
      emit_wire_cond_br(wfn, cm_rtag, cm_slow_label, nil, cm_range_label)

      start_block(wfn, cm_range_label)
      cm_small = next_temp(wfn)
      emit_wire_icmp_i64(wfn, cm_lsize, "sle", "8", cm_small)
      emit_wire_cond_br(wfn, cm_small, cm_exact_label, nil, cm_pair_label)

      # The fixed kernels require distinct positive magnitudes of
      # equal length. Check sign overlays as well as the signed sizes.
      start_block(wfn, cm_pair_label)
      cm_peer = next_temp(wfn)
      emit_wire_and_i64(wfn, rhs_reg, "281474976710654", cm_peer)
      cm_peer_size = next_temp(wfn)
      emit_wire_load_u32_ptr(wfn, "4", cm_peer, cm_peer_size)
      cm_equal = next_temp(wfn)
      emit_wire_icmp_i64(wfn, cm_lsize, "eq", cm_peer_size, cm_equal)
      cm_positive = emit_bigint_no_sign_overlays(wfn, lhs_reg, rhs_reg)
      cm_distinct = next_temp(wfn)
      emit_wire_icmp_i64(wfn, lhs_reg, "ne", rhs_reg, cm_distinct)
      cm_match = next_temp(wfn)
      emit_wire_and_i1(wfn, cm_positive, cm_equal, cm_match)
      cm_valid = next_temp(wfn)
      emit_wire_and_i1(wfn, cm_match, cm_distinct, cm_valid)
      emit_wire_cond_br(wfn, cm_valid, cm_exact_label, nil, cm_select_label)

      start_block(wfn, cm_select_label)
      cm_fixed = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg, cm_lsize], nil, nil, "__w_bigint_mul_locked_exact", nil, nil, cm_fixed)
      emit_wire_store_i64(wfn, cm_slot, cm_fixed)
      emit_wire_br(wfn, cm_done_label, nil, nil)
    else
      emit_wire_cond_br(wfn, cm_rtag, cm_slow_label, nil, cm_exact_label)

    start_block(wfn, cm_right_tag_label)
    cm_one_rmask = next_temp(wfn)
    emit_wire_and_i64(wfn, rhs_reg, cm_entry[:mask], cm_one_rmask)
    cm_one_rtag = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_one_rmask, "eq", cm_entry[:tag], cm_one_rtag)
    emit_wire_cond_br(wfn, cm_one_rtag, cm_slow_label, nil, cm_right_shape_label)

    start_block(wfn, cm_right_shape_label)
    cm_rptr = next_temp(wfn)
    emit_wire_and_i64(wfn, rhs_reg, "281474976710654", cm_rptr)
    cm_rsize = next_temp(wfn)
    emit_wire_load_u32_ptr(wfn, "4", cm_rptr, cm_rsize)
    cm_rone = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_rsize, "eq", "1", cm_rone)
    emit_wire_cond_br(wfn, cm_rone, cm_exact_label, nil, cm_one_payload_label)

    start_block(wfn, cm_one_payload_label)
    cm_positive_pair = emit_bigint_no_sign_overlays(wfn, lhs_reg, rhs_reg)
    cm_identity = next_temp(wfn)
    emit_wire_icmp_i64(wfn, lhs_reg, "eq", rhs_reg, cm_identity)
    cm_one_ok = next_temp(wfn)
    emit_wire_or_i1(wfn, cm_positive_pair, cm_identity, cm_one_ok)
    emit_wire_cond_br(wfn, cm_one_ok, cm_exact_label, nil, cm_leaf_label)

    start_block(wfn, cm_leaf_label)
    cm_leaf = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "__w_bigint_mul1_1_src", nil, nil, cm_leaf)
    emit_wire_store_i64(wfn, cm_slot, cm_leaf)
    emit_wire_br(wfn, cm_done_label, nil, nil)

    start_block(wfn, cm_exact_label)
    cm_exact = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_bigint_mul_builtin_exact", nil, nil, cm_exact)
    emit_wire_store_i64(wfn, cm_slot, cm_exact)
    emit_wire_br(wfn, cm_done_label, nil, nil)

    start_block(wfn, cm_slow_label)
    cm_slow = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_mul", nil, nil, cm_slow)
    emit_wire_store_i64(wfn, cm_slot, cm_slow)
    emit_wire_br(wfn, cm_done_label, nil, nil)

    start_block(wfn, cm_done_label)
    cm_result = next_temp(wfn)
    emit_wire_load_i64(wfn, cm_slot, cm_result)
    return typed_value(:i64, cm_result)

  closed_mul1_1 = can_lock_mul && !closed_bigint_mul && !closed_mul1_square && env("TUNGSTEN_BIGINT_MUL1_1_LOCKED_DIRECT") != "0"
  if closed_mul1_1
    cm_entry = overload_exact_tag_entry("BigInt")
    cm_left_shape_label = next_label(wfn, "mul1_1.left_shape")
    cm_right_tag_label = next_label(wfn, "mul1_1.right_tag")
    cm_right_shape_label = next_label(wfn, "mul1_1.right_shape")
    cm_payload_label = next_label(wfn, "mul1_1.payload")
    cm_fast_label = next_label(wfn, "mul1_1.fast")
    cm_slow_label = next_label(wfn, "mul1_1.slow")
    cm_done_label = next_label(wfn, "mul1_1.done")
    cm_slot = ensure_var_slot(wfn, "__mul1_1." + cm_done_label)

    # Short-circuit in the same order as the profitable shape: a wider left
    # operand exits after one tag check and one header load. Header reads are
    # never speculated before the corresponding exact heap-tag proof.
    cm_lmask = next_temp(wfn)
    emit_wire_and_i64(wfn, lhs_reg, cm_entry[:mask], cm_lmask)
    cm_ltag = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_lmask, "eq", cm_entry[:tag], cm_ltag)
    emit_wire_cond_br(wfn, cm_ltag, cm_slow_label, nil, cm_left_shape_label)

    start_block(wfn, cm_left_shape_label)
    cm_lptr = next_temp(wfn)
    emit_wire_and_i64(wfn, lhs_reg, "281474976710654", cm_lptr)
    cm_lsize = next_temp(wfn)
    emit_wire_load_u32_ptr(wfn, "4", cm_lptr, cm_lsize)
    cm_lone = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_lsize, "eq", "1", cm_lone)
    emit_wire_cond_br(wfn, cm_lone, cm_slow_label, nil, cm_right_tag_label)

    start_block(wfn, cm_right_tag_label)
    cm_rmask = next_temp(wfn)
    emit_wire_and_i64(wfn, rhs_reg, cm_entry[:mask], cm_rmask)
    cm_rtag = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_rmask, "eq", cm_entry[:tag], cm_rtag)
    emit_wire_cond_br(wfn, cm_rtag, cm_slow_label, nil, cm_right_shape_label)

    start_block(wfn, cm_right_shape_label)
    cm_rptr = next_temp(wfn)
    emit_wire_and_i64(wfn, rhs_reg, "281474976710654", cm_rptr)
    cm_rsize = next_temp(wfn)
    emit_wire_load_u32_ptr(wfn, "4", cm_rptr, cm_rsize)
    cm_rone = next_temp(wfn)
    emit_wire_icmp_i64(wfn, cm_rsize, "eq", "1", cm_rone)
    emit_wire_cond_br(wfn, cm_rone, cm_slow_label, nil, cm_payload_label)

    start_block(wfn, cm_payload_label)
    cm_distinct = next_temp(wfn)
    emit_wire_icmp_i64(wfn, lhs_reg, "ne", rhs_reg, cm_distinct)
    cm_positive = emit_bigint_no_sign_overlays(wfn, lhs_reg, rhs_reg)
    cm_payload_ok = next_temp(wfn)
    emit_wire_and_i1(wfn, cm_distinct, cm_positive, cm_payload_ok)
    emit_wire_cond_br(wfn, cm_payload_ok, cm_slow_label, nil, cm_fast_label)

    start_block(wfn, cm_fast_label)
    cm_fast = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "__w_bigint_mul1_1_src", nil, nil, cm_fast)
    emit_wire_store_i64(wfn, cm_slot, cm_fast)
    emit_wire_br(wfn, cm_done_label, nil, nil)

    start_block(wfn, cm_slow_label)
    cm_slow = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, "w_mul", nil, nil, cm_slow)
    emit_wire_store_i64(wfn, cm_slot, cm_slow)
    emit_wire_br(wfn, cm_done_label, nil, nil)

    start_block(wfn, cm_done_label)
    cm_result = next_temp(wfn)
    emit_wire_load_i64(wfn, cm_slot, cm_result)
    return typed_value(:i64, cm_result)

  # Typed shift route: a BigInt-typed left operand with an integer count.
  # The polymorphic entry tests strbuf, string, rope and array before its
  # integer arm; w_bigint_shl/shr guard both operands and take the decoded
  # count straight to the limb kernels (falling back to w_bit_shl/shr on a
  # demoted int or non-int count). Skipped when the program reopened BigInt#<< / #>>.
  if op in (:LSHIFT :RSHIFT) && !bidir_mut && (lt == :BigInt || is_bigint_type(lt)) && env("TUNGSTEN_BIGINT_TYPED_SHIFT") != "0" && core_operator_untouched?(ctx[:mod], "BigInt", op == :LSHIFT ? "<<" : ">>")
    shift_count = nil
    if node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int
      shift_count = node.right.value
    rt_name = bigint_shift_entry(op, shift_count)

  if op in (:PLUS :MINUS :STAR :AMPERSAND :PIPE :CARET :SLASH :PERCENT) && !bidir_mut && ((is_bigint_type(lt) && is_bigint_type(rt)) || declared_bigint_add)
    # Seam symbol per op (strong = the compiled typed worker, weak = the C
    # kernel) and the polymorphic entry for the guard's slow arm. The
    # workers handle every both-heap-bigint shape themselves (in-body
    # bails go to the polymorphic entries, whose seam gates exclude
    # exactly those shapes — no recursion), so the exact-tag guard is the
    # only precondition this route needs.
    bidir_fast = "__w_bigint_plus_src"
    bidir_slow = "w_add"
    if op == :MINUS
      bidir_fast = "__w_bigint_minus_src"
      bidir_slow = "w_sub"
    elsif op == :STAR
      bidir_fast = "__w_bigint_times_src"
      bidir_slow = "w_mul"
    elsif op == :AMPERSAND
      bidir_fast = "__w_bigint_and_src"
      bidir_slow = "w_bit_and"
    elsif op == :PIPE
      bidir_fast = "__w_bigint_or_src"
      bidir_slow = "w_bit_or"
    elsif op == :CARET
      bidir_fast = "__w_bigint_xor_src"
      bidir_slow = "w_bit_xor"
    elsif op == :SLASH
      bidir_fast = "__w_bigint_div_src"
      bidir_slow = "w_div"
    elsif op == :PERCENT
      bidir_fast = "__w_bigint_mod_src"
      bidir_slow = "w_mod"
    # Declared (BigInt BigInt) pairs: the guard already proves two heap
    # BigInts, and every source worker's equal-length arm is a ccall back
    # into the same C boxed entry after a sign/shape prologue of its own.
    # When the program has not reopened the operator on BigInt (a reopen
    # would only be reachable through the seam), enter the C entry directly.
    # The one-limb-operand shapes the workers handle natively stay on the
    # seam for `*` (its locked route is separate) and are measured for the
    # rest by the TUNGSTEN_BIGINT_DECLARED_C_DIRECT A/B knob.
    if lt == :BigInt && rt == :BigInt && env("TUNGSTEN_BIGINT_DECLARED_C_DIRECT") == "1"
      c_direct = integer_direct_entries[op]
      if op == :AMPERSAND
        c_direct = "w_bigint_and_c"
      elsif op == :PIPE
        c_direct = "w_bigint_or_c"
      elsif op == :CARET
        c_direct = "w_bigint_xor_c"
      if c_direct != nil && core_operator_untouched?(ctx[:mod], "BigInt", binary_op_selector_name(op))
        bidir_fast = c_direct
    # Tag/mask spellings come from the generated B3 table — the same
    # single source the typed-overload gate emission uses.
    bidir_entry = overload_exact_tag_entry("BigInt")
    bm1 = next_temp(wfn)
    emit_wire_and_i64(wfn, lhs_reg, bidir_entry[:mask], bm1)
    bc1 = next_temp(wfn)
    emit_wire_icmp_i64(wfn, bm1, "eq", bidir_entry[:tag], bc1)
    bm2 = next_temp(wfn)
    emit_wire_and_i64(wfn, rhs_reg, bidir_entry[:mask], bm2)
    bc2 = next_temp(wfn)
    emit_wire_icmp_i64(wfn, bm2, "eq", bidir_entry[:tag], bc2)
    bboth = next_temp(wfn)
    emit_wire_and_i1(wfn, bc1, bc2, bboth)
    fast_label = next_label(wfn, "bidir.fast")
    slow_label = next_label(wfn, "bidir.slow")
    done_label = next_label(wfn, "bidir.done")
    bidir_slot = ensure_var_slot(wfn, "__bidir." + done_label)
    emit_wire_cond_br(wfn, bboth, slow_label, nil, fast_label)
    start_block(wfn, fast_label)
    bfast = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, bidir_fast, nil, nil, bfast)
    emit_wire_store_i64(wfn, bidir_slot, bfast)
    emit_wire_br(wfn, done_label, nil, nil)
    start_block(wfn, slow_label)
    bslow = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rhs_reg], nil, nil, bidir_slow, nil, nil, bslow)
    emit_wire_store_i64(wfn, bidir_slot, bslow)
    emit_wire_br(wfn, done_label, nil, nil)
    start_block(wfn, done_label)
    bres = next_temp(wfn)
    emit_wire_load_i64(wfn, bidir_slot, bres)
    return typed_value(:i64, bres)

  # Exactness-gated literal adaptation: ==/!= with an int or decimal
  # LITERAL operand routes through w_eq_lit, which adapts the literal to
  # a Float operand iff exactly representable. Provenance-based —
  # variables keep the plain strict w_eq path. case/when inherits this
  # via its BinaryOp(:EQ, pattern) desugar.
  if op in (:EQ :NEQ)
    lit_adjacent = false
    if node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) in (:int :decimal)
      lit_adjacent = true
    if node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) in (:int :decimal)
      lit_adjacent = true
    if lit_adjacent
      rt_name = op == :EQ ? "__w_eq_lit_fast" : "__w_neq_lit_fast"
  # Mutate-if-unique (E4 stage 1): the untyped accumulator shape lands here
  # (an nil-typed `r` skips the machine and guarded arms), so the marker
  # set by lower_assign_expr routes `r = r ± e` through the in-place entry
  # instead of __w_add_fast/__w_sub_fast.
  rt_call_conv = nil
  rt_rhs_reg = rhs_reg
  if ctx[:mut_accum_target] != nil && op in (:PLUS :MINUS :STAR :SLASH :PERCENT) && node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :var && node.left.name == ctx[:mut_accum_target]
    self_square = op == :STAR && node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :var && node.right.name == ctx[:mut_accum_target]
    if self_square && env("TUNGSTEN_BIGINT_SQR_MUT") == "0"
      rt_name = "w_mul"
    elsif op == :PERCENT
      rt_name = env("TUNGSTEN_BIGINT_MOD_MUT") == "0" ? "w_mod" : "w_bigint_mod_mut"
    else
      rt_name = op == :PLUS ? "w_bigint_add_mut" : (op == :MINUS ? "w_bigint_sub_mut" : (op == :STAR ? "w_bigint_mul_mut" : "w_bigint_div_mut"))
    small_mut_magnitude = op in (:PLUS :MINUS) ? bigint_small_mut_magnitude(node.right) : nil
    if small_mut_magnitude != nil && rt_name in ("w_bigint_add_mut" "w_bigint_sub_mut")
      rt_name = rt_name == "w_bigint_add_mut" ? "w_bigint_add_small_mut" : "w_bigint_sub_small_mut"
      rt_rhs_reg = small_mut_magnitude
    if rt_name != "w_mod" && rt_name != "w_mul" && rt_name != "w_bigint_add_small_mut" && rt_name != "w_bigint_sub_small_mut"
      rt_call_conv = "preserve_mostcc"

  temp = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [lhs_reg, rt_rhs_reg], rt_call_conv, nil, rt_name, nil, nil, temp)
  typed_value(:i64, temp)

# Get raw i64 from a typed_value — skip unbox if already raw
-> ensure_raw_int(wfn, tv)
  if tv[:type] in (:raw_int :raw_i64 :raw_u64)
    return tv[:value]
  return nanunbox_int_emit(wfn, ensure_i64_value(wfn, tv))

-> ensure_raw_i64(wfn, tv, inferred_type = nil)
  ensure_raw_machine_int(wfn, tv, :i64, inferred_type)

-> ensure_raw_u64(wfn, tv, inferred_type = nil)
  ensure_raw_machine_int(wfn, tv, :u64, inferred_type)

-> ensure_raw_machine_int(wfn, tv, type, inferred_type = nil)
  src_type = raw_machine_source_type(tv, inferred_type)
  # `:char` typed_values carry the literal codepoint directly (no temp),
  # so they're already in raw immediate form — skip nanunbox.
  if tv[:type] == :char
    return cast_raw_machine_int(wfn, tv[:value], :i64, type)
  if src_type != nil && tv[:type] in (:raw_i64 :raw_u64 :raw_i128 :raw_u128 :raw_int)
    return cast_raw_machine_int(wfn, tv[:value], src_type, type)
  if tv[:type] in (:raw_f32 :raw_f64)
    raw = tv[:value]
    if tv[:type] == :raw_f32
      extended = next_temp(wfn)
      emit_wire_fpext_f32_f64(wfn, extended, raw)
      raw = extended
    converted = next_temp(wfn)
    emit_f64_to_machine_int(wfn, type, converted, raw)
    return converted
  boxed = ensure_i64_value(wfn, tv)
  # No nanunbox shortcut for `:int`-inferred values: `:int` means "may have
  # promoted to a heap BigInt at runtime" (same exclusion as every raw
  # shortcut above), and nanunbox_int on a heap WValue reads pointer bits —
  # `(x * <beyond-i64 literal>) ## u64` returned allocator garbage instead
  # of the defined low-64 wrap. The runtime unbox (w_to_i64 family) gives
  # the same value for inline ints and the defined truncation for BigInts.
  temp = next_temp(wfn)
  emit_machine_call_return(wfn, type, ["i64"], [boxed], machine_unbox_fn(type), temp)
  temp

-> nanunbox_int_emit(wfn, boxed_reg)
  temp_shl = next_temp(wfn)
  temp = next_temp(wfn)
  emit_wire_nanunbox_int(wfn, boxed_reg, temp, temp_shl)
  temp

-> nanbox_int_emit(wfn, raw_reg)
  temp_masked = next_temp(wfn)
  temp = next_temp(wfn)
  emit_wire_nanbox_int(wfn, raw_reg, temp, temp_masked)
  typed_value(:i64, temp)

-> nanunbox_float_emit(wfn, boxed_reg)
  temp_bits = next_temp(wfn)
  temp = next_temp(wfn)
  emit_wire_nanunbox_float(wfn, boxed_reg, temp, temp_bits)
  temp

-> nanbox_float_emit(wfn, raw_reg)
  temp_bits = next_temp(wfn)
  temp = next_temp(wfn)
  emit_wire_nanbox_float(wfn, raw_reg, temp, temp_bits)
  typed_value(:i64, temp)

-> ensure_raw_f64(wfn, tv)
  if tv[:type] == :raw_f64
    return tv[:value]
  if tv[:type] == :raw_f32
    temp = next_temp(wfn)
    emit_wire_fpext_f32_f64(wfn, temp, tv[:value])
    return temp
  src_type = raw_machine_source_type(tv)
  if src_type != nil && tv[:type] in (:raw_int :raw_i64 :raw_u64 :raw_i128 :raw_u128 :char)
    temp = next_temp(wfn)
    emit_machine_int_to_f64(wfn, src_type, temp, tv[:value])
    return temp
  # Fallback: a boxed WValue (`:i64`) whose concrete numeric kind isn't known at
  # compile time — a boxed double, a Decimal literal (bare `3.5` parses as a
  # Decimal, so `x ## f64` and mixed float/decimal expressions carry Decimals
  # here), or a boxed Integer. A bare bitcast-unbox is correct ONLY for a genuine
  # boxed double; for a Decimal/Int it reinterprets unrelated bits as an IEEE
  # double (garbage — the root of the `## f64 += 3.5`, `f64 > 3.0`, `f64 + 3.5`
  # bugs). w_num_to_f64 dispatches on the runtime type and converts each kind
  # correctly. (`## f64` hot loops keep their accumulator as :raw_f64 and never
  # reach this fallback, so the extra call only lands at boxed-value boundaries.)
  boxed = ensure_i64_value(wfn, tv)
  # A parameter the enclosing loop has already converted (float_params.w).
  if wfn[:raw_floats] != nil && wfn[:raw_floats][boxed] != nil
    return wfn[:raw_floats][boxed]
  temp = next_temp(wfn)
  emit_wire_call_num_to_f64(wfn, temp, boxed)
  temp

-> ensure_raw_f32(wfn, tv)
  if tv[:type] == :raw_f32
    return tv[:value]
  raw64 = ensure_raw_f64(wfn, tv)
  temp = next_temp(wfn)
  emit_wire_fptrunc_f64_f32(wfn, temp, raw64)
  temp

# FP8 element <-> f64 goes through the runtime's exported converters, by name
# (all-i64: code <-> f64 bits). On CPUs with FEAT_FP8 (Apple M6) Cinder
# replaces these calls with F1CVTL / FCVTXN+FCVTN; elsewhere they run as
# pure-integer code. Same results either way (core/runtime/arrays.w).
-> fp8_convert_helper(elem_type, to_f64)
  e4 = elem_type == :typed_array_f8_e4m3
  to_f64 ? (e4 ? "w_f8_e4m3_to_f64" : "w_f8_e5m2_to_f64") : (e4 ? "w_f64_to_f8_e4m3" : "w_f64_to_f8_e5m2")

-> raw_float_bits_i64(wfn, tv, elem_type, ctx = nil)
  if elem_type == :typed_array_f8_e4m3 || elem_type == :typed_array_f8_e5m2
    raw64 = ensure_raw_f64(wfn, tv)
    dbits = next_temp(wfn)
    code = next_temp(wfn)
    emit_wire_bitcast_f64_i64(wfn, dbits, raw64)
    helper = fp8_convert_helper(elem_type, false)
    ctx[:mod][:ccall_fns][helper] = 1
    emit_wire_call_direct_i64(wfn, ["i64"], [dbits], nil, nil, helper, nil, nil, code)
    return code
  if elem_type == :typed_array_f32
    raw32 = ensure_raw_f32(wfn, tv)
    bits32 = next_temp(wfn)
    bits64 = next_temp(wfn)
    emit_wire_bitcast_f32_i32(wfn, bits32, raw32)
    emit_wire_zext_i32_i64(wfn, bits64, bits32)
    return bits64
  if elem_type == :typed_array_bf16
    raw32 = ensure_raw_f32(wfn, tv)
    bits32 = next_temp(wfn)
    bits64 = next_temp(wfn)
    lsb_shift = next_temp(wfn)
    lsb = next_temp(wfn)
    bias = next_temp(wfn)
    rounded = next_temp(wfn)
    bf16 = next_temp(wfn)
    emit_wire_bitcast_f32_i32(wfn, bits32, raw32)
    emit_wire_zext_i32_i64(wfn, bits64, bits32)
    emit_wire_lshr_i64(wfn, bits64, "16", lsb_shift)
    emit_wire_and_i64(wfn, lsb_shift, "1", lsb)
    emit_wire_add_i64(wfn, lsb, "32767", bias)
    emit_wire_add_i64(wfn, bits64, bias, rounded)
    emit_wire_lshr_i64(wfn, rounded, "16", bf16)
    return bf16
  if elem_type == :typed_array_f16
    # f32 → half is a real rounding conversion (fcvt), unlike bf16's
    # truncate-with-RNE bit trick; round-trip the bits through LLVM half.
    raw32 = ensure_raw_f32(wfn, tv)
    half = next_temp(wfn)
    bits16 = next_temp(wfn)
    bits64 = next_temp(wfn)
    emit_wire_fptrunc_f32_f16(wfn, half, raw32)
    emit_wire_bitcast_f16_i16(wfn, bits16, half)
    emit_wire_zext_i16_i64(wfn, bits64, bits16)
    return bits64
  raw64 = ensure_raw_f64(wfn, tv)
  bits = next_temp(wfn)
  emit_wire_bitcast_f64_i64(wfn, bits, raw64)
  bits

-> raw_float_from_bits_i64(wfn, bits, elem_type, ctx = nil)
  if elem_type == :typed_array_f8_e4m3 || elem_type == :typed_array_f8_e5m2
    dbits = next_temp(wfn)
    raw64 = next_temp(wfn)
    helper = fp8_convert_helper(elem_type, true)
    ctx[:mod][:ccall_fns][helper] = 1
    emit_wire_call_direct_i64(wfn, ["i64"], [bits], nil, nil, helper, nil, nil, dbits)
    emit_wire_bitcast_i64_f64(wfn, raw64, dbits)
    return typed_value(:raw_f64, raw64)
  if elem_type == :typed_array_f32
    bits32 = next_temp(wfn)
    raw32 = next_temp(wfn)
    emit_wire_trunc_i64_i32(wfn, bits32, bits)
    emit_wire_bitcast_i32_f32(wfn, raw32, bits32)
    return typed_value(:raw_f32, raw32)
  if elem_type == :typed_array_bf16
    shifted = next_temp(wfn)
    bits32 = next_temp(wfn)
    raw32 = next_temp(wfn)
    emit_wire_shl_i64(wfn, bits, "16", shifted)
    emit_wire_trunc_i64_i32(wfn, bits32, shifted)
    emit_wire_bitcast_i32_f32(wfn, raw32, bits32)
    return typed_value(:raw_f32, raw32)
  if elem_type == :typed_array_f16
    bits16 = next_temp(wfn)
    half = next_temp(wfn)
    raw32 = next_temp(wfn)
    emit_wire_trunc_i64_i16(wfn, bits16, bits)
    emit_wire_bitcast_i16_f16(wfn, half, bits16)
    emit_wire_fpext_f16_f32(wfn, raw32, half)
    return typed_value(:raw_f32, raw32)
  raw64 = next_temp(wfn)
  emit_wire_bitcast_i64_f64(wfn, raw64, bits)
  typed_value(:raw_f64, raw64)

# -- Unary ops --

-> lower_unary_op(ctx, node)
  wfn = ctx[:func]
  if node.op == :DEREF
    return lower_expression(ctx, node.operand)

  if node.operand != nil && ast_kind(node.operand) == :int
    if node.op == :MINUS
      # Fold into a negated integer literal and reuse lower_int, so the
      # i48/i64/BigInt promotion (no truncation) applies to `-<literal>` too.
      opraw = node.operand.raw
      neg_raw = opraw
      if opraw != nil
        # A number in another base is negated by value: "-0x..." reads as
        # digits below, without its sign.
        if !decimal_int_literal?(opraw)
          negated = 0 - node.operand.value
          return lower_int(ctx, Tungsten:AST:Int.new(negated, nil, "" + negated.to_s()))
        neg_raw = "-" + opraw
      return lower_int(ctx, Tungsten:AST:Int.new(0 - node.operand.value, node.operand.format, neg_raw))
    if node.op == :PLUS
      return lower_int(ctx, node.operand)

  # Integer-scalar `-x` desugars to `0 - x` so the binary machinery's
  # native/raw/guarded arms apply — the generic path below boxes the
  # operand and calls the polymorphic w_neg, measured 4-9x slower in
  # tight loops (worst on ## i32). Scope is deliberate:
  #   - machine ints and boxed :int only. The guarded/binary w_sub
  #     fallback matches w_neg's promotion semantics exactly.
  #   - floats KEEP w_neg: `0.0 - x` turns +0.0 into +0.0 where negation
  #     must produce -0.0.
  #   - bigints KEEP w_neg: it is the O(1) tag-flip alias; `0 - x` would
  #     route w_sub's promotion arm and allocate.
  #   - objects KEEP w_neg: they dispatch `-@`; `0 - obj` has no
  #     reverse-operand dispatch.
  if node.op == :MINUS && node.operand != nil
    ut = infer_type(node.operand, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    if ut != nil && !is_bigint_type(ut) && (ut == :int || ut in (:raw_int :raw_i64 :raw_u64) || is_machine_int_type(ut))
      return lower_binary_op(ctx, Tungsten:AST:BinaryOp.new(Tungsten:AST:Int.new(0, nil, "0"), :MINUS, node.operand))

  operand = lower_expression(ctx, node.operand)
  operand_reg = ensure_i64_value(wfn, operand)

  if node.op == :MINUS
    temp = next_temp(wfn)
    # A BigInt-typed operand: the negation is an O(1) shared-mark + sign
    # flip alias. Guard on the tag (the slot may hold a demoted int) and
    # skip the polymorphic entry's kind ladder.
    if ut != nil && (ut == :BigInt || is_bigint_type(ut)) && env("TUNGSTEN_BIGINT_TYPED_NEG") != "0"
      ng_entry = overload_exact_tag_entry("BigInt")
      ng_m = next_temp(wfn)
      emit_wire_and_i64(wfn, operand_reg, ng_entry[:mask], ng_m)
      ng_c = next_temp(wfn)
      emit_wire_icmp_i64(wfn, ng_m, "eq", ng_entry[:tag], ng_c)
      ng_fast_label = next_label(wfn, "tneg.fast")
      ng_slow_label = next_label(wfn, "tneg.slow")
      ng_done_label = next_label(wfn, "tneg.done")
      ng_slot = ensure_var_slot(wfn, "__tneg." + ng_done_label)
      emit_wire_cond_br(wfn, ng_c, ng_slow_label, nil, ng_fast_label)
      start_block(wfn, ng_fast_label)
      ng_fast = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [operand_reg], nil, nil, "w_bigint_negate_alias", nil, nil, ng_fast)
      emit_wire_store_i64(wfn, ng_slot, ng_fast)
      emit_wire_br(wfn, ng_done_label, nil, nil)
      start_block(wfn, ng_slow_label)
      ng_slow = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [operand_reg], nil, nil, "w_neg", nil, nil, ng_slow)
      emit_wire_store_i64(wfn, ng_slot, ng_slow)
      emit_wire_br(wfn, ng_done_label, nil, nil)
      start_block(wfn, ng_done_label)
      ng_res = next_temp(wfn)
      emit_wire_load_i64(wfn, ng_slot, ng_res)
      return typed_value(:i64, ng_res)
    emit_wire_call_direct_i64(wfn, nil, [operand_reg], nil, nil, "w_neg", nil, nil, temp)
    return typed_value(:i64, temp)

  # Fallback for unknown unary ops
  typed_value(:i64, operand_reg)

# -- Short-circuit boolean --

# Flatten a right-associated OR tree into a flat arm list.
# Returns nil if the node isn't a pure :or tree.
-> flatten_or_chain(node)
  if node == nil || ast_kind(node) != :or
    return nil
  arms = []
  flatten_or_into(node, arms)
  arms

-> flatten_or_into(node, arms)
  if ast_kind(node) == :or
    flatten_or_into(node.left, arms)
    flatten_or_into(node.right, arms)
  else
    arms.push(node)

# Structural equality over AST hashes for the homogeneity
# check. Only handles the node shapes that the peephole can realistically
# hoist: vars, ivars, cvars, simple binary ops, calls with pure args,
# and literals. Returns true if both nodes are the same expression.
-> ast_structurally_equal?(a, b)
  if a == nil || b == nil
    return a == b
  if ast_kind(a) != ast_kind(b)
    return false
  t = ast_kind(a)
  if t == :var
    return a.name == b.name
  if t in (:ivar :cvar :gvar)
    return a.name == b.name
  if t == :int
    return a.value == b.value
  if t == :string
    return a.value == b.value
  if t == :binary_op
    if a.op != b.op
      return false
    if !ast_structurally_equal?(a.left, b.left)
      return false
    return ast_structurally_equal?(a.right, b.right)
  if t == :unary_op
    if a.op != b.op
      return false
    return ast_structurally_equal?(a.operand, b.operand)
  if t == :call
    if a.name != b.name
      return false
    if !ast_structurally_equal?(a.receiver, b.receiver)
      return false
    args_a = a.args
    args_b = b.args
    if args_a == nil || args_b == nil
      return args_a == args_b
    if args_a.size() != args_b.size()
      return false
    i = 0
    while i < args_a.size()
      if !ast_structurally_equal?(args_a[i], args_b[i])
        return false
      i += 1
    return true
  # Conservative default: unknown shapes are not equal
  false

# Check whether a flat arm list is `lhs == c1, lhs == c2, ..., lhs == ck`
# with structurally identical lhs across all arms and integer-literal rhs
# that fit in the 48-bit nanbox int range. Returns {lhs, consts} if
# homogeneous, nil otherwise.
-> homogeneous_eq_chain?(arms)
  if arms == nil || arms.size() < 3
    return nil
  first = arms[0]
  if ast_kind(first) != :binary_op || first.op != :EQ
    return nil
  if first.right == nil || ast_kind(first.right) != :int
    return nil
  first_val = first.right.value
  if first_val > 140737488355327 || first_val < -140737488355328
    return nil
  shared_lhs = first.left
  consts = [first_val]
  i = 1
  while i < arms.size()
    arm = arms[i]
    if ast_kind(arm) != :binary_op || arm.op != :EQ
      return nil
    if arm.right == nil || ast_kind(arm.right) != :int
      return nil
    val = arm.right.value
    if val > 140737488355327 || val < -140737488355328
      return nil
    if !ast_structurally_equal?(arm.left, shared_lhs)
      return nil
    consts.push(val)
    i += 1
  {lhs: shared_lhs, consts: consts}

-> lower_short_circuit(ctx, node, kind)
  wfn = ctx[:func]

  # Peephole: homogeneous OR chain → hoisted LHS chain.
  # Detects `a == c1 || a == c2 || a == c3 [|| ...]` with structurally
  # identical LHS and integer-constant RHS, and lowers to a hoisted
  # form where the LHS is evaluated exactly once. This fixes a
  # correctness issue in the older naive in-operator lowering where
  # a side-effecting LHS (e.g., a method call) would be evaluated
  # multiple times.
  #
  # A future commit (gated on the raw i64 default) will
  # replace the hoisted comparison chain with a single bitmap test on
  # the raw integer, for the common case where the constants fit in
  # a u64 window. The recognition machinery (flatten_or_chain,
  # ast_structurally_equal?, homogeneous_eq_chain?) is reused.
  if kind == :or
    arms = flatten_or_chain(node)
    if arms != nil
      match = homogeneous_eq_chain?(arms)
      if match != nil
        return lower_hoisted_eq_chain(ctx, match[:lhs], match[:consts])

  # Allocate result slot before any branching
  result_ptr = ensure_var_slot(wfn, "__sc_result." + next_label(wfn, "sc"))

  # Evaluate LHS
  lhs = lower_expression(ctx, node.left)

  # If LHS is already an i1 (inline comparison), use it for the branch
  # decision directly. We still need to nanbox it once for the result
  # slot because `a && b` / `a || b` can return the raw LHS value — but
  # a bool-returning LHS always stores as `true`/`false`, which is
  # exactly what nanbox_bool emits for an i1.
  if lhs[:type] == :i1
    lhs_bool = lhs[:value]
    lhs_reg = next_temp(wfn)
    emit_wire_nanbox_bool(wfn, lhs_reg, lhs_bool)
  else
    lhs_reg = ensure_i64_value(wfn, lhs)
    lhs_bool = next_temp(wfn)
    emit_wire_truthy_inline(wfn, lhs_bool, lhs_reg)

  # Store LHS as default result (used if we short-circuit)
  emit_wire_store_i64(wfn, result_ptr, lhs_reg)

  rhs_label = next_label(wfn, "sc.rhs")
  end_label = next_label(wfn, "sc.end")

  if kind == :and
    # AND: truthy LHS → evaluate RHS; falsy → short-circuit with LHS
    emit_wire_cond_br(wfn, lhs_bool, end_label, nil, rhs_label)
  else
    # OR: truthy LHS → short-circuit with LHS; falsy → evaluate RHS
    emit_wire_cond_br(wfn, lhs_bool, rhs_label, nil, end_label)

  # RHS block: evaluate and overwrite result
  start_block(wfn, rhs_label)
  rhs = lower_expression(ctx, node.right)
  rhs_reg = ensure_i64_value(wfn, rhs)
  emit_wire_store_i64(wfn, result_ptr, rhs_reg)
  emit_wire_br(wfn, end_label, nil, nil)

  # End block: load merged result
  start_block(wfn, end_label)
  result = next_temp(wfn)
  emit_wire_load_i64(wfn, result_ptr, result)
  typed_value(:i64, result)

-> lower_not(ctx, node)
  wfn = ctx[:func]
  operand = lower_expression(ctx, node.operand)

  # Inline comparisons already produce i1 — skip the i1 → nanbox_bool →
  # truthy_inline round trip and feed the i1 straight into not_i1.
  if operand[:type] == :i1
    bool_val = operand[:value]
  else
    operand_reg = ensure_i64_value(wfn, operand)
    bool_val = next_temp(wfn)
    emit_wire_truthy_inline(wfn, bool_val, operand_reg)

  negated = next_temp(wfn)
  emit_wire_not_i1(wfn, negated, bool_val)
  # Return the i1 directly so consumers that can branch on i1 (if,
  # while, elsif, short-circuit) avoid another round trip. Consumers
  # that need a WValue will nanbox via ensure_i64_value.
  typed_value(:i1, negated)

# Emit a homogeneous equality chain with a single
# evaluation of the LHS. All comparisons and OR reductions happen in
# the current basic block as a straight-line sequence — no branching,
# no multi-block control flow. This is safe because every comparison
# is a constant-rhs icmp with no side effects, so we can always
# evaluate all of them and OR the i1 results. LLVM's optimizer will
# typically lift this to a switch/bitmap at -O3 based on the constant
# spread.
#
# Keeping everything in one block sidesteps the store-load forwarding
# issue where a load-temp substitution from the entry block wouldn't
# propagate to branched-to iteration blocks.
-> lower_hoisted_eq_chain(ctx, lhs_node, consts)
  wfn = ctx[:func]

  # Evaluate the LHS ONCE.
  lhs_tv = lower_expression(ctx, lhs_node)
  lhs_reg = ensure_i64_value(wfn, lhs_tv)

  # Emit an icmp for each constant, collecting the i1 results.
  cmp_temps = []
  i = 0
  n = consts.size()
  while i < n
    c = consts[i]
    c_raw = c.to_i()
    # Compile-time nanboxed form of the integer constant c.
    # Range already checked in homogeneous_eq_chain? — all consts
    # here fit in the signed 48-bit range.
    nanboxed = (c_raw & 281474976710655) | -1688849860263936
    eq = next_temp(wfn)
    emit_wire_icmp_i64(wfn, lhs_reg, "eq", nanboxed.to_s(), eq)
    cmp_temps.push(eq)
    i += 1

  # Left-fold OR over the i1 results.
  acc = cmp_temps[0]
  j = 1
  while j < cmp_temps.size()
    new_acc = next_temp(wfn)
    emit_wire_or_i1(wfn, acc, cmp_temps[j], new_acc)
    acc = new_acc
    j += 1

  # Box the final i1 result to a wvalue bool.
  boxed = next_temp(wfn)
  emit_wire_nanbox_bool(wfn, boxed, acc)
  typed_value(:i64, boxed)

# `lhs in (a b c)` — membership test.
#
# Character tests lower to a single raw LHS plus straight-line icmps. Plain
# integer/hex membership desugars to a flat OR chain so it follows the same
# WValue peephole path as `a == b || a == c || ...`.
#
# Single-element form is rewritten to a plain == for clarity.
-> lower_in_test(ctx, node)
  lhs_node = node.lhs
  elements = node.elements

  if elements.size() == 1
    eq_node = Tungsten:AST:BinaryOp.new(lhs_node, :EQ, elements[0])
    return lower_expression(ctx, eq_node)

  lhs_type = infer_type(lhs_node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  if lhs_type == :char
    machine_type = lhs_type
    all_ints = true
    i = 0
    while i < elements.size()
      et = infer_type(elements[i], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      if !is_integer_like_type(et)
        all_ints = false
        break
      machine_type = machine_int_result_type(machine_type, et)
      if machine_type == :char
        machine_type = :i64
      i += 1

    if all_ints && machine_type != nil
      lhs_raw = lower_machine_int_expression(ctx, lhs_node, machine_type)
      acc = nil
      i = 0
      while i < elements.size()
        rhs_raw = lower_machine_int_expression(ctx, elements[i], machine_type)
        cmp = next_temp(ctx[:func])
        emit_machine_cmp(ctx[:func], machine_type, lhs_raw, "eq", rhs_raw, cmp)
        if acc == nil
          acc = cmp
        else
          merged = next_temp(ctx[:func])
          emit_wire_or_i1(ctx[:func], acc, cmp, merged)
          acc = merged
        i += 1
      return typed_value(:i1, acc)

  wfn = ctx[:func]
  no_slab = ctx[:mod][:no_static_slab] == true
  all_fast_str = true
  all_i48_int = true
  i = 0
  while i < elements.size()
    el = elements[i]
    if el == nil || !is_ast_node?(el)
      all_fast_str = false
      all_i48_int = false
      break
    ek = ast_kind(el)
    if ek in (:string :symbol)
      all_i48_int = false
      elen = utf8_byte_length(el.value.to_s())
      if elen > 61 || (elen > 5 && no_slab)
        all_fast_str = false
    elsif ek == :int
      all_fast_str = false
      ev = el.value
      if ev > 140737488355327 || ev < -140737488355328
        all_i48_int = false
    else
      all_fast_str = false
      all_i48_int = false
      break
    i += 1

  if all_i48_int
    lhs_tv = lower_expression(ctx, lhs_node)
    lhs_reg = ensure_i64_value(wfn, lhs_tv)
    acc = nil
    i = 0
    while i < elements.size()
      c_raw = elements[i].value.to_i()
      nanboxed = (c_raw & 281474976710655) | -1688849860263936
      cmp = next_temp(wfn)
      emit_wire_icmp_i64(wfn, lhs_reg, "eq", nanboxed.to_s(), cmp)
      if acc == nil
        acc = cmp
      else
        merged = next_temp(wfn)
        emit_wire_or_i1(wfn, acc, cmp, merged)
        acc = merged
      i += 1
    return typed_value(:i1, acc)

  if all_fast_str
    lhs_tv = lower_expression(ctx, lhs_node)
    lhs_reg = ensure_i64_value(wfn, lhs_tv)
    acc = nil
    i = 0
    while i < elements.size()
      lit_tv = lower_expression(ctx, elements[i])
      lit_reg = ensure_i64_value(wfn, lit_tv)
      sv = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [lhs_reg, lit_reg], nil, nil, "__w_streq_fast", nil, nil, sv)
      cmp = next_temp(wfn)
      emit_wire_icmp_i64(wfn, sv, "eq", w_true.to_s(), cmp)
      if acc == nil
        acc = cmp
      else
        merged = next_temp(wfn)
        emit_wire_or_i1(wfn, acc, cmp, merged)
        acc = merged
      i += 1
    return typed_value(:i1, acc)

  # Build the OR chain bottom-up: a == e0 || a == e1 || a == e2 ...
  if lhs_node != nil && is_ast_node?(lhs_node) && ast_kind(lhs_node) != :var
    lhs_var = "__in_lhs." + next_label(wfn, "in")
    lhs_ptr = ensure_var_slot(wfn, lhs_var)
    lhs_tv = lower_expression(ctx, lhs_node)
    lhs_reg = ensure_i64_value(wfn, lhs_tv)
    emit_wire_store_i64(wfn, lhs_ptr, lhs_reg)
    if lhs_type != nil && lhs_type != :float && !is_machine_float_type(lhs_type) && !is_machine_int_type(lhs_type)
      ctx[:var_types][lhs_var] = lhs_type
    lhs_node = Tungsten:AST:Var.new(lhs_var)
  chain = Tungsten:AST:BinaryOp.new(lhs_node, :EQ, elements[0])
  i = 1
  while i < elements.size()
    arm = Tungsten:AST:BinaryOp.new(lhs_node, :EQ, elements[i])
    chain = Tungsten:AST:Or.new(chain, arm)
    i += 1
  lower_expression(ctx, chain)

# ---------------------------------------------------------------------------
# Fused elementwise lowering with automatic backend selection.
#
# A tree of typed elementwise ops — `(x .* a .+ b).sin() .+ c` or
# `(xi .* 3 .+ 17) .- 5` — historically lowered to one runtime kernel call
# per node, each allocating a full temporary array. Float trees compute as
# f64 (with f32 loads/stores where required); fixed-width integer trees
# compute as wrapping i64 and truncate to the lhs dtype on store. The whole
# tree collapses into ONE loop: load leaves, apply raw ops, store. No
# temporaries, no boxing, and the loop body is plain scalar IR for LLVM's
# vectorizer (-fveclib turns float libm calls into vector calls).
#
# The loop body is ALSO outlined into a worker function
#     i64 __w_fuse_worker_N(i64 blk, i64 lo, i64 hi)
# and the site gates on runtime size (w_fused_should_mt): below the measured
# threshold the loop runs inline single-core; at/above it the runtime
# partitions [0, n) across OS threads (w_fused_parallel_run). Thresholds are
# from the size sweep in doc/scientific-computing/fusion.md; TUNGSTEN_FUSED_*
# env vars override. The arg block is an i64[] of
#     [out WValue, leaf-array WValues..., scalar f64 bit patterns...]
#
# Anything outside the fusable shape returns nil and falls back to the
# kernel path, so kernel semantics are preserved exactly: lhs must be
# array-valued, rhs arrays must match the lhs size (same raise text via
# w_elementwise_size_check), and scalars broadcast. Mixed float/integer trees,
# packed 4-bit arrays, and unsupported shapes keep the runtime kernels.
#
# Fusion triggers only when it wins: a libm node in the tree (vector sin
# beats a scalar kernel loop) or ≥2 elementwise ops (temporaries saved).
# A single bare DOT op keeps the already-SIMD runtime kernel.

-> fuse_ew_operator(op)
  case op
  when :DOT_PLUS then ".+"
  when :DOT_MINUS then ".-"
  when :DOT_STAR then ".*"
  when :DOT_SLASH then "./"
  when :DOT_PIPE then ".|"
  when :DOT_AMP then ".&"
  when :DOT_CARET then ".^"
  when :DOT_LSHIFT then ".<<"
  when :DOT_RSHIFT then ".>>"

# One record per actual fusion attempt, including a nested tree lowered after
# its parent declined. Do not retain the AST, context or WIRE in the report.
-> fuse_ew_decision(ctx, node)
  path = ctx[:optimization_source]
  if path == nil
    path = ctx[:source_path]
  source = ctx[:mod][:source_path]
  if path == nil || (path != source && file_expand_path(path) != file_expand_path(source))
    return nil
  f = ctx[:func]
  site = {file: path, method: f[:source_method], class_name: f[:source_class],
          block: current_block(f)[:label], line: node.line, column: node.col,
          location_kind: "operator", target: nil}
  if ast_kind(node) == :call
    site[:location_kind] = "call"
    site[:target] = node.name
  else
    site[:target] = fuse_ew_operator(node.op)
  if site[:line] == nil
    site[:line] = f[:source_line]
    site[:location_kind] = "function"
  assignment = ctx[:optimization_assignment]
  if assignment != nil && wvalue_bits(assignment.value) == wvalue_bits(node) && ast_kind(assignment.target) == :var
    site[:destination] = assignment.target.name
  ctx[:mod][:elementwise_decisions].push(site)
  site

-> fuse_ew_reject(site, reason, operand_type = nil)
  if site != nil
    site[:rejection] = reason
    site[:operand_type] = operand_type
  nil

-> fuse_ew_reuse_rejection(ctx, node, site)
  name = site[:destination]
  if name == nil
    return :no_destination
  if ctx[:func][:source_kind] == :entry
    return :top_level
  if ast_get(node, :auto_reuse_target) == true
    return :no_previous_buffer
  proofs = ctx[:reuse_proofs]
  if proofs == nil || proofs[name] == nil
    return :no_fresh_seed
  proof = proofs[name]
  if proof[:rejection] == :no_fresh_seed
    return :no_fresh_seed
  if wvalue_bits(proof[:seed]) == wvalue_bits(ctx[:optimization_assignment])
    return :first_assignment
  if proof[:rejection] != nil
    return proof[:rejection]
  :no_previous_buffer

# Classify `node` into a fusion spec tree, or nil if not fusable.
#   {cls: :dot,    op:, left:, right:, odt:, ops:, libm:}
#   {cls: :libm,   name:, recv:, odt:, ops:, libm:}
#   {cls: :arr,    node:, etype:, odt:}   — typed-array leaf
#   {cls: :scalar, node:, stype:}         — numeric scalar leaf
# odt is the node's OUTPUT dtype under kernel semantics: a DOT op inherits
# its lhs dtype (array_elementwise_into: out ebits = lhs ebits), and the
# libm array methods always produce f64 (array_map_f64 allocates -64
# regardless of input). Leaves may mix f32/f64 — kernels read either into
# doubles — so computation is f64 throughout; only loads and the final
# store are dtype-specific.
-> fuse_ew_analyze(ctx, node, site)
  k = ast_kind(node)
  if k == :binary_op && node.op in (:DOT_PLUS :DOT_MINUS :DOT_STAR :DOT_SLASH :DOT_PIPE :DOT_AMP :DOT_CARET :DOT_LSHIFT :DOT_RSHIFT)
    l = fuse_ew_analyze(ctx, node.left, site)
    # Kernel semantics: the lhs of a DOT op must be array-valued.
    if l == nil
      return nil
    if l[:cls] == :scalar
      return fuse_ew_reject(site, :scalar_lhs)
    r = fuse_ew_analyze(ctx, node.right, site)
    if r == nil
      return nil
    mode = l[:mode]
    if mode == :float
      if !(node.op in (:DOT_PLUS :DOT_MINUS :DOT_STAR :DOT_SLASH))
        return fuse_ew_reject(site, :float_bitwise)
      if r[:cls] != :scalar && r[:mode] != :float
        return fuse_ew_reject(site, :mixed_arrays)
    elsif mode == :int
      if r[:cls] == :scalar
        if r[:smode] != :int
          return fuse_ew_reject(site, :integer_float_scalar)
      elsif r[:mode] != :int
        return fuse_ew_reject(site, :mixed_arrays)
    else
      return fuse_ew_reject(site, :unknown_type)
    return {cls: :dot, op: node.op, left: l, right: r, odt: l[:odt], mode: mode, ops: l[:ops] + r[:ops] + 1, libm: l[:libm] + r[:libm]}
  if k == :call && node.receiver != nil && node.name != nil && node.name in ("sin" "cos" "sqrt" "exp" "log" "tan")
    argc = 0
    if node.args != nil
      argc = node.args.size()
    if argc == 0
      rcv = fuse_ew_analyze(ctx, node.receiver, site)
      if rcv == nil
        return nil
      # Scalar receivers (Float#sin etc.) keep normal dispatch.
      if rcv[:cls] != :scalar && rcv[:mode] == :float
        if site != nil
          site[:math_method] = node.name
        return {cls: :libm, name: node.name, recv: rcv, odt: :f64, mode: :float, ops: rcv[:ops], libm: rcv[:libm] + 1}
    return fuse_ew_reject(site, :unsupported_math)
  t = infer_type(node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  if t == :typed_array_f64
    return {cls: :arr, node: node, etype: :f64, odt: :f64, mode: :float, ops: 0, libm: 0}
  if t == :typed_array_f32
    return {cls: :arr, node: node, etype: :f32, odt: :f32, mode: :float, ops: 0, libm: 0}
  if t in (:typed_array_i8 :typed_array_u8 :typed_array_i16 :typed_array_u16 :typed_array_i32 :typed_array_u32 :typed_array_i64 :typed_array_u64)
    et = typed_array_element_value_type(t)
    return {cls: :arr, node: node, etype: et, odt: et, mode: :int, ops: 0, libm: 0}
  if t == :float || t == :f64 || t == :f32
    return {cls: :scalar, node: node, stype: t, smode: :float, ops: 0, libm: 0}
  if is_integer_like_type(t)
    return {cls: :scalar, node: node, stype: t, smode: :int, ops: 0, libm: 0}
  if site != nil
    return fuse_ew_reject(site, is_typed_array_type?(t) ? :unsupported_dtype : :unknown_type, t)
  nil

# Per-element-type op/constant tables.
-> fuse_ew_elems_ptr_op(etype)
  if etype == :f32
    return :ta_f32_elems_ptr
  if etype == :f64
    return :ta_f64_elems_ptr
  :ta_int_elems_ptr

-> fuse_ew_load_op(etype)
  if etype == :f32
    return :load_f32_at
  if etype == :f64
    return :load_f64_at
  :load_int_at

-> fuse_ew_store_op(etype)
  if etype == :f32
    return :store_f32_at
  if etype == :f64
    return :store_f64_at
  :store_int_at

-> fuse_ew_alloc_bits(etype)
  case etype
  when :f32 then "-32"
  when :f64 then "-64"
  when :u8 then "8"
  when :i8 then "108"
  when :u16 then "16"
  when :i16 then "116"
  when :u32 then "32"
  when :i32 then "33"
  when :u64 then "64"
  when :i64 then "66"
  else nil

-> fuse_ew_ir_type(etype)
  if etype in (:i8 :u8)
    return "i8"
  if etype in (:i16 :u16)
    return "i16"
  if etype in (:i32 :u32)
    return "i32"
  "i64"

-> fuse_ew_int_kind(etype)
  etype in (:i8 :i16 :i32 :i64) ? :signed : :unsigned

-> fuse_ew_inst(op, temp, etype)
  if etype == :f32 || etype == :f64
    return wire_make_dynamic_1(op, :temp, temp)
  wire_make_dynamic_3(
    op,
    :kind, fuse_ew_int_kind(etype),
    :temp, temp,
    :type, fuse_ew_ir_type(etype)
  )

# Each unfused integer kernel stores its output before the parent kernel reads
# it. Preserve that observable fixed-width wrap/sign-extension at every tree
# node (not just at the final store); division and shifts do not commute with
# a deferred truncation.
-> fuse_ew_narrow_int(wfn, value, etype)
  if etype in (:i64 :u64)
    return value
  narrowed = next_temp(wfn)
  ni = fuse_ew_inst(:narrow_i64, narrowed, etype)
  ni[:value] = value
  emit_instruction(wfn, ni)
  narrowed

# Lower the tree's leaves once, in source (DFS in-order) evaluation order —
# the same order the unfused kernel path would evaluate them. Array leaves
# get their boxed reg stashed on the spec and are collected into `arrs`;
# scalar leaves are hoisted to raw f64/i64 and collected into `scls`.
-> fuse_ew_lower_leaves(ctx, spec, arrs, scls, mode)
  wfn = ctx[:func]
  cls = spec[:cls]
  if cls == :arr
    tv = lower_expression(ctx, spec[:node])
    spec[:reg] = ensure_i64_value(wfn, tv)
    spec[:ai] = arrs.size()
    arrs.push(spec)
    return nil
  if cls == :scalar
    tv = lower_expression(ctx, spec[:node])
    if mode == :int
      spec[:raw] = ensure_raw_i64(wfn, tv, spec[:stype])
    else
      spec[:raw] = ensure_raw_f64(wfn, tv)
    spec[:sj] = scls.size()
    spec[:compute] = mode
    scls.push(spec)
    return nil
  if cls == :libm
    fuse_ew_lower_leaves(ctx, spec[:recv], arrs, scls, mode)
    return nil
  fuse_ew_lower_leaves(ctx, spec[:left], arrs, scls, mode)
  fuse_ew_lower_leaves(ctx, spec[:right], arrs, scls, mode)
  nil

# Emit the per-element scalar computation for one loop iteration.
-> fuse_ew_emit_scalar(ctx, spec)
  wfn = ctx[:func]
  cls = spec[:cls]
  if cls == :arr
    return spec[:cur]
  if cls == :scalar
    return spec[:raw]
  if cls == :libm
    v = fuse_ew_emit_scalar(ctx, spec[:recv])
    temp = next_temp(wfn)
    emit_wire_call_libm_f64(wfn, nil, spec[:name], nil, temp, v)
    return temp
  l = fuse_ew_emit_scalar(ctx, spec[:left])
  r = fuse_ew_emit_scalar(ctx, spec[:right])
  if spec[:mode] == :int
    iop = :add_i64
    if spec[:op] == :DOT_MINUS
      iop = :sub_i64
    elsif spec[:op] == :DOT_STAR
      iop = :mul_i64
    elsif spec[:op] == :DOT_PIPE
      iop = :or_i64
    elsif spec[:op] == :DOT_AMP
      iop = :and_i64
    elsif spec[:op] == :DOT_CARET
      iop = :xor_i64
    elsif spec[:op] == :DOT_LSHIFT || spec[:op] == :DOT_RSHIFT
      # LLVM shifts poison the result for counts >= 64, while the runtime's
      # native targets mask register shift counts. Make that behavior defined.
      sh = next_temp(wfn)
      emit_wire_and_i64(wfn, r, "63", sh)
      iop = spec[:op] == :DOT_LSHIFT ? :shl_i64 : :ashr_i64
      r = sh
    elsif spec[:op] == :DOT_SLASH
      # Keep the runtime's zero-divisor result (0) without executing an LLVM
      # sdiv-by-zero. Define the two's-complement INT64_MIN/-1 case too.
      is_zero = next_temp(wfn)
      emit_wire_icmp_i64(wfn, r, "eq", "0", is_zero)
      is_min = next_temp(wfn)
      emit_wire_icmp_i64(wfn, l, "eq", "-9223372036854775808", is_min)
      is_neg_one = next_temp(wfn)
      emit_wire_icmp_i64(wfn, r, "eq", "-1", is_neg_one)
      is_overflow = next_temp(wfn)
      emit_wire_and_i1(wfn, is_min, is_neg_one, is_overflow)
      unsafe = next_temp(wfn)
      emit_wire_or_i1(wfn, is_zero, is_overflow, unsafe)
      safe_r = next_temp(wfn)
      emit_wire_select_i64(wfn, unsafe, r, safe_r, "1")
      quot = next_temp(wfn)
      emit_wire_sdiv_i64(wfn, l, safe_r, quot)
      overflow_result = next_temp(wfn)
      emit_wire_select_i64(wfn, is_overflow, quot, overflow_result, "-9223372036854775808")
      result = next_temp(wfn)
      emit_wire_select_i64(wfn, is_zero, overflow_result, result, "0")
      return fuse_ew_narrow_int(wfn, result, spec[:odt])
    temp = next_temp(wfn)
    emit_wire_int_binop(wfn, iop, l, r, temp)
    return fuse_ew_narrow_int(wfn, temp, spec[:odt])
  fop = :fadd_f64
  if spec[:op] == :DOT_MINUS
    fop = :fsub_f64
  elsif spec[:op] == :DOT_STAR
    fop = :fmul_f64
  elsif spec[:op] == :DOT_SLASH
    fop = :fdiv_f64
  temp = next_temp(wfn)
  emit_wire_float_binop(wfn, fop, float_inst_flags(ctx), l, r, temp)
  temp

# Emit the [lo, hi) element loop into ctx[:func]. arrs[k][:base] must hold
# element-base pointers valid in that function; scalar specs must have
# [:raw] set to in-function raw f64 temps. Computation is f64 throughout —
# f32 arrays fpext on load and fptrunc on store, matching the runtime
# kernels (which read f32 elements into doubles).
#
# ewsid: fusion-site id for scoped no-alias metadata, or nil to skip. On the
# fresh-output path the destination is a w_array_new_uninit_sized malloc that
# cannot alias ANY source array, but TBAA can't say so (all elements share
# warray_data), so -O3 emits per-source runtime overlap checks plus a
# duplicated scalar loop. Stamping the store `!alias.scope` and the source
# loads `!noalias` (one distinct scope per fusion site — emitter
# ewscope_md_defs) removes the memchecks. The `## reuse` path passes nil:
# its output buffer persists across calls and the freshness proof is the
# user's assertion, not the compiler's.
-> fuse_ew_emit_range_loop(ctx, spec, arrs, out_base, lo_val, hi_val, odt, ewsid = nil)
  wfn = ctx[:func]
  cond_label = next_label(wfn, "fuse.cond")
  body_label = next_label(wfn, "fuse.body")
  end_label = next_label(wfn, "fuse.end")
  i_slot = ensure_var_slot(wfn, "__fuse_i." + cond_label, "i64")
  emit_wire_store_i64(wfn, i_slot, lo_val)
  emit_wire_br(wfn, cond_label, nil, nil)
  start_block(wfn, cond_label)
  iv = next_temp(wfn)
  emit_wire_load_i64(wfn, i_slot, iv)
  cmp = next_temp(wfn)
  emit_wire_icmp_i64(wfn, iv, "slt", hi_val, cmp)
  emit_wire_cond_br(wfn, cmp, end_label, nil, body_label)
  start_block(wfn, body_label)
  bi_v = next_temp(wfn)
  emit_wire_load_i64(wfn, i_slot, bi_v)
  ai = 0
  while ai < arrs.size()
    cur = next_temp(wfn)
    li = fuse_ew_inst(fuse_ew_load_op(arrs[ai][:etype]), cur, arrs[ai][:etype])
    li[:ptr] = arrs[ai][:base]
    li[:index] = bi_v
    li[:ewscope] = ewsid
    emit_instruction(wfn, li)
    arrs[ai][:cur] = cur
    ai += 1
  result_raw = fuse_ew_emit_scalar(ctx, spec)
  stw = next_temp(wfn)
  si = fuse_ew_inst(fuse_ew_store_op(odt), stw, odt)
  si[:ptr] = out_base
  si[:index] = bi_v
  si[:value] = result_raw
  si[:ewscope] = ewsid
  emit_instruction(wfn, si)
  nxt = next_temp(wfn)
  emit_wire_add_i64(wfn, bi_v, "1", nxt)
  emit_wire_store_i64(wfn, i_slot, nxt)
  emit_wire_br(wfn, cond_label, nil, nil)
  start_block(wfn, end_label)
  nil

# Reserve a fixed raw i64 arg block in the function entry. Fused sites can sit
# inside source loops, so emitting an alloca at the use site would grow the
# stack once per iteration until the function returns. Entry placement gives
# each site one reusable block whose lifetime covers the synchronous CPU/GPU
# dispatch while avoiding the old boxed WArray header + zeroed heap payload.
-> fuse_ew_entry_arg_block(wfn, count)
  ptr = next_temp(wfn)
  entry = wfn[:blocks][0]
  old_instructions = entry[:instructions]
  new_instructions = [wire_make_alloca_array(count, ptr)]
  i = 0
  while i < old_instructions.size()
    new_instructions.push(old_instructions[i])
    i += 1
  entry[:instructions] = new_instructions
  ptr

# Store one i64 value into a raw arg block at a literal index.
-> fuse_ew_block_store(wfn, blk_ptr, count, idx, val_reg)
  slot = next_temp(wfn)
  emit_wire_gep_array(wfn, blk_ptr, count, idx, slot)
  emit_wire_store_ptr(wfn, slot, val_reg)
  nil

# ---- GPU offload (arithmetic-only f32 trees) ----
# The libm array methods promote to f64 output (kernel semantics), and MSL
# has no double at all, so only pure-arithmetic all-f32 trees are
# GPU-eligible. Their MSL kernel is generated here at compile time; the
# runtime (w_fused_gpu_run in metal.m) compiles it once per site, keeps
# cached buffers, and only fires above TUNGSTEN_FUSED_GPU_MIN elements.

-> fuse_ew_gpu_rejection(spec, arrs)
  if spec[:libm] != 0
    return :libm_promotes_f64
  if spec[:odt] != :f32
    return :non_f32_output
  ai = 0
  while ai < arrs.size()
    if arrs[ai][:etype] != :f32
      return :non_f32_input
    ai += 1
  nil

-> fuse_ew_msl_expr(spec)
  cls = spec[:cls]
  if cls == :arr
    return "a" + spec[:ai].to_s() + "\[i]"
  if cls == :scalar
    return "s\[" + spec[:sj].to_s() + "]"
  if cls == :libm
    return spec[:name] + "(" + fuse_ew_msl_expr(spec[:recv]) + ")"
  op_str = " + "
  if spec[:op] == :DOT_MINUS
    op_str = " - "
  elsif spec[:op] == :DOT_STAR
    op_str = " * "
  elsif spec[:op] == :DOT_SLASH
    op_str = " / "
  "(" + fuse_ew_msl_expr(spec[:left]) + op_str + fuse_ew_msl_expr(spec[:right]) + ")"

-> fuse_ew_msl_kernel(spec, n_arrs)
  out = StringBuffer(640)
  out << "#include <metal_stdlib>\nusing namespace metal;\nkernel void fuse("
  k = 0
  while k < n_arrs
    out << "device const float* a" + k.to_s() + " \[\[buffer(" + k.to_s() + ")]], "
    k += 1
  out << "device float* outb \[\[buffer(" + n_arrs.to_s() + ")]], "
  out << "constant float* s \[\[buffer(" + (n_arrs + 1).to_s() + ")]], "
  out << "constant uint& n \[\[buffer(" + (n_arrs + 2).to_s() + ")]], "
  out << "uint i \[\[thread_position_in_grid]]) {\n"
  out << "  if (i < n) outb\[i] = " + fuse_ew_msl_expr(spec) + ";\n}\n"
  out.to_s()

# Build the outlined worker for the parallel path. The spec's per-leaf
# bindings ([:base]/[:raw]) are temporarily rebound to worker-local temps
# (loaded from the arg block) and restored afterwards so the site's inline
# path still sees its own temps.
-> fuse_ew_build_worker(ctx, spec, arrs, scls, odt, sid, mode, ewsid = nil)
  mod = ctx[:mod]
  wname = "__w_fuse_worker_" + sid.to_s()
  wfn2 = build_function(wname, ["__fw_blk", "__fw_lo", "__fw_hi"], "i64", false, [])
  wfn2[:source_kind] = :fn_def
  wfn2[:source_method] = wname
  wfn2[:source_path] = ctx[:source_path]
  wfn2[:source_line] = 0
  mod[:functions].push(wfn2)

  saved_raw = []
  sj = 0
  while sj < scls.size()
    saved_raw.push(scls[sj][:raw])
    sj += 1
  saved_base = []
  ai = 0
  while ai < arrs.size()
    saved_base.push(arrs[ai][:base])
    ai += 1

  blk_ptr = next_temp(wfn2)
  emit_wire_inttoptr_i64(wfn2, blk_ptr, llvm_param_reg("__fw_blk"))
  out_wv = next_temp(wfn2)
  emit_wire_load_i64_at(wfn2, "0", blk_ptr, out_wv)
  ai = 0
  while ai < arrs.size()
    wv = next_temp(wfn2)
    emit_wire_load_i64_at(wfn2, (1 + ai).to_s(), blk_ptr, wv)
    base = next_temp(wfn2)
    pi = fuse_ew_inst(fuse_ew_elems_ptr_op(arrs[ai][:etype]), base, arrs[ai][:etype])
    pi[:value] = wv
    emit_instruction(wfn2, pi)
    arrs[ai][:base] = base
    ai += 1
  sj = 0
  while sj < scls.size()
    raw = next_temp(wfn2)
    idx_s = (1 + arrs.size() + sj).to_s()
    if mode == :int
      emit_wire_load_i64_at(wfn2, idx_s, blk_ptr, raw)
    else
      emit_wire_load_f64_at(wfn2, idx_s, blk_ptr, raw)
    scls[sj][:raw] = raw
    sj += 1
  out_base = next_temp(wfn2)
  opi = fuse_ew_inst(fuse_ew_elems_ptr_op(odt), out_base, odt)
  opi[:value] = out_wv
  emit_instruction(wfn2, opi)

  saved_func = ctx[:func]
  ctx[:func] = wfn2
  fuse_ew_emit_range_loop(ctx, spec, arrs, out_base, llvm_param_reg("__fw_lo"), llvm_param_reg("__fw_hi"), odt, ewsid)
  ctx[:func] = saved_func

  emit_wire_ret_i64(wfn2, nil, "0")
  finalize_function(wfn2)

  sj = 0
  while sj < scls.size()
    scls[sj][:raw] = saved_raw[sj]
    sj += 1
  ai = 0
  while ai < arrs.size()
    arrs[ai][:base] = saved_base[ai]
    ai += 1
  wname

# Entry point: fuse `node` if it is a worthwhile elementwise tree.
# Returns the result typed_value, or nil to fall back to the kernel path.
-> try_fuse_elementwise(ctx, node)
  site = nil
  if ctx[:mod][:elementwise_decisions] != nil
    site = fuse_ew_decision(ctx, node)
  spec = fuse_ew_analyze(ctx, node, site)
  if spec == nil
    return nil
  if spec[:cls] != :dot && spec[:cls] != :libm
    return fuse_ew_reject(site, :not_elementwise)
  if spec[:libm] == 0 && spec[:ops] < 2
    return fuse_ew_reject(site, :single_operator)
  odt = spec[:odt]
  if odt == nil
    return fuse_ew_reject(site, :unknown_type)
  wfn = ctx[:func]
  arrs = []
  scls = []
  fuse_ew_lower_leaves(ctx, spec, arrs, scls, spec[:mode])
  if arrs.size() == 0
    return fuse_ew_reject(site, :no_array_input)
  arr0 = arrs[0]
  size_reg = next_temp(wfn)
  emit_wire_ta_size_raw(wfn, size_reg, arr0[:reg])
  ai = 1
  while ai < arrs.size()
    chk = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [arr0[:reg], arrs[ai][:reg]], nil, nil, "w_elementwise_size_check", nil, nil, chk)
    ai += 1
  out_reg = next_temp(wfn)
  # Scope analysis can prove that the value currently bound to the assignment
  # target is a unique, dying typed array. Consume that allocation only for
  # the exact top-level RHS node that was marked; nested fused subexpressions
  # in an otherwise non-fusable RHS are deliberately ineligible.
  auto_reuse = ctx[:fused_reuse_value] != nil && ast_get(node, :auto_reuse_target) == true
  # `y = <fused expr> ## reuse` — per-site persistent output buffer (same
  # user-assertion contract as `f64[n] ## reuse`). A stable output base
  # also lets the GPU tier cache its zero-copy wrap across executions.
  if ast_get(node, :reuse_safe) == true
    if site != nil
      site[:reuse] = :explicit_reuse
    rs_id = ctx[:mod][:next_reuse_site]
    ctx[:mod][:next_reuse_site] = rs_id + 1
    rs_name = "reuse.site." + rs_id.to_s()
    ctx[:mod][:reuse_sites].push(rs_name)
    emit_wire_call_fused_out_reuse(wfn, fuse_ew_alloc_bits(odt), size_reg, rs_name, out_reg)
  elsif auto_reuse
    if site != nil
      site[:reuse] = :unique_destination
    emit_wire_call_direct_i64(wfn, nil, [ctx[:fused_reuse_value], fuse_ew_alloc_bits(odt), size_reg], nil, nil, "w_fused_out_reuse_value_or_new", nil, nil, out_reg)
  else
    if site != nil
      site[:reuse] = fuse_ew_reuse_rejection(ctx, node, site)
    emit_wire_call_direct_i64(wfn, nil, [fuse_ew_alloc_bits(odt), size_reg], nil, nil, "w_array_new_uninit_sized", nil, nil, out_reg)

  sid = ctx[:mod][:next_fuse_site]
  if sid == nil
    sid = 0
  ctx[:mod][:next_fuse_site] = sid + 1
  # Scoped no-alias metadata only where the output is THIS SITE's fresh
  # malloc. A `## reuse` buffer persists across calls, and automatic reuse
  # may intentionally alias an RHS leaf (`y = y .* 2 .+ 1`), so skip it on
  # both reuse paths. Scope IDs are per-function (0, 1, 2, ...): scoped-noalias
  # is intra-function and LLVM's inliner clones callee scopes, so the outlined
  # worker always uses slot 0 and the caller numbers its own fresh sites from 0.
  # Fixed IDs keep rendered LLVM independent of emit order (cache-safe).
  ewsid = nil
  worker_ewsid = nil
  if ast_get(node, :reuse_safe) != true && !auto_reuse
    ewsid = wfn[:ewscope_next] == nil ? 0 : wfn[:ewscope_next]
    wfn[:ewscope_next] = ewsid + 1
    worker_ewsid = 0
  worker_name = fuse_ew_build_worker(ctx, spec, arrs, scls, odt, sid, spec[:mode], worker_ewsid)

  mt_label = next_label(wfn, "fuse.mt")
  st_label = next_label(wfn, "fuse.st")
  done_label = next_label(wfn, "fuse.done")
  # Libm-heavy trees amortize worker activation at smaller shapes and scale to
  # the full pool sooner than bandwidth-bound arithmetic trees. The runtime's
  # measured threshold table uses this one-bit work class.
  work_class = spec[:libm] > 0 ? "1" : "0"
  mt_reg = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [size_reg, work_class], nil, nil, "w_fused_should_mt", nil, nil, mt_reg)
  mt_cmp = next_temp(wfn)
  emit_wire_icmp_i64(wfn, mt_reg, "ne", "0", mt_cmp)
  emit_wire_cond_br(wfn, mt_cmp, st_label, nil, mt_label)

  start_block(wfn, mt_label)
  nslots = 1 + arrs.size() + scls.size()
  blk_ptr = fuse_ew_entry_arg_block(wfn, nslots)
  fuse_ew_block_store(wfn, blk_ptr, nslots, 0, out_reg)
  ai = 0
  while ai < arrs.size()
    fuse_ew_block_store(wfn, blk_ptr, nslots, 1 + ai, arrs[ai][:reg])
    ai += 1
  sj = 0
  while sj < scls.size()
    bits = scls[sj][:raw]
    if spec[:mode] != :int
      bits = next_temp(wfn)
      emit_wire_bitcast_f64_i64(wfn, bits, scls[sj][:raw])
    fuse_ew_block_store(wfn, blk_ptr, nslots, 1 + arrs.size() + sj, bits)
    sj += 1
  blk_addr = next_temp(wfn)
  emit_wire_ptr_to_i64(wfn, blk_addr, blk_ptr)
  gpu_rejection = fuse_ew_gpu_rejection(spec, arrs)
  if site != nil
    site[:output_type] = odt
    site[:gpu_rejection] = gpu_rejection
  if gpu_rejection == nil
    mtcpu_label = next_label(wfn, "fuse.mtcpu")
    msl_tv = lower_string(ctx, Tungsten:AST:String.new(fuse_ew_msl_kernel(spec, arrs.size())))
    msl_reg = ensure_i64_value(wfn, msl_tv)
    gpu_reg = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [sid.to_s(), msl_reg, blk_addr, arrs.size().to_s(), scls.size().to_s(), size_reg], nil, nil, "w_fused_gpu_run", nil, nil, gpu_reg)
    gpu_cmp = next_temp(wfn)
    emit_wire_icmp_i64(wfn, gpu_reg, "ne", "0", gpu_cmp)
    emit_wire_cond_br(wfn, gpu_cmp, mtcpu_label, nil, done_label)
    start_block(wfn, mtcpu_label)
  fn_addr = next_temp(wfn)
  emit_wire_fn_addr_i64(wfn, worker_name, fn_addr)
  run_reg = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [fn_addr, blk_addr, size_reg, work_class], nil, nil, "w_fused_parallel_run", nil, nil, run_reg)
  emit_wire_br(wfn, done_label, nil, nil)

  start_block(wfn, st_label)
  out_base = next_temp(wfn)
  opi = fuse_ew_inst(fuse_ew_elems_ptr_op(odt), out_base, odt)
  opi[:value] = out_reg
  emit_instruction(wfn, opi)
  ai = 0
  while ai < arrs.size()
    base = next_temp(wfn)
    pi = fuse_ew_inst(fuse_ew_elems_ptr_op(arrs[ai][:etype]), base, arrs[ai][:etype])
    pi[:value] = arrs[ai][:reg]
    emit_instruction(wfn, pi)
    arrs[ai][:base] = base
    ai += 1
  fuse_ew_emit_range_loop(ctx, spec, arrs, out_base, "0", size_reg, odt, ewsid)
  emit_wire_br(wfn, done_label, nil, nil)

  start_block(wfn, done_label)
  typed_value(:i64, out_reg)

# One registry for Math intrinsics that have both a native implementation and,
# in some cases, a source-level fallback in core/math.w. Static source dispatch
# must not shadow a matching intrinsic: the same lookup drives precedence and
# the boxed runtime call, so adding a fallback cannot silently change codegen.
# Lives here (not method_call.w) so lower_call — earlier in the worker chain —
# can consult it for `use math/globals` alias calls.
-> math_intrinsic_runtime_name(name, arity)
  if arity == 1
    if name == "exp"
      return "w_math_exp"
    if name == "log"
      return "w_math_log"
    if name == "expm1"
      return "w_math_expm1"
    if name == "log1p"
      return "w_math_log1p"
    if name == "sin"
      return "w_math_sin"
    if name == "cos"
      return "w_math_cos"
    if name == "tan"
      return "w_math_tan"
    if name == "asin"
      return "w_math_asin"
    if name == "acos"
      return "w_math_acos"
    if name == "atan"
      return "w_math_atan"
    if name == "cbrt"
      return "w_math_cbrt"
    if name == "sqrt"
      return "w_math_sqrt"
    if name == "floor"
      return "w_math_floor"
    if name == "ceil"
      return "w_math_ceil"
    if name == "round"
      return "w_math_round"
    if name == "abs"
      return "w_math_abs"
  if arity == 2
    if name == "pow"
      return "w_math_pow"
    if name == "ldexp"
      return "w_math_ldexp"
    if name == "atan2"
      return "w_math_atan2"
    if name == "hypot"
      return "w_math_hypot"
  nil

# Shared Math-intrinsic call lowering, used by the `Math.<name>` receiver
# branch (method_call.w) and by bare calls to registered `use math/globals`
# aliases (calls.w). Raw operands go straight to libm (call_libm_f64),
# skipping the box -> w_math_* -> unbox -> re-box round-trip; boxed WValues
# keep the runtime path, which resolves Int/Float dynamically. Returns nil
# for shapes the intrinsic path doesn't cover (caller falls back).
-> lower_math_intrinsic_call(ctx, method_name, math_runtime, args)
  wfn = ctx[:func]
  if args.size() == 1
    arg_val = lower_expression(ctx, args[0])
    if arg_val[:type] in (:raw_f64 :raw_f32 :raw_int :raw_i64 :raw_u64)
      libm_name = method_name
      if method_name == "abs"
        libm_name = "fabs"
      arg_raw = ensure_raw_f64(wfn, arg_val)
      temp = next_temp(wfn)
      emit_wire_call_libm_f64(wfn, nil, libm_name, nil, temp, arg_raw)
      return typed_value(:raw_f64, temp)
    arg_reg = ensure_i64_value(wfn, arg_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [arg_reg], nil, nil, math_runtime, nil, nil, temp)
    return typed_value(:i64, temp)
  if args.size() == 2
    a_val = lower_expression(ctx, args[0])
    b_val = lower_expression(ctx, args[1])
    # Raw fast path for the pure-libm pair (ldexp's second arg is an
    # int, so it stays on the runtime path). Both operands must already
    # be raw — a boxed WValue needs w_math_to_double's dynamic Int/Float
    # handling.
    if method_name in ("pow" "atan2" "hypot")
      if a_val[:type] in (:raw_f64 :raw_f32 :raw_int :raw_i64 :raw_u64) && b_val[:type] in (:raw_f64 :raw_f32 :raw_int :raw_i64 :raw_u64)
        a_raw = ensure_raw_f64(wfn, a_val)
        b_raw = ensure_raw_f64(wfn, b_val)
        temp = next_temp(wfn)
        emit_wire_call_libm_f64(wfn, a_raw, method_name, b_raw, temp, nil)
        return typed_value(:raw_f64, temp)
    a_reg = ensure_i64_value(wfn, a_val)
    b_reg = ensure_i64_value(wfn, b_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [a_reg, b_reg], nil, nil, math_runtime, nil, nil, temp)
    return typed_value(:i64, temp)
  nil

# An operand of a string concat that this concat may take ownership of: the
# source node is anonymous (a literal/interpolation/operator/call result —
# never a var, ivar, self, or global that a name could alias), and the last
# instruction its lowering emitted is a direct call to a producer that mints
# an independent heap string per call, writing exactly this register.
-> fused_int_to_s_receiver(node, ctx)
  if node == nil || !is_ast_node?(node) || ast_kind(node) != :call
    return nil
  if node.name != "to_s" || node.block != nil
    return nil
  args = node.args
  if args != nil && args.size() != 0
    return nil
  recv = node.receiver
  if recv == nil
    return nil
  rt = infer_type(recv, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  if rt in (:int :i64 :i32 :i16 :i8 :i4 :u32 :u16 :u8 :u4 :raw_int :raw_i64)
    return recv
  nil

-> fresh_string_operand?(operand_node, last_inst, reg)
  if operand_node == nil || !is_ast_node?(operand_node)
    return false
  if ast_kind(operand_node) in (:var :ivar :self_ref :global :class_ref :cvar :const)
    return false
  if last_inst == nil || wire_kind(last_inst) != :call_direct_i64
    return false
  if wire_get(last_inst, :temp) != reg
    return false
  wire_get(last_inst, :name) in ("w_int_to_s" "w_string_repeat" "w_str_concat" "w_str_concat_free_lhs" "w_str_concat_free_rhs" "w_str_concat_own" "w_str_add_rhs" "w_str_add_rhs_own" "w_str_concat_i64" "w_i64_concat_str" "w_str_concat_int_wv" "w_int_wv_concat_str" "w_str_concat_any")
