# Content-addressable functions — hash function bodies for deduplication.
# Two functions with identical bodies compile to one LLVM function.
# Uses wyhash64 for consistent hashing.

use runtime_types
use hashing
use wire
use naming

# Normalize a temp name to a sequential index.
# First occurrence of a temp gets the next index.
# Returns nil for literal values (not temp references).
-> norm_temp(name, temp_map)
  if name == nil
    return -1
  # WIRE temps are minted densely as %tN. The runtime state indexes those
  # ordinals directly and keeps only parameter/legacy names in its fallback
  # Hash, avoiding repeated string hashing in canonical-content walks.
  ccall("w_content_temp_norm", name, temp_map)

-> init_canonical_op_tokens()
  out = [nil]
  i = 1
  while i < 280
    out.push("o" + i.to_s())
    i += 1
  out

canonical_op_tokens = init_canonical_op_tokens()

-> canonical_op_code(op, op_codes)
  # Packed WIRE gives every opcode a generated, process-independent ordinal.
  # Using it directly keeps a function hash independent of which unrelated
  # function happened to introduce that opcode first (critical when cached
  # Core functions are not re-walked on a batch hit).
  schema_code = wire_kind_id(op)
  if schema_code != nil
    return schema_code
  existing = op_codes[op]
  if existing != nil
    return existing
  next_code = op_codes[:next_code]
  if next_code == nil
    next_code = 0
  op_codes[op] = next_code
  op_codes[:next_code] = next_code + 1
  next_code

-> exact_string_key?(left, right)
  left != nil && right != nil && left.size() == right.size() && left == right

-> fn_hash_put(fn_hashes, source, hash)
  fn_hashes[source] = {source: source, hash: hash}

-> fn_hash_get(fn_hashes, source)
  entry = fn_hashes[source]
  if entry == nil || !exact_string_key?(entry[:source], source)
    return nil
  entry[:hash]

-> fn_content_put(fn_contents, source, content)
  fn_contents[source] = {source: source, content: content}

-> fn_content_get(fn_contents, source)
  entry = fn_contents[source]
  if entry == nil || !exact_string_key?(entry[:source], source)
    return nil
  entry[:content]


# Hash one instruction canonically.
# Encode a value (temp or literal) into the canonical string.
-> encode_val(buf, val, temp_map)
  if val == nil
    buf << "_"
    return nil
  # WIRE operands are overwhelmingly already register-name/literal Strings.
  # Avoid identity to_s plus a one-byte slice in that hot case. The helper
  # returns -2 for non-Strings, so custom values retain the original to_s
  # contract (including a user value whose text begins with "%").
  first_byte = ccall_nobox("w_string_first_byte", val) ## i64
  if first_byte >= -1
    if first_byte == 37
      buf << "t"
      buf << norm_temp(val, temp_map).to_s()
    else
      buf << "l"
      buf << val
    buf << ","
    return nil
  text = val.to_s()
  if text.size() > 0 && text.slice(0, 1) == "%"
    buf << "t"
    buf << norm_temp(text, temp_map).to_s()
  else
    buf << "l"
    buf << text
  buf << ","

# Canonicalize instruction fields that change emitted code but are not part of
# the common value/lhs/rhs/ptr shape below. Keeping this list explicit makes a
# missing WIRE operand fail closed (fewer deduplications) instead of silently
# merging functions whose LLVM differs — boxed/headerless typed-array paths
# were especially vulnerable to that class of bug.
-> encode_codegen_meta_value(buf, value, temp_map)
  if value == nil
    buf << "_"
    return nil
  value_type = type(value)
  if value_type == "Array" || value_type == "SmallArray"
    buf << "\["
    i = 0
    while i < value.size()
      encode_codegen_meta_value(buf, value[i], temp_map)
      buf << ","
      i += 1
    buf << "\]"
    return nil
  if value_type == "Hash"
    buf << "{"
    keys = value.keys().sort()
    i = 0
    while i < keys.size()
      encode_codegen_meta_value(buf, keys[i], temp_map)
      buf << ":"
      encode_codegen_meta_value(buf, value[keys[i]], temp_map)
      buf << ","
      i += 1
    buf << "}"
    return nil
  scalar = value_type == "String" || value_type == "Symbol" || value_type == "Integer" || value_type == "Int" || value_type == "BigInt" || value_type == "Float" || value_type == "Decimal" || value_type == "Rational" || value_type == "Boolean"
  if !scalar
    # Source-only objects do not participate in LLVM emission. Encode one
    # opaque marker: calling #to_s would serialize host-specific node or block
    # internals, and some stage-0 values intentionally have no conversion.
    buf << "x"
    return nil
  text = value.to_s()
  if text.size() > 0 && text.slice(0, 1) == "%"
    buf << "t"
    buf << norm_temp(text, temp_map).to_s()
  else
    buf << text.size().to_s()
    buf << ":"
    buf << text

-> encode_codegen_meta_field(field, value, buf, temp_map, mod)
  if value == nil
    return nil
  # switch_i64 cases retain their source AST arm for the later block-lowering
  # walk, but LLVM emission consumes only these three fields. Packed-node and
  # hash AST hosts deliberately represent :arm differently, so never let that
  # source-only payload enter a content address.
  if field == :cases
    buf << "kcases=("
    i = 0
    while i < value.size()
      c = value[i]
      encode_codegen_meta_value(buf, c[:value], temp_map)
      buf << "/"
      string_id = c[:string_id]
      string_text = nil
      if string_id != nil && mod[:string_index] != nil
        string_text = mod[:string_index][string_id]
      if string_text != nil
        encode_codegen_meta_value(buf, string_text, temp_map)
      else
        encode_codegen_meta_value(buf, string_id, temp_map)
      buf << "/"
      encode_codegen_meta_value(buf, c[:label], temp_map)
      buf << ";"
      i += 1
    buf << ")"
    return nil
  # The node_field_* WIRE ops store an SSA temp in :node. Other lowering
  # records may retain an AST node under the same key; that object is not read
  # by the LLVM emitter and differs by bootstrap host representation.
  if field == :node && type(value) != "String"
    return nil
  buf << "k"
  buf << field.to_s()
  buf << "="
  encode_codegen_meta_value(buf, value, temp_map)
  buf << ";"

content_hash_codegen_fields = [
  :a_label, :a_value, :arg, :arg_types, :as_i1,
  :b_label, :b_value, :base, :block_arity, :boxed, :buf,
  :call_conv, :cap, :captures_ptr, :cases, :class_temp, :codepoint,
  :col, :compound_op, :const_name, :count, :default_label, :dest,
  :dispatch_key, :elem, :entry_label, :fast_builtin, :fields, :file_byte_len,
  :file_str_id, :fp_flags, :headerless, :is_symbol, :ivar_byte_len,
  :ivar_str_id, :kind, :kind_id, :lhs_boxed, :line, :method_byte_len,
  :method_str_id, :min_arity, :n, :name_byte_len, :name_str_id,
  :node, :novec, :range_high, :range_low, :raw_ptr, :ret_llvm_type, :rhs_boxed, :rt_fallback,
  :scalar_source_argc1, :scalar_source_argc2, :shift, :slot, :slot_id, :slot_type, :splat_index,
  :super_reg, :sym_idx_get, :sym_idx_set, :table, :total_bytes, :trap, :type, :unroll_count, :val
]
-> init_content_hash_codegen_field_set(fields)
  out = {}
  i = 0
  while i < fields.size()
    out[fields[i]] = true
    i += 1
  out

content_hash_codegen_field_set = init_content_hash_codegen_field_set(content_hash_codegen_fields)

-> encode_codegen_metadata(inst, buf, temp_map, mod)
  # Constructor fields are stored in lexical schema order. Walk the packed
  # record once instead of probing every possible metadata key through the
  # Hash-compatibility lookup. Lexical order matches the historical canonical
  # field list above, preserving content-addressed symbol names byte-for-byte.
  i = 0
  field_count = wire_field_count(inst)
  while i < field_count
    field = wire_field_symbol_at(inst, i)
    if content_hash_codegen_field_set[field] == true
      encode_codegen_meta_field(field, wire_field_value_at(inst, i), buf, temp_map, mod)
    i += 1

-> encode_int_meta_field(prefix, value, buf)
  if value == nil
    return nil
  text = value.to_s()
  buf << prefix
  buf << text.size().to_s()
  buf << ":"
  buf << text
  buf << ";"

# Encode one instruction into the canonical string buffer.
-> encode_inst(inst, buf, temp_map, label_map, fn_hashes, mod, self_name, op_codes)
  kind_id = ccall_nobox("w_wire_kind_extern", inst) ## i64
  if kind_id > 0 && kind_id <= WIRE_KIND_MAX
    buf << canonical_op_tokens[kind_id]
  else
    buf << "o"
    buf << canonical_op_code(wire_kind(inst), op_codes).to_s()

  case kind_id
  when WIRE_KIND_CALL_LOC_SET_COL
    encode_int_meta_field("kcol=", ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_LOC_SET_COL_COL), buf)
    encode_int_meta_field("kfile_byte_len=", ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_LOC_SET_COL_FILE_BYTE_LEN), buf)
    encode_int_meta_field("kfile_str_id=", ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_LOC_SET_COL_FILE_STR_ID), buf)
    encode_int_meta_field("kline=", ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_LOC_SET_COL_LINE), buf)
    buf << ";"
    return nil
  when WIRE_KIND_LOAD_I64, WIRE_KIND_LOAD_PTR
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    buf << "p"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_PTR)
    buf << ";"
    return nil
  when WIRE_KIND_ALLOCA_I64
    buf << "p"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_ALLOCA_I64_PTR)
    buf << ";"
    return nil
  when WIRE_KIND_STORE_I64
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_VALUE), temp_map)
    buf << "p"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_PTR)
    buf << ";"
    return nil
  when WIRE_KIND_CALL_DIRECT_I64
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_codegen_meta_field(:arg_types, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_ARG_TYPES), buf, temp_map, mod)
    encode_codegen_meta_field(:call_conv, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_CALL_CONV), buf, temp_map, mod)
    ret_lty = wire_get(inst, :ret_llvm_type)
    if ret_lty != nil
      encode_codegen_meta_field(:ret_llvm_type, ret_lty, buf, temp_map, mod)
    callee = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_NAME)
    if callee == self_name
      buf << "@R"
    else
      ch = fn_hash_get(fn_hashes, callee)
      if ch != nil
        buf << "@"
        buf << ch
      else
        buf << "@"
        buf << callee
    args = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_ARGS)
    if args != nil
      ai = 0
      n_args = wire_sequence_size(args)
      while ai < n_args
        encode_val(buf, wire_sequence_get(args, ai), temp_map)
        ai += 1
    buf << ";"
    return nil
  when WIRE_KIND_CALL_DIRECT_VOID
    encode_codegen_meta_field(:call_conv, wire_get(inst, :call_conv), buf, temp_map, mod)
    callee = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_VOID_NAME)
    if callee == self_name
      buf << "@R"
    else
      ch = fn_hash_get(fn_hashes, callee)
      if ch != nil
        buf << "@"
        buf << ch
      else
        buf << "@"
        buf << callee
    args = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_VOID_ARGS)
    if args != nil
      ai = 0
      n_args = wire_sequence_size(args)
      while ai < n_args
        encode_val(buf, wire_sequence_get(args, ai), temp_map)
        ai += 1
    buf << ";"
    return nil
  when WIRE_KIND_CALL_DIRECT_PTR
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_PTR_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_codegen_meta_field(:call_conv, wire_get(inst, :call_conv), buf, temp_map, mod)
    callee = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_PTR_NAME)
    if callee == self_name
      buf << "@R"
    else
      ch = fn_hash_get(fn_hashes, callee)
      if ch != nil
        buf << "@"
        buf << ch
      else
        buf << "@"
        buf << callee
    args = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_PTR_ARGS)
    if args != nil
      ai = 0
      n_args = wire_sequence_size(args)
      while ai < n_args
        encode_val(buf, wire_sequence_get(args, ai), temp_map)
        ai += 1
    buf << ";"
    return nil
  when WIRE_KIND_CALL_METHOD_I64
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_codegen_meta_field(:fast_builtin, wire_get(inst, :fast_builtin), buf, temp_map, mod)
    encode_codegen_meta_field(:scalar_source_argc1, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_SCALAR_SOURCE_ARGC1), buf, temp_map, mod)
    encode_codegen_meta_field(:scalar_source_argc2, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_SCALAR_SOURCE_ARGC2), buf, temp_map, mod)
    encode_codegen_meta_field(:sym_idx_get, wire_get(inst, :sym_idx_get), buf, temp_map, mod)
    encode_codegen_meta_field(:sym_idx_set, wire_get(inst, :sym_idx_set), buf, temp_map, mod)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_RECEIVER), temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_METHOD_NAME_VAL), temp_map)
    args = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_ARGS)
    if args != nil
      ai = 0
      n_args = wire_sequence_size(args)
      while ai < n_args
        encode_val(buf, wire_sequence_get(args, ai), temp_map)
        ai += 1
    # Devirtualized target: two otherwise-identical bodies whose call sites
    # devirtualize to DIFFERENT methods must not content-collapse.
    devirt_fn = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_DEVIRT_FN)
    if devirt_fn != nil
      buf << "dv:"
      if devirt_fn == self_name
        buf << "@R"
      else
        dh = fn_hash_get(fn_hashes, devirt_fn)
        buf << (dh != nil ? dh : devirt_fn)
      buf << ":"
      buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_DEVIRT_CLASS)
    construct_fn = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_CONSTRUCT_FN)
    if construct_fn != nil
      buf << "ctor:"
      if construct_fn == self_name
        buf << "@R"
      else
        cth = fn_hash_get(fn_hashes, construct_fn)
        buf << (cth != nil ? cth : construct_fn)
      buf << ":"
      buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_CONSTRUCT_CLASS)
      if wire_get(inst, :construct_recycle) == true
        buf << ":recycle"
    buf << ";"
    return nil
  when WIRE_KIND_CLOSURE_NEW
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CLOSURE_NEW_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_codegen_meta_field(:block_arity, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CLOSURE_NEW_BLOCK_ARITY), buf, temp_map, mod)
    encode_codegen_meta_field(:captures_ptr, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CLOSURE_NEW_CAPTURES_PTR), buf, temp_map, mod)
    callee = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CLOSURE_NEW_FN_NAME)
    ch = fn_hash_get(fn_hashes, callee)
    if ch != nil
      buf << "@"
      buf << ch
    else
      buf << "@"
      buf << callee
    buf << "c"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CLOSURE_NEW_CAPTURE_COUNT).to_s()
    buf << ";"
    return nil
  when WIRE_KIND_STRING_I64, WIRE_KIND_SYMBOL_I64
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STRING_I64_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    str_idx = mod[:string_index]
    if str_idx != nil
      text = str_idx[ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STRING_I64_STRING_ID)]
      if text != nil
        buf << "\""
        buf << text
        buf << "\""
    buf << ";"
    return nil
  when WIRE_KIND_BR
    idx = label_map[ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_BR_LABEL)]
    if idx != nil
      buf << ">"
      buf << idx.to_s()
    buf << ";"
    return nil
  when WIRE_KIND_COND_BR
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_COND_BR_COND), temp_map)
    idx1 = label_map[ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_COND_BR_THEN_LABEL)]
    idx2 = label_map[ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_COND_BR_ELSE_LABEL)]
    if idx1 != nil
      buf << ">"
      buf << idx1.to_s()
    buf << "/"
    if idx2 != nil
      buf << idx2.to_s()
    buf << ";"
    return nil
  when WIRE_KIND_RET_I64
    ret_lty = wire_get(inst, :ret_llvm_type)
    if ret_lty != nil
      encode_codegen_meta_field(:ret_llvm_type, ret_lty, buf, temp_map, mod)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_RET_I64_VALUE), temp_map)
    buf << ";"
    return nil
  when WIRE_KIND_RET_I32
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_RET_I32_VALUE), temp_map)
    buf << ";"
    return nil
  when WIRE_KIND_PHI_SSA
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_PHI_SSA_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    incoming = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_PHI_SSA_INCOMING)
    if incoming != nil
      i = 0
      n_inc = wire_sequence_size(incoming)
      while i < n_inc
        encode_val(buf, wire_sequence_get(incoming, i), temp_map)
        idx = label_map[wire_sequence_get(incoming, i + 1)]
        if idx != nil
          buf << ">"
          buf << idx.to_s()
        i += 2
    buf << ";"
    return nil
  when WIRE_KIND_STORE_PTR
    encode_codegen_meta_field(:dest, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_PTR_DEST), buf, temp_map, mod)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_PTR_VALUE), temp_map)
    buf << ";"
    return nil
  when WIRE_KIND_TRUTHY_INLINE, WIRE_KIND_NANBOX_BOOL, WIRE_KIND_NOT_I1, WIRE_KIND_TRUNC_I64_I32, WIRE_KIND_ICMP_NE_ZERO, WIRE_KIND_INTTOPTR_I64, WIRE_KIND_PTR_TO_I64, WIRE_KIND_I64_TO_PTR
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_TRUTHY_INLINE_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_TRUTHY_INLINE_VALUE), temp_map)
    buf << ";"
    return nil
  when WIRE_KIND_FREE_VALUE
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_FREE_VALUE_VALUE), temp_map)
    buf << ";"
    return nil
  when WIRE_KIND_ZEXT_I1_I64
    t = wire_get(inst, :temp)
    if t != nil
      norm_temp(t, temp_map)
    encode_val(buf, wire_get(inst, :value), temp_map)
    buf << ";"
    return nil
  when WIRE_KIND_NANBOX_INT
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_NANBOX_INT_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    buf << "r"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_NANBOX_INT_RAW).to_s()
    buf << ";"
    return nil
  when WIRE_KIND_NANUNBOX_INT
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_NANUNBOX_INT_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    buf << ";"
    return nil
  when WIRE_KIND_SCOPE_PUSH, WIRE_KIND_SCOPE_POP, WIRE_KIND_RET_VOID, WIRE_KIND_UNREACHABLE, WIRE_KIND_CLEANUP_POP
    buf << ";"
    return nil
  when WIRE_KIND_ADD_I64, WIRE_KIND_SUB_I64, WIRE_KIND_MUL_I64, WIRE_KIND_SDIV_I64, WIRE_KIND_SREM_I64, WIRE_KIND_AND_I64, WIRE_KIND_OR_I64, WIRE_KIND_XOR_I64, WIRE_KIND_SHL_I64, WIRE_KIND_ASHR_I64, WIRE_KIND_LSHR_I64, WIRE_KIND_AND_I1, WIRE_KIND_OR_I1
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_ADD_I64_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_ADD_I64_LHS), temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_ADD_I64_RHS), temp_map)
    buf << ";"
    return nil
  when WIRE_KIND_ICMP_I64
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_ICMP_I64_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_ICMP_I64_LHS), temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_ICMP_I64_RHS), temp_map)
    buf << "P"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_ICMP_I64_PRED)
    buf << ";"
    return nil
  when WIRE_KIND_LOAD_GLOBAL
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_GLOBAL_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_codegen_meta_field(:type, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_GLOBAL_TYPE), buf, temp_map, mod)
    buf << "N"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_GLOBAL_NAME)
    buf << ";"
    return nil
  when WIRE_KIND_STORE_GLOBAL
    encode_codegen_meta_field(:type, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_GLOBAL_TYPE), buf, temp_map, mod)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_GLOBAL_VALUE), temp_map)
    buf << "N"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_GLOBAL_NAME)
    buf << ";"
    return nil
  when WIRE_KIND_LOAD_CLASS
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_CLASS_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    buf << "C"
    buf << ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_CLASS_CLASS_NAME)
    buf << ";"
    return nil
  when WIRE_KIND_IVAR_GET_IDX
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_IVAR_GET_IDX_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_IVAR_GET_IDX_SELF_REG), temp_map)
    off = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_IVAR_GET_IDX_OFFSET).to_s()
    buf << "O"
    buf << off
    buf << "O"
    buf << off
    buf << ";"
    return nil
  when WIRE_KIND_IVAR_SET_IDX
    t = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_IVAR_SET_IDX_TEMP)
    if t != nil
      norm_temp(t, temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_IVAR_SET_IDX_VALUE), temp_map)
    encode_val(buf, ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_IVAR_SET_IDX_SELF_REG), temp_map)
    off = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_IVAR_SET_IDX_OFFSET).to_s()
    buf << "O"
    buf << off
    buf << "O"
    buf << off
    buf << ";"
    return nil

  # Generic fallback for remaining opcodes.
  t = wire_get(inst, :temp)
  if t != nil
    norm_temp(t, temp_map)

  encode_codegen_metadata(inst, buf, temp_map, mod)

  # Generic: encode known operand fields
  if wire_get(inst, :value) != nil
    encode_val(buf, wire_get(inst, :value), temp_map)
  if wire_get(inst, :lhs) != nil
    encode_val(buf, wire_get(inst, :lhs), temp_map)
  if wire_get(inst, :rhs) != nil
    encode_val(buf, wire_get(inst, :rhs), temp_map)
  if wire_get(inst, :ptr) != nil
    buf << "p"
    buf << wire_get(inst, :ptr)
  if wire_get(inst, :index) != nil
    buf << "I"
    encode_val(buf, wire_get(inst, :index).to_s(), temp_map)
  if wire_get(inst, :raw) != nil
    buf << "r"
    buf << wire_get(inst, :raw).to_s()
  if wire_get(inst, :pred) != nil
    buf << "P"
    buf << wire_get(inst, :pred)
  if wire_get(inst, :self_reg) != nil
    encode_val(buf, wire_get(inst, :self_reg), temp_map)
  if wire_get(inst, :cond) != nil
    encode_val(buf, wire_get(inst, :cond), temp_map)
  if wire_get(inst, :then_val) != nil
    encode_val(buf, wire_get(inst, :then_val), temp_map)
  if wire_get(inst, :else_val) != nil
    encode_val(buf, wire_get(inst, :else_val), temp_map)
  if wire_get(inst, :offset) != nil
    buf << "O"
    buf << wire_get(inst, :offset).to_s()
  if wire_get(inst, :str_id) != nil
    buf << "S"
    buf << wire_get(inst, :str_id).to_s()
  if wire_get(inst, :byte_len) != nil
    buf << "B"
    buf << wire_get(inst, :byte_len).to_s()
  if wire_get(inst, :arity) != nil
    buf << "A"
    buf << wire_get(inst, :arity).to_s()
  if wire_get(inst, :class_name) != nil
    buf << "C"
    buf << wire_get(inst, :class_name)
  if wire_get(inst, :name) != nil && kind_id != WIRE_KIND_CALL_DIRECT_I64 && kind_id != WIRE_KIND_CALL_DIRECT_VOID && kind_id != WIRE_KIND_CALL_DIRECT_PTR
    buf << "N"
    buf << wire_get(inst, :name)
  if wire_get(inst, :cvar_key) != nil
    buf << "V"
    buf << wire_get(inst, :cvar_key)
  if wire_get(inst, :offset) != nil
    buf << "O"
    buf << wire_get(inst, :offset).to_s()
  if wire_get(inst, :bits) != nil
    buf << "W"
    buf << wire_get(inst, :bits).to_s()
  # Native view-field width and signedness determine the emitted load/store
  # instruction. `u8 field@0` and `u32 field@0` have the same op, pointer and
  # offset but are not interchangeable; omitting these fields previously
  # merged Packet#tag into Hash#size and made the former read four bytes.
  if wire_get(inst, :size) != nil
    buf << "Z"
    buf << wire_get(inst, :size).to_s()
  if wire_get(inst, :field_type) != nil
    buf << "F"
    buf << wire_get(inst, :field_type).to_s()
  if wire_get(inst, :signed) != nil
    if wire_get(inst, :signed) == true
      buf << "Gs"
    else
      buf << "Gu"
  # Literal-constant payloads (const_decimal / const_currency /
  # const_quantity / const_duration_* / const_date / const_ipv4 /
  # const_rational / const_color): without these fields two functions
  # differing only in such a constant hash identically and get wrongly
  # merged — e.g. every class method returning a quantity literal
  # collapsed to the first one (`100 m/s` == `5 Pa` == `3 kg`).
  if wire_get(inst, :sig) != nil
    buf << "q"
    buf << wire_get(inst, :sig).to_s()
  if wire_get(inst, :scale) != nil
    buf << "e"
    buf << wire_get(inst, :scale).to_s()
  if wire_get(inst, :unit_id) != nil
    buf << "u"
    buf << wire_get(inst, :unit_id).to_s()
  if wire_get(inst, :symbol_id) != nil
    buf << "cy"
    buf << wire_get(inst, :symbol_id).to_s()
  if wire_get(inst, :ns) != nil
    buf << "ns"
    buf << wire_get(inst, :ns).to_s()
  if wire_get(inst, :months) != nil
    buf << "mo"
    buf << wire_get(inst, :months).to_s()
  if wire_get(inst, :ms) != nil
    buf << "ms"
    buf << wire_get(inst, :ms).to_s()
  if wire_get(inst, :year) != nil
    buf << "dt"
    buf << wire_get(inst, :year).to_s()
    buf << "-"
    buf << wire_get(inst, :month).to_s()
    buf << "-"
    buf << wire_get(inst, :day).to_s()
    buf << "T"
    buf << wire_get(inst, :hour).to_s()
    buf << ":"
    buf << wire_get(inst, :min).to_s()
    buf << ":"
    buf << wire_get(inst, :sec).to_s()
    buf << "z"
    buf << wire_get(inst, :tz).to_s()
  if wire_get(inst, :cidr) != nil
    buf << "ip"
    buf << wire_get(inst, :a).to_s()
    buf << "."
    buf << wire_get(inst, :b).to_s()
    buf << "."
    buf << wire_get(inst, :c).to_s()
    buf << "."
    buf << wire_get(inst, :d).to_s()
    buf << "/"
    buf << wire_get(inst, :cidr).to_s()
  if wire_get(inst, :num) != nil
    buf << "rn"
    buf << wire_get(inst, :num).to_s()
  if wire_get(inst, :den) != nil
    buf << "rd"
    buf << wire_get(inst, :den).to_s()
  if wire_get(inst, :r) != nil
    buf << "col"
    buf << wire_get(inst, :r).to_s()
    buf << ","
    buf << wire_get(inst, :g).to_s()
    buf << ","
    buf << wire_get(inst, :b).to_s()
    buf << ","
    buf << wire_get(inst, :a).to_s()
  if wire_get(inst, :string_id) != nil
    buf << "sid"
    buf << wire_get(inst, :string_id).to_s()
  # Inline typed-array load/store operands (big_array_get_inline / set): the
  # array and index temps distinguish reads of DIFFERENT arrays/positions.
  # Without these, two such functions hash identically and get wrongly merged
  # by function dedup, so one reads the wrong array at runtime.
  if wire_get(inst, :arr) != nil
    buf << "ar"
    encode_val(buf, wire_get(inst, :arr), temp_map)
  if wire_get(inst, :idx) != nil
    buf << "ix"
    encode_val(buf, wire_get(inst, :idx), temp_map)
  if wire_get(inst, :idx_raw) != nil
    if wire_get(inst, :idx_raw) == true
      buf << "ir1"
    else
      buf << "ir0"
  buf << ";"

# Canonical content for an entire function. Keeping the content alongside its
# fast hash lets the dedup pass prove equality instead of treating a 64-bit
# digest as proof. Hash collisions must only lengthen a symbol, never merge two
# functions.
-> canonical_content(func, mod, fn_hashes, op_codes, release_mode = false)
  instr_count = 0
  bi = 0
  while bi < func[:blocks].size()
    instr_count = instr_count + func[:blocks][bi][:instructions].size()
    bi += 1
  buf = StringBuffer(64 + instr_count * 24)
  buf << func[:params].size().to_s()
  buf << "|"
  extra = func[:extra_params]
  if extra != nil
    i = 0
    while i < extra.size()
      buf << extra[i][:type]
      buf << ","
      i += 1
  buf << "|"
  buf << func[:return_type]
  buf << "|"
  if func[:llvm_param_types] != nil
    buf << "LPT:"
    buf << func[:llvm_param_types].join(",")
    buf << "|"

  # Embedded ll/asm bodies carry no WIRE instructions — the verbatim text
  # (plus the parameter names the IR/asm references) IS the content.  Without
  # this, every embedded fn of the same arity hashes identically and the
  # compact-symbol pass merges them.
  if func[:embedded_ll] != nil || func[:embedded_asm] != nil
    pi2 = 0
    while pi2 < func[:params].size()
      buf << func[:params][pi2]
      buf << ","
      pi2 += 1
    buf << "|"
    if func[:embedded_ll] != nil
      buf << "LL|"
      buf << func[:embedded_ll]
    else
      buf << "ASM|"
      buf << func[:embedded_asm]
    buf << "|"

  # Inline/cold/export directives change the emitted attribute group or seam;
  # keep otherwise-identical bodies from compacting into one symbol.
  if func[:noinline] == true
    buf << "NOINLINE|"
  if func[:inlinehint] == true
    buf << "INLINEHINT|"
  if func[:alwaysinline] == true
    buf << "ALWAYSINLINE|"
  if func[:cold] == true
    buf << "COLD|"
  if func[:export_symbol] != nil
    buf << "EXPORT:"
    buf << func[:export_symbol]
    buf << ":"
    if func[:export_abi] != nil
      buf << func[:export_abi]
    buf << ":"
    buf << (func[:export_keep] == true ? "1|" : "0|")

  # Build label map: label → sequential index
  label_map = {}
  bi = 0
  while bi < func[:blocks].size()
    label_map[func[:blocks][bi][:label]] = bi
    bi += 1

  # Build a dense temp table plus a small fallback map for named parameters.
  # Seed each parameter under the exact register the body references, so two
  # bodies differing only in WHICH parameter they use never hash alike.
  temp_map = ccall_rawargs("w_content_temp_map_new", func[:next_temp], func[:params].size())
  pi = 0
  while pi < func[:params].size()
    ccall_nobox("w_content_temp_map_seed", temp_map, llvm_param_reg(func[:params][pi]), pi)
    pi += 1

  # Encode all blocks
  bi = 0
  while bi < func[:blocks].size()
    buf << "B"
    instrs = func[:blocks][bi][:instructions]
    ii = 0
    while ii < instrs.size()
      inst = instrs[ii]
      op = wire_kind(inst)
      # Release post-processing removes source-location hooks before emission.
      # Exclude them from the release content identity as well: stage 0 and
      # the native compiler may assign diagnostic string ids differently, but
      # those ids cannot distinguish the LLVM bodies that are actually kept.
      if op != :scope_push && op != :scope_pop && (!release_mode || op != :call_loc_set_col)
        encode_inst(inst, buf, temp_map, label_map, fn_hashes, mod, func[:name], op_codes)
      ii += 1
    bi += 1
  buf.to_s()

-> canonical_hash(func, mod, fn_hashes, op_codes, release_mode = false)
  wyhash64_hex_string(canonical_content(func, mod, fn_hashes, op_codes, release_mode))

# Keep the persistent-Core identity encoding local to this module. Importing
# content_hash directly in focused specs must not depend on lowering's load
# order merely to length-prefix one function name.
-> content_hash_identity_field(value)
  if value == nil
    return "-;"
  text = value.to_s()
  text.size().to_s() + ":" + text + ";"

# Rename maps carry their source key inside the value. This makes every lookup
# self-validating: a host Hash collision can at worst become a miss, never
# rewrite a different function whose name happens to share a bucket/prefix.
-> rename_map_put(rename_map, source, replacement)
  rename_map[source] = {source: source, replacement: replacement}

-> rename_map_entry(rename_map, source)
  entry = rename_map[source]
  if entry == nil || !exact_string_key?(entry[:source], source)
    return nil
  entry

-> rename_map_get(rename_map, source)
  entry = rename_map_entry(rename_map, source)
  if entry == nil
    return nil
  entry[:replacement]

# Apply every final WIRE mutation in one instruction walk. Content hashing
# composes deduplication and compact-symbol maps before entering this pass;
# release builds also remove location hooks and remember each live string-id
# reference for later in-place remapping. The remap is finalized after Core
# reachability, so that analysis observes the same string table as before.
-> wire_postprocess_linear(mod, rename_map, global_rename = nil, release_mode = false, skip_frozen_core = false)
  live = nil
  inst_refs = nil
  case_refs = nil
  # How many method registrations name each string id. Core reachability removes
  # some of them after this walk, so finish_release_wire_postprocess decides
  # which of these names are live.
  registered = nil
  if release_mode
    live = {}
    registered = {}
    inst_refs = []
    case_refs = []
    core_prefix = mod[:incremental_core_string_count]
    if core_prefix == nil
      core_prefix = 0
    prefix_id = 0
    while prefix_id < core_prefix
      live[prefix_id] = true
      prefix_id += 1

  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    if skip_frozen_core && func[:incremental_core_frozen] == true
      fi += 1
      next
    bi = 0
    while bi < func[:blocks].size()
      block = func[:blocks][bi]
      instrs = block[:instructions]
      retained = nil
      if release_mode
        retained = []
      ii = 0
      while ii < instrs.size()
        inst = instrs[ii]
        op = wire_kind(inst)
        keep = !release_mode || op != :call_loc_set_col
        if keep
          # Rewrite callee names.
          if op in (:call_direct_i64 :call_direct_i128 :call_direct_void :call_direct_ptr :fn_addr_i64)
            replacement = rename_map_get(rename_map, wire_get(inst, :name))
            if replacement != nil
              wire_set(inst, :name, replacement)
          elsif op in (:closure_new :memo_call0_i64 :memo_call1_i64 :memo_call2_i64 :class_add_method :class_add_static_method)
            replacement = rename_map_get(rename_map, wire_get(inst, :fn_name))
            if replacement != nil
              wire_set(inst, :fn_name, replacement)
          elsif op == :call_method_i64
            # Devirtualized direct-call target on an IC dispatch site — the
            # method function gets compact-symbol renamed like any function.
            devirt_fn = wire_get(inst, :devirt_fn)
            if devirt_fn != nil
              replacement = rename_map_get(rename_map, devirt_fn)
              if replacement != nil
                wire_set(inst, :devirt_fn, replacement)
            construct_fn = wire_get(inst, :construct_fn)
            if construct_fn != nil
              replacement = rename_map_get(rename_map, construct_fn)
              if replacement != nil
                wire_set(inst, :construct_fn, replacement)
          elsif global_rename != nil && (op == :load_memo_ptr || op == :store_memo_ptr)
            gname = wire_get(inst, :global)
            if gname != nil
              replacement = global_rename[gname]
              if replacement != nil
                wire_set(inst, :global, replacement)

          if release_mode
            if op in (:call_direct_i64 :call_direct_i128 :call_direct_void :call_direct_ptr :call_direct_i64_ptr1 :call_direct_void_ptr1 :call_method_i64)
              if wire_get(inst, :src_line) != nil
                wire_set(inst, :src_line, nil)
              if wire_get(inst, :src_col) != nil
                wire_set(inst, :src_col, nil)
              if wire_get(inst, :loc_site_id) != nil
                wire_set(inst, :loc_site_id, nil)
            elsif op in (:string_i64 :symbol_i64 :bigint_literal_i64 :const_uuid :const_ipv6)
              old_id = wire_get(inst, :string_id)
              if old_id != nil
                live[old_id] = true
                inst_refs.push(inst)
                inst_refs.push(:string_id)
                inst_refs.push(old_id)
            elsif op in (:ivar_get :ivar_set :register_unit)
              old_id = wire_get(inst, :str_id)
              if old_id != nil
                live[old_id] = true
                inst_refs.push(inst)
                inst_refs.push(:str_id)
                inst_refs.push(old_id)
            elsif op in (:class_new :builtin_class_init)
              old_id = wire_get(inst, :name_str_id)
              if old_id != nil
                live[old_id] = true
                inst_refs.push(inst)
                inst_refs.push(:name_str_id)
                inst_refs.push(old_id)
            elsif op in (:class_add_method :class_add_static_method)
              old_id = wire_get(inst, :method_str_id)
              if old_id != nil
                registered[old_id] = registered[old_id] == nil ? 1 : registered[old_id] + 1
                inst_refs.push(inst)
                inst_refs.push(:method_str_id)
                inst_refs.push(old_id)
            elsif op == :class_add_ivar
              old_id = wire_get(inst, :ivar_str_id)
              if old_id != nil
                live[old_id] = true
                inst_refs.push(inst)
                inst_refs.push(:ivar_str_id)
                inst_refs.push(old_id)
            elsif op == :switch_i64
              cases = wire_get(inst, :cases)
              if cases != nil
                ci = 0
                while ci < wire_sequence_size(cases)
                  item = wire_sequence_get(cases, ci)
                  old_id = item[:string_id]
                  if old_id != nil
                    live[old_id] = true
                    case_refs.push(item)
                    case_refs.push(old_id)
                  ci += 1
            retained.push(inst)
        ii += 1
      if release_mode
        block[:instructions] = retained
      bi += 1
    fi += 1

  if release_mode
    mod[:linear_release_string_state] = {live: live, registered: registered, inst_refs: inst_refs, case_refs: case_refs}
  nil

# Standalone name-map callers retain the old API while sharing the same linear
# rewrite implementation (including memo globals when supplied).
-> rewrite_references(mod, rename_map, global_rename = nil)
  wire_postprocess_linear(mod, rename_map, global_rename, false)

# Compact the module string table and patch only references recorded by the
# linear WIRE pass. This deliberately does not rescan functions or blocks.
# Add the method registrations in `instructions` to the counts, `step` each.
-> count_method_registrations(registered, instructions, step)
  i = 0
  while i < instructions.size()
    inst = instructions[i]
    if wire_kind(inst) in (:class_add_method :class_add_static_method)
      id = wire_get(inst, :method_str_id)
      if id != nil
        registered[id] = (registered[id] == nil ? 0 : registered[id]) + step
    i += 1
  nil

-> finish_release_wire_postprocess(mod)
  state = mod[:linear_release_string_state]
  if state == nil
    return nil
  live = state[:live]
  registered = state[:registered]
  filtered = mod[:core_reachability_registration_restore]
  if filtered != nil
    ri = 0
    while ri < filtered.size()
      count_method_registrations(registered, filtered[ri][:instructions], -1)
      count_method_registrations(registered, filtered[ri][:block][:instructions], 1)
      ri += 1
  ids = registered.keys()
  ri = 0
  while ri < ids.size()
    if registered[ids[ri]] > 0
      live[ids[ri]] = true
    ri += 1
  remap = {}
  compact = []
  by_text = {}
  strings = mod[:strings]
  library_boundary = mod[:incremental_library_cache_string_count]
  if library_boundary == nil
    library_boundary = 0
  library_compact_count = 0
  si = 0
  while si < strings.size()
    entry = strings[si]
    old_id = entry[:id]
    if live[old_id] == true
      new_id = compact.size()
      remap[old_id] = new_id
      compact.push({id: new_id, text: entry[:text]})
      by_text[entry[:text]] = new_id
      if old_id < library_boundary
        library_compact_count = compact.size()
    si += 1

  refs = state[:inst_refs]
  ri = 0
  while ri < refs.size()
    old_id = refs[ri + 2]
    new_id = remap[old_id]
    # A removed registration names no live string and is not emitted.
    if new_id != nil && new_id != old_id
      wire_set(refs[ri], refs[ri + 1], new_id)
    ri += 3
  refs = state[:case_refs]
  ri = 0
  while ri < refs.size()
    old_id = refs[ri + 1]
    new_id = remap[old_id]
    if new_id != old_id
      refs[ri][:string_id] = new_id
    ri += 2

  mod[:strings] = compact
  mod[:incremental_library_cache_compact_string_count] = library_compact_count
  mod[:string_ids_by_text] = by_text
  mod[:next_string] = compact.size()
  # content_hash_pass has already consumed its semantic string index; do not
  # leave either the old-id view or temporary reference lists reachable.
  mod[:string_index] = nil
  mod[:linear_release_string_state] = nil
  nil

-> build_memo_global_rename(mod, rename_map)
  memo = mod[:fn_memo_tables]
  global_rename = {}

  if memo != nil
    mk = memo.keys()
    mi = 0
    while mi < mk.size()
      old_global = memo[mk[mi]]
      if old_global != nil
        dot = old_global.index(".memo")
        if dot != nil
          old_fn = old_global.slice(0, dot)
          replacement = rename_map_get(rename_map, old_fn)
          if replacement != nil
            new_global = replacement + ".memo"
            global_rename[old_global] = new_global
            memo[mk[mi]] = new_global
      mi += 1

  global_rename

-> rewrite_memo_globals(mod, rename_map)
  global_rename = build_memo_global_rename(mod, rename_map)

  if global_rename.keys().size() == 0
    return nil

  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    bi = 0
    while bi < func[:blocks].size()
      instrs = func[:blocks][bi][:instructions]
      ii = 0
      while ii < instrs.size()
        inst = instrs[ii]
        if wire_get(inst, :global) != nil
          replacement = global_rename[wire_get(inst, :global)]
          if replacement != nil
            wire_set(inst, :global, replacement)
        ii += 1
      bi += 1
    fi += 1

-> rewrite_known_name_maps(mod, rename_map)
  kcalls = mod[:known_calls]
  if kcalls != nil
    kk = kcalls.keys()
    ki = 0
    while ki < kk.size()
      replacement = rename_map_get(rename_map, kcalls[kk[ki]])
      if replacement != nil
        kcalls[kk[ki]] = replacement
      ki += 1

  kpure = mod[:known_pure_calls]
  if kpure != nil
    kk = kpure.keys()
    ki = 0
    while ki < kk.size()
      replacement = rename_map_get(rename_map, kpure[kk[ki]])
      if replacement != nil
        kpure[kk[ki]] = replacement
      ki += 1

  statics = mod[:known_static_methods]
  if statics != nil
    sk = statics.keys()
    si = 0
    while si < sk.size()
      info = statics[sk[si]]
      replacement = rename_map_get(rename_map, info[:fn_name])
      if replacement != nil
        info[:fn_name] = replacement
      replacement = rename_map_get(rename_map, info[:method_fn_name])
      if replacement != nil
        info[:method_fn_name] = replacement
      si += 1

-> json_needs_escape?(text)
  text.index("\\") != nil || text.index("\"") != nil || text.index("\n") != nil || text.index("\r") != nil || text.index("\t") != nil

-> append_json_quoted(out, value)
  if value == nil
    out << "null"
    return nil
  text = value.to_s()
  if !json_needs_escape?(text)
    out << "\""
    out << text
    out << "\""
    return nil
  out << "\""
  chars = text.chars()
  i = 0
  while i < chars.size()
    ch = chars[i]
    case ch
    when "\\"
      out << "\\\\"
    when "\""
      out << "\\\""
    when "\n"
      out << "\\n"
    when "\r"
      out << "\\r"
    when "\t"
      out << "\\t"
    else
      out << ch
    i += 1
  out << "\""
  nil

-> json_quote(value)
  if value == nil
    return "null"
  text = value.to_s()
  if !json_needs_escape?(text)
    return "\"" + text + "\""
  out = StringBuffer(text.size() + 8)
  append_json_quoted(out, text)
  out.to_s()

-> compact_symbol_for_hash(full_hash, used_symbols, min_prefix)
  prefix_len = min_prefix
  while prefix_len <= full_hash.size()
    candidate = "__wy_" + full_hash.slice(0, prefix_len)
    existing = used_symbols[candidate]
    if existing == nil
      used_symbols[candidate] = full_hash
      return candidate
    if existing == full_hash
      return candidate
    prefix_len += 2

  suffix = 1
  while true
    candidate = "__wy_" + full_hash + "_" + suffix.to_s()
    if used_symbols[candidate] == nil
      used_symbols[candidate] = full_hash
      return candidate
    suffix += 1

-> build_hash_symbols(hash_groups, min_prefix)
  used = {}
  hash_symbols = {}
  # Hash insertion order differs between a cold lowering and a warm Core
  # cache hit even when the exact same symbol set is present. Assign compact
  # collision suffixes in a stable order.
  hkeys = hash_groups.keys().sort()
  hi = 0
  while hi < hkeys.size()
    h = hkeys[hi]
    hash_symbols[h] = {hash: h, symbol: compact_symbol_for_hash(h, used, min_prefix)}
    hi += 1
  hash_symbols

-> hash_symbol_get(hash_symbols, hash)
  entry = hash_symbols[hash]
  if entry == nil || !exact_string_key?(entry[:hash], hash)
    return nil
  entry[:symbol]

-> hash_group_add(hash_groups, hash, function_name)
  entry = hash_groups[hash]
  if entry == nil || !exact_string_key?(entry[:hash], hash)
    entry = {hash: hash, functions: []}
    hash_groups[hash] = entry
  entry[:functions].push(function_name)

-> hash_group_get(hash_groups, hash)
  entry = hash_groups[hash]
  if entry == nil || !exact_string_key?(entry[:hash], hash)
    return []
  entry[:functions]

-> symbol_prefix_hex
  raw = env("TUNGSTEN_SYMBOL_PREFIX_HEX")
  if raw != nil
    n = raw.strip().to_i()
    if n > 0 && n <= 16
      return n
  8

-> build_function_info_by_name(functions)
  info = {}
  fi = 0
  while fi < functions.size()
    func = functions[fi]
    original = func[:original_name]
    if original == nil
      original = func[:name]
    kind = func[:source_kind]
    if kind != nil
      kind = kind.to_s()
    entry = {
      symbol: original,
      class: func[:source_class],
      method: func[:source_method],
      kind: kind,
      file: func[:source_path],
      line: func[:source_line],
      arity: func[:params].size()
    }
    info[original] = entry
    if func[:name] != original
      info[func[:name]] = entry
    fi += 1
  info

-> function_physical_abi(func)
  out = StringBuffer(32)
  out << func[:return_type]
  out << "("
  out << func[:params].size().to_s()
  extra = func[:extra_params]
  if extra != nil
    i = 0
    while i < extra.size()
      out << ","
      out << extra[i][:type]
      i += 1
  out << ")"
  out.to_s()

-> function_by_exact_name(functions, name)
  i = 0
  while i < functions.size()
    if exact_string_key?(functions[i][:name], name)
      return functions[i]
    i += 1
  nil

-> append_original_json(out, info)
  out << "{\"symbol\":"
  append_json_quoted(out, info[:symbol])
  out << ",\"class\":"
  append_json_quoted(out, info[:class])
  out << ",\"method\":"
  append_json_quoted(out, info[:method])
  out << ",\"kind\":"
  append_json_quoted(out, info[:kind])
  out << ",\"file\":"
  append_json_quoted(out, info[:file])
  out << ",\"line\":"
  if info[:line] == nil
    out << "null"
  else
    out << info[:line].to_s()
  out << ",\"arity\":"
  out << info[:arity].to_s()
  out << "}"

-> build_symbol_sidemap_text(mod, hash_groups, hash_symbols, fn_info_by_name, prefix_hex)
  out = StringBuffer(hash_groups.keys().size() * 160 + 256)
  out << "{\n"
  out << "  \"version\": 1,\n"
  out << "  \"hash_algorithm\": \"wyhash64\",\n"
  out << "  \"prefix_hex\": "
  out << prefix_hex.to_s()
  out << ",\n"
  out << "  \"source\": "
  append_json_quoted(out, mod[:source_path])
  out << ",\n"
  out << "  \"hashes\": {\n"

  # Emit a byte-stable sidecar across cold lowering and warm Core hits.
  hkeys = hash_groups.keys().sort()
  hi = 0
  while hi < hkeys.size()
    h = hkeys[hi]
    out << "    "
    append_json_quoted(out, h)
    out << ": {\"symbol\": "
    append_json_quoted(out, hash_symbol_get(hash_symbols, h))
    out << ", \"originals\": \["

    group = hash_group_get(hash_groups, h).sort()
    gi = 0
    emitted = 0
    while gi < group.size()
      info = fn_info_by_name[group[gi]]
      if info != nil
        if emitted > 0
          out << ", "
        append_original_json(out, info)
        emitted += 1
      gi += 1

    out << "]}"
    if hi + 1 < hkeys.size()
      out << ","
    out << "\n"
    hi += 1

  out << "  }\n"
  out << "}\n"
  out.to_s()

-> apply_compact_symbols(mod, fn_hashes, hash_groups, fn_info_by_name)
  prefix_hex = symbol_prefix_hex()
  hash_symbols = build_hash_symbols(hash_groups, prefix_hex)
  rename_map = {}
  compact_owners = {}
  functions = mod[:functions]
  fi = 0
  while fi < functions.size()
    func = functions[fi]
    h = fn_hash_get(fn_hashes, func[:name])
    if h != nil && func[:incremental_core_frozen] != true
      compact = hash_symbol_get(hash_symbols, h)
      if compact != nil && compact != func[:name]
        owner = compact_owners[compact]
        abi = function_physical_abi(func)
        if owner != nil && owner[:symbol] == compact && owner[:abi] != abi
          raise "content symbol ABI collision for " + compact + ": " + owner[:source] + "=" + owner[:hash] + " " + owner[:abi] + " vs " + func[:name] + "=" + h + " " + abi
        compact_owners[compact] = {symbol: compact, source: func[:name], hash: h, abi: abi}
        if func[:original_name] == nil
          func[:original_name] = func[:name]
        rename_map_put(rename_map, func[:name], compact)
    fi += 1

  if rename_map.keys().size() > 0
    rewrite_references(mod, rename_map)
    rewrite_known_name_maps(mod, rename_map)
    rewrite_memo_globals(mod, rename_map)

    fi = 0
    while fi < functions.size()
      replacement = rename_map_get(rename_map, functions[fi][:name])
      if replacement != nil
        functions[fi][:name] = replacement
        functions[fi][:llvm_internal] = true
      fi += 1

  mod[:fn_symbol_prefix_hex] = prefix_hex
  mod[:fn_symbol_count] = rename_map.keys().size()
  mod[:fn_hash_symbols] = hash_symbols
  if fn_info_by_name != nil
    mod[:symbol_sidemap_text] = build_symbol_sidemap_text(mod, hash_groups, hash_symbols, fn_info_by_name, prefix_hex)
  else
    mod[:symbol_sidemap_text] = nil

# Deduplication and compact-symbol assignment used to apply two function-name
# maps and one memo-global map as three complete instruction walks. Build the
# final transitive map first, remove dead duplicate bodies, then rewrite every
# surviving WIRE instruction exactly once.
-> apply_content_symbols_linear(mod, original_functions, dedup_map, fn_hashes, hash_groups, fn_info_by_name, release_mode = false)
  functions = []
  i = 0
  while i < original_functions.size()
    if rename_map_get(dedup_map, original_functions[i][:name]) == nil
      functions.push(original_functions[i])
    i += 1
  mod[:functions] = functions

  prefix_hex = symbol_prefix_hex()
  hash_symbols = build_hash_symbols(hash_groups, prefix_hex)
  compact_map = {}
  compact_owners = {}
  i = 0
  while i < functions.size()
    func = functions[i]
    h = fn_hash_get(fn_hashes, func[:name])
    if h != nil && func[:incremental_core_frozen] != true
      compact = hash_symbol_get(hash_symbols, h)
      if compact != nil && compact != func[:name]
        owner = compact_owners[compact]
        abi = function_physical_abi(func)
        if owner != nil && owner[:symbol] == compact && owner[:abi] != abi
          raise "content symbol ABI collision for " + compact + ": " + owner[:source] + "=" + owner[:hash] + " " + owner[:abi] + " vs " + func[:name] + "=" + h + " " + abi
        compact_owners[compact] = {symbol: compact, source: func[:name], hash: h, abi: abi}
        rename_map_put(compact_map, func[:name], compact)
    i += 1

  # Compose duplicate -> canonical and canonical -> compact into one direct
  # source -> final mapping. References to removed duplicate bodies therefore
  # never need to pass through an intermediate symbol.
  final_map = {}
  i = 0
  while i < original_functions.size()
    source = original_functions[i][:name]
    canonical = rename_map_get(dedup_map, source)
    if canonical == nil
      canonical = source
    final_name = rename_map_get(compact_map, canonical)
    if final_name == nil
      final_name = canonical
    if final_name != source
      rename_map_put(final_map, source, final_name)
    i += 1

  global_rename = nil
  if final_map.keys().size() > 0
    global_rename = build_memo_global_rename(mod, final_map)
  if final_map.keys().size() > 0 || release_mode
    wire_postprocess_linear(mod, final_map, global_rename, release_mode, true)
  if final_map.keys().size() > 0
    rewrite_known_name_maps(mod, final_map)

  i = 0
  while i < functions.size()
    replacement = rename_map_get(final_map, functions[i][:name])
    if replacement != nil
      if functions[i][:original_name] == nil
        functions[i][:original_name] = functions[i][:name]
      functions[i][:name] = replacement
      functions[i][:llvm_internal] = true
    i += 1

  mod[:fn_symbol_prefix_hex] = prefix_hex
  mod[:fn_symbol_count] = compact_map.keys().size()
  mod[:fn_hash_symbols] = hash_symbols
  if fn_info_by_name != nil
    mod[:symbol_sidemap_text] = build_symbol_sidemap_text(mod, hash_groups, hash_symbols, fn_info_by_name, prefix_hex)
  else
    mod[:symbol_sidemap_text] = nil

# Print a readable summary of a function's WIRE instructions.
-> dump_wire_func(func, mod)
  << "  fn " + func[:name] + "(" + func[:params].size().to_s() + " params)"
  bi = 0
  while bi < func[:blocks].size()
    << "    " + func[:blocks][bi][:label] + ":"
    instrs = func[:blocks][bi][:instructions]
    ii = 0
    while ii < instrs.size()
      inst = instrs[ii]
      op = wire_kind(inst)
      if op != :scope_push && op != :scope_pop
        line = "      " + op.to_s()
        if wire_get(inst, :temp) != nil
          line = line + " " + wire_get(inst, :temp)
        if op in (:call_direct_i64 :call_direct_void)
          line = line + " @" + wire_get(inst, :name)
          if wire_get(inst, :args) != nil
            line = line + "(" + wire_sequence_size(wire_get(inst, :args)).to_s() + " args)"
        elsif op == :call_method_i64
          line = line + " method"
        elsif op == :ret_i64
          line = line + " " + wire_get(inst, :value).to_s()
        elsif op == :br
          line = line + " -> " + wire_get(inst, :label)
        elsif op == :cond_br
          line = line + " -> " + wire_get(inst, :then_label) + " / " + wire_get(inst, :else_label)
        elsif op == :string_i64
          str_idx = mod[:string_index]
          if str_idx != nil
            text = str_idx[wire_get(inst, :string_id)]
            if text != nil
              if text.size() > 30
                line = line + " \"" + text.slice(0, 30) + "...\""
              else
                line = line + " \"" + text + "\""
        << line
      ii += 1
    bi += 1

-> content_hash_parallel_job_count(count)
  if env("TUNGSTEN_BATCH_WORKER_PROCESS") == "1" || env("TUNGSTEN_PARALLEL_MIDEND") == "0" || env("TUNGSTEN_PARALLEL_CONTENT_HASH") == "0" || runtime_identity() != "compiled-runtime"
    return 1
  if count < 64
    return 1
  requested = 0
  configured = env("TUNGSTEN_MIDEND_JOBS")
  if configured != nil && configured != "" && configured != "auto"
    requested = configured.to_i()
  if requested < 1
    requested = ccall("w_cpu_count")
    if requested > 8
      requested = 8
  if requested < 1
    requested = 1
  if requested > count
    requested = count
  if requested > 32
    requested = 32
  requested

-> content_hash_salted_content(func, lib_paths, content)
  if func[:incremental_core_candidate] == true
    return "cached-core:" + content_hash_identity_field(func[:name]) + content
  if lib_paths != nil && lib_paths[func[:source_path]] == true && func[:source_class] != nil
    return "lib-method:" + content_hash_identity_field(func[:name]) + content
  content

-> content_hash_batch_worker(state)
  batch = state[:batch]
  n = batch.size()
  mod = state[:mod]
  fn_hashes = state[:fn_hashes]
  op_codes = state[:op_codes]
  release_mode = state[:release_mode]
  lib_paths = state[:lib_paths]
  contents = state[:contents]
  hash_contents_arr = state[:hash_contents_arr]
  hashes = state[:hashes]
  # Grab small chunks to avoid atomic cursor contention across workers while
  # keeping load balanced across varying function sizes.
  start_idx = ccall("w_atomic_add", state[:cursor], u0xFFFA000000000008)
  while start_idx < n
    end_idx = start_idx + 8
    if end_idx > n
      end_idx = n
    index = start_idx
    while index < end_idx
      func = batch[index]
      content = canonical_content(func, mod, fn_hashes, op_codes, release_mode)
      hash_content = content_hash_salted_content(func, lib_paths, content)
      contents[index] = content
      hash_contents_arr[index] = hash_content
      hashes[index] = wyhash64_hex_string(hash_content)
      index += 1
    start_idx = ccall("w_atomic_add", state[:cursor], u0xFFFA000000000008)
  true

-> content_hash_commit_entry(func, content, hash_content, h, fn_hashes, fn_contents, hash_contents)
  salt = 0
  resolved = false
  while !resolved
    prior = hash_contents[h]
    if prior == nil
      hash_contents[h] = {hash: h, content: hash_content}
      resolved = true
    elsif prior[:hash] == h && prior[:content] == hash_content
      resolved = true
    else
      salt += 1
      h = wyhash64_hex_string("collision:" + salt.to_s() + ":" + hash_content)
  fn_hash_put(fn_hashes, func[:name], h)
  fn_content_put(fn_contents, func[:name], content)
  nil

-> content_hash_flush_batches(batches, total_count, mod, fn_hashes, fn_contents, hash_contents, op_codes, release_mode)
  if total_count == 0
    return nil
  lib_paths = env("TUNGSTEN_LIBRARY_REACHABILITY") == "0" ? nil : mod[:library_reachability_paths]
  bi = 0
  while bi < batches.size()
    batch = batches[bi]
    n = batch.size()
    if n > 0
      jobs = content_hash_parallel_job_count(n)
      if jobs > 1
        contents = Array.new(n)
        hash_contents_arr = Array.new(n)
        hashes = Array.new(n)
        state = {
          batch: batch,
          mod: mod,
          fn_hashes: fn_hashes,
          op_codes: op_codes,
          release_mode: release_mode,
          lib_paths: lib_paths,
          contents: contents,
          hash_contents_arr: hash_contents_arr,
          hashes: hashes,
          cursor: ccall("w_atomic_new", u0xFFFA000000000000)
        }
        naming_cache_state[:frozen] = true
        workers = []
        w = 1
        while w < jobs
          workers.push(Thread.new ->
            content_hash_batch_worker(state))
          w += 1
        content_hash_batch_worker(state)
        w = 0
        while w < workers.size()
          ccall("w_thread_join_release", workers[w])
          w += 1
        naming_cache_state[:frozen] = false
        i = 0
        while i < n
          content_hash_commit_entry(batch[i], contents[i], hash_contents_arr[i], hashes[i], fn_hashes, fn_contents, hash_contents)
          i += 1
      else
        i = 0
        while i < n
          func = batch[i]
          content = canonical_content(func, mod, fn_hashes, op_codes, release_mode)
          hash_content = content_hash_salted_content(func, lib_paths, content)
          h = wyhash64_hex_string(hash_content)
          content_hash_commit_entry(func, content, hash_content, h, fn_hashes, fn_contents, hash_contents)
          i += 1
    bi += 1
  nil

-> content_hash_tarjan_sccs_bottom_up(n, adj)
  index_of = Array.new(n)
  lowlink = Array.new(n)
  on_stack = Array.new(n)
  tarjan_stack = []
  call_v = []
  call_ei = []
  next_index = 0
  sccs = []
  root = 0
  while root < n
    if index_of[root] == nil
      index_of[root] = next_index
      lowlink[root] = next_index
      next_index += 1
      on_stack[root] = true
      tarjan_stack.push(root)
      call_v.push(root)
      call_ei.push(0)
      while call_v.size() > 0
        top = call_v.size() - 1
        v = call_v[top]
        ei = call_ei[top]
        edges = adj[v]
        n_edges = edges == nil ? 0 : edges.size()
        if ei < n_edges
          w = edges[ei]
          call_ei[top] = ei + 1
          if index_of[w] == nil
            index_of[w] = next_index
            lowlink[w] = next_index
            next_index += 1
            on_stack[w] = true
            tarjan_stack.push(w)
            call_v.push(w)
            call_ei.push(0)
          elsif on_stack[w] == true
            if index_of[w] < lowlink[v]
              lowlink[v] = index_of[w]
        else
          call_v.pop()
          call_ei.pop()
          if lowlink[v] == index_of[v]
            scc = []
            popping = true
            while popping
              w = tarjan_stack.pop()
              on_stack[w] = false
              scc.push(w)
              if w == v
                popping = false
            if scc.size() > 1
              si = 1
              while si < scc.size()
                cur = scc[si]
                sj = si
                while sj > 0 && cur < scc[sj - 1]
                  scc[sj] = scc[sj - 1]
                  sj -= 1
                scc[sj] = cur
                si += 1
            sccs.push(scc)
          if call_v.size() > 0
            parent = call_v[call_v.size() - 1]
            if lowlink[v] < lowlink[parent]
              lowlink[parent] = lowlink[v]
    root += 1
  sccs

# Main pass: hash functions without a cached hash, dedup, rewrite references.
-> content_hash_pass(mod, verbose = false, release_mode = false, emit_sidemap = true)
  functions = mod[:functions]
  # Persistent Core functions already carry their canonical hashes. They must
  # remain in fn_hashes so compact-symbol maps and sidemaps stay byte-identical,
  # but rebuilding their call graph and topological order is redundant. A cold
  # cache miss still walks every candidate before publishing the full closure.
  hash_functions = functions
  if env("TUNGSTEN_LAZY_CONTENT_HASH") != "0"
    hash_functions = []
    fi = 0
    while fi < functions.size()
      if functions[fi][:incremental_core_frozen] != true
        hash_functions.push(functions[fi])
      fi += 1
  mod[:content_hash_function_count] = hash_functions.size()
  mod[:content_hash_skipped_count] = functions.size() - hash_functions.size()
  fn_hashes = {}
  cached_core_hashes = mod[:incremental_core_fn_hashes]
  if cached_core_hashes != nil
    cached_names = cached_core_hashes.keys()
    ci = 0
    while ci < cached_names.size()
      cached_name = cached_names[ci]
      cached_hash = fn_hash_get(cached_core_hashes, cached_name)
      if cached_hash != nil
        fn_hash_put(fn_hashes, cached_name, cached_hash)
      ci += 1
  fn_contents = {}
  hash_contents = {}
  op_codes = {next_code: 0}

  # Pre-build string ID → text index for fast lookup
  strings = mod[:strings]
  str_idx = {}
  si = 0
  while si < strings.size()
    str_idx[strings[si][:id]] = strings[si][:text]
    si += 1
  mod[:string_index] = str_idx

  # Build integer-indexed call graph for O(V + E) Tarjan SCC topological sort
  n_hash = hash_functions.size()
  fn_idx = {}
  fi = 0
  while fi < n_hash
    fn_idx[hash_functions[fi][:name]] = fi
    fi += 1

  adj = Array.new(n_hash)
  fi = 0
  while fi < n_hash
    func = hash_functions[fi]
    edges = nil
    bi = 0
    while bi < func[:blocks].size()
      instrs = func[:blocks][bi][:instructions]
      ii = 0
      while ii < instrs.size()
        inst = instrs[ii]
        callee = nil
        ikind = wire_kind(inst)
        if ikind in (:call_direct_i64 :call_direct_void :call_direct_ptr)
          callee = wire_get(inst, :name)
        elsif ikind == :closure_new
          callee = wire_get(inst, :fn_name)
        elsif ikind == :call_method_i64
          dv_callee = wire_get(inst, :devirt_fn)
          if dv_callee != nil
            dv_idx = fn_idx[dv_callee]
            if dv_idx != nil && dv_idx != fi
              if edges == nil
                edges = []
              edges.push(dv_idx)
          callee = wire_get(inst, :construct_fn)
        if callee != nil
          cidx = fn_idx[callee]
          if cidx != nil && cidx != fi
            if edges == nil
              edges = []
            edges.push(cidx)
        ii += 1
      bi += 1
    adj[fi] = edges
    fi += 1

  sccs = content_hash_tarjan_sccs_bottom_up(n_hash, adj)

  # Pre-warm llvm_param_reg cache on the main thread before parallel wave hashing.
  fi = 0
  while fi < n_hash
    fparams = hash_functions[fi][:params]
    if fparams != nil
      pi = 0
      while pi < fparams.size()
        llvm_param_reg(fparams[pi])
        pi += 1
    fi += 1

  # Group bottom-up SCCs into maximal DAG wave levels so independent
  # functions hash together in a handful of wide waves instead of hundreds of
  # tiny DFS-ordered slices. Multi-node SCC members keep strict ascending wave
  # indices (base_wave + ci) so intra-SCC callee visibility matches sequential
  # Tarjan commit order byte-for-byte.
  scc_id = Array.new(n_hash)
  si = 0
  while si < sccs.size()
    scc = sccs[si]
    ci = 0
    while ci < scc.size()
      scc_id[scc[ci]] = si
      ci += 1
    si += 1

  node_wave = Array.new(n_hash)
  batches = []
  total_batch_fns = 0
  si = 0
  while si < sccs.size()
    scc = sccs[si]
    base_wave = 0
    ci = 0
    while ci < scc.size()
      v = scc[ci]
      edges = adj[v]
      if edges != nil
        ei = 0
        while ei < edges.size()
          w = edges[ei]
          if scc_id[w] != si
            cand = node_wave[w] + 1
            if cand > base_wave
              base_wave = cand
          ei += 1
      ci += 1
    ci = 0
    while ci < scc.size()
      fidx = scc[ci]
      wlevel = base_wave + ci
      node_wave[fidx] = wlevel
      func = hash_functions[fidx]
      if func[:is_toplevel] != true && func[:blocks].size() > 0 && func[:incremental_core_frozen] != true
        while batches.size() <= wlevel
          batches.push([])
        batches[wlevel].push(func)
        total_batch_fns += 1
      ci += 1
    si += 1
  content_hash_flush_batches(batches, total_batch_fns, mod, fn_hashes, fn_contents, hash_contents, op_codes, release_mode)

  # Group by hash
  hash_groups = {}  # hash → [fn_name, ...]
  hkeys = fn_hashes.keys()
  hi = 0
  while hi < hkeys.size()
    fname = hkeys[hi]
    h = fn_hash_get(fn_hashes, fname)
    hash_group_add(hash_groups, h, fname)
    hi += 1
  fn_info_by_name = nil
  if emit_sidemap
    info_functions = mod[:content_hash_info_functions]
    if info_functions == nil
      info_functions = functions
    fn_info_by_name = build_function_info_by_name(info_functions)

  # SHOW_ME_THE_DUPES: print dedup pairs with their WIRE instructions
  show_dupes = env("SHOW_ME_THE_DUPES") != nil

  # Build rename map for duplicates
  fn_by_name = {}
  ffi = 0
  while ffi < functions.size()
    fobj = functions[ffi]
    fn_by_name[fobj[:name]] = {source: fobj[:name], func: fobj}
    ffi += 1
  rename_map = {}
  dedup_count = 0
  gkeys = hash_groups.keys()
  gi = 0
  while gi < gkeys.size()
    group = hash_group_get(hash_groups, gkeys[gi])
    if group.size() > 1
      # Pick canonical name (first alphabetically)
      canonical = group[0]
      ci = 1
      while ci < group.size()
        if group[ci] < canonical
          canonical = group[ci]
        ci += 1
      # Show dedup pairs if requested
      if show_dupes
        << ""
        << "=== DEDUP GROUP (hash " + gkeys[gi].to_s() + ", " + group.size().to_s() + " functions) ==="
        ci = 0
        while ci < group.size()
          # Find the function object
          ffi = 0
          while ffi < functions.size()
            if functions[ffi][:name] == group[ci]
              dump_wire_func(functions[ffi], mod)
              break
            ffi += 1
          ci += 1
      # Map all others to canonical
      canonical_content_value = fn_content_get(fn_contents, canonical)
      centry = fn_by_name[canonical]
      canonical_func = (centry != nil && exact_string_key?(centry[:source], canonical)) ? centry[:func] : function_by_exact_name(functions, canonical)
      canonical_abi = canonical_func != nil ? function_physical_abi(canonical_func) : nil
      if canonical_func != nil && canonical_content_value != nil
        ci = 0
        while ci < group.size()
          gname = group[ci]
          if gname != canonical
            candidate_content = fn_content_get(fn_contents, gname)
            if candidate_content != nil && candidate_content == canonical_content_value
              fentry = fn_by_name[gname]
              candidate_func = (fentry != nil && exact_string_key?(fentry[:source], gname)) ? fentry[:func] : function_by_exact_name(functions, gname)
              if candidate_func != nil && function_physical_abi(candidate_func) == canonical_abi
                rename_map_put(rename_map, gname, canonical)
                dedup_count = dedup_count + 1
          ci += 1
    gi += 1
  if env("TUNGSTEN_LINEAR_WIRE_POSTPROCESS") != "0"
    apply_content_symbols_linear(mod, functions, rename_map, fn_hashes, hash_groups, fn_info_by_name, release_mode)
  else
    # Diagnostic fallback retaining the former multi-walk sequencing.
    if dedup_count > 0
      rewrite_references(mod, rename_map)
      new_functions = []
      fi = 0
      while fi < functions.size()
        if rename_map_get(rename_map, functions[fi][:name]) == nil
          new_functions.push(functions[fi])
        fi += 1
      mod[:functions] = new_functions
      rewrite_known_name_maps(mod, rename_map)
      rewrite_memo_globals(mod, rename_map)
    apply_compact_symbols(mod, fn_hashes, hash_groups, fn_info_by_name)

  mod[:fn_hashes] = fn_hashes
  mod[:fn_dedup_count] = dedup_count
