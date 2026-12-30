# Lowering / control_flow — control flow and exception handling.
# Includes if / while / for / with / return / break / next /
# case / case-value / begin-rescue-ensure / raise.
#
# Depends on pass_registry.w, types.w, ops.w, blocks.w. This file
# deliberately has no `use` directives — see pass_registry.w.


# -- Control flow --

-> lower_if(ctx, node)
  wfn = ctx[:func]

  # Constant-fold the condition. `if true` (and `unless false`, which
  # the parser desugars to `if !false`) lowers to just the then body
  # with no branch at all. `if false` skips straight to the else body
  # (or the first elsif if no else). Folding only kicks in when the
  # condition is a literal — runtime conditions take the existing path.
  static_cond = static_bool_value(node.condition)

  if static_cond == :true
    # Lower then body inline, skip elsif/else entirely.
    then_recycle_depth = wfn[:scope_recycle_stack].size()
    then_sid = next_scope_id(wfn)
    emit_scope_push(wfn, then_sid, node.then_body)
    lower_program(ctx, node.then_body)
    if !block_terminated(wfn)
      materialize_bindings(ctx)
      emit_scope_pop(wfn, then_sid)
    else
      restore_recycle_scope_depth(wfn, then_recycle_depth)
    return nil

  if static_cond == :false
    # Skip then body. If there are elsif clauses, the next one becomes
    # the new top-level if; otherwise lower else_body if present.
    if node.elsif_clauses != nil && node.elsif_clauses.size() > 0
      first = node.elsif_clauses[0]
      rest = []
      ri = 1
      while ri < node.elsif_clauses.size()
        rest.push(node.elsif_clauses[ri])
        ri += 1
      new_node = Tungsten:AST:If.new(first[0], first[1], rest, node.else_body)
      return lower_if(ctx, new_node)
    if node.else_body != nil && node.else_body.size() > 0
      else_recycle_depth = wfn[:scope_recycle_stack].size()
      else_sid = next_scope_id(wfn)
      emit_scope_push(wfn, else_sid, node.else_body)
      lower_program(ctx, node.else_body)
      if !block_terminated(wfn)
        materialize_bindings(ctx)
        emit_scope_pop(wfn, else_sid)
      else
        restore_recycle_scope_depth(wfn, else_recycle_depth)
    return nil

  # Snapshot the bindings valid on entry, and the set of vars assigned in ANY
  # branch. The merge block below is reached only via non-terminating paths, so
  # a var NOT assigned in any branch keeps its entry binding — its defining
  # register dominates the merge. Restoring these at the merge stops a
  # terminating branch's `ctx[:bindings] = {}` (or materialize_bindings' reset)
  # from dropping a typed param's binding: without the binding the param loses
  # its raw-int type and a later use mis-unboxes it (w_to_i64 on a raw param →
  # "expected int, got singleton") — the same class as the while-loop bug.
  pre_if_bindings = {}
  if ctx[:bindings] != nil
    pbk = ctx[:bindings].keys()
    pbi = 0
    while pbi < pbk.size()
      pre_if_bindings[pbk[pbi]] = ctx[:bindings][pbk[pbi]]
      pbi += 1
  if_assigned = {}
  scan_assigns_for_params(node.then_body, if_assigned)
  scan_assigns_for_params(node.else_body, if_assigned)
  if node.elsif_clauses != nil
    eci = 0
    while eci < node.elsif_clauses.size()
      scan_assigns_for_params(node.elsif_clauses[eci][1], if_assigned)
      eci += 1

  cond = lower_expression(ctx, node.condition)

  # If condition is already i1 (from inline comparison), use directly
  if cond[:type] == :i1
    cond_bool = cond[:value]
  else
    cond_reg = ensure_i64_value(wfn, cond)
    cond_bool = next_temp(wfn)
    emit_wire_truthy_inline(wfn, cond_bool, cond_reg)

  # A binding created by the condition (`if (m = f(x)) > 0`) must be spilled
  # before the branch, or a terminating then-arm drops it and the other paths
  # read the slot uninitialized (see lower_if_expr).
  materialize_bindings(ctx)

  then_label = next_label(wfn, "if.then")
  else_label = next_label(wfn, "if.else")
  end_label = next_label(wfn, "if.end")

  has_else = node.else_body != nil && node.else_body.size() > 0
  has_elsif = node.elsif_clauses != nil && node.elsif_clauses.size() > 0

  if has_else || has_elsif
    emit_wire_cond_br(wfn, cond_bool, else_label, nil, then_label)
  else
    emit_wire_cond_br(wfn, cond_bool, end_label, nil, then_label)

  # Then branch.
  #
  # If the branch terminates early (via return / raise / unreachable
  # signal), the bindings established inside the branch must NOT leak
  # into the merge block. Clear ctx[:bindings] on termination. If the
  # branch doesn't terminate, materialize_bindings already resets
  # ctx[:bindings] to {} internally (wire.w:1799), so either path
  # leaves ctx[:bindings] clean for the next branch / merge.
  start_block(wfn, then_label)
  then_recycle_depth = wfn[:scope_recycle_stack].size()
  then_sid = next_scope_id(wfn)
  emit_scope_push(wfn, then_sid, node.then_body)
  lower_program(ctx, node.then_body)
  if !block_terminated(wfn)
    materialize_bindings(ctx)
    emit_scope_pop(wfn, then_sid)
    emit_wire_br(wfn, end_label, nil, nil)
  else
    ctx[:bindings] = {}
    restore_recycle_scope_depth(wfn, then_recycle_depth)

  # Elsif branches
  if has_elsif
    current_else = else_label
    i = 0
    while i < node.elsif_clauses.size()
      clause = node.elsif_clauses[i]
      start_block(wfn, current_else)
      ec = lower_expression(ctx, clause[0])
      # If the elsif condition already produced an i1 (inline comparison),
      # branch on it directly — avoid the i1 → nanbox_bool → icmp ugt 1
      # round trip that ensure_i64_value + truthy_inline would emit.
      if ec[:type] == :i1
        eb = ec[:value]
      else
        ec_reg = ensure_i64_value(wfn, ec)
        et = next_temp(wfn)
        emit_wire_truthy_inline(wfn, et, ec_reg)
        eb = et

      ethen_label = next_label(wfn, "elsif.then")
      if i + 1 < node.elsif_clauses.size()
        next_else = next_label(wfn, "elsif.else")
      elsif has_else
        next_else = next_label(wfn, "else")
      else
        next_else = end_label

      materialize_bindings(ctx)
      emit_wire_cond_br(wfn, eb, next_else, nil, ethen_label)

      start_block(wfn, ethen_label)
      elsif_recycle_depth = wfn[:scope_recycle_stack].size()
      elsif_sid = next_scope_id(wfn)
      emit_scope_push(wfn, elsif_sid, clause[1])
      lower_program(ctx, clause[1])
      if !block_terminated(wfn)
        materialize_bindings(ctx)
        emit_scope_pop(wfn, elsif_sid)
        emit_wire_br(wfn, end_label, nil, nil)
      else
        ctx[:bindings] = {}
        restore_recycle_scope_depth(wfn, elsif_recycle_depth)

      current_else = next_else
      i += 1

    # Else branch after elsifs
    if has_else
      start_block(wfn, current_else)
      else_recycle_depth = wfn[:scope_recycle_stack].size()
      else_sid = next_scope_id(wfn)
      emit_scope_push(wfn, else_sid, node.else_body)
      lower_program(ctx, node.else_body)
      if !block_terminated(wfn)
        materialize_bindings(ctx)
        emit_scope_pop(wfn, else_sid)
        emit_wire_br(wfn, end_label, nil, nil)
      else
        ctx[:bindings] = {}
        restore_recycle_scope_depth(wfn, else_recycle_depth)
  elsif has_else
    # Simple if/else
    start_block(wfn, else_label)
    else_recycle_depth = wfn[:scope_recycle_stack].size()
    else_sid = next_scope_id(wfn)
    emit_scope_push(wfn, else_sid, node.else_body)
    lower_program(ctx, node.else_body)
    if !block_terminated(wfn)
      materialize_bindings(ctx)
      emit_scope_pop(wfn, else_sid)
      emit_wire_br(wfn, end_label, nil, nil)
    else
      ctx[:bindings] = {}
      restore_recycle_scope_depth(wfn, else_recycle_depth)

  start_block(wfn, end_label)

  # Restore entry bindings for vars untouched by every branch (see the snapshot
  # above). Vars assigned in a branch are materialized to slots and resolve via
  # var_slots; everything else keeps its still-valid entry binding, preserving
  # e.g. a typed param's raw-int type across the if.
  merged = {}
  mbk = pre_if_bindings.keys()
  mbi = 0
  while mbi < mbk.size()
    mname = mbk[mbi]
    if if_assigned[mname] == nil
      merged[mname] = pre_if_bindings[mname]
    mbi += 1
  ctx[:bindings] = merged
  nil

-> lower_if_expr(ctx, node, result_machine_type = nil)
  wfn = ctx[:func]

  # A machine-typed conditional must merge raw branch values directly. Boxing
  # each arm and unboxing after the merge is both semantically unnecessary and
  # especially costly in arithmetic helpers where the conditional is inlined.
  result_var = "__if_expr." + next_label(wfn, "ie")
  is_float_if = result_machine_type in (:f64 :float :f32)
  if is_float_if
    result_ptr = ensure_var_slot(wfn, result_var, float_slot_type(result_machine_type))
    emit_float_store(wfn, result_machine_type, result_ptr, "0.0")
  elsif result_machine_type != nil
    result_ptr = ensure_var_slot(wfn, result_var, machine_slot_type(result_machine_type))
    emit_machine_store(wfn, result_machine_type, result_ptr, "0")
  else
    result_ptr = ensure_var_slot(wfn, result_var)
    # Initialize an ordinary value conditional to nil.
    emit_wire_store_i64(wfn, result_ptr, w_nil.to_s())

  cond = lower_expression(ctx, node.condition)
  if cond[:type] == :i1
    cond_bool = cond[:value]
  else
    cond_reg = ensure_i64_value(wfn, cond)
    cond_bool = next_temp(wfn)
    emit_wire_truthy_inline(wfn, cond_bool, cond_reg)

  # Spill live bindings before the branch. Each arm ends with
  # materialize_bindings, which resets ctx[:bindings]; a binding still live
  # here (a local assigned from a call just before a tail ternary, or inside
  # the condition) would otherwise be stored only on the first arm's path and
  # read uninitialized on the others. Most callers spill before lowering the
  # condition; this also covers the typed-return tail path and assignments
  # inside the condition.
  materialize_bindings(ctx)

  then_label = next_label(wfn, "ie.then")
  else_label = next_label(wfn, "ie.else")
  end_label = next_label(wfn, "ie.end")

  has_else = node.else_body != nil && node.else_body.size() > 0
  has_elsif = node.elsif_clauses != nil && node.elsif_clauses.size() > 0
  end_reachable = false

  if has_else || has_elsif
    emit_wire_cond_br(wfn, cond_bool, else_label, nil, then_label)
  else
    emit_wire_cond_br(wfn, cond_bool, end_label, nil, then_label)
    end_reachable = true

  # Then branch — lower body, store last expression as result
  start_block(wfn, then_label)
  then_body = node.then_body
  if then_body != nil && then_body.size() > 0
    lower_if_expr_body(ctx, wfn, then_body, result_ptr, result_machine_type)
  materialize_bindings(ctx)
  if !block_terminated(wfn)
    emit_wire_br(wfn, end_label, nil, nil)
    end_reachable = true

  # Elsif branches
  if has_elsif
    current_else = else_label
    i = 0
    while i < node.elsif_clauses.size()
      clause = node.elsif_clauses[i]
      start_block(wfn, current_else)
      ec = lower_expression(ctx, clause[0])
      # If the elsif condition already produced an i1 (inline comparison),
      # branch on it directly — avoid the i1 → nanbox_bool → icmp ugt 1
      # round trip that ensure_i64_value + truthy_inline would emit.
      if ec[:type] == :i1
        eb = ec[:value]
      else
        ec_reg = ensure_i64_value(wfn, ec)
        et = next_temp(wfn)
        emit_wire_truthy_inline(wfn, et, ec_reg)
        eb = et

      ethen_label = next_label(wfn, "ie.ethen")
      if i + 1 < node.elsif_clauses.size()
        next_else = next_label(wfn, "ie.eelse")
      elsif has_else
        next_else = next_label(wfn, "ie.else")
      else
        next_else = end_label

      materialize_bindings(ctx)
      emit_wire_cond_br(wfn, eb, next_else, nil, ethen_label)
      if next_else == end_label
        end_reachable = true

      start_block(wfn, ethen_label)
      clause_body = clause[1]
      if clause_body != nil && clause_body.size() > 0
        lower_if_expr_body(ctx, wfn, clause_body, result_ptr, result_machine_type)
      materialize_bindings(ctx)
      if !block_terminated(wfn)
        emit_wire_br(wfn, end_label, nil, nil)
        end_reachable = true

      current_else = next_else
      i += 1

    # Else branch after elsifs
    if has_else
      start_block(wfn, current_else)
      else_body = node.else_body
      if else_body != nil && else_body.size() > 0
        lower_if_expr_body(ctx, wfn, else_body, result_ptr, result_machine_type)
      materialize_bindings(ctx)
      if !block_terminated(wfn)
        emit_wire_br(wfn, end_label, nil, nil)
        end_reachable = true
  elsif has_else
    # Simple if/else
    start_block(wfn, else_label)
    else_body = node.else_body
    if else_body != nil && else_body.size() > 0
      lower_if_expr_body(ctx, wfn, else_body, result_ptr, result_machine_type)
    materialize_bindings(ctx)
    if !block_terminated(wfn)
      emit_wire_br(wfn, end_label, nil, nil)
      end_reachable = true

  if !end_reachable
    return typed_value(:i64, w_nil.to_s())

  start_block(wfn, end_label)
  result = next_temp(wfn)
  if result_machine_type in (:f64 :float :f32)
    emit_float_load(wfn, result_machine_type, result_ptr, result)
    return typed_value(result_machine_type == :f32 ? :raw_f32 : :raw_f64, result)
  if result_machine_type != nil
    emit_machine_load(wfn, result_machine_type, result_ptr, result)
    return typed_value(raw_machine_value_type(result_machine_type), result)
  emit_wire_load_i64(wfn, result_ptr, result)
  typed_value(:i64, result)

-> lower_if_expr_body(ctx, wfn, body, result_ptr, result_machine_type = nil)
  # Lower all but last as statements
  i = 0
  while i < body.size() - 1
    lower_statement(ctx, body[i])
    i += 1
  last = body[body.size() - 1]
  last_t = ast_kind(last)
  # If last is a statement (return, puts, while, etc.), lower as statement — no result to store
  # (:begin left OFF this list 2026-07-22: begin/rescue is a value expression)
  if result_ptr == nil || last_t in (:return :break :next :recase :puts :print :raise :while :method_def :fn_def :class_def :multi_assign :on_guard :go)
    lower_statement(ctx, last)
  elsif result_machine_type in (:f64 :float :f32)
    last_tv = lower_expression(ctx, last)
    if !block_terminated(wfn)
      last_reg = result_machine_type == :f32 ? ensure_raw_f32(wfn, last_tv) : ensure_raw_f64(wfn, last_tv)
      emit_float_store(wfn, result_machine_type, result_ptr, last_reg)
  elsif result_machine_type != nil
    # Lower under the destination type from the outset. Calling the generic
    # expression lowerer first would construct a boxed BigInt for a u64 literal
    # above INT64_MAX and then immediately unbox it at the branch merge.
    last_reg = lower_machine_int_expression(ctx, last, result_machine_type)
    if !block_terminated(wfn)
      emit_machine_store(wfn, result_machine_type, result_ptr, last_reg)
  else
    last_tv = lower_expression(ctx, last)
    if !block_terminated(wfn)
      last_reg = ensure_i64_value(wfn, last_tv)
      emit_wire_store_i64(wfn, result_ptr, last_reg)

# Returns :true / :false / nil if the AST node is a compile-time boolean.
# Handles :bool literals, :nil_lit, :int (always truthy in Tungsten),
# :float (always truthy), :string (always truthy), and :not over any of
# those — so `unless` (parser desugars to `if !cond`) and `until` (parser
# desugars to `while !cond`) inherit constant folding for free.
#
# Tungsten's truthiness rule: only `nil` and `false` are falsy. Integer
# literals (including `0`), float literals (including `0.0` and NaN),
# and string literals (including `""`) are all truthy. This is
# Ruby-style truthiness preserved across all types. Earlier versions of
# this function incorrectly folded `:int 0` to `:false` — that rule
# contradicted Tungsten's own semantics and was caught during the
# Codex plan review (2026-04-14).
-> static_bool_value(node)
  if node == nil
    return nil
  if !is_ast_node?(node)
    return nil
  t = ast_kind(node)
  case t
  when :bool
    if node.value == true
      return :true
    return :false
  when :nil_lit
    return :false
  when :int
    return :true
  when :float
    return :true
  when :string
    return :true
  when :not
    inner = static_bool_value(node.operand)
    if inner == :true
      return :false
    if inner == :false
      return :true
    return nil
  else
    nil

# Fold only a complete read-only range reduction over machine locals.
# The helper returns -1 if the representation or range needs the usual
# loop. A real sum of -1 simply takes the original loop as well.
# For a repeated reduction the inner range must be reset to the same
# constant and no other write may intervene. Addition and multiplication
# of raw i64 values agree modulo 2^64, including when the trip count wraps.
-> lower_range_sum_loop?(ctx, node, outer = nil, counter = nil, limit = nil)
  return false if ctx[:overflow_mode] != nil || node.body.size() != 2
  test = node.condition
  return false if ast_kind(test) != :binary_op || test.op != :LT
  return false if ast_kind(test.left) != :var || !(ast_kind(test.right) in (:var :int))
  bound = nil
  if ast_kind(test.right) == :var
    bound = test.right.name
    return false if ctx[:var_types][bound] != :i64
  elsif outer == nil || test.right.value <= 0 || test.right.value > 2147483647
    return false
  add = node.body[0]
  inc = node.body[1]
  return false if ast_kind(add) != :compound_assign || ast_kind(inc) != :compound_assign
  return false if add.op != :PLUS || inc.op != :PLUS || ast_kind(inc.value) != :int || inc.value.value != 1
  return false if ast_kind(add.target) != :var || ast_kind(inc.target) != :var
  call = add.value
  # The outer index can supply a different bit mask on every pass.
  # Both operand orders are equivalent for these three raw operators.
  mode = nil
  if outer != nil && ast_kind(call) == :binary_op && call.op in (:CARET :AMPERSAND :PIPE)
    mode = call.op == :CARET ? "0" : (call.op == :AMPERSAND ? "1" : "2")
    if ast_kind(call.right) == :var && call.right.name == counter
      call = call.left
    elsif ast_kind(call.left) == :var && call.left.name == counter
      call = call.right
    else
      return false
  return false if ast_kind(call) != :call || call.block != nil || call.receiver == nil
  return false if ast_kind(call.receiver) != :var || call.args.size() != 1 || ast_kind(call.args[0]) != :var
  iv = test.left.name
  sum = add.target.name
  return false if inc.target.name != iv || call.args[0].name != iv || sum == iv || sum == bound || bound == iv
  types = ctx[:var_types]
  return false if types[sum] != :i64 || types[iv] != :i64
  wfn = ctx[:func]
  return false if wfn[:var_slots][iv] == nil || wfn[:var_slots][sum] == nil
  cells = wfn[:heap_slot_names]
  return false if cells != nil && (cells[iv] || cells[sum] || (bound != nil && cells[bound]) || cells[call.receiver.name])
  receiver_type = types[call.receiver.name]
  if mode != nil
    return false if call.name != "\[]" || receiver_type != :typed_array_i64
    return false if !core_operator_untouched?(ctx[:mod], "Array", "\[]")
    helper = "w_array_range_bit_sum"
  elsif call.name == "byte_at" && receiver_type == :string
    return false if !core_operator_untouched?(ctx[:mod], "String", "byte_at")
    helper = "w_string_byte_sum"
  elsif call.name == "\[]" && receiver_type == :typed_array_u8 && outer != nil
    return false if !core_operator_untouched?(ctx[:mod], "Array", "\[]")
    helper = wire_target[:llvm_apple_m3_max] ? "__w_array_byte_sum_fast" : "w_array_byte_sum"
  else
    return false
  done = next_label(wfn, "bytes.done")
  if outer != nil
    init = outer.body[0]
    return false if ast_kind(init) != :assign || ast_kind(init.target) != :var || init.target.name != iv
    return false if init.type_hint != nil || ast_kind(init.value) != :int || init.value.value < 0 || init.value.value > 2147483647
    return false if counter == iv || counter == bound || counter == sum || limit == iv || limit == sum
    first = init.value.value.to_s()
    start_at = lv_raw_int_value(ctx, wfn, counter)
    end_at = lv_raw_int_value(ctx, wfn, limit)
    entered = next_temp(wfn)
    probe = next_label(wfn, "bytes.probe")
    emit_wire_icmp_i64(wfn, start_at, "slt", end_at, entered)
    emit_wire_cond_br(wfn, entered, done, nil, probe)
    start_block(wfn, probe)
  else
    first = lv_raw_int_value(ctx, wfn, iv)
  last = bound == nil ? test.right.value.to_s() : lv_raw_int_value(ctx, wfn, bound)
  initial = lv_raw_int_value(ctx, wfn, sum)
  str = ensure_i64_value(wfn, lower_expression(ctx, call.receiver))
  delta = next_temp(wfn)
  ok = next_temp(wfn)
  fast = next_label(wfn, "bytes.fast")
  slow = next_label(wfn, "bytes.slow")
  args = [str, first, last]
  if mode != nil
    args.push(start_at)
    args.push(end_at)
    args.push(mode)
  emit_wire_call_direct_i64(wfn, nil, args, nil, nil, helper, nil, nil, delta)
  emit_wire_icmp_i64(wfn, delta, "ne", "-1", ok)
  emit_wire_cond_br(wfn, ok, slow, nil, fast)
  start_block(wfn, fast)
  if outer != nil
    if mode == nil
      count = next_temp(wfn)
      repeated = next_temp(wfn)
      emit_wire_sub_i64(wfn, end_at, start_at, count)
      emit_wire_mul_i64(wfn, delta, count, repeated)
      delta = repeated
    emit_wire_store_i64(wfn, wfn[:var_slots][counter], end_at)
  result = next_temp(wfn)
  emit_wire_add_i64(wfn, initial, delta, result)
  emit_wire_store_i64(wfn, wfn[:var_slots][sum], result)
  emit_wire_store_i64(wfn, wfn[:var_slots][iv], last)
  emit_wire_br(wfn, done, nil, nil)
  start_block(wfn, slow)
  lower_while_core(ctx, outer == nil ? node : outer)
  emit_wire_br(wfn, done, nil, nil) if !block_terminated(wfn)
  start_block(wfn, done)
  true

-> dot_load?(ctx, expr, iv)
  return false if ast_kind(expr) != :call || expr.name != "\[]" || expr.block != nil || expr.args.size() != 1
  return false if expr.receiver == nil || ast_kind(expr.receiver) != :var
  return false if ast_kind(expr.args[0]) != :var || expr.args[0].name != iv
  name = expr.receiver.name
  cells = ctx[:func][:heap_slot_names]
  ctx[:var_types][name] == :typed_array_f64 && (cells == nil || !cells[name])

# Cinder emits the exact-sum guard directly. On LLVM, try a vector
# reduction only when all products and all partial sums are exact.
-> lower_exact_dot_loop?(ctx, node)
  return false if !wire_target[:arm64] || wire_target[:cinder_arm64] || ctx[:overflow_mode] != nil
  return false if node.body.size() != 2 || ast_kind(node.condition) != :binary_op || node.condition.op != :LT
  test = node.condition
  return false if ast_kind(test.left) != :var || !(ast_kind(test.right) in (:var :int))
  iv = test.left.name
  add = node.body[0]
  inc = node.body[1]
  return false if ast_kind(add) != :compound_assign || ast_kind(inc) != :compound_assign
  return false if add.op != :PLUS || inc.op != :PLUS || ast_kind(inc.target) != :var || inc.target.name != iv
  return false if ast_kind(inc.value) != :int || inc.value.value != 1 || ast_kind(add.target) != :var
  prod = add.value
  return false if ast_kind(prod) != :binary_op || prod.op != :STAR
  return false if !dot_load?(ctx, prod.left, iv) || !dot_load?(ctx, prod.right, iv)
  return false if !core_operator_untouched?(ctx[:mod], "Array", "\[]")
  sum = add.target.name
  wfn = ctx[:func]
  cells = wfn[:heap_slot_names]
  return false if cells != nil && (cells[iv] || cells[sum])
  return false if wfn[:var_slot_types][sum] != "double" || wfn[:var_slots][sum] == nil
  return false if ctx[:var_types][iv] != :i64 || wfn[:var_slots][iv] == nil
  if ast_kind(test.right) == :int
    return false if test.right.value < 32 || test.right.value > 2147483647
    last = test.right.value.to_s()
  else
    bound = test.right.name
    return false if bound == iv || ctx[:var_types][bound] != :i64 || (cells != nil && cells[bound])
    last = lv_raw_int_value(ctx, wfn, bound)
  first = lv_raw_int_value(ctx, wfn, iv)
  lhs = ensure_i64_value(wfn, lower_expression(ctx, prod.left.receiver))
  rhs = ensure_i64_value(wfn, lower_expression(ctx, prod.right.receiver))
  seed = next_temp(wfn)
  bits = next_temp(wfn)
  raw = next_temp(wfn)
  ok = next_temp(wfn)
  value = next_temp(wfn)
  emit_wire_load_double(wfn, wfn[:var_slots][sum], seed)
  emit_wire_bitcast_f64_i64(wfn, bits, seed)
  emit_wire_call_direct_i64(wfn, nil, [lhs, rhs, first, last, bits], nil, nil, "w_array_try_exact_dot", nil, nil, raw)
  emit_wire_icmp_i64(wfn, raw, "ne", "-1", ok)
  slow = next_label(wfn, "dot.slow")
  fast = next_label(wfn, "dot.fast")
  done = next_label(wfn, "dot.done")
  emit_wire_cond_br(wfn, ok, slow, nil, fast)
  start_block(wfn, fast)
  emit_wire_bitcast_i64_f64(wfn, value, raw)
  emit_wire_store_double(wfn, wfn[:var_slots][sum], value)
  emit_wire_store_i64(wfn, wfn[:var_slots][iv], last)
  emit_wire_br(wfn, done, nil, nil)
  start_block(wfn, slow)
  lower_while_core(ctx, node)
  emit_wire_br(wfn, done, nil, nil) if !block_terminated(wfn)
  start_block(wfn, done)
  true

# Return two writes in even/odd order only when the decision depends
# solely on the low bit of the raw induction variable.
-> literal_parity_writes(branch, iv)
  return nil if branch.elsif_clauses != nil && branch.elsif_clauses.size() != 0
  return nil if branch.then_body.size() != 1 || branch.else_body == nil || branch.else_body.size() != 1
  test = branch.condition
  return nil if ast_kind(test) != :binary_op || !(test.op in (:EQ :NEQ))
  return nil if ast_kind(test.right) != :int || !(test.right.value in (0 1))
  mask = test.left
  return nil if ast_kind(mask) != :binary_op || mask.op != :AMPERSAND
  return nil if ast_kind(mask.left) != :var || mask.left.name != iv
  return nil if ast_kind(mask.right) != :int || mask.right.value != 1
  if (test.op == :EQ) == (test.right.value == 0)
    return [branch.then_body[0], branch.else_body[0]]
  [branch.else_body[0], branch.then_body[0]]

# Bulk operations consume a complete unit-step range. Heap cells
# may be visible to a closure and dynamic operators can have effects.
-> lower_bulk_loop?(ctx, node)
  return false if ctx[:overflow_mode] != nil || node.body.size() < 2
  test = node.condition
  return false if ast_kind(test) != :binary_op || test.op != :LT
  return false if ast_kind(test.left) != :var || ast_kind(test.right) != :var
  inc = node.body[node.body.size() - 1]
  return false if ast_kind(inc) != :compound_assign || inc.op != :PLUS || ast_kind(inc.target) != :var
  return false if ast_kind(inc.value) != :int || inc.value.value != 1
  iv = test.left.name
  bound = test.right.name
  return false if inc.target.name != iv || iv == bound
  types = ctx[:var_types]
  return false if types[iv] != :i64 || types[bound] != :i64
  wfn = ctx[:func]
  return false if wfn[:var_slots][iv] == nil
  cells = wfn[:heap_slot_names]
  return false if cells != nil && (cells[iv] || cells[bound])
  if node.body.size() == 2 && ast_kind(node.body[0]) == :compound_assign
    add = node.body[0]
    return false if add.op != :PLUS || ast_kind(add.target) != :var || ast_kind(add.value) != :int
    name = add.target.name
    return false if name == iv || name == bound || (cells != nil && cells[name])
    return false if !is_bigint_type(types[name]) || ctx[:mut_accumulators] == nil || !ctx[:mut_accumulators][name]
    return false if int_literal_exceeds_i64?(inc.value) || int_literal_exceeds_i64?(add.value)
    step = add.value.value
    return false if step < 1 || step > 140737488355327 || integer_contract_reopened?(ctx[:mod])
    return false if sum_chunk_var(node, ctx[:mut_accumulators], types, ctx[:mod]) != name
    lower_while_sum_chunked(ctx, node, name, {iv: iv, bound: bound, step: step})
    return true
  if node.body.size() == 3 && ast_kind(node.body[1]) == :while
    return lower_range_sum_loop?(ctx, node.body[1], node, iv, bound)
  if node.body.size() == 2 && ast_kind(node.body[0]) == :call && node.body[0].name == "\[]="
    return lower_contiguous_copy?(ctx, node, iv, bound, cells)
  if node.body.size() == 2 && ast_kind(node.body[0]) == :if && wire_target[:cinder_arm64]
    scan = byte_scan_spec(ctx, node.body[0], iv, bound, cells)
    if scan != nil
      lower_while_core(ctx, node, nil, nil, scan)
      return true
  lower_literal_fill_loop?(ctx, node, iv, bound, cells)

# In a unit-step loop whose only other statement is an equality
# guard, a miss has no effect except to advance the counter. Keep
# the original condition and body at the first possible hit. It may
# change the array, so discard the rest of the probe after each hit.
-> byte_scan_spec(ctx, branch, iv, bound, cells)
  return nil if branch.else_body != nil || (branch.elsif_clauses != nil && branch.elsif_clauses.size() != 0)
  cond = branch.condition
  return nil if ast_kind(cond) != :binary_op || cond.op != :EQ || ast_kind(cond.right) != :int
  call = cond.left
  return nil if ast_kind(call) != :call || call.name != "\[]" || call.block != nil || call.args.size() != 1
  return nil if call.receiver == nil || ast_kind(call.receiver) != :var || ast_kind(call.args[0]) != :var || call.args[0].name != iv
  name = call.receiver.name
  return nil if ctx[:var_types][name] != :typed_array_u8 || (cells != nil && cells[name])
  return nil if (ctx[:bindings] != nil && ctx[:bindings][iv] != nil) || int_literal_exceeds_i64?(cond.right)
  byte = cond.right.value
  return nil if byte < 0 || byte > 255 || integer_contract_reopened?(ctx[:mod])
  return nil if !core_operator_untouched?(ctx[:mod], "Array", "\[]")
  {counter: iv, bound: bound, receiver: call.receiver, byte: byte}

# On little-endian ARM64, subtraction can mark extra bytes after
# the first zero, but never before it. Only use the first set bit.
-> byte_match_bits(wfn, arr, index, byte)
  word = next_temp(wfn)
  emit_wire_typed_array_load_u64(wfn, arr, index, word)
  if byte != 0
    pattern = (byte ## u64) * (0x0101010101010101 ## u64)
    diff = next_temp(wfn)
    emit_wire_xor_i64(wfn, word, (pattern ## i64).to_s(), diff)
    word = diff
  sub = next_temp(wfn)
  inv = next_temp(wfn)
  bits = next_temp(wfn)
  mask = next_temp(wfn)
  emit_wire_sub_i64(wfn, word, "72340172838076673", sub)
  emit_wire_xor_i64(wfn, word, "-1", inv)
  emit_wire_and_i64(wfn, sub, inv, bits)
  emit_wire_and_i64(wfn, bits, "-9187201950435737472", mask)
  mask

-> emit_byte_scan(ctx, scan, retry_label)
  wfn = ctx[:func]
  first = lv_raw_int_value(ctx, wfn, scan[:counter])
  last = lv_raw_int_value(ctx, wfn, scan[:bound])
  arr = ensure_i64_value(wfn, lower_expression(ctx, scan[:receiver]))
  probe = next_label(wfn, "bytes.probe")
  single = next_label(wfn, "bytes.single")
  size = next_temp(wfn)
  remaining = next_temp(wfn)
  nonneg = next_temp(wfn)
  fits = next_temp(wfn)
  valid = next_temp(wfn)
  full = next_temp(wfn)
  safe = next_temp(wfn)
  emit_wire_ta_size_raw(wfn, size, arr)
  emit_wire_icmp_i64(wfn, first, "sge", "0", nonneg)
  emit_wire_icmp_i64(wfn, last, "ule", size, fits)
  emit_wire_and_i1(wfn, nonneg, fits, valid)
  emit_wire_sub_i64(wfn, last, first, remaining)
  emit_wire_icmp_i64(wfn, remaining, "sge", "16", full)
  emit_wire_and_i1(wfn, valid, full, safe)
  emit_wire_cond_br(wfn, safe, single, nil, probe)
  start_block(wfn, probe)
  second = next_temp(wfn)
  emit_wire_add_i64(wfn, first, "8", second)
  lo = byte_match_bits(wfn, arr, first, scan[:byte])
  hi = byte_match_bits(wfn, arr, second, scan[:byte])
  # cttz(0) is 64, so a complete miss advances exactly 16 bytes.
  # Branch on the masks directly, independent of the new index.
  low_bit = next_temp(wfn)
  high_bit = next_temp(wfn)
  upper = next_temp(wfn)
  in_low = next_temp(wfn)
  bit = next_temp(wfn)
  skip = next_temp(wfn)
  pos = next_temp(wfn)
  emit_wire_cttz_i64(wfn, low_bit, lo)
  emit_wire_cttz_i64(wfn, high_bit, hi)
  emit_wire_add_i64(wfn, high_bit, "64", upper)
  emit_wire_icmp_i64(wfn, lo, "ne", "0", in_low)
  emit_wire_select_i64(wfn, in_low, upper, bit, low_bit)
  emit_wire_lshr_i64(wfn, bit, "3", skip)
  emit_wire_add_i64(wfn, first, skip, pos)
  emit_wire_store_i64(wfn, wfn[:var_slots][scan[:counter]], pos)
  matches = next_temp(wfn)
  found = next_temp(wfn)
  emit_wire_or_i64(wfn, lo, hi, matches)
  emit_wire_icmp_i64(wfn, matches, "ne", "0", found)
  emit_wire_cond_br(wfn, found, retry_label, nil, single)
  start_block(wfn, single)

# Accept i or i +/- a small literal. The runtime checks both endpoints
# before changing the destination. Other expressions stay in the loop.
-> contiguous_copy_offset(index, iv)
  return 0 if ast_kind(index) == :var && index.name == iv
  return nil if ast_kind(index) != :binary_op || !(index.op in (:PLUS :MINUS))
  return nil if ast_kind(index.left) != :var || index.left.name != iv
  return nil if ast_kind(index.right) != :int || index.right.value < 0 || index.right.value > 2147483647
  index.op == :PLUS ? index.right.value : 0 - index.right.value

-> lower_contiguous_copy?(ctx, node, iv, bound, cells)
  # LLVM already versions this loop and uses an inline vector path.
  # Calling the runtime instead roughly doubles the cost of short copies.
  return false if !wire_target[:cinder_arm64]
  if !core_operator_untouched?(ctx[:mod], "Array", "\[]") || !core_operator_untouched?(ctx[:mod], "Array", "\[]=")
    return false
  store = node.body[0]
  return false if store.block != nil || store.args.size() != 2 || store.receiver == nil || ast_kind(store.receiver) != :var
  load = store.args[1]
  return false if ast_kind(load) != :call || load.name != "\[]" || load.block != nil || load.args.size() != 1
  return false if load.receiver == nil || ast_kind(load.receiver) != :var
  src = load.receiver.name
  dst = store.receiver.name
  return false if cells != nil && (cells[src] || cells[dst])
  t = ctx[:var_types][src]
  # Packed elements, boxed values, and floating-point conversions have
  # different store semantics. Only equal, byte-aligned integers qualify.
  return false if t != ctx[:var_types][dst] || !(t in (:typed_array_u8 :typed_array_i8 :typed_array_u16 :typed_array_i16 :typed_array_u32 :typed_array_i32 :typed_array_u64 :typed_array_i64))
  from = contiguous_copy_offset(load.args[0], iv)
  to = contiguous_copy_offset(store.args[0], iv)
  return false if from == nil || to == nil
  wfn = ctx[:func]
  first = lv_raw_int_value(ctx, wfn, iv)
  last = lv_raw_int_value(ctx, wfn, bound)
  # Tiny copies finish in fewer cycles than a call and two range checks.
  # This is only a cost test. The runtime verifies both endpoints even
  # when the subtraction wraps for an extreme input.
  slow = next_label(wfn, "copy.slow")
  probe = next_label(wfn, "copy.probe")
  count = next_temp(wfn)
  enough = next_temp(wfn)
  emit_wire_sub_i64(wfn, last, first, count)
  emit_wire_icmp_i64(wfn, count, "sge", "16", enough)
  emit_wire_cond_br(wfn, enough, slow, nil, probe)
  start_block(wfn, probe)
  a = ensure_i64_value(wfn, lower_expression(ctx, store.receiver))
  b = ensure_i64_value(wfn, lower_expression(ctx, load.receiver))
  copied = next_temp(wfn)
  width = typed_array_element_bits(t) >> 3
  args = [a, b, first, last, to.to_s(), from.to_s(), width.to_s()]
  emit_wire_call_direct_i64(wfn, nil, args, nil, nil, "w_array_try_copy_disjoint", nil, nil, copied)
  finish_bulk_loop(ctx, node, iv, last, copied, "copy", slow)

-> lower_literal_fill_loop?(ctx, node, iv, bound, cells)
  wfn = ctx[:func]
  types = ctx[:var_types]
  # Never materialize a heap string on a zero trip. Check the byte
  # length of the entire pattern, including multibyte characters.
  limit = ctx[:mod][:no_static_slab] == true ? 5 : 61
  recv = nil
  pattern = ""
  second = nil
  writes = node.body
  count = writes.size() - 1
  alternating = count == 1 && ast_kind(writes[0]) == :if
  if alternating
    writes = literal_parity_writes(writes[0], iv)
    return false if writes == nil
    count = 2
  remaining = limit
  i = 0
  while i < count
    append = writes[i]
    if ast_kind(append) == :binary_op && append.op == :LSHIFT
      target = append.left
      str = append.right
      selector = "<<"
    elsif ast_kind(append) == :call && append.name == "append" && append.block == nil && append.args.size() == 1
      target = append.receiver
      str = append.args[0]
      selector = "append"
    else
      return false
    return false if target == nil || ast_kind(target) != :var || ast_kind(str) != :string
    if recv == nil
      recv = target
      return false if types[recv.name] != :string_buffer || (cells != nil && cells[recv.name])
    return false if target.name != recv.name || !core_operator_untouched?(ctx[:mod], "StringBuffer", selector)
    bytes = utf8_byte_length(str.value)
    return false if bytes > limit
    if (alternating && i == 1) || bytes > remaining
      return false if second != nil
      second = ""
      remaining = limit
    if second == nil
      pattern += str.value
    else
      second += str.value
    remaining -= bytes
    i += 1
  first = lv_raw_int_value(ctx, wfn, iv)
  last = lv_raw_int_value(ctx, wfn, bound)
  buf = ensure_i64_value(wfn, lower_expression(ctx, recv))
  literal = ensure_i64_value(wfn, lower_string(ctx, Tungsten:AST:String.new(pattern)))
  filled = next_temp(wfn)
  if second == nil
    # LLVM links the native runtime separately. Give a single ASCII
    # byte an inline reserve check. Cinder selects its own fill loop.
    byte_fill = wire_target[:llvm_apple_m3_max] && utf8_byte_length(pattern) == 1 && pattern.byte_at(0) < 128
    helper = byte_fill ? "__w_strbuf_byte_fast" : "w_strbuf_try_fill"
    emit_wire_call_direct_i64(wfn, nil, [buf, literal, first, last], nil, nil, helper, nil, nil, filled)
  else
    other = ensure_i64_value(wfn, lower_string(ctx, Tungsten:AST:String.new(second)))
    args = [buf, literal, other, first, last, alternating ? "1" : "0"]
    emit_wire_call_direct_i64(wfn, nil, args, nil, nil, "w_strbuf_try_fill_pair", nil, nil, filled)
  finish_bulk_loop(ctx, node, iv, last, filled, "append")

-> finish_bulk_loop(ctx, node, iv, last, success, prefix, slow = nil)
  wfn = ctx[:func]
  ok = next_temp(wfn)
  fast = next_label(wfn, prefix + ".fast")
  slow = next_label(wfn, prefix + ".slow") if slow == nil
  done = next_label(wfn, prefix + ".done")
  emit_wire_icmp_i64(wfn, success, "ne", "0", ok)
  emit_wire_cond_br(wfn, ok, slow, nil, fast)
  start_block(wfn, fast)
  emit_wire_store_i64(wfn, wfn[:var_slots][iv], last)
  emit_wire_br(wfn, done, nil, nil)
  start_block(wfn, slow)
  lower_while_core(ctx, node)
  emit_wire_br(wfn, done, nil, nil) if !block_terminated(wfn)
  start_block(wfn, done)
  true

-> lower_while(ctx, node)
  static_cond = static_bool_value(node.condition)
  if static_cond == :false
    return nil
  # Stores into arrays that may be frozen: one test for the whole loop
  # (frozen_arrays.w).
  arrays = frozen_loop_arrays(ctx, node)
  if arrays != nil
    return lower_while_writable(ctx, node, arrays)
  # Loop versioning: a qualifying untyped-array element loop (see
  # loop_version_spec) lowers TWICE behind a one-time runtime guard — once
  # with the array retyped :typed_array_w64 (the existing unchecked inline
  # path; poly slots hold boxed WValues, so it is representation-exact) and
  # once as the original checked loop. The per-iteration bounds check whose
  # failure edge calls the runtime is what blocks LICM/vectorization on
  # these loops (measured 4.8x, matching the typed path). Locals live in
  # shared alloca slots, so no merge plumbing is needed.
  if static_cond == nil
    return nil if lower_exact_dot_loop?(ctx, node)
    return nil if lower_range_sum_loop?(ctx, node)
    return nil if lower_bulk_loop?(ctx, node)
    ver = loop_version_spec(node, ctx[:var_types], ctx[:func])
    if ver != nil
      return lower_while_versioned(ctx, node, ver)
    # A nest whose outer iterations are independent runs several of them in
    # step (loop_lanes.w).
    lanes = loop_lanes_spec(ctx, node)
    if lanes != nil
      return lower_while_lanes(ctx, node, lanes)
    # A loop that reverses a range of a typed array swaps from both ends
    # (reverse_loops.w).
    reversal = reverse_loop_spec(ctx, node)
    if reversal != nil
      return lower_while_reverse(ctx, node, reversal)
    # A declared float parameter is converted once, on entry to the loop
    # (float_params.w).
    ready = ctx[:float_params_now]
    if ready != nil
      ctx[:float_params_now] = nil
      float_params_convert(ctx, ready)
      lower_while(ctx, node)
      float_params_forget(ctx, ready)
      return nil
    params = loop_float_params(ctx, node)
    if params != nil
      return lower_while_float_params(ctx, node, params)
  # Sum-chunking (E4 stage 1.5): a mut-candidate accumulator touched only
  # by `r = r ± int-shaped` statements in this loop keeps a raw i64
  # partial sum and flushes it into r with ONE mut-add per ~2^63 of
  # accumulated magnitude. Per-iteration cost: a fused add + overflow
  # flag, branch-weighted unlikely — no tag checks, no calls.
  sc = sum_chunk_var(node, ctx[:mut_accumulators], ctx[:var_types], ctx[:mod])
  if sc != nil
    return lower_while_sum_chunked(ctx, node, sc)
  # Rotation shape (E4 stage 2; MINUS mirror stage 4): t = a ± b; a = b;
  # b = t with the triple isolated — the result computes into old-a's
  # dying buffer (w_bigint_add_dest / w_bigint_sub_dest), so the steady
  # state allocates nothing.
  rot = env("TUNGSTEN_BIGINT_MUTATE_UNIQUE") == "0" ? nil : rotation_shape_spec(node)
  if rot != nil
    # Fresh-or-MARKED at the loop boundary: pre-loop plain copies (y = a)
    # and other pre-loop escapes mint aliases of the SEED values with no
    # runtime mark, and the first two rotations consume exactly those two
    # seed values as destinations — a slack-capacity seed then let the
    # dest entry clobber the alias (reachable on the PLUS rotation too,
    # not just the subtract mirror that exposed it). Mark both source
    # seeds once per loop entry: the first two dest calls refuse and fall
    # back immutably, and every later destination is a loop-minted fresh
    # value the isolation proof keeps alias-free. Inline seeds no-op.
    wfn_rot = ctx[:func]
    seed_a_tv = lower_expression(ctx, Tungsten:AST:Var.new(rot[:a]))
    seed_a_reg = ensure_i64_value(wfn_rot, seed_a_tv)
    mark_a = next_temp(wfn_rot)
    emit_wire_call_direct_i64(wfn_rot, nil, [seed_a_reg], nil, nil, "w_bigint_mark_shared_value", nil, nil, mark_a)
    seed_b_tv = lower_expression(ctx, Tungsten:AST:Var.new(rot[:b]))
    seed_b_reg = ensure_i64_value(wfn_rot, seed_b_tv)
    mark_b = next_temp(wfn_rot)
    emit_wire_call_direct_i64(wfn_rot, nil, [seed_b_reg], nil, nil, "w_bigint_mark_shared_value", nil, nil, mark_b)
    prev_rot = ctx[:rotation_shape]
    ctx[:rotation_shape] = rot
    lower_while_core(ctx, node)
    ctx[:rotation_shape] = prev_rot
    return nil
  lower_while_core(ctx, node)

-> lower_while_sum_chunked(ctx, node, name, counted = nil)
  wfn = ctx[:func]
  # r must live in its slot: the flush writes memory and every later read
  # loads it, so a register binding would go stale.
  binding = ctx[:bindings][name]
  r_slot = ensure_var_slot(wfn, name)
  if binding != nil
    emit_wire_store_i64(wfn, r_slot, binding)
    ctx[:bindings][name] = nil
  partial_slot = ensure_var_slot(wfn, "__sumchunk_" + name)
  emit_wire_store_i64(wfn, partial_slot, "0")
  prev_chunk = ctx[:sum_chunk]
  ctx[:sum_chunk] = {var: name, partial: partial_slot, acc: r_slot}
  if counted == nil
    lower_while_core(ctx, node)
  else
    # The ordinary chunker hides a constant add from the later ownership
    # pass. Fill its partial directly when the whole range fits one
    # inline integer. Only subtract ordered endpoints, interpreting the
    # distance as unsigned even when the range crosses zero.
    first = lv_raw_int_value(ctx, wfn, counted[:iv])
    last = lv_raw_int_value(ctx, wfn, counted[:bound])
    entered = next_temp(wfn)
    count = next_temp(wfn)
    fits = next_temp(wfn)
    emit_wire_icmp_i64(wfn, first, "slt", last, entered)
    check = next_label(wfn, "sc.count")
    fast = next_label(wfn, "sc.batch")
    slow = next_label(wfn, "sc.loop")
    done = next_label(wfn, "sc.end")
    emit_wire_cond_br(wfn, entered, done, nil, check)
    start_block(wfn, check)
    emit_wire_sub_i64(wfn, last, first, count)
    cap = (140737488355327 / counted[:step]).to_s()
    emit_wire_icmp_i64(wfn, count, "ule", cap, fits)
    emit_wire_cond_br(wfn, fits, slow, :likely, fast)
    start_block(wfn, fast)
    total = next_temp(wfn)
    emit_wire_mul_i64(wfn, count, counted[:step].to_s(), total)
    emit_wire_store_i64(wfn, partial_slot, total)
    emit_wire_store_i64(wfn, wfn[:var_slots][counted[:iv]], last)
    emit_wire_br(wfn, done, nil, nil)
    start_block(wfn, slow)
    lower_while_core(ctx, node)
    emit_wire_br(wfn, done, nil, nil)
    start_block(wfn, done)
  ctx[:sum_chunk] = prev_chunk
  # Counted loops only accumulate positive steps. Even after an
  # overflow flush their pending partial is a nonnegative raw word.
  pcur = next_temp(wfn)
  emit_wire_load_i64(wfn, partial_slot, pcur)
  racc = next_temp(wfn)
  emit_wire_load_i64(wfn, r_slot, racc)
  racc2 = next_temp(wfn)
  if counted != nil && env("TUNGSTEN_BIGINT_SMALL_MUT") != "0"
    emit_wire_call_direct_i64(wfn, nil, [racc, pcur], nil, nil, "w_bigint_add_small_mut", nil, nil, racc2)
    # Preserve the mutate-if-unique proof for the caller's release
    # pass. A terminal return can transfer this private accumulator.
    cells = wfn[:heap_slot_names]
    if (cells == nil || !cells[name]) && !wfn[:params].include?(name)
      if wfn[:owned_counted_sums] == nil
        wfn[:owned_counted_sums] = {}
      wfn[:owned_counted_sums][racc2] = r_slot
  else
    boxed = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [pcur], nil, nil, "w_int", nil, nil, boxed)
    emit_wire_call_direct_i64(wfn, nil, [racc, boxed], "preserve_mostcc", nil, "w_bigint_add_mut", nil, nil, racc2)
  emit_wire_store_i64(wfn, r_slot, racc2)
  range_binding_invalidate(ctx, name)
  nil

# One accumulation step against the raw partial. Emitted for every
# `r = r ± e` / `r ±= e` the sum-chunk detection admitted; the flush arm
# is the cold path (the partial absorbs ~2^63 of magnitude between
# flushes when addends are small).
-> lower_sum_chunk_step(ctx, op, addend_node)
  wfn = ctx[:func]
  chunk = ctx[:sum_chunk]
  addend_tv = lower_expression(ctx, addend_node)
  addend_raw = ensure_raw_i64(wfn, addend_tv)
  if op == :MINUS
    neg = next_temp(wfn)
    emit_wire_sub_i64(wfn, "0", addend_raw, neg)
    addend_raw = neg
  pcur = next_temp(wfn)
  emit_wire_load_i64(wfn, chunk[:partial], pcur)
  sum = next_temp(wfn)
  emit_wire_sadd_with_overflow(wfn, pcur, addend_raw, sum)
  flush_label = next_label(wfn, "sc.flush")
  ok_label = next_label(wfn, "sc.ok")
  done_label = next_label(wfn, "sc.done")
  emit_wire_cond_br(wfn, sum + ".ovf", ok_label, :unlikely, flush_label)
  start_block(wfn, flush_label)
  boxed = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [pcur], nil, nil, "w_int", nil, nil, boxed)
  racc = next_temp(wfn)
  emit_wire_load_i64(wfn, chunk[:acc], racc)
  racc2 = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [racc, boxed], "preserve_mostcc", nil, "w_bigint_add_mut", nil, nil, racc2)
  emit_wire_store_i64(wfn, chunk[:acc], racc2)
  emit_wire_store_i64(wfn, chunk[:partial], addend_raw)
  emit_wire_br(wfn, done_label, nil, nil)
  start_block(wfn, ok_label)
  emit_wire_store_i64(wfn, chunk[:partial], sum)
  emit_wire_br(wfn, done_label, nil, nil)
  start_block(wfn, done_label)
  typed_value(:i64, w_nil.to_s())

# Copy a bindings map (nil-safe) — the versioned arms must not leak
# registers defined inside one arm into the other's lowering.
-> lv_bindings_copy(b)
  if b == nil
    return nil
  out = {}
  keys = b.keys()
  i = 0
  while i < keys.size()
    out[keys[i]] = b[keys[i]]
    i += 1
  out

# Current value of an int-typed var as a RAW i64 register.
-> lv_raw_int_value(ctx, wfn, name)
  tv = lower_expression(ctx, Tungsten:AST:Var.new(name))
  vt = ctx[:var_types][name]
  if is_machine_int_type(vt) || vt == :raw_int || vt == :raw_i64 || tv[:type] in (:raw_int :raw_i64 :raw_u64)
    return tv[:value]
  reg = ensure_i64_value(wfn, tv)
  nanunbox_int_emit(wfn, reg)

-> lower_while_versioned(ctx, node, ver)
  wfn = ctx[:func]
  arr_name = ver[:arr]
  arr_tv = lower_expression(ctx, Tungsten:AST:Var.new(arr_name))
  arr_reg = ensure_i64_value(wfn, arr_tv)
  chk_label = next_label(wfn, "lv.chk")
  fast_label = next_label(wfn, "lv.fast")
  slow_label = next_label(wfn, "lv.slow")
  done_label = next_label(wfn, "lv.done")
  # Guard 1: receiver is a live polymorphic WArray (obj space, subtag 10,
  # ebits 65) — the exact precondition of the unchecked inline path.
  g = next_temp(wfn)
  emit_wire_poly_array_guard(wfn, g, arr_reg)
  emit_wire_cond_br(wfn, g, slow_label, nil, chk_label)
  start_block(wfn, chk_label)
  # A writer needs private, mutable storage for the entire fast arm.
  # The body walk rules out calls and receiver rebinding. Keep readers
  # on the fast path even when the array has shared storage.
  if ver[:writes]
    header = next_temp(wfn)
    flags = next_temp(wfn)
    mask = next_temp(wfn)
    writable = next_temp(wfn)
    emit_wire_and_i64(wfn, arr_reg, "281474976710640", header)
    emit_wire_load_u8_ptr(wfn, "0", header, flags)
    emit_wire_and_i64(wfn, flags, "36", mask)
    emit_wire_icmp_i64(wfn, mask, "eq", "0", writable)
    private_label = next_label(wfn, "lv.private")
    emit_wire_cond_br(wfn, writable, slow_label, nil, private_label)
    start_block(wfn, private_label)
  # Guard 2: counter starts >= 0 (monotone +step keeps every index in
  # bounds against the loop condition / the checked bound below).
  i0 = lv_raw_int_value(ctx, wfn, ver[:ivar])
  c1 = next_temp(wfn)
  emit_wire_icmp_i64(wfn, i0, "sge", "0", c1)
  if ver[:bound_kind] == :var
    chk2_label = next_label(wfn, "lv.chk2")
    emit_wire_cond_br(wfn, c1, slow_label, nil, chk2_label)
    start_block(wfn, chk2_label)
    # Guard 3 (var bound): n <= size at entry; n is loop-invariant and the
    # body cannot resize the array (loop_version_spec rejects all calls).
    sz = next_temp(wfn)
    emit_wire_ta_size_raw(wfn, sz, arr_reg)
    nraw = lv_raw_int_value(ctx, wfn, ver[:bound_name])
    c2 = next_temp(wfn)
    emit_wire_icmp_i64(wfn, nraw, "sle", sz, c2)
    emit_wire_cond_br(wfn, c2, slow_label, nil, fast_label)
  else
    emit_wire_cond_br(wfn, c1, slow_label, nil, fast_label)
  saved_bindings = lv_bindings_copy(ctx[:bindings])
  start_block(wfn, fast_label)
  saved_vt = ctx[:var_types][arr_name]
  ctx[:var_types][arr_name] = :typed_array_w64
  saved_writer = ctx[:guarded_array_writer]
  ctx[:guarded_array_writer] = arr_name if ver[:writes]
  lower_while_core(ctx, node, ver[:guards], slow_label)
  ctx[:guarded_array_writer] = saved_writer
  ctx[:var_types][arr_name] = saved_vt
  if !block_terminated(wfn)
    emit_wire_br(wfn, done_label, nil, nil)
  # The fast arm's register bindings do not dominate the slow arm.
  ctx[:bindings] = lv_bindings_copy(saved_bindings)
  start_block(wfn, slow_label)
  lower_while_core(ctx, node)
  if !block_terminated(wfn)
    emit_wire_br(wfn, done_label, nil, nil)
  start_block(wfn, done_label)
  nil

-> licm_expr_equiv?(a, b)
  if a == nil && b == nil
    return true
  if a == nil || b == nil
    return false
  if !is_ast_node?(a) || !is_ast_node?(b)
    return a == b
  ka = ast_kind(a)
  kb = ast_kind(b)
  if ka == :class_ref
    ka = :var
  if kb == :class_ref
    kb = :var
  if ka != kb
    return false
  case ka
  when :var, :ivar, :cvar, :gvar
    return a.name == b.name
  when :int, :string, :symbol, :bool, :float, :char
    return a.value == b.value
  when :call
    if a.name != b.name || a.block != nil || b.block != nil
      return false
    if !licm_expr_equiv?(a.receiver, b.receiver)
      return false
    a_args = a.args
    b_args = b.args
    na = a_args == nil ? 0 : a_args.size()
    nb = b_args == nil ? 0 : b_args.size()
    if na != nb
      return false
    i = 0
    while i < na
      if !licm_expr_equiv?(a_args[i], b_args[i])
        return false
      i += 1
    return true
  else
    return false

-> licm_indexed_ivar?(ctx, ivar_name)
  cname = ctx[:class_name]
  if cname == nil || ctx[:is_class_method] == true
    return false
  class_node = ctx[:mod][:known_classes][cname]
  if class_node == nil
    return false
  offsets = ast_ivar_offsets_get(class_node)
  if offsets == nil
    return false
  offsets[ivar_name] != nil

-> licm_recv_type(ctx, recv)
  if recv == nil || !is_ast_node?(recv)
    return nil
  rk = ast_kind(recv)
  if rk == :var
    return ctx[:var_types][recv.name]
  if rk == :ivar
    cname = ctx[:class_name]
    if cname != nil
      class_ivars = ctx[:mod][:ivar_types][cname]
      if class_ivars != nil
        return class_ivars[recv.name]
  nil

-> licm_scan_expr_list(list, st, var_types, escape)
  if list == nil || st[:abort] == true
    return nil
  prev = st[:in_escape]
  st[:in_escape] = escape
  n_list = list.size()
  i = 0
  while i < n_list
    licm_scan_expr(list[i], st, var_types)
    i += 1
  st[:in_escape] = prev
  nil

-> licm_scan_expr(node, st, var_types)
  if node == nil || st[:abort] == true
    return nil
  if !is_ast_node?(node)
    if type(node) == "Array"
      licm_scan_expr_list(node, st, var_types, st[:in_escape])
    return nil
  k = ast_kind(node)
  if k in (:var :ivar)
    if st[:in_escape] == true
      nm = node.name
      st[:unsafe_size][nm] = true
      st[:unsafe_elem][nm] = true
    return nil
  if k in (:int :float :bool :nil_lit :string :symbol :char :cvar :gvar :class_ref)
    return nil
  if k == :self_ref
    st[:self_mutated] = true
    return nil
  case k
  when :binary_op, :and, :or, :target_and, :target_or
    licm_scan_expr(node.left, st, var_types)
    licm_scan_expr(node.right, st, var_types)
  when :unary_op, :not
    licm_scan_expr(node.operand, st, var_types)
  when :type_ascription
    licm_scan_expr(node.expression, st, var_types)
  when :in_test
    licm_scan_expr(node.lhs, st, var_types)
    licm_scan_expr_list(node.elements, st, var_types, false)
  when :string_interp
    licm_scan_expr_list(node.parts, st, var_types, true)
  when :array
    licm_scan_expr_list(node.elements, st, var_types, true)
  when :call
    if node.block != nil
      st[:self_mutated] = true
      st[:abort] = true
      return nil
    recv = node.receiver
    nm = node.name
    args = node.args
    if recv == nil
      if !(nm in ("ast_kind" "ast_get" "is_ast_node?" "type" "typeof" "ccall_nobox" "raw_load_u8" "raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_u32" "raw_load_i32" "raw_load_u64" "raw_load_f32" "raw_load_f64" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64" "raw_f64_to_bits" "raw_bits_to_f64" "raw_f32_to_bits" "raw_bits_to_f32" "bswap16" "bswap32" "bswap64" "popcount" "cttz" "clz" "clz32" "ctz" "ctz32" "popcount32" "array_load_u64" "wvalue_bits" "wvalue_from_bits" "min" "max" "abs" "sqrt"))
        st[:self_mutated] = true
        st[:may_resize] = true
      pure_arg_call = nm in ("ast_kind" "is_ast_node?" "type" "typeof" "wvalue_bits" "min" "max" "abs" "sqrt")
      licm_scan_expr_list(args, st, var_types, !pure_arg_call)
      return nil
    if !is_ast_node?(recv)
      st[:abort] = true
      return nil
    rk = ast_kind(recv)
    if rk in (:var :ivar :class_ref)
      if nm in ("[]" "\[]" "size" "length" "empty?" "first" "last" "include?" "index" "slice" "get_byte" "codepoint_at" "byte_slice" "keys" "values" "has_key?" "key?" "bytes" "chars" "to_s" "to_i" "to_f" "ord" "chr" "starts_with?" "ends_with?")
        licm_scan_expr_list(args, st, var_types, false)
        return nil
      if nm in ("[]=" "\[]=") && args != nil && args.size() == 2
        st[:may_write_element] = true
        rvt = var_types[recv.name]
        if !(rvt == :array || is_typed_array_type?(rvt))
          st[:may_resize] = true
        licm_scan_expr(args[0], st, var_types)
        prev_esc = st[:in_escape]
        st[:in_escape] = true
        licm_scan_expr(args[1], st, var_types)
        st[:in_escape] = prev_esc
        return nil
      st[:may_resize] = true
      if !(nm in ("push" "<<" "pop" "shift" "unshift" "delete" "delete_at" "clear" "concat" "append"))
        st[:self_mutated] = true
      licm_scan_expr_list(args, st, var_types, true)
      return nil
    st[:self_mutated] = true
    st[:may_resize] = true
    prev_esc = st[:in_escape]
    st[:in_escape] = true
    licm_scan_expr(recv, st, var_types)
    st[:in_escape] = prev_esc
    licm_scan_expr_list(args, st, var_types, true)
  else
    st[:abort] = true
  nil

-> licm_scan_stmts(nodes, st, var_types)
  if nodes == nil || st[:abort] == true
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    node = nodes[i]
    if node != nil && is_ast_node?(node)
      k = ast_kind(node)
      case k
      when :assign, :compound_assign
        tgt = node.target
        if tgt != nil && is_ast_node?(tgt) && ast_kind(tgt) in (:var :ivar)
          tname = tgt.name
          st[:assigned][tname] = true
          st[:unsafe_size][tname] = true
          st[:unsafe_elem][tname] = true
          nval = node.value
          if nval != nil && is_ast_node?(nval) && ast_kind(nval) in (:var :ivar)
            vname = nval.name
            st[:unsafe_size][vname] = true
            st[:unsafe_elem][vname] = true
          licm_scan_expr(nval, st, var_types)
        else
          st[:abort] = true
      when :if
        licm_scan_expr(node.condition, st, var_types)
        licm_scan_stmts(node.then_body, st, var_types)
        licm_scan_stmts(node.else_body, st, var_types)
        elsifs = node.elsif_clauses
        if elsifs != nil
          n_elsifs = elsifs.size()
          j = 0
          while j < n_elsifs
            clause = elsifs[j]
            licm_scan_expr(clause[0], st, var_types)
            licm_scan_stmts(clause[1], st, var_types)
            j += 1
      when :while
        licm_scan_expr(node.condition, st, var_types)
        licm_scan_stmts(node.body, st, var_types)
      when :break
        nil
      when :return, :next, :print
        prev_esc = st[:in_escape]
        st[:in_escape] = true
        licm_scan_expr(node.value, st, var_types)
        st[:in_escape] = prev_esc
      when :puts
        licm_scan_expr_list(node.value, st, var_types, true)
      else
        licm_scan_expr(node, st, var_types)
    i += 1
  nil

-> licm_add_candidate(candidates, kind, expr, recv_type)
  n_cands = candidates.size()
  i = 0
  while i < n_cands
    if licm_expr_equiv?(candidates[i][:expr], expr)
      return nil
    i += 1
  candidates.push({kind: kind, expr: expr, recv_type: recv_type, var: nil, var_node: nil})
  nil

-> licm_collect_uncond(ctx, node, in_call_recv, st, candidates)
  if node == nil || !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  case k
  when :binary_op
    licm_collect_uncond(ctx, node.left, false, st, candidates)
    licm_collect_uncond(ctx, node.right, false, st, candidates)
  when :unary_op, :not
    licm_collect_uncond(ctx, node.operand, false, st, candidates)
  when :and, :or, :target_and, :target_or
    licm_collect_uncond(ctx, node.left, false, st, candidates)
  when :type_ascription
    licm_collect_uncond(ctx, node.expression, false, st, candidates)
  when :ivar
    if !in_call_recv && st[:self_mutated] != true && st[:assigned][node.name] == nil && licm_indexed_ivar?(ctx, node.name)
      licm_add_candidate(candidates, :ivar, node, nil)
  when :call
    if node.block != nil
      return nil
    recv = node.receiver
    licm_collect_uncond(ctx, recv, true, st, candidates)
    args = node.args
    n_args = args == nil ? 0 : args.size()
    i = 0
    while i < n_args
      licm_collect_uncond(ctx, args[i], false, st, candidates)
      i += 1
    if recv == nil || !is_ast_node?(recv)
      return nil
    rk = ast_kind(recv)
    rname = recv.name
    nm = node.name
    # A different name can denote the same mutable collection. An opaque
    # call can even reach it through an environment captured before the loop.
    # Indexed writes to a known array preserve its size but change elements.
    if st[:may_resize] == true
      return nil
    if n_args == 0 && nm in ("size" "length")
      if rk == :var && st[:assigned][rname] == nil && st[:unsafe_size][rname] == nil
        licm_add_candidate(candidates, :size, node, licm_recv_type(ctx, recv))
      elsif rk == :ivar && st[:self_mutated] != true && st[:assigned][rname] == nil && st[:unsafe_size][rname] == nil && licm_indexed_ivar?(ctx, rname)
        licm_add_candidate(candidates, :size, node, licm_recv_type(ctx, recv))
    elsif n_args == 1 && nm in ("[]" "\[]") && st[:may_write_element] != true
      idx = args[0]
      if idx != nil && is_ast_node?(idx)
        ik = ast_kind(idx)
        idx_inv = (ik in (:int :string :symbol)) || (ik == :var && st[:assigned][idx.name] == nil)
        if idx_inv
          if rk == :var && st[:assigned][rname] == nil && st[:unsafe_elem][rname] == nil
            licm_add_candidate(candidates, :elem, node, licm_recv_type(ctx, recv))
          elsif rk == :ivar && st[:self_mutated] != true && st[:assigned][rname] == nil && st[:unsafe_elem][rname] == nil && licm_indexed_ivar?(ctx, rname)
            licm_add_candidate(candidates, :elem, node, licm_recv_type(ctx, recv))
  nil

-> licm_match_candidate(node, candidates)
  if node == nil || !is_ast_node?(node)
    return nil
  i = candidates.size() - 1
  while i >= 0
    cand = candidates[i]
    if licm_expr_equiv?(node, cand[:expr])
      return cand[:var_node]
    i -= 1
  nil

-> licm_rewrite_slot(parent, field, candidates, undo)
  child = ast_get(parent, field)
  if child == nil || !is_ast_node?(child)
    return nil
  matched = licm_match_candidate(child, candidates)
  if matched != nil
    undo.push({node: parent, field: field, old: child})
    ast_set(parent, field, matched)
    return nil
  licm_rewrite_expr_in_place(child, candidates, undo)

-> licm_rewrite_array_slot(parent, field, candidates, undo)
  arr = ast_get(parent, field)
  if arr == nil || type(arr) != "Array"
    return nil
  n_arr = arr.size()
  if n_arr == 0
    return nil
  changed = false
  rebuilt = []
  i = 0
  while i < n_arr
    elt = arr[i]
    if elt != nil && is_ast_node?(elt)
      matched = licm_match_candidate(elt, candidates)
      if matched != nil
        rebuilt.push(matched)
        changed = true
      else
        licm_rewrite_expr_in_place(elt, candidates, undo)
        rebuilt.push(elt)
    else
      rebuilt.push(elt)
    i += 1
  if changed
    undo.push({node: parent, field: field, old: arr})
    ast_set(parent, field, rebuilt)
  nil

-> licm_rewrite_if_in_place(node, candidates, undo)
  licm_rewrite_slot(node, :condition, candidates, undo)
  licm_rewrite_stmts(node.then_body, candidates, undo)
  licm_rewrite_stmts(node.else_body, candidates, undo)
  elsifs = node.elsif_clauses
  if elsifs != nil
    n_elsifs = elsifs.size()
    changed = false
    rebuilt = []
    i = 0
    while i < n_elsifs
      clause = elsifs[i]
      cond = clause[0]
      body = clause[1]
      licm_rewrite_stmts(body, candidates, undo)
      matched = licm_match_candidate(cond, candidates)
      if matched != nil
        rebuilt.push([matched, body])
        changed = true
      else
        licm_rewrite_expr_in_place(cond, candidates, undo)
        rebuilt.push(clause)
      i += 1
    if changed
      undo.push({node: node, field: :elsif_clauses, old: elsifs})
      ast_set(node, :elsif_clauses, rebuilt)
  nil

-> licm_rewrite_expr_in_place(node, candidates, undo)
  if node == nil || !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  case k
  when :binary_op, :and, :or, :target_and, :target_or
    licm_rewrite_slot(node, :left, candidates, undo)
    licm_rewrite_slot(node, :right, candidates, undo)
  when :unary_op, :not
    licm_rewrite_slot(node, :operand, candidates, undo)
  when :type_ascription
    licm_rewrite_slot(node, :expression, candidates, undo)
  when :in_test
    licm_rewrite_slot(node, :lhs, candidates, undo)
    licm_rewrite_array_slot(node, :elements, candidates, undo)
  when :string_interp
    licm_rewrite_array_slot(node, :parts, candidates, undo)
  when :array
    licm_rewrite_array_slot(node, :elements, candidates, undo)
  when :call
    recv = node.receiver
    if recv != nil && is_ast_node?(recv) && ast_kind(recv) != :ivar
      licm_rewrite_slot(node, :receiver, candidates, undo)
    licm_rewrite_array_slot(node, :args, candidates, undo)
  when :if
    licm_rewrite_if_in_place(node, candidates, undo)
  nil

-> licm_rewrite_stmts(nodes, candidates, undo)
  if nodes == nil
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    st = nodes[i]
    if st != nil && is_ast_node?(st)
      k = ast_kind(st)
      case k
      when :assign, :compound_assign
        licm_rewrite_slot(st, :value, candidates, undo)
      when :if
        licm_rewrite_if_in_place(st, candidates, undo)
      when :while
        licm_rewrite_slot(st, :condition, candidates, undo)
        licm_rewrite_stmts(st.body, candidates, undo)
      when :return, :next, :print
        licm_rewrite_slot(st, :value, candidates, undo)
      when :puts
        licm_rewrite_array_slot(st, :value, candidates, undo)
      else
        licm_rewrite_expr_in_place(st, candidates, undo)
    i += 1
  nil

-> licm_restore_undo(undo)
  i = undo.size() - 1
  while i >= 0
    u = undo[i]
    ast_set(u[:node], u[:field], u[:old])
    i -= 1
  nil

-> licm_hoist_while(ctx, node, loop_assigned, static_cond)
  self_mut = ctx[:class_name] == nil || ctx[:is_class_method] == true
  st = {
    abort: false,
    self_mutated: self_mut,
    in_escape: false,
    unsafe_size: {},
    unsafe_elem: {},
    assigned: loop_assigned
  }
  vtypes = ctx[:var_types]
  licm_scan_expr(node.condition, st, vtypes)
  licm_scan_stmts(node.body, st, vtypes)
  if st[:abort] == true
    return nil
  candidates = []
  if static_cond == nil
    licm_collect_uncond(ctx, node.condition, false, st, candidates)
  elsif static_cond == :true && node.body != nil && node.body.size() > 0
    first_stmt = node.body[0]
    if first_stmt != nil && is_ast_node?(first_stmt)
      fk = ast_kind(first_stmt)
      if fk == :if
        licm_collect_uncond(ctx, first_stmt.condition, false, st, candidates)
      elsif fk in (:assign :compound_assign)
        licm_collect_uncond(ctx, first_stmt.value, false, st, candidates)
  n_cands = candidates.size()
  if n_cands == 0
    return nil
  wfn = ctx[:func]
  fn_rets = ctx[:mod][:fn_return_types]
  ci = 0
  while ci < n_cands
    cand = candidates[ci]
    licm_id = wfn[:next_temp]
    wfn[:next_temp] = licm_id + 1
    licm_var = "__licm_" + licm_id.to_s()
    cand[:var] = licm_var
    cand[:var_node] = Tungsten:AST:Var.new(licm_var)
    hexpr = cand[:expr]
    h_inferred = infer_type(hexpr, vtypes, fn_rets, lowering_infer_maps)
    tv = lower_expression(ctx, hexpr)
    tv_type = tv[:type]
    crecv_t = cand[:recv_type]
    if tv_type in (:raw_int :raw_i64)
      raw_slot = ensure_var_slot(wfn, licm_var, "i64")
      emit_wire_store_i64(wfn, raw_slot, tv[:value])
      vtypes[licm_var] = :i64
    elsif cand[:kind] == :size && (crecv_t in (:array :string :string_buffer :hash :bool_array) || is_array_type?(crecv_t))
      raw_val = ensure_raw_int(wfn, tv)
      raw_slot = ensure_var_slot(wfn, licm_var, "i64")
      emit_wire_store_i64(wfn, raw_slot, raw_val)
      vtypes[licm_var] = :i64
    else
      reg = ensure_i64_value(wfn, tv)
      slot = ensure_var_slot(wfn, licm_var)
      emit_wire_store_i64(wfn, slot, reg)
      if tv_type != nil && tv_type != :i64 && !is_raw_int_storage_type(tv_type) && !is_machine_float_type(tv_type)
        vtypes[licm_var] = tv_type
      elsif h_inferred != nil && !is_raw_int_storage_type(h_inferred) && !is_machine_float_type(h_inferred)
        vtypes[licm_var] = h_inferred
    ci += 1
  undo = []
  licm_rewrite_slot(node, :condition, candidates, undo)
  licm_rewrite_stmts(node.body, candidates, undo)
  undo

# Native Apple M3 Max hints. A short parity loop can alternate
# straight-line bodies after peeling the odd trip. For a byte scatter
# the address recurrence benefits from eight independent stores.
-> apple_m3_unroll_count(ctx, node)
  body = node.body
  return 0 if body.size() < 2 || body.size() > 3
  step = body[body.size() - 1]
  return 0 if ast_kind(step) != :compound_assign || step.op != :PLUS || ast_kind(step.target) != :var
  iv = step.target.name
  return 0 if ctx[:var_types][iv] != :i64
  test = node.condition
  return 0 if ast_kind(test) != :binary_op || test.op != :LT || ast_kind(test.left) != :var || test.left.name != iv
  if body.size() == 2 && ast_kind(step.value) == :var && ctx[:var_types][step.value.name] == :i64
    store = body[0]
    return 0 if ast_kind(store) != :call || store.name != "\[]=" || store.block != nil || store.args.size() != 2
    return 0 if store.receiver == nil || ast_kind(store.receiver) != :var || ctx[:var_types][store.receiver.name] != :typed_array_u8
    return 0 if ast_kind(store.args[0]) != :var || store.args[0].name != iv || ast_kind(store.args[1]) != :int
    return 8
  return 0 if ast_kind(step.value) != :int || step.value.value != 1
  branch = body[body.size() - 2]
  return 0 if ast_kind(branch) != :if || branch.then_body.size() != 1 || branch.else_body != nil
  parity = branch.condition
  return 0 if ast_kind(parity) != :binary_op || !(parity.op in (:EQ :NEQ))
  mask = parity.left
  return 0 if ast_kind(mask) != :binary_op || mask.op != :AMPERSAND || ast_kind(mask.left) != :var || mask.left.name != iv
  return 0 if ast_kind(mask.right) != :int || mask.right.value != 1
  2

-> lower_while_core(ctx, node, guards = nil, slow_label = nil, scan = nil)
  wfn = ctx[:func]

  # Constant-fold the loop condition. `while true` (and `until false`,
  # which the parser desugars to `while !false`) collapses to a single
  # back-edge branch with no cond block at all. `while false` (and its
  # `until true` cousin) is a no-op — the body is unreachable.
  static_cond = static_bool_value(node.condition)
  if static_cond == :false
    return nil

  # Find variables safe to keep unboxed (only compound-assigned ints, no full assigns)
  unboxable = find_unboxable_loop_vars(node.body, node.condition, ctx[:var_types])
  loop_assigned = find_loop_assigned_vars(node.body, node.condition)
  loop_flags = scan_loop_body_flags(node.body, loop_assigned)
  loop_novec = loop_flags[0]
  loop_unroll_count = 0
  if loop_flags[1]
    loop_unroll_count = carry_chain_unroll_count(ctx, node)
  elsif wire_target[:llvm_apple_m3_max]
    loop_unroll_count = apple_m3_unroll_count(ctx, node)
  # Inside a `Math.promote` / `Math.trap` block, suppress loop-var unboxing so
  # accumulators stay boxed WValues: their +/-/* then route through the
  # guarded path (lower_binary_op), which promotes to BigInt (promote) or
  # aborts (trap) on i48 overflow instead of truncating a raw i64 slot. The
  # default (nil) and explicit `Math.wrap` keep native unboxing intact.
  ovf_mode = ctx[:overflow_mode]
  if ovf_mode == :promote || ovf_mode == :trap
    unboxable = []
  unboxed = {}

  # Set up raw alloca slots: unbox current value, store raw.
  # For machine-int-typed vars (i64 etc.), the var slot already holds
  # a raw i64 — just reuse it directly; no __raw_ alloca needed.
  n_unboxable = unboxable.size()
  ui = 0
  while ui < n_unboxable
    vname = unboxable[ui]
    vtype = ctx[:var_types][vname]
    if is_machine_int_type(vtype) || vtype == :raw_int || vtype == :raw_i64
      raw_slot = ensure_var_slot(wfn, vname, machine_slot_type(vtype))
      unboxed[vname] = raw_slot
    else
      raw_slot = ensure_var_slot(wfn, "__raw_" + vname)
      boxed_slot = ensure_var_slot(wfn, vname)
      cur = next_temp(wfn)
      emit_wire_load_i64(wfn, boxed_slot, cur)
      raw = nanunbox_int_emit(wfn, cur)
      emit_wire_store_i64(wfn, raw_slot, raw)
      unboxed[vname] = raw_slot
    ui += 1

  prev_unboxed = ctx[:unboxed_vars]
  active_unboxed = {}
  # Nested loops still need to see outer raw counters; inner loop vars override by name.
  if prev_unboxed != nil
    prev_names = prev_unboxed.keys()
    n_prev = prev_names.size()
    ui = 0
    while ui < n_prev
      name = prev_names[ui]
      active_unboxed[name] = prev_unboxed[name]
      ui += 1
  unames = unboxed.keys()
  n_unames = unames.size()
  ui = 0
  while ui < n_unames
    name = unames[ui]
    active_unboxed[name] = unboxed[name]
    ui += 1
  ctx[:unboxed_vars] = active_unboxed

  licm_undo = nil
  if env("TUNGSTEN_LICM") != "0"
    licm_undo = licm_hoist_while(ctx, node, loop_assigned, static_cond)

  cond_label = next_label(wfn, "while.cond")
  body_label = next_label(wfn, "while.body")
  end_label = next_label(wfn, "while.end")

  if static_cond == :true
    # Skip the cond block entirely — entry branches directly to body,
    # `next` (continue) jumps to body, and the back-edge is the only
    # branch in the loop. After -O3 this is a single `b .Lbody` per
    # iteration — the theoretical minimum for an unbounded loop.
    emit_wire_br(wfn, body_label, nil, nil)
    cont_label = body_label
  else
    emit_wire_br(wfn, cond_label, nil, nil)
    start_block(wfn, cond_label)
    before_condition = lv_bindings_copy(ctx[:bindings])
    cond = lower_expression(ctx, node.condition)
    if cond[:type] == :i1
      cond_bool = cond[:value]
    else
      cond_reg = ensure_i64_value(wfn, cond)
      cond_bool = next_temp(wfn)
      emit_wire_truthy_inline(wfn, cond_bool, cond_reg)
    materialize_bindings_since(ctx, before_condition)
    emit_wire_cond_br(wfn, cond_bool, end_label, nil, body_label)
    cont_label = cond_label

  # Body
  start_block(wfn, body_label)
  emit_byte_scan(ctx, scan, cont_label) if scan != nil
  if guards != nil
    gi = 0
    while gi < guards.size()
      operand = guards[gi]
      gi += 1
      value = ensure_i64_value(wfn, lower_expression(ctx, operand))
      tag = next_temp(wfn)
      is_int = next_temp(wfn)
      checked = next_label(wfn, "lv.integer")
      # A boxed small integer has tag 0xfffa in its upper 16 bits.
      emit_wire_and_i64(wfn, value, "-281474976710656", tag)
      emit_wire_icmp_i64(wfn, tag, "eq", "-1688849860263936", is_int)
      emit_wire_cond_br(wfn, is_int, slow_label, nil, checked)
      start_block(wfn, checked)
  while_recycle_depth = wfn[:scope_recycle_stack].size()
  while_sid = next_scope_id(wfn)
  emit_scope_push(wfn, while_sid, node.body)
  push_loop_with_recycle_depth(wfn, end_label, cont_label, body_label, while_recycle_depth)
  before_body = lv_bindings_copy(ctx[:bindings])
  current_loop(wfn)[:before_body] = before_body
  lower_program(ctx, node.body)
  pop_loop(wfn)
  if !block_terminated(wfn)
    materialize_bindings_since(ctx, before_body)
    emit_scope_pop(wfn, while_sid)
    if loop_novec && loop_unroll_count > 0
      emit_wire_br(wfn, cont_label, true, loop_unroll_count)
    elsif loop_novec
      emit_wire_br(wfn, cont_label, true, nil)
    elsif loop_unroll_count > 0
      emit_wire_br(wfn, cont_label, nil, loop_unroll_count)
    else
      emit_wire_br(wfn, cont_label, nil, nil)
  else
    restore_recycle_scope_depth(wfn, while_recycle_depth)

  start_block(wfn, end_label)

  # Rebox unboxed vars back to WValue slots. As of 2026-04-15:
  # use w_int (runtime bigint-safe boxing) instead of inline
  # nanbox_int, because under silent-wrap native arithmetic the
  # accumulated value can exceed the 48-bit nanbox payload range.
  # Inline nanbox would mask to 48 bits and truncate. w_int handles
  # any i64 correctly, promoting to bigint when needed.
  ui = 0
  while ui < n_unames
    vname = unames[ui]
    vtype = ctx[:var_types][vname]
    already_raw = is_machine_int_type(vtype) || vtype == :raw_int || vtype == :raw_i64
    if already_raw != true
      raw_slot = unboxed[vname]
      raw = next_temp(wfn)
      emit_wire_load_i64(wfn, raw_slot, raw)
      boxed_temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [raw], nil, nil, "__w_int_fast", nil, nil, boxed_temp)
      boxed_slot = wfn[:var_slots][vname]
      emit_wire_store_i64(wfn, boxed_slot, boxed_temp)
    ui += 1

  # Invalidate bindings for vars ASSIGNED inside the loop — their pre-loop
  # register bindings are now stale (the value lives in a loop-internal block).
  # Clearing ALL bindings (the old behavior) also dropped bindings for vars the
  # loop never touched, e.g. an `## i64`-typed param used after the loop: losing
  # its binding lost its raw-int type, so the later use re-materialized it as a
  # boxed WValue and mis-unboxed it (w_to_i64 on a raw param → "expected int,
  # got singleton"). A var not assigned in the loop keeps its binding, which is
  # still valid: its defining register dominates the loop-exit block.
  if ctx[:bindings] != nil && ctx[:bindings].size() > 0
    kept = {}
    bkeys = ctx[:bindings].keys()
    n_bkeys = bkeys.size()
    bi = 0
    while bi < n_bkeys
      bname = bkeys[bi]
      if loop_assigned[bname] == nil
        kept[bname] = ctx[:bindings][bname]
      bi += 1
    ctx[:bindings] = kept

  if licm_undo != nil
    licm_restore_undo(licm_undo)

  ctx[:unboxed_vars] = prev_unboxed
  nil

# A loop over a range of machine integers counts in a raw slot, and the rest
# of the scope reads a boxed variable. `with_var_read_elsewhere?` tells whether
# anything there reads it at all: other statements, the scope around a block,
# or a function that reads the top-level variable.
-> with_var_read_elsewhere?(ctx, name)
  if captured_from_parent?(ctx, name) || with_sets_global?(ctx, name)
    return true
  if ctx[:with_reads] == nil
    ctx[:with_reads] = {}
  if ctx[:with_reads][name] == nil
    ctx[:with_reads][name] = reads_outside_with?(ctx[:fn_body] || ctx[:top_level_body], name)
  ctx[:with_reads][name]

-> with_sets_global?(ctx, name)
  evr = ctx[:mod][:extern_var_refs]
  stores_top_level?(ctx, name) && ctx[:mod][:top_level_vars][name] == true && (evr == nil || evr[name] == true)

-> reads_outside_with?(node, name)
  if node == nil
    return false
  if type(node) == "Array"
    i = 0
    while i < node.size()
      if reads_outside_with?(node[i], name)
        return true
      i += 1
    return false
  if !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k in (:method_def :fn_def :class_def :module_def :trait_def)
    return false
  if k in (:on_guard :fastmath_block :strictmath_block :overflow_block)
    return reads_outside_with?(node[:body], name)
  if k == :var || (k == :call && node.receiver == nil && node.name == name)
    return node.name == name
  if k == :assign && ast_kind(node.target) == :var
    return reads_outside_with?(node.value, name)
  if k == :with
    own = false
    i = 0
    while i < node.bindings.size()
      if reads_outside_with?(node.bindings[i][1], name)
        return true
      own = own || node.bindings[i][0].name == name
      i += 1
    return !own && reads_outside_with?(node.body, name)
  reads_outside_with?(ast_children_nested(node), name)

-> lower_with(ctx, node, as_expr = false, block_param = false)
  wfn = ctx[:func]
  own = nil
  outward = []
  materialize_bindings(ctx)
  bindings = node.bindings

  # Pre-compute binding info
  binding_info = []
  i = 0
  while i < bindings.size()
    binding = bindings[i]
    var_node = binding[0]
    collection = binding[1]
    name = var_node.name

    info = {
      name: name,
      pre_label: next_label(wfn, "with.pre"),
      header_label: next_label(wfn, "with.hdr"),
      body_label: next_label(wfn, "with.body"),
      inc_label: next_label(wfn, "with.inc"),
      exit_label: next_label(wfn, "with.exit")
    }
    binding_info.push(info)

    # Only a range literal has bounds. Save any other source once, before
    # entering the product, and use the induction variable as its index.
    if ast_kind(collection) != :range
      info[:source] = ensure_i64_value(wfn, lower_expression(ctx, collection))
      info[:start_raw] = "0"
      info[:cmp_op] = "slt"
      ensure_var_slot(wfn, name, "i64")
      i += 1
      next

    # Evaluate range bounds. Right-unbounded ranges (`1..`, `1...`) have
    # collection.to == nil and iterate forever until a `break` exits.
    #
    # Raw `:nanunbox_int` is bit extraction with no type check — correct
    # only when the bound is genuinely an inline-boxed int. A bound
    # statically known non-int (e.g. a Decimal literal like `1e10`) would
    # otherwise silently reinterpret its sig/scale bits as a small garbage
    # int instead of raising/coercing. Route those through
    # w_range_bound_i64 (real type check + coercion, catchable TypeError
    # on a non-whole bound); leave the fast nanunbox path untouched for
    # the common case (known int, or non-statically-typed but an int at
    # runtime).
    from_type = infer_type(collection.from, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    to_type = infer_type(collection.to, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)

    # A bound that is already a raw signed machine int (`0...a.size`) is used
    # as is: boxing it and unboxing the payload costs a call per loop and
    # reads BigInt pointer bits past 2^47.
    start_tv = lower_expression(ctx, collection.from)
    if start_tv[:type] in (:raw_int :raw_i64)
      start_raw = start_tv[:value]
    else
      start_reg = ensure_i64_value(wfn, start_tv)
      start_raw = next_temp(wfn)
      if from_type != nil && !is_integer_like_type(from_type)
        emit_wire_call_direct_i64(wfn, nil, [start_reg], nil, nil, "w_range_bound_i64", nil, nil, start_raw)
      else
        emit_wire_nanunbox_int(wfn, start_reg, start_raw, start_raw + ".shl")

    unbounded = collection.to == nil
    end_raw = nil
    if !unbounded
      end_tv = lower_expression(ctx, collection.to)
      if end_tv[:type] in (:raw_int :raw_i64)
        end_raw = end_tv[:value]
      else
        end_reg = ensure_i64_value(wfn, end_tv)
        end_raw = next_temp(wfn)
        if to_type != nil && !is_integer_like_type(to_type)
          emit_wire_call_direct_i64(wfn, nil, [end_reg], nil, nil, "w_range_bound_i64", nil, nil, end_raw)
        else
          emit_wire_nanunbox_int(wfn, end_reg, end_raw, end_raw + ".shl")

    cmp_op = "sle"
    if collection.exclusive == true
      cmp_op = "slt"

    slot_type = "i64"
    if is_machine_int_type(from_type)
      slot_type = machine_slot_type(from_type)
    # The bounds are lowered: from here on the name belongs to the block.
    if block_param
      own = shadow_block_params(ctx, [name])
    elsif is_machine_int_type(from_type) && !(ctx[:var_types][name] != nil && is_raw_int_storage_type(ctx[:var_types][name])) && with_var_read_elsewhere?(ctx, name)
      slot_type = "i64"
      if range_elision_assign_count(node.body, name) == 0
        outward.push(info)
        info[:outer_slot] = ensure_var_slot(wfn, name)
      else
        # The loop body assigns it too: one boxed variable for both.
        info[:boxed_type] = from_type
        from_type = nil
    ensure_var_slot(wfn, name, slot_type)
    info[:start_raw] = start_raw
    info[:end_raw] = end_raw
    info[:cmp_op] = cmp_op
    info[:unbounded] = unbounded
    info[:from_type] = from_type
    i += 1

  # Every bound is lowered: count in a slot of the loop's own.
  i = 0
  while i < outward.size()
    info = outward[i]
    info[:sets_global] = with_sets_global?(ctx, info[:name])
    info[:own] = shadow_block_params(ctx, [info[:name]])
    ensure_var_slot(wfn, info[:name], machine_slot_type(info[:from_type]))
    i += 1

  # One result for the whole product. An empty loop yields nil and next
  # skips the store, preserving the last completed iteration's value.
  result_ptr = nil
  if as_expr
    result_ptr = ensure_var_slot(wfn, next_label(wfn, "__with_expr"))
    emit_wire_store_i64(wfn, result_ptr, w_nil.to_s())

  # Emit nested loop headers (outer to inner)
  with_var_types = ctx[:var_types]
  with_absent = :__with_absent_type
  with_saved_types = []
  with_outer_unboxed = ctx[:unboxed_vars]
  i = 0
  while i < binding_info.size()
    info = binding_info[i]
    if info[:source] == nil && with_var_types.has_key?(info[:name])
      with_saved_types.push(with_var_types[info[:name]])
    else
      with_saved_types.push(with_absent)
    if ctx[:unboxed_vars] != nil && ctx[:unboxed_vars][info[:name]] != nil
      filtered = {}
      ukeys = ctx[:unboxed_vars].keys()
      ui = 0
      while ui < ukeys.size()
        if ukeys[ui] != info[:name]
          filtered[ukeys[ui]] = ctx[:unboxed_vars][ukeys[ui]]
        ui += 1
      ctx[:unboxed_vars] = filtered

    emit_wire_br(wfn, info[:pre_label], nil, nil)
    start_block(wfn, info[:pre_label])
    emit_wire_br(wfn, info[:header_label], nil, nil)

    start_block(wfn, info[:header_label])
    phi_reg = next_temp(wfn)
    inc_next = next_temp(wfn)
    emit_wire_phi_i64(wfn, info[:pre_label], info[:start_raw], info[:inc_label], inc_next, phi_reg)

    # Bound check — skipped for right-unbounded ranges (loop exits only via break).
    if info[:unbounded] == true
      emit_wire_br(wfn, info[:body_label], nil, nil)
    else
      limit = info[:end_raw]
      if info[:source] != nil
        # Read the live length on every test, as in the interpreter. Both
        # helpers also dispatch to Range methods for a stored range value.
        wire_record_dynamic_method_call(wfn, "size", 0)
        size_box = next_temp(wfn)
        emit_wire_call_direct_i64(wfn, ["i64", "ptr"], [info[:source], "null"], nil, nil, "w_fast_size", nil, nil, size_box)
        limit = nanunbox_int_emit(wfn, size_box)
      cmp_reg = next_temp(wfn)
      emit_wire_icmp_i64(wfn, phi_reg, info[:cmp_op], limit, cmp_reg)
      emit_wire_cond_br(wfn, cmp_reg, info[:exit_label], nil, info[:body_label])

    # Bind the element for indexed sources and the counter for literal ranges.
    start_block(wfn, info[:body_label])
    slot = wfn[:var_slots][info[:name]]
    if info[:source] != nil
      wire_record_dynamic_method_call(wfn, "\[]", 1)
      elem = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [info[:source], phi_reg], nil, nil, "w_array_get_i64", nil, nil, elem)
      emit_wire_store_i64(wfn, slot, elem)
      if with_sets_global?(ctx, info[:name])
        emit_store_global_unless_const(wfn, ctx, info[:name], elem)
      with_var_types.delete(info[:name])
    elsif is_machine_int_type(info[:from_type])
      emit_machine_store(wfn, info[:from_type], slot, phi_reg)
      if info[:outer_slot] != nil
        boxed = ensure_i64_value(wfn, typed_value(raw_machine_value_type(info[:from_type]), phi_reg))
        emit_wire_store_i64(wfn, info[:outer_slot], boxed)
        if info[:sets_global]
          emit_store_global_unless_const(wfn, ctx, info[:name], boxed)
    elsif info[:boxed_type] != nil
      boxed = ensure_i64_value(wfn, typed_value(raw_machine_value_type(info[:boxed_type]), phi_reg))
      emit_wire_store_i64(wfn, slot, boxed)
      if with_sets_global?(ctx, info[:name])
        emit_store_global_unless_const(wfn, ctx, info[:name], boxed)
    else
      boxed_tv = nanbox_int_emit(wfn, phi_reg)
      emit_wire_store_i64(wfn, slot, boxed_tv[:value])
      if with_sets_global?(ctx, info[:name])
        emit_store_global_unless_const(wfn, ctx, info[:name], boxed_tv[:value])
    if ctx[:bindings][info[:name]] != nil
      ctx[:bindings][info[:name]] = nil
    # Infer iteration variable type from range bounds
    if info[:from_type] != nil
      ctx[:var_types][info[:name]] = info[:from_type]

    # Store phi and inc names for later
    info[:phi_reg] = phi_reg
    info[:inc_next] = inc_next
    i += 1

  # Set loop context: break to outermost exit, next to innermost inc
  outermost_exit = binding_info[0][:exit_label]
  innermost_inc = binding_info[binding_info.size() - 1][:inc_label]
  with_recycle_depth = wfn[:scope_recycle_stack].size()
  with_sid = next_scope_id(wfn)
  emit_scope_push(wfn, with_sid, node.body)
  push_loop_with_recycle_depth(wfn, outermost_exit, innermost_inc, nil, with_recycle_depth)

  if as_expr
    loop_info = current_loop(wfn)
    loop_info[:with_result] = result_ptr
    value = lower_body_value(ctx, node.body)
    if !block_terminated(wfn)
      emit_wire_store_i64(wfn, result_ptr, ensure_i64_value(wfn, value))
  else
    lower_program(ctx, node.body)
  pop_loop(wfn)
  if !block_terminated(wfn)
    emit_scope_pop(wfn, with_sid)
  else
    restore_recycle_scope_depth(wfn, with_recycle_depth)

  # Emit inc and exit blocks (inner to outer)
  i = binding_info.size() - 1
  while i >= 0
    info = binding_info[i]
    if !block_terminated(wfn)
      emit_wire_br(wfn, info[:inc_label], nil, nil)
    start_block(wfn, info[:inc_label])
    emit_wire_add_i64(wfn, info[:phi_reg], "1", info[:inc_next])
    emit_wire_br(wfn, info[:header_label], nil, nil)
    start_block(wfn, info[:exit_label])
    if with_saved_types[i] == with_absent
      with_var_types.delete(info[:name])
    else
      with_var_types[info[:name]] = with_saved_types[i]
    i -= 1
  i = outward.size() - 1
  while i >= 0
    restore_block_params(ctx, outward[i][:own])
    i -= 1
  ctx[:unboxed_vars] = with_outer_unboxed
  if own != nil
    restore_block_params(ctx, own)
  if as_expr
    result = next_temp(wfn)
    emit_wire_load_i64(wfn, result_ptr, result)
    return typed_value(:i64, result)
  nil

-> signal_block_exit(ctx, frame_reg, val_reg)
  wfn = ctx[:func]
  # Run the ensure bodies of begin regions opened inside this block
  # function that the non-local return abandons (spec 4.6.5), and drop all
  # its handlers: the runtime runs those still standing (__leave_to).
  emit_transfer_unwind(ctx, wfn, 0, 0)
  if block_terminated(wfn)
    return nil
  # This longjmp never reaches the block function's ret/finalizer, so clean
  # the function-body entry as well as all nested lexical scopes.
  emit_recycles_above_depth(wfn, 0)
  emit_wire_call_direct_void(wfn, [frame_reg, val_reg], "w_block_return_signal")
  emit_wire_unreachable(wfn)
  return nil

-> lower_break(ctx, node = nil)
  wfn = ctx[:func]
  loop_info = current_loop(wfn)
  if loop_info == nil && ctx[:break_frame] != nil
    frame = lower_var(ctx, Tungsten:AST:Var.new(ctx[:break_frame]))
    return signal_block_exit(ctx, ensure_i64_value(wfn, frame), w_nil.to_s())
  # A lambda, a thread or a goroutine belongs to no call: break leaves it.
  if loop_info == nil && ctx[:is_block] == true
    return lower_next(ctx)
  if loop_info == nil
    raise_stray_transfer(ctx, node, "break")
  if loop_info != nil
    if loop_info[:before_body] != nil
      materialize_bindings_since(ctx, loop_info[:before_body])
    # Run the ensure bodies and pop the frames of begin regions opened
    # inside the loop body that this break abandons (spec 4.6.5).
    base_eh = loop_info[:eh_depth]
    if base_eh == nil
      base_eh = wfn[:eh_depth]
    ensure_base = loop_info[:ensure_base]
    if ensure_base == nil
      ensure_base = wfn[:ensure_stack].size()
    emit_transfer_unwind(ctx, wfn, ensure_base, base_eh)
    if block_terminated(wfn)
      return nil
    recycle_depth = loop_info[:recycle_depth]
    if recycle_depth == nil
      recycle_depth = wfn[:scope_recycle_stack].size()
    emit_recycles_above_depth(wfn, recycle_depth)
    if loop_info[:with_result] != nil
      emit_wire_store_i64(wfn, loop_info[:with_result], w_nil.to_s())
    emit_wire_br(wfn, loop_info[:break_label], nil, nil)
  nil

-> raise_stray_transfer(ctx, node, word)
  # Bare `break` and `next` have no place of their own: name the function.
  row = node == nil ? nil : node.line
  if row == nil && ctx[:func][:is_toplevel] != true
    row = ctx[:func][:source_line]
  raise compile_error(:E_LOWER_STRAY_TRANSFER, word + " outside of a loop or block", ctx[:source_path], row, nil)

-> lower_next(ctx, node = nil)
  wfn = ctx[:func]
  # The value of the block; a loop has no use for it.
  value = node == nil ? nil : ast_get(node, :value)
  result = value == nil ? w_nil.to_s() : ensure_i64_value(wfn, lower_expression(ctx, value))
  if block_terminated(wfn)
    return nil
  # A loop inside a block owns next. Only a next outside such a loop
  # returns directly from the block to its iterator.
  loop_info = current_loop(wfn)
  if ctx[:is_block] == true && loop_info == nil
    # Leaving the block function runs the ensure bodies of and abandons the
    # frames of any begin regions opened inside it (spec 4.6.5).
    emit_transfer_unwind(ctx, wfn, 0, 0)
    if block_terminated(wfn)
      return nil
    # The finalizer handles the function-body scope before this ret; flush only
    # nested lexical scopes here so no value is recycled twice.
    emit_recycles_above_depth(wfn, 1)
    emit_return_instruction(wfn, wire_make_ret_i64(nil, result))
    return nil
  if loop_info == nil
    raise_stray_transfer(ctx, node, "next")
  if loop_info != nil
    if loop_info[:before_body] != nil
      materialize_bindings_since(ctx, loop_info[:before_body])
    # Run the ensure bodies and pop the frames of begin regions opened
    # inside the loop body that this next abandons (spec 4.6.5).
    base_eh = loop_info[:eh_depth]
    if base_eh == nil
      base_eh = wfn[:eh_depth]
    ensure_base = loop_info[:ensure_base]
    if ensure_base == nil
      ensure_base = wfn[:ensure_stack].size()
    emit_transfer_unwind(ctx, wfn, ensure_base, base_eh)
    if block_terminated(wfn)
      return nil
    recycle_depth = loop_info[:recycle_depth]
    if recycle_depth == nil
      recycle_depth = wfn[:scope_recycle_stack].size()
    emit_recycles_above_depth(wfn, recycle_depth)
    emit_wire_br(wfn, loop_info[:next_label], nil, nil)
  nil

# `recase [expr]` — re-dispatch the innermost enclosing case. With a value:
# store it as the new subject. Bare: re-evaluate the original subject (so
# `case next_token()` advances). Then branch back to the case's dispatch header
# (a synthetic loop back-edge; the subject var slot picks up the new value).
-> lower_recase(ctx, node)
  wfn = ctx[:func]
  info = current_case(wfn)
  if info == nil
    << "recase used outside a case statement"
    exit 1
  if node.value != nil
    if info[:subj_ptr] == nil
      << "recase with a value requires a case with a subject"
      exit 1
    new_tv = lower_expression(ctx, node.value)
    new_reg = ensure_i64_value(wfn, new_tv)
    materialize_bindings(ctx)
    emit_wire_store_i64(wfn, info[:subj_ptr], new_reg)
  elsif info[:subject_node] != nil
    # Bare recase on a value-case: re-evaluate the original subject expression.
    new_tv = lower_expression(ctx, info[:subject_node])
    new_reg = ensure_i64_value(wfn, new_tv)
    materialize_bindings(ctx)
    emit_wire_store_i64(wfn, info[:subj_ptr], new_reg)
  else
    # Bare recase on a subject-less cond-case: just re-test the conditions.
    materialize_bindings(ctx)
  # Branching back to the case header abandons any begin regions opened
  # between the header and this recase; run their ensure bodies and pop
  # their frames (spec 4.6.5).
  base_eh = info[:eh_depth]
  if base_eh == nil
    base_eh = wfn[:eh_depth]
  ensure_base = info[:ensure_base]
  if ensure_base == nil
    ensure_base = wfn[:ensure_stack].size()
  emit_transfer_unwind(ctx, wfn, ensure_base, base_eh)
  if block_terminated(wfn)
    return typed_value(:i64, w_nil.to_s())
  emit_wire_br(wfn, info[:redispatch_label], nil, nil)
  typed_value(:i64, w_nil.to_s())

# Scan a statement body for a `recase` that targets THIS case. Descends into
# if/while/begin/with bodies but STOPS at a nested case (which owns its own
# recase). Used to decide whether a case needs the structured re-dispatch form.
-> body_contains_recase?(body)
  if body == nil
    return false
  i = 0
  while i < body.size()
    if node_contains_recase?(body[i])
      return true
    i += 1
  false

-> node_contains_recase?(node)
  if node == nil || !is_ast_node?(node)
    return false
  t = ast_kind(node)
  if t == :recase
    return true
  if t == :case || t == :case_value
    return false
  if t == :if
    if body_contains_recase?(node.then_body)
      return true
    if body_contains_recase?(node.else_body)
      return true
    ec = node.elsif_clauses
    if ec != nil
      j = 0
      while j < ec.size()
        if ec[j] != nil && ec[j].size() >= 2 && body_contains_recase?(ec[j][1])
          return true
        j += 1
    return false
  if t == :while
    return body_contains_recase?(node.body)
  if t == :begin
    if body_contains_recase?(node.body)
      return true
    if body_contains_recase?(node.rescue_body)
      return true
    return body_contains_recase?(node.ensure_body)
  if t == :with || t == :parallel_with
    return body_contains_recase?(node.body)
  false

-> lower_return(ctx, node)
  wfn = ctx[:func]

  if ctx[:is_block] == true && ctx[:block_return_frame] != nil
    frame_reg = ctx[:block_return_frame]
    if frame_reg[0] != "%"
      frame_val = lower_var(ctx, Tungsten:AST:Var.new(frame_reg))
      frame_reg = ensure_i64_value(wfn, frame_val)
    if node.value != nil
      val = lower_expression(ctx, node.value)
      val_reg = ensure_i64_value(wfn, val)
    else
      val_reg = w_nil.to_s()
    return signal_block_exit(ctx, frame_reg, val_reg)

  if wfn[:exit_label] != nil && wfn[:result_slot] != nil
    if node.value != nil
      val = lower_expression(ctx, node.value)
      val_reg = ensure_i64_value(wfn, val)
    else
      val_reg = w_nil.to_s()
    # Returning from inside begin regions runs their ensure bodies and
    # abandons their frames (spec 4.6.5) — the fall-through pops/ensures
    # are never reached on this path.
    emit_transfer_unwind(ctx, wfn, 0, 0)
    if block_terminated(wfn)
      return nil
    # The common exit ret intentionally owns no recycle values: its catch edge
    # is reached by a runtime unwind, while a normal return must clean the
    # exact compile-time prefix live at this transfer before joining it.
    emit_recycles_above_depth(wfn, 0)
    emit_wire_store_i64(wfn, wfn[:result_slot], val_reg)
    emit_wire_br(wfn, wfn[:exit_label], nil, nil)
    return nil

  if node.value != nil
    val = lower_expression(ctx, node.value)
    val_reg = ensure_return_value(ctx, val, node.value)
  else
    val_reg = default_return_value(wfn)

  # Run the ensure bodies of and pop the frames of any begin regions this
  # return abandons (spec 4.6.5).
  emit_transfer_unwind(ctx, wfn, 0, 0)
  if block_terminated(wfn)
    return nil
  # Function-body values are injected once by insert_function_scope_recycles;
  # this path-specific flush covers only nested scopes abandoned by return.
  emit_recycles_above_depth(wfn, 1)

  if wfn[:return_type] == "i64"
    emit_return_instruction(wfn, wire_make_ret_i64(nil, val_reg))
  elsif wfn[:return_type] == "double" || wfn[:return_type] == "float"
    rinst = wire_make_ret_i64(nil, val_reg)
    wire_set(rinst, :ret_llvm_type, wfn[:return_type])
    emit_return_instruction(wfn, rinst)
  elsif wfn[:return_type] == "i32"
    # Truncate for main
    temp = next_temp(wfn)
    emit_wire_trunc_i64_i32(wfn, temp, val_reg)
    emit_return_instruction(wfn, wire_make_ret_i32(temp))
  nil

-> default_return_value(wfn)
  ret_type = wfn[:raw_return_type]
  if ret_type in (:f64 :raw_f64 :f32 :raw_f32)
    return "0.0"
  if ret_type != nil && is_raw_int_storage_type(ret_type)
    return "0"
  w_nil.to_s()

-> ensure_return_value(ctx, tv, node)
  wfn = ctx[:func]
  ret_type = wfn[:raw_return_type]
  if ret_type in (:f64 :raw_f64)
    return ensure_raw_f64(wfn, tv)
  if ret_type in (:f32 :raw_f32)
    return ensure_raw_f32(wfn, tv)
  if ret_type != nil && is_raw_int_storage_type(ret_type)
    inferred = nil
    if node != nil
      inferred = infer_type(node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    return ensure_raw_machine_int(wfn, tv, ret_type, inferred)
  ensure_i64_value(wfn, tv)

# -- Method definitions --

-> has_nonlocal_block_return(body)
  if body == nil
    return false
  i = 0
  while i < body.size()
    if has_nonlocal_block_return_in_node(body[i], false)
      return true
    i += 1
  false

-> has_nonlocal_block_return_in_node(node, in_block)
  if node == nil
    return false
  if type(node) == "Array"
    i = 0
    while i < node.size()
      if has_nonlocal_block_return_in_node(node[i], in_block)
        return true
      i += 1
    return false
  if !is_ast_node?(node)
    return false

  ntype = ast_kind(node)
  if ntype == :var || ntype == :int || ntype == :string || ntype == :symbol || ntype == :nil_lit || ntype == :bool || ntype == :ivar || ntype == :gvar || ntype == :cvar || ntype == :class_ref || ntype == :self_ref || ntype == :float || ntype == :char
    return false
  case ntype
  when :call
    if has_nonlocal_block_return_in_node(node.receiver, in_block)
      return true
    if has_nonlocal_block_return_in_node(node.args, in_block)
      return true
    if node.block != nil
      return has_nonlocal_block_return_in_node(node.block.body, true)
    return false
  when :return
    return in_block
  when :method_def, :fn_def, :class_def
    return false
  when :block
    return has_nonlocal_block_return_in_node(node.body, true)

  when :program
    return has_nonlocal_block_return_in_node(node.expressions, in_block)

  when :array
    return has_nonlocal_block_return_in_node(node.elements, in_block)

  when :hash_literal
    return has_nonlocal_block_return_in_node(node.entries, in_block)

  when :string_interp, :byte_array_interp
    return has_nonlocal_block_return_in_node(node.parts, in_block)

  when :typed_array_new, :typed_array, :view_access
    return has_nonlocal_block_return_in_node(node.size, in_block) || has_nonlocal_block_return_in_node(node.index, in_block)

  when :assign, :compound_assign
    return has_nonlocal_block_return_in_node(node.target, in_block) || has_nonlocal_block_return_in_node(node.value, in_block)

  when :multi_assign
    return has_nonlocal_block_return_in_node(node.targets, in_block) || has_nonlocal_block_return_in_node(node.value, in_block)

  when :binary_op, :and, :or, :target_and, :target_or
    return has_nonlocal_block_return_in_node(node.left, in_block) || has_nonlocal_block_return_in_node(node.right, in_block)

  when :unary_op, :not
    return has_nonlocal_block_return_in_node(node.operand, in_block)

  when :target_not
    return has_nonlocal_block_return_in_node(node.expression, in_block)

  when :in_test
    return has_nonlocal_block_return_in_node(node.lhs, in_block) || has_nonlocal_block_return_in_node(node.elements, in_block)

  when :range
    return has_nonlocal_block_return_in_node(node.from, in_block) || has_nonlocal_block_return_in_node(node.to, in_block)

  when :if
    if has_nonlocal_block_return_in_node(node.condition, in_block)
      return true
    if has_nonlocal_block_return_in_node(node.then_body, in_block)
      return true
    if has_nonlocal_block_return_in_node(node.elsif_clauses, in_block)
      return true
    return has_nonlocal_block_return_in_node(node.else_body, in_block)

  when :while
    return has_nonlocal_block_return_in_node(node.condition, in_block) || has_nonlocal_block_return_in_node(node.body, in_block)

  when :with, :parallel_with
    return has_nonlocal_block_return_in_node(node.bindings, in_block) || has_nonlocal_block_return_in_node(node.body, in_block)

  when :case
    return has_nonlocal_block_return_in_node(node.whens, in_block) || has_nonlocal_block_return_in_node(node.else_body, in_block)

  when :when
    return has_nonlocal_block_return_in_node(node.conditions, in_block) || has_nonlocal_block_return_in_node(node.body, in_block)

  when :case_value
    if has_nonlocal_block_return_in_node(node.subject, in_block)
      return true
    if has_nonlocal_block_return_in_node(node.arms, in_block)
      return true
    return has_nonlocal_block_return_in_node(node.else_body, in_block)

  when :case_arm
    if has_nonlocal_block_return_in_node(node.pattern, in_block)
      return true
    if has_nonlocal_block_return_in_node(node.guard, in_block)
      return true
    return has_nonlocal_block_return_in_node(node.body, in_block)

  when :safe_nav
    if has_nonlocal_block_return_in_node(node.receiver, in_block)
      return true
    if has_nonlocal_block_return_in_node(node.args, in_block)
      return true
    return has_nonlocal_block_return_in_node(node.block, in_block)

  when :rescue_expr
    return has_nonlocal_block_return_in_node(node.body, in_block) || has_nonlocal_block_return_in_node(node.fallback, in_block)

  when :puts
    vals = node.value
    i = 0
    while i < vals.size()
      if has_nonlocal_block_return_in_node(vals[i], in_block)
        return true
      i += 1
    return false

  when :print, :raise
    return has_nonlocal_block_return_in_node(node.value, in_block)

  when :module_def, :trait_def
    return has_nonlocal_block_return_in_node(node.body, in_block)

  when :gpu_kernel_def
    return false

  when :param
    return has_nonlocal_block_return_in_node(node.default, in_block)

  when :begin
    if has_nonlocal_block_return_in_node(node.body, in_block)
      return true
    if has_nonlocal_block_return_in_node(node.rescue_body, in_block)
      return true
    return has_nonlocal_block_return_in_node(node.ensure_body, in_block)

  when :yield, :super
    return has_nonlocal_block_return_in_node(node.args, in_block)

  when :go
    return has_nonlocal_block_return_in_node(node.body, in_block)

  when :schedule_def, :layout_def
    return has_nonlocal_block_return_in_node(node.directives, in_block)

  when :on_guard
    return has_nonlocal_block_return_in_node(node.predicate, in_block) || has_nonlocal_block_return_in_node(node.body, in_block)

  when :regex_match
    return has_nonlocal_block_return_in_node(node.regex, in_block) || has_nonlocal_block_return_in_node(node.subject, in_block)

  when :cidr_match
    return has_nonlocal_block_return_in_node(node.subject, in_block) || has_nonlocal_block_return_in_node(node.cidr, in_block)

  else
    false


# -- Case/When --

# True when any arm body (or the else body) of a value-case contains a recase
# that targets this case.
-> case_value_has_recase?(node)
  arms = node.arms
  i = 0
  while i < arms.size()
    if body_contains_recase?(arms[i].body)
      return true
    i += 1
  body_contains_recase?(node.else_body)

-> lower_case_value(ctx, node, discard_result = false)
  has_recase = case_value_has_recase?(node)

  # The switch_i64 fast path can't host the re-dispatch back-edge, so
  # recase-cases fall through to the if/elsif desugar below.
  if !has_recase
    switch_result = lower_case_value_switch(ctx, node, discard_result)
    if switch_result != nil
      return switch_result

  arms = node.arms
  if arms.size() == 0
    if node.else_body != nil
      return lower_body_value(ctx, node.else_body)
    return typed_value(:i64, w_nil.to_s())

  # Evaluate subject once and store in a var slot
  wfn = ctx[:func]
  subj_var = "__case_subj." + next_label(wfn, "cv")
  subj_ptr = ensure_var_slot(wfn, subj_var)
  subj_tv = lower_expression(ctx, node.subject)

  # Propagate subject type so comparisons in when-arms use raw ops. For
  # recase-cases the subject slot is rewritten by `recase` with a boxed value,
  # so it must stay boxed (skip the machine-int raw fast path) to keep the
  # initial store and the recase store type-consistent.
  subj_type = infer_type(node.subject, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  if !has_recase && subj_type != nil && is_machine_int_type(subj_type)
    # Machine int subject: store raw value directly (no boxing)
    raw_reg = ensure_raw_machine_int(wfn, subj_tv, subj_type, subj_type)
    emit_wire_store_i64(wfn, subj_ptr, raw_reg)
    ctx[:var_types][subj_var] = subj_type
  else
    subj_reg = ensure_i64_value(wfn, subj_tv)
    emit_wire_store_i64(wfn, subj_ptr, subj_reg)
    # The slot holds a BOXED value; recording a float type would make the
    # when-arm comparisons read it as a raw f64 (invalid bitcast IR). Only
    # propagate types whose var reads expect boxed storage.
    if !has_recase && subj_type != nil && subj_type != :float && !is_machine_float_type(subj_type)
      ctx[:var_types][subj_var] = subj_type

  # recase: open the re-dispatch header (a synthetic loop). `recase` rewrites
  # subj_var and branches back here; the if/elsif chain below re-reads subj_var.
  if has_recase
    redispatch_header = next_label(wfn, "recase.head")
    materialize_bindings(ctx)
    emit_wire_br(wfn, redispatch_header, nil, nil)
    start_block(wfn, redispatch_header)
    push_case(wfn, {subj_ptr: subj_ptr, subject_node: node.subject, redispatch_label: redispatch_header})

  # Build a pre-lowered AST node that loads from the var slot
  subj_ref = Tungsten:AST:Var.new(subj_var)

  # First arm → if condition
  first = arms[0]
  condition = case_value_pattern_condition(subj_ref, first.pattern)
  if first.guard != nil
    condition = Tungsten:AST:And.new(condition, first.guard)

  # Remaining arms → elsif clauses
  elsif_clauses = []
  ai = 1
  while ai < arms.size()
    arm = arms[ai]
    arm_cond = case_value_pattern_condition(subj_ref, arm.pattern)
    if arm.guard != nil
      arm_cond = Tungsten:AST:And.new(arm_cond, arm.guard)
    elsif_clauses.push([arm_cond, arm.body])
    ai += 1

  if_node = Tungsten:AST:If.new(condition, first.body, elsif_clauses, node.else_body)
  result = lower_if_expr(ctx, if_node)
  if has_recase
    pop_case(wfn)
  result

-> case_switch_const_int_value(ctx, pattern)
  pk = ast_kind(pattern)
  if pk == :int || pk == :char
    return pattern.value.to_i()
  if pk == :var && ctx != nil && ctx[:func][:name] != "main"
    nm = pattern.name
    mod = ctx[:mod]
    clits = mod[:top_level_const_values]
    ilits = mod[:top_level_int_literals]
    has_c = clits != nil && clits.has_key?(nm)
    has_i = !has_c && ilits != nil && ilits.has_key?(nm)
    if (has_c || has_i) && !pipe_ident_shadowed?(ctx, nm)
      lac = ctx[:local_assignment_counts]
      if lac == nil || lac[nm] == nil
        v = has_c ? clits[nm] : ilits[nm]
        if type(v) == "Int"
          return v
  nil

-> case_switch_literal_value(ctx, pattern)
  iv = case_switch_const_int_value(ctx, pattern)
  if iv != nil
    return iv
  # SSO-5 symbols / strings (≤5 bytes) have a deterministic
  # compile-time WValue. Symbols add the `| 1` symbol bit; strings
  # don't. Medium-length (6-61 bytes) symbols and strings are also
  # switchable — slab-interned at module-load with a WValue of the
  # form `w_tag_stringsym + 12 + slot_index * 16`, but slot_index
  # isn't assigned until build_string_wvalues runs at emit time.
  # Those go through the string_id deferral path (returning nil
  # here so the caller can detect and register the string).
  if ast_kind(pattern) == :symbol
    s = pattern.value.to_s()
    if utf8_byte_length(s) <= 5
      return sso5_wvalue(s) + 1
  if ast_kind(pattern) == :string
    s = pattern.value.to_s()
    if utf8_byte_length(s) <= 5
      return sso5_wvalue(s)
  nil

# Returns :symbol if every arm pattern is a switchable symbol
# literal (SSO-5 or slab-interned), :string if every arm is a
# switchable string literal, nil otherwise. Mixed arm types are
# rejected — case-on-string vs case-on-symbol semantics differ at
# runtime equality (symbol bit), and mixing them in one switch
# would conflate the two interned spaces. Heap-mode literals
# (>61 bytes) disqualify the whole switch because their WValues
# are allocator-dependent.
-> case_switch_interned_kind(arms, no_static_slab = false)
  max_len = no_static_slab ? 5 : 61
  k = nil
  i = 0
  while i < arms.size()
    pattern = arms[i].pattern
    pk = ast_kind(pattern)
    if pk != :symbol && pk != :string
      return nil
    if k == nil
      k = pk
    elsif k != pk
      return nil
    s = pattern.value.to_s()
    if utf8_byte_length(s) > max_len
      return nil
    i += 1
  k

-> case_switch_simple_body?(body)
  if body == nil || body.size() == 0
    return false
  i = 0
  while i < body.size()
    t = ast_kind(body[i])
    if t in (:with :parallel_with :begin :method_def :fn_def :class_def)
      return false
    i += 1
  true

-> case_switch_stmt_equiv?(a, b)
  if licm_expr_equiv?(a, b)
    return true
  if a == nil || b == nil || !is_ast_node?(a) || !is_ast_node?(b)
    return false
  ka = ast_kind(a)
  kb = ast_kind(b)
  if ka != kb
    return false
  case ka
  when :nil_lit, :break
    return true
  when :return, :next, :raise
    return case_switch_stmt_equiv?(a.value, b.value)
  when :assign
    return case_switch_stmt_equiv?(a.target, b.target) && case_switch_stmt_equiv?(a.value, b.value)
  when :compound_assign
    return a.op == b.op && case_switch_stmt_equiv?(a.target, b.target) && case_switch_stmt_equiv?(a.value, b.value)
  when :binary_op, :and, :or
    return (ka != :binary_op || a.op == b.op) && case_switch_stmt_equiv?(a.left, b.left) && case_switch_stmt_equiv?(a.right, b.right)
  when :unary_op, :not
    return (ka == :not || a.op == b.op) && case_switch_stmt_equiv?(a.operand, b.operand)
  when :if
    if (a.elsif_clauses != nil && a.elsif_clauses.size() > 0) || (b.elsif_clauses != nil && b.elsif_clauses.size() > 0)
      return false
    return case_switch_stmt_equiv?(a.condition, b.condition) && case_switch_body_equiv?(a.then_body, b.then_body) && case_switch_body_equiv?(a.else_body, b.else_body)
  else
    false

-> case_switch_body_equiv?(b1, b2)
  if b1 == nil && b2 == nil
    return true
  if b1 == nil || b2 == nil || b1.size() != b2.size() || b1.size() > 16
    return false
  i = 0
  while i < b1.size()
    if !case_switch_stmt_equiv?(b1[i], b2[i])
      return false
    i += 1
  true

# True when every arm pattern is a compile-time integer (or char) literal or
# unshadowed top-level integer constant. Used to relax the case-switch gate the
# same way case_switch_interned_kind relaxes it for symbol/string arms: when the
# arm patterns themselves determine the literal type, we don't need infer_type
# to confirm the subject's type. A boxed subject goes through w_case_int_key,
# which gives anything that equals no machine integer (nil, a string, a wide
# BigInt) the one key that is never an arm, so it falls through to the default.
-> case_switch_all_int_literals?(ctx, arms)
  i = 0
  while i < arms.size()
    if case_switch_const_int_value(ctx, arms[i].pattern) == nil
      return false
    i += 1
  true

-> lower_case_value_switch(ctx, node, discard_result)
  arms = node.arms
  if arms.size() < 3
    return nil
  if node.else_body != nil && !case_switch_simple_body?(node.else_body)
    return nil

  # Four switchable shapes:
  #   1a. All arms are integer literals AND subject infers to an
  #       integer-like type → dispatch with dense-range heuristic.
  #   1b. All arms are integer literals (regardless of subject's
  #       inferred type) → trust the arm literals as switch keys.
  #       Mismatched subjects don't match any arm.
  #   2. All arms are symbol literals (≤61 bytes) → keys are the
  #      symbols' WValues with the `| 1` symbol bit set.
  #   3. All arms are string literals (≤61 bytes) → same as (2)
  #      but without the symbol bit; subject must hold a string
  #      WValue at runtime.
  # For (2) and (3): SSO-5 keys are inline i64 literals; medium
  # (6-61 byte) keys defer to emit time via the string_id form,
  # where build_string_wvalues assigns slot indices and the
  # emitter resolves to the slab WValue. Sparse keys are fine
  # (LLVM uses binary search).
  interned_kind = case_switch_interned_kind(arms, ctx[:mod][:no_static_slab] == true)
  symbol_switch = interned_kind == :symbol
  string_switch = interned_kind == :string
  interned_switch = symbol_switch || string_switch
  all_int_arms = case_switch_all_int_literals?(ctx, arms)
  subj_type = infer_type(node.subject, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  # If we have neither an interned-arm shape nor an all-integer-arm
  # shape, we need the subject's type to confirm it's integer-like.
  # When all arms ARE integer literals, the arm types determine the
  # value space — relax the subject-type gate (same principle as the
  # interned-switch relaxation). Still reject if subj_type is known
  # to be incompatible (e.g. :string), since the case would always
  # take the default and we'd waste compile time on a switch that
  # never matches.
  if !interned_switch && !all_int_arms
    if subj_type == nil || !is_integer_like_type(subj_type) || is_machine_int128_type(subj_type)
      return nil
  if all_int_arms && subj_type != nil && (!is_integer_like_type(subj_type) || is_machine_int128_type(subj_type)) && !interned_switch
    # Subject statically known to be no machine word → don't compile as int switch.
    return nil
  # A Float equals an integer literal, but not an integer constant. One key
  # cannot say both, so such a mix needs a subject that is never a Float.
  literal_arms = 0
  i = 0
  while i < arms.size()
    if ast_kind(arms[i].pattern) == :int
      literal_arms += 1
    i += 1
  if all_int_arms && subj_type == nil && literal_arms > 0 && literal_arms < arms.size()
    return nil

  seen = {}
  cases = []
  min_v = nil
  max_v = nil
  i = 0
  while i < arms.size()
    arm = arms[i]
    if arm.guard != nil
      return nil
    if !case_switch_simple_body?(arm.body)
      return nil
    pattern = arm.pattern
    v = case_switch_literal_value(ctx, pattern)
    str_id = nil
    if v == nil
      # Medium-length symbol/string (6-61 bytes): defer WValue to
      # emit time via string_id. Bail unless this is an
      # interned-switch shape.
      if !interned_switch
        return nil
      s = pattern.value.to_s()
      str_id = module_string_constant(ctx[:mod], s)
      key = "sid:" + str_id.to_s()
      if seen[key] == true
        return nil
      seen[key] = true
      cases.push({value: nil, string_id: str_id, arm: arm})
    else
      # Skip i64-min conservatively; spelling -2^63 is not portable across
      # host/self-host literal paths.
      max_i64 = 9223372036854775807
      if v < 0 - max_i64 || v > max_i64
        return nil
      key = v.to_s()
      if seen[key] == true
        return nil
      seen[key] = true
      if min_v == nil || v < min_v
        min_v = v
      if max_v == nil || v > max_v
        max_v = v
      cases.push({value: v, arm: arm})
    i += 1

  # Density check applies only to the type-inferred integer-switch
  # shape (case 1a). For interned switches and all-integer-arm
  # switches with non-inferred subjects (case 1b), LLVM picks the
  # right lowering strategy (jump table, bit test, or binary
  # search) based on the actual key distribution — any of which is
  # strictly better than the O(N) if-chain. KIND_X-style dispatches
  # have sparse keys (~1-150) but ≥3 arms; LLVM handles them well
  # via binary search even though they fail the 2N-span heuristic.
  if !interned_switch && !all_int_arms
    span = max_v - min_v + 1
    if span > arms.size() * 2
      return nil

  wfn = ctx[:func]
  # A switch in statement position still evaluates each selected
  # arm, but never needs a merged WValue. Boxing an ignored raw u64
  # here can allocate a BigInt even if no consumer reads the slot.
  result_ptr = nil
  if !discard_result
    result_var = "__case_switch." + next_label(wfn, "cs")
    result_ptr = ensure_var_slot(wfn, result_var)
    emit_wire_store_i64(wfn, result_ptr, w_nil.to_s())

  subj_tv = lower_expression(ctx, node.subject)
  # Interned (symbol/string) subject: the WValue's raw i64 bits ARE
  # the switch key. No unbox needed because the keys are themselves
  # raw WValue bits. Use ensure_i64_value to materialize the boxed
  # WValue in a register; the LLVM switch_i64 treats it as i64.
  subj_raw = nil
  if interned_switch
    subj_boxed = ensure_i64_value(wfn, subj_tv)
    # Canonicalize: slab-stored/heap short strings and symbols carry
    # different WValue bits than the SSO literal keys baked into the
    # switch; __w_switch_canonical_fast handles inline/slab in registers
    # and falls back to w_switch_canonical for heap/rope values.
    subj_raw = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [subj_boxed], nil, nil, "__w_switch_canonical_fast", nil, nil, subj_raw)
  elsif subj_tv[:type] in (:char :raw_int :raw_i64 :raw_u64)
    subj_raw = ensure_raw_machine_int(wfn, subj_tv, :i64, subj_type)
  else
    subj_boxed = ensure_i64_value(wfn, subj_tv)
    subj_raw = next_temp(wfn)
    key_fn = literal_arms > 0 ? "__w_case_int_key_lit_fast" : "__w_case_int_key_fast"
    emit_wire_call_direct_i64(wfn, nil, [subj_boxed], nil, nil, key_fn, nil, nil, subj_raw)
  default_label = next_label(wfn, "case.default")
  end_label = next_label(wfn, "case.end")

  i = 0
  while i < cases.size()
    shared_label = nil
    if i > 0 && case_switch_body_equiv?(cases[i][:arm].body, cases[i - 1][:arm].body)
      shared_label = cases[i - 1][:label]
    if shared_label != nil
      cases[i][:label] = shared_label
      cases[i][:shared_body] = true
    else
      cases[i][:label] = next_label(wfn, "case.arm")
    i += 1

  # is_symbol tells the emitter whether to OR in the `| 1` symbol
  # bit when resolving medium-length string_id keys. SSO-5 keys
  # already have the bit baked into their literal value, so they
  # don't need this flag.
  materialize_bindings(ctx)
  # Most values in a sparse word-sized domain miss. Test membership
  # before entering the comparison tree. Mask the shift count for LLVM,
  # then keep the full key in the switch to reject aliases such as -1
  # and 127 for key 63. Share the existing default edge and arm bodies.
  if !wire_target[:cinder_arm64] && !interned_switch && cases.size() >= 4 && cases.size() <= 12 && min_v >= 0 && max_v <= 63 && max_v - min_v + 1 >= 4 * cases.size()
    bits = 0 ## u64
    i = 0
    while i < cases.size()
      bits = bits | ((1 ## u64) << cases[i][:value])
      i += 1
    shift = next_temp(wfn)
    shifted = next_temp(wfn)
    bit = next_temp(wfn)
    present = next_temp(wfn)
    probe = next_label(wfn, "case.probe")
    emit_wire_and_i64(wfn, subj_raw, "63", shift)
    emit_wire_lshr_i64(wfn, (bits ## i64).to_s(), shift, shifted)
    emit_wire_and_i64(wfn, shifted, "1", bit)
    emit_wire_icmp_i64(wfn, bit, "ne", "0", present)
    emit_wire_cond_br(wfn, present, default_label, :unlikely, probe)
    start_block(wfn, probe)
    # Keep sparse hits on a comparison tree on AArch64. LLVM otherwise
    # builds a second, dependent table lookup after the membership test.
    # A stride of five lowers to one shifted add, keeps every case an
    # immediate, and is invertible modulo 2^64 (even for unbounded keys).
    # Apply it only to the hit edge. Dense switches in the same function
    # must remain eligible for tables.
    if wire_target[:arm64]
      spaced = next_temp(wfn)
      emit_wire_mul_i64(wfn, subj_raw, "5", spaced)
      subj_raw = spaced
      i = 0
      while i < cases.size()
        cases[i][:value] = cases[i][:value] * 5
        i += 1
  emit_wire_switch_i64(wfn, cases, default_label, symbol_switch, subj_raw)

  end_reachable = false
  i = 0
  while i < cases.size()
    c = cases[i]
    if c[:shared_body] != true
      start_block(wfn, c[:label])
      body = c[:arm].body
      if body != nil && body.size() > 0
        lower_if_expr_body(ctx, wfn, body, result_ptr)
      materialize_bindings(ctx)
      if !block_terminated(wfn)
        emit_wire_br(wfn, end_label, nil, nil)
        end_reachable = true
    i += 1

  start_block(wfn, default_label)
  if node.else_body != nil && node.else_body.size() > 0
    lower_if_expr_body(ctx, wfn, node.else_body, result_ptr)
  materialize_bindings(ctx)
  if !block_terminated(wfn)
    emit_wire_br(wfn, end_label, nil, nil)
    end_reachable = true

  if !end_reachable
    return typed_value(:i64, w_nil.to_s())
  start_block(wfn, end_label)
  if discard_result
    return typed_value(:i64, w_nil.to_s())
  result = next_temp(wfn)
  emit_wire_load_i64(wfn, result_ptr, result)
  typed_value(:i64, result)

# True when any when-arm body (or the else body) of a subject-less cond-case
# contains a recase targeting this case.
-> case_cond_has_recase?(node)
  whens = node.whens
  i = 0
  while i < whens.size()
    if body_contains_recase?(whens[i].body)
      return true
    i += 1
  body_contains_recase?(node.else_body)

-> lower_case(ctx, node)
  whens = node.whens
  if whens.size() == 0
    if node.else_body != nil
      return lower_body_value(ctx, node.else_body)
    return typed_value(:i64, w_nil.to_s())

  wfn = ctx[:func]
  has_recase = case_cond_has_recase?(node)

  # recase: open the re-dispatch header. A subject-less case has no subject to
  # rewrite — bare `recase` just re-tests the conditions (subj_ptr/subject_node
  # are nil; lower_recase only branches back).
  if has_recase
    redispatch_header = next_label(wfn, "recase.head")
    materialize_bindings(ctx)
    emit_wire_br(wfn, redispatch_header, nil, nil)
    start_block(wfn, redispatch_header)
    push_case(wfn, {subj_ptr: nil, subject_node: nil, redispatch_label: redispatch_header})

  # First when → if condition (OR multiple conditions)
  first = whens[0]
  condition = first.conditions[0]
  ci = 1
  while ci < first.conditions.size()
    condition = Tungsten:AST:Or.new(condition, first.conditions[ci])
    ci += 1

  # Remaining whens → elsif clauses
  elsif_clauses = []
  wi = 1
  while wi < whens.size()
    w = whens[wi]
    wcond = w.conditions[0]
    wci = 1
    while wci < w.conditions.size()
      wcond = Tungsten:AST:Or.new(wcond, w.conditions[wci])
      wci += 1
    elsif_clauses.push([wcond, w.body])
    wi += 1

  if_node = Tungsten:AST:If.new(condition, first.body, elsif_clauses, node.else_body)
  result = lower_if_expr(ctx, if_node)
  if has_recase
    pop_case(wfn)
  result

# Lower a @fastmath / @strictmath scoped block.
# Temporarily sets ctx[:math_mode_override] to :fast or :strict so float_inst_flags
# and the fmuladd peephole see the right mode while lowering the body.
# The block is a hash node {node: :fastmath_block, body: [stmts]}.
-> lower_mathmode_block(ctx, node, mode)
  saved_override = ctx[:math_mode_override]
  ctx[:math_mode_override] = mode
  body = node[:body]
  result = lower_body_value(ctx, body)
  ctx[:math_mode_override] = saved_override
  result

# Lower a `Math.promote / Math.trap / Math.wrap -> body` scoped integer-
# overflow-mode block. Temporarily sets ctx[:overflow_mode] (:promote /
# :trap / :wrap) so that default int +/-/* inside the body route through the
# guarded promote/trap path (or explicit native silent-wrap) in
# lower_binary_op. LEXICAL: only governs the block's own statements; called
# functions keep their own mode. NESTING: inner overrides outer; the
# enclosing mode is restored on exit. The block is a hash node
# {node: :overflow_block, mode:, body: [stmts]}.
-> lower_overflow_block(ctx, node)
  saved_mode = ctx[:overflow_mode]
  ctx[:overflow_mode] = node[:mode]
  result = lower_body_value(ctx, node[:body])
  ctx[:overflow_mode] = saved_mode
  result

-> lower_body_value(ctx, body)
  wfn = ctx[:func]
  if body == nil || body.size() == 0
    return typed_value(:i64, w_nil.to_s())

  i = 0
  while i < body.size() - 1
    lower_statement(ctx, body[i])
    if block_terminated(wfn)
      return typed_value(:i64, w_nil.to_s())
    i += 1

  last = body[body.size() - 1]
  last_t = ast_kind(last)
  # (:begin left OFF this list 2026-07-22: begin/rescue is a value expression)
  if last_t in (:return :break :next :recase :puts :print :raise :while :method_def :fn_def :class_def :multi_assign :on_guard :go)
    lower_statement(ctx, last)
    return typed_value(:i64, w_nil.to_s())
  lower_expression(ctx, last)

-> case_value_pattern_condition(subject, pattern)
  if ast_kind(pattern) == :range
    lower_cmp = Tungsten:AST:BinaryOp.new(subject, :GTE, pattern.from)
    upper_op = :LTE
    if pattern.exclusive == true
      upper_op = :LT
    upper_cmp = Tungsten:AST:BinaryOp.new(subject, upper_op, pattern.to)
    return Tungsten:AST:And.new(lower_cmp, upper_cmp)
  # CIDR pattern: case ip when 10.0.0.0/8 → w_ipv4_in_cidr(subject, cidr)
  if ast_kind(pattern) == :cidr4
    return Tungsten:AST:CidrMatch.new(subject, pattern)
  if ast_kind(pattern) == :regex
    return Tungsten:AST:RegexMatch.new(pattern, subject)
  Tungsten:AST:BinaryOp.new(subject, :EQ, pattern)

# -- Exception handling --

# Emit `count` w_exception_pop calls. Used by every control transfer that
# abandons open begin/rescue try regions (return/break/next/recase): the
# fall-through pop in lower_begin is never reached on those paths, and a
# stale frame left on w_exception_stack makes the next raise longjmp into
# a dead (since-clobbered) stack frame.
-> emit_eh_pops(wfn, count)
  i = 0
  while i < count
    emit_wire_call_direct_void(wfn, [], "w_exception_pop")
    i += 1
  nil

# Unwind emission for a control transfer (return/break/next/recase) that
# abandons enclosing begin regions. Spec 4.6.5: every exit path runs the
# ensure bodies of the regions it leaves, innermost first, AFTER the
# transfer's value has been computed. Each region's exception frame is
# popped BEFORE its ensure body is lowered so an error raised inside an
# ensure propagates to handlers OUTSIDE its begin (never its own rescue).
# Unwinds down to ensure-stack size `ensure_base` and frame depth `eh_base`;
# compile-time bookkeeping is restored before returning because this
# sequence is emitted on one branch while lowering continues lexically.
# An ensure body may itself terminate the block (unconditional raise or
# return — those override the in-flight transfer, matching the
# interpreter's pending-error shape); emission stops there and the caller
# must check block_terminated before emitting the transfer itself.
-> emit_transfer_unwind(ctx, wfn, ensure_base, eh_base)
  stack = wfn[:ensure_stack]
  saved_depth = wfn[:eh_depth]
  saved = []
  while stack.size() > ensure_base && !block_terminated(wfn)
    entry = stack.pop()
    saved.push(entry)
    emit_eh_pops(wfn, wfn[:eh_depth] - entry[:eh_base])
    wfn[:eh_depth] = entry[:eh_base]
    lower_program(ctx, entry[:body])
  if !block_terminated(wfn)
    emit_eh_pops(wfn, wfn[:eh_depth] - eh_base)
  i = saved.size() - 1
  while i >= 0
    stack.push(saved[i])
    i -= 1
  wfn[:eh_depth] = saved_depth
  nil

# want_value: begin/rescue in VALUE position (last expression of a method,
# case arm, or if arm, or an assignment rhs) produces the last expression of
# whichever arm ran — via a result slot rather than a phi, because the
# ensure/unwind machinery gives the merge block an open-ended predecessor
# set. Statement position (want_value false) keeps the historical
# discard-everything behavior. Before 2026-07-22 (round-3 bug 2) value
# position silently produced nil from BOTH arms.
-> lower_nonraising_begin(ctx, node, want_value)
  wfn = ctx[:func]
  ensure_entry = nil
  if node.ensure_body != nil
    ensure_entry = {body: node.ensure_body, eh_base: wfn[:eh_depth]}
    wfn[:ensure_stack].push(ensure_entry)

  result = typed_value(:i64, w_nil.to_s())
  if want_value
    result = lower_body_value(ctx, node.body)
  else
    lower_program(ctx, node.body)

  if ensure_entry != nil
    wfn[:ensure_stack].pop()
    if !block_terminated(wfn)
      lower_program(ctx, node.ensure_body)
      materialize_bindings(ctx)
  result

-> eh_discard_push(wfn, flag)
  stk = wfn[:eh_discard_stack]
  if stk == nil
    stk = []
    wfn[:eh_discard_stack] = stk
  stk.push(flag)

-> eh_discard_pop(wfn)
  stk = wfn[:eh_discard_stack]
  if stk != nil && stk.size() > 0
    stk.pop()

-> eh_discard_top?(wfn)
  stk = wfn[:eh_discard_stack]
  stk != nil && stk.size() > 0 && stk[stk.size() - 1] == true

-> raise_value_pure_discardable?(ctx, val_node)
  if val_node == nil
    return true
  if !is_ast_node?(val_node)
    return false
  vk = ast_kind(val_node)
  if vk in (:string :int :float :symbol :bool :nil_lit)
    return true
  if vk == :var && !val_node.name.ends_with?("!") && ctx[:var_types] != nil && ctx[:var_types][val_node.name] != nil
    return true
  if vk == :string_interp
    parts = val_node.parts
    if parts == nil
      return true
    pi = 0
    while pi < parts.size()
      part = parts[pi]
      if part[0] != :str
        pexpr = part[1]
        if !raise_value_pure_discardable?(ctx, pexpr)
          return false
        pt = normalize_type_symbol(infer_type(pexpr, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))
        if !no_raise_scalar_type?(pt)
          return false
      pi += 1
    return true
  if vk == :binary_op && val_node.op in (:PLUS :MINUS :STAR)
    if !raise_value_pure_discardable?(ctx, val_node.left) || !raise_value_pure_discardable?(ctx, val_node.right)
      return false
    return body_cannot_raise?(ctx, val_node)
  if vk == :call && val_node.block == nil
    if val_node.receiver != nil && is_ast_node?(val_node.receiver) && ast_kind(val_node.receiver) == :class_ref && val_node.name == "new"
      cname = val_node.receiver.name
      if cname in ("Exception" "Error" "ArgumentError" "RangeError" "TypeError" "NameError" "NoMethodError" "KeyError" "IndexError" "ZeroDivisionError" "OverflowError" "FrozenError" "NotImplementedError" "StopIteration" "IOError" "ParseError" "AssertionError")
        if ctx[:mod][:class_constructor_fn_names] != nil && ctx[:mod][:class_constructor_fn_names][cname + ".new/" + val_node.args.size().to_s()] == nil
          if val_node.args.size() == 0
            return true
          if val_node.args.size() == 1
            return raise_value_pure_discardable?(ctx, val_node.args[0])
    if val_node.receiver != nil && val_node.name == "to_s" && val_node.args.size() == 0 && raise_value_pure_discardable?(ctx, val_node.receiver)
      rt = normalize_type_symbol(infer_type(val_node.receiver, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps))
      return no_raise_scalar_type?(rt)
  false

# A raise leaves the try body between any two statements, so a variable that is
# assigned there and used by the rescue or ensure body lives in a slot from the
# start: a register would be lost with the body.
-> reserve_rescue_slots(ctx, node)
  wfn = ctx[:func]
  assigned = {}
  scan_assigns_for_params(node.body, assigned)
  names = assigned.keys()
  i = 0
  while i < names.size()
    name = names[i]
    if wfn[:var_slots][name] == nil && ctx[:bindings][name] == nil && !wfn[:params].include?(name)
      if closure_binding_var_use_count(node.rescue_body, name) + closure_binding_var_use_count(node.ensure_body, name) > 0
        ensure_var_slot(wfn, name)
    i += 1
  nil

-> lower_begin(ctx, node, want_value = false)
  wfn = ctx[:func]

  # A closed-world no-raise proof makes the landing pad unreachable. Keep the
  # normal body and ensure semantics, but emit no heap/TLS frame, setjmp, or
  # rescue CFG at all. Unknown operations and integer division retain the
  # ordinary handler path. A begin with no clause at all (membership tests
  # become one) handles nothing, so it is the same plain body.
  if (node.rescue_body == nil && node.rescue_var == nil && node.ensure_body == nil) || body_cannot_raise?(ctx, node.body)
    return lower_nonraising_begin(ctx, node, want_value)

  result_ptr = nil
  if want_value
    result_var = "__begin_expr." + next_label(wfn, "be")
    result_ptr = ensure_var_slot(wfn, result_var)
    emit_wire_store_i64(wfn, result_ptr, w_nil.to_s())

  # Bare untyped rescue (`rescue_var == nil`) that does not re-raise after
  # `ensure` ignores the exception payload completely. Push a discard-marked
  # frame so runtime raise sites skip error-object allocation & formatting.
  # An `ensure` always asks what it caught: the exit of a block passes through.
  discard_err = node.rescue_var == nil && node.ensure_body == nil
  push_fn = discard_err ? "w_exception_push_discard" : "w_exception_push"
  if node.ensure_body != nil
    push_fn = "w_exception_push_ensure"

  # Push exception frame: buf = push_fn()
  buf = next_temp(wfn)
  emit_wire_call_direct_ptr(wfn, [], push_fn, buf)

  # setjmp(buf) → 0 = normal, non-zero = exception
  sj = next_temp(wfn)
  emit_wire_setjmp(wfn, buf, sj)

  # Branch: 0 → try, else → rescue
  cmp = next_temp(wfn)
  emit_wire_icmp_eq_i32(wfn, sj, "0", cmp)

  try_label = next_label(wfn, "try")
  rescue_label = next_label(wfn, "rescue")
  end_label = next_label(wfn, "begin.end")

  # The landing pads (rescue, rescue.fail) and begin.end are reached from
  # blocks the try and rescue bodies do not dominate, so a binding made in
  # one arm must not reach them. Materializing at a non-terminated arm's end
  # leaves only bindings that dominate everything; an arm that ends in
  # return/raise/break leaves its bindings unflushed, and the next block's
  # materialize_bindings would store that arm's register where it does not
  # dominate (`Instruction does not dominate all uses`). Each of those
  # blocks starts from the bindings valid here instead.
  entry_bindings = lv_bindings_copy(ctx[:bindings])
  reserve_rescue_slots(ctx, node)

  emit_wire_cond_br(wfn, cmp, rescue_label, nil, try_label)

  # Try block. The frame is live for exactly the try body's lowering:
  # return/break/next/recase lowered inside it consult eh_depth to pop it.
  # An `ensure` clause additionally guards both the try and rescue bodies:
  # its entry sits on ensure_stack while they lower, so any control
  # transfer out of them replays the ensure body at the transfer site
  # (emit_transfer_unwind). It is OFF the stack while the ensure body
  # itself lowers — an exit from inside ensure must not re-run it.
  start_block(wfn, try_label)
  try_recycle_depth = wfn[:scope_recycle_stack].size()
  try_sid = next_scope_id(wfn)
  emit_scope_push(wfn, try_sid, node.body)
  ensure_entry = nil
  if node.ensure_body != nil
    ensure_entry = {body: node.ensure_body, eh_base: wfn[:eh_depth]}
  wfn[:eh_depth] = wfn[:eh_depth] + 1
  eh_discard_push(wfn, discard_err)
  if ensure_entry != nil
    wfn[:ensure_stack].push(ensure_entry)
  if result_ptr != nil && node.body != nil && node.body.size() > 0
    lower_if_expr_body(ctx, wfn, node.body, result_ptr)
  else
    lower_program(ctx, node.body)
  if ensure_entry != nil
    wfn[:ensure_stack].pop()
  eh_discard_pop(wfn)
  wfn[:eh_depth] = wfn[:eh_depth] - 1
  if !block_terminated(wfn)
    materialize_bindings(ctx)
    emit_scope_pop(wfn, try_sid)
    emit_wire_call_direct_void(wfn, [], "w_exception_pop")
    if node.ensure_body != nil
      lower_program(ctx, node.ensure_body)
      materialize_bindings(ctx)
    if !block_terminated(wfn)
      emit_wire_br(wfn, end_label, nil, nil)
  else
    restore_recycle_scope_depth(wfn, try_recycle_depth)

  # Rescue block
  start_block(wfn, rescue_label)
  ctx[:bindings] = lv_bindings_copy(entry_bindings)
  rescue_sid = next_scope_id(wfn)
  err = nil
  if !discard_err
    err = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [], nil, nil, "w_exception_error", nil, nil, err)
  emit_wire_call_direct_void(wfn, [], "w_exception_pop")
  if node.rescue_var != nil
    ptr = ensure_var_slot(wfn, node.rescue_var)
    emit_wire_store_i64(wfn, ptr, err)
    if stores_top_level?(ctx, node.rescue_var) && ctx[:mod][:top_level_vars][node.rescue_var] == true
      emit_store_global_unless_const(wfn, ctx, node.rescue_var, err)
  rescue_recycle_depth = wfn[:scope_recycle_stack].size()
  emit_scope_push(wfn, rescue_sid, node.rescue_body)
  # A raise INSIDE the rescue body must still run this begin's ensure before
  # it propagates (spec 4.6.5; the interpreter already does). The try frame
  # was consumed by this landing pad, so guard the rescue body with a second
  # frame whose landing pad runs the ensure body and re-raises. Typed rescue
  # clauses rely on it: an unmatched class re-raises the original error from
  # the rescue body. Emitted only when there is both a rescue body and an
  # ensure clause — the common begin/rescue pays nothing.
  rescue_guard = node.rescue_body != nil && node.ensure_body != nil
  rescue_fail_label = nil
  if rescue_guard
    guard_buf = next_temp(wfn)
    emit_wire_call_direct_ptr(wfn, [], "w_exception_push_ensure", guard_buf)
    guard_sj = next_temp(wfn)
    emit_wire_setjmp(wfn, guard_buf, guard_sj)
    guard_cmp = next_temp(wfn)
    emit_wire_icmp_eq_i32(wfn, guard_sj, "0", guard_cmp)
    rescue_body_label = next_label(wfn, "rescue.body")
    rescue_fail_label = next_label(wfn, "rescue.fail")
    emit_wire_cond_br(wfn, guard_cmp, rescue_fail_label, nil, rescue_body_label)
    start_block(wfn, rescue_body_label)
    # No rescue for a block's exit: on to the handler just pushed.
    emit_wire_call_direct_void(wfn, [err], "w_leave_again")
    wfn[:eh_depth] = wfn[:eh_depth] + 1
    eh_discard_push(wfn, false)
  if node.rescue_body != nil
    # The ensure clause guards the rescue body too: a control transfer out
    # of it replays the ensure body at the transfer site.
    if ensure_entry != nil
      wfn[:ensure_stack].push(ensure_entry)
    if result_ptr != nil && node.rescue_body.size() > 0
      lower_if_expr_body(ctx, wfn, node.rescue_body, result_ptr)
    else
      lower_program(ctx, node.rescue_body)
    if ensure_entry != nil
      wfn[:ensure_stack].pop()
  if rescue_guard
    eh_discard_pop(wfn)
    wfn[:eh_depth] = wfn[:eh_depth] - 1
    if !block_terminated(wfn)
      emit_wire_call_direct_void(wfn, [], "w_exception_pop")
  if !block_terminated(wfn)
    materialize_bindings(ctx)
    emit_scope_pop(wfn, rescue_sid)
    if node.ensure_body != nil
      lower_program(ctx, node.ensure_body)
      materialize_bindings(ctx)
    if !block_terminated(wfn)
      if node.rescue_body == nil && node.rescue_var == nil
        # `begin/ensure` with no rescue clause: the landing pad exists only
        # to run the ensure body. Spec 4.6.5: an unrescued error propagates
        # AFTER ensure — re-raise it instead of falling through (which
        # silently swallowed the exception).
        emit_wire_call_direct_void(wfn, [err], "w_reraise")
        emit_wire_unreachable(wfn)
      else
        emit_wire_br(wfn, end_label, nil, nil)
  else
    restore_recycle_scope_depth(wfn, rescue_recycle_depth)

  if rescue_guard
    # Landing pad for a raise inside the rescue body: run ensure, then
    # propagate the new error. The rescue scope is deliberately not popped
    # here — its producers need not dominate this path, so freeing them
    # could free a value the normal path still owns; leaking is the safe
    # side.
    start_block(wfn, rescue_fail_label)
    ctx[:bindings] = lv_bindings_copy(entry_bindings)
    guard_err = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [], nil, nil, "w_exception_error", nil, nil, guard_err)
    emit_wire_call_direct_void(wfn, [], "w_exception_pop")
    lower_program(ctx, node.ensure_body)
    materialize_bindings(ctx)
    if !block_terminated(wfn)
      emit_wire_call_direct_void(wfn, [guard_err], "w_reraise")
      emit_wire_unreachable(wfn)

  start_block(wfn, end_label)
  ctx[:bindings] = entry_bindings
  if result_ptr != nil
    result = next_temp(wfn)
    emit_wire_load_i64(wfn, result_ptr, result)
    return typed_value(:i64, result)
  nil

-> lower_rescue_expr(ctx, node)
  wfn = ctx[:func]

  if body_cannot_raise?(ctx, node.body)
    return lower_expression(ctx, node.body)

  # Push discard-marked exception frame: inline rescue never binds an error var.
  buf = next_temp(wfn)
  emit_wire_call_direct_ptr(wfn, [], "w_exception_push_discard", buf)
  sj = next_temp(wfn)
  emit_wire_setjmp(wfn, buf, sj)
  cmp = next_temp(wfn)
  emit_wire_icmp_eq_i32(wfn, sj, "0", cmp)

  try_label = next_label(wfn, "rescexpr.try")
  rescue_label = next_label(wfn, "rescexpr.rescue")
  end_label = next_label(wfn, "rescexpr.end")

  emit_wire_cond_br(wfn, cmp, rescue_label, nil, try_label)

  # Try block: evaluate body (tracked in eh_depth like lower_begin's try, in
  # case the expression lowers an inline construct containing an early exit)
  start_block(wfn, try_label)
  wfn[:eh_depth] = wfn[:eh_depth] + 1
  eh_discard_push(wfn, true)
  try_tv = lower_expression(ctx, node.body)
  eh_discard_pop(wfn)
  wfn[:eh_depth] = wfn[:eh_depth] - 1
  try_reg = ensure_i64_value(wfn, try_tv)
  # An assignment inside the guarded expression (`x = f() rescue nil`) binds
  # its var to an SSA reg defined in THIS arm; flush bindings to slots before
  # the join (as lower_begin does) or a post-join read of the var uses a reg
  # that doesn't dominate it — invalid IR. (try_reg itself is safe: its only
  # cross-block use is the phi below, which reads it on the edge.)
  materialize_bindings(ctx)
  emit_wire_call_direct_void(wfn, [], "w_exception_pop")
  try_from = wfn[:blocks][wfn[:blocks].size() - 1][:label]
  emit_wire_br(wfn, end_label, nil, nil)

  # Rescue block: evaluate fallback
  start_block(wfn, rescue_label)
  emit_wire_call_direct_void(wfn, [], "w_exception_pop")
  rescue_tv = lower_expression(ctx, node.fallback)
  rescue_reg = ensure_i64_value(wfn, rescue_tv)
  materialize_bindings(ctx)
  rescue_from = wfn[:blocks][wfn[:blocks].size() - 1][:label]
  emit_wire_br(wfn, end_label, nil, nil)

  # Merge
  start_block(wfn, end_label)
  result = next_temp(wfn)
  emit_wire_phi_i64(wfn, try_from, try_reg, rescue_from, rescue_reg, result)
  typed_value(:i64, result)

-> lower_raise(ctx, node)
  wfn = ctx[:func]
  pure_disc = raise_value_pure_discardable?(ctx, node.value)
  if eh_discard_top?(wfn) && pure_disc
    emit_wire_call_direct_void(wfn, [w_nil.to_s()], "w_raise")
    emit_wire_unreachable(wfn)
    return nil
  if pure_disc && node.value != nil && !(is_ast_node?(node.value) && ast_kind(node.value) in (:int :float :bool :nil_lit))
    wants = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [], nil, nil, "w_exception_wants_error", nil, nil, wants)
    wants_b = next_temp(wfn)
    emit_wire_icmp_ne_zero(wfn, wants_b, wants)
    full_lbl = next_label(wfn, "raise.full")
    disc_lbl = next_label(wfn, "raise.discard")
    emit_wire_cond_br(wfn, wants_b, disc_lbl, nil, full_lbl)
    start_block(wfn, disc_lbl)
    emit_wire_call_direct_void(wfn, [w_nil.to_s()], "w_raise")
    emit_wire_unreachable(wfn)
    start_block(wfn, full_lbl)
  val = lower_expression(ctx, node.value)
  val_reg = ensure_i64_value(wfn, val)
  # w_raise is declared noreturn so LLVM DCEs anything after the call,
  # breaking the side-table PC lookup. Stash the source location into a
  # thread-local via __w_loc_set_col right before the raise instead;
  # the error formatter reads it back as a fallback when the side-table
  # lookup misses.
  emit_error_place(ctx, node)
  # Only the parser's own `raise` has no line: it passes on an error that no
  # typed rescue matched.
  emit_wire_call_direct_void(wfn, [val_reg], node.line != nil ? "w_raise" : "w_reraise")
  emit_wire_unreachable(wfn)
  nil
