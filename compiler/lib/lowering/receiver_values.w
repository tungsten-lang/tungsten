# Lowering / receiver_values — numbers, strings, hashes, and methods every value has.
#
# Part of lower_method_call (method_call.w), which tries these families in a
# fixed order. Each returns the lowered value, or :not_lowered when the call is
# not one of its own. nil is a value here. The order matters: a guard may rely
# on an earlier one having refused.
#
# The flat namespace of the workers resolves the calls back to lower_method_call
# (see calls.w). This file deliberately has no `use` directives — see
# pass_registry.w.

# Methods of `- data (raw)` pointer views.
-> lower_raw_view_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # Direct unguarded dispatch on `- data (raw)` pointer views: the receiver is
  # an untagged raw pointer (not a WObject), so bypass @__w_guard_class / IC
  # dispatch and emit either an inline unmasked field load (for generated
  # scalar field getters) or a direct call passing raw `addr` as `%p.__self`.
  if recv_node != nil && is_ast_node?(recv_node) && node.block == nil
    raw_vcls = resolve_raw_view_receiver_class(ctx, recv_node, recv_type)
    if raw_vcls != nil
      raw_argc = node.args != nil ? node.args.size() : 0
      raw_dfn = resolve_raw_view_method_fn(ctx[:mod], raw_vcls, method_name, raw_argc)
      if raw_dfn != nil
        raw_recv_reg = ensure_i64_value(wfn, lower_expression(ctx, recv_node))
        raw_call_args = [raw_recv_reg]
        rai = 0
        while rai < raw_argc
          raw_call_args.push(ensure_i64_value(wfn, lower_expression(ctx, node.args[rai])))
          rai += 1
        raw_tmp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, raw_call_args, nil, nil, raw_dfn, nil, nil, raw_tmp)
        return typed_value(:i64, raw_tmp)
      if raw_argc == 0 && ctx[:mod][:view_layouts] != nil && ctx[:mod][:view_layouts][raw_vcls] != nil
        raw_finfo = ctx[:mod][:view_layouts][raw_vcls][method_name]
        if raw_finfo != nil && raw_finfo[:type] != nil && !raw_finfo[:type].include?("\[")
          raw_recv_reg = ensure_i64_value(wfn, lower_expression(ctx, recv_node))
          raw_tmp = next_temp(wfn)
          emit_wire_view_load_field(wfn, raw_finfo[:type], raw_finfo[:offset], raw_recv_reg, raw_finfo[:size], raw_tmp)
          wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
          return typed_value(view_field_value_type(raw_finfo[:type]), raw_tmp)

  :not_lowered

# Floats, integers and quantities, and float literals converted to a typed array.
-> lower_number_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # Raw-f64 scalar intrinsic fast path: `(float expr).sqrt / .abs / .sin / .cos /
  # .tan / .asin / .acos / .atan / .cbrt / .exp / .log / .expm1 / .log1p / .truncate`
  # and rounding/classification methods (`.floor`, `.ceil`, `.round`, `.to_i`,
  # `.nan?`, `.finite?`, `.infinite?`) on a statically-float (`:float`/`:f64`/`:f32`)
  # receiver emit LLVM intrinsics / `fcmp` directly on `double` without boxing or IC.
  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && (recv_type in (:float :f64 :f32) || (method_name == "sqrt" && is_machine_int_type(recv_type))) && method_name in ("sqrt" "abs" "sin" "cos" "tan" "asin" "acos" "atan" "cbrt" "exp" "log" "expm1" "log1p" "truncate")
    fv = lower_expression(ctx, recv_node)
    fraw = ensure_raw_f64(wfn, fv)
    ftmp = next_temp(wfn)
    libm_sym = method_name
    if method_name == "abs"
      libm_sym = "fabs"
    elsif method_name == "truncate"
      libm_sym = "trunc"
    emit_wire_call_libm_f64(wfn, nil, libm_sym, nil, ftmp, fraw)
    return typed_value(:raw_f64, ftmp)

  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && recv_type in (:float :f64 :f32) && method_name in ("floor" "ceil" "round")
    fv = lower_expression(ctx, recv_node)
    fraw = ensure_raw_f64(wfn, fv)
    rtmp = next_temp(wfn)
    emit_wire_call_libm_f64(wfn, nil, method_name, nil, rtmp, fraw)
    itmp = next_temp(wfn)
    emit_wire_fptosi_f64_i64(wfn, itmp, rtmp)
    return typed_value(:raw_i64, itmp)

  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && recv_type in (:float :f64 :f32) && method_name in ("nan?" "finite?" "infinite?")
    fv = lower_expression(ctx, recv_node)
    fraw = ensure_raw_f64(wfn, fv)
    btmp = next_temp(wfn)
    if method_name == "nan?"
      emit_wire_fcmp_f64(wfn, fraw, "uno", fraw, btmp)
    else
      atmp = next_temp(wfn)
      emit_wire_call_libm_f64(wfn, nil, "fabs", nil, atmp, fraw)
      emit_wire_fcmp_f64(wfn, atmp, method_name == "finite?" ? "olt" : "oeq", "0x7FF0000000000000", btmp)
    return typed_value(:i1, btmp)

  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && recv_type in (:float :f64 :f32) && method_name in ("zero?" "positive?" "negative?")
    fv = lower_expression(ctx, recv_node)
    fraw = ensure_raw_f64(wfn, fv)
    btmp = next_temp(wfn)
    fpred = method_name == "zero?" ? "oeq" : (method_name == "positive?" ? "ogt" : "olt")
    emit_wire_fcmp_f64(wfn, fraw, fpred, "0.0", btmp)
    return typed_value(:i1, btmp)

  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && recv_type in (:float :f64 :f32) && method_name == "to_i"
    fv = lower_expression(ctx, recv_node)
    fraw = ensure_raw_f64(wfn, fv)
    itmp = next_temp(wfn)
    emit_wire_fptosi_f64_i64(wfn, itmp, fraw)
    return typed_value(:raw_i64, itmp)

  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && is_integer_like_type(recv_type) && method_name in ("zero?" "nonzero?" "one?" "even?" "odd?" "positive?" "negative?") && core_operator_untouched?(ctx[:mod], "Int", method_name) && core_operator_untouched?(ctx[:mod], "Integer", method_name)
    zero_lit = Tungsten:AST:Int.new(0)
    one_lit = Tungsten:AST:Int.new(1)
    if method_name == "zero?"
      return lower_binary_op(ctx, Tungsten:AST:BinaryOp.new(recv_node, :EQ, zero_lit))
    if method_name == "nonzero?"
      return lower_binary_op(ctx, Tungsten:AST:BinaryOp.new(recv_node, :NEQ, zero_lit))
    if method_name == "one?"
      return lower_binary_op(ctx, Tungsten:AST:BinaryOp.new(recv_node, :EQ, one_lit))
    if method_name == "positive?"
      return lower_binary_op(ctx, Tungsten:AST:BinaryOp.new(recv_node, :GT, zero_lit))
    if method_name == "negative?"
      return lower_binary_op(ctx, Tungsten:AST:BinaryOp.new(recv_node, :LT, zero_lit))
    if method_name == "even?"
      return lower_binary_op(ctx, Tungsten:AST:BinaryOp.new(Tungsten:AST:BinaryOp.new(recv_node, :AMPERSAND, one_lit), :EQ, zero_lit))
    if method_name == "odd?"
      return lower_binary_op(ctx, Tungsten:AST:BinaryOp.new(Tungsten:AST:BinaryOp.new(recv_node, :AMPERSAND, one_lit), :NEQ, zero_lit))

  # Quantity is an immediate/domain runtime value rather than a heap Instance,
  # so its metadata/equivalence methods lower directly instead of entering the
  # user-class method cache.
  recv_is_known_quantity = recv_type == :quantity || ast_kind(recv_node) == :quantity
  if !recv_is_known_quantity && ast_kind(recv_node) == :var && ctx[:quantity_dimensions] != nil
    recv_is_known_quantity = ctx[:quantity_dimensions][recv_node.name] != nil
  if recv_is_known_quantity && node.block == nil && method_name in ("point" "delta" "point?" "delta?" "origin" "equivalent" "equivalent_to" "value" "unit_name" "to_f")
    recv_tv = lower_expression(ctx, recv_node)
    call_args = [ensure_i64_value(wfn, recv_tv)]
    helper = "w_quantity_origin"
    if method_name == "point"
      helper = "w_quantity_point"
      annotation = node.args.size() == 0 ? Tungsten:AST:Symbol.new("default") : node.args[0]
      call_args.push(ensure_i64_value(wfn, lower_expression(ctx, annotation)))
    elsif method_name == "delta"
      helper = "w_quantity_delta"
      annotation = node.args.size() == 0 ? Tungsten:AST:Nil.new() : node.args[0]
      call_args.push(ensure_i64_value(wfn, lower_expression(ctx, annotation)))
    elsif method_name == "point?"
      helper = "w_quantity_point_p"
    elsif method_name == "delta?"
      helper = "w_quantity_delta_p"
    elsif method_name == "value"
      helper = "w_quantity_value"
    elsif method_name == "unit_name"
      helper = "w_quantity_unit_name"
    elsif method_name == "to_f"
      helper = "w_quantity_to_f"
    elsif method_name == "equivalent" || method_name == "equivalent_to"
      if node.args.size() != 2
        raise compile_error_for_node(:E_LOWER_QUANTITY_EQUIVALENCE, "quantity equivalence expects target unit and named bridge", ctx[:source_path], node)
      helper = "w_quantity_equivalent"
      call_args.push(ensure_i64_value(wfn, lower_expression(ctx, node.args[0])))
      call_args.push(ensure_i64_value(wfn, lower_expression(ctx, node.args[1])))
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, call_args, nil, nil, helper, nil, nil, temp)
    return typed_value(:i64, temp)

  # `%f32[…]`/`%f64[…]` literals parse as `[~…].to_f32/to_f64`. When every
  # element is a float literal, skip the boxed intermediate entirely:
  # allocate the typed buffer at exact capacity and push each element — the
  # runtime write narrows to the element width. Dynamic receivers and
  # non-literal elements keep the Array#to_f32/to_f64 converter path.
  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && method_name in ("to_f64" "to_f32") && ast_kind(recv_node) == :array
    pfa_els = recv_node.elements
    n_pfa_els = pfa_els.size()
    pfa_all_float = true
    pfa_i = 0
    while pfa_i < n_pfa_els
      pfa_el = pfa_els[pfa_i]
      if !is_ast_node?(pfa_el) || ast_kind(pfa_el) != :float
        pfa_all_float = false
      pfa_i += 1
    if pfa_all_float
      pfa_bits = "-64"
      if method_name == "to_f32"
        pfa_bits = "-32"
      pfa_cap = n_pfa_els
      if pfa_cap < 1
        pfa_cap = 1
      pfa_arr = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [pfa_bits, pfa_cap.to_s()], nil, nil, "w_array_new", nil, nil, pfa_arr)
      pfa_i = 0
      while pfa_i < n_pfa_els
        pfa_val = ensure_i64_value(wfn, lower_expression(ctx, pfa_els[pfa_i]))
        pfa_tmp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [pfa_arr, pfa_val], nil, nil, "w_array_push", nil, nil, pfa_tmp)
        pfa_i += 1
      return typed_value(:i64, pfa_arr)

  :not_lowered

# Methods every value has: class, class_name, is_a?, to_s.
-> lower_universal_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # Universal: .class returns the runtime class (class-tagged WValue);
  # .class_name returns the class name (string). Works for any receiver —
  # primitives, instances, and class objects themselves. Dispatch is via
  # the g_type_class table the runtime IC already maintains, with a
  # name-based fallback for classes that haven't registered a dispatch key.
  if recv_node != nil && method_name == "class" && node.args.size() == 0
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_class_of", nil, nil, temp)
    return typed_value(:i64, temp)

  if recv_node != nil && method_name == "class_name" && node.args.size() == 0
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_class_name", nil, nil, temp)
    return typed_value(:i64, temp)

  # Universal: .is_a?(Target) — bypasses IC dispatch when no user class
  # overrides is_a?. Unsubclassed primitive ClassRef targets compile to
  # 1-4 inline NaN-box tag instructions (zero calls, zero load_class, zero
  # strcmp); all other targets lower directly to w_value_is_a.
  if recv_node != nil && method_name == "is_a?" && node.block == nil && node.args != nil && node.args.size() == 1 && !module_has_custom_is_a?(ctx[:mod])
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    arg0 = node.args[0]
    if is_ast_node?(arg0) && ast_kind(arg0) == :class_ref && !(ctx[:locals] != nil && ctx[:locals][arg0.name] != nil)
      tname = arg0.name
      # String is excluded from the single-tag inline list because lazy
      # WRope concatenations are strings with heap-generic tag rather than
      # 0xFFF9; they route through direct w_value_is_a (memory(read)).
      if tname in ("Nil" "Boolean" "BigInt" "Int" "Integer" "Symbol" "Float" "Hash") && !primitive_is_a_subclassed?(ctx[:mod], tname)
        if tname == "Nil"
          cmp = next_temp(wfn)
          emit_wire_icmp_i64(wfn, receiver_reg, "eq", "0", cmp)
          return typed_value(:i1, cmp)
        if tname == "Boolean"
          diff = next_temp(wfn)
          emit_wire_sub_i64(wfn, receiver_reg, "1", diff)
          cmp = next_temp(wfn)
          emit_wire_icmp_i64(wfn, diff, "ult", "2", cmp)
          return typed_value(:i1, cmp)
        if tname == "BigInt"
          masked = next_temp(wfn)
          emit_wire_and_i64(wfn, receiver_reg, "-281474976710656", masked)
          cmp = next_temp(wfn)
          emit_wire_icmp_i64(wfn, masked, "eq", "-1407374883553280", cmp)
          return typed_value(:i1, cmp)
        if tname == "Int" || tname == "Integer"
          diff = next_temp(wfn)
          emit_wire_sub_i64(wfn, receiver_reg, "-1688849860263936", diff)
          cmp = next_temp(wfn)
          emit_wire_icmp_i64(wfn, diff, "ult", "562949953421312", cmp)
          return typed_value(:i1, cmp)
        if tname == "Symbol"
          masked = next_temp(wfn)
          emit_wire_and_i64(wfn, receiver_reg, "-281474976710655", masked)
          cmp = next_temp(wfn)
          emit_wire_icmp_i64(wfn, masked, "eq", "-1970324836974591", cmp)
          return typed_value(:i1, cmp)
        if tname == "Float"
          diff = next_temp(wfn)
          emit_wire_sub_i64(wfn, receiver_reg, "281474976710656", diff)
          cmp = next_temp(wfn)
          emit_wire_icmp_i64(wfn, diff, "ule", "-4503599627370496", cmp)
          return typed_value(:i1, cmp)
        if tname == "Hash"
          masked = next_temp(wfn)
          emit_wire_and_i64(wfn, receiver_reg, "-281474976710641", masked)
          c1 = next_temp(wfn)
          emit_wire_icmp_i64(wfn, masked, "eq", "5", c1)
          c2 = next_temp(wfn)
          emit_wire_icmp_i64(wfn, receiver_reg, "ugt", "15", c2)
          cmp = next_temp(wfn)
          emit_wire_and_i1(wfn, c1, c2, cmp)
          return typed_value(:i1, cmp)
    target_val = lower_expression(ctx, arg0)
    target_reg = ensure_i64_value(wfn, target_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg, target_reg], nil, nil, "w_value_is_a", nil, nil, temp)
    return typed_value(:i64, temp)

  # Integer to_s: an integer-typed receiver dispatches straight to w_to_s,
  # skipping the IC (dispatch-key + cache probe + core Integer#to_s
  # trampoline). w_to_s dispatches on the runtime tag, so a boxed :int that
  # overflow-promoted to BigInt — or a fact gone stale to nil — still
  # formats correctly (bigint_to_s / ""), the same output the IC path
  # produces. i.to_s() was the hottest IC site in the string benches.
  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && method_name == "to_s" && is_integer_like_type(recv_type)
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_int_to_s", nil, nil, temp)
    return typed_value(:i64, temp)

  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && method_name == "to_s" && (recv_type == :float || recv_type == :f64)
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_to_s", nil, nil, temp)
    return typed_value(:i64, temp)

  :not_lowered

# Strings, hashes and string buffers, including the string methods that rebind a variable.
-> lower_text_or_hash_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # String byte length: mirror the :array size route — raw i64 result so a
  # consuming machine op (`chk ^ s.size()`) never boxes. The emitted helper
  # extracts SSO-5 length with a memory(none) leaf; its read-only fallback
  # reads slab/heap/rope lengths without flattening ropes.
  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && recv_type == :string && method_name in ("to_i" "to_f" "to_d") && env("TUNGSTEN_STRING_TYPED_CONVERT") != "0" && (method_name != "to_i" || core_operator_untouched?(ctx[:mod], "String", "to_i"))
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_string_" + method_name + "_direct", nil, nil, temp)
    # w_string_to_i_direct returns a boxed Int that is a heap BigInt past
    # i64. :i64 here would authorize the next arithmetic to unbox it.
    if method_name == "to_i"
      return typed_value(:int, temp)
    return typed_value(:i64, temp)

  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && method_name == "size" && recv_type == :string
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "__w_string_byte_length_fast", nil, nil, temp)
    return typed_value(:raw_i64, temp)

  # byte_at counts bytes, unlike the code-point subscript. Keep the
  # boxed nil result for out-of-range accesses. A reopened method or
  # non-machine argument still uses the original dispatch path.
  if recv_node != nil && node.block == nil && method_name == "byte_at" && recv_type == :string && node.args.size() == 1 && core_operator_untouched?(ctx[:mod], "String", "byte_at")
    index_type = infer_type(node.args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    if index_type in (:i64 :raw_i64 :raw_int :i32 :u32 :i16 :u16 :i8 :u8)
      receiver_reg = ensure_i64_value(wfn, lower_expression(ctx, recv_node))
      index_raw = ensure_raw_machine_int(wfn, lower_expression(ctx, node.args[0]), :i64, index_type)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, index_raw], nil, nil, "w_string_byte_at_raw", nil, nil, temp)
      return typed_value(:i64, temp)

  # String byte subscript with an integer-like index: pass the index as raw
  # i64 and skip the method IC plus boxed argument scratch. The emitted helper
  # selects SSO-5 bytes with a memory(none) register-only leaf, then retains
  # slab/heap/rope, negative-index, and out-of-range semantics through the
  # runtime fallback.
  if recv_node != nil && node.block == nil && method_name == "\[]" && recv_type == :string && node.args.size() == 1
    index_type = infer_type(node.args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    index_machine = is_integer_like_type(index_type) && !(index_type in (:u64 :raw_u64))
    if index_machine
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      index_raw = ensure_raw_machine_int(wfn, lower_expression(ctx, node.args[0]), :i64, index_type)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, index_raw], nil, nil, "__w_string_idx_fast", nil, nil, temp)
      return typed_value(:i64, temp)

  # Two-argument String#slice is a literal wrapper over
  # w_string_slice_raw. When both indices are statically machine integers,
  # pass them raw and skip the method IC plus args scratch array. Keep the
  # generic route for unknown/BigInt arguments so its existing validation is
  # unchanged.
  if recv_node != nil && node.block == nil && method_name == "slice" && recv_type == :string && node.args.size() == 2
    start_type = infer_type(node.args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    len_type = infer_type(node.args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    start_machine = is_integer_like_type(start_type) && !(start_type in (:u64 :raw_u64))
    len_machine = is_integer_like_type(len_type) && !(len_type in (:u64 :raw_u64))
    if start_machine && len_machine
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      start_raw = ensure_raw_machine_int(wfn, lower_expression(ctx, node.args[0]), :i64, start_type)
      len_raw = ensure_raw_machine_int(wfn, lower_expression(ctx, node.args[1]), :i64, len_type)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, start_raw, len_raw], nil, nil, "w_string_slice_raw", nil, nil, temp)
      return typed_value(:string, temp)

  # Hash subscripts and core primitives: a :hash-typed receiver (or `self`
  # inside a Hash instance method) reaches w_hash_get / w_hash_set /
  # w_hash_has_key / w_hash_keys / w_hash_values / w_hash_delete directly.
  # The IC handlers are literal one-line wrappers over the same functions,
  # so missing-key nil, default values, and insertion order are identical —
  # the dispatch-key probe and the args-array trampoline were the entire cost.
  if (recv_type == :hash || (ast_kind(recv_node) == :self_ref && ctx[:class_name] == "Hash" && !ctx[:is_class_method])) && node.block == nil
    if method_name == "\[]" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      key_val = lower_expression(ctx, node.args[0])
      key_reg = ensure_i64_value(wfn, key_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, key_reg], nil, nil, "w_hash_get", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "\[]=" && node.args.size() == 2
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      key_val = lower_expression(ctx, node.args[0])
      key_reg = ensure_i64_value(wfn, key_val)
      val_val = lower_expression(ctx, node.args[1])
      val_reg = ensure_i64_value(wfn, val_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, key_reg, val_reg], nil, nil, "w_hash_set", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name in ("has_key?" "key?") && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      key_val = lower_expression(ctx, node.args[0])
      key_reg = ensure_i64_value(wfn, key_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, key_reg], nil, nil, "w_hash_has_key", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "keys" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_hash_keys", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "values" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_hash_values", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "delete" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      key_val = lower_expression(ctx, node.args[0])
      key_reg = ensure_i64_value(wfn, key_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, key_reg], nil, nil, "w_hash_delete", nil, nil, temp)
      return typed_value(:i64, temp)

  # Direct builtins for StringBuffer operations when receiver type is known.
  if recv_type == :string_buffer
    if method_name in ("clear" "size") && node.block == nil && node.args.size() == 0 && core_operator_untouched?(ctx[:mod], "StringBuffer", method_name)
      buf_reg = ensure_i64_value(wfn, lower_expression(ctx, recv_node))
      buf_result = next_temp(wfn)
      buf_entry = method_name == "clear" ? "w_strbuf_clear" : "w_strbuf_size"
      emit_wire_call_direct_i64(wfn, nil, [buf_reg], nil, nil, buf_entry, nil, nil, buf_result)
      return typed_value(:i64, buf_result)

    if method_name in ("append" "<<" "<</1") && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      arg_type = infer_type(node.args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      arg_val = lower_expression(ctx, node.args[0])
      arg_reg = ensure_i64_value(wfn, arg_val)
      if arg_type != :string
        string_temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [arg_reg], nil, nil, "w_to_s", nil, nil, string_temp)
        arg_reg = string_temp
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, arg_reg], nil, nil, "w_strbuf_append", nil, nil, temp)
      return typed_value(:i64, temp)

    if method_name == "to_s" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_strbuf_to_s", nil, nil, temp)
      return typed_value(:i64, temp)

  # Strings are represented as immutable WValues. Methods that are mutable in
  # the language update a simple variable receiver by rebinding it to the newly
  # constructed string and returning that value.
  if recv_type == :string && recv_node != nil && ast_kind(recv_node) == :var
    if method_name in ("concat" "append" "<<" "<</1") && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      arg_val = lower_expression(ctx, node.args[0])
      arg_reg = ensure_i64_value(wfn, arg_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, arg_reg], nil, nil, "w_str_append", nil, nil, temp)
      return rebind_local_i64(ctx, recv_node.name, temp, :string)

    if method_name == "prepend" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      arg_val = lower_expression(ctx, node.args[0])
      arg_reg = ensure_i64_value(wfn, arg_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [arg_reg, receiver_reg], nil, nil, "w_str_concat", nil, nil, temp)
      return rebind_local_i64(ctx, recv_node.name, temp, :string)

  :not_lowered

# Searching in strings.
-> lower_string_search_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # Direct builtins for string operations — bypass method dispatch
  if recv_type == :string
    if method_name == "index" && node.args.size() >= 1 && node.args.size() <= 2
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      needle_val = lower_expression(ctx, node.args[0])
      needle_reg = ensure_i64_value(wfn, needle_val)
      if node.args.size() == 2
        offset_val = lower_expression(ctx, node.args[1])
        offset_reg = ensure_i64_value(wfn, offset_val)
      else
        offset_reg = w_nil.to_s()
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, needle_reg, offset_reg], nil, nil, "w_string_index", nil, nil, temp)
      return typed_value(:i64, temp)

    if method_name == "rindex" && node.args.size() >= 1 && node.args.size() <= 2
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      needle_val = lower_expression(ctx, node.args[0])
      needle_reg = ensure_i64_value(wfn, needle_val)
      if node.args.size() == 2
        offset_val = lower_expression(ctx, node.args[1])
        offset_reg = ensure_i64_value(wfn, offset_val)
      else
        offset_reg = w_nil.to_s()
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, needle_reg, offset_reg], nil, nil, "w_string_rindex", nil, nil, temp)
      return typed_value(:i64, temp)

    if method_name == "repeat" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      count_val = lower_expression(ctx, node.args[0])
      count_reg = ensure_i64_value(wfn, count_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, count_reg], nil, nil, "w_string_repeat", nil, nil, temp)
      return typed_value(:i64, temp)

    if method_name == "count" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      needle_val = lower_expression(ctx, node.args[0])
      needle_reg = ensure_i64_value(wfn, needle_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, needle_reg], nil, nil, "w_string_count", nil, nil, temp)
      return typed_value(:i64, temp)

  :not_lowered
