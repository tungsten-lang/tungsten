# Emitter primitives — string slabs, runtime declarations, and LLVM helpers.

# -- String escaping --

-> escape_llvm_string(s)
  result = StringBuffer(s.size())
  i = 0
  chars = s.chars()
  while i < chars.size()
    ch = chars[i]
    case ch
    when "\\"
      result << "\\5C"
    when "\""
      result << "\\22"
    when "\n"
      result << "\\0A"
    when "\r"
      result << "\\0D"
    when "\t"
      result << "\\09"
    else
      result << ch
    i += 1
  result.to_s()

-> llvm_wvalue_literal(value)
  bits = value.to_i() ## u64
  "u0x" + ccall("w_int_to_hex_str", bits)

-> append_llvm_hex_byte(out, byte)
  b = byte ## u64
  hi = (b >> 4) & 15 ## u64
  lo = b & 15 ## u64
  hex_chars = "0123456789abcdef"
  out << "\\"
  out << hex_chars.slice(hi, 1)
  out << hex_chars.slice(lo, 1)

-> append_llvm_bytes_slice(out, bytes, offset, count)
  i = 0
  while i < count
    byte = bytes[offset + i]
    case byte
    when 92
      out << "\\5C"
    when 34
      out << "\\22"
    when 10
      out << "\\0A"
    when 13
      out << "\\0D"
    when 9
      out << "\\09"
    when 32..126
      out << byte.chr()
    else
      append_llvm_hex_byte(out, byte)
    i += 1

# -- String constants --

-> build_string_wvalues(strings, no_slab = false)
  wvalues = {}  # string_id → i64 WValue (or nil for large strings)
  next_slot = 1  # slot 0 is reserved sentinel
  slab_entries = []  # [{id, text, slot_index, nslots}, ...]
  # Parser/loader strings can carry distinct mode-6 identities despite equal
  # bytes. Hashing those WValues directly lets the module registry admit a
  # duplicate, which violates the slab identity invariant used by optimized
  # string equality. Key buckets by a content digest and resolve the (rare)
  # collision by raw content comparison before assigning final slots.
  canonical_by_digest = {}

  i = 0
  while i < strings.size()
    s = strings[i]
    byte_len = utf8_byte_length(s[:text])
    if byte_len <= 5
      # SSO-5: inline WValue constant
      wvalues[s[:id]] = sso5_wvalue(s[:text])
    elsif byte_len <= 61 && !no_slab
      digest = wyhash64_hex_string(s[:text])
      bucket = canonical_by_digest[digest]
      existing = nil
      if bucket != nil
        bi = 0
        while bi < bucket.size()
          candidate = bucket[bi]
          if ccall("w_string_content_equal", candidate[:text], s[:text])
            existing = candidate
            break
          bi += 1
      if existing != nil
        wvalues[s[:id]] = existing[:wvalue]
      else
        nslots = 1
        if byte_len > 29
          nslots = 2
        slot_index = next_slot
        next_slot = next_slot + nslots
        # Static literals use the canonical slab identity (tag/mode/index).
        # Runtime-created aliases may additionally cache the byte length in
        # bits 28..33; equality and hashing deliberately ignore those bits.
        wv_bits = (w_tag_stringsym + 12 + slot_index * 16) ## i64
        wv = machine_i64_box(wv_bits)
        wvalues[s[:id]] = wv
        slab_entries.push({id: s[:id], text: s[:text], slot: slot_index, nslots: nslots, byte_len: byte_len})
        if bucket == nil
          bucket = []
          canonical_by_digest[digest] = bucket
        bucket.push({text: s[:text], wvalue: wv})
    i += 1

  {wvalues: wvalues, slab_entries: slab_entries, total_slots: next_slot}

# Emit only the string constants that were actually used via raw ptr access in
# the emitted IR, plus the packed static slab data.
-> emit_string_constants(strings, slab_info, needed_ptr_ids)
  out = StringBuffer(strings.size() * 48)
  lbr = "\["
  rbr = "]"
  # Emit only strings still referenced via getelementptr/raw ptr APIs.
  i = 0
  while i < strings.size()
    s = strings[i]
    id = s[:id]
    if needed_ptr_ids[id] == true
      text = s[:text]
      escaped = escape_llvm_string(text)
      byte_len = utf8_byte_length(text) + 1
      out << "@.str."
      out << id.to_s()
      out << " = private unnamed_addr constant "
      out << lbr
      out << byte_len.to_s()
      out << " x i8"
      out << rbr
      out << " c\""
      out << escaped
      out << "\\00\"\n"
    i += 1

  # Emit static slab data as a global byte array
  slab_entries = slab_info[:slab_entries]
  total_slots = slab_info[:total_slots]
  if slab_entries.size() > 0
    total_bytes = total_slots * 32
    out << "\n; Static string slab: "
    out << slab_entries.size().to_s()
    out << " strings, "
    out << total_slots.to_s()
    out << " slots ("
    out << total_bytes.to_s()
    out << " bytes)\n"
    out << "@__static_slab = private constant "
    out << lbr
    out << total_bytes.to_s()
    out << " x i8"
    out << rbr
    out << " c\""
    # Build slab byte array: slot 0 is zeroed (sentinel), then each string's slot(s)
    # Slot 0: 32 zero bytes
    si = 0
    while si < 32
      out << "\\00"
      si += 1
    # Each slab entry: flags + length + payload bytes + zero-fill
    ei = 0
    while ei < slab_entries.size()
      entry = slab_entries[ei]
      byte_len = entry[:byte_len]
      nslots = entry[:nslots]
      bytes = entry[:text].bytes()
      flags = 1
      if nslots == 2
        flags = 3
      ascii = true
      ai = 0
      while ai < bytes.size()
        if bytes[ai] >= 128
          ascii = false
          break
        ai += 1
      if ascii
        flags = flags | 8
      append_llvm_hex_byte(out, flags)
      append_llvm_hex_byte(out, byte_len)
      first_len = byte_len
      if first_len > 30
        first_len = 30
      append_llvm_bytes_slice(out, bytes, 0, first_len)
      remaining = 30 - first_len
      ri = 0
      while ri < remaining
        out << "\\00"
        ri += 1
      if nslots == 2
        second_len = byte_len - first_len
        append_llvm_bytes_slice(out, bytes, first_len, second_len)
        remaining2 = 32 - second_len
        ri2 = 0
        while ri2 < remaining2
          out << "\\00"
          ri2 += 1
      ei += 1
    out << "\", align 8\n"

  out.to_s()
# -- Runtime declarations --

-> declare_runtime
  out = StringBuffer(4096)
  wv = "i64"
  wv2 = join_arg_types2(wv, wv)
  wv3 = join_arg_types3(wv, wv, wv)
  wv4 = join_arg_types4(wv, wv, wv, wv)
  wv5 = wv4 + ", " + wv
  i32_wv = join_arg_types2("i32", wv)
  i64_wv = join_arg_types2("i64", wv)
  ptr_wv = join_arg_types2("ptr", wv)
  wv_ptr = join_arg_types2(wv, "ptr")
  wv_i32 = join_arg_types2(wv, "i32")
  ptr_ptr = join_arg_types2("ptr", "ptr")
  ptr_ptr_wv = join_arg_types3("ptr", "ptr", wv)
  ptr_ptr_i32 = join_arg_types3("ptr", "ptr", "i32")
  ptr_ptr_i32_wv = join_arg_types4("ptr", "ptr", "i32", wv)
  wv_ptr_wv = join_arg_types3(wv, "ptr", wv)
  wv_i32_wv = join_arg_types3(wv, "i32", wv)
  wv_ptr_ptr_i32 = join_arg_types4(wv, "ptr", "ptr", "i32")
  wv2_ptr_i32 = join_arg_types4(wv, wv, "ptr", "i32")

  # Core value constructors
  out << declare_fn("w_int", wv, "i64")
  out << declare_fn("w_to_i64", "i64", wv)
  out << declare_fn("w_expect_i64", "i64", wv)
  out << declare_fn("w_cast_i64", "i64", wv)
  out << declare_fn("w_u64", wv, "i64")
  out << declare_fn("w_to_u64", "i64", wv)
  out << declare_fn("w_index_raw_i64", "i64", wv2)
  out << declare_fn("w_index_raw_u64", "i64", wv2)
  out << declare_fn("w_index_set_raw_i64", "i64", join_arg_types3(wv, wv, "i64"))
  out << declare_fn("w_index_set_raw_u64", "i64", join_arg_types3(wv, wv, "i64"))
  out << declare_fn("w_i128", wv, "i128")
  out << declare_fn("w_to_i128", "i128", wv)
  out << declare_fn("w_u128", wv, "i128")
  out << declare_fn("w_to_u128", "i128", wv)
  # `alwaysinline` on a bodiless declare is a no-op (LLVM can't inline a function
  # it has no body for), and these are never called via @w_bool/@w_nil in practice
  # — the emitter already inlines boolean boxing as `select i1 …, 2, 1` and nil as
  # the constant 0. Keep memory(none)+speculatable (those DO optimize any residual
  # call: CSE, hoist, DCE); drop the dead alwaysinline.
  out << declare_fn_attrs("w_bool", wv, "i64", "nounwind willreturn memory(none) speculatable")
  out << declare_fn_attrs("w_nil", wv, "", "nounwind willreturn memory(none) speculatable")
  out << declare_fn("w_string", wv, "ptr")
  out << declare_fn("w_string_content_equal", wv, wv2)
  out << declare_fn("w_str_to_sym", wv, wv)
  # w_float's body (w_box_double) has a NaN-normalization branch — not worth
  # hand-inlining (miscompile risk on the encoding) and it isn't called via
  # @w_float in practice (float boxing lowers inline). Drop the dead alwaysinline.
  out << declare_fn_attrs("w_float", wv, "double", "nounwind willreturn memory(none) speculatable")
  out << declare_fn("w_decimal", wv, narrow_runtime_param_types("w_decimal").join(", "))
  out << declare_fn("w_decimal_from_digits", wv, wv3)
  out << declare_fn("w_decimal_round", wv, wv2)
  out << declare_fn("w_bigint_literal_cached", wv, "ptr, ptr")
  # Numeric->raw-double coercion for ensure_raw_f64's fallback: converts a boxed
  # double/Decimal/Int correctly (a plain bitcast-unbox only works for a genuine
  # boxed double; a Decimal reinterprets to garbage). memory(read) — a heap
  # Decimal reads its payload.
  out << declare_fn_attrs("w_num_to_f64", "double", wv, "nounwind memory(read)")

  # Domain type constructors
  out << declare_fn("w_currency", wv, narrow_runtime_param_types("w_currency").join(", "))
  out << declare_fn("w_quantity", wv, narrow_runtime_param_types("w_quantity").join(", "))
  out << declare_fn("w_duration_ns", wv, "i64")
  out << declare_fn("w_duration_months_ms", wv, narrow_runtime_param_types("w_duration_months_ms").join(", "))
  out << declare_fn("w_date", wv, narrow_runtime_param_types("w_date").join(", "))
  out << declare_fn("w_ipv4", wv, narrow_runtime_param_types("w_ipv4").join(", "))
  out << declare_fn("w_uuid_from_hex", wv, "ptr")
  out << declare_fn("w_ipv6_from_string", wv, "ptr, i32")
  out << declare_fn("w_rational", wv, narrow_runtime_param_types("w_rational").join(", "))
  out << declare_fn("w_rational_new", wv, wv2)
  out << declare_fn("w_rational_numerator", wv, wv)
  out << declare_fn("w_rational_denominator", wv, wv)
  out << declare_fn("w_box_char", wv, "i32")
  out << declare_fn("w_char_new", wv, wv)
  out << declare_fn("w_color", wv, narrow_runtime_param_types("w_color").join(", "))
  out << declare_fn("w_register_unit", "void", "i32, ptr")
  out << declare_fn("w_register_unit_wv", "void", i32_wv)

  # Arithmetic
  out << declare_fn("w_add", wv, wv2)
  out << declare_fn("w_sub", wv, wv2)
  # Mutate-if-unique (E4 stage 1): guarded-i48 fallbacks for accumulators
  # the mut-candidate analysis proved dead at their compound assignment.
  # preserve_mostcc: matches __attribute__((preserve_most)) on the C
  # definitions and the guarded-fallback callsites (their only callers).
  out << declare_fn_attrs("w_bigint_add_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_sub_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  # Consumed +/- by a raw magnitude. Besides small literals, addition
  # accepts a nonnegative partial from a counted accumulator. Both
  # entries require the ordinary mutate-if-unique proof.
  out << declare_fn_attrs("w_bigint_add_small_mut", wv, join_arg_types2(wv, "i64"), "nounwind")
  out << declare_fn_attrs("w_bigint_sub_small_mut", wv, join_arg_types2(wv, "i64"), "nounwind")
  out << declare_fn_attrs("w_bigint_mul_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_div_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_mod_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_and_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_or_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_xor_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_shl_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_shr_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_mod_pow2_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_div_pow2_mut", "preserve_mostcc " + wv, wv2, "nounwind cold")
  out << declare_fn_attrs("w_bigint_add_mod_pow2_mut", "preserve_mostcc " + wv, wv3, "nounwind cold")
  out << declare_fn_attrs("w_bigint_addmul_mut", "preserve_mostcc " + wv, wv3, "nounwind cold")
  out << declare_fn_attrs("w_bigint_submul_mut", "preserve_mostcc " + wv, wv3, "nounwind cold")
  out << declare_fn("w_bigint_add_dest", wv, wv3)
  # Word-overwrite destination entries (E4 stage 3): same preserve_mostcc
  # contract as the mut family — the C definitions carry
  # __attribute__((preserve_most)).
  out << declare_fn_attrs("w_bigint_add_word_dest", "preserve_mostcc " + wv, wv3, "nounwind cold")
  out << declare_fn_attrs("w_bigint_sub_word_dest", "preserve_mostcc " + wv, wv3, "nounwind cold")
  out << declare_fn_attrs("w_bigint_mul_word_dest", "preserve_mostcc " + wv, wv3, "nounwind cold")
  out << declare_fn("w_mul", wv, wv2)
  out << declare_boxed_call("w_bigint_mul_builtin_exact")
  out << declare_fn("w_pow", wv, wv2)
  out << declare_fn("w_div", wv, wv2)
  out << declare_fn("w_mod", wv, wv2)
  out << declare_fn("w_bigint_mod_pow2", wv, wv2)
  out << declare_fn("w_bigint_div_pow2", wv, wv2)
  # NOTE: the bigint operator seams (__w_bigint_{plus,minus}_src) are
  # deliberately NOT declared here. Every module that calls one DEFINES it,
  # over its own BigInt#+/#- or over the runtime's kernel, and LLVM rejects a
  # declare alongside a define.
  out << declare_fn("w_neg", wv, wv)
  out << declare_fn("w_bit_and", wv, wv2)
  out << declare_fn("w_bit_or", wv, wv2)
  out << declare_fn("w_bit_xor", wv, wv2)
  out << declare_fn("w_bit_shl", wv, wv2)
  out << declare_fn("w_bit_shr", wv, wv2)

  # Comparison
  out << declare_fn("w_eq", wv, wv2)
  out << declare_fn("w_neq", wv, wv2)
  out << declare_fn("w_lt", wv, wv2)
  out << declare_fn("w_gt", wv, wv2)
  out << declare_fn("w_spaceship", wv, wv2)
  out << declare_fn("w_bigint_release_dead_distinct", wv, wv2)
  out << declare_boxed_call("w_bigint_add")
  out << declare_fn("w_bigint_loop_add", wv, wv3)
  out << declare_boxed_call("w_bigint_sub")
  out << declare_boxed_call("w_bigint_div")
  out << declare_boxed_call("w_bigint_mod")
  out << declare_fn("bigint_add_any", wv, wv2)
  out << declare_fn("bigint_sub_any", wv, wv2)
  out << declare_fn("bigint_mul_any", wv, wv2)
  out << declare_fn("bigint_div_any", wv, wv2)
  out << declare_fn("bigint_mod_any", wv, wv2)
  out << declare_fn("w_bigint_and_c", wv, wv2)
  out << declare_fn("w_bigint_or_c", wv, wv2)
  out << declare_fn("w_bigint_xor_c", wv, wv2)
  out << declare_boxed_call("w_bigint_shl")
  out << declare_boxed_call("w_bigint_shl_limb")
  out << declare_boxed_call("w_bigint_shr")
  out << declare_fn("w_bigint_negate_alias", wv, wv)
  out << declare_fn("w_bigint_abs_alias", wv, wv)
  out << declare_fn("w_string_to_i_direct", wv, wv)
  out << declare_fn("w_string_to_f_direct", wv, wv)
  out << declare_fn("w_string_to_d_direct", wv, wv)
  out << declare_fn("w_bigint_sub_dest", wv, wv3)
  out << declare_fn("w_lte", wv, wv2)
  out << declare_fn("w_gte", wv, wv2)

  # I/O
  out << declare_fn("w_puts", wv, wv)
  out << declare_fn("w_print", wv, wv)
  out << declare_fn("w_to_s", wv, wv)
  out << declare_fn("w_str_concat", wv, wv2)
  out << declare_fn("w_str_concat_own", wv, wv3)
  out << declare_fn("w_str_add_rhs", wv, wv2)
  out << declare_fn("w_str_add_rhs_own", wv, wv2)
  out << declare_fn("w_str_add_lhs", wv, wv2)
  out << declare_fn("w_fast_append_str", wv, wv2)
  out << declare_fn("w_strbuf_append_any", wv, wv2)
  out << declare_fn("w_strbuf_append_decimal", wv, wv3)
  out << declare_fn("w_str_concat_i64", wv, join_arg_types3(wv, "i64", wv))
  out << declare_fn("w_i64_concat_str", wv, join_arg_types3("i64", wv, wv))
  out << declare_fn("w_str_concat_int_wv", wv, wv3)
  out << declare_fn("w_int_wv_concat_str", wv, wv3)
  out << declare_fn("w_str_concat_any", wv, wv3)
  out << declare_fn("w_str_append", wv, wv2)
  out << declare_fn("w_slab_freeze_safe", wv, "")
  out << declare_fn("w_type_tables_lock_safe", wv, "")
  out << declare_fn("w_method_tables_lock_safe", wv, "")
  out << "declare void @w_value_free(i64)\n"
  out << "declare void @w_value_release_loop(i64, i64, i64, i64, i64, i64)\n"
  out << "declare void @w_slab_init_static(ptr, i32)\n"
  out << "declare void @w_preflight()\n"
  out << "declare void @__w_loc_set_col(ptr, i32, i32)\n"
  out << declare_fn("w_int_to_hex_str", wv, "i64")
  # Same as w_bool/w_nil: `if`/`while` conditions lower to inline i1 tests, so
  # @w_truthy is never actually called; drop the dead alwaysinline, keep the rest.
  out << declare_fn_attrs("w_truthy", "i64", wv, "nounwind willreturn memory(none) speculatable")

  # Arrays — bare polymorphic constructor and the typed/sized form
  out << declare_fn("w_array_new_empty", wv, "")
  out << declare_fn("w_array_new", wv, "i64, i64")
  out << declare_fn("w_range_pow_sum", wv, "i64, i64, i64, i64")
  out << declare_fn("w_array_reuse_or_new", wv, "ptr, i64, i64")
  out << declare_fn("w_fused_out_reuse_or_new", wv, "ptr, i64, i64")
  out << declare_fn("w_fused_out_reuse_value_or_new", wv, join_arg_types3(wv, "i64", "i64"))
  out << declare_fn("w_array_push", wv, wv2)
  out << declare_fn("w_array_get", wv, wv2)
  # Pure reads: return W_NIL on OOB, never raise, always return. memory(read)+
  # willreturn lets the function-attrs pass propagate purity up through the
  # inlined __w_array_*_i64_fast helpers, so `a[i]` reads CSE and hoist out of
  # loops that don't write the array.
  #
  # Documented exception: for i64-typed elements whose value exceeds the
  # 47-bit inline-int payload, these return through w_int, which ALLOCATES a
  # BigInt — technically a write. This is deliberate: the allocation is
  # invisible to the caller (fresh, unaliased), so the worst a memory(read)-
  # justified CSE can do is merge two structurally-equal BigInts. Keep the
  # attribute; do not "fix" it by dropping the hoisting win.
  out << declare_fn_attrs("w_array_get_i64", wv, join_arg_types2(wv, "i64"), "nounwind willreturn memory(read)")
  out << declare_fn_attrs("w_array_idx_i64", wv, join_arg_types2(wv, "i64"), "nounwind willreturn memory(read)")
  out << declare_fn("w_array_set", wv, wv3)
  out << declare_fn("w_array_set_i64", wv, join_arg_types3(wv, "i64", wv))
  # `.size`/`.cap` read one header field, never raise — memory(read) lets LICM
  # hoist `arr.size` out of read-only loops and CSE repeated reads.
  out << declare_fn_attrs("w_array_size", wv, wv, "nounwind willreturn memory(read)")
  out << declare_fn("w_array_pop", wv, wv)
  out << declare_fn("w_array_shift", wv, wv)
  out << declare_fn_attrs("w_array_cap", wv, wv, "nounwind willreturn memory(read)")

  # Bool arrays
  out << declare_fn("w_bool_array_new", wv, "i64")
  # Pure read: bit-tests packed storage, returns W_FALSE OOB, never raises or
  # allocates — same hoist/CSE rationale as w_array_get_i64 above (and no
  # BigInt exception here: results are only W_TRUE/W_FALSE).
  out << declare_fn_attrs("w_bool_array_get", wv, wv2, "nounwind willreturn memory(read)")
  out << declare_fn("w_bool_array_set", wv, wv3)
  # Dot-prefix elementwise operators (.+ .- .* ./ .| .& .^ .<< .>>)
  out << declare_fn("w_array_add_elem", wv, wv2)
  out << declare_fn("w_array_sub_elem", wv, wv2)
  out << declare_fn("w_array_mul_elem", wv, wv2)
  out << declare_fn("w_array_div_elem", wv, wv2)
  out << declare_fn("w_array_bor_elem", wv, wv2)
  out << declare_fn("w_array_band_elem", wv, wv2)
  out << declare_fn("w_array_bxor_elem", wv, wv2)
  out << declare_fn("w_array_shl_elem", wv, wv2)
  out << declare_fn("w_array_shr_elem", wv, wv2)
  out << declare_fn("w_array_params_check", wv, wv5)
  out << declare_fn("w_array_min_signed", wv, wv)
  out << declare_fn("w_array_min_unsigned", wv, wv)
  out << declare_fn("w_array_min_float", wv, wv)
  out << declare_fn("w_array_max_signed", wv, wv)
  out << declare_fn("w_array_max_unsigned", wv, wv)
  out << declare_fn("w_array_max_float", wv, wv)
  out << declare_fn("w_array_sum_signed", wv, wv)
  out << declare_fn("w_array_sum_unsigned", wv, wv)
  out << declare_fn("w_array_sum_float", wv, wv)
  out << declare_fn("w_array_fastsum_float", wv, wv)
  out << declare_fn("w_array_sumsq_float", wv, wv)
  out << declare_fn("w_array_dot_i8", wv, wv2)
  out << declare_fn("w_array_dot_float", wv, wv2)
  out << declare_fn("w_array_matvec_i8", wv, wv4)
  out << declare_fn("w_array_matmul_i8", wv, wv5)
  out << declare_fn("w_array_cross_float", wv, wv2)
  out << declare_fn("w_array_scale_float", wv, wv2)
  out << declare_fn("w_array_scale_float_bang", wv, wv2)
  out << declare_fn("w_array_cos_signed", wv, wv)
  out << declare_fn("w_array_cos_unsigned", wv, wv)
  out << declare_fn("w_array_cos_float", wv, wv)
  out << declare_fn("w_array_sin_signed", wv, wv)
  out << declare_fn("w_array_sin_unsigned", wv, wv)
  out << declare_fn("w_array_sin_float", wv, wv)
  out << declare_fn("w_array_sqrt_signed", wv, wv)
  out << declare_fn("w_array_sqrt_unsigned", wv, wv)
  out << declare_fn("w_array_sqrt_float", wv, wv)
  out << declare_fn_attrs("w_bool_array_size", wv, wv, "nounwind willreturn memory(read)")

  # String builtins
  # Index/slice/first-byte deliberately stay nounwind-only. Their SSO arms are
  # register-only, but slab/heap inputs read storage and rope inputs flatten,
  # allocate, and cache a result. A whole-function memory(none) or memory(read)
  # contract would therefore let LLVM miscompile valid rope calls. Byte length
  # is the exception: it reads a rope's cached total_len without flattening.
  out << declare_fn("w_string_byte_sum", "i64", join_arg_types3(wv, "i64", "i64"))
  out << declare_fn("w_string_byte_at_raw", wv, join_arg_types2(wv, "i64"))
  out << "declare i64 @w_decimal_width_i64(i64) nounwind memory(none)\n"
  out << "declare i64 @w_decimal_byte_i64(i64, i64, i64) nounwind memory(none)\n"
  out << declare_fn("w_string_idx_raw", wv, join_arg_types2(wv, "i64"))
  out << declare_fn("w_string_slice_raw", wv, join_arg_types3(wv, "i64", "i64"))
  out << declare_fn_attrs("w_string_byte_length", "i64", "i64", "nounwind willreturn memory(read)")
  out << declare_fn("w_string_first_byte", "i64", wv)
  out << declare_fn("w_text_argument", wv, wv)
  out << declare_fn("w_string_index", wv, wv3)
  out << declare_fn("w_string_rindex", wv, wv3)
  out << declare_fn("w_string_repeat", wv, wv2)
  out << declare_fn("w_string_count", wv, wv2)

  out << declare_fn("w_hash_new", wv, "")
  out << declare_fn("w_rt_hash_new_with_cap", wv, "i64")
  out << declare_fn("w_hash_reuse_or_new", wv, "ptr")
  out << declare_fn("w_hash_set", wv, wv3)
  out << declare_fn("w_hash_get", wv, wv2)
  out << declare_fn("w_hash_has_key", wv, wv2)
  out << declare_fn("w_hash_keys", wv, wv)
  out << declare_fn("w_hash_values", wv, wv)
  out << declare_fn("w_hash_delete", wv, wv2)

  # Method dispatch
  out << declare_fn("w_method_call", wv, wv3)
  out << declare_fn("w_super_call", wv, wv4)
  out << declare_fn("w_method_call_fast", wv, wv2_ptr_i32)
  out << declare_fn("w_method_call_cached", wv, join_arg_types5(wv, wv, "ptr", "i32", "ptr"))
  out << declare_fn("w_method_call_pic_0", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_method_call_pic_1", wv, join_arg_types4(wv, wv, wv, "ptr"))
  out << declare_fn("w_method_call_pic_2", wv, join_arg_types5(wv, wv, wv, wv, "ptr"))
  out << declare_fn("w_method_call_pic_1_any", wv, join_arg_types4(wv, wv, wv, "ptr"))
  out << declare_fn("w_method_call_pic_2_any", wv, join_arg_types5(wv, wv, wv, wv, "ptr"))
  out << declare_fn("w_method_call_pic_3_any", wv, join_arg_types6(wv, wv, wv, wv, wv, "ptr"))
  out << declare_fn("w_fast_sym_get", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_fast_sym_set", wv, join_arg_types4(wv, wv, wv, "ptr"))
  out << declare_fn("w_fast_idx_get", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_fast_idx_set", wv, join_arg_types4(wv, wv, wv, "ptr"))
  out << declare_fn("w_fast_size", wv, join_arg_types2(wv, "ptr"))
  out << declare_fn("w_fast_push", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_fast_to_s", wv, join_arg_types2(wv, "ptr"))
  out << declare_fn("w_fast_has_key", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_fast_keys", wv, join_arg_types2(wv, "ptr"))
  out << declare_fn("w_fast_empty", wv, join_arg_types2(wv, "ptr"))
  out << declare_fn("w_fast_starts_with", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_fast_ends_with", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_fast_slice2", wv, join_arg_types4(wv, wv, wv, "ptr"))
  out << declare_fn("w_fast_byte_at", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_fast_strip", wv, join_arg_types2(wv, "ptr"))
  out << declare_fn("w_fast_index", wv, join_arg_types3(wv, wv, "ptr"))
  out << declare_fn("w_fast_abs", wv, join_arg_types2(wv, "ptr"))
  out << declare_fn_attrs("w_value_is_a", wv, wv2, "nounwind willreturn memory(read)")

  # Classes / objects
  out << declare_fn("w_class_new", wv, ptr_wv)
  out << declare_fn("w_class_new_wv", wv, wv2)
  out << declare_fn("w_class_add_method", "void", wv_ptr_ptr_i32)
  out << declare_fn("w_class_add_method_wv", "void", wv2_ptr_i32)
  out << declare_fn("w_class_add_method_range_wv", "void", join_arg_types5(wv, wv, "ptr", "i32", "i32"))
  out << declare_fn("w_class_add_method_splat_wv", "void", join_arg_types6(wv, wv, "ptr", "i32", "i32", "i32"))
  out << declare_fn("w_class_add_static_method", "void", wv_ptr_ptr_i32)
  out << declare_fn("w_class_add_static_method_wv", "void", wv2_ptr_i32)
  out << declare_fn("w_class_add_static_method_range_wv", "void", join_arg_types5(wv, wv, "ptr", "i32", "i32"))
  out << declare_fn("w_class_add_static_method_splat_wv", "void", join_arg_types6(wv, wv, "ptr", "i32", "i32", "i32"))
  out << declare_fn("w_type_class_register_wv", "void", i32_wv)
  out << declare_fn("w_node_kind_class_register_wv", "void", i32_wv)
  out << declare_fn("w_object_new", wv, wv)
  out << declare_fn("w_object_recycle_or_new", wv, wv)
  out << "declare void @w_object_recycle(i64)\n"
  out << declare_fn("w_ivar_get", wv, wv_ptr)
  out << declare_fn("w_ivar_get_wv", wv, wv2)
  out << declare_fn("w_ivar_set", wv, wv_ptr_wv)
  out << declare_fn("w_ivar_set_wv", wv, wv3)
  out << declare_fn("w_ivar_get_idx", wv, wv_i32)
  out << declare_fn("w_ivar_set_idx", wv, wv_i32_wv)

  # PR #2: AST slab node primitives. w_node_alloc returns a
  # W_PACKED_NODE WValue for a freshly bumped arena slot; the field
  # load/store helpers do offset arithmetic on the encoded (sc, off)
  # pair inside the WValue. LTO inlines these at the call site.
  # i64 arg types match how ccall_nobox emits args on the call boundary.
  out << declare_fn("w_node_alloc", wv, "i64, i64")
  out << declare_fn("w_node_field_load", wv, join_arg_types2(wv, "i64"))
  out << declare_fn("w_node_field_store", wv, join_arg_types3(wv, "i64", wv))
  out << declare_fn("w_ast_kind", wv, wv)
  out << declare_fn("w_ast_get", wv, wv2)
  out << declare_fn("w_ast_set", wv, wv3)
  out << declare_fn("w_is_ast_node", wv, wv)
  out << declare_fn("w_ast_children", wv, wv)
  out << declare_fn("w_location_line", wv, wv)
  out << declare_fn("w_location_col", wv, wv)
  out << declare_fn("w_ast_sparse_set", wv, join_arg_types3(wv, "i64", wv))
  out << declare_fn("w_ast_sparse_get", wv, join_arg_types2(wv, "i64"))
  out << declare_fn("w_ast_sparse_copy", wv, wv2)
  out << declare_fn("w_ast_analysis_set", wv, wv2)
  out << declare_fn("w_ast_analysis_get", wv, wv)
  out << declare_fn("w_ast_ivar_offsets_set", wv, wv2)
  out << declare_fn("w_ast_ivar_offsets_get", wv, wv)
  out << declare_fn("w_ast_ivar_count_set", wv, wv2)
  out << declare_fn("w_ast_ivar_count_get", wv, wv)
  out << declare_fn("w_ast_intern_node", wv, i64_wv)
  out << declare_fn("w_ast_intern_str_of", wv, wv)
  out << declare_fn("w_ast_freeze_if_array", wv, wv)
  out << declare_fn("w_ast_body_builder_new", wv, "i64")
  out << declare_fn("w_ast_body_builder_push", wv, join_arg_types3(wv, "i64", wv))
  out << declare_fn("w_ast_body_builder_finish", wv, join_arg_types2(wv, "i64"))
  out << declare_fn("w_node_arena_reset", "void", "")
  out << declare_fn("w_ast_schema_hash_compute", "i64", "")
  # Packed WIRE instruction arena. The handle carries :op as a 9-bit kind;
  # schema-known instructions store fixed-order value slots with no per-slot
  # field symbols in the arena.
  out << declare_fn("w_wire_alloc", wv, "i64, i64")
  out << declare_fn("w_wire_alloc_reserve", wv, "i64, i64, i64")
  out << declare_fn("w_wire_packed_0", wv, "i64")
  out << declare_fn("w_wire_packed_1", wv, i64_wv)
  out << declare_fn("w_wire_packed_2", wv, "i64" + ", " + wv2)
  out << declare_fn("w_wire_packed_3", wv, "i64" + ", " + wv3)
  out << declare_fn("w_wire_packed_4", wv, "i64" + ", " + wv4)
  out << declare_fn("w_wire_packed_5", wv, "i64" + ", " + wv5)
  out << declare_fn("w_wire_packed_6", wv, "i64" + ", " + wv5 + ", " + wv)
  out << declare_fn("w_wire_packed_7", wv, "i64" + ", " + wv5 + ", " + wv2)
  out << declare_fn("w_wire_packed_8", wv, "i64" + ", " + wv5 + ", " + wv3)
  out << declare_fn("w_wire_packed_9", wv, "i64" + ", " + wv5 + ", " + wv4)
  out << declare_fn("w_wire_packed_14", wv, "i64" + ", " + wv5 + ", " + wv5 + ", " + wv4)
  out << declare_fn("w_wire_func_push_inst", wv, wv2)
  out << declare_fn_attrs("w_wire_slot_load", wv, join_arg_types2(wv, "i64"),
                          "nounwind willreturn memory(read)")
  out << declare_fn("w_wire_field_store_at", wv, join_arg_types4(wv, "i64", wv, wv))
  out << declare_fn("w_wire_field_load", wv, wv2)
  out << declare_fn("w_wire_field_load_nil", wv, wv2)
  out << declare_fn("w_wire_field_store", wv, wv3)
  out << declare_fn("w_wire_kind_extern", "i64", wv)
  out << declare_fn("w_is_wire_extern", "i64", wv)
  out << declare_fn("w_wire_store_reset", "i64", "i64")
  out << declare_fn("w_wire_store_mark", "i64", "")
  out << declare_fn("w_wire_clone", wv, wv)
  out << declare_fn("w_wire_temp_operands", wv, wv)
  out << declare_fn("w_wire_apply_subst", wv, wv2)
  out << declare_fn("w_wire_sequence_from_array", wv, wv)
  out << declare_fn_attrs("w_wire_sequence_size", "i64", wv,
                          "nounwind willreturn memory(read)")
  out << declare_fn_attrs("w_wire_sequence_get", wv, join_arg_types2(wv, "i64"),
                          "nounwind willreturn memory(read)")
  out << declare_fn_attrs("w_wire_sequence_set", wv, join_arg_types3(wv, "i64", wv),
                          "nounwind willreturn memory(readwrite)")
  out << declare_fn("w_class_add_ivar", "i32", wv_ptr)
  out << declare_fn("w_class_add_ivar_wv", "i32", wv2)

  # Closures
  out << declare_fn("w_closure_new", wv, ptr_ptr_i32)
  out << declare_fn("w_closure_new_a", wv, "ptr, ptr, i32, i32")
  out << declare_fn("w_destructure_index", wv, join_arg_types2(wv, "i64"))
  out << declare_fn("w_destructure_rest", wv, join_arg_types3(wv, "i64", "i64"))
  out << declare_fn("w_destructure_suffix", wv, join_arg_types4(wv, "i64", "i64", "i64"))
  out << declare_fn("w_closure_cell_new", "ptr", "")
  out << declare_fn("w_closure_call_0", wv, wv)
  out << declare_fn("w_variable_call", wv, wv)
  out << declare_fn("w_closure_call_1", wv, wv2)
  out << declare_fn("w_closure_call_2", wv, wv3)
  out << declare_fn("w_closure_call_3", wv, join_arg_types4(wv, wv, wv, wv))
  out << declare_fn("w_closure_call_4", wv, join_arg_types5(wv, wv, wv, wv, wv))

  # Goroutines
  out << declare_fn("w_goroutine_spawn", wv, wv)
  out << declare_fn("w_goroutine_yield", "void", "")
  out << declare_fn("w_scheduler_run", "void", "")

  # Exceptions
  out << declare_fn("w_exception_push", "ptr", "")
  out << declare_fn("w_exception_push_discard", "ptr", "")
  out << declare_fn("w_exception_push_ensure", "ptr", "")
  out << declare_fn("w_leave_again", "void", wv)
  out << declare_fn("w_exception_wants_error", "i64", "")
  out << declare_fn("w_exception_pop", "void", "")
  out << declare_fn_noreturn("w_raise", "void", wv)
  out << declare_fn_noreturn("w_reraise", "void", wv)
  out << declare_fn_noreturn("w_zero_division", "void", "")
  out << declare_fn_noreturn("w_frozen_array_error", "void", "")
  out << declare_fn("w_exception_error", wv, "")
  out << declare_fn("w_block_return_push", "ptr", "")
  out << declare_fn("w_block_return_pop", "void", "ptr")
  out << declare_fn("w_block_return_value", wv, "ptr")
  out << declare_fn("w_block_return_bits", "i64", "ptr")
  out << declare_fn_noreturn("w_block_return_signal", "void", i64_wv)
  out << declare_fn_attrs("setjmp", "i32", "ptr", "nounwind returns_twice")
  out << declare_fn_attrs("_setjmp", "i32", "ptr", "nounwind returns_twice")

  # Memoization
  out << declare_fn("w_memo_init", "ptr", "ptr")
  out << declare_fn("w_memo_lookup", wv, "ptr, ptr, i32")
  out << declare_fn("w_memo_store", "void", ptr_ptr_i32_wv)
  out << declare_fn("w_memo_save", "void", ptr_ptr)
  out << declare_fn("__w_memo_call0_i64", wv, ptr_ptr)
  out << declare_fn("__w_memo_call1_i64", wv, ptr_ptr_wv)
  out << declare_fn("__w_memo_call2_i64", wv, join_arg_types4("ptr", "ptr", wv, wv))

  # Threads
  out << declare_fn("w_thread_spawn", wv, wv)
  out << declare_fn("w_thread_spawn_slots", wv, wv)
  out << declare_fn("w_thread_join", wv, wv)
  out << declare_fn("w_thread_join_timeout", wv, join_arg_types2(wv, "i64"))
  out << declare_fn("w_thread_alive", wv, wv)
  out << declare_fn("w_thread_kill", wv, wv)
  out << declare_fn("w_ctx_local_alloc", wv, wv)
  out << declare_fn("w_ctx_local_get", wv, wv)
  out << declare_fn("w_ctx_local_set", wv, wv2)

  # Channels
  out << declare_fn("w_mutex_new", wv, "")
  out << declare_fn("w_mutex_lock", wv, wv)
  out << declare_fn("w_mutex_try_lock", wv, wv)
  out << declare_fn("w_mutex_unlock", wv, wv)
  out << declare_fn("w_mutex_locked", wv, wv)
  out << declare_fn("w_chan_new", wv, wv)
  out << declare_fn("w_chan_new_unbounded", wv, "")
  out << declare_fn("w_chan_send", wv, wv2)
  out << declare_fn("w_chan_try_send", wv, wv2)
  out << declare_fn("w_chan_try_send_result", wv, wv2)
  out << declare_fn("w_chan_send_timeout", wv, wv3)
  out << declare_fn("w_chan_recv", wv, wv)
  out << declare_fn("w_chan_recv_result", wv, wv)
  out << declare_fn("w_chan_try_recv_result", wv, wv)
  out << declare_fn("w_chan_recv_timeout_result", wv, wv2)
  out << declare_fn("w_sync_handle_kind_support", wv, wv)
  out << declare_fn("w_chan_close", wv, wv)

  # Argv / clock / primality
  out << declare_fn("w_argv_init", "void", "i32, ptr")
  out << declare_fn("__w_type", wv, wv)
  out << declare_fn_noreturn("__w_exit", wv, wv)
  out << declare_fn("__w_argv", wv, "")
  out << declare_fn("w_executable_path", wv, "")
  out << declare_fn("w_executable_dir", wv, "")
  out << declare_fn("w_runtime_dir", wv, "")
  out << declare_fn("__w_read_file", wv, wv)
  out << declare_fn("__w_read_file_bytes", wv, wv)
  out << declare_fn("__w_file_exists", wv, wv)
  out << declare_fn("__w_file_read_dir", wv, wv)
  out << declare_fn("__w_file_join", wv, wv2)
  out << declare_fn("__w_write_file", wv, wv2)
  out << declare_fn("__w_write_file_n", wv, wv3)
  out << declare_fn("__w_file_rm", wv, wv)
  out << declare_fn("__w_file_mmap", wv, wv)
  out << declare_fn("__w_mmap_length", wv, wv)
  out << declare_fn("__w_mmap_byte_at", wv, wv2)
  out << declare_fn("__w_mmap_close", wv, wv)
  out << declare_fn("__w_mmap_as_typed", wv, join_arg_types2(wv, "i64"))

  # Math.* libm wrappers
  out << declare_fn("w_math_exp", wv, wv)
  out << declare_fn("w_math_log", wv, wv)
  out << declare_fn("w_math_expm1", wv, wv)
  out << declare_fn("w_math_log1p", wv, wv)
  out << declare_fn("w_math_sin", wv, wv)
  out << declare_fn("w_math_cos", wv, wv)
  out << declare_fn("w_math_tan", wv, wv)
  out << declare_fn("w_math_asin", wv, wv)
  out << declare_fn("w_math_acos", wv, wv)
  out << declare_fn("w_math_atan", wv, wv)
  out << declare_fn("w_math_cbrt", wv, wv)
  out << declare_fn("w_math_sqrt", wv, wv)
  out << declare_fn("w_math_floor", wv, wv)
  out << declare_fn("w_math_ceil", wv, wv)
  out << declare_fn("w_math_round", wv, wv)
  out << declare_fn("w_math_abs", wv, wv)
  out << declare_fn("w_math_pow", wv, wv2)
  out << declare_fn("w_math_ldexp", wv, wv2)
  out << declare_fn("w_math_atan2", wv, wv2)
  out << declare_fn("w_math_hypot", wv, wv2)
  out << declare_fn("w_math_fma", wv, wv3)

  # Raw libm — targets of :call_libm_f64 (the Math.* fast path on unboxed
  # operands). memory(none) is required for the loop vectorizer to widen
  # these to -fveclib SIMD variants (_simd_sin_d2 & co.) — a call that may
  # write memory only gets scalarized inside the vector loop. It is safe
  # here even where libm sets errno on range errors (glibc exp/log/pow):
  # Tungsten exposes no errno surface, so that write is never observable.
  libm_attrs = "nounwind willreturn memory(none)"
  dd = join_arg_types2("double", "double")
  out << declare_fn_attrs("sin", "double", "double", libm_attrs)
  out << declare_fn_attrs("cos", "double", "double", libm_attrs)
  out << declare_fn_attrs("tan", "double", "double", libm_attrs)
  out << declare_fn_attrs("asin", "double", "double", libm_attrs)
  out << declare_fn_attrs("acos", "double", "double", libm_attrs)
  out << declare_fn_attrs("atan", "double", "double", libm_attrs)
  out << declare_fn_attrs("cbrt", "double", "double", libm_attrs)
  out << declare_fn_attrs("exp", "double", "double", libm_attrs)
  out << declare_fn_attrs("log", "double", "double", libm_attrs)
  out << declare_fn_attrs("expm1", "double", "double", libm_attrs)
  out << declare_fn_attrs("log1p", "double", "double", libm_attrs)
  out << declare_fn_attrs("sqrt", "double", "double", libm_attrs)
  out << declare_fn_attrs("floor", "double", "double", libm_attrs)
  out << declare_fn_attrs("ceil", "double", "double", libm_attrs)
  out << declare_fn_attrs("round", "double", "double", libm_attrs)
  out << declare_fn_attrs("fabs", "double", "double", libm_attrs)
  out << declare_fn_attrs("pow", "double", dd, libm_attrs)
  out << declare_fn_attrs("atan2", "double", dd, libm_attrs)
  out << declare_fn_attrs("hypot", "double", dd, libm_attrs)
  # Intrinsic twins of the libm names above (see libm_intrinsic_symbol).
  # `speculatable` matches the attributes LLVM gives these intrinsics itself.
  intr_attrs = "nounwind willreturn memory(none) speculatable"
  out << declare_fn_attrs("llvm.sqrt.f64", "double", "double", intr_attrs)
  out << declare_fn_attrs("llvm.fabs.f64", "double", "double", intr_attrs)
  out << declare_fn_attrs("llvm.floor.f64", "double", "double", intr_attrs)
  out << declare_fn_attrs("llvm.ceil.f64", "double", "double", intr_attrs)
  out << declare_fn_attrs("llvm.round.f64", "double", "double", intr_attrs)
  out << declare_fn_attrs("llvm.trunc.f64", "double", "double", intr_attrs)
  out << declare_fn_attrs("llvm.fptosi.sat.i64.f64", "i64", "double", intr_attrs)
  out << declare_fn_attrs("llvm.fptoui.sat.i64.f64", "i64", "double", intr_attrs)
  # Two-lane forms and the all-lanes test, called by lane kernels
  # (lowering/lane_kernel.w).
  v2 = "<2 x double>"
  out << declare_fn_attrs("llvm.fmuladd.v2f64", v2, v2 + ", " + v2 + ", " + v2, intr_attrs)
  out << declare_fn_attrs("llvm.sqrt.v2f64", v2, v2, intr_attrs)
  out << declare_fn_attrs("llvm.fabs.v2f64", v2, v2, intr_attrs)
  out << declare_fn_attrs("llvm.vector.reduce.umin.v4i32", "i32", "<4 x i32>", intr_attrs)
  # IEEE-754-2019 minimumNumber/maximumNumber intrinsics (NaN = missing
  # data; single fminnm/fmaxnm on AArch64). The fused-pipeline raw f64
  # min/max combine calls these only when the host clang knows them
  # (host_cc_supports_llvm_fminmaxnum?), and the usage filter drops the
  # declares from every other module, so emitted IR stays parseable by
  # older clangs.
  out << declare_fn_attrs("llvm.minimumnum.f64", "double", dd, libm_attrs)
  out << declare_fn_attrs("llvm.maximumnum.f64", "double", dd, libm_attrs)
  # Population count (always available; every clang knows llvm.ctpop).
  out << "declare i64 @llvm.ctpop.i64(i64)\n"


  # Float bit-cast
  out << declare_fn("w_float_from_u32_bits", wv, wv)
  out << declare_fn("w_float_to_u32_bits", wv, wv)
  out << declare_fn("w_float_from_u64_bits", wv, wv)
  out << declare_fn("w_float_to_u64_bits", wv, wv)
  out << declare_fn("__w_system", wv, wv)
  out << declare_fn("__w_capture", wv, wv)
  out << declare_fn("__w_argv_count", wv, "")
  out << declare_fn("__w_argv_at", wv, wv)
  out << declare_fn("__w_clock_ms", wv, "")
  out << declare_fn("__w_sleep_ms", wv, "i64")
  out << declare_fn("__w_clock", wv, "")
  out << declare_fn("__w_cpu_count", wv, "")
  out << declare_fn("__w_l1d_cache_bytes", wv, "")
  out << declare_fn("__w_l2_cache_bytes", wv, "")
  out << declare_fn("__w_cpus_per_l2", wv, "")
  out << declare_fn("__w_prime_aks", wv, wv)

  # Direct built-in constructors (skip method dispatch)
  out << declare_fn("w_response_new_wv", wv, wv2)
  out << declare_fn("w_strbuf_new", wv, wv)
  out << declare_fn("w_strbuf_reuse_or_new", wv, "ptr, i64")
  out << declare_fn("w_array_recycle_or_new_empty", wv, "")
  out << declare_fn("w_hash_recycle_or_new", wv, "")
  out << declare_fn("w_hash_reuse_and_drain_or_new", wv, "ptr")
  out << declare_fn("w_array_recycle_or_new", wv, "i64, i64")
  out << declare_fn("w_array_reuse_or_new_empty", wv, "ptr")
  out << declare_fn("w_strbuf_recycle_or_new", wv, "i64")
  out << declare_fn("w_array_recycle_public", "void", wv)
  out << declare_fn("w_hash_recycle", "void", wv)
  out << declare_fn("w_array_recycle", "void", wv)
  out << declare_fn("w_strbuf_recycle", "void", wv)
  out << declare_fn("w_cleanup_push", "void", wv_ptr)
  out << declare_fn("w_cleanup_pop", "void", "")
  out << declare_fn("w_array_copy_range", wv, wv4)
  out << declare_fn("__w_file_link", wv, wv2)
  out << declare_fn("__w_file_chmod", wv, wv2)
  out << declare_fn("__w_file_touch", wv, wv)
  out << declare_fn("__w_rename", wv, wv2)
  out << declare_fn("__w_temp_file_for", wv, wv)
  out << declare_fn("__w_fsync_path", wv, wv)
  out << declare_fn("__w_fsync_parent", wv, wv)
  out << declare_fn("__w_unlink", wv, wv)
  out << declare_fn("__w_file_unlink_strict", wv, wv)

  # Low-level POSIX / OS / cross-module declarations for core/runtime/*.w
  # (filtered by filter_runtime_decls — zero overhead unless referenced).
  out << "declare void @w_trace_tables(ptr)\n"
  out << "declare ptr @memchr(ptr, i32, i64) nounwind\n"
  out << "declare i64 @strlen(ptr) nounwind\n"
  out << "declare i32 @strcmp(ptr, ptr) nounwind\n"
  out << "declare i32 @strncmp(ptr, ptr, i64) nounwind\n"
  out << "declare i32 @strcasecmp(ptr, ptr) nounwind\n"
  out << "declare i32 @strncasecmp(ptr, ptr, i64) nounwind\n"
  out << "declare ptr @strdup(ptr) nounwind\n"
  out << "declare ptr @strndup(ptr, i64) nounwind\n"
  out << "declare ptr @strchr(ptr, i32) nounwind\n"
  out << "declare ptr @strrchr(ptr, i32) nounwind\n"
  out << "declare ptr @strstr(ptr, ptr) nounwind\n"
  out << "declare double @strtod(ptr, ptr) nounwind\n"
  out << "declare i64 @strtoll(ptr, ptr, i32) nounwind\n"
  out << "declare i64 @strtoull(ptr, ptr, i32) nounwind\n"
  out << "declare ptr @getenv(ptr) nounwind\n"
  out << "declare i32 @setenv(ptr, ptr, i32) nounwind\n"
  out << "declare i32 @unsetenv(ptr) nounwind\n"
  out << "declare void @exit(i32) noreturn nounwind\n"
  out << "declare void @_exit(i32) noreturn nounwind\n"
  out << "declare void @abort() noreturn nounwind\n"
  out << "declare i32 @getpid() nounwind\n"
  out << "declare i32 @getppid() nounwind\n"
  out << "declare i32 @getuid() nounwind\n"
  out << "declare i32 @geteuid() nounwind\n"
  out << "declare ptr @fopen(ptr, ptr) nounwind\n"
  out << "declare ptr @fdopen(i32, ptr) nounwind\n"
  out << "declare i32 @fclose(ptr) nounwind\n"
  out << "declare i64 @fread(ptr, i64, i64, ptr) nounwind\n"
  out << "declare i64 @fwrite(ptr, i64, i64, ptr) nounwind\n"
  out << "declare i32 @fflush(ptr) nounwind\n"
  out << "declare i32 @fputc(i32, ptr) nounwind\n"
  out << "declare i32 @fgetc(ptr) nounwind\n"
  out << "declare ptr @fgets(ptr, i32, ptr) nounwind\n"
  out << "declare i32 @fseeko(ptr, i64, i32) nounwind\n"
  out << "declare i64 @ftello(ptr) nounwind\n"
  out << "declare i32 @feof(ptr) nounwind\n"
  out << "declare i32 @ferror(ptr) nounwind\n"
  out << "declare i32 @fileno(ptr) nounwind\n"
  out << "declare i64 @getline(ptr, ptr, ptr) nounwind\n"
  out << "declare i32 @fsync(i32) nounwind\n"
  out << "declare i32 @remove(ptr) nounwind\n"
  out << "declare i32 @rename(ptr, ptr) nounwind\n"
  out << "declare i32 @open(ptr, i32, ...) nounwind\n"
  out << "declare i32 @fcntl(i32, i32, ...) nounwind\n"
  out << "declare i32 @ioctl(i32, i64, ...) nounwind\n"
  out << "declare i64 @read(i32, ptr, i64) nounwind\n"
  out << "declare i64 @pread(i32, ptr, i64, i64) nounwind\n"
  out << "declare i64 @write(i32, ptr, i64) nounwind\n"
  out << "declare i64 @pwrite(i32, ptr, i64, i64) nounwind\n"
  out << "declare i64 @lseek(i32, i64, i32) nounwind\n"
  out << "declare i32 @close(i32) nounwind\n"
  out << "declare i32 @dup(i32) nounwind\n"
  out << "declare i32 @dup2(i32, i32) nounwind\n"
  out << "declare i32 @pipe(ptr) nounwind\n"
  out << "declare i32 @unlink(ptr) nounwind\n"
  out << "declare ptr @getcwd(ptr, i64) nounwind\n"
  out << "declare i32 @chdir(ptr) nounwind\n"
  out << "declare i32 @rmdir(ptr) nounwind\n"
  out << "declare i32 @isatty(i32) nounwind\n"
  out << "declare i64 @readlink(ptr, ptr, i64) nounwind\n"
  out << "declare i32 @symlink(ptr, ptr) nounwind\n"
  out << "declare i32 @link(ptr, ptr) nounwind\n"
  out << "declare i32 @chmod(ptr, i32) nounwind\n"
  out << "declare i32 @fchmod(i32, i32) nounwind\n"
  out << "declare i32 @ftruncate(i32, i64) nounwind\n"
  out << "declare i32 @utimes(ptr, ptr) nounwind\n"
  out << "declare ptr @realpath(ptr, ptr) nounwind\n"
  out << "declare i64 @sysconf(i32) nounwind\n"
  out << "declare i32 @mkdir(ptr, i32) nounwind\n"
  out << "declare i32 @mkstemp(ptr) nounwind\n"
  out << "declare ptr @mkdtemp(ptr) nounwind\n"
  out << "declare ptr @opendir(ptr) nounwind\n"
  out << "declare ptr @readdir(ptr) nounwind\n"
  out << "declare i32 @closedir(ptr) nounwind\n"
  out << "declare i32 @stat(ptr, ptr) nounwind\n"
  out << "declare i32 @lstat(ptr, ptr) nounwind\n"
  out << "declare i32 @fstat(i32, ptr) nounwind\n"
  out << "declare i32 @\"_stat$INODE64\"(ptr, ptr) nounwind\n"
  out << "declare i32 @\"_lstat$INODE64\"(ptr, ptr) nounwind\n"
  out << "declare i32 @\"_fstat$INODE64\"(i32, ptr) nounwind\n"
  out << "declare i32 @_NSGetExecutablePath(ptr, ptr) nounwind\n"
  out << "declare ptr @__error() nounwind\n"
  out << "declare ptr @__errno_location() nounwind\n"
  out << "declare ptr @mmap(ptr, i64, i32, i32, i32, i64) nounwind\n"
  out << "declare i32 @munmap(ptr, i64) nounwind\n"
  out << "declare i32 @mprotect(ptr, i64, i32) nounwind\n"
  out << "declare i32 @madvise(ptr, i64, i32) nounwind\n"
  out << "declare i32 @posix_memalign(ptr, i64, i64) nounwind\n"
  out << "declare ptr @dlopen(ptr, i32) nounwind\n"
  out << "declare ptr @dlsym(ptr, ptr) nounwind\n"
  out << "declare i32 @dlclose(ptr) nounwind\n"
  out << "declare ptr @dlerror() nounwind\n"
  out << "declare i32 @fork() nounwind\n"
  out << "declare i32 @execve(ptr, ptr, ptr) nounwind\n"
  out << "declare i32 @execvp(ptr, ptr) nounwind\n"
  out << "declare i32 @waitpid(i32, ptr, i32) nounwind\n"
  out << "declare i32 @kill(i32, i32) nounwind\n"
  out << "declare ptr @signal(i32, ptr) nounwind\n"
  out << "declare i32 @sigaction(i32, ptr, ptr) nounwind\n"
  out << "declare i32 @posix_spawn(ptr, ptr, ptr, ptr, ptr, ptr) nounwind\n"
  out << "declare i32 @posix_spawnp(ptr, ptr, ptr, ptr, ptr, ptr) nounwind\n"
  out << "declare void @dispatch_apply_f(i64, ptr, ptr, ptr) nounwind\n"
  out << "declare i32 @pthread_create(ptr, ptr, ptr, ptr) nounwind\n"
  out << "declare i32 @pthread_join(ptr, ptr) nounwind\n"
  out << "declare i32 @pthread_detach(ptr) nounwind\n"
  out << "declare ptr @pthread_self() nounwind\n"
  out << "declare i32 @pthread_mutex_init(ptr, ptr) nounwind\n"
  out << "declare i32 @pthread_mutex_destroy(ptr) nounwind\n"
  out << "declare i32 @pthread_mutex_lock(ptr) nounwind\n"
  out << "declare i32 @pthread_mutex_trylock(ptr) nounwind\n"
  out << "declare i32 @pthread_mutex_unlock(ptr) nounwind\n"
  out << "declare i32 @pthread_cond_init(ptr, ptr) nounwind\n"
  out << "declare i32 @pthread_cond_destroy(ptr) nounwind\n"
  out << "declare i32 @pthread_cond_wait(ptr, ptr) nounwind\n"
  out << "declare i32 @pthread_cond_timedwait(ptr, ptr, ptr) nounwind\n"
  out << "declare i32 @pthread_cond_signal(ptr) nounwind\n"
  out << "declare i32 @pthread_cond_broadcast(ptr) nounwind\n"
  out << "declare i32 @sched_yield() nounwind\n"
  out << "declare i32 @nanosleep(ptr, ptr) nounwind\n"
  out << "declare i32 @usleep(i32) nounwind\n"
  out << "declare i32 @clock_gettime(i32, ptr) nounwind\n"
  out << "declare i32 @gettimeofday(ptr, ptr) nounwind\n"
  out << "declare i64 @mach_absolute_time() nounwind\n"
  out << "declare i32 @mach_timebase_info(ptr) nounwind\n"
  out << "declare i32 @sysctl(ptr, i32, ptr, ptr, ptr, i64) nounwind\n"
  out << "declare i32 @sysctlbyname(ptr, ptr, ptr, ptr, i64) nounwind\n"
  out << "declare i32 @kqueue() nounwind\n"
  out << "declare i32 @kevent(i32, ptr, i32, ptr, i32, ptr) nounwind\n"
  out << "declare i32 @epoll_create1(i32) nounwind\n"
  out << "declare i32 @epoll_ctl(i32, i32, i32, ptr) nounwind\n"
  out << "declare i32 @epoll_wait(i32, ptr, i32, i32) nounwind\n"
  out << "declare i32 @eventfd(i32, i32) nounwind\n"
  out << "declare i32 @poll(ptr, i32, i32) nounwind\n"
  out << "declare i32 @select(i32, ptr, ptr, ptr, ptr) nounwind\n"
  out << "declare i32 @socket(i32, i32, i32) nounwind\n"
  out << "declare i32 @socketpair(i32, i32, i32, ptr) nounwind\n"
  out << "declare i32 @bind(i32, ptr, i32) nounwind\n"
  out << "declare i32 @listen(i32, i32) nounwind\n"
  out << "declare i32 @accept(i32, ptr, ptr) nounwind\n"
  out << "declare i32 @connect(i32, ptr, i32) nounwind\n"
  out << "declare i64 @send(i32, ptr, i64, i32) nounwind\n"
  out << "declare i64 @sendto(i32, ptr, i64, i32, ptr, i32) nounwind\n"
  out << "declare i64 @recv(i32, ptr, i64, i32) nounwind\n"
  out << "declare i64 @recvfrom(i32, ptr, i64, i32, ptr, ptr) nounwind\n"
  out << "declare i32 @setsockopt(i32, i32, i32, ptr, i32) nounwind\n"
  out << "declare i32 @getsockopt(i32, i32, i32, ptr, ptr) nounwind\n"
  out << "declare i32 @getsockname(i32, ptr, ptr) nounwind\n"
  out << "declare i32 @getpeername(i32, ptr, ptr) nounwind\n"
  out << "declare i32 @shutdown(i32, i32) nounwind\n"
  out << "declare i32 @getaddrinfo(ptr, ptr, ptr, ptr) nounwind\n"
  out << "declare void @freeaddrinfo(ptr) nounwind\n"
  out << "declare i32 @inet_pton(i32, ptr, ptr) nounwind\n"
  out << "declare ptr @inet_ntop(i32, ptr, ptr, i32) nounwind\n"
  out << "declare i32 @tcgetattr(i32, ptr) nounwind\n"
  out << "declare i32 @tcsetattr(i32, i32, ptr) nounwind\n"
  out << "declare void @arc4random_buf(ptr, i64) nounwind\n"
  out << "declare i32 @getentropy(ptr, i64) nounwind\n"
  out << "declare void @_longjmp(ptr, i32) noreturn nounwind\n"
  out << "declare void @longjmp(ptr, i32) noreturn nounwind\n"
  out << "declare ptr @llvm.threadlocal.address.p0(ptr) nounwind willreturn memory(none)\n"
  out << "declare void @llvm.trap() cold noreturn nounwind\n"
  out << "declare void @w_gc_alloc_slow(i32, ptr, i64) nounwind\n"
  out << "declare void @w_gc_register_reuse_slot(ptr) nounwind\n"
  out << "declare void @w_bigint_release_extern(i64) nounwind\n"
  out << "declare i64 @w_bigint_mark_shared_extern(i64) nounwind\n"
  out << "declare i64 @w_bigint_from_i128_parts(i64, i64) nounwind\n"
  out << "declare double @w_bigint_to_double_extern(i64) nounwind\n"
  out << "declare i32 @w_bigint_cmp_extern(i64, i64) nounwind\n"
  out << "declare i64 @w_rt_bigint_compare_mag(i64, i64, i64) nounwind\n"
  out << "declare i32 @w_bigint_eq_i64_extern(i64, i64) nounwind\n"
  out << "declare i64 @w_bigint_hash_extern(i64) nounwind\n"
  out << "declare i64 @w_bigint_to_s_extern(i64) nounwind\n"
  out << "declare i64 @w_bigint_from_dec_str(i64) nounwind\n"
  out << "declare i64 @w_bytes_new(i64) nounwind\n"
  out << "declare i64 @w_array_view(i64, i64, i64) nounwind\n"
  out << "declare i64 @w_big_array_view(ptr, i64, i64) nounwind\n"
  out << "declare i64 @w_rt_array_slot_load_decoded(ptr, i64) nounwind\n"
  out << "declare void @w_str_data(i64, ptr, ptr, ptr) nounwind\n"

  out.to_s()

# Domain-literal constructors whose C parameters are narrower than a WValue
# word. The literal lowering calls them with typed operands, but source code
# (the tree walker evaluating the same literals) also reaches them through a
# plain `ccall`, which passes i64 words. This table is the ONE definition of
# their signature: the declarations above are rendered from it, and
# render_narrowed_call_args truncates i64 words to it — exactly what the
# native C ABI does implicitly with a wider register, made explicit so the
# call is well-typed IR (WebAssembly traps on a mistyped call).
-> narrow_runtime_param_types(name)
  case name
  when "w_decimal"
    return ["i64", "i32"]
  when "w_currency", "w_quantity"
    return ["i32", "i64", "i32"]
  when "w_duration_months_ms", "w_rational"
    return ["i32", "i32"]
  when "w_color"
    return ["i32", "i32", "i32", "i32"]
  when "w_ipv4"
    return ["i32", "i32", "i32", "i32", "i32"]
  when "w_date"
    return ["i32", "i32", "i32", "i32", "i32", "i32", "i32"]
  nil

# Shared with direct-call lowering, ownership and the pre-render verifier.
-> declare_boxed_call(name)
  spec = runtime_call_contract(name)
  args = Array.new(spec[:arity], "i64")
  declare_fn(name, "i64", args.join(", "))

-> declare_fn(name, ret_type, arg_types_str)
  declare_fn_attrs(name, ret_type, arg_types_str, "nounwind")

-> declare_fn_noreturn(name, ret_type, arg_types_str)
  declare_fn_attrs(name, ret_type, arg_types_str, "noreturn cold nounwind")

# The LLVM symbol a :call_libm_f64 target is actually emitted as.
#
# For the six libm names below the intrinsic is an exact semantic twin that
# lowers to ONE machine instruction (fsqrt/fabs/frintm/frintp/frinta/frintz on
# AArch64), so the mapping costs nothing — and it is what makes them
# vectorizable. A bare `call double @sqrt(...)` is an opaque libcall: LLVM's
# SLP bundler refuses to widen it, so n-body's ten pairwise `.sqrt` calls stay
# scalar while clang -O3 on the identical C emits `fsqrt.2d`. `llvm.sqrt.f64`
# has a <2 x double> form the bundler knows.
#
# errno is not lost: these declarations already carry memory(none) (the
# comment on libm_attrs in declare_runtime explains why that is sound here),
# so the libcall was never observably setting it either.
#
# Transcendentals (sin/cos/tan/exp/log/pow/…) deliberately keep the libm name:
# their widening goes through clang's -fveclib libcall mapping (_simd_sin_d2 &
# co.), which matches on the C name, and the intrinsic form would lose it.
-> libm_intrinsic_symbol(name)
  if name == "sqrt"
    return "llvm.sqrt.f64"
  if name == "fabs"
    return "llvm.fabs.f64"
  if name == "floor"
    return "llvm.floor.f64"
  if name == "ceil"
    return "llvm.ceil.f64"
  if name == "round"
    return "llvm.round.f64"
  if name == "trunc"
    return "llvm.trunc.f64"
  name

-> declare_fn_attrs(name, ret_type, arg_types_str, attrs)
  out = StringBuffer(ret_type.size() + name.size() + arg_types_str.size() + attrs.size() + 20)
  out << "declare "
  out << ret_type
  out << " @"
  out << name
  out << "("
  out << arg_types_str
  out << ") "
  out << attrs
  out << "\n"
  out.to_s()

-> join_arg_types2(lhs, rhs)
  out = StringBuffer(lhs.size() + rhs.size() + 2)
  out << lhs
  out << ", "
  out << rhs
  out.to_s()

-> join_arg_types3(a, b, c)
  out = StringBuffer(a.size() + b.size() + c.size() + 4)
  out << a
  out << ", "
  out << b
  out << ", "
  out << c
  out.to_s()

-> join_arg_types4(a, b, c, d)
  out = StringBuffer(a.size() + b.size() + c.size() + d.size() + 6)
  out << a
  out << ", "
  out << b
  out << ", "
  out << c
  out << ", "
  out << d
  out.to_s()

-> join_arg_types5(a, b, c, d, e)
  out = StringBuffer(a.size() + b.size() + c.size() + d.size() + e.size() + 8)
  out << a
  out << ", "
  out << b
  out << ", "
  out << c
  out << ", "
  out << d
  out << ", "
  out << e
  out.to_s()

-> join_arg_types6(a, b, c, d, e, f)
  out = StringBuffer(a.size() + b.size() + c.size() + d.size() + e.size() + f.size() + 10)
  out << a
  out << ", "
  out << b
  out << ", "
  out << c
  out << ", "
  out << d
  out << ", "
  out << e
  out << ", "
  out << f
  out.to_s()

# -- Runtime declaration filtering --

# Extract function name from a declare line: "declare i64 @w_foo(...)" → "w_foo"
-> runtime_decl_name(line)
  at = line.index("@")
  if at == nil
    return nil
  tail = line.slice(at + 1, line.size() - at - 1)
  lparen = tail.index("(")
  if lparen == nil
    return nil
  tail.slice(0, lparen)

# Filter runtime declarations to only those in the used_fns set.
# Inline fast-path helpers for raw-index array reads, emitted as private
# alwaysinline IR functions so LLVM folds the polymorphic-array (ebits=65)
# fast path into every call site without needing LTO. Packed body refs,
# typed arrays, and out-of-bounds indexes branch to the full runtime
# decoders, which own those semantics. Layout facts (tag nibble 0xA, ebits
# at +1, start at +4, size at +8, slots ptr at +16) are locked by the
# _Static_asserts in runtime.h.
-> array_fast_helpers_ir()
  # NOTE: written as explicit `out <<` appends, not a `<<~` heredoc: this is
  # compiler source, which the C VM stage-0 bootstrap (implementations/c) must
  # parse, and that lexer has no heredoc support. Heredocs work only in the
  # self-hosted compiler and user programs.
  out = StringBuffer(2200)
  out << "define private i64 @__w_array_get_i64_fast(i64 %arr, i64 %i) alwaysinline nounwind \"tungsten-array-get-i64\" {\n"
  out << "entry:\n"
  # v5: arrays ride W_TAG_ARRAY (0xFFF4) — the five-instruction object-
  # space + subtag guard collapses to one tag compare (65524 = 0xFFF4).
  out << "  %hi = lshr i64 %arr, 48\n"
  out << "  %objarr = icmp eq i64 %hi, 65524\n"
  out << "  br i1 %objarr, label %hdr, label %slow\n"
  out << "hdr:\n"
  # W_ARRAY_PTR_MASK: strip tag + reserved flag bits (3-0).
  out << "  %base = and i64 %arr, 281474976710640\n"
  out << "  %p = inttoptr i64 %base to ptr\n"
  out << "  %ebp = getelementptr i8, ptr %p, i64 1\n"
  out << "  %eb = load i8, ptr %ebp, align 1" + invariant_load_suffix() + "\n"
  out << "  %is65 = icmp eq i8 %eb, 65\n"
  out << "  br i1 %is65, label %rng, label %slow, !prof !31411\n"
  out << "rng:\n"
  out << "  %szp = getelementptr i8, ptr %p, i64 8\n"
  out << "  %sz32 = load i32, ptr %szp, align 4" + tbaa_header_suffix() + "\n"
  out << "  %sz = sext i32 %sz32 to i64\n"
  out << "  %neg = icmp slt i64 %i, 0\n"
  out << "  %iw = add i64 %i, %sz\n"
  out << "  %ix = select i1 %neg, i64 %iw, i64 %i\n"
  out << "  %inb = icmp ult i64 %ix, %sz\n"
  out << "  br i1 %inb, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %stp = getelementptr i8, ptr %p, i64 4\n"
  out << "  %st32 = load i32, ptr %stp, align 4" + tbaa_header_suffix() + "\n"
  out << "  %st = sext i32 %st32 to i64\n"
  out << "  %slp = getelementptr i8, ptr %p, i64 16\n"
  out << "  %slots = load ptr, ptr %slp, align 8" + tbaa_header_suffix() + "\n"
  out << "  %eff = add i64 %st, %ix\n"
  out << "  %ep = getelementptr i64, ptr %slots, i64 %eff\n"
  out << "  %v = load i64, ptr %ep, align 8" + tbaa_elem_suffix() + "\n"
  out << "  ret i64 %v\n"
  out << "slow:\n"
  out << "  %sv = call i64 @w_array_get_i64(i64 %arr, i64 %i)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out << "define private i64 @__w_array_idx_i64_fast(i64 %arr, i64 %i) alwaysinline nounwind {\n"
  out << "entry:\n"
  # v5: arrays ride W_TAG_ARRAY (0xFFF4) — the five-instruction object-
  # space + subtag guard collapses to one tag compare (65524 = 0xFFF4).
  out << "  %hi = lshr i64 %arr, 48\n"
  out << "  %objarr = icmp eq i64 %hi, 65524\n"
  out << "  br i1 %objarr, label %hdr, label %slow\n"
  out << "hdr:\n"
  # W_ARRAY_PTR_MASK: strip tag + reserved flag bits (3-0).
  out << "  %base = and i64 %arr, 281474976710640\n"
  out << "  %p = inttoptr i64 %base to ptr\n"
  out << "  %ebp = getelementptr i8, ptr %p, i64 1\n"
  out << "  %eb = load i8, ptr %ebp, align 1" + invariant_load_suffix() + "\n"
  out << "  %is65 = icmp eq i8 %eb, 65\n"
  out << "  br i1 %is65, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %stp = getelementptr i8, ptr %p, i64 4\n"
  out << "  %st32 = load i32, ptr %stp, align 4" + tbaa_header_suffix() + "\n"
  out << "  %st = sext i32 %st32 to i64\n"
  out << "  %eff = add i64 %st, %i\n"
  out << "  %slp = getelementptr i8, ptr %p, i64 16\n"
  out << "  %slots = load ptr, ptr %slp, align 8" + tbaa_header_suffix() + "\n"
  out << "  %ep = getelementptr i64, ptr %slots, i64 %eff\n"
  out << "  %v = load i64, ptr %ep, align 8" + tbaa_elem_suffix() + "\n"
  out << "  ret i64 %v\n"
  out << "slow:\n"
  out << "  %sv = call i64 @w_array_idx_i64(i64 %arr, i64 %i)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Inline WArray write fast path — the store-side twin of __w_array_get_i64_fast.
# Fast case (poly array, ebits=65, index in [0,size) after negative-wrap): store
# the boxed value straight into slots[start+ix] and return it. Everything else —
# growth (i in [size,cap)), typed/float/bool arrays, body refs — falls to the
# cold path, which re-boxes the index and calls the body-safe w_array_set so the
# full `[]=` semantics (and the immutable-body raise) are preserved. Only the
# in-bounds poly case is inlined, so no size bump is ever needed inline.
-> array_set_fast_helper_ir()
  out = StringBuffer(1400)
  out << "define private i64 @__w_array_set_i64_fast(i64 %arr, i64 %i, i64 %val) alwaysinline nounwind {\n"
  out << "entry:\n"
  # v5: arrays ride W_TAG_ARRAY (0xFFF4) — the five-instruction object-
  # space + subtag guard collapses to one tag compare (65524 = 0xFFF4).
  out << "  %hi = lshr i64 %arr, 48\n"
  out << "  %objarr = icmp eq i64 %hi, 65524\n"
  out << "  br i1 %objarr, label %hdr, label %slow\n"
  out << "hdr:\n"
  # W_ARRAY_PTR_MASK: strip tag + reserved flag bits (3-0).
  out << "  %base = and i64 %arr, 281474976710640\n"
  out << "  %p = inttoptr i64 %base to ptr\n"
  # One little-endian load checks ebits (65) and excludes views,
  # shared storage and frozen arrays (flags & 36). Unlike ebits alone
  # the combined header can change across calls and is not invariant.
  out << "  %header = load i16, ptr %p, align 2" + tbaa_header_suffix() + "\n"
  out << "  %layout = and i16 %header, 65316\n"  # 0xff24
  out << "  %writable = icmp eq i16 %layout, 16640\n"  # 0x4100
  out << "  br i1 %writable, label %rng, label %slow, !prof !31411\n"
  out << "rng:\n"
  # start/slots load before the bounds branch — same reorder rationale as
  # __w_array_get_i64_fast above (unconditional once kind-checked; hoistable).
  out << "  %szp = getelementptr i8, ptr %p, i64 8\n"
  out << "  %sz32 = load i32, ptr %szp, align 4" + tbaa_header_suffix() + "\n"
  out << "  %sz = sext i32 %sz32 to i64\n"
  out << "  %stp = getelementptr i8, ptr %p, i64 4\n"
  out << "  %st32 = load i32, ptr %stp, align 4" + tbaa_header_suffix() + "\n"
  out << "  %st = sext i32 %st32 to i64\n"
  out << "  %slp = getelementptr i8, ptr %p, i64 16\n"
  out << "  %slots = load ptr, ptr %slp, align 8" + tbaa_header_suffix() + "\n"
  out << "  %neg = icmp slt i64 %i, 0\n"
  out << "  %iw = add i64 %i, %sz\n"
  out << "  %ix = select i1 %neg, i64 %iw, i64 %i\n"
  out << "  %inb = icmp ult i64 %ix, %sz\n"
  out << "  br i1 %inb, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %eff = add i64 %st, %ix\n"
  out << "  %ep = getelementptr i64, ptr %slots, i64 %eff\n"
  out << "  store i64 %val, ptr %ep, align 8" + tbaa_elem_suffix() + "\n"
  out << "  ret i64 %val\n"
  out << "slow:\n"
  out << "  %ib = call i64 @w_int(i64 %i)\n"
  out << "  %sv = call i64 @w_array_set(i64 %arr, i64 %ib, i64 %val)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Inline comparison fast paths, same private-alwaysinline scheme as the
# array helpers below: when BOTH operands are immediate Ints (tag 0xFFFA),
# the compare folds to an inline icmp at the call site; anything else
# (floats, BigInts, strings, chars, decimals) calls the runtime operator,
# which owns the full type ladder. eq/neq compare full bits (equal tags
# make payload equality bit equality); ordered compares sign-extend the
# 48-bit payloads first.
-> int_pair_test_ir()
  out = StringBuffer(220)
  out << "  %ta = lshr i64 %a, 48\n"
  out << "  %ia = icmp eq i64 %ta, 65530\n"
  out << "  %tb = lshr i64 %b, 48\n"
  out << "  %ib = icmp eq i64 %tb, 65530\n"
  out << "  %both = and i1 %ia, %ib\n"
  out.to_s()

-> cmp_fast_helper_ir(fast_name, slow_name, pred, sext_payload)
  out = StringBuffer(760)
  out << "define private i64 @" + fast_name + "(i64 %a, i64 %b) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << int_pair_test_ir()
  out << "  br i1 %both, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  if sext_payload
    out << "  %sa = shl i64 %a, 16\n"
    out << "  %pa = ashr i64 %sa, 16\n"
    out << "  %sb = shl i64 %b, 16\n"
    out << "  %pb = ashr i64 %sb, 16\n"
    out << "  %c = icmp " + pred + " i64 %pa, %pb\n"
  else
    out << "  %c = icmp " + pred + " i64 %a, %b\n"
  out << "  %r = select i1 %c, i64 2, i64 1\n"
  out << "  ret i64 %r\n"
  out << "slow:\n"
  out << "  %sv = call i64 @" + slow_name + "(i64 %a, i64 %b)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# `x == <string/symbol literal>` fast path. %lit is always a compile-time-
# constant CANONICAL box (inline mode 0-5 or interned slab mode 6 — >61-byte
# literals lower to runtime temps and never reach this helper), so after
# alwaysinline + constant folding each site is a bit-compare plus a
# canonicality test. Faithful specialization of w_eq's own ladder:
#   bits equal                      -> W_TRUE  (w_eq's a == b arm)
#   x stringy (tag 0xFFF9) mode 0-5 -> W_FALSE (inline values are canonical
#      by bit pattern; mode-6 aliases can differ in cached-length bits, while
#      mode-7 text starts at six bytes)
#   anything else (mode-7 heap/rope strings, ints, objects, ...) -> w_eq,
#      preserving content compares and user-defined == exactly.
# `big <op> 0` fast path for statically-BigInt operands (lowering's zero-
# compare arm; %zero is always the boxed literal 0). The sign of any boxed
# integer is answered without touching magnitude limbs:
#   inline Int (tag 0xFFFA)  -> sign of the sign-extended i48 payload
#   heap BigInt (tag 0xFFFB) -> header signed size COMPOSED with the
#      tag-sign overlay (bit 0) — w_bigint_view's exact rule; a raw header
#      read would answer wrong for negate's overlay-flipped aliases, and a
#      zero magnitude stays non-negative whatever the overlay says because
#      negating size 0 is still 0.
#   anything else -> the ordinary comparison entry, so stale type facts
#      (non-integer values in a :bigint slot) keep full dispatch semantics.
-> bigint_zero_cmp_fast_helper_ir(fast_name, slow_name, pred)
  out = StringBuffer(1200)
  out << "define private i64 @" + fast_name + "(i64 %x, i64 %zero) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %t = lshr i64 %x, 48\n"
  out << "  %isint = icmp eq i64 %t, 65530\n"
  out << "  br i1 %isint, label %int, label %ckbig, !prof !31411\n"
  out << "int:\n"
  out << "  %s = shl i64 %x, 16\n"
  out << "  %p = ashr i64 %s, 16\n"
  out << "  %ci = icmp " + pred + " i64 %p, 0\n"
  out << "  %ri = select i1 %ci, i64 2, i64 1\n"
  out << "  ret i64 %ri\n"
  out << "ckbig:\n"
  out << "  %isbig = icmp eq i64 %t, 65531\n"
  out << "  br i1 %isbig, label %big, label %slow, !prof !31411\n"
  out << "big:\n"
  out << "  %pi = and i64 %x, 281474976710654\n"
  out << "  %bp = inttoptr i64 %pi to ptr\n"
  out << "  %szp = getelementptr inbounds i8, ptr %bp, i64 4\n"
  out << "  %sz = load i32, ptr %szp, align 4\n"
  out << "  %sz64 = sext i32 %sz to i64\n"
  out << "  %ov = and i64 %x, 1\n"
  out << "  %negd = icmp ne i64 %ov, 0\n"
  out << "  %nsz = sub i64 0, %sz64\n"
  out << "  %eff = select i1 %negd, i64 %nsz, i64 %sz64\n"
  out << "  %cb = icmp " + pred + " i64 %eff, 0\n"
  out << "  %rb = select i1 %cb, i64 2, i64 1\n"
  out << "  ret i64 %rb\n"
  out << "slow:\n"
  out << "  %sv = call i64 @" + slow_name + "(i64 %x, i64 %zero)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

-> streq_fast_helper_ir()
  out = StringBuffer(900)
  out << "define private i64 @__w_streq_fast(i64 %x, i64 %lit) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %litm = and i64 %lit, 14\n"
  out << "  %is_slab = icmp eq i64 %litm, 12\n"
  out << "  %mask = select i1 %is_slab, i64 -16911433729, i64 -1\n"
  out << "  %xm = and i64 %x, %mask\n"
  out << "  %eqb = icmp eq i64 %xm, %lit\n"
  out << "  br i1 %eqb, label %t, label %c\n"
  out << "t:\n"
  out << "  ret i64 2\n"
  out << "c:\n"
  out << "  %tagm = and i64 %x, -281474976710642\n"
  out << "  %xm7 = icmp eq i64 %tagm, -1970324836974578\n"
  out << "  %m7_slow = and i1 %is_slab, %xm7\n"
  out << "  %xm16 = add i64 %x, -16\n"
  out << "  %isobj = icmp ult i64 %xm16, 281474976710640\n"
  out << "  %go_slow = or i1 %m7_slow, %isobj\n"
  out << "  br i1 %go_slow, label %s, label %f, !prof !31412\n"
  out << "f:\n"
  out << "  ret i64 1\n"
  out << "s:\n"
  out << "  %sv = call i64 @w_eq(i64 %x, i64 %lit)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# String byte subscript under a :string type fact. The public runtime entry
# remains conservative because its slab/heap/rope fallback accesses memory.
# Keep the SSO-5 calculation in its own fully pure leaf: after the wrapper is
# inlined, LLVM can CSE/hoist/fold this arm without being told that the slow
# arm is pure too.
-> string_idx_fast_helper_ir()
  out = StringBuffer(1250)
  out << "define private i64 @__w_sso_idx(i64 %str, i64 %idx) alwaysinline nounwind willreturn memory(none) speculatable {\n"
  out << "entry:\n"
  out << "  %mode.raw = lshr i64 %str, 1\n"
  out << "  %len = and i64 %mode.raw, 7\n"
  out << "  %negative = icmp slt i64 %idx, 0\n"
  out << "  %from.end = add i64 %idx, %len\n"
  out << "  %effective = select i1 %negative, i64 %from.end, i64 %idx\n"
  out << "  %in.bounds = icmp ult i64 %effective, %len\n"
  out << "  br i1 %in.bounds, label %byte, label %oob\n"
  out << "byte:\n"
  out << "  %shift = shl i64 %effective, 3\n"
  out << "  %lane.raw = lshr i64 %str, %shift\n"
  out << "  %lane = and i64 %lane.raw, 4080\n"
  out << "  %result = or i64 %lane, -1970324836974590\n"
  out << "  ret i64 %result\n"
  out << "oob:\n"
  out << "  ret i64 0\n"
  out << "}\n"
  out << "define private i64 @__w_string_idx_fast(i64 %str, i64 %idx) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %tag = lshr i64 %str, 48\n"
  out << "  %is.stringy = icmp eq i64 %tag, 65529\n"
  out << "  %mode.raw = lshr i64 %str, 1\n"
  out << "  %mode = and i64 %mode.raw, 7\n"
  out << "  %is.inline = icmp ule i64 %mode, 5\n"
  out << "  %is.sso = and i1 %is.stringy, %is.inline\n"
  # Subscripts are code-point indexed; the register lane select is only valid
  # when every inline payload byte is ASCII (high bits 11/19/27/35/43 clear).
  out << "  %hi.bits = and i64 %str, 8830587504640\n"
  out << "  %is.ascii = icmp eq i64 %hi.bits, 0\n"
  out << "  %is.sso.ascii = and i1 %is.sso, %is.ascii\n"
  out << "  br i1 %is.sso.ascii, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %fv = call i64 @__w_sso_idx(i64 %str, i64 %idx)\n"
  out << "  ret i64 %fv\n"
  out << "slow:\n"
  out << "  %sv = call i64 @w_string_idx_raw(i64 %str, i64 %idx)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# String byte length under a :string type fact. The pure SSO leaf only
# extracts the mode bits (or cached slab length in bits 28..33). The wrapper
# is read-only for every storage mode: its fallback reads slab/heap headers
# or a rope's existing total_len and never flattens the rope.
-> string_size_fast_helper_ir()
  out = StringBuffer(900)
  out << "define private i64 @__w_sso_size(i64 %str) alwaysinline nounwind willreturn memory(none) speculatable {\n"
  out << "entry:\n"
  out << "  %mode.raw = lshr i64 %str, 1\n"
  out << "  %mode = and i64 %mode.raw, 7\n"
  out << "  %is.slab = icmp eq i64 %mode, 6\n"
  out << "  %slab.raw = lshr i64 %str, 28\n"
  out << "  %slab.len = and i64 %slab.raw, 63\n"
  out << "  %len = select i1 %is.slab, i64 %slab.len, i64 %mode\n"
  out << "  ret i64 %len\n"
  out << "}\n"
  out << "define private i64 @__w_string_byte_length_fast(i64 %str) alwaysinline nounwind willreturn memory(read) {\n"
  out << "entry:\n"
  out << "  %tag = lshr i64 %str, 48\n"
  out << "  %is.stringy = icmp eq i64 %tag, 65529\n"
  out << "  %mode.raw = lshr i64 %str, 1\n"
  out << "  %mode = and i64 %mode.raw, 7\n"
  out << "  %is.inline = icmp ule i64 %mode, 5\n"
  out << "  %is.slab = icmp eq i64 %mode, 6\n"
  out << "  %slab.raw = lshr i64 %str, 28\n"
  out << "  %slab.len = and i64 %slab.raw, 63\n"
  out << "  %slab.cached = icmp ne i64 %slab.len, 0\n"
  out << "  %is.slab.fast = and i1 %is.slab, %slab.cached\n"
  out << "  %is.fast.mode = or i1 %is.inline, %is.slab.fast\n"
  out << "  %is.sso = and i1 %is.stringy, %is.fast.mode\n"
  out << "  br i1 %is.sso, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %fv = call i64 @__w_sso_size(i64 %str)\n"
  out << "  ret i64 %fv\n"
  out << "slow:\n"
  out << "  %sv = call i64 @w_string_byte_length(i64 %str)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Var-var `a == b` under a :string type fact. Faithful w_eq specialization:
#   bits equal                          -> W_TRUE  (w_eq's a == b arm)
#   BOTH inline stringy (mode 0-5)      -> W_FALSE (equal inline content
#      has identical bit representation, so differing bits prove inequality; symbol
#      bit 0 rides in the bits so strings never fold equal to symbols)
#   anything else -> w_eq. One inline side alone is NOT enough: the other
#   side could be a short rope with equal content, which only w_eq resolves.
-> streq2_fast_helper_ir()
  out = StringBuffer(900)
  out << "define private i64 @__w_streq2_fast(i64 %a, i64 %b) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %eqb = icmp eq i64 %a, %b\n"
  out << "  br i1 %eqb, label %t, label %c\n"
  out << "t:\n"
  out << "  ret i64 2\n"
  out << "c:\n"
  out << "  %ha = lshr i64 %a, 48\n"
  out << "  %sa = icmp eq i64 %ha, 65529\n"
  out << "  %ma = and i64 %a, 14\n"
  out << "  %na = icmp ne i64 %ma, 14\n"
  out << "  %ca = and i1 %sa, %na\n"
  out << "  %hb = lshr i64 %b, 48\n"
  out << "  %sb = icmp eq i64 %hb, 65529\n"
  out << "  %mb = and i64 %b, 14\n"
  out << "  %nb = icmp ne i64 %mb, 14\n"
  out << "  %cb = and i1 %sb, %nb\n"
  out << "  %canon = and i1 %ca, %cb\n"
  out << "  br i1 %canon, label %ck_slab, label %s, !prof !31411\n"
  out << "ck_slab:\n"
  out << "  %aslab = icmp eq i64 %ma, 12\n"
  out << "  %xab = xor i64 %a, %b\n"
  out << "  %xabm = and i64 %xab, -16911433729\n"
  out << "  %seq = icmp eq i64 %xabm, 0\n"
  out << "  %m6eq = and i1 %aslab, %seq\n"
  out << "  %r = select i1 %m6eq, i64 2, i64 1\n"
  out << "  ret i64 %r\n"
  out << "s:\n"
  out << "  %sv = call i64 @w_eq(i64 %a, i64 %b)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

-> switch_canonical_fast_helper_ir()
  out = StringBuffer(700)
  out << "define private i64 @__w_switch_canonical_fast(i64 %v) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %tagm = and i64 %v, -281474976710642\n"
  out << "  %ism7 = icmp eq i64 %tagm, -1970324836974578\n"
  out << "  %vm16 = add i64 %v, -16\n"
  out << "  %isobj = icmp ult i64 %vm16, 281474976710640\n"
  out << "  %slow_p = or i1 %ism7, %isobj\n"
  out << "  br i1 %slow_p, label %slow, label %fast, !prof !31412\n"
  out << "fast:\n"
  out << "  %ism6 = icmp eq i64 %tagm, -1970324836974580\n"
  out << "  %masked = and i64 %v, -16911433729\n"
  out << "  %res = select i1 %ism6, i64 %masked, i64 %v\n"
  out << "  ret i64 %res\n"
  out << "slow:\n"
  out << "  %sv = call i64 @w_switch_canonical(i64 %v)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Only two heap BigInts match the typed operator. Inline overflow and
# mixed pairs continue to the usual runtime entry.
-> emit_bigint_override_ir(out, seam)
  out << "  %ba = icmp eq i64 %ta, 65531\n"
  out << "  %bb = icmp eq i64 %tb, 65531\n"
  out << "  %big = and i1 %ba, %bb\n"
  out << "  br i1 %big, label %override, label %builtin\n"
  out << "override:\n"
  out << "  %overridden = tail call i64 @" + seam + "(i64 %a, i64 %b)\n"
  out << "  ret i64 %overridden\n"
  out << "builtin:\n"

# Boxed + / - fast path (lowering's op map routes :PLUS/:MINUS here). Both
# operands inline Ints (tag 0xFFFA) -> sign-extended 48-bit payload add/sub
# with an i48 fit check on the result; a fitting result re-boxes inline.
# Overflow (needs BigInt promotion) and every non-int operand — floats,
# BigInts, strings, user-defined + — tail-call the runtime op unchanged.
-> arith_fast_helper_ir(fast_name, slow_name, llvm_op, seam = nil)
  out = StringBuffer(760)
  out << "define private i64 @" + fast_name + "(i64 %a, i64 %b) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << int_pair_test_ir()
  out << "  br i1 %both, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %sa = shl i64 %a, 16\n"
  out << "  %pa = ashr i64 %sa, 16\n"
  out << "  %sb = shl i64 %b, 16\n"
  out << "  %pb = ashr i64 %sb, 16\n"
  out << "  %r = " + llvm_op + " i64 %pa, %pb\n"
  out << "  %rs = shl i64 %r, 16\n"
  out << "  %rb = ashr i64 %rs, 16\n"
  out << "  %fit = icmp eq i64 %rb, %r\n"
  out << "  br i1 %fit, label %box, label %slow\n"
  out << "box:\n"
  out << "  %m = and i64 %r, 281474976710655\n"
  out << "  %v = or i64 %m, -1688849860263936\n"
  out << "  ret i64 %v\n"
  out << "slow:\n"
  if seam != nil
    emit_bigint_override_ir(out, seam)
  out << "  %sv = call i64 @" + slow_name + "(i64 %a, i64 %b)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Boxed & | ^ fast paths. XOR of two int boxes zeroes the tag (retag after);
# AND/OR of two int boxes PRESERVE the tag (tag&tag = tag|tag = tag), so the
# result is already a valid box — a single instruction. Payload &|^ of two
# sign-extended 48-bit values always fits i48 (sign bits combine the same
# way), so no overflow guard is needed — mirrors bit_binop's both-int arm
# (w_box_int_checked never fires there).
-> bitop_fast_helper_ir(fast_name, slow_name, llvm_op, seam = nil)
  out = StringBuffer(600)
  out << "define private i64 @" + fast_name + "(i64 %a, i64 %b) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << int_pair_test_ir()
  out << "  br i1 %both, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  if llvm_op == "xor"
    out << "  %x = xor i64 %a, %b\n"
    out << "  %m = and i64 %x, 281474976710655\n"
    out << "  %v = or i64 %m, -1688849860263936\n"
  else
    out << "  %v = " + llvm_op + " i64 %a, %b\n"
  out << "  ret i64 %v\n"
  out << "slow:\n"
  if seam != nil
    # The integer tags are adjacent (0xfffa, 0xfffb). Both must
    # match before the raw helper can safely decode either operand.
    out << "  %ma = xor i64 %ta, 65530\n"
    out << "  %mb = xor i64 %tb, 65530\n"
    out << "  %tags = or i64 %ma, %mb\n"
    out << "  %integer_pair = icmp ult i64 %tags, 2\n"
    out << "  br i1 %integer_pair, label %integer, label %generic\n"
    out << "integer:\n"
    out << "  %r = tail call i64 @" + seam + "(i64 %a, i64 %b)\n"
    out << "  ret i64 %r\n"
    out << "generic:\n"
  out << "  %sv = call i64 @" + slow_name + "(i64 %a, i64 %b)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Boxed * fast path: 48-bit payload multiply via llvm.smul.with.overflow
# (payload magnitudes < 2^47, so the i64 product can wrap) plus the i48 fit
# check; overflow promotes through w_mul (BigInt) exactly as before.
-> mul_fast_helper_ir(reopened_bigint = false)
  out = StringBuffer(760)
  out << "define private i64 @__w_mul_fast(i64 %a, i64 %b) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << int_pair_test_ir()
  out << "  br i1 %both, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %sa = shl i64 %a, 16\n"
  out << "  %pa = ashr i64 %sa, 16\n"
  out << "  %sb = shl i64 %b, 16\n"
  out << "  %pb = ashr i64 %sb, 16\n"
  out << "  %rc = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %pa, i64 %pb)\n"
  out << "  %r = extractvalue { i64, i1 } %rc, 0\n"
  out << "  %ov = extractvalue { i64, i1 } %rc, 1\n"
  out << "  %rs = shl i64 %r, 16\n"
  out << "  %rb = ashr i64 %rs, 16\n"
  out << "  %fit48 = icmp eq i64 %rb, %r\n"
  out << "  %nov = xor i1 %ov, true\n"
  out << "  %ok = and i1 %fit48, %nov\n"
  out << "  br i1 %ok, label %box, label %slow, !prof !31411\n"
  out << "box:\n"
  out << "  %m = and i64 %r, 281474976710655\n"
  out << "  %v = or i64 %m, -1688849860263936\n"
  out << "  ret i64 %v\n"
  out << "slow:\n"
  if reopened_bigint
    emit_bigint_override_ir(out, "__w_bigint_times_src")
  out << "  %sv = call i64 @w_mul(i64 %a, i64 %b)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Boxed / and % fast paths. Both-inline-Int division is safe in i64 because
# the payload is only i48; the sole promoted quotient (INT48_MIN / -1) fails
# the common i48 fit check and falls back to w_div. A zero divisor also takes
# the slow path so the runtime remains the authority for the exact error.
-> divmod_fast_helper_ir(fast_name, slow_name, llvm_op)
  out = StringBuffer(820)
  out << "define private i64 @" + fast_name + "(i64 %a, i64 %b) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << int_pair_test_ir()
  out << "  br i1 %both, label %ints, label %slow, !prof !31411\n"
  out << "ints:\n"
  out << "  %sb = shl i64 %b, 16\n"
  out << "  %pb = ashr i64 %sb, 16\n"
  out << "  %nz = icmp ne i64 %pb, 0\n"
  out << "  br i1 %nz, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %sa = shl i64 %a, 16\n"
  out << "  %pa = ashr i64 %sa, 16\n"
  out << "  %r = " + llvm_op + " i64 %pa, %pb\n"
  if llvm_op != "srem"
    out << "  %rs = shl i64 %r, 16\n"
    out << "  %rb = ashr i64 %rs, 16\n"
    out << "  %fit = icmp eq i64 %rb, %r\n"
    out << "  br i1 %fit, label %box, label %slow, !prof !31411\n"
    out << "box:\n"
  out << "  %m = and i64 %r, 281474976710655\n"
  out << "  %v = or i64 %m, -1688849860263936\n"
  out << "  ret i64 %v\n"
  out << "slow:\n"
  out << "  %sv = call i64 @" + slow_name + "(i64 %a, i64 %b)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Boxed << / >> fast paths. `<<` is polymorphic (strbuf/string/array append)
# — the both-int tag check routes every non-int LHS to the runtime op
# untouched. shl needs a shift-back equality check (i64 wrap) plus the i48
# fit; overflow promotes via w_bit_shl (bignum_shl). ashr of a 48-bit value
# always fits, so >> only guards the count range; k >= 64 and negative
# counts (huge as unsigned) take the slow path, matching w_bit_shr.
-> shift_fast_helper_ir(fast_name, slow_name, is_shl)
  out = StringBuffer(860)
  out << "define private i64 @" + fast_name + "(i64 %a, i64 %b) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << int_pair_test_ir()
  out << "  br i1 %both, label %cnt, label %slow, !prof !31411\n"
  out << "cnt:\n"
  out << "  %sb = shl i64 %b, 16\n"
  out << "  %k = ashr i64 %sb, 16\n"
  if is_shl
    out << "  %kin = icmp ult i64 %k, 48\n"
  else
    out << "  %kin = icmp ult i64 %k, 64\n"
  out << "  br i1 %kin, label %fast, label %slow\n"
  out << "fast:\n"
  out << "  %sa = shl i64 %a, 16\n"
  out << "  %pa = ashr i64 %sa, 16\n"
  if is_shl
    out << "  %r = shl i64 %pa, %k\n"
    out << "  %back = ashr i64 %r, %k\n"
    out << "  %undo = icmp eq i64 %back, %pa\n"
    out << "  %rs = shl i64 %r, 16\n"
    out << "  %rb = ashr i64 %rs, 16\n"
    out << "  %fit48 = icmp eq i64 %rb, %r\n"
    out << "  %ok = and i1 %undo, %fit48\n"
    out << "  br i1 %ok, label %box, label %slow, !prof !31411\n"
    out << "box:\n"
  else
    out << "  %r = ashr i64 %pa, %k\n"
  out << "  %m = and i64 %r, 281474976710655\n"
  out << "  %v = or i64 %m, -1688849860263936\n"
  out << "  ret i64 %v\n"
  out << "slow:\n"
  out << "  %sv = call i64 @" + slow_name + "(i64 %a, i64 %b)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Inline box/unbox wrappers. w_int boxes a raw i64 (BigInt when it exceeds
# i48); w_to_i64 unboxes any integer box (limb-walking BigInts). The fast
# arms cover the ~always case — a fitting value / an inline-int box.
-> int_fast_helper_ir()
  out = StringBuffer(480)
  out << "define private i64 @__w_int_fast(i64 %v) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %rs = shl i64 %v, 16\n"
  out << "  %rb = ashr i64 %rs, 16\n"
  out << "  %fit = icmp eq i64 %rb, %v\n"
  out << "  br i1 %fit, label %box, label %slow\n"
  out << "box:\n"
  out << "  %m = and i64 %v, 281474976710655\n"
  out << "  %r = or i64 %m, -1688849860263936\n"
  out << "  ret i64 %r\n"
  out << "slow:\n"
  out << "  %sv = call i64 @w_int(i64 %v)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Inline the ASCII byte case of w_strbuf_try_fill on M3 Max LLVM.
# The WStrBufView fields at 8, 16 and 24 are data, size and capacity.
# A strict unsigned comparison reserves the trailing NUL, even if the
# positive signed interval spans more than INT64_MAX iterations.
# Growth and non-inline strings still use the runtime contract.
-> strbuf_byte_helper_ir()
  <<~IR
    define private i64 @__w_strbuf_byte_fast(i64 %buf, i64 %str, i64 %first, i64 %last) alwaysinline nounwind {
    entry:
      %positive = icmp slt i64 %first, %last
      %tag = and i64 %buf, -281474976710641
      %valid = icmp eq i64 %tag, 11
      %literal = and i64 %str, -281474976708593
      %ascii = icmp eq i64 %literal, -1970324836974590
      %positive_byte = and i1 %positive, %ascii
      %ok = and i1 %positive_byte, %valid
      br i1 %ok, label %check, label %slow
    check:
      %bits = and i64 %buf, 281474976710640
      %base = inttoptr i64 %bits to ptr
      %sp = getelementptr i8, ptr %base, i64 16
      %cp = getelementptr i8, ptr %base, i64 24
      %len = load i64, ptr %sp, align 8
      %cap = load i64, ptr %cp, align 8
      %room = sub i64 %cap, %len
      %n = sub i64 %last, %first
      %fit = icmp ult i64 %n, %room
      %space = icmp sgt i64 %room, 0
      %ready = and i1 %fit, %space
      br i1 %ready, label %fill, label %slow
    fill:
      %slot = getelementptr i8, ptr %base, i64 8
      %data = load ptr, ptr %slot, align 8
      %dst = getelementptr i8, ptr %data, i64 %len
      %v = lshr i64 %str, 4
      %byte = trunc i64 %v to i8
      call void @llvm.memset.p0.i64(ptr %dst, i8 %byte, i64 %n, i1 false)
      %end = getelementptr i8, ptr %dst, i64 %n
      store i8 0, ptr %end, align 1
      %new = add i64 %len, %n
      store i64 %new, ptr %sp, align 8
      ret i64 1
    slow:
      %r = call i64 @w_strbuf_try_fill(i64 %buf, i64 %str, i64 %first, i64 %last)
      ret i64 %r
    }
  IR

# For the M3 Max LLVM target. Four independent dot products with ones
# avoid widening each byte all the way to i64. Even 2^24 bytes of 255
# fit u32. The slow call preserves the runtime's -1 sentinel contract.
-> array_byte_sum_helper_ir()
  <<~IR
    declare <4 x i32> @llvm.aarch64.neon.udot.v4i32.v16i8(<4 x i32>, <16 x i8>, <16 x i8>)
    declare i32 @llvm.vector.reduce.add.v4i32(<4 x i32>)
    define private i64 @__w_array_byte_sum_fast(i64 %arr, i64 %first, i64 %last) alwaysinline nounwind {
    entry:
      %tag = lshr i64 %arr, 48
      %array = icmp eq i64 %tag, 65524
      %startok = icmp sge i64 %first, 0
      %ordered = icmp slt i64 %first, %last
      %range = and i1 %startok, %ordered
      %n = sub i64 %last, %first
      %adjusted = sub i64 %n, 64
      %fits = icmp ule i64 %adjusted, 16777152
      %candidate = and i1 %array, %range
      %check = and i1 %candidate, %fits
      br i1 %check, label %header, label %slow
    header:
      %bits = and i64 %arr, 281474976710640
      %base = inttoptr i64 %bits to ptr
      %wp = getelementptr i8, ptr %base, i64 1
      %w = load i8, ptr %wp
      %bytes = icmp eq i8 %w, 8
      %np = getelementptr i8, ptr %base, i64 8
      %len32 = load i32, ptr %np, align 4
      %len = sext i32 %len32 to i64
      %inside = icmp sle i64 %last, %len
      %ok = and i1 %bytes, %inside
      br i1 %ok, label %setup, label %slow
    setup:
      %sp = getelementptr i8, ptr %base, i64 4
      %s32 = load i32, ptr %sp, align 4
      %s = sext i32 %s32 to i64
      %offset = add i64 %s, %first
      %dp = getelementptr i8, ptr %base, i64 16
      %slots = load ptr, ptr %dp, align 8
      %data = getelementptr i8, ptr %slots, i64 %offset
      %end = and i64 %n, -64
      br label %group
    group:
      %i = phi i64 [ 0, %setup ], [ %next, %group ]
      %a = phi <4 x i32> [ zeroinitializer, %setup ], [ %ra, %group ]
      %b = phi <4 x i32> [ zeroinitializer, %setup ], [ %rb, %group ]
      %c = phi <4 x i32> [ zeroinitializer, %setup ], [ %rc, %group ]
      %d = phi <4 x i32> [ zeroinitializer, %setup ], [ %rd, %group ]
      %p0 = getelementptr i8, ptr %data, i64 %i
      %p1 = getelementptr i8, ptr %p0, i64 16
      %p2 = getelementptr i8, ptr %p0, i64 32
      %p3 = getelementptr i8, ptr %p0, i64 48
      %x = load <16 x i8>, ptr %p0, align 1
      %y = load <16 x i8>, ptr %p1, align 1
      %z = load <16 x i8>, ptr %p2, align 1
      %w3 = load <16 x i8>, ptr %p3, align 1
      %ra = call <4 x i32> @llvm.aarch64.neon.udot.v4i32.v16i8(<4 x i32> %a, <16 x i8> %x, <16 x i8> splat (i8 1))
      %rb = call <4 x i32> @llvm.aarch64.neon.udot.v4i32.v16i8(<4 x i32> %b, <16 x i8> %y, <16 x i8> splat (i8 1))
      %rc = call <4 x i32> @llvm.aarch64.neon.udot.v4i32.v16i8(<4 x i32> %c, <16 x i8> %z, <16 x i8> splat (i8 1))
      %rd = call <4 x i32> @llvm.aarch64.neon.udot.v4i32.v16i8(<4 x i32> %d, <16 x i8> %w3, <16 x i8> splat (i8 1))
      %next = add i64 %i, 64
      %complete = icmp eq i64 %next, %end
      br i1 %complete, label %reduce, label %group
    reduce:
      %ab = add <4 x i32> %ra, %rb
      %cd = add <4 x i32> %rc, %rd
      %all = add <4 x i32> %ab, %cd
      %sum = call i32 @llvm.vector.reduce.add.v4i32(<4 x i32> %all)
      %full = icmp eq i64 %end, %n
      br i1 %full, label %done, label %tail
    tail:
      %j = phi i64 [ %end, %reduce ], [ %inc, %tail ]
      %part = phi i32 [ %sum, %reduce ], [ %plus, %tail ]
      %p = getelementptr i8, ptr %data, i64 %j
      %byte = load i8, ptr %p
      %word = zext i8 %byte to i32
      %plus = add i32 %part, %word
      %inc = add i64 %j, 1
      %lastbyte = icmp eq i64 %inc, %n
      br i1 %lastbyte, label %done, label %tail
    done:
      %total = phi i32 [ %sum, %reduce ], [ %plus, %tail ]
      %result = zext i32 %total to i64
      ret i64 %result
    slow:
      %fallback = call i64 @w_array_byte_sum(i64 %arr, i64 %first, i64 %last)
      ret i64 %fallback
    }
  IR

# String and Symbol share a tag. The low bit distinguishes them. Keep
# the original two-way dispatch for every other receiver, including ropes.
-> string_to_i_helper_ir()
  out = StringBuffer(480)
  out << "define private i64 @__w_fast_to_i(i64 %r, ptr %ic) alwaysinline {\n"
  out << "entry:\n"
  out << "  %tag = and i64 %r, -281474976710655\n"
  out << "  %str = icmp eq i64 %tag, -1970324836974592\n"
  out << "  br i1 %str, label %parse, label %send\n"
  out << "parse:\n"
  out << "  %value = call i64 @w_string_to_i_direct(i64 %r)\n"
  out << "  ret i64 %value\n"
  out << "send:\n"
  out << "  %other = call i64 @w_method_call_pic_0(i64 %r, i64 " + inline_name_text("to_i") + ", ptr %ic)\n"
  out << "  ret i64 %other\n"
  out << "}\n"
  out.to_s()

# Only the parse arm produces a fresh integer. A user-defined to_i
# may return an alias of its receiver or any other borrowed value.
-> parsed_int_release_helper_ir()
  out = StringBuffer(400)
  out << "define private void @__w_parsed_int_release(i64 %r, i64 %t) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %tag = and i64 %r, -281474976710655\n"
  out << "  %str = icmp eq i64 %tag, -1970324836974592\n"
  out << "  %bits = lshr i64 %t, 48\n"
  out << "  %big = icmp eq i64 %bits, 65531\n"
  out << "  %drop = and i1 %str, %big\n"
  out << "  br i1 %drop, label %release, label %done\n"
  out << "release:\n"
  out << "  call void @w_bigint_release_extern(i64 %t)\n"
  out << "  br label %done\n"
  out << "done:\n"
  out << "  ret void\n"
  out << "}\n"
  out.to_s()

# Release of a dead integer temporary (ownership.w, int_temp_releases): only a
# heap BigInt owns storage. Witness count is constant at each call site.
# Expose the common zero and one witness cases to the runtime importer.
-> int_temp_release_helper_ir()
  out = StringBuffer(1500)
  # Share the single-witness body. Inlining the pool return at each
  # call site substantially increases code size even for cold uses.
  out << "define private void @__w_int_temp_release_one(i64 %t, i64 %w1) noinline nounwind {\n"
  out << "entry:\n"
  # Match w_int_temp_release exactly. A different integer cannot alias
  # the result. A noninteger may own it indirectly. The BigInt tag
  # alone is insufficient for either value without a nonzero payload.
  out << "  %wt = lshr i64 %w1, 48\n"
  out << "  %small = icmp eq i64 %wt, 65530\n"
  out << "  %heap = icmp eq i64 %wt, 65531\n"
  out << "  %wp = and i64 %w1, 281474976710648\n"
  out << "  %valid = icmp ne i64 %wp, 0\n"
  out << "  %large = and i1 %heap, %valid\n"
  out << "  %integer = or i1 %small, %large\n"
  out << "  %different = icmp ne i64 %w1, %t\n"
  out << "  %safe = and i1 %integer, %different\n"
  out << "  %tp = and i64 %t, 281474976710648\n"
  out << "  %alive = icmp ne i64 %tp, 0\n"
  out << "  %ok = and i1 %safe, %alive\n"
  out << "  br i1 %ok, label %drop, label %done\n"
  out << "drop:\n"
  out << "  call void @w_bigint_release_extern(i64 %t)\n"
  out << "  br label %done\n"
  out << "done:\n"
  out << "  ret void\n"
  out << "}\n"
  out << "define private void @__w_int_temp_release(i64 %n, i64 %t, i64 %w1, i64 %w2, i64 %w3) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %tag = and i64 %t, -281474976710656\n"
  out << "  %big = icmp eq i64 %tag, -1407374883553280\n"
  out << "  br i1 %big, label %release, label %done\n"
  out << "release:\n"
  # An owned slot has no alias witnesses. Expose its one-argument
  # release to the runtime importer after checking the BigInt tag.
  out << "  %direct = icmp eq i64 %n, 0\n"
  out << "  br i1 %direct, label %drop, label %check\n"
  out << "drop:\n"
  out << "  call void @w_bigint_release_extern(i64 %t)\n"
  out << "  br label %done\n"
  out << "check:\n"
  out << "  %one = icmp eq i64 %n, 1\n"
  out << "  br i1 %one, label %witness, label %many\n"
  out << "witness:\n"
  out << "  call void @__w_int_temp_release_one(i64 %t, i64 %w1)\n"
  out << "  br label %done\n"
  out << "many:\n"
  out << "  call void @w_int_temp_release(i64 %n, i64 %t, i64 %w1, i64 %w2, i64 %w3)\n"
  out << "  br label %done\n"
  out << "done:\n"
  out << "  ret void\n"
  out << "}\n"
  out.to_s()

# Seal of an integer result a fresh-returning function hands back
# (ownership.w, int_fresh_returns): only a BigInt result can need a shared
# mark, so everything else falls through on one tag test.
-> int_result_seal_helper_ir()
  out = StringBuffer(400)
  out << "define private void @__w_int_result_seal(i64 %r, i64 %a, i64 %b) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %tag = and i64 %r, -281474976710656\n"
  out << "  %big = icmp eq i64 %tag, -1407374883553280\n"
  out << "  br i1 %big, label %seal, label %done\n"
  out << "seal:\n"
  out << "  call void @w_int_result_seal(i64 %r, i64 %a, i64 %b)\n"
  out << "  br label %done\n"
  out << "done:\n"
  out << "  ret void\n"
  out << "}\n"
  out.to_s()

# Mark a slot-held BigInt shared when a call it was passed to may have handed
# it back (ownership.w, owned_slot_releases): only a BigInt can need it.
-> int_alias_seal_helper_ir()
  out = StringBuffer(400)
  out << "define private void @__w_int_alias_seal(i64 %v, i64 %r) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %tag = and i64 %v, -281474976710656\n"
  out << "  %big = icmp eq i64 %tag, -1407374883553280\n"
  out << "  br i1 %big, label %seal, label %done\n"
  out << "seal:\n"
  out << "  call void @w_int_alias_seal(i64 %v, i64 %r)\n"
  out << "  br label %done\n"
  out << "done:\n"
  out << "  ret void\n"
  out << "}\n"
  out.to_s()

# Array-literal slot store: the literal was just allocated at exact size by
# w_array_new_uninit_sized (fresh, unaliased, start == 0, i < size), so the
# store is a bare slots[i] = val with no grow check or ebits dispatch.
# WArray layout: flags/ebits/pad (8B) start+size (8B at +4/+8) cap (+12),
# slots ptr at +16 (see runtime.h; static-asserted there).
-> array_lit_store_helper_ir()
  out = StringBuffer(480)
  out << "define private i64 @__w_array_lit_store(i64 %arr, i64 %i, i64 %val) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %m = and i64 %arr, 281474976710640\n"
  out << "  %ap = inttoptr i64 %m to ptr\n"
  out << "  %sp = getelementptr inbounds i8, ptr %ap, i64 16\n"
  out << "  %slots = load ptr, ptr %sp\n"
  out << "  %ep = getelementptr inbounds i64, ptr %slots, i64 %i\n"
  out << "  store i64 %val, ptr %ep\n"
  out << "  ret i64 %arr\n"
  out << "}\n"
  out.to_s()

# Bulk constant array-literal population: copies a compile-time constant i64
# slice straight into a fresh WArray's slots buffer via llvm.memcpy.
-> array_lit_copy_helper_ir()
  out = StringBuffer(520)
  out << "define private i64 @__w_array_lit_copy(i64 %arr, i64 %start_idx, ptr %src, i64 %bytes) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %m = and i64 %arr, 281474976710640\n"
  out << "  %ap = inttoptr i64 %m to ptr\n"
  out << "  %sp = getelementptr inbounds i8, ptr %ap, i64 16\n"
  out << "  %slots = load ptr, ptr %sp\n"
  out << "  %dst = getelementptr inbounds i64, ptr %slots, i64 %start_idx\n"
  out << "  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %dst, ptr align 8 %src, i64 %bytes, i1 false)\n"
  out << "  ret i64 %arr\n"
  out << "}\n"
  out.to_s()

# Boxed-numeric -> raw double. The fast arm unboxes a double-tagged WValue
# (sub bias + bitcast); ints/Decimals/BigInts take the w_num_to_f64 call.
-> num_to_f64_fast_helper_ir()
  out = StringBuffer(480)
  out << "define private double @__w_num_to_f64_fast(i64 %v) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %ub = sub i64 %v, 281474976710656\n"
  out << "  %isd = icmp ule i64 %ub, -4503599627370496\n"
  out << "  br i1 %isd, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %d = bitcast i64 %ub to double\n"
  out << "  ret double %d\n"
  out << "slow:\n"
  out << "  %sv = call double @w_num_to_f64(i64 %v)\n"
  out << "  ret double %sv\n"
  out << "}\n"
  out.to_s()

# Box a raw double. Every NaN becomes the one of doc/WVALUE.md: one with its
# sign bit set, which x86-64 makes, would be another type's tag after the bias
# is added.
-> nanbox_float_ir(temp, bits, raw)
  text = bits + " = bitcast double " + raw + " to i64\n  "
  boxed = bits
  if raw.starts_with?("%")
    boxed = bits + ".one"
    text = text + bits + ".nan = fcmp uno double " + raw + ", " + raw + "\n  " + boxed + " = select i1 " + bits + ".nan, i64 " + machine_i64_text(w_canonical_nan) + ", i64 " + bits + "\n  "
  text + temp + " = add i64 " + boxed + ", " + machine_i64_text(w_double_bias)

# The Int a double stands for, from the double's bits. NaN fails the compare,
# so it reaches the runtime too, which raises.
-> f64_to_int_fast_helper_ir()
  out = StringBuffer(480)
  out << "define private i64 @__w_f64_to_int_fast(i64 %bits) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %d = bitcast i64 %bits to double\n"
  out << "  %a = call double @llvm.fabs.f64(double %d)\n"
  out << "  %fit = fcmp olt double %a, 0x42E0000000000000\n"
  out << "  br i1 %fit, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %n = fptosi double %d to i64\n"
  out << "  %m = and i64 %n, 281474976710655\n"
  out << "  %r = or i64 %m, -1688849860263936\n"
  out << "  ret i64 %r\n"
  out << "slow:\n"
  out << "  %sv = call i64 @w_f64_bits_to_int(i64 %bits)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

-> to_i64_fast_helper_ir(helper_name = "__w_to_i64_fast", slow_fn = "w_expect_i64")
  out = StringBuffer(480)
  marker = helper_name == "__w_cast_i64_fast" ? " \"tungsten-cast-i64\"" : ""
  out << "define private i64 @" + helper_name + "(i64 %v) alwaysinline nounwind" + marker + " {\n"
  out << "entry:\n"
  out << "  %hi = lshr i64 %v, 48\n"
  out << "  %isi = icmp eq i64 %hi, 65530\n"
  out << "  br i1 %isi, label %fast, label %slow, !prof !31411\n"
  out << "fast:\n"
  out << "  %s = shl i64 %v, 16\n"
  out << "  %p = ashr i64 %s, 16\n"
  out << "  ret i64 %p\n"
  out << "slow:\n"
  # Match __to_i64_slow: the sign flag toggles the signed size. Zero
  # has no readable low limb. Leave other numeric conversions to the host.
  if helper_name == "__w_cast_i64_fast"
    out << "  %big = icmp eq i64 %hi, 65531\n"
    out << "  %bits = and i64 %v, 281474976710648\n"
    out << "  %valid = icmp ne i64 %bits, 0\n"
    out << "  %ptrtag = and i1 %big, %valid\n"
    out << "  br i1 %ptrtag, label %header, label %other\n"
    out << "header:\n"
    out << "  %base = inttoptr i64 %bits to ptr\n"
    out << "  %np = getelementptr i8, ptr %base, i64 4\n"
    out << "  %n = load i32, ptr %np, align 4\n"
    out << "  %zero = icmp eq i32 %n, 0\n"
    out << "  br i1 %zero, label %empty, label %low\n"
    out << "empty:\n"
    out << "  ret i64 0\n"
    out << "low:\n"
    out << "  %lp = getelementptr i8, ptr %base, i64 16\n"
    out << "  %word = load i64, ptr %lp, align 8\n"
    out << "  %neg = icmp slt i32 %n, 0\n"
    out << "  %flip = trunc i64 %v to i1\n"
    out << "  %minus = xor i1 %neg, %flip\n"
    out << "  %opp = sub i64 0, %word\n"
    out << "  %result = select i1 %minus, i64 %opp, i64 %word\n"
    out << "  ret i64 %result\n"
    out << "other:\n"
  out << "  %sv = call i64 @" + slow_fn + "(i64 %v)\n"
  out << "  ret i64 %sv\n"
  out << "}\n"
  out.to_s()

# Bounds check for an inline typed-array element access (lowering emits it
# ahead of typed_array_{get,set,compound_op}_inline unless bounds checks are
# off). The index arrives raw (__w_ta_bounds_check) or as a boxed int
# (__w_ta_bounds_check_boxed); a negative index fails the unsigned compare.
-> ta_bounds_check_helper_ir(boxed)
  name = boxed ? "__w_ta_bounds_check_boxed" : "__w_ta_bounds_check"
  out = StringBuffer(900)
  out << "define private i64 @" + name + "(i64 %arr, i64 %iv) alwaysinline nounwind {\n"
  out << "entry:\n"
  if boxed
    out << "  %is = shl i64 %iv, 16\n"
    out << "  %i = ashr i64 %is, 16\n"
  else
    out << "  %i = add i64 %iv, 0\n"
  out << "  %p0 = and i64 %arr, 281474976710640\n"
  out << "  %p = inttoptr i64 %p0 to ptr\n"
  out << "  %szp = getelementptr i8, ptr %p, i64 8\n"
  out << "  %sz32 = load i32, ptr %szp, align 4" + tbaa_header_suffix() + "\n"
  out << "  %sz = zext i32 %sz32 to i64\n"
  out << "  %bad = icmp uge i64 %i, %sz\n"
  out << "  br i1 %bad, label %oob, label %ok, !prof !31412\n"
  out << "oob:\n"
  # Not `noreturn` + `unreachable`: the call must not be the caller's last
  # instruction, or its return address names the next function in the
  # backtrace instead of the one holding the access.
  if boxed
    out << "  call void @w_typed_index_error_boxed(i64 %iv, i64 %sz)\n"
  else
    out << "  call void @w_typed_index_error(i64 %i, i64 %sz)\n"
  out << "  ret i64 0\n"
  out << "ok:\n"
  out << "  ret i64 0\n"
  out << "}\n"
  out.to_s()

# Is this array frozen? (lowering/frozen_arrays.w) Bit 32 of the flags, which
# element stores cannot change.
-> ta_frozen_helper_ir()
  out = StringBuffer(420)
  out << "define private i64 @__w_ta_frozen(i64 %arr) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %p0 = and i64 %arr, 281474976710640\n"
  out << "  %p = inttoptr i64 %p0 to ptr\n"
  out << "  %flags = load i8, ptr %p, align 1" + tbaa_header_suffix() + "\n"
  out << "  %bit = and i8 %flags, 32\n"
  out << "  %r = zext i8 %bit to i64\n"
  out << "  ret i64 %r\n"
  out << "}\n"
  out.to_s()

# The same in front of a loop, where the variable may still hold nil.
-> ta_frozen_or_nil_helper_ir()
  out = StringBuffer(420)
  out << "define private i64 @__w_ta_frozen_or_nil(i64 %arr) alwaysinline nounwind {\n"
  out << "entry:\n"
  out << "  %tag = lshr i64 %arr, 48\n"
  out << "  %is_array = icmp eq i64 %tag, 65524\n"
  out << "  br i1 %is_array, label %array, label %done\n"
  out << "array:\n"
  out << "  %frozen = call i64 @__w_ta_frozen(i64 %arr)\n"
  out << "  br label %done\n"
  out << "done:\n"
  out << "  %r = phi i64 \[ %frozen, %array ], \[ 0, %entry ]\n"
  out << "  ret i64 %r\n"
  out << "}\n"
  out.to_s()

# Fixed-width bit-count helpers used by core/bit_ops.w. Keep these as private
# always-inline wrappers instead of ordinary runtime calls: the public source
# methods remain interpreter/C-VM compatible through ccall_nobox, while native
# builds expose the exact LLVM operations even at -O0. For ctlz/cttz, false is
# the is_zero_poison flag, so zero has the source-level result 32/64.
-> bit_count_intrinsic_helper_ir(helper_name, intrinsic_name, width, zero_poison_arg)
  llvm_type = "i" + width.to_s()
  out = StringBuffer(420)
  out << "declare " + llvm_type + " @llvm." + intrinsic_name + "." + llvm_type + "(" + llvm_type
  if zero_poison_arg
    out << ", i1 immarg"
  out << ")\n"
  out << "define private i64 @" + helper_name + "(i64 %v) alwaysinline nounwind willreturn memory(none) {\n"
  out << "entry:\n"
  value = "%v"
  if width == 32
    out << "  %v32 = trunc i64 %v to i32\n"
    value = "%v32"
  out << "  %count = call " + llvm_type + " @llvm." + intrinsic_name + "." + llvm_type + "(" + llvm_type + " " + value
  if zero_poison_arg
    out << ", i1 false"
  out << ")\n"
  if width == 32
    out << "  %result = zext i32 %count to i64\n"
    out << "  ret i64 %result\n"
  else
    out << "  ret i64 %count\n"
  out << "}\n"
  out.to_s()

-> value_release_loop_fast_helper_ir()
  <<~IR
    define private void @__w_value_release_loop_fast(i64 %n, i64 %k0, i64 %s0, i64 %n0, i64 %s1, i64 %n1) alwaysinline nounwind {
    entry:
      ; With no other intermediates an in-place update transfers the
      ; previous value to its successor. No tag or ownership test is due.
      %single = icmp eq i64 %n, 0
      %same = icmp eq i64 %s0, %n0
      %reuse = and i1 %single, %same
      br i1 %reuse, label %done, label %changed
    changed:
      %s0.tag = and i64 %s0, -281474976710656
      %s0.big = icmp eq i64 %s0.tag, -1407374883553280
      %has_extra = icmp sgt i64 %n, 0
      %need_chk = or i1 %s0.big, %has_extra
      br i1 %need_chk, label %chk_extra, label %done
    chk_extra:
      br i1 %s0.big, label %previous, label %chk1
    previous:
      ; A loop with no intermediates owns a previous BigInt distinct
      ; from its seed and successor, provided the successor is integer.
      br i1 %single, label %one, label %slow
    one:
      %owned = icmp ne i64 %s0, %k0
      ; Contiguous tags FFFA and FFFB, excluding reserved low payloads.
      %offset = sub i64 %n0, -1688849860263936
      %integer = icmp ult i64 %offset, 562949953421312
      %payload = sub i64 %n0, -1407374883553280
      %valid = icmp uge i64 %payload, 8
      %number = and i1 %integer, %valid
      %release = and i1 %owned, %number
      br i1 %release, label %drop, label %done
    drop:
      call void @w_bigint_release_extern(i64 %s0)
      br label %done
    chk1:
      %s1.tag = and i64 %s1, -281474976710656
      %s1.big = icmp eq i64 %s1.tag, -1407374883553280
      br i1 %s1.big, label %slow, label %chk2
    chk2:
      %has2 = icmp sgt i64 %n, 1
      br i1 %has2, label %chk2_tag, label %done
    chk2_tag:
      %n1.tag = and i64 %n1, -281474976710656
      %n1.big = icmp eq i64 %n1.tag, -1407374883553280
      br i1 %n1.big, label %slow, label %done
    slow:
      call void @w_value_release_loop(i64 %n, i64 %k0, i64 %s0, i64 %n0, i64 %s1, i64 %n1) cold
      br label %done
    done:
      ret void
    }
  IR

-> bigint_addsub_mut_fast_helper_ir()
  <<~IR
    define private i64 @__w_bigint_addsub_mut_fast(i64 %a, i64 %b, i32 %sub) alwaysinline nounwind {
    entry:
      %ax = xor i64 %a, -1688849860263936
      %bx = xor i64 %b, -1688849860263936
      %ab = or i64 %ax, %bx
      %bad_tag = icmp uge i64 %ab, 281474976710656
      br i1 %bad_tag, label %slow, label %fast_tag
    fast_tag:
      %as = shl i64 %a, 16
      %av = ashr i64 %as, 16
      %bs = shl i64 %b, 16
      %bv = ashr i64 %bs, 16
      %is_sub = icmp ne i32 %sub, 0
      %sum = add nsw i64 %av, %bv
      %diff = sub nsw i64 %av, %bv
      %raw = select i1 %is_sub, i64 %diff, i64 %sum
      %biased = add nsw i64 %raw, 140737488355328
      %ovf = icmp uge i64 %biased, 281474976710656
      br i1 %ovf, label %slow, label %box
    box:
      %masked = and i64 %raw, 281474976710655
      %res = or i64 %masked, -1688849860263936
      ret i64 %res
    slow:
      %slow_sub = icmp ne i32 %sub, 0
      br i1 %slow_sub, label %slow_s, label %slow_a
    slow_a:
      %ra = tail call preserve_mostcc i64 @w_bigint_add_mut(i64 %a, i64 %b) cold
      ret i64 %ra
    slow_s:
      %rs = tail call preserve_mostcc i64 @w_bigint_sub_mut(i64 %a, i64 %b) cold
      ret i64 %rs
    }
  IR

# The initial value of a class variable of the runtime. See WRuntimeWord in
# core/runtime/sys.w.
-> runtime_word_value(cvar_name)
  case cvar_name
  when "WRuntimeWord.text"
    " = internal global ptr @g_rt_text\n" + runtime_text_ir()
  when "WRuntimeWord.malloc"
    " = internal global ptr @malloc\n"
  when "WRuntimeWord.calloc"
    " = internal global ptr @calloc\n"
  when "WRuntimeWord.realloc"
    " = internal global ptr @realloc\n"
  when "WRuntimeWord.free"
    " = internal global ptr @free\n"
  else
    " = internal global i64 0\n"

# The runtime's own raw_malloc, raw_calloc, raw_realloc and raw_free call libc
# through words that TUNGSTEN_GC_GUARD=1 points at the checked allocator of
# core/runtime/gc_guard.w. That costs what the linker's stub for an imported
# function costs: load an address and jump.
-> runtime_heap_helper_ir(helper_name)
  case helper_name
  when "__w_raw_malloc"
    return <<~IR
      define private i64 @__w_raw_malloc(i64 %sz) alwaysinline nounwind {
      entry:
        %f = load ptr, ptr @cvar.WRuntimeWord.malloc, align 8
        %p = call noalias ptr %f(i64 %sz)
        %r = ptrtoint ptr %p to i64
        ret i64 %r
      }
    IR
  when "__w_raw_calloc"
    return <<~IR
      define private i64 @__w_raw_calloc(i64 %cnt, i64 %sz) alwaysinline nounwind {
      entry:
        %f = load ptr, ptr @cvar.WRuntimeWord.calloc, align 8
        %p = call noalias ptr %f(i64 %cnt, i64 %sz)
        %r = ptrtoint ptr %p to i64
        ret i64 %r
      }
    IR
  when "__w_raw_realloc"
    return <<~IR
      define private i64 @__w_raw_realloc(i64 %ptr, i64 %sz) alwaysinline nounwind {
      entry:
        %f = load ptr, ptr @cvar.WRuntimeWord.realloc, align 8
        %in = inttoptr i64 %ptr to ptr
        %p = call noalias ptr %f(ptr %in, i64 %sz)
        %r = ptrtoint ptr %p to i64
        ret i64 %r
      }
    IR
  when "__w_raw_free"
    return <<~IR
      define private i64 @__w_raw_free(i64 %ptr) alwaysinline nounwind {
      entry:
        %f = load ptr, ptr @cvar.WRuntimeWord.free, align 8
        %p = inttoptr i64 %ptr to ptr
        call void %f(ptr %p)
        ret i64 0
      }
    IR
  raw_sys_intrinsic_helper_ir(helper_name)

# @g_rt_text: the messages the runtime prints where it cannot allocate, one after
# the other, each closed by a NUL. __rt_text(n) in core/runtime/sys.w finds the nth.
#    1 to 23: the heap guard, core/runtime/gc_guard.w. 12 to 23 are the collector's
#             kinds of block, from 0 for one it does not track.
#   24 to 43: the memory watch, core/runtime/memory_watch.w
-> runtime_text_ir
  texts = [
    "",
    "write past the end of a block, found when it was released",
    "write past the end of a block, found when the heap was checked",
    "write to a released block",
    "block released twice",
    "tungsten: heap guard: ",
    "\n  block        0x",
    "\n  first bad byte at offset ",
    "; the 32 bytes from there:\n              ",
    "  allocated at\n",
    "  released at\n",
    "out of memory for its own table\n",
    ", not tracked by the collector",
    ", an object",
    ", an array",
    ", a hash table",
    ", a closure",
    ", a closure cell",
    ", a string",
    ", a string buffer",
    ", a string rope",
    "",
    ", a small array",
    ", a big array",
    "tungsten: memory limit exceeded: this process uses ",
    " (TUNGSTEN_MEMORY_LIMIT ",
    "tungsten: system memory nearly exhausted (",
    "% available) and this process uses ",
    "\ntungsten: exiting before the machine runs out of memory. If this program really needs more, raise the limit, e.g. TUNGSTEN_MEMORY_LIMIT=32G (or =off); if it should not, it is probably leaking.\n",
    " MiB",
    " GiB",
    "kern.memorystatus_level",
    "/proc/self/status",
    "VmRSS:",
    "VmSwap:",
    "/proc/meminfo",
    "MemTotal:",
    "MemAvailable:",
    "TUNGSTEN_MEMORY_LIMIT",
    "tungsten: ignoring malformed TUNGSTEN_MEMORY_LIMIT=",
    " (want e.g. 16G, 512M or off); no per-process limit is set\n",
    "off",
    "none",
    "unlimited"
  ]
  size = 0
  body = StringBuffer(2048)
  i = 0
  while i < texts.size()
    size += texts[i].size() + 1
    body << escape_llvm_string(texts[i])
    body << "\\00"
    i += 1
  "@g_rt_text = private unnamed_addr constant \[" + size.to_s() + " x i8] c\"" + body.to_s() + "\", align 1\n"

-> raw_sys_intrinsic_helper_ir(helper_name)
  case helper_name
  when "__w_raw_load_i8"
    return <<~IR
      define private i64 @__w_raw_load_i8(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = load i8, ptr %ep, align 1
        %r = sext i8 %w to i64
        ret i64 %r
      }
    IR
  when "__w_raw_load_u16"
    return <<~IR
      define private i64 @__w_raw_load_u16(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = load i16, ptr %ep, align 1
        %r = zext i16 %w to i64
        ret i64 %r
      }
    IR
  when "__w_raw_load_i16"
    return <<~IR
      define private i64 @__w_raw_load_i16(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = load i16, ptr %ep, align 1
        %r = sext i16 %w to i64
        ret i64 %r
      }
    IR
  when "__w_raw_load_i32"
    return <<~IR
      define private i64 @__w_raw_load_i32(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = load i32, ptr %ep, align 1
        %r = sext i32 %w to i64
        ret i64 %r
      }
    IR
  when "__w_raw_load_f32"
    return <<~IR
      define private float @__w_raw_load_f32(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %r = load float, ptr %ep, align 1
        ret float %r
      }
    IR
  when "__w_raw_load_f64"
    return <<~IR
      define private double @__w_raw_load_f64(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %r = load double, ptr %ep, align 1
        ret double %r
      }
    IR
  when "__w_raw_store_u16"
    return <<~IR
      define private i64 @__w_raw_store_u16(i64 %ptr, i64 %off, i64 %val) alwaysinline nounwind willreturn {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = trunc i64 %val to i16
        store i16 %w, ptr %ep, align 1
        %r = zext i16 %w to i64
        ret i64 %r
      }
    IR
  when "__w_raw_store_u32"
    return <<~IR
      define private i64 @__w_raw_store_u32(i64 %ptr, i64 %off, i64 %val) alwaysinline nounwind willreturn {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = trunc i64 %val to i32
        store i32 %w, ptr %ep, align 1
        %r = zext i32 %w to i64
        ret i64 %r
      }
    IR
  when "__w_raw_store_u64"
    return <<~IR
      define private i64 @__w_raw_store_u64(i64 %ptr, i64 %off, i64 %val) alwaysinline nounwind willreturn {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        store i64 %val, ptr %ep, align 1
        ret i64 %val
      }
    IR
  when "__w_raw_store_f32"
    return <<~IR
      define private float @__w_raw_store_f32(i64 %ptr, i64 %off, float %val) alwaysinline nounwind willreturn {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        store float %val, ptr %ep, align 1
        ret float %val
      }
    IR
  when "__w_raw_store_f64"
    return <<~IR
      define private double @__w_raw_store_f64(i64 %ptr, i64 %off, double %val) alwaysinline nounwind willreturn {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        store double %val, ptr %ep, align 1
        ret double %val
      }
    IR
  when "__w_ptr_load_u16"
    return <<~IR
      define private i64 @__w_ptr_load_u16(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = load i16, ptr %ep, align 2
        %r = zext i16 %w to i64
        ret i64 %r
      }
    IR
  when "__w_ptr_load_u32"
    return <<~IR
      define private i64 @__w_ptr_load_u32(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = load i32, ptr %ep, align 4
        %r = zext i32 %w to i64
        ret i64 %r
      }
    IR
  when "__w_ptr_load_u64"
    return <<~IR
      define private i64 @__w_ptr_load_u64(i64 %ptr, i64 %off) alwaysinline nounwind willreturn memory(read) {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %r = load i64, ptr %ep, align 8
        ret i64 %r
      }
    IR
  when "__w_ptr_store_u16"
    return <<~IR
      define private i64 @__w_ptr_store_u16(i64 %ptr, i64 %off, i64 %val) alwaysinline nounwind willreturn {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = trunc i64 %val to i16
        store i16 %w, ptr %ep, align 2
        %r = zext i16 %w to i64
        ret i64 %r
      }
    IR
  when "__w_ptr_store_u32"
    return <<~IR
      define private i64 @__w_ptr_store_u32(i64 %ptr, i64 %off, i64 %val) alwaysinline nounwind willreturn {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        %w = trunc i64 %val to i32
        store i32 %w, ptr %ep, align 4
        %r = zext i32 %w to i64
        ret i64 %r
      }
    IR
  when "__w_ptr_store_u64"
    return <<~IR
      define private i64 @__w_ptr_store_u64(i64 %ptr, i64 %off, i64 %val) alwaysinline nounwind willreturn {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %ep = getelementptr i8, ptr %p, i64 %off
        store i64 %val, ptr %ep, align 8
        ret i64 %val
      }
    IR
  when "__w_raw_memcpy"
    return <<~IR
      define private i64 @__w_raw_memcpy(i64 %dst, i64 %src, i64 %len) alwaysinline nounwind willreturn {
      entry:
        %dp = inttoptr i64 %dst to ptr
        %sp = inttoptr i64 %src to ptr
        call void @llvm.memcpy.p0.p0.i64(ptr align 1 %dp, ptr align 1 %sp, i64 %len, i1 false)
        ret i64 %dst
      }
    IR
  when "__w_raw_memmove"
    return <<~IR
      define private i64 @__w_raw_memmove(i64 %dst, i64 %src, i64 %len) alwaysinline nounwind willreturn {
      entry:
        %dp = inttoptr i64 %dst to ptr
        %sp = inttoptr i64 %src to ptr
        call void @llvm.memmove.p0.p0.i64(ptr align 1 %dp, ptr align 1 %sp, i64 %len, i1 false)
        ret i64 %dst
      }
    IR
  when "__w_raw_memset"
    return <<~IR
      define private i64 @__w_raw_memset(i64 %dst, i64 %byte, i64 %len) alwaysinline nounwind willreturn {
      entry:
        %dp = inttoptr i64 %dst to ptr
        %b = trunc i64 %byte to i8
        call void @llvm.memset.p0.i64(ptr align 1 %dp, i8 %b, i64 %len, i1 false)
        ret i64 %dst
      }
    IR
  when "__w_raw_memcmp"
    return <<~IR
      define private i64 @__w_raw_memcmp(i64 %a, i64 %b, i64 %len) alwaysinline nounwind willreturn memory(read) {
      entry:
        %ap = inttoptr i64 %a to ptr
        %bp = inttoptr i64 %b to ptr
        %c = call i32 @memcmp(ptr %ap, ptr %bp, i64 %len)
        %r = sext i32 %c to i64
        ret i64 %r
      }
    IR
  when "__w_raw_malloc"
    return <<~IR
      define private i64 @__w_raw_malloc(i64 %sz) alwaysinline nounwind {
      entry:
        %p = call ptr @malloc(i64 %sz)
        %r = ptrtoint ptr %p to i64
        ret i64 %r
      }
    IR
  when "__w_raw_calloc"
    return <<~IR
      define private i64 @__w_raw_calloc(i64 %cnt, i64 %sz) alwaysinline nounwind {
      entry:
        %p = call ptr @calloc(i64 %cnt, i64 %sz)
        %r = ptrtoint ptr %p to i64
        ret i64 %r
      }
    IR
  when "__w_raw_realloc"
    return <<~IR
      define private i64 @__w_raw_realloc(i64 %ptr, i64 %sz) alwaysinline nounwind {
      entry:
        %in = inttoptr i64 %ptr to ptr
        %p = call ptr @realloc(ptr %in, i64 %sz)
        %r = ptrtoint ptr %p to i64
        ret i64 %r
      }
    IR
  when "__w_raw_free"
    return <<~IR
      define private i64 @__w_raw_free(i64 %ptr) alwaysinline nounwind {
      entry:
        %p = inttoptr i64 %ptr to ptr
        call void @free(ptr %p)
        ret i64 0
      }
    IR
  when "__w_raw_atomic_load_u32"
    return <<~IR
      define private i64 @__w_raw_atomic_load_u32(i64 %ptr) alwaysinline nounwind {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %w = load atomic i32, ptr %p acquire, align 4
        %r = zext i32 %w to i64
        ret i64 %r
      }
    IR
  when "__w_raw_atomic_store_u32"
    return <<~IR
      define private i64 @__w_raw_atomic_store_u32(i64 %ptr, i64 %val) alwaysinline nounwind {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %w = trunc i64 %val to i32
        store atomic i32 %w, ptr %p release, align 4
        %r = zext i32 %w to i64
        ret i64 %r
      }
    IR
  when "__w_raw_atomic_load_u64"
    return <<~IR
      define private i64 @__w_raw_atomic_load_u64(i64 %ptr) alwaysinline nounwind {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %r = load atomic i64, ptr %p acquire, align 8
        ret i64 %r
      }
    IR
  when "__w_raw_atomic_store_u64"
    return <<~IR
      define private i64 @__w_raw_atomic_store_u64(i64 %ptr, i64 %val) alwaysinline nounwind {
      entry:
        %p = inttoptr i64 %ptr to ptr
        store atomic i64 %val, ptr %p release, align 8
        ret i64 %val
      }
    IR
  when "__w_raw_atomic_cas_u64"
    return <<~IR
      define private i64 @__w_raw_atomic_cas_u64(i64 %ptr, i64 %exp, i64 %des) alwaysinline nounwind {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %cx = cmpxchg ptr %p, i64 %exp, i64 %des seq_cst monotonic, align 8
        %ok = extractvalue { i64, i1 } %cx, 1
        %r = zext i1 %ok to i64
        ret i64 %r
      }
    IR
  when "__w_raw_atomic_fetch_add_u64"
    return <<~IR
      define private i64 @__w_raw_atomic_fetch_add_u64(i64 %ptr, i64 %delta) alwaysinline nounwind {
      entry:
        %p = inttoptr i64 %ptr to ptr
        %old = atomicrmw add ptr %p, i64 %delta seq_cst, align 8
        ret i64 %old
      }
    IR
  when "__w_bit_bswap_u16"
    return <<~IR
      declare i16 @llvm.bswap.i16(i16)
      define private i64 @__w_bit_bswap_u16(i64 %v) alwaysinline nounwind willreturn memory(none) {
      entry:
        %v16 = trunc i64 %v to i16
        %sw = call i16 @llvm.bswap.i16(i16 %v16)
        %r = zext i16 %sw to i64
        ret i64 %r
      }
    IR
  when "__w_bit_bswap_u32"
    return <<~IR
      declare i32 @llvm.bswap.i32(i32)
      define private i64 @__w_bit_bswap_u32(i64 %v) alwaysinline nounwind willreturn memory(none) {
      entry:
        %v32 = trunc i64 %v to i32
        %sw = call i32 @llvm.bswap.i32(i32 %v32)
        %r = zext i32 %sw to i64
        ret i64 %r
      }
    IR
  when "__w_bit_bswap_u64"
    return <<~IR
      declare i64 @llvm.bswap.i64(i64)
      define private i64 @__w_bit_bswap_u64(i64 %v) alwaysinline nounwind willreturn memory(none) {
      entry:
        %r = call i64 @llvm.bswap.i64(i64 %v)
        ret i64 %r
      }
    IR
  ""

-> emit_export_seam_wrapper_ir(f, helper_attr_id = 0)
  sym = f[:export_symbol]
  raw_spec = f[:export_abi]
  if raw_spec == nil || raw_spec == ""
    raw_spec = "i64"
  ret_abi = raw_spec
  custom_params = nil
  lp = raw_spec.index("(")
  if lp != nil
    ret_abi = raw_spec.slice(0, lp).strip()
    rp = raw_spec.index(")")
    if rp != nil && rp > lp
      inner = raw_spec.slice(lp + 1, rp - lp - 1).strip()
      custom_params = []
      if inner != ""
        raw_parts = inner.split(",")
        rpi = 0
        while rpi < raw_parts.size()
          custom_params.push(raw_parts[rpi].strip())
          rpi += 1
  export_cc = ""
  if ret_abi.starts_with?("preserve_mostcc ")
    export_cc = "preserve_mostcc "
    ret_abi = ret_abi.slice(16, ret_abi.size() - 16).strip()
  nparams = f[:params] != nil ? f[:params].size() : 0
  callee_ptys = f[:llvm_param_types]
  sig_parts = []
  call_parts = []
  conv_lines = StringBuffer(128)
  split_i128_in = (custom_params != nil && custom_params.size() == 1 && custom_params[0] == "i128" && nparams == 2)
  pack_i128_out = (ret_abi == "i128" && custom_params != nil && custom_params.size() == 1 && custom_params[0] == "i64" && nparams == 2)
  if split_i128_in
    sig_parts.push("i128 %a0")
    conv_lines << "  %ca0 = trunc i128 %a0 to i64\n"
    conv_lines << "  %ca1.sh = lshr i128 %a0, 64\n"
    conv_lines << "  %ca1 = trunc i128 %ca1.sh to i64\n"
    call_parts.push("i64 %ca0")
    call_parts.push("i64 %ca1")
  elsif pack_i128_out
    sig_parts.push("i64 %a0")
    conv_lines << "  %hi.slot = alloca i64, align 8\n"
    conv_lines << "  %hi.ptr = ptrtoint ptr %hi.slot to i64\n"
    call_parts.push("i64 %a0")
    call_parts.push("i64 %hi.ptr")
  else
    pi = 0
    while pi < nparams
      aname = "%a" + pi.to_s()
      cpty = (callee_ptys != nil && pi < callee_ptys.size() && callee_ptys[pi] != nil) ? callee_ptys[pi] : "i64"
      pty = (custom_params != nil && pi < custom_params.size()) ? custom_params[pi] : cpty
      sig_parts.push(pty + " " + aname)
      if pty == cpty
        call_parts.push(cpty + " " + aname)
      elsif pty == "ptr" && cpty == "i64"
        cname = "%ca" + pi.to_s()
        conv_lines << "  " + cname + " = ptrtoint ptr " + aname + " to i64\n"
        call_parts.push("i64 " + cname)
      elsif pty == "i32" && cpty == "i64"
        cname = "%ca" + pi.to_s()
        conv_lines << "  " + cname + " = sext i32 " + aname + " to i64\n"
        call_parts.push("i64 " + cname)
      elsif pty == "i16" && cpty == "i64"
        cname = "%ca" + pi.to_s()
        conv_lines << "  " + cname + " = sext i16 " + aname + " to i64\n"
        call_parts.push("i64 " + cname)
      elsif pty == "i8" && cpty == "i64"
        cname = "%ca" + pi.to_s()
        conv_lines << "  " + cname + " = zext i8 " + aname + " to i64\n"
        call_parts.push("i64 " + cname)
      elsif pty == "double" && cpty == "i64"
        cname = "%ca" + pi.to_s()
        conv_lines << "  " + cname + " = bitcast double " + aname + " to i64\n"
        call_parts.push("i64 " + cname)
      elsif pty == "float" && cpty == "i64"
        cname32 = "%cf" + pi.to_s()
        cname = "%ca" + pi.to_s()
        conv_lines << "  " + cname32 + " = bitcast float " + aname + " to i32\n"
        conv_lines << "  " + cname + " = zext i32 " + cname32 + " to i64\n"
        call_parts.push("i64 " + cname)
      else
        call_parts.push(cpty + " " + aname)
      pi += 1
  cc = ""
  if f[:call_conv] != nil && f[:call_conv] != ""
    cc = f[:call_conv] + " "
  callee_ret = f[:return_type] != nil ? f[:return_type] : "i64"
  wrap_attrs = f[:alwaysinline] == true ? "alwaysinline nounwind" : "inlinehint nounwind"
  if export_cc != ""
    wrap_attrs = "nounwind cold"
  elsif f[:cold] == true
    wrap_attrs = "cold noinline nounwind"
  elsif f[:noinline] == true
    wrap_attrs = "noinline nounwind"
  out = StringBuffer(320)
  out << "define " + export_cc + ret_abi + " @" + sym + "(" + sig_parts.join(", ") + ") " + wrap_attrs + " #" + helper_attr_id.to_s() + " {\n"
  out << conv_lines.to_s()
  if pack_i128_out
    out << "  %r = call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  %hi = load i64, ptr %hi.slot, align 8\n"
    out << "  %lo128 = zext i64 %r to i128\n"
    out << "  %hi128 = zext i64 %hi to i128\n"
    out << "  %hish = shl i128 %hi128, 64\n"
    out << "  %res128 = or i128 %lo128, %hish\n"
    out << "  ret i128 %res128\n"
  elsif ret_abi == "void"
    out << "  call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  ret void\n"
  elsif ret_abi == callee_ret
    out << "  %r = tail call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  ret " + ret_abi + " %r\n"
  elsif ret_abi == "i32"
    out << "  %r = tail call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  %r32 = trunc " + callee_ret + " %r to i32\n"
    out << "  ret i32 %r32\n"
  elsif ret_abi == "i16"
    out << "  %r = tail call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  %r16 = trunc " + callee_ret + " %r to i16\n"
    out << "  ret i16 %r16\n"
  elsif ret_abi == "i8"
    out << "  %r = tail call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  %r8 = trunc " + callee_ret + " %r to i8\n"
    out << "  ret i8 %r8\n"
  elsif ret_abi == "ptr"
    out << "  %r = tail call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  %p = inttoptr " + callee_ret + " %r to ptr\n"
    out << "  ret ptr %p\n"
  elsif ret_abi == "double"
    out << "  %r = tail call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  %d = bitcast " + callee_ret + " %r to double\n"
    out << "  ret double %d\n"
  elsif ret_abi == "float"
    out << "  %r = tail call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  %r32 = trunc " + callee_ret + " %r to i32\n"
    out << "  %fl = bitcast i32 %r32 to float\n"
    out << "  ret float %fl\n"
  else
    out << "  %r = tail call " + cc + callee_ret + " @" + f[:name] + "(" + call_parts.join(", ") + ")\n"
    out << "  ret i64 %r\n"
  out << "}\n\n"
  out.to_s()

-> guard_class_helper_ir()
  out = StringBuffer(512)
  out << "define private i1 @__w_guard_class(i64 %r, ptr %cg) alwaysinline nounwind willreturn memory(read) {\n"
  out << "entry:\n"
  out << "  %hi = lshr i64 %r, 48\n"
  out << "  %z = icmp eq i64 %hi, 0\n"
  out << "  %ge = icmp uge i64 %r, 16\n"
  out << "  %o = and i1 %z, %ge\n"
  out << "  %sb = and i64 %r, 15\n"
  out << "  %isi = icmp eq i64 %sb, 4\n"
  out << "  %oi = and i1 %o, %isi\n"
  out << "  br i1 %oi, label %ck, label %no\n"
  out << "ck:\n"
  out << "  %om = and i64 %r, -16\n"
  out << "  %op = inttoptr i64 %om to ptr\n"
  out << "  %oc = load i16, ptr %op, align 2\n"
  out << "  %cw = load i64, ptr %cg, align 8\n"
  out << "  %cm = and i64 %cw, -16\n"
  out << "  %cp = inttoptr i64 %cm to ptr\n"
  out << "  %cip = getelementptr i8, ptr %cp, i64 16\n"
  out << "  %cc = load i16, ptr %cip, align 2\n"
  out << "  %same = icmp eq i16 %oc, %cc\n"
  out << "  ret i1 %same\n"
  out << "no:\n"
  out << "  ret i1 false\n"
  out << "}\n"
  out.to_s()
