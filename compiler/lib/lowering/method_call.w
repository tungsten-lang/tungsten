# Lowering / method_call — receiver-method dispatch (`recv.method(args)`).
#
# The counterpart to lower_call (bare / implicit-self calls), extracted from
# calls.w for size. Handles operator-overload dispatch, typed-value overloads,
# universal methods (.class etc.), inline iterators, intrinsics, and
# user-method dispatch. Shares a flat namespace with calls.w, so the mutual
# lower_call <-> lower_method_call dispatch resolves at merge.
#
# This file deliberately has no `use` directives — see pass_registry.w.

# math_intrinsic_runtime_name and the shared Math-intrinsic call lowering
# moved to lowering/ops.w so lower_call (calls.w, earlier in the worker
# chain) can reach them for `use math/globals` alias calls.

# The guards of lower_method_call live in the receiver_*.w workers above this one, by family.
# Each family function returns :not_lowered for a call that is not its own.

-> lower_method_call(ctx, node)
  method_name = node.name
  recv_node = node.receiver

  lowered = lower_contract_call(ctx, node, recv_node)
  return lowered if lowered != :not_lowered
  lowered = lower_rewritten_call(ctx, node, recv_node)
  return lowered if lowered != :not_lowered

  # Range-elision (#49): if recv is a :var with a stashed range-literal
  # binding, substitute the range expression so the with-loop fast path
  # at `range.each` fires directly. The Range allocation from `r = (0...n)`
  # is left in place (eliding the assign would require escape analysis),
  # but the .each call avoids dispatching on the heap range and instead
  # iterates inline with the original bounds.
  if recv_node != nil && method_name == "each" && node.block != nil && ast_kind(recv_node) == :var && ctx[:range_bindings] != nil && ctx[:range_bindings][recv_node.name] != nil
    recv_node = ctx[:range_bindings][recv_node.name]

  recv_type = receiver_static_type(ctx, recv_node)
  lowered = lower_raw_view_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered
  lowered = lower_number_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered

  if recv_type == :array && call_has_ast_block?(node) && (node.args == nil || node.args.size() == 0) && inline_array_iterator_method?(method_name)
    inlined = lower_inline_array_iterator_call(ctx, recv_node, method_name, node.block)
    if inlined != nil
      return inlined

  if recv_node != nil && method_name == "each" && node.block != nil
    # Rewrite bare `$field` var receivers (the syntax
    # the .each iteration in core/{small,big,}_array.w each-bodies uses)
    # into :view_field nodes so the integer-iteration shortcut below
    # fires. Without this, `$size -> &(self[i])` dispatches `int.each(closure)`
    # and crashes with "undefined method 'each' for Integer".
    if ast_kind(recv_node) == :var && recv_node.name.starts_with?("$") && ctx[:class_name] != nil
      field = recv_node.name.slice(1, recv_node.name.size() - 1)
      info = view_field_info(ctx, field)
      if info != nil
        recv_node = Tungsten:AST:ViewField.new(field)
    recv_type = receiver_static_type(ctx, recv_node)

  lowered = lower_iterator_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered
  lowered = lower_named_receiver_call(ctx, node, recv_node)
  return lowered if lowered != :not_lowered
  lowered = lower_range_call(ctx, node, recv_node)
  return lowered if lowered != :not_lowered

  recv_type = direct_receiver_type(ctx, recv_node)
  lowered = lower_universal_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered
  lowered = lower_text_or_hash_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered
  lowered = lower_array_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered
  lowered = lower_packed_array_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered
  lowered = lower_typed_array_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered
  lowered = lower_string_search_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered
  lowered = lower_specialized_call(ctx, node, recv_node, recv_type)
  return lowered if lowered != :not_lowered

  lower_dynamic_method_call(ctx, node, recv_node, recv_type)

# The type that decides direct dispatch, from recorded facts only: no guess for other receivers.
-> direct_receiver_type(ctx, recv_node)
  recv_type = nil
  if recv_node != nil && ast_kind(recv_node) == :var
    recv_type = ctx[:var_types][recv_node.name]
    # A module-level typed array read inside a fn or method (`TAB[i]`) has
    # its single static type recorded at top level; take the inline path.
    once = ctx[:mod][:top_level_assign_once]
    if recv_type == nil && ctx[:func][:name] != "main" && once != nil && once[recv_node.name] == true
      top_t = receiver_static_type(ctx, recv_node)
      if is_typed_array_type?(top_t)
        recv_type = top_t
  elsif recv_node != nil && ast_kind(recv_node) == :parg
    recv_type = ctx[:var_types]["__arg" + recv_node.index.to_s()]
  elsif recv_node != nil && ast_kind(recv_node) == :self_ref
    # Transitive composition. Inside a specialized method, __self
    # carries the variant type so self.foo() inside re-specializes foo.
    recv_type = ctx[:var_types]["__self"]
  elsif recv_node != nil && ast_kind(recv_node) == :ivar && ctx[:class_name] != nil
    # self.@arr.method() (gap #2) — look up the ivar's recorded
    # type from the class-level pre-pass. nil here means either the ivar
    # was never written with an inferable type, or had conflicting writes
    # (so we bail to runtime dispatch, which is correct behavior).
    class_ivars = ctx[:mod][:ivar_types][ctx[:class_name]]
    if class_ivars != nil
      recv_type = class_ivars[recv_node.name]
  recv_type

# Everything the families refuse: evaluate the receiver and the arguments, then the most direct
# dispatch that the closed world or the inline cache allows.
-> lower_dynamic_method_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name

  receiver_val = lower_expression(ctx, recv_node)
  # Only an already unboxed machine integer is proof here. Its box could
  # promote to BigInt, so require the conversion on both classes to be Core.
  if method_name == "to_f" && node.block == nil && node.args.size() == 0 && receiver_val[:type] in (:raw_i64 :raw_int)
    if (ctx[:mod][:method_tables_locked] == true || ctx[:mod][:auto_closed_world_devirt] == true) && core_operator_untouched?(ctx[:mod], "Int", "to_f") && core_operator_untouched?(ctx[:mod], "Integer", "to_f") && core_operator_untouched?(ctx[:mod], "BigInt", "to_f") && core_operator_untouched?(ctx[:mod], "Number", "to_f")
      temp = next_temp(wfn)
      emit_wire_sitofp_i64_f64(wfn, temp, receiver_val[:value])
      return typed_value(:raw_f64, temp)
  receiver_reg = ensure_i64_value(wfn, receiver_val)

  # Lower args
  call_args = node.args
  n_call_args = call_args.size()
  arg_regs = []
  i = 0
  while i < n_call_args
    val = lower_expression(ctx, call_args[i])
    arg_regs.push(ensure_i64_value(wfn, val))
    i += 1

  # A dynamic iterator may invoke its callback many times. A break
  # exits this call, while a return still targets the enclosing method.
  blk = node.block
  if blk != nil && is_ast_node?(blk)
    materialize_bindings(ctx)
    leave = open_block_break(ctx, blk, method_name == "each" && n_call_args == 0 ? receiver_reg : w_nil.to_s())
    if n_call_args == 0 && guarded_array_block?(ctx, method_name, blk)
      iter = {receiver: receiver_reg, node: node, selector: method_name}
      return close_block_break(ctx, leave, lower_block_closure(ctx, blk, iterator_block_param_types(recv_type, method_name), false, block_break_frame(leave), iter))
    closure_tv = lower_block_closure(ctx, blk, iterator_block_param_types(recv_type, method_name), call_keeps_block?(ctx, node), block_break_frame(leave))
    closure_reg = ensure_i64_value(wfn, closure_tv)
    arg_regs.push(closure_reg)
    if leave != nil
      return close_block_break(ctx, leave, typed_value(:i64, emit_dynamic_send(ctx, node, receiver_reg, method_name, arg_regs)))

  # Once runtime method registration is closed, flow-sensitive exact receiver
  # sets are permanent dispatch proofs. A singleton or a set whose classes all
  # inherit the same worker becomes one direct call. Two-to-four distinct
  # targets become an exhaustive class decision with direct-call arms. Stable
  # compatible `self` facts retain the hierarchy-wide same-target proof.
  # Unknown/widened incompatible facts keep ordinary IC dispatch.
  core_guard = nil
  closed_world_methods = ctx[:mod][:method_tables_locked] == true || ctx[:mod][:auto_closed_world_devirt] == true
  if closed_world_methods && node.block == nil
    core_fact = receiver_core_tagged_class_fact(ctx, recv_type)
    if core_fact != nil
      core_fn = locked_direct_method_fn(ctx[:mod], core_fact[:class_name], method_name, n_call_args)
      if core_fn != nil
        core_intrinsic = core_tagged_spaceship_intrinsic?(ctx, node, method_name, core_fn)
        # BigInt#abs from Core is an O(1) alias flip; call the runtime alias
        # entry instead of the compiled source worker.
        if core_fact[:class_name] == "BigInt" && method_name == "abs" && n_call_args == 0 && env("TUNGSTEN_BIGINT_TYPED_ABS") != "0" && core_operator_untouched?(ctx[:mod], "BigInt", "abs")
          core_fn = "w_bigint_abs_alias"
        core_guard = emit_core_tag_guard_fast_arm(ctx, node, receiver_reg, arg_regs, core_fn, core_fact[:entry], core_intrinsic)
  if core_guard == nil && closed_world_methods && node.block == nil
    locked_fact = receiver_flow_class_fact(ctx, node)
    if locked_fact == nil
      locked_fact = receiver_source_class_fact(ctx, recv_node)
    if locked_fact != nil && locked_fact[:stable] == true
      targets = locked_class_set_targets(ctx[:mod], locked_fact, method_name, n_call_args)
      if targets == nil && locked_fact[:certainty] == :exact
        check_instance_method_arity(ctx, node, locked_fact, method_name, n_call_args)
      if targets != nil && targets.size() > 0
        if targets.size() == 1 || locked_targets_share_fn?(targets)
          return emit_locked_direct_method_call(ctx, node, receiver_reg, arg_regs, targets[0][:fn_name])
        if locked_fact[:certainty] == :exact
          return emit_locked_class_set_call(ctx, node, receiver_reg, arg_regs, targets)

  method_name_tv = lower_string(ctx, Tungsten:AST:String.new(method_name))
  method_name_val = ensure_i64_value(wfn, method_name_tv)

  temp_args_val = next_temp(wfn)
  temp = next_temp(wfn)

  ic_id = ctx[:mod][:next_ic]
  ctx[:mod][:next_ic] = ic_id + 1

  scalar_source_argc1 = false
  scalar_source_argc2 = false
  scalar_source_arity = arg_regs.size()
  if (scalar_source_arity == 1 || scalar_source_arity == 2) && recv_node != nil && ast_kind(recv_node) == :ivar && ctx[:class_name] != nil
    exact_ivars = ctx[:mod][:exact_source_ivar_types][ctx[:class_name]]
    source_class_name = nil
    if exact_ivars != nil
      source_class_name = exact_ivars[recv_node.name]
    source_class = ctx[:mod][:known_classes][source_class_name]
    if source_class != nil && is_ast_node?(source_class) && ast_kind(source_class) == :class_def
      own_method = ctx[:mod][:class_method_asts][source_class_name + "." + method_name + "/" + scalar_source_arity.to_s()]
      if scalar_source_arity == 1
        scalar_source_argc1 = own_method != nil
      else
        scalar_source_argc2 = own_method != nil

  # Guarded devirtualization: when the receiver's exact class is statically
  # known (a local assigned `C.new(...)`, or an ivar with a conflict-free
  # exact-class fact) and C defines a plain-signature method for this exact
  # arity (class_method_fn_names — filled only for devirt-safe shapes), emit
  # a class-id-guarded direct call with the IC dispatch as the fallback arm.
  # The runtime guard (instance subtag + class_id equality against @class.C)
  # makes any staleness in the static fact harmless: nil, a reassigned
  # local, or a SUBCLASS instance simply fails the guard and dispatches
  # through the IC exactly as before.
  devirt_fn = nil
  devirt_class = nil
  construct_fn = nil
  construct_class = nil
  if node.block == nil && recv_node != nil && is_ast_node?(recv_node)
    cmod = ctx[:mod]
    exact_cls = nil
    rk2 = ast_kind(recv_node)
    class_fact = receiver_source_class_fact(ctx, recv_node)
    if class_fact != nil
      exact_cls = class_fact[:class_name]
    if rk2 in (:var :parg)
      # A declared source-class parameter is also a useful speculative exact
      # class.  The direct arm below remains guarded by the receiver's runtime
      # class id, so an untyped caller, a subclass, or a deliberately widened
      # value simply takes the ordinary IC fallback.  This matters for small
      # fixed numeric types: inside `*/1(Mat3)`, `@1.elements` used to pay a
      # cached method send even though the overload signature already named
      # Mat3.  The guarded accessor can inline to one indexed ivar load.
      if exact_cls == nil && ctx[:var_types] != nil
        declared_key = recv_node.name
        if rk2 == :parg
          declared_key = "__arg" + recv_node.index.to_s()
        declared_cls = ctx[:var_types][declared_key]
        if declared_cls != nil
          # Force a plain String: Symbol#to_s values do not compare/hash like
          # literal strings in the self-hosted runtime (the same boundary
          # normalize_type_symbol documents), while known_classes is keyed by
          # ordinary source-name strings.
          declared_name = "" + declared_cls.to_s()
          # Generic method signatures retain their source spelling (`Mat3`)
          # after the owning class is specialized (`Mat3$f64`).  Use the
          # current specialization as the guarded candidate; a differently
          # specialized argument fails the class-id test and dispatches
          # normally.
          if ctx[:class_name] != nil && ctx[:class_name].starts_with?(declared_name + "$")
            declared_name = ctx[:class_name]
          if normal_source_instance_class?(cmod, declared_name)
            exact_cls = declared_name
    elsif rk2 == :ivar && ctx[:class_name] != nil
      exact_ivars2 = cmod[:exact_source_ivar_types][ctx[:class_name]]
      if exact_ivars2 != nil
        exact_cls = exact_ivars2[recv_node.name]
    if exact_cls != nil
      dfn = cmod[:class_method_fn_names][exact_cls + "." + method_name + "/" + n_call_args.to_s()]
      if dfn != nil
        devirt_fn = dfn
        devirt_class = exact_cls

    # `class.new(...)` inside a source method preserves subclasses by using
    # the receiver's runtime class.  For the overwhelmingly common exact-class
    # case, guard that class value against the current source class, allocate
    # directly, and call a plain initializer worker.  A subclass receiver, a
    # static `.new` override, an inherited non-plain initializer, or any stale
    # compiler fact retains the ordinary constructor IC path.
    #
    # `Cls.new(...)` on a class NAME takes the same guarded arm: the receiver
    # is the load of that very class, so the guard is a tautology and the
    # allocation is visible to the ownership pass as a fresh producer
    # (ownership.w construct_producer_class) — the way loop temporaries such
    # as `Pt.new(i, i + 1)` become freeable at scope exit instead of leaking
    # one WObject per iteration.
    construct_owner = nil
    if method_name == "new" && node.block == nil
      if rk2 == :var && recv_node.name == "class" && ctx[:class_name] != nil && normal_source_instance_class?(cmod, ctx[:class_name])
        construct_owner = ctx[:class_name]
      elsif rk2 == :class_ref && recv_node.name != nil
        construct_owner = resolve_exact_source_class_name(cmod, ctx[:class_name], recv_node.name)
    if construct_owner != nil
      static_new = false
      scan_class = construct_owner
      guard = 0
      class_static_new = cmod[:class_static_new]
      super_names = cmod[:class_super_names]
      while scan_class != nil && guard < 64
        if class_static_new[scan_class] == true
          static_new = true
          break
        scan_class = super_names[scan_class]
        guard += 1
      ctor_owner = construct_owner
      guard = 0
      ctor_fn_names = cmod[:class_constructor_fn_names]
      new_arity_suffix = ".new/" + n_call_args.to_s()
      while !static_new && ctor_owner != nil && guard < 64
        ctor_fn = ctor_fn_names[ctor_owner + new_arity_suffix]
        if ctor_fn != nil
          construct_fn = ctor_fn
          construct_class = ctor_owner
          break
        ctor_owner = super_names[ctor_owner]
        guard += 1

  wire_record_dynamic_method_call(wfn, method_name, arg_regs.size())
  call_inst = wire_make_call_method_i64(arg_regs, construct_class, construct_fn, devirt_class, devirt_fn, ic_id, method_name_val, receiver_reg, scalar_source_argc1, scalar_source_argc2, node.col, node.line, temp, temp_args_val)
  if closed_world_methods && node.block == nil && construct_fn == nil && devirt_fn == nil && !scalar_source_argc1 && !scalar_source_argc2
    if node.args != nil && node.args.size() > 0 && is_ast_node?(node.args[0]) && ast_kind(node.args[0]) == :symbol
      if method_name == "\[]" && arg_regs.size() == 1 && core_operator_untouched?(ctx[:mod], "Hash", method_name)
        wire_set(call_inst, :sym_idx_get, true)
      elsif method_name == "\[]=" && arg_regs.size() == 2 && core_operator_untouched?(ctx[:mod], "Hash", method_name)
        wire_set(call_inst, :sym_idx_set, true)
    if wire_get(call_inst, :sym_idx_get) != true && wire_get(call_inst, :sym_idx_set) != true
      if method_name == "\[]" && arg_regs.size() == 1 && core_operator_untouched?(ctx[:mod], "Array", method_name) && core_operator_untouched?(ctx[:mod], "Hash", method_name)
        wire_set(call_inst, :fast_builtin, :idx_get)
      elsif method_name == "\[]=" && arg_regs.size() == 2 && core_operator_untouched?(ctx[:mod], "Array", method_name) && core_operator_untouched?(ctx[:mod], "Hash", method_name)
        wire_set(call_inst, :fast_builtin, :idx_set)
      elsif method_name == "size" && arg_regs.size() == 0 && core_operator_untouched?(ctx[:mod], "Array", "size") && core_operator_untouched?(ctx[:mod], "Hash", "size") && core_operator_untouched?(ctx[:mod], "String", "size")
        wire_set(call_inst, :fast_builtin, :size)
      elsif method_name == "push" && arg_regs.size() == 1 && core_operator_untouched?(ctx[:mod], "Array", "push")
        wire_set(call_inst, :fast_builtin, :push)
      elsif method_name == "to_s" && arg_regs.size() == 0 && core_operator_untouched?(ctx[:mod], "Object", "to_s") && core_operator_untouched?(ctx[:mod], "String", "to_s") && core_operator_untouched?(ctx[:mod], "Int", "to_s") && core_operator_untouched?(ctx[:mod], "Integer", "to_s") && core_operator_untouched?(ctx[:mod], "Symbol", "to_s") && core_operator_untouched?(ctx[:mod], "StringBuffer", "to_s") && core_operator_untouched?(ctx[:mod], "Nil", "to_s") && core_operator_untouched?(ctx[:mod], "Boolean", "to_s") && core_operator_untouched?(ctx[:mod], "True", "to_s") && core_operator_untouched?(ctx[:mod], "False", "to_s") && core_operator_untouched?(ctx[:mod], "BigInt", "to_s")
        wire_set(call_inst, :fast_builtin, :to_s)
      elsif method_name == "to_i" && arg_regs.size() == 0 && node.block == nil && core_operator_untouched?(ctx[:mod], "String", "to_i") && env("TUNGSTEN_STRING_TYPED_CONVERT") != "0"
        wire_set(call_inst, :fast_builtin, :to_i)
      elsif method_name == "has_key?" && arg_regs.size() == 1 && core_operator_untouched?(ctx[:mod], "Hash", "has_key?")
        wire_set(call_inst, :fast_builtin, :has_key)
      elsif method_name == "keys" && arg_regs.size() == 0 && core_operator_untouched?(ctx[:mod], "Hash", "keys")
        wire_set(call_inst, :fast_builtin, :keys)
      elsif method_name == "empty?" && arg_regs.size() == 0 && core_operator_untouched?(ctx[:mod], "Array", "empty?") && core_operator_untouched?(ctx[:mod], "Hash", "empty?") && core_operator_untouched?(ctx[:mod], "String", "empty?")
        wire_set(call_inst, :fast_builtin, :empty)
      elsif method_name == "starts_with?" && arg_regs.size() == 1 && core_operator_untouched?(ctx[:mod], "String", "starts_with?")
        wire_set(call_inst, :fast_builtin, :starts_with)
      elsif method_name == "ends_with?" && arg_regs.size() == 1 && core_operator_untouched?(ctx[:mod], "String", "ends_with?")
        wire_set(call_inst, :fast_builtin, :ends_with)
      elsif method_name == "slice" && arg_regs.size() == 2 && core_operator_untouched?(ctx[:mod], "String", "slice") && core_operator_untouched?(ctx[:mod], "Array", "slice")
        wire_set(call_inst, :fast_builtin, :slice2)
      elsif method_name == "byte_at" && arg_regs.size() == 1 && core_operator_untouched?(ctx[:mod], "String", "byte_at")
        wire_set(call_inst, :fast_builtin, :byte_at)
      elsif method_name == "strip" && arg_regs.size() == 0 && core_operator_untouched?(ctx[:mod], "String", "strip")
        wire_set(call_inst, :fast_builtin, :strip)
      elsif method_name == "index" && arg_regs.size() == 1 && core_operator_untouched?(ctx[:mod], "String", "index") && core_operator_untouched?(ctx[:mod], "Array", "index")
        wire_set(call_inst, :fast_builtin, :index)
      elsif method_name == "abs" && arg_regs.size() == 0 && core_operator_untouched?(ctx[:mod], "Int", "abs") && core_operator_untouched?(ctx[:mod], "Integer", "abs") && core_operator_untouched?(ctx[:mod], "Float", "abs") && core_operator_untouched?(ctx[:mod], "Number", "abs") && core_operator_untouched?(ctx[:mod], "Real", "abs")
        wire_set(call_inst, :fast_builtin, :abs)
  current_block(wfn)[:instructions].push(call_inst)
  # A generated `- data` array accessor has a representation-preserving
  # contract. The send remains overridable, so verify the returned storage
  # width once before carrying that declared type into `b = @1.elements;
  # b[i]`; this keeps subclasses safe without paying dispatch per element.
  if recv_type != nil && n_call_args == 0 && ctx[:mod][:view_layouts] != nil
    recv_layout = ctx[:mod][:view_layouts][recv_type.to_s()]
    if recv_layout != nil
      recv_field = recv_layout[method_name]
      if recv_field != nil && recv_field[:type] != nil
        recv_array_etype = array_hint_element_type(recv_field[:type])
        if recv_array_etype == "f32" || recv_array_etype == "f64"
          checked = guard_typed_array_arg(ctx, temp, recv_field[:type], nil, recv_type.to_s() + "#" + method_name, 0)
          return core_guard_finish(ctx, core_guard, typed_value(typed_array_etype_to_sym(recv_array_etype), checked))
  core_guard_finish(ctx, core_guard, typed_value(:i64, temp))

# Nested loops and callbacks own their own breaks.

# Nested loops and callbacks own their own breaks.
-> each_body_break?(node, leaving = :break, with_value = false)
  if node == nil
    return false
  if type(node) == "Array"
    i = 0
    while i < node.size()
      if each_body_break?(node[i], leaving, with_value)
        return true
      i += 1
    return false
  if !is_ast_node?(node)
    return false
  kind = ast_kind(node)
  if kind == leaving && (!with_value || ast_get(node, :value) != nil)
    return true
  if kind in (:while :with :parallel_with :block :lambda :method_def :fn_def)
    return false
  each_body_break?(ast_children_nested(node), leaving, with_value)

-> next_with_value?(body)
  each_body_break?(body, :next, true)

# A `break` in a block ends the call that the block belongs to, which then
# gives `value`: nil, or for `each` its receiver. It leaves through the
# non-local exit of `return`, scoped to this one call. Nil when the block has
# no such break; else its `:frame` goes to lower_block_closure, and the
# result of the call through close_block_break.
-> open_block_break(ctx, block, value = "0")
  if block == nil || !is_ast_node?(block) || !each_body_break?(block.body)
    return nil
  wfn = ctx[:func]
  buf = next_temp(wfn)
  frame = next_temp(wfn)
  name = "#block_break" + frame
  slot = ensure_var_slot(wfn, name)
  result = ensure_var_slot(wfn, "#block_result" + frame)
  emit_wire_store_i64(wfn, result, value)
  emit_wire_call_direct_ptr(wfn, [], "w_block_return_push", buf)
  emit_wire_call_direct_i64_ptr1(wfn, buf, "w_block_return_bits", frame)
  emit_wire_store_i64(wfn, slot, frame)
  sj = next_temp(wfn)
  emit_wire_setjmp(wfn, buf, sj)
  normal = next_temp(wfn)
  emit_wire_icmp_eq_i32(wfn, sj, "0", normal)
  body = next_label(wfn, "block.call")
  done = next_label(wfn, "block.done")
  emit_wire_cond_br(wfn, normal, done, nil, body)
  start_block(wfn, body)
  {frame: name, buf: buf, result: result, done: done}

-> close_block_break(ctx, leave, tv)
  if leave == nil
    return tv
  wfn = ctx[:func]
  emit_wire_store_i64(wfn, leave[:result], ensure_i64_value(wfn, tv))
  emit_wire_br(wfn, leave[:done], nil, nil)
  start_block(wfn, leave[:done])
  emit_wire_call_direct_void_ptr1(wfn, leave[:buf], "w_block_return_pop")
  value = next_temp(wfn)
  emit_wire_load_i64(wfn, leave[:result], value)
  typed_value(:i64, value)

-> block_break_frame(leave)
  leave == nil ? nil : leave[:frame]
