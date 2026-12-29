# Lowering / receiver_arrays — element access and methods of array receivers.
#
# Part of lower_method_call (method_call.w), which tries these families in a
# fixed order. Each returns the lowered value, or :not_lowered when the call is
# not one of its own. nil is a value here. The order matters: a guard may rely
# on an earlier one having refused.
#
# The flat namespace of the workers resolves the calls back to lower_method_call
# (see calls.w). This file deliberately has no `use` directives — see
# pass_registry.w.

# A raw f64/f32 stored into an integer typed array. The interpreter and the
# boxed store path raise "expected int, got double"; the inline store wrote the
# float's IEEE bits instead (100.0 into a u8[] slot read back 0). Box the float
# and take the same checked unbox the boxed path uses, so this store raises too.
-> checked_int_store_of_raw_float(wfn, tv, recv_type)
  machine_type = recv_type == :typed_array_u64 ? :u64 : :i64
  ensure_raw_machine_int(wfn, typed_value(:i64, ensure_i64_value(wfn, tv)), machine_type, nil)

# Non-release builds check every inline typed-array element access against
# the array's live size and raise IndexError with the index and size; release
# builds keep the unchecked load/store. Indices the compiler proves in range
# (typed-array iteration) skip the check.
-> emit_typed_array_bounds_check(ctx, arr_reg, idx_reg, idx_raw, recv_node = nil, idx_node = nil)
  if ctx[:mod][:bounds_checks] != true
    return nil
  if typed_index_proven?(ctx, recv_node, idx_node)
    return nil
  wfn = ctx[:func]
  t = next_temp(wfn)
  helper = idx_raw == true ? "__w_ta_bounds_check" : "__w_ta_bounds_check_boxed"
  emit_wire_call_direct_i64(wfn, nil, [arr_reg, idx_reg], nil, nil, helper, nil, nil, t)
  nil

# An index the compiler generated for typed-array iteration (`arr.each`,
# `each_with_index`, `map`, ...) runs over 0...arr.size of an array the loop
# body cannot resize, so its subscript needs no check.
-> typed_index_proven?(ctx, recv_node, idx_node)
  proven = ctx[:proven_indices]
  if proven == nil || recv_node == nil || idx_node == nil
    return false
  if !is_ast_node?(recv_node) || !is_ast_node?(idx_node) || ast_kind(recv_node) != :var || ast_kind(idx_node) != :var
    return false
  owners = proven[idx_node.name]
  owners != nil && owners[recv_node.name] == true

# Arrays of values and of bits, and `self` inside the array classes.
-> lower_array_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # Inside an array-tier class method, `self` is known even when its concrete
  # element type is only available at runtime. Route storage primitives
  # directly through the tier's dynamic decoder; assigning the broad `:array`
  # type here would be unsound because `array_get_inline` assumes w64 slots.
  if ast_kind(recv_node) == :self_ref && ctx[:class_name] in ("Array" "BigArray" "SmallArray")
    size_helper = "w_array_size"
    idx_helper = "w_array_idx"
    if ctx[:class_name] == "BigArray"
      size_helper = "w_big_array_size"
      idx_helper = "w_big_array_idx"
    elsif ctx[:class_name] == "SmallArray"
      size_helper = "w_small_array_size"
      idx_helper = "w_small_array_idx"
    if method_name == "size" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, size_helper, nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "\[]" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])
      # A raw machine-int index (promoted loop var) skips the w_int box +
      # w_as_int unbox pair via the raw-index runtime twin — the dominant
      # per-element cost of core/array.w method loops.
      if idx_helper == "w_array_idx" && idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_raw = ensure_raw_int(wfn, idx_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_raw], nil, nil, "__w_array_idx_i64_fast", nil, nil, temp)
        return typed_value(:i64, temp)
      idx_reg = ensure_i64_value(wfn, idx_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg], nil, nil, idx_helper, nil, nil, temp)
      return typed_value(:i64, temp)

    # `self[i] = v` inside an Array class body. Without this it fell through
    # to generic method dispatch (w_method_call_cached), the tax that made a
    # source-level delete_at shift-loop lose to the C handler. Direct-call
    # w_array_set, or its raw-index twin when the index is a promoted machine
    # int. Big/Small tiers keep their existing dispatch (no raw twin yet).
    if method_name == "\[]=" && node.args.size() == 2 && idx_helper == "w_array_idx"
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])
      val_expr = lower_expression(ctx, node.args[1])
      val_reg = ensure_i64_value(wfn, val_expr)
      if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_raw = ensure_raw_int(wfn, idx_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_raw, val_reg], nil, nil, "__w_array_set_i64_fast", nil, nil, temp)
        return typed_value(:i64, temp)
      idx_reg = ensure_i64_value(wfn, idx_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg, val_reg], nil, nil, "w_array_set", nil, nil, temp)
      return typed_value(:i64, temp)

  # Direct builtins for array operations — only when receiver is known to be an array
  if recv_type == :array
    # A known Array can duplicate directly. Other receivers still resolve
    # dup through their own class, including hashes and SmallArray.
    if method_name == "dup" && node.args.size() == 0 && node.block == nil
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      ctx[:mod][:ccall_fns]["w_array_dup_cow"] = 1
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_array_dup_cow", nil, nil, temp)
      return typed_value(:i64, temp)

    if method_name == "push" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      arg_val = lower_expression(ctx, node.args[0])
      arg_reg = ensure_i64_value(wfn, arg_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, arg_reg], nil, nil, "w_array_push", nil, nil, temp)
      return typed_value(:i64, temp)

    if method_name == "pop" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_array_pop", nil, nil, temp)
      return typed_value(:i64, temp)

    if method_name == "shift" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_array_shift", nil, nil, temp)
      return typed_value(:i64, temp)

    if method_name == "cap" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_ta_cap_raw(wfn, temp, receiver_reg)
      return typed_value(:raw_i64, temp)

    # `.size` on a statically-proven :array receiver is an inline header
    # load (:array_size_raw), not a runtime call. The call form defeated
    # LICM in `while i < a.size` loops that store to a's ELEMENTS in the
    # body — a call may read anything, so the size reloaded every iteration
    # and the loop couldn't vectorize (measured 11.7x on fill loops). The
    # warray_header TBAA tag is what keeps this sound: element stores carry
    # warray_data (disjoint), while push/realloc are calls, which remain
    # full barriers the load will never be hoisted across. :array (unlike
    # typed_array_*) can carry AST body-ref packed boxes at runtime, so the
    # op inlines w_array_size's body check too (see emitter :array_size_raw).
    if recv_type == :array && method_name == "size" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_array_size_raw(wfn, temp, receiver_reg)
      return typed_value(:raw_i64, temp)


    if method_name == "\[]" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])
      cs_id = nil
      if node.line != nil
        cs_id = next_call_site_id(ctx[:mod])
      # Raw machine-int index: same negative-wrap/nil-on-OOB semantics via
      # the raw twin, minus the per-element box/unbox pair.
      if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_raw = ensure_raw_int(wfn, idx_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_raw], nil, cs_id, "__w_array_get_i64_fast", node.col, node.line, temp)
        return typed_value(:i64, temp)
      idx_reg = ensure_i64_value(wfn, idx_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg], nil, cs_id, "w_array_get", node.col, node.line, temp)
      return typed_value(:i64, temp)

    if method_name == "\[]=" && node.args.size() == 2
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])
      # Raw machine-int index: store via the inline set fast path (store-side
      # twin of the raw `[]` get at the top of this method). Cold path re-boxes
      # + calls the body-safe w_array_set, so semantics are identical.
      if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_raw = ensure_raw_int(wfn, idx_val)
        val_expr = lower_expression(ctx, node.args[1])
        val_reg = ensure_i64_value(wfn, val_expr)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_raw, val_reg], nil, nil, "__w_array_set_i64_fast", nil, nil, temp)
        return typed_value(:i64, temp)
      idx_reg = ensure_i64_value(wfn, idx_val)
      val_expr = lower_expression(ctx, node.args[1])
      val_reg = ensure_i64_value(wfn, val_expr)
      temp = next_temp(wfn)
      cs_id = nil
      if node.line != nil
        cs_id = next_call_site_id(ctx[:mod])
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg, val_reg], nil, cs_id, "w_array_set", node.col, node.line, temp)
      return typed_value(:i64, temp)

  # Direct builtins for bool array operations — inline bit manipulation.
  # Both :bool_array (BoolArray class) and :typed_array_bool (u1[] from a
  # typed `- data` field or `u1[N]` constructor) hit the same ebits=1
  # WArray layout, so the same inline ops apply.
  if recv_type == :bool_array || recv_type == :typed_array_bool
    if method_name == "\[]" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      # ensure_raw_int passes through `:raw_int` values (e.g. `num >> 1`)
      # without the round-trip through w_int + nanunbox that the prior
      # ensure_i64_value + nanunbox_int_emit pair forced.
      idx_val = lower_expression(ctx, node.args[0])
      idx_raw = ensure_raw_int(wfn, idx_val)
      temp = next_temp(wfn)
      # `as_i1: true` keeps the inline-op output as a raw bit (icmp ne).
      # Returning :i1 lets `if`/`while`/`!` consumers branch on it
      # directly; ensure_i64_value re-boxes via nanbox_bool when a
      # caller (e.g. assignment, hash insert) wants W_TRUE/W_FALSE.
      emit_wire_bool_array_get_inline(wfn, receiver_reg, true, idx_raw, temp)
      return typed_value(:i1, temp)

    if method_name == "\[]=" && node.args.size() == 2
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])
      idx_raw = ensure_raw_int(wfn, idx_val)
      # Translate int 0/1 to false/true at compile time for bool[] set
      val_node = node.args[1]
      if ast_kind(val_node) == :int && val_node.value == 0
        val_reg = w_false.to_s()
      elsif ast_kind(val_node) == :int && val_node.value == 1
        val_reg = w_true.to_s()
      else
        val_expr = lower_expression(ctx, val_node)
        val_reg = ensure_i64_value(wfn, val_expr)
      temp = next_temp(wfn)
      emit_frozen_check(ctx, receiver_reg, recv_node, node)
      emit_wire_bool_array_set_inline(wfn, receiver_reg, idx_raw, temp, val_reg)
      return typed_value(:i64, temp)

    if method_name == "size" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_bool_array_size", nil, nil, temp)
      return typed_value(:i64, temp)

  :not_lowered

# BigArray and SmallArray, whose layouts differ from Array's, and sorting.
-> lower_packed_array_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # BigArray direct ops. BigArray has the same packed element semantics as
  # WArray, but a different C layout (i64 start/size/cap, slots at offset 32).
  # Keeping these before monomorphization lets the typed-array `each`
  # rewrite turn `big[i]` into a direct load instead of a cached dispatch.
  if is_big_array_type?(recv_type)
    elem_type = small_array_to_typed_array_type(recv_type)
    if method_name == "size" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_big_array_size", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "\[]" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])

      # Keep signed/unhandled payloads on the direct runtime idx helper:
      # it preserves today's BigArray boxing semantics while still avoiding
      # cached method dispatch. Unsigned integer, float, and w64 loads are raw.
      inline_raw_get = elem_type in (:typed_array_u4 :typed_array_u8 :typed_array_u16 :typed_array_u32 :typed_array_u64 :typed_array_f32 :typed_array_f64 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2 :typed_array_w64)
      if !inline_raw_get
        idx_reg = ensure_i64_value(wfn, idx_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg], nil, nil, "w_big_array_idx", nil, nil, temp)
        return typed_value(:i64, temp)

      elem_bits = typed_array_element_bits(elem_type)
      idx_raw = false
      if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_reg = idx_val[:value]
        idx_raw = true
      else
        idx_reg = ensure_i64_value(wfn, idx_val)
      scratch = []
      si = 0
      while si < 8
        scratch.push(next_temp(wfn))
        si += 1
      temp = next_temp(wfn)
      emit_wire_big_array_get_inline(wfn, receiver_reg, elem_bits, idx_reg, idx_raw, scratch, false, temp)
      if elem_type in (:typed_array_f32 :typed_array_f64 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
        return raw_float_from_bits_i64(wfn, temp, elem_type, ctx)
      if elem_type == :typed_array_w64
        return typed_value(:i64, temp)
      return typed_value(:raw_int, temp)
    if method_name == "\[]=" && node.args.size() == 2
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])
      idx_reg = ensure_i64_value(wfn, idx_val)
      val_expr = lower_expression(ctx, node.args[1])
      val_reg = ensure_i64_value(wfn, val_expr)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg, val_reg], nil, nil, "w_big_array_idxset", nil, nil, temp)
      return typed_value(:i64, temp)

  # SmallArray inline ops. Layout differs from WArray:
  # slots are inline at offset 2 (no separate ptr load), no `start`
  # (size==cap, no shift), no negative-index normalization at this
  # level. The GEP index is a full i64 — narrowing to i8 wraps any
  # index 128..255 to a negative offset (see emitter small_array_*).
  if is_small_array_type?(recv_type)
    elem_bits = typed_array_element_bits(small_array_to_typed_array_type(recv_type))
    elem_signed = typed_array_signed?(small_array_to_typed_array_type(recv_type))
    # Headerless stack SmallArray? A var whose defining `buf = i32[N]` assign
    # recorded N in wfn[:sa_size] (see lower_assign_expr). Its binding is the RAW
    # alloca pointer (no header, no box), so element access uses the raw ptr
    # directly (headerless: true) and .size/.length/.cap fold to the constant N.
    sa_hl = false
    sa_n = nil
    sa_ptr = nil
    if is_ast_node?(recv_node) && ast_kind(recv_node) == :var && wfn[:sa_size] != nil
      sa_nm = ast_get(recv_node, :name)
      sa_n = wfn[:sa_size][sa_nm]
      if sa_n != nil
        sa_hl = true
        sa_ptr = wfn[:sa_ptr][sa_nm]
    if method_name == "size" && node.args.size() == 0
      if sa_hl
        return nanbox_int_emit(wfn, sa_n.to_s())
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_small_array_size", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "cap" && node.args.size() == 0
      if sa_hl
        return nanbox_int_emit(wfn, sa_n.to_s())
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_small_array_size", nil, nil, temp)
      return typed_value(:i64, temp)
    # `length` is an escape-safe receiver method, so a headerless var can reach
    # it. It has no boxed inline handler (boxed small arrays dispatch through
    # SmallArray#length), so only intercept the headerless case → constant N;
    # boxed arrays fall through to generic dispatch unchanged.
    if method_name == "length" && node.args.size() == 0 && sa_hl
      return nanbox_int_emit(wfn, sa_n.to_s())
    # empty? is handled inline so specialization
    # doesn't try to monomorphize Enumerable's `each -> return false : true`
    # body (which would surface SmallArray-context bugs in `$size`
    # lowering). The fast path is a tiny size==0 compare.
    if method_name == "empty?" && node.args.size() == 0
      if sa_hl
        empty_v = w_false.to_s()
        if sa_n == 0
          empty_v = w_true.to_s()
        return typed_value(:i64, empty_v)
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      size_temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_small_array_size", nil, nil, size_temp)
      raw_shl = next_temp(wfn)
      raw_size = next_temp(wfn)
      emit_wire_nanunbox_int(wfn, size_temp, raw_size, raw_shl)
      cmp = next_temp(wfn)
      emit_wire_icmp_i64(wfn, raw_size, "eq", "0", cmp)
      temp = next_temp(wfn)
      emit_wire_select_i64(wfn, cmp, w_false.to_s(), temp, w_true.to_s())
      return typed_value(:i64, temp)
    if method_name == "\[]" && node.args.size() == 1
      # Heap-backed SmallArrays use the checked runtime helper. Besides matching
      # the interpreter for negative and out-of-range indices, this keeps an OOB
      # read representable as nil; the raw inline result has no nil sentinel.
      if !sa_hl
        receiver_val = lower_expression(ctx, recv_node)
        receiver_reg = ensure_i64_value(wfn, receiver_val)
        idx_val = lower_expression(ctx, node.args[0])
        idx_reg = ensure_i64_value(wfn, idx_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg], nil, nil, "w_small_array_get", nil, nil, temp)
        return typed_value(:i64, temp)

      # Headerless: the raw alloca ptr comes straight from wfn[:sa_ptr] (the var
      # is NOT in ctx[:bindings], so don't lower it as a bare var).
      receiver_reg = sa_ptr
      idx_val = lower_expression(ctx, node.args[0])
      idx_raw = false
      if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_reg = idx_val[:value]
        idx_raw = true
      else
        idx_reg = ensure_i64_value(wfn, idx_val)
      scratch = []
      si = 0
      while si < 6
        scratch.push(next_temp(wfn))
        si += 1
      temp = next_temp(wfn)
      emit_wire_small_array_get_inline(wfn, receiver_reg, elem_bits, sa_hl, idx_reg, idx_raw, scratch, elem_signed, temp)
      elem_type = small_array_to_typed_array_type(recv_type)
      if elem_type in (:typed_array_f32 :typed_array_f64 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
        return raw_float_from_bits_i64(wfn, temp, elem_type, ctx)
      # A 64-bit SmallArray element cannot use the generic :raw_int path:
      # ensure_i64_value nanboxes :raw_int by masking it to the signed i48
      # payload, corrupting wide i64/u64 values.  Preserve the element's
      # machine signedness so boxing uses __w_int_fast / w_u64, exactly as the
      # regular typed-array load below does.  w64 slots already contain a
      # fully tagged WValue and must not be boxed at all.
      if elem_type == :typed_array_w64
        return typed_value(:i64, temp)
      if elem_type == :typed_array_i64
        return typed_value(:raw_i64, temp)
      if elem_type == :typed_array_u64
        return typed_value(:raw_u64, temp)
      return typed_value(:raw_int, temp)
    if method_name == "\[]=" && node.args.size() == 2
      # As with reads, preserve public SmallArray bounds and negative-index
      # semantics for heap-backed values. Hot stack-promoted buffers retain the
      # raw inline path below.
      if !sa_hl
        receiver_val = lower_expression(ctx, recv_node)
        receiver_reg = ensure_i64_value(wfn, receiver_val)
        idx_val = lower_expression(ctx, node.args[0])
        idx_reg = ensure_i64_value(wfn, idx_val)
        val_expr = lower_expression(ctx, node.args[1])
        val_reg = ensure_i64_value(wfn, val_expr)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg, val_reg], nil, nil, "w_small_array_set", nil, nil, temp)
        return typed_value(:i64, temp)

      receiver_reg = sa_ptr
      idx_val = lower_expression(ctx, node.args[0])
      idx_raw = false
      if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_reg = idx_val[:value]
        idx_raw = true
      else
        idx_reg = ensure_i64_value(wfn, idx_val)
      val_expr = lower_expression(ctx, node.args[1])
      elem_type = small_array_to_typed_array_type(recv_type)
      if elem_type in (:typed_array_f32 :typed_array_f64 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
        val_reg = raw_float_bits_i64(wfn, val_expr, elem_type, ctx)
      elsif val_expr[:type] in (:raw_int :raw_i64 :raw_u64)
        val_reg = val_expr[:value]
      elsif val_expr[:type] in (:int :i64) && elem_type != :typed_array_w64
        # Boxed Integer / WValue into a raw small-array integer slot: convert at
        # the store boundary. A tag shift is unsound because values outside i48
        # are heap BigInts whose pointer bits would be written raw. Mirrors the
        # typed_array_set_inline path.
        store_machine_type = :i64
        if elem_type == :typed_array_u64
          store_machine_type = :u64
        val_reg = ensure_raw_machine_int(wfn, val_expr, store_machine_type, nil)
      elsif val_expr[:type] in (:raw_f32 :raw_f64) && int_element_typed_array?(elem_type)
        val_reg = checked_int_store_of_raw_float(wfn, val_expr, elem_type)
      else
        val_reg = ensure_i64_value(wfn, val_expr)
      scratch = []
      si = 0
      while si < 6
        scratch.push(next_temp(wfn))
        si += 1
      temp = next_temp(wfn)
      emit_wire_small_array_set_inline(wfn, receiver_reg, elem_bits, sa_hl, idx_reg, idx_raw, scratch, elem_signed, temp, val_reg)
      # []= evaluates to its RHS. Preserve the RHS representation instead of
      # relabeling the raw slot-store result as a boxed WValue; callers can box
      # it at an actual value boundary, while statement position stays free.
      return val_expr

  if (recv_type == :array || is_typed_array_type?(recv_type)) && method_name in ("sort" "stable_sort") && node.block == nil && node.args.size() == 0 && core_operator_untouched?(ctx[:mod], "Array", method_name)
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    temp = next_temp(wfn)
    fn_name = method_name == "sort" ? "w_array_sort" : "w_array_stable_sort"
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, fn_name, nil, nil, temp)
    return typed_value(:i64, temp)

  :not_lowered

# Typed arrays.
-> lower_typed_array_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # Direct builtins for typed arrays (integer widths plus runtime-backed floats)
  if is_typed_array_type?(recv_type)
    elem_bits = typed_array_element_bits(recv_type)
    elem_signed = typed_array_signed?(recv_type)
    if method_name == "push" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      arg_val = lower_expression(ctx, node.args[0])
      arg_reg = ensure_i64_value(wfn, arg_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, arg_reg], nil, nil, "w_array_push", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "shift" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_array_shift", nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "pop" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_array_pop", nil, nil, temp)
      return typed_value(:i64, temp)
    # Inline TBAA'd header load, not a call — see the :array `.size` comment
    # above (11.7x on `while i < a.size` fill loops; LICM + vectorization).
    if method_name == "size" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_ta_size_raw(wfn, temp, receiver_reg)
      return typed_value(:raw_i64, temp)
    if method_name in ("min" "max" "sum") && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      suffix = typed_array_kernel_suffix(recv_type)
      fn_name = "w_array_" + method_name + "_" + suffix
      if method_name == "sum" && suffix == "float" && ctx[:mod][:fast_mode] == true
        fn_name = "w_array_fastsum_float"
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, fn_name, nil, nil, temp)
      return typed_value(:i64, temp)
    if recv_type in (:typed_array_f32 :typed_array_f64 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2) && method_name in ("fastsum" "sumsq") && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      fn_name = method_name == "fastsum" ? "w_array_fastsum_float" : "w_array_sumsq_float"
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, fn_name, nil, nil, temp)
      return typed_value(:i64, temp)
    if recv_type in (:typed_array_i8 :typed_array_u8) && method_name == "dot" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      arg_val = lower_expression(ctx, node.args[0])
      arg_reg = ensure_i64_value(wfn, arg_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, arg_reg], nil, nil, "w_array_dot_i8", nil, nil, temp)
      return typed_value(:i64, temp)
    if recv_type in (:typed_array_i8 :typed_array_u8) && method_name == "matvec_i8" && node.args.size() == 3
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      x_val = lower_expression(ctx, node.args[0])
      rows_val = lower_expression(ctx, node.args[1])
      cols_val = lower_expression(ctx, node.args[2])
      x_reg = ensure_i64_value(wfn, x_val)
      rows_reg = ensure_i64_value(wfn, rows_val)
      cols_reg = ensure_i64_value(wfn, cols_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, x_reg, rows_reg, cols_reg], nil, nil, "w_array_matvec_i8", nil, nil, temp)
      return typed_value(:i64, temp)
    if recv_type in (:typed_array_i8 :typed_array_u8) && method_name == "matmul_i8" && node.args.size() == 4
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      rhs_val = lower_expression(ctx, node.args[0])
      m_val = lower_expression(ctx, node.args[1])
      k_val = lower_expression(ctx, node.args[2])
      n_val = lower_expression(ctx, node.args[3])
      rhs_reg = ensure_i64_value(wfn, rhs_val)
      m_reg = ensure_i64_value(wfn, m_val)
      k_reg = ensure_i64_value(wfn, k_val)
      n_reg = ensure_i64_value(wfn, n_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, rhs_reg, m_reg, k_reg, n_reg], nil, nil, "w_array_matmul_i8", nil, nil, temp)
      return typed_value(:i64, temp)
    if recv_type in (:typed_array_f32 :typed_array_f64 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2) && method_name in ("dot" "cross" "scale" "scale!") && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      arg_val = lower_expression(ctx, node.args[0])
      arg_reg = ensure_i64_value(wfn, arg_val)
      temp = next_temp(wfn)
      fn_name = "w_array_dot_float"
      if method_name == "cross"
        fn_name = "w_array_cross_float"
      elsif method_name == "scale"
        fn_name = "w_array_scale_float"
      elsif method_name == "scale!"
        fn_name = "w_array_scale_float_bang"
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg, arg_reg], nil, nil, fn_name, nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name in ("cos" "sin" "sqrt" "exp" "log" "tan") && node.args.size() == 0
      # f64 receivers fuse into a single raw loop with a scalar libm call
      # per element (vectorizable); other dtypes keep the kernel.
      fused = try_fuse_elementwise(ctx, node)
      if fused != nil
        return fused
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      suffix = typed_array_kernel_suffix(recv_type)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_array_" + method_name + "_" + suffix, nil, nil, temp)
      return typed_value(:i64, temp)
    if method_name == "\[]" && node.args.size() == 1
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])
      # Pass raw index directly when available (skip box/unbox roundtrip)
      idx_raw = false
      if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_reg = idx_val[:value]
        idx_raw = true
      else
        idx_reg = ensure_i64_value(wfn, idx_val)
      scratch = []
      si = 0
      while si < 10
        scratch.push(next_temp(wfn))
        si += 1
      temp = next_temp(wfn)
      emit_typed_array_bounds_check(ctx, receiver_reg, idx_reg, idx_raw, recv_node, node.args[0])
      emit_wire_typed_array_get_inline(wfn, receiver_reg, elem_bits, idx_reg, idx_raw, scratch, elem_signed, temp)
      stamp_alias_scope(ctx, wfn, recv_node)
      if recv_type in (:typed_array_f32 :typed_array_f64 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
        return raw_float_from_bits_i64(wfn, temp, recv_type, ctx)
      # w64 arrays store raw WValue bits. The loaded i64 IS a fully-tagged
      # WValue; return it as :i64 (WValue) so downstream method dispatch,
      # string ops, nil checks, etc. treat it polymorphically — not as a
      # raw int that would get nanbox_int'd and corrupted.
      if recv_type == :typed_array_w64
        return typed_value(:i64, temp)
      if recv_type == :typed_array_i64
        return typed_value(:raw_i64, temp)
      if recv_type == :typed_array_u64
        return typed_value(:raw_u64, temp)
      return typed_value(:raw_int, temp)
    # Compound-op fast path: `arr[i] = arr[i] OP X` collapses to a single
    # pointer-chain + load + op + store. Skips the round-trip pointer
    # materialization that emitting separate get + set inline ops would
    # produce. Restricted to integer-typed arrays (not w64 / float — the
    # bit-level ops would corrupt boxed payloads or float reps).
    if method_name == "\[]=" && node.args.size() == 2 && recv_type in (:typed_array_u8 :typed_array_i8 :typed_array_u16 :typed_array_i16 :typed_array_u32 :typed_array_i32 :typed_array_u64 :typed_array_i64) && elem_bits in (8 16 32 64)
      val_node = node.args[1]
      fused_op = nil
      fused_rhs_node = nil
      if val_node != nil && is_ast_node?(val_node) && ast_kind(val_node) == :binary_op && val_node.op in (:PLUS :MINUS :STAR :PIPE :AMPERSAND :CARET :LSHIFT :RSHIFT)
        left = val_node.left
        right = val_node.right
        if left != nil && is_ast_node?(left) && ast_kind(left) == :call && left.name == "[]" && left.args != nil && left.args.size() == 1 && ast_equiv?(left.receiver, recv_node) && ast_equiv?(left.args[0], node.args[0])
          fused_op = val_node.op
          fused_rhs_node = right
        elsif right != nil && is_ast_node?(right) && ast_kind(right) == :call && right.name == "[]" && right.args != nil && right.args.size() == 1 && val_node.op in (:PLUS :STAR :PIPE :AMPERSAND :CARET) && ast_equiv?(right.receiver, recv_node) && ast_equiv?(right.args[0], node.args[0])
          # Commutative ops: `arr[i] = X | arr[i]` is the same fused form.
          fused_op = val_node.op
          fused_rhs_node = left
      # A float operand makes the value a float, not an integer op: leave it
      # to the plain store, which raises on it like the interpreter does.
      if fused_op != nil && is_machine_float_type(infer_type(fused_rhs_node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))
        fused_op = nil
      if fused_op != nil
        receiver_val = lower_expression(ctx, recv_node)
        receiver_reg = ensure_i64_value(wfn, receiver_val)
        idx_val = lower_expression(ctx, node.args[0])
        idx_raw = false
        if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
          idx_reg = idx_val[:value]
          idx_raw = true
        else
          idx_reg = ensure_i64_value(wfn, idx_val)
        rhs_tv = lower_expression(ctx, fused_rhs_node)
        if rhs_tv[:type] in (:raw_int :raw_i64 :raw_u64)
          rhs_reg = rhs_tv[:value]
        elsif rhs_tv[:type] in (:int :i64)
          # A generic WValue may be a heap BigInt once its magnitude exceeds
          # the immediate i48 payload. Shifting its tag bits is only valid for
          # a known immediate integer; use the numeric boundary here so a
          # boxed RHS contributes its value, not heap-pointer bits.
          rhs_machine_type = :i64
          if recv_type == :typed_array_u64
            rhs_machine_type = :u64
          rhs_reg = ensure_raw_machine_int(wfn,rhs_tv,rhs_machine_type,nil)
        elsif rhs_tv[:type] in (:raw_f64 :raw_f32)
          # A float operand that inference did not type (see above): never
          # combine its bits into the slot.
          rhs_reg = checked_int_store_of_raw_float(wfn, rhs_tv, recv_type)
        else
          rhs_reg = ensure_i64_value(wfn, rhs_tv)
        scratch = []
        si = 0
        while si < 10
          scratch.push(next_temp(wfn))
          si += 1
        temp = next_temp(wfn)
        emit_typed_array_bounds_check(ctx, receiver_reg, idx_reg, idx_raw, recv_node, node.args[0])
        emit_frozen_check(ctx, receiver_reg, recv_node, node)
        emit_wire_typed_array_compound_op_inline(wfn, receiver_reg, elem_bits, fused_op, idx_reg, idx_raw, scratch, elem_signed, temp, rhs_reg)
        stamp_alias_scope(ctx, wfn, recv_node)
        # The fused emitter returns an unboxed integer, just like an inline
        # typed-array read. Labeling it as a WValue makes an enclosing type
        # assertion unbox raw bits and corrupts returned assignment values.
        if recv_type == :typed_array_u64
          return typed_value(:raw_u64, temp)
        return typed_value(:raw_i64, temp)

    if method_name == "\[]=" && node.args.size() == 2
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      idx_val = lower_expression(ctx, node.args[0])
      idx_raw = false
      if idx_val[:type] in (:raw_int :raw_i64 :raw_u64)
        idx_reg = idx_val[:value]
        idx_raw = true
      else
        idx_reg = ensure_i64_value(wfn, idx_val)
      val_expr = lower_expression(ctx, node.args[1])
      if recv_type in (:typed_array_f32 :typed_array_f64 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
        val_reg = raw_float_bits_i64(wfn, val_expr, recv_type, ctx)
      elsif recv_type == :typed_array_w64
        # w64 slots hold fully-tagged WValues (reads hand the loaded bits
        # straight back as :i64). A raw machine int stored verbatim would be
        # read back as a garbage-tagged box, so ENFORCE the contract: box
        # raw values at the store boundary (ensure_i64_value — inline nanbox
        # for i48-safe :raw_int, w_int/w_u64 bridges for full-width raws,
        # identity for already-boxed :i64). This is also what makes the
        # loop-versioned fast arm (:array retyped w64) store-exact.
        val_reg = ensure_i64_value(wfn, val_expr)
      elsif val_expr[:type] in (:raw_int :raw_i64 :raw_u64)
        # Raw machine ints pass through to the typed store directly.
        # `:raw_u64` was previously missing here, which made u64[] stores
        # round-trip through ensure_i64_value (NaN-boxing the integer),
        # so reading the slot back returned a tagged WValue instead of
        # the original bit pattern. Same fix as :raw_i64.
        val_reg = val_expr[:value]
      elsif val_expr[:type] in (:int :i64) && recv_type != :typed_array_w64
        # Polymorphic Integer (`:int`) or boxed WValue (`:i64` — a dynamic
        # function/method result or a plain boxed variable) going into a raw
        # typed-integer array: convert at the store boundary. A tag shift is
        # insufficient because integers outside i48 are heap BigInts; shifting
        # such a WValue writes pointer-derived garbage. `w64[]` is deliberately
        # excluded because its slots intentionally keep boxed WValue bits.
        store_machine_type = :i64
        if recv_type == :typed_array_u64
          store_machine_type = :u64
        val_reg = ensure_raw_machine_int(wfn,val_expr,store_machine_type,nil)
      elsif val_expr[:type] in (:raw_f32 :raw_f64) && int_element_typed_array?(recv_type)
        val_reg = checked_int_store_of_raw_float(wfn, val_expr, recv_type)
      else
        val_reg = ensure_i64_value(wfn, val_expr)
      # An explicit w64[] parameter and the versioned loop arm can
      # both receive a shared boxed array. Use the same store barrier
      # as Array after the usual typed bounds check.
      if recv_type == :typed_array_w64 && !(ast_kind(recv_node) == :var && ctx[:guarded_array_writer] == recv_node.name)
        emit_typed_array_bounds_check(ctx, receiver_reg, idx_reg, idx_raw, recv_node, node.args[0])
        target = idx_raw ? "__w_array_set_i64_fast" : "w_array_set"
        emit_wire_call_direct_i64(wfn, nil, [receiver_reg, idx_reg, val_reg], nil, nil, target, nil, nil, next_temp(wfn))
        return val_expr
      scratch = []
      si = 0
      while si < 10
        scratch.push(next_temp(wfn))
        si += 1
      temp = next_temp(wfn)
      emit_typed_array_bounds_check(ctx, receiver_reg, idx_reg, idx_raw, recv_node, node.args[0])
      emit_frozen_check(ctx, receiver_reg, recv_node, node)
      emit_wire_typed_array_set_inline(wfn, receiver_reg, elem_bits, idx_reg, idx_raw, scratch, elem_signed, temp, val_reg)
      stamp_alias_scope(ctx, wfn, recv_node)
      return val_expr

  :not_lowered

# A method specialized for the element type of its array receiver, and `recv[i] = v` with a
# machine integer.
-> lower_specialized_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  # Monomorphization. When the receiver has a known typed-array
  # variant AND there's a user-defined method on the corresponding source
  # class (Array / BigArray / SmallArray), specialize the method (clone +
  # re-lower with __self pre-typed) and emit a direct call to the variant.
  # No runtime method-dispatch tax inside the specialized body — self[i]
  # lowers via :typed_array_get_inline at the variant's ebits.
  #
  # Block-bearing calls (`arr.each -> (v) ...`) participate too: the block
  # is lowered as a closure with the parent context (so captures see the
  # specialized __self type), then appended as the trailing arg. The
  # specialized fn signature inherits the block param from its source AST,
  # so the runtime contract is identical to the generic dispatch path.
  if recv_type != nil && is_array_type?(recv_type)
    spec_class = source_class_for_array_type(recv_type)
    method_ast = nil
    call_arity = node.args.size()
    if spec_class != nil
      # Prefer the overload whose param count matches the call's argument
      # count (e.g. `sum` vs `sum(init)`); fall back to the bare-name entry.
      method_ast = ctx[:mod][:class_method_asts][spec_class + "." + method_name + "/" + call_arity.to_s()]
      if method_ast == nil
        method_ast = ctx[:mod][:class_method_asts][spec_class + "." + method_name]
    if method_ast != nil
      # Verify the block presence on the call matches the method's expectation.
      # A block parameter may also be supplied as the final positional closure
      # (`values.map(mapper)`); that is the form benchmark harnesses and higher-
      # order code use to reuse one closure without reallocating it per call.
      method_takes_block = method_lowering_analysis(method_ast)[:yield_block_name] != nil
      caller_has_block = call_has_ast_block?(node)
      positional_block_arg = false
      if method_takes_block && !caller_has_block
        positional_count = 0
        m_params = method_ast.params
        n_m_params = m_params.size()
        mpi = 0
        while mpi < n_m_params
          if m_params[mpi].block_param != true
            positional_count += 1
          mpi += 1
        positional_block_arg = node.args.size() == positional_count + 1
      if method_takes_block == caller_has_block || positional_block_arg
        # Flush pending SSA bindings (e.g. an accumulator `acc = init`) into
        # var_slots BEFORE the inline-safety check — find_captures reads
        # ctx[:func][:var_slots], so an unmaterialized local reads as captureless.
        # Without this, a capturing block like `acc += item` is judged inline-safe,
        # wrongly takes the inlined path, and emits a closure-less call to the
        # block-taking specialized method → garbage block param → "expected
        # closure". (Surfaces on the small/big array Enumerable accumulators —
        # typed arrays use runtime kernels and never reach this path.)
        if caller_has_block
          materialize_bindings(ctx)
        # Closure-escape inlining (#61): if the call site has a literal block that's
        # captureless and a single expression, specialize with the block
        # inlined at every :yield. The resulting fn doesn't take the
        # closure at all — no allocation, no per-element call.
        inline_block = nil
        if caller_has_block && block_inline_safe?(node.block, ctx)
          inline_block = node.block
        if inline_block != nil
          mangled = specialize_method_with_inlined_block(ctx, spec_class, method_name, recv_type, inline_block)
          if mangled != nil
            receiver_val = lower_expression(ctx, recv_node)
            receiver_reg = ensure_i64_value(wfn, receiver_val)
            spec_args = [receiver_reg]
            node_args = node.args
            n_node_args = node_args.size()
            si = 0
            while si < n_node_args
              arg_val = lower_expression(ctx, node_args[si])
              spec_args.push(ensure_i64_value(wfn, arg_val))
              si += 1
            # No closure arg — yields are inlined into the body.
            temp = next_temp(wfn)
            emit_wire_call_direct_i64(wfn, nil, spec_args, nil, nil, mangled, nil, nil, temp)
            return typed_value(:i64, temp)
        physical_arg_count = 1 + node.args.size()
        if caller_has_block
          physical_arg_count += 1
        mangled = specialize_method(ctx, spec_class, method_name, recv_type, call_arity, physical_arg_count)
        if mangled != nil
          receiver_val = lower_expression(ctx, recv_node)
          receiver_reg = ensure_i64_value(wfn, receiver_val)
          spec_args = [receiver_reg]
          leave = nil
          node_args = node.args
          n_node_args = node_args.size()
          si = 0
          while si < n_node_args
            arg_val = lower_expression(ctx, node_args[si])
            spec_args.push(ensure_i64_value(wfn, arg_val))
            si += 1
          if caller_has_block
            materialize_bindings(ctx)
            leave = open_block_break(ctx, node.block, method_name == "each" && n_node_args == 0 ? receiver_reg : w_nil.to_s())
            closure_tv = lower_block_closure(ctx, node.block, iterator_block_param_types(recv_type, method_name), call_keeps_block?(ctx, node), block_break_frame(leave))
            spec_args.push(ensure_i64_value(wfn, closure_tv))
          temp = next_temp(wfn)
          emit_wire_call_direct_i64(wfn, nil, spec_args, nil, nil, mangled, nil, nil, temp)
          return close_block_break(ctx, leave, typed_value(:i64, temp))

  # Fused raw subscript WRITE (round-3 bug 4, 2026-07-22 — write-side twin
  # of the read fusion in lower_machine_int_expression): `recv[i] = v` where
  # v is a machine-int-typed value and recv is a plain untyped :var. The
  # generic path would box v (heap bignum past 2^48) just for the
  # typed-array setter to unbox it — one dead box per write. Same gating as
  # the read fusion: :var receivers only (view-field $vars and every other
  # receiver shape keep the path below), typed-array receivers keep their
  # inline handlers above.
  if method_name == "\[]=" && node.args != nil && node.args.size() == 2 && node.block == nil && recv_node != nil && is_ast_node?(recv_node) && ast_kind(recv_node) == :var && !is_typed_array_type?(recv_type)
    fused_vt = infer_type(node.args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    fused_mt = canonical_machine_int_type(fused_vt)
    if fused_mt in (:i64 :u64)
      fused_recv_reg = ensure_i64_value(wfn, lower_expression(ctx, recv_node))
      fused_idx_reg = ensure_i64_value(wfn, lower_expression(ctx, node.args[0]))
      fused_raw = lower_machine_int_expression(ctx, node.args[1], fused_mt)
      fused_t = next_temp(wfn)
      fused_fn = "w_index_set_raw_i64"
      if fused_mt == :u64
        fused_fn = "w_index_set_raw_u64"
      emit_wire_call_direct_i64(wfn, nil, [fused_recv_reg, fused_idx_reg, fused_raw], nil, nil, fused_fn, nil, nil, fused_t)
      return typed_value(raw_machine_value_type(fused_mt), fused_t)

  :not_lowered
