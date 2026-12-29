# Lowering / receiver_names — contracts, rewrites, and receivers that are a class or module name.
#
# Part of lower_method_call (method_call.w), which tries these families in a
# fixed order. Each returns the lowered value, or :not_lowered when the call is
# not one of its own. nil is a value here. The order matters: a guard may rely
# on an earlier one having refused.
#
# The flat namespace of the workers resolves the calls back to lower_method_call
# (see calls.w). This file deliberately has no `use` directives — see
# pass_registry.w.

# Contracts and type-level spellings: explicit partial application, arity checks on exactly
# known receivers, the Tungsten.* declarations, `Struct.at(addr)` and `Tensor<...>.zeros`.
-> lower_contract_call(ctx, node, recv_node)
  wfn = ctx[:func]
  method_name = node.name
  # `obj.m(_, 2)` — explicit partial application (see calls.w).
  placeholder_lambda = placeholder_lambda_for_call(ctx, node)
  if placeholder_lambda != nil
    return lower_expression(ctx, placeholder_lambda)

  # Compile-time arity contract for a receiver whose class is exactly
  # known (a local bound from a constructor, an exactly typed ivar, a
  # `Cls.new(...)` receiver). Only ever raises on a proven mismatch.
  if recv_node != nil && is_ast_node?(recv_node) && node.args != nil && env("TUNGSTEN_ARITY") != "off"
    arity_fact = receiver_flow_class_fact(ctx, node)
    if arity_fact == nil
      arity_fact = receiver_source_class_fact(ctx, recv_node)
    if arity_fact != nil && arity_fact[:certainty] == :exact
      check_instance_method_arity(ctx, node, arity_fact, method_name, node.args.size())

  # Closed-world declarations are compile-time contracts, not dispatchable
  # Core methods. Loader/lower_ast already validated and recorded them; their
  # expression value is nil and they generate no call site or inline cache.
  if recv_node != nil && is_ast_node?(recv_node) && ast_kind(recv_node) == :class_ref && recv_node.name == "Tungsten" && method_name in ("noinline!" "inline!" "alwaysinline!" "cold!" "export!")
    raise compile_error_for_node(:E_CONTRACT_TOP_LEVEL, "Tungsten." + method_name + " must be a leading statement of a fn or method body", ctx[:source_path], node)
  if recv_node != nil && is_ast_node?(recv_node) && ast_kind(recv_node) == :class_ref && recv_node.name == "Tungsten" && method_name in ("PROTECT_THE_CORE!" "STOP_THE_PRESS!" "LOCK_THE_DOORS!")
    if ast_get(node, :validated_program_contract) != true
      raise compile_error_for_node(:E_CONTRACT_TOP_LEVEL, "Tungsten." + method_name + " must be a top-level entry-program declaration", ctx[:source_path], node)
    return typed_value(:i64, w_nil.to_s())

  # Tungsten.FREEZE_THE_SLAB!, Tungsten.NO_MORE_INTERNS! and
  # Tungsten.THE_INTERNSHIP_IS_OVER! are statement spellings of freeze_slab().
  # Unlike the contracts they are actions, legal wherever freeze_slab() is.
  # Call the runtime directly so a user function named freeze_slab cannot
  # capture them.
  if recv_node != nil && is_ast_node?(recv_node) && ast_kind(recv_node) == :class_ref && recv_node.name == "Tungsten" && method_name in ("FREEZE_THE_SLAB!" "NO_MORE_INTERNS!" "THE_INTERNSHIP_IS_OVER!")
    if (node.args != nil && node.args.size() != 0) || node.block != nil
      raise compile_error_for_node(:E_CONTRACT_ARITY, "Tungsten." + method_name + " takes no arguments or block", ctx[:source_path], node)
    freeze_tmp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [], nil, nil, "w_slab_freeze_safe", nil, nil, freeze_tmp)
    return typed_value(:i64, w_nil.to_s())

  # Zero-cost raw pointer cast `MyStruct.at(addr)` for `- data (raw)` classes:
  # returns the unboxed machine pointer directly with no heap allocation and
  # no NaN-box tag bits.
  if recv_node != nil && is_ast_node?(recv_node) && ast_kind(recv_node) in (:class_ref :var) && method_name == "at" && node.block == nil && node.args != nil && node.args.size() == 1
    at_cls_name = recv_node.name
    if !raw_view_class?(ctx[:mod], at_cls_name) && at_cls_name != nil
      if at_cls_name.include?(":")
        aliased_at = constant_alias_expand(ctx[:mod], at_cls_name)
        if aliased_at != nil && raw_view_class?(ctx[:mod], aliased_at)
          at_cls_name = aliased_at
      elsif ctx[:class_name] != nil
        ns_at = resolve_class_in_namespace(ctx[:mod], ctx[:class_name], at_cls_name)
        if ns_at != nil && raw_view_class?(ctx[:mod], ns_at)
          at_cls_name = ns_at
    if raw_view_class?(ctx[:mod], at_cls_name)
      at_arg_type = infer_type(node.args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      at_addr_raw = ensure_raw_machine_int(wfn, lower_expression(ctx, node.args[0]), :i64, at_arg_type)
      return typed_value(:i64, at_addr_raw)

  # Unit-carrying tensor factory syntax is intentionally a type-level spelling
  # even though Tensor's implementation stores dtype/unit as runtime metadata:
  #
  #   Tensor<f64, m/s>.zeros([100, 100])
  #
  # Do this before generic monomorphized dispatch. Tensor is not a generic
  # template (units are open-ended expressions), so specializing a class for
  # every unit would be both misleading and needlessly expensive.
  if recv_node != nil && ast_kind(recv_node) == :class_ref && recv_node.name == "Tensor" && method_name == "zeros"
    tensor_args = node.type_args
    if tensor_args == nil
      tensor_args = recv_node.type_args
    if tensor_args != nil
      if tensor_args.size() != 2 || node.args == nil || node.args.size() != 1
        raise compile_error_for_node(:E_LOWER_TENSOR_UNIT_TYPE, "Tensor unit factory expects Tensor<dtype, unit>.zeros(shape)", ctx[:source_path], node)
      if lookup_unit_static_signature(tensor_args[1]) == nil
        raise compile_error_for_node(:E_LOWER_TENSOR_UNIT_TYPE, "unknown Tensor unit expression: " + tensor_args[1], ctx[:source_path], node)
      rewritten = Tungsten:AST:Call.new(Tungsten:AST:ClassRef.new("Tensor"), "zeros_unit", [Tungsten:AST:String.new(tensor_args[0]), Tungsten:AST:String.new(tensor_args[1]), node.args[0]], nil)
      rewritten.loc = ast_get(node, :loc)
      return lower_method_call(ctx, rewritten)

  :not_lowered

# Calls that are another call in disguise (flip, a block the method does not take, a symbol or
# a stored closure as iteratee), and receivers known without a type: literals, elided objects,
# Thread.new, and `self` with a registered method.
-> lower_rewritten_call(ctx, node, recv_node)
  wfn = ctx[:func]
  method_name = node.name
  # `arr.flip(i)` — toggle element i in place. Sugar for `arr[i] = !arr[i]`,
  # built from the same "[]"/"[]=" calls the parser emits for subscript
  # get/set (not an Assign-with-call-target, which drops the index arg).
  # Works on any indexable receiver; primarily meant for bool[]/BoolArray.
  if recv_node != nil && method_name == "flip" && node.block == nil && node.args != nil && node.args.size() == 1
    idx_node = node.args[0]
    get_call = Tungsten:AST:Call.new(recv_node, "\[]", [idx_node])
    set_call = Tungsten:AST:Call.new(recv_node, "\[]=", [idx_node, Tungsten:AST:Not.new(get_call)])
    return lower_method_call(ctx, set_call)

  # Block passthrough: a trailing block on a method that declares no block of
  # its own is NOT consumed by that method — it iterates over the call's
  # RESULT (implicit `.each`). So `n.prev -> body` runs `body` (n-1) times,
  # while `arr.map -> body` is untouched because `map` is a known block method.
  # This makes `@1.prev -> result *= self` (Hypercomplex#**) work and removes
  # the arity-mismatch "undefined method" a no-block method hit on a block.
  if node.block != nil && is_ast_node?(node.block) && method_takes_no_block?(ctx[:mod], method_name)
    inner = Tungsten:AST:Call.new(recv_node, method_name, node.args, nil)
    outer = Tungsten:AST:Call.new(inner, "each", [], node.block)
    return lower_method_call(ctx, outer)

  # Arity contract for a receiver whose static type names a runtime-backed
  # class (Array, String, Hash, Int, Float, …): a native inline-cache row is
  # checked against compiler/lib/builtin_arity.w (the block counts as the
  # trailing argument, exactly as the runtime receives it); a Core source
  # method on the same receiver goes through the exact-class check. Placed
  # after the passthrough rewrite so a rewritten block is not miscounted, and
  # before the direct lowerings below, whose `args.size() == N` guards would
  # otherwise let a mismatched call fall through to dynamic dispatch. Only
  # ever raises on a proven mismatch.
  if recv_node != nil && is_ast_node?(recv_node) && node.args != nil && env("TUNGSTEN_ARITY") != "off"
    check_builtin_receiver_arity(ctx, node, method_name)

  # Integer parity/divisibility predicates on an integer-literal receiver
  # (`4.even?`) lower to inline arithmetic. These live on the numeric-tower
  # Int class but integer literals dispatch to the (method-less) Integer
  # class, so a runtime call would not resolve — emit `% 2 == 0` directly,
  # the same way Math.sqrt/to_s are intrinsics rather than core dispatch.
  if recv_node != nil && ast_kind(recv_node) == :int
    if method_name == "even?" && node.args.size() == 0
      return lower_expression(ctx, Tungsten:AST:BinaryOp.new(Tungsten:AST:BinaryOp.new(recv_node, :PERCENT, Tungsten:AST:Int.new(2)), :EQ, Tungsten:AST:Int.new(0)))
    if method_name == "odd?" && node.args.size() == 0
      return lower_expression(ctx, Tungsten:AST:BinaryOp.new(Tungsten:AST:BinaryOp.new(recv_node, :PERCENT, Tungsten:AST:Int.new(2)), :NEQ, Tungsten:AST:Int.new(0)))
    if method_name == "divisible_by?" && node.args.size() == 1
      return lower_expression(ctx, Tungsten:AST:BinaryOp.new(Tungsten:AST:BinaryOp.new(recv_node, :PERCENT, node.args[0]), :EQ, Tungsten:AST:Int.new(0)))

  # prime?/prime_12k?/prime_30k? on a KNOWN-Int receiver (literal or a value
  # whose static type is integer-like) → a direct raw C call, skipping the
  # WValue method/IC dispatch that a boxed receiver would otherwise pay per
  # call in an ordinary loop. Returns :i1 like the parity predicates above, so
  # it boxes to true/false as a value and feeds `if` conditions with no box.
  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && method_name in ("prime?" "prime_12k?" "prime_30k?")
    pr_type = receiver_static_type(ctx, recv_node)
    # Exclude :u64/:raw_u64 — a value in [2^63,2^64) would trip w_prime_test_i64's
    # signed n<0 guard (the boxed path routes those through the exact bigint test).
    # This also excludes huge int literals (typed bigint, not integer-like).
    if is_integer_like_type(pr_type) && pr_type != :u64 && pr_type != :raw_u64
      pr_helper = "w_prime_test_i64"
      if method_name == "prime_12k?"
        pr_helper = "w_prime_test_i64_12k"
      if method_name == "prime_30k?"
        pr_helper = "w_prime_test_i64_30k"
      pr_raw = ensure_raw_machine_int(wfn, lower_expression(ctx, recv_node), :i64, pr_type)
      pr_res = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [pr_raw], nil, nil, pr_helper, nil, nil, pr_res)
      pr_bit = next_temp(wfn)
      emit_wire_icmp_i64(wfn, pr_res, "ne", "0", pr_bit)
      return typed_value(:i1, pr_bit)

  # Examine the whole chain before a symbol callback is lowered as
  # an isolated pipeline or a local closure is rewritten as a block.
  fused_chain_tv = try_lower_method_chain_pipeline(ctx, node)
  if fused_chain_tv != nil
    return fused_chain_tv

  # Symbol-to-proc for Enumerable methods on a collection receiver:
  # `coll.count(:prime?)` / `.map(:sym)` / `.select(:sym)` / `.reject(:sym)`
  # lower like the `/sym` pipeline (send `sym` to each element, then map/filter/
  # count). The interpreter does this via apply_iteratee; mirroring it here
  # keeps -o in agreement with -e/--wit. Single symbol arg, no block, and a
  # collection-shaped receiver (literal ints/strings can't be a pipeline base).
  # A user class that defines its own `select`/`map`/... taking an ordinary
  # argument must receive the symbol as a value: skip the rewrite when the
  # receiver is a proven source-class instance (`p = Picker.new; p.select(:age)`).
  symbol_arg_receiver_is_object = false
  if recv_node != nil && is_ast_node?(recv_node) && ast_kind(recv_node) in (:var :call)
    symbol_arg_fact = receiver_source_class_fact(ctx, recv_node)
    if symbol_arg_fact != nil && symbol_arg_fact[:class_name] != nil
      symbol_arg_receiver_is_object = true
  if !symbol_arg_receiver_is_object && recv_node != nil && node.block == nil && node.args != nil && node.args.size() == 1 && is_ast_node?(node.args[0]) && ast_kind(node.args[0]) == :symbol && ast_kind(recv_node) in (:range :array :var :call :map :calc) && method_name in ("map" "select" "reject" "count")
    per_elem = Tungsten:AST:Call.new(nil, "" + ast_get(node.args[0], :value), [], nil)
    if method_name == "map"
      return lower_expression(ctx, Tungsten:AST:Map.new(recv_node, per_elem, :map))
    if method_name == "select"
      return lower_expression(ctx, Tungsten:AST:Map.new(recv_node, per_elem, :select))
    if method_name == "reject"
      return lower_expression(ctx, Tungsten:AST:Map.new(recv_node, per_elem, :reject))
    if method_name == "count"
      return lower_expression(ctx, Tungsten:AST:Calc.new("count", Tungsten:AST:Map.new(recv_node, per_elem, :map), :auto))

  # Closure-escape (#61): rewrite `arr.<iter>(args..., cb)` into
  # `arr.<iter>(args...) -> ...` when cb is a single-assignment local bound
  # to a block literal. The trait body (Enumerable's map/select/reduce/etc.)
  # then runs with the user's block in `&(...)` position; the existing
  # .each rewrite further inlines the trait's outer iteration. Conservative
  # model: only fires when the call has no explicit block and the LAST arg
  # is a simple :var lookup. Multi-arg iter methods (reduce(init, &) being
  # the canonical case) are now covered too.
  if recv_node != nil && node.block == nil && node.args != nil && node.args.size() >= 1 && ctx[:closure_bindings] != nil
    if inline_closure_arg_iterator_method?(method_name)
      last_idx = node.args.size() - 1
      last_arg = node.args[last_idx]
      if last_arg != nil && is_ast_node?(last_arg) && ast_kind(last_arg) == :var
        bound = ctx[:closure_bindings][last_arg.name]
        if bound != nil && ctx[:local_assignment_counts] != nil && ctx[:local_assignment_counts][last_arg.name] == 1
          # Drop the closure arg from positional args; pass it as the block.
          new_args = []
          ai = 0
          while ai < last_idx
            new_args.push(node.args[ai])
            ai += 1
          synthetic = Tungsten:AST:Call.new(recv_node, method_name, new_args, bound)
          return lower_method_call(ctx, synthetic)

  # SROA (scalar replacement of aggregates) field read: when `o = Cls.new(...)`
  # was elided into scalar slots for each read field, `o.<reader>` loads the
  # scalar slot directly without allocating or touching heap memory.
  if recv_node != nil && is_ast_node?(recv_node) && ast_kind(recv_node) == :var && node.block == nil && (node.args == nil || node.args.size() == 0) && ctx[:sroa_bindings] != nil
    sroa_map = ctx[:sroa_bindings][recv_node.name]
    if sroa_map != nil
      sroa_info = sroa_map[method_name]
      if sroa_info != nil
        temp = next_temp(wfn)
        if sroa_info[:op] == :load_double
          emit_wire_load_double(wfn, sroa_info[:slot], temp)
        else
          emit_wire_load_i64(wfn, sroa_info[:slot], temp)
        return typed_value(sroa_info[:type], temp)

  # Thread.new -> ... creates an OS thread around the block closure. Thread is a
  # runtime primitive, so bypass class lookup here just like Atomic.new.
  if recv_node != nil && ast_kind(recv_node) in (:var :call :class_ref) && recv_node.name == "Thread" && method_name == "new" && node.block != nil
    materialize_bindings(ctx)
    # OS threads run concurrently with (and beyond) this frame — escaping.
    closure_tv = lower_block_closure(ctx, node.block, nil, true)
    closure_reg = ensure_i64_value(wfn, closure_tv)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [closure_reg], nil, nil, "w_thread_spawn_slots", nil, nil, temp)
    return typed_value(:i64, temp)

  # `self.foo(...)` calls inside a class context dispatch directly when
  # foo is registered. Both class methods (`-> .foo`) and typed instance
  # methods (`fn foo`) populate known_static_methods; this gate only
  # cares about (a) the receiver being self_ref and (b) we're in a
  # known class. Untyped instance methods aren't registered so they
  # naturally fall through to w_method_call_cached.
  # Attached blocks can use this path only when the registered method owns a
  # block slot and its ABI is boxed. Raw workers keep using the boxed dynamic
  # wrapper because their block parameter has no raw-ABI contract.
  if recv_node != nil && ast_kind(recv_node) == :self_ref && ctx[:class_name] != nil
    static_key = ctx[:class_name] + "." + method_name
    static_info = known_static_method_for(ctx[:mod], static_key, node.args.size())
    if static_info != nil && node.block != nil
      if static_info[:accepts_block] != true || static_info[:raw_abi] == true || node.args.size() >= static_info[:arity] - 1
        static_info = nil
    if static_info != nil
      return lower_direct_static_method_call(ctx, static_info, recv_node, node.args, node.block)

  # NOTE: Per-method .map / .select / .reject lowering handlers were removed
  # here in favor of the trait-based path (core/traits/enumerable.w +
  # runtime/runtime.c WN_map/WN_select/WN_reject closure-dispatch loops).
  # The general-purpose replacement lives at the closure boundary: when a
  # closure passed to an iter call doesn't escape, inline its body into the
  # loop. That covers every Enumerable method uniformly (find, reduce, any?,
  # all?, count, ...) and user-defined block-taking methods (mutex.synchronize,
  # db.transaction, ...) without per-method AST synthesis. See task #61.

  :not_lowered

# A receiver that is a name: built-in constructors, module functions, and static methods.
-> lower_named_receiver_call(ctx, node, recv_node)
  wfn = ctx[:func]
  method_name = node.name
  # Direct dispatch for built-in constructors (bypass method dispatch entirely).
  # :class_ref must be accepted alongside :var here — without it, ClassRef
  # receivers (PascalCase class names emitted by the parser) bypass the
  # static-method inlining at line 1213 and fall through to the runtime's
  # default `.new` handler, which silently returns a generic WObject
  # instead of invoking the user's slab `-> .new` static method.
  if recv_node != nil && ast_kind(recv_node) in (:var :class_ref :call) && recv_node.name != nil
    recv_name = recv_node.name
    if recv_name == "Response" && method_name == "new" && node.args.size() == 2
      status_val = lower_expression(ctx, node.args[0])
      status_reg = ensure_i64_value(wfn, status_val)
      body_val = lower_expression(ctx, node.args[1])
      body_reg = ensure_i64_value(wfn, body_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [status_reg, body_reg], nil, nil, "w_response_new_wv", nil, nil, temp)
      return typed_value(:i64, temp)

    if recv_name == "Atomic" && method_name == "new" && node.args.size() == 1
      init_val = lower_expression(ctx, node.args[0])
      init_reg = ensure_i64_value(wfn, init_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [init_reg], nil, nil, "w_atomic_new", nil, nil, temp)
      return typed_value(:i64, temp)

    if recv_name == "Channel" && method_name == "new" && node.args.size() == 1
      size_val = lower_expression(ctx, node.args[0])
      size_reg = ensure_i64_value(wfn, size_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [size_reg], nil, nil, "w_chan_new", nil, nil, temp)
      return typed_value(:i64, temp)

    if recv_name == "Rational" && method_name == "new" && node.args.size() >= 1 && node.args.size() <= 2
      numerator_val = lower_expression(ctx, node.args[0])
      numerator_reg = ensure_i64_value(wfn, numerator_val)
      denominator_reg = nil
      if node.args.size() == 2
        denominator_val = lower_expression(ctx, node.args[1])
        denominator_reg = ensure_i64_value(wfn, denominator_val)
      else
        denominator_reg = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, ["1"], nil, nil, "w_int", nil, nil, denominator_reg)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [numerator_reg, denominator_reg], nil, nil, "w_rational_new", nil, nil, temp)
      return typed_value(:i64, temp)

    # Array.new(size = 0, fill = nil) creates a sized polymorphic Array.
    # The boxed runtime boundary is shared with dynamic class receivers so
    # mutable fill values retain identity instead of being reconstructed per
    # slot. A block is not silently discarded; unsupported block forms fall
    # through to normal constructor dispatch and report an arity error.
    if recv_name == "Array" && method_name == "new" && node.block == nil && node.args.size() <= 2
      if node.args.size() == 0
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [], nil, nil, "w_array_new_empty", nil, nil, temp)
        return typed_value(:i64, temp)
      size_val = lower_expression(ctx, node.args[0])
      size_reg = ensure_i64_value(wfn, size_val)
      fill_reg = w_nil.to_s()
      if node.args.size() == 2
        fill_val = lower_expression(ctx, node.args[1])
        fill_reg = ensure_i64_value(wfn, fill_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [size_reg, fill_reg], nil, nil, "w_array_new_filled", nil, nil, temp)
      return typed_value(:i64, temp)

    # BigArray.new(ebits, capacity) — i64-indexed array tier.
    # ebits is symbol (:u8, :i32, :f32, :w64, :bf16, …) or raw int (16/32/64/-32/…).
    if recv_name == "BigArray" && method_name == "new" && node.args.size() == 2
      ebits_raw = ebits_arg_to_raw(ctx, node.args[0])
      cap_val = lower_expression(ctx, node.args[1])
      cap_raw = ensure_raw_machine_int(wfn, cap_val, :i64, infer_type(node.args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [ebits_raw, cap_raw], nil, nil, "w_big_array_new", nil, nil, temp)
      return typed_value(:i64, temp)

    # SmallArray.new(ebits, size) — frozen ≤255-element packed
    # array. Zero-initialized; richer from-bytes / from-array constructors
    # land alongside the SmallArray inline ops. Third arg is a
    # raw int byte-pointer (0 → leave the calloc-zeroed payload).
    #
    # When `## stack` annotation is present (or the v0
    # escape analysis deems the allocation non-escaping) AND both ebits
    # and size are compile-time int literals, emit LLVM `alloca` instead
    # of a heap calloc. The alloca lives in the current frame; misuse
    # (escape) is the user's responsibility until escape analysis is automatic.
    if recv_name == "SmallArray" && method_name == "new" && node.block == nil && node.args.size() == 2
      ebits_arg = node.args[0]
      size_arg = node.args[1]
      stack_safe = node.stack_safe == true
      ebits_const = ebits_const_value(ebits_arg)
      size_const = nil
      if ast_kind(size_arg) == :int
        size_const = size_arg.value
      if stack_safe && ebits_const != nil && size_const != nil && size_const >= 0 && size_const <= 255
        # WSmallArray header is 2 bytes (ebits + size); slots
        # start at offset 2. Total = 2 + packed payload bytes.
        payload_bytes = small_array_payload_bytes(ebits_const, size_const)
        total_bytes = 2 + payload_bytes
        temp_ptr = next_temp(wfn)
        temp_int = next_temp(wfn)
        temp_box = next_temp(wfn)
        emit_wire_small_array_alloca(wfn, temp_ptr, total_bytes)
        emit_wire_ptr_to_i64(wfn, temp_int, temp_ptr)
        emit_wire_call_direct_i64(wfn, nil, [temp_int, ebits_const.to_s(), size_const.to_s()], nil, nil, "w_small_array_init", nil, nil, temp_box)
        return typed_value(:i64, temp_box)
      temp = next_temp(wfn)
      if ebits_const != nil
        size_val = lower_expression(ctx, size_arg)
        size_raw = ensure_raw_machine_int(wfn, size_val, :i64, infer_type(size_arg, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))
        emit_wire_call_direct_i64(wfn, nil, [ebits_const.to_s(), size_raw, "0"], nil, nil, "w_small_array_new", nil, nil, temp)
      else
        # A runtime Symbol is a boxed String/Symbol WValue, not a machine
        # integer. Preserve it across a boxed helper rather than NaN-unboxing
        # its payload as an ebits code.
        ebits_val = lower_expression(ctx, ebits_arg)
        ebits_reg = ensure_i64_value(wfn, ebits_val)
        size_val = lower_expression(ctx, size_arg)
        size_reg = ensure_i64_value(wfn, size_val)
        emit_wire_call_direct_i64(wfn, nil, [ebits_reg, size_reg], nil, nil, "w_small_array_new_value", nil, nil, temp)
      return typed_value(:i64, temp)

    # Direct static dispatch owns the final physical block slot when the class
    # method declares `&` or uses yield. Methods without a block slot, and raw
    # workers whose closure ABI is not specialized, retain dynamic dispatch.
    static_key = recv_name + "." + method_name
    cmod = ctx[:mod]
    n_node_args = node.args.size()
    static_info = known_static_method_for(cmod, static_key, n_node_args)
    if static_info != nil && node.block != nil
      if static_info[:accepts_block] != true || static_info[:raw_abi] == true || n_node_args >= static_info[:arity] - 1
        static_info = nil
    if static_info == nil && method_name != "new" && cmod[:known_classes][recv_name] != nil
      # Class methods are inherited: on a miss for a KNOWN class receiver,
      # walk the superclass chain (compile-time; the hierarchy is closed at
      # lowering) and direct-call the defining ancestor's static. The
      # ORIGINAL receiver still lowers as __self below, so `class.new` /
      # `self.new` inside the inherited body instantiates the subclass the
      # call was made on. Mirrors the interpreter's lookup_class_method and
      # the runtime w_static_method_lookup superclass walk. The walk uses
      # class_super_names (namespace-resolved name strings) — known_classes
      # values mix AST class_def nodes with plain builtin-marker hashes, so
      # field access on them is not uniform. Only is_static entries
      # participate: the registry also holds typed-instance-method entries
      # for `self.foo` dispatch, which a class receiver must not bind to.
      # `new` is excluded — constructors keep the builtin
      # allocate-then-dispatch path.
      cur = recv_name
      guard = 0
      super_names = cmod[:class_super_names]
      while static_info == nil && guard < 64
        sup = super_names[cur]
        if sup == nil
          break
        cur = sup
        candidate = known_static_method_for(cmod, cur + "." + method_name, n_node_args)
        if candidate != nil && candidate[:is_static] == true
          if node.block == nil || (candidate[:accepts_block] == true && candidate[:raw_abi] != true && n_node_args < candidate[:arity] - 1)
            static_info = candidate
        guard += 1
    # An exact-arity registry miss on a class that declares this static at
    # some other arity is an arity error, not a reason to fall back to
    # dynamic dispatch (which would drop or nil-pad the arguments).
    if static_info == nil && method_name != "new" && cmod[:known_classes][recv_name] != nil
      check_static_method_arity_miss(ctx, node, recv_name, method_name, n_node_args)
    math_intrinsic_runtime = nil
    if recv_name == "Math"
      math_intrinsic_runtime = math_intrinsic_runtime_name(method_name, n_node_args)
    lower_math_intrinsic = math_intrinsic_runtime != nil
    if static_info != nil && !lower_math_intrinsic
      return lower_direct_static_method_call(ctx, static_info, recv_node, node.args, node.block)

    # Constructor arity: `C.new(...)` with fewer arguments than C's `-> new`
    # has REQUIRED parameters. Missing arguments are padded with nil by the
    # dispatcher, and a defaulted parameter is implemented as "if the slot is
    # nil, substitute the default" — so an omitted required parameter is
    # indistinguishable from a defaulted one once inside the body, and the
    # object silently came back with unset fields. The call site is the only
    # place that knows the real argument count, so check it here, at compile
    # time: build-time detection beats a runtime raise, and it costs nothing.
    #
    # Parameters with a default, keyword parameters, the block parameter, and
    # anything after a splat are all optional, so only leading plain
    # parameters count. A splat means variable arity — no check at all.
    # Constructors are inherited, so walk the superclass chain like
    # w_method_lookup does. Classes with no `-> new` anywhere are left to the
    # runtime's own constructor diagnostic (it raises when arguments are
    # passed with nothing to receive them).
    if method_name == "new" && node.block == nil && cmod[:known_classes][recv_name] != nil
      ctor_ast = nil
      cur_cls = recv_name
      guard = 0
      method_asts = cmod[:class_method_asts]
      super_names = cmod[:class_super_names]
      new_arity_suffix = ".new/" + n_node_args.to_s()
      while ctor_ast == nil && cur_cls != nil && guard < 64
        ctor_ast = method_asts[cur_cls + new_arity_suffix]
        if ctor_ast == nil
          ctor_ast = method_asts[cur_cls + ".new"]
        cur_cls = super_names[cur_cls]
        guard += 1
      if ctor_ast != nil && ctor_ast.params != nil
        ctor_params = ctor_ast.params
        n_ctor_params = ctor_params.size()
        required = 0
        variadic = false
        pi = 0
        while pi < n_ctor_params
          p = ctor_params[pi]
          if is_ast_node?(p)
            if p.splat == true
              variadic = true
            if p.default == nil && p.keyword != true && p.block_param != true && p.splat != true && !variadic
              required += 1
          pi += 1
        if !variadic && n_node_args < required
          raise compile_error_for_node(:E_LOWER_CTOR_ARITY, recv_name + ".new requires " + required.to_s() + " argument" + (required == 1 ? "" : "s") + ", got " + n_node_args.to_s() + " — a missing constructor argument is padded with nil, leaving the field unset", ctx[:source_path], node)
        # Too MANY arguments is an error as well (the dispatcher would drop
        # the extras). The fallback base-key AST above may be just ONE of
        # several arity overloads of `new`, so decide against every `new`
        # definition on the chain (same helper as instance methods).
        if !variadic
          check_instance_method_arity(ctx, node, {class_name: recv_name, certainty: :exact}, "new", n_node_args)

    # File module methods → direct runtime calls
    if recv_name == "File"
      args = node.args
      if method_name == "read" && args.size() == 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_read_file", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name == "read_bytes" && args.size() == 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_read_file_bytes", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name == "write" && args.size() == 2
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        content_val = lower_expression(ctx, args[1])
        content_reg = ensure_i64_value(wfn, content_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg, content_reg], nil, nil, "__w_write_file", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name in ("exist?" "exists?") && args.size() == 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_file_exists", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name in ("directory?" "dir?") && args.size() == 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_file_directory", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name in ("entries" "read_dir") && args.size() == 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_file_read_dir", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name == "size" && args.size() == 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_file_size", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name == "mtime_ns" && args.size() == 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_file_mtime_ns", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name == "expand_path" && args.size() >= 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_file_expand_path", nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name == "join"
        n_args = args.size()
        if n_args == 0
          empty = Tungsten:AST:String.new("")
          return lower_expression(ctx, empty)
        first = lower_expression(ctx, args[0])
        joined_reg = ensure_i64_value(wfn, first)
        i = 1
        while i < n_args
          val = lower_expression(ctx, args[i])
          next_reg = ensure_i64_value(wfn, val)
          temp = next_temp(wfn)
          emit_wire_call_direct_i64(wfn, nil, [joined_reg, next_reg], nil, nil, "__w_file_join", nil, nil, temp)
          joined_reg = temp
          i += 1
        return typed_value(:i64, joined_reg)
      if method_name == "mmap" && args.size() == 1
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg], nil, nil, "__w_file_mmap", nil, nil, temp)
        return typed_value(:i64, temp)

    if recv_name == "OS"
      args = node.args
      os_target = nil
      if method_name == "capture"
        os_target = "__w_capture"
      elsif method_name == "system"
        os_target = "__w_system"
      elsif method_name == "read_file"
        os_target = "__w_read_file"
      elsif method_name == "read_file_bytes"
        os_target = "__w_read_file_bytes"
      elsif method_name in ("file?" "exists?")
        os_target = "__w_file_exists"
      elsif method_name == "directory?"
        os_target = "__w_file_directory"
      elsif method_name == "read_dir"
        os_target = "__w_file_read_dir"
      elsif method_name == "file_size"
        os_target = "__w_file_size"
      elsif method_name == "file_mtime_ns"
        os_target = "__w_file_mtime_ns"
      if os_target != nil && args.size() == 1
        arg_val = lower_expression(ctx, args[0])
        arg_reg = ensure_i64_value(wfn, arg_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [arg_reg], nil, nil, os_target, nil, nil, temp)
        return typed_value(:i64, temp)
      if method_name == "write_file" && args.size() == 2
        path_val = lower_expression(ctx, args[0])
        path_reg = ensure_i64_value(wfn, path_val)
        content_val = lower_expression(ctx, args[1])
        content_reg = ensure_i64_value(wfn, content_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [path_reg, content_reg], nil, nil, "__w_write_file", nil, nil, temp)
        return typed_value(:i64, temp)

    if recv_name == "Digest"
      args = node.args
      digest_target = nil
      if method_name == "bytes64"
        digest_target = "__w_digest_bytes64"
      elsif method_name == "file64"
        digest_target = "__w_digest_file64"
      elsif method_name == "string64"
        digest_target = "__w_digest_string64"
      if digest_target != nil && args.size() == 1
        arg_val = lower_expression(ctx, args[0])
        arg_reg = ensure_i64_value(wfn, arg_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [arg_reg], nil, nil, digest_target, nil, nil, temp)
        return typed_value(:i64, temp)

    # Math.* libm wrappers — shared intrinsic lowering (lowering/ops.w).
    if recv_name == "Math"
      if math_intrinsic_runtime != nil
        math_lowered = lower_math_intrinsic_call(ctx, method_name, math_intrinsic_runtime, node.args)
        if math_lowered != nil
          return math_lowered

    # Float.from_u32_bits / to_u32_bits / from_u64_bits / to_u64_bits —
    # reinterpret integer bits as a float (or back). Needed for GGUF
    # dequant and any other binary-format work.
    if recv_name == "Float"
      args = node.args
      bitcast_fn = nil
      if method_name == "from_u32_bits"
        bitcast_fn = "w_float_from_u32_bits"
      elsif method_name == "to_u32_bits"
        bitcast_fn = "w_float_to_u32_bits"
      elsif method_name == "from_u64_bits"
        bitcast_fn = "w_float_from_u64_bits"
      elsif method_name == "to_u64_bits"
        bitcast_fn = "w_float_to_u64_bits"
      if bitcast_fn != nil && args.size() == 1
        arg_val = lower_expression(ctx, args[0])
        arg_reg = ensure_i64_value(wfn, arg_val)
        temp = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, nil, [arg_reg], nil, nil, bitcast_fn, nil, nil, temp)
        return typed_value(:i64, temp)

  :not_lowered
