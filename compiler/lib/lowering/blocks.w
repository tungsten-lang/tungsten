# Lowering / blocks — block and closure lowering. Captures discovery,
# free-var analysis, parg sniffing, and lower_block_closure live here.
#
# Depends on pass_registry.w, types.w, ops.w. Sits before
# control_flow.w and calls.w in the dep chain — both call lower_block_closure
# (case-arm bodies, inline iter calls).
#
# This file deliberately has no `use` directives — see pass_registry.w.


# -- Blocks / Closures --

-> find_captures(block, ctx)
  captures = []
  block_param_set = {}
  bp = ast_get(block, :params)
  if bp in (nil false)
    bp = []
  i = 0
  while i < bp.size()
    block_param_set[bp[i]] = true
    i += 1
  outer_vars = ctx[:func][:var_slots]
  fn_params = ctx[:func][:params]
  # Bindings (register-only locals not yet in var_slots) are also outer
  # vars — materialize is intentionally deferred until after capture so
  # always-flush can see live binding values.
  outer_bindings = ctx[:bindings]
  find_vars_in_body(ast_get(block, :body), captures, block_param_set, outer_vars, fn_params, outer_bindings)
  captures


# Resolve the i64 temp holding the live value of a capture name.
-> resolve_capture_store_value(ctx, wfn, cap_name, raw_type)
  if cap_name == "__block_return_frame" && ctx[:block_return_frame] != nil
    return ctx[:block_return_frame]
  if ctx[:bindings][cap_name] != nil
    if is_raw_int_storage_type(raw_type)
      return ensure_raw_machine_int(wfn, typed_value(:i64, ctx[:bindings][cap_name]), raw_type, raw_type)
    if is_machine_float_type(raw_type)
      if raw_type in (:f32 :raw_f32)
        return ensure_raw_f32(wfn, typed_value(raw_float_value_type(raw_type), ctx[:bindings][cap_name]))
      return ensure_raw_f64(wfn, typed_value(raw_float_value_type(raw_type), ctx[:bindings][cap_name]))
    return ctx[:bindings][cap_name]
  recovered = find_last_literal_assign_rhs(ctx, cap_name)
  if recovered != nil
    return ensure_i64_value(wfn, lower_expression(ctx, recovered))
  cap_val = lower_var(ctx, Tungsten:AST:Var.new(cap_name))
  if is_raw_int_storage_type(raw_type)
    return ensure_raw_machine_int(wfn, cap_val, raw_type, raw_type)
  if is_machine_float_type(raw_type)
    if raw_type in (:f32 :raw_f32)
      return ensure_raw_f32(wfn, cap_val)
    return ensure_raw_f64(wfn, cap_val)
  ensure_i64_value(wfn, cap_val)

# Recover a simple-literal assign RHS for capture when the binding was
# cleared/orphaned. Only literals — re-lowering a general RHS can have
# side effects and breaks self-host (write_file).
-> find_last_literal_assign_rhs(ctx, name)
  stmts = ctx[:enclosing_stmts]
  idx = ctx[:enclosing_stmt_idx]
  if stmts == nil || idx == nil
    return nil
  j = idx - 1
  while j >= 0
    st = stmts[j]
    if st != nil && is_ast_node?(st) && ast_kind(st) == :assign
      tgt = ast_get(st, :target)
      if tgt != nil && is_ast_node?(tgt) && ast_kind(tgt) == :var && ast_get(tgt, :name) == name
        val = ast_get(st, :value)
        if val != nil && is_ast_node?(val) && ast_kind(val) in (:int :float :bool :nil_lit :string :symbol)
          return val
        return nil
    j = j - 1
  nil

-> merge_capture_names(into, names)
  if names == nil
    return nil
  i = 0
  while i < names.size()
    name = names[i]
    if !into.include?(name)
      into.push(name)
    i += 1

-> find_captured_params_in_body(body, fn_params)
  captures = []
  if body == nil || fn_params == nil || fn_params.size() == 0
    return captures
  find_captured_params_in_list(body, captures, fn_params)
  captures

# Every closure lowered in a method that takes a block captures that block
# (see lower_block), whichever branch the closure is in, so the block's slot
# must be filled at function entry like those of the other captured params.
-> find_captured_method_params(body, fn_params, yield_block_name)
  captures = find_captured_params_in_body(body, fn_params)
  if yield_block_name != nil && !captures.include?(yield_block_name)
    if find_captured_params_in_body(body, ["__self"]).size() > 0
      captures.push(yield_block_name)
  captures

-> find_captured_params_in_list(body, captures, fn_params)
  if body == nil
    return nil
  n_body = body.size()
  i = 0
  while i < n_body
    find_captured_params_in_node(body[i], captures, fn_params)
    i += 1
  nil

-> find_captured_params_in_node(node, captures, fn_params)
  if node == nil
    return nil

  t = ast_kind(node)
  if t in (:var :int :float :string :symbol :bool :boolean :nil :nil_lit :ivar :cvar :gvar :constant :class_ref :self :next :break)
    return nil

  if ast_get(node, :block) != nil
    block_ctx = {func: {var_slots: {}, params: fn_params}}
    merge_capture_names(captures, find_captures(ast_get(node, :block), block_ctx))
    if fn_params.include?("__self") && !captures.include?("__self")
      captures.push("__self")
    find_captured_params_in_list(ast_get(ast_get(node, :block), :body), captures, fn_params)

  # Bare lambda in argument / assignment / element position: same treatment
  # as a call's trailing block above, so params it captures get their slot
  # initialized at function entry.
  if t == :block
    block_ctx = {func: {var_slots: {}, params: fn_params}}
    merge_capture_names(captures, find_captures(node, block_ctx))
    if fn_params.include?("__self") && !captures.include?("__self")
      captures.push("__self")
    find_captured_params_in_list(ast_get(node, :body), captures, fn_params)
    return nil
  case t
  when :call
    if ast_get(node, :receiver) == nil
      # A bare call whose name is an enclosing function parameter is a
      # closure invocation, not an implicit-self method. Record it before
      # lowering any branch so the captured parameter slot is initialized at
      # function entry rather than on whichever closure literal appears first.
      name = ast_get(node, :name)
      if fn_params.include?(name) && !captures.include?(name)
        captures.push(name)
    else
      find_captured_params_in_node(ast_get(node, :receiver), captures, fn_params)
    if ast_get(node, :args) != nil
      i = 0
      while i < ast_get(node, :args).size()
        find_captured_params_in_node(ast_get(node, :args)[i], captures, fn_params)
        i += 1
    return nil
  when :assign, :compound_assign
    if ast_get(node, :target) != nil
      find_captured_params_in_node(ast_get(node, :target), captures, fn_params)
    if ast_get(node, :value) != nil
      find_captured_params_in_node(ast_get(node, :value), captures, fn_params)
    return nil
  when :binary_op, :and, :or
    find_captured_params_in_node(ast_get(node, :left), captures, fn_params)
    find_captured_params_in_node(ast_get(node, :right), captures, fn_params)
    return nil
  when :puts
    # node.value is a list of print-args — walk each (cf. the :call case).
    vals = ast_get(node, :value)
    if vals != nil
      i = 0
      while i < vals.size()
        find_captured_params_in_node(vals[i], captures, fn_params)
        i += 1
    return nil
  when :unary_op, :not, :print, :return
    if ast_get(node, :operand) != nil
      find_captured_params_in_node(ast_get(node, :operand), captures, fn_params)
    if ast_get(node, :value) != nil
      find_captured_params_in_node(ast_get(node, :value), captures, fn_params)
    return nil
  when :if
    find_captured_params_in_node(ast_get(node, :condition), captures, fn_params)
    find_captured_params_in_list(ast_get(node, :then_body), captures, fn_params)
    if ast_get(node, :elsif_clauses) != nil
      i = 0
      while i < ast_get(node, :elsif_clauses).size()
        clause = ast_get(node, :elsif_clauses)[i]
        find_captured_params_in_node(clause[0], captures, fn_params)
        find_captured_params_in_list(clause[1], captures, fn_params)
        i += 1
    find_captured_params_in_list(ast_get(node, :else_body), captures, fn_params)
    return nil
  when :while
    find_captured_params_in_node(ast_get(node, :condition), captures, fn_params)
    find_captured_params_in_list(ast_get(node, :body), captures, fn_params)
    return nil
  when :case
    if ast_get(node, :whens) != nil
      i = 0
      while i < ast_get(node, :whens).size()
        w = ast_get(node, :whens)[i]
        ci = 0
        while ci < ast_get(w, :conditions).size()
          find_captured_params_in_node(ast_get(w, :conditions)[ci], captures, fn_params)
          ci += 1
        find_captured_params_in_list(ast_get(w, :body), captures, fn_params)
        i += 1
    find_captured_params_in_list(ast_get(node, :else_body), captures, fn_params)
    return nil
  when :case_value
    find_captured_params_in_node(ast_get(node, :subject), captures, fn_params)
    if ast_get(node, :arms) != nil
      i = 0
      while i < ast_get(node, :arms).size()
        arm = ast_get(node, :arms)[i]
        find_captured_params_in_node(ast_get(arm, :pattern), captures, fn_params)
        if ast_get(arm, :guard) != nil
          find_captured_params_in_node(ast_get(arm, :guard), captures, fn_params)
        find_captured_params_in_list(ast_get(arm, :body), captures, fn_params)
        i += 1
    find_captured_params_in_list(ast_get(node, :else_body), captures, fn_params)
    return nil
  when :begin
    find_captured_params_in_list(ast_get(node, :body), captures, fn_params)
    find_captured_params_in_list(ast_get(node, :rescue_body), captures, fn_params)
    find_captured_params_in_list(ast_get(node, :ensure_body), captures, fn_params)
    return nil
  when :array
    if ast_get(node, :elements) != nil
      i = 0
      while i < ast_get(node, :elements).size()
        find_captured_params_in_node(ast_get(node, :elements)[i], captures, fn_params)
        i += 1
    return nil
  when :hash_literal
    if ast_get(node, :entries) != nil
      i = 0
      while i < ast_get(node, :entries).size()
        entry = ast_get(node, :entries)[i]
        find_captured_params_in_node(entry[0], captures, fn_params)
        find_captured_params_in_node(entry[1], captures, fn_params)
        i += 1
    return nil
  when :string_interp
    i = 0
    while i < ast_get(node, :parts).size()
      part = ast_get(node, :parts)[i]
      if part[0] != :str
        find_captured_params_in_node(part[1], captures, fn_params)
      i += 1
    return nil
  when :go
    block_ctx = {func: {var_slots: {}, params: fn_params}}
    merge_capture_names(captures, find_captures({params: [], body: ast_get(node, :body)}, block_ctx))
    if fn_params.include?("__self") && !captures.include?("__self")
      captures.push("__self")
    find_captured_params_in_list(ast_get(node, :body), captures, fn_params)
    return nil
  when :fastmath_block, :strictmath_block, :overflow_block
    find_captured_params_in_list(node[:body], captures, fn_params)
    return nil
  else
    nil

-> find_vars_in_body(body, captures, block_params, outer_vars, fn_params, outer_bindings = nil)
  if body == nil
    return nil
  i = 0
  while i < body.size()
    find_vars_in_node(body[i], captures, block_params, outer_vars, fn_params, outer_bindings)
    i += 1

-> is_outer_var(name, outer_vars, fn_params, outer_bindings = nil)
  if outer_vars[name] != nil
    return true
  if outer_bindings != nil && outer_bindings[name] != nil
    return true
  i = 0
  while i < fn_params.size()
    if fn_params[i] == name
      return true
    i += 1
  false

-> find_vars_in_node(node, captures, block_params, outer_vars, fn_params, outer_bindings = nil)
  if node == nil
    return nil
  t = ast_kind(node)
  case t
  when :var
    name = ast_get(node, :name)
    if name.ends_with?("!") && name.size() > 1
      base = name.slice(0, name.size() - 1)
      if is_outer_var(base, outer_vars, fn_params, outer_bindings) || block_params[base] != nil
        name = base
    if is_outer_var(name, outer_vars, fn_params, outer_bindings) && block_params[name] == nil && !captures.include?(name)
      captures.push(name)
    return nil
  when :parg
    # `@N` denotes the enclosing method's Nth argument (the param named
    # `__argN`) — never a block parameter. Capture it into the closure so the
    # reference resolves to the method's arg from inside the block body.
    name = "__arg" + ast_get(node, :index).to_s()
    if is_outer_var(name, outer_vars, fn_params, outer_bindings) && block_params[name] == nil && !captures.include?(name)
      captures.push(name)
    return nil
  when :assign
    find_vars_in_node(ast_get(node, :value), captures, block_params, outer_vars, fn_params, outer_bindings)
    if ast_get(node, :target) != nil
      find_vars_in_node(ast_get(node, :target), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :compound_assign
    find_vars_in_node(ast_get(node, :value), captures, block_params, outer_vars, fn_params, outer_bindings)
    # Also check the target variable
    if ast_get(node, :target) != nil
      find_vars_in_node(ast_get(node, :target), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :binary_op
    find_vars_in_node(ast_get(node, :left), captures, block_params, outer_vars, fn_params, outer_bindings)
    find_vars_in_node(ast_get(node, :right), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :call
    if ast_get(node, :receiver) == nil
      # Local closures use ordinary call syntax (`callback(item)`). Capture
      # the callee itself as well as the call arguments.
      name = ast_get(node, :name)
      if is_outer_var(name, outer_vars, fn_params) && block_params[name] == nil && !captures.include?(name)
        captures.push(name)
    else
      find_vars_in_node(ast_get(node, :receiver), captures, block_params, outer_vars, fn_params, outer_bindings)
    if ast_get(node, :args) != nil
      i = 0
      while i < ast_get(node, :args).size()
        find_vars_in_node(ast_get(node, :args)[i], captures, block_params, outer_vars, fn_params, outer_bindings)
        i += 1
    if ast_get(node, :block) != nil
      find_vars_in_body(ast_get(ast_get(node, :block), :body), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :puts
    vals = ast_get(node, :value)
    if vals != nil
      i = 0
      while i < vals.size()
        find_vars_in_node(vals[i], captures, block_params, outer_vars, fn_params, outer_bindings)
        i += 1
    return nil
  when :print
    find_vars_in_node(ast_get(node, :value), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :if
    find_vars_in_node(ast_get(node, :condition), captures, block_params, outer_vars, fn_params, outer_bindings)
    if ast_get(node, :then_body) != nil
      find_vars_in_body(ast_get(node, :then_body), captures, block_params, outer_vars, fn_params, outer_bindings)
    if ast_get(node, :elsif_clauses) != nil
      i = 0
      while i < ast_get(node, :elsif_clauses).size()
        clause = ast_get(node, :elsif_clauses)[i]
        find_vars_in_node(clause[0], captures, block_params, outer_vars, fn_params, outer_bindings)
        find_vars_in_body(clause[1], captures, block_params, outer_vars, fn_params, outer_bindings)
        i += 1
    if ast_get(node, :else_body) != nil
      find_vars_in_body(ast_get(node, :else_body), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :return
    find_vars_in_node(ast_get(node, :value), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :unary_op
    find_vars_in_node(ast_get(node, :operand), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :and, :or
    find_vars_in_node(ast_get(node, :left), captures, block_params, outer_vars, fn_params, outer_bindings)
    find_vars_in_node(ast_get(node, :right), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :not
    find_vars_in_node(ast_get(node, :operand), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :string_interp
    i = 0
    while i < ast_get(node, :parts).size()
      part = ast_get(node, :parts)[i]
      if part[0] != :str
        find_vars_in_node(part[1], captures, block_params, outer_vars, fn_params, outer_bindings)
      i += 1
    return nil
  when :while
    find_vars_in_node(ast_get(node, :condition), captures, block_params, outer_vars, fn_params, outer_bindings)
    find_vars_in_body(ast_get(node, :body), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :go
    find_vars_in_body(ast_get(node, :body), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :case
    if ast_get(node, :whens) != nil
      i = 0
      while i < ast_get(node, :whens).size()
        w = ast_get(node, :whens)[i]
        ci = 0
        while ci < ast_get(w, :conditions).size()
          find_vars_in_node(ast_get(w, :conditions)[ci], captures, block_params, outer_vars, fn_params, outer_bindings)
          ci += 1
        find_vars_in_body(ast_get(w, :body), captures, block_params, outer_vars, fn_params, outer_bindings)
        i += 1
    if ast_get(node, :else_body) != nil
      find_vars_in_body(ast_get(node, :else_body), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :case_value
    find_vars_in_node(ast_get(node, :subject), captures, block_params, outer_vars, fn_params, outer_bindings)
    if ast_get(node, :arms) != nil
      i = 0
      while i < ast_get(node, :arms).size()
        arm = ast_get(node, :arms)[i]
        find_vars_in_node(ast_get(arm, :pattern), captures, block_params, outer_vars, fn_params, outer_bindings)
        if ast_get(arm, :guard) != nil
          find_vars_in_node(ast_get(arm, :guard), captures, block_params, outer_vars, fn_params, outer_bindings)
        find_vars_in_body(ast_get(arm, :body), captures, block_params, outer_vars, fn_params, outer_bindings)
        i += 1
    if ast_get(node, :else_body) != nil
      find_vars_in_body(ast_get(node, :else_body), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :begin
    find_vars_in_body(ast_get(node, :body), captures, block_params, outer_vars, fn_params, outer_bindings)
    if ast_get(node, :rescue_body) != nil
      find_vars_in_body(ast_get(node, :rescue_body), captures, block_params, outer_vars, fn_params, outer_bindings)
    if ast_get(node, :ensure_body) != nil
      find_vars_in_body(ast_get(node, :ensure_body), captures, block_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :array
    if ast_get(node, :elements) != nil
      i = 0
      while i < ast_get(node, :elements).size()
        find_vars_in_node(ast_get(node, :elements)[i], captures, block_params, outer_vars, fn_params, outer_bindings)
        i += 1
    return nil
  when :hash_literal
    if ast_get(node, :entries) != nil
      i = 0
      while i < ast_get(node, :entries).size()
        entry = ast_get(node, :entries)[i]
        find_vars_in_node(entry[0], captures, block_params, outer_vars, fn_params, outer_bindings)
        find_vars_in_node(entry[1], captures, block_params, outer_vars, fn_params, outer_bindings)
        i += 1
    return nil
  when :block
    # Bare nested lambda (argument / assignment / element position — not a
    # call's trailing block, which the :call case walks). Free vars inside
    # it that resolve to this frame must be captured by the ENCLOSING
    # closure too, so the nested closure can chain through its passthrough
    # slot. Without this the nested body's name lowers as an implicit-self
    # method call and dies at runtime. The nested block's own params shadow.
    nested_params = {}
    bpk = block_params.keys()
    bi = 0
    while bi < bpk.size()
      nested_params[bpk[bi]] = true
      bi += 1
    nbp = ast_get(node, :params)
    if nbp in (nil false)
      nbp = []
    bi = 0
    while bi < nbp.size()
      nested_params[nbp[bi]] = true
      bi += 1
    find_vars_in_body(ast_get(node, :body), captures, nested_params, outer_vars, fn_params, outer_bindings)
    return nil
  when :ivar
    return nil
  else
    # Generic child walk. This table is per-kind, and an `else nil` leaf meant
    # every kind absent from it silently captured NOTHING: :map / :calc
    # (pipelines) and :range were all missing, so `(1..n)/Σ(x)` or `r/Σ(x)`
    # inside a block body never captured `n` / `r`. The reference then loaded
    # nil at runtime — a folded closed form over a nil bound, i.e. a wrapped
    # answer or a segfault, with nothing pointing at the capture pass.
    # Walking ast_children makes every present and future kind safe by
    # default; the explicit cases above remain for the kinds that need
    # special scoping (block-param shadowing, bare-callee names) or are
    # deliberately skipped (:ivar).
    kids = ast_children(node)
    i = 0
    while i < kids.size()
      kid = kids[i]
      if type(kid) == "Array"
        find_vars_in_body(kid, captures, block_params, outer_vars, fn_params, outer_bindings)
      elsif is_ast_node?(kid)
        find_vars_in_node(kid, captures, block_params, outer_vars, fn_params, outer_bindings)
      i += 1
    nil

-> lower_block_free_vars(block, ctx)
  # Collect variables referenced in block body that are NOT in any outer scope.
  # These become implicit block params (ordered by first appearance).
  vars = []
  seen = {}
  collect_free_vars_in_body(ast_get(block, :body), vars, seen, ctx)
  vars

-> collect_free_vars_in_body(body, vars, seen, ctx)
  if body == nil
    return nil
  i = 0
  while i < body.size()
    collect_free_vars_in_node(body[i], vars, seen, ctx)
    i += 1

-> collect_free_vars_in_node(node, vars, seen, ctx)
  if node == nil
    return nil
  t = ast_kind(node)
  case t
  when :var
    name = ast_get(node, :name)
    known_calls = ctx[:mod][:known_calls]
    if name.ends_with?("!") && name.size() > 1 && known_calls[name] == nil
      name = name.slice(0, name.size() - 1)
    # Free if not seen, not in outer scope, not a param, not a known function,
    # not a binding. `item` is special: in a zero-param block it is ALWAYS the
    # implicit element param, even when an outer `item` slot exists (an earlier
    # inlined iterator leaks its loop var into var_slots — without this, the
    # block silently captures the stale value: [60,60,60] instead of [20,40,60]).
    if seen[name] == nil && (name == "item" || ctx[:func][:var_slots][name] == nil) && !ctx[:func][:params].include?(name) && known_calls[name] == nil && ctx[:bindings][name] == nil
      # Skip constants (uppercase first letter) and class names
      ch = name.slice(0, 1)
      if ch != nil && ch >= "a" && ch <= "z"
        seen[name] = true
        vars.push(name)
    return nil
  when :assign
    # Mark LHS as seen (defined in block scope, not a free var)
    if ast_get(node, :target) != nil && ast_kind(ast_get(node, :target)) == :var
      seen[ast_get(ast_get(node, :target), :name)] = true
    collect_free_vars_in_node(ast_get(node, :value), vars, seen, ctx)
    return nil
  when :compound_assign
    # Compound assignment updates an existing binding; the target is never an
    # implicit block parameter, but the RHS may still reference one.
    if ast_get(node, :target) != nil && ast_kind(ast_get(node, :target)) == :var
      seen[ast_get(ast_get(node, :target), :name)] = true
    elsif ast_get(node, :target) != nil
      collect_free_vars_in_node(ast_get(node, :target), vars, seen, ctx)
    collect_free_vars_in_node(ast_get(node, :value), vars, seen, ctx)
    return nil
  when :binary_op
    collect_free_vars_in_node(ast_get(node, :left), vars, seen, ctx)
    collect_free_vars_in_node(ast_get(node, :right), vars, seen, ctx)
    return nil
  when :range
    collect_free_vars_in_node(ast_get(node, :from), vars, seen, ctx)
    collect_free_vars_in_node(ast_get(node, :to), vars, seen, ctx)
    return nil
  when :call
    if ast_get(node, :receiver) != nil
      collect_free_vars_in_node(ast_get(node, :receiver), vars, seen, ctx)
    if ast_get(node, :args) != nil
      i = 0
      while i < ast_get(node, :args).size()
        collect_free_vars_in_node(ast_get(node, :args)[i], vars, seen, ctx)
        i += 1
    return nil
  when :puts
    vals = ast_get(node, :value)
    if vals != nil
      i = 0
      while i < vals.size()
        collect_free_vars_in_node(vals[i], vars, seen, ctx)
        i += 1
    return nil
  when :print
    collect_free_vars_in_node(ast_get(node, :value), vars, seen, ctx)
    return nil
  when :yield
    if ast_get(node, :args) != nil
      i = 0
      while i < ast_get(node, :args).size()
        collect_free_vars_in_node(ast_get(node, :args)[i], vars, seen, ctx)
        i += 1
    return nil
  when :return
    collect_free_vars_in_node(ast_get(node, :value), vars, seen, ctx)
    return nil
  when :passthrough
    collect_free_vars_in_node(ast_get(node, :expression), vars, seen, ctx)
    collect_free_vars_in_node(ast_get(node, :value), vars, seen, ctx)
    return nil
  when :type_ascription
    collect_free_vars_in_node(ast_get(node, :expression), vars, seen, ctx)
    return nil
  when :view_field
    return nil
  when :if
    collect_free_vars_in_node(ast_get(node, :condition), vars, seen, ctx)
    collect_free_vars_in_body(ast_get(node, :then_body), vars, seen, ctx)
    if ast_get(node, :else_body) != nil
      collect_free_vars_in_body(ast_get(node, :else_body), vars, seen, ctx)
    return nil
  when :unary_op
    collect_free_vars_in_node(ast_get(node, :operand), vars, seen, ctx)
    return nil
  when :not
    collect_free_vars_in_node(ast_get(node, :operand), vars, seen, ctx)
    return nil
  when :and, :or
    collect_free_vars_in_node(ast_get(node, :left), vars, seen, ctx)
    collect_free_vars_in_node(ast_get(node, :right), vars, seen, ctx)
    return nil
  when :string_interp
    i = 0
    while i < ast_get(node, :parts).size()
      part = ast_get(node, :parts)[i]
      if part[0] != :str
        collect_free_vars_in_node(part[1], vars, seen, ctx)
      i += 1
    return nil
  when :multi_assign
    collect_free_vars_in_node(ast_get(node, :value), vars, seen, ctx)
    targets = ast_get(node, :targets)
    i = 0
    while targets != nil && i < targets.size()
      if ast_kind(targets[i]) == :var
        seen[ast_get(targets[i], :name)] = true
      i += 1
    return nil
  when :begin
    collect_free_vars_in_body(ast_get(node, :body), vars, seen, ctx)
    if ast_get(node, :rescue_var) != nil
      seen[ast_get(node, :rescue_var)] = true
    collect_free_vars_in_body(ast_get(node, :rescue_body), vars, seen, ctx)
    collect_free_vars_in_body(ast_get(node, :ensure_body), vars, seen, ctx)
    return nil
  when :array, :hash_literal, :in_test, :safe_nav, :rescue_expr, :raise, :while, :case, :when
    # Inside a collection or a nested statement a name the class has as a
    # method stays a call to it: `3.times -> rows.push([width, item])`.
    found = []
    kids = ast_children_nested(node)
    i = 0
    while i < kids.size()
      if ast_kind(kids[i]) != :block
        collect_free_vars_in_node(kids[i], found, seen, ctx)
      i += 1
    i = 0
    while i < found.size()
      if found[i] == "item" || !class_has_instance_method?(ctx[:mod], ctx[:class_name], found[i])
        vars.push(found[i])
      i += 1
    return nil
  else
    nil

# `escaping` — true when the closure value can outlive the frame that
# creates it: a bare lambda in expression position (assignment RHS, plain
# argument, tail expression), a `go` body, or a Thread.new block. For those,
# each captured variable's frame slot is retargeted from an entry-block
# alloca to a heap cell (w_closure_cell_new), so the by-reference capture
# pointer stays valid after the creating frame returns. Trailing iterator
# blocks keep the plain alloca fast path.
# Ids minted while lowering a Core function body (a method or function
# defined in core/, or a block nested in one) come from mod[:next_core_block]
# and blocks there are named __cblock_N; everything else (Core top-level
# startup, user code) uses mod[:next_block] and __block_N. The incremental
# Core cache stores the Core bodies and relowers only the startup, so with
# one shared counter a warm build handed the startup and user code ids the
# cached bodies already used: two different closures named __block_N were
# folded into one function by content hashing and called each other's
# bodies. Separate counters make the startup's ids independent of whether
# Core bodies were lowered, and keep them apart from the cached ones.
-> lowering_in_core_body?(wfn)
  return false if wfn == nil
  flag = wfn[:core_body]
  return flag if flag != nil
  wfn[:is_toplevel] != true && core_source_path?(wfn[:source_path])

-> lowering_next_block_id(ctx, n)
  mod = ctx[:mod]
  if lowering_in_core_body?(ctx[:func])
    id = mod[:next_core_block]
    id = 0 if id == nil
    mod[:next_core_block] = id + n
    return id
  id = mod[:next_block]
  mod[:next_block] = id + n
  id


# A closed expression can be substituted at a proven invocation without
# creating a closure. Keep the original parameter boundary unless EVERY
# read immediately converts the argument to a machine integer. In particular
# an untyped argument must still get dynamic operations and BigInt promotion.
-> callback_expression?(ctx, node, plan, cast = false)
  if node == nil || !is_ast_node?(node)
    return false
  case ast_kind(node)
  when :int, :bool, :boolean, :nil_lit, :string, :symbol, :float
    return true
  when :var
    name = node.name
    if plan[:params].include?(name)
      if !cast
        plan[:boxed][name] = true
      return true
    if !plan[:captures].include?(name)
      return false
    return true
  when :type_ascription
    return callback_expression?(ctx, node.expression, plan, node.type_hint in ("i64" "u64"))
  when :binary_op
    return callback_expression?(ctx, node.left, plan) && callback_expression?(ctx, node.right, plan)
  when :unary_op
    return callback_expression?(ctx, node.operand, plan)
  when :call
    # Calls resolved lexically in the caller must still denote the same
    # function in the specialization. Never rebind an implicit receiver.
    if node.receiver != nil || node.block != nil || (ctx[:mod][:raw_callable_fns][node.name] == nil && ctx[:mod][:known_fn_overloads][node.name] != true) || ctx[:class_name] != nil
      return false
    i = 0
    while i < node.args.size()
      if !callback_expression?(ctx, node.args[i], plan)
        return false
      i += 1
    return true
  else
    return false

-> known_callback_plan(ctx, block)
  if block == nil || !is_ast_node?(block) || ast_kind(block) != :block || block.body.size() != 1 || block.params.size() > 4
    return nil
  if block.params.size() == 0 && lower_block_free_vars(block, ctx).size() != 0
    return nil
  captures = find_captures(block, ctx)
  types = {}
  i = 0
  while i < captures.size()
    name = captures[i]
    # A shared cell can change through another alias. Only copy an immutable
    # scalar local to a hidden parameter, never an inherited closure slot.
    if ctx[:local_assignment_counts] == nil || ctx[:is_block] == true
      return nil
    writes = ctx[:local_assignment_counts][name]
    param = ctx[:func][:params].include?(name)
    if (param && writes != nil) || (!param && writes != 1)
      return nil
    # Do not move conversion of a conditionally assigned value onto the
    # zero-trip path. Require a dominating assignment in this list or in
    # the outer function prologue.
    local = param || (ctx[:straight_line_local_assignments] != nil && ctx[:straight_line_local_assignments][name] == true)
    j = 0
    while !local && ctx[:enclosing_stmt_idx] != nil && j < ctx[:enclosing_stmt_idx]
      prev = ctx[:enclosing_stmts][j]
      local = ast_kind(prev) == :assign && ast_kind(prev.target) == :var && prev.target.name == name
      j += 1
    if !local
      return nil
    t = ctx[:var_types][name]
    if t == nil && ctx[:boxed_machine_locals] != nil
      t = ctx[:boxed_machine_locals][name]
    if !(t in (:i64 :u64))
      return nil
    types[name] = t
    i += 1
  plan = {block: block, params: block.params, captures: captures, types: types, boxed: {}, sites: {}, overflow: ctx[:overflow_mode], math: ctx[:math_mode_override]}
  if !callback_expression?(ctx, block.body[0], plan)
    return nil
  plan

# Walk nested lists too (elsif, interpolation and hash entries). A reference
# other than an exact invocation makes the value escape. In the assigning
# scope allow just the named definition and the one argument being forwarded.
-> callback_uses_safe?(nodes, name, plan, invoke, definition = nil, forwarded = nil)
  i = 0
  while i < nodes.size()
    node = nodes[i]
    i += 1
    if node == nil || !is_ast_node?(node)
      next
    if (definition != nil && wvalue_bits(node) == wvalue_bits(definition)) || (forwarded != nil && wvalue_bits(node) == wvalue_bits(forwarded))
      next
    k = ast_kind(node)
    if k in (:method_def :fn_def :class_def :module_def :trait_def)
      next
    if k == :var && (node.name == name || node.name == name + "!" || (plan[:yield] && node.name in ("block?" "block_given?")))
      return false
    match = k == :yield && plan[:yield] == true
    if k == :call
      if node.receiver == nil
        if plan[:yield] && node.name in ("block?" "block_given?")
          return false
        match = node.name == name
      elsif node.name == "call" && ast_kind(node.receiver) == :var && node.receiver.name == name
        match = true
    if match
      if !invoke && plan[:sites] != nil && plan[:sites][node] == true
        next
      if !invoke || (k == :call && node.block != nil) || node.args == nil || node.args.size() != plan[:params].size()
        return false
      # A zero-argument bare parameter read is not an invocation in
      # the generic consumer. Never turn it into one in the clone.
      if k == :call && node.receiver == nil && node.args.size() == 0 && plan[:consumer] == true
        return false
      if call_args_has_kwargs?(node.args) || !callback_uses_safe?(node.args, name, plan, invoke)
        return false
      plan[:sites][node] = true
    else
      nested = k in (:block :go :with :parallel_with)
      if !callback_uses_safe?(ast_children_nested(node), name, plan, invoke && !nested, definition, forwarded)
        return false
  true

# Only clone small, ordinary top-level definitions. The generic function
# keeps its public signature for every other caller. A block passed in the
# last argument may be explicit, positional, or the implicit yield slot.
-> callback_consumer(ctx, call, block)
  mod = ctx[:mod]
  if call.receiver != nil || ctx[:class_name] != nil || ctx[:specialized_callback] != nil || lowering_in_core_body?(ctx[:func])
    return nil
  if mod[:known_fn_splat_info][call.name] != nil || mod[:known_fn_overloads][call.name] == true
    return nil
  defn = mod[:known_fn_defs][call.name]
  if defn == nil || ast_kind(defn) != :method_def || defn.param_types != nil || (defn.type_hints != nil && defn.type_hints.size() != 0) || definition_from_core?(defn)
    return nil
  if defn.body == nil || defn.body.size() > 32 || mod[:known_pure_calls][call.name] != nil || mod[:raw_callable_fns][call.name] != nil
    return nil
  argc = call.args.size()
  if call.block != nil
    argc += 1
  if argc == 0 || argc != mod[:known_fn_param_counts][call.name] || call_args_has_kwargs?(call.args)
    return nil
  analysis = method_lowering_analysis(defn)
  yield_name = analysis[:yield_block_name]
  if analysis[:needs_block_return] || (call.block != nil && yield_name == nil)
    return nil
  i = 0
  while i < defn.params.size()
    p = defn.params[i]
    if p.splat == true || p.keyword == true || p.default != nil || (p.block_param == true && i != argc - 1)
      return nil
    i += 1
  if yield_name == nil
    name = param_runtime_name(defn.params[argc - 1])
  else
    name = yield_name
  plan = known_callback_plan(ctx, block)
  if plan == nil
    return nil
  if mod[:known_calls][name] != nil || mod[:known_classes][name] != nil
    return nil
  plan[:consumer] = true
  plan[:yield] = yield_name != nil
  defn = ast_deep_clone(defn)
  if !callback_uses_safe?(defn.body, name, plan, true) || plan[:sites].size() == 0
    return nil
  plan[:callee] = defn
  plan

# Use AST identity, never a name-only fact left over from another arm.
# The binding must be a statement and its entire use must be dominated by
# it. An invocation inside a dominated loop can execute many times.
-> plan_local_callback?(ctx, assignment, name)
  body = ctx[:fn_body]
  list = ctx[:enclosing_stmts]
  idx = ctx[:enclosing_stmt_idx]
  if body == nil || idx == nil || list == nil || idx + 1 >= list.size() || list[idx] != assignment || ctx[:local_assignment_counts][name] != 1 || ctx[:func][:params].include?(name)
    return false
  call = list[idx + 1]
  while ast_kind(call) in (:assign :return :type_ascription)
    if ast_kind(call) == :type_ascription
      call = call.expression
    else
      call = call.value
    if call == nil || !is_ast_node?(call)
      return false
  if ast_kind(call) == :call && call.block == nil && call.receiver == nil && call.args.size() > 0
    arg = call.args[call.args.size() - 1]
    if is_ast_node?(arg) && ast_kind(arg) == :var && arg.name == name
      plan = callback_consumer(ctx, call, assignment.value)
      if plan == nil || !callback_uses_safe?(body, name, {}, false, assignment.target, arg)
        return false
      if ctx[:callback_sites] == nil
        ctx[:callback_sites] = {}
      ctx[:callback_sites][call] = plan
      return true
  if ctx[:mod][:known_calls][name] != nil || ctx[:mod][:known_classes][name] != nil
    return false
  plan = known_callback_plan(ctx, assignment.value)
  if plan == nil
    return false
  # First collect all direct calls dominated by this statement. A
  # second walk rejects any other use before it or after a branch join.
  j = idx + 1
  while j < list.size()
    if !callback_uses_safe?([list[j]], name, plan, true)
      return false
    j += 1
  if plan[:sites].size() == 0 || !callback_uses_safe?(body, name, plan, false, assignment.target)
    return false
  if ctx[:callback_sites] == nil
    ctx[:callback_sites] = {}
  sites = plan[:sites].keys()
  i = 0
  while i < sites.size()
    ctx[:callback_sites][sites[i]] = plan
    i += 1
  true

-> callback_capture(ctx, plan, name)
  t = plan[:types][name]
  val = lower_var(ctx, Tungsten:AST:Var.new(name))
  ensure_raw_machine_int(ctx[:func], val, t, ctx[:var_types][name])

-> lower_callback_consumer(ctx, call, plan)
  wfn = ctx[:func]
  defn = plan[:callee]
  check_static_call_arity(ctx, call, defn, "'" + call.name + "'", call.args.size())
  n = call.args.size()
  if call.block == nil
    n -= 1
  regs = []
  i = 0
  while i < n
    regs.push(ensure_i64_value(wfn, lower_expression(ctx, call.args[i])))
    i += 1
  id = lowering_next_block_id(ctx, 1)
  plan[:target] = "__callback_" + id.to_s() + "_" + mangle_method_name(call.name)
  plan[:hidden] = []
  i = 0
  while i < plan[:captures].size()
    regs.push(callback_capture(ctx, plan, plan[:captures][i]))
    plan[:hidden].push("__capture." + id.to_s() + "." + i.to_s())
    i += 1
  lower_method_def(ctx, defn, plan)
  out = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, regs, nil, nil, plan[:target], nil, nil, out)
  typed_value(:i64, out)

# Evaluate in source order even when a parameter is unused, duplicated,
# or shares a name with the callee's locals. Read callback bindings before
# consulting the containing function's slots.
-> lower_callback_invocation(ctx, node, plan)
  values = {}
  types = {}
  i = 0
  while i < plan[:params].size()
    name = plan[:params][i]
    val = lower_expression(ctx, node.args[i])
    if plan[:boxed][name] != true && val[:type] in (:raw_i64 :raw_u64 :raw_int)
      types[name] = raw_value_machine_type(val[:type])
      values[name] = val
    else
      values[name] = typed_value(:i64, ensure_i64_value(ctx[:func], val))
    i += 1
  i = 0
  while i < plan[:captures].size()
    name = plan[:captures][i]
    types[name] = plan[:types][name]
    if plan[:hidden] != nil
      reg = llvm_param_reg(plan[:hidden][i])
    else
      reg = callback_capture(ctx, plan, name)
    values[name] = typed_value(raw_machine_value_type(types[name]), reg)
    i += 1
  inner = {func: ctx[:func], mod: ctx[:mod], var_types: types, bindings: {}, unboxed_vars: {}, callback_values: values, source_path: ctx[:source_path], overflow_mode: plan[:overflow], math_mode_override: plan[:math]}
  lower_expression(inner, plan[:block].body[0])

# The receiver and the enclosing yield block are lexical state too. A
# nested closure can need either one even if its parent never reads it
# directly. Walk composite child lists, including interpolations and elsif.
-> block_needs_implicit?(ctx, nodes, params, captures, checking_yield, statements = false)
  locals = nil
  i = 0
  while i < nodes.size()
    node = nodes[i]
    i += 1
    if !is_ast_node?(node)
      next
    k = ast_kind(node)
    if k in (:method_def :fn_def :class_def :module_def :trait_def)
      next
    if checking_yield
      if k == :yield || (k in (:var :call) && node.name in ("block?" "block_given?"))
        return true
    else
      if k in (:ivar :self :self_ref :super :super_call :view_field :view_value :view_base :gvar)
        return true
      if statements && k == :assign && ast_kind(node.target) == :var
        if block_needs_implicit?(ctx, [node.value], params, captures, false)
          return true
        # A block-local definition needs no surrounding receiver. Keep
        # the new binding local to this statement list.
        if locals == nil
          locals = []
          j = 0
          while j < params.size()
            locals.push(params[j])
            j += 1
          params = locals
        params.push(node.target.name)
        next
      if k == :var || (k == :call && node.receiver == nil)
        name = node.name
        if name == "class" || name == "__self" || name.starts_with?("$")
          return true
        if k == :call && class_has_instance_method?(ctx[:mod], ctx[:class_name], name)
          return true
        if !(name in ("block?" "block_given?")) && !params.include?(name) && !captures.include?(name)
          global = ctx[:mod][:known_calls][name] != nil || ctx[:mod][:known_fn_overloads][name] == true
          if !global || class_has_instance_method?(ctx[:mod], ctx[:class_name], name) || ctx[:is_class_method] == true
            return true
    if block_needs_implicit?(ctx, ast_children_nested(node), params, captures, checking_yield)
      return true
  false

-> lower_block_closure(ctx, block, expected_param_types = nil, escaping = false, break_frame = nil, array_iter = nil)
  mod = ctx[:mod]
  wfn = ctx[:func]

  # Guard: block must be a hash (not a WObject, bool, or nil)
  if !is_ast_node?(block)
    return typed_value(:i64, w_nil.to_s())

  # Find captured variables from outer scope
  captures = find_captures(block, ctx)
  if break_frame != nil
    captures.push(break_frame)
  inherited_yield_block_name = ctx[:yield_block_name]
  if inherited_yield_block_name != nil && !captures.include?(inherited_yield_block_name)
    if block_needs_implicit?(ctx, block.body, block.params, captures, true)
      captures.push(inherited_yield_block_name)
    else
      inherited_yield_block_name = nil
  uses_block_return = has_nonlocal_block_return_in_node(block.body, true)
  if uses_block_return && ctx[:block_return_frame] != nil && !captures.include?("__block_return_frame")
    captures.push("__block_return_frame")
  # Generate block function name. Blocks inside Core function bodies draw
  # from their own counter and namespace (see lowering_next_block_id).
  core_body = lowering_in_core_body?(wfn)
  block_id = lowering_next_block_id(ctx, 1)
  fn_name = (core_body ? "__cblock_" : "__block_") + block_id.to_s()

  # Block params — if none declared, auto-bind free variables by order of appearance.
  # `@N` positional refs are NOT block params: they always denote the enclosing
  # method's Nth argument (`__argN`), captured by find_captures above.
  block_params = []
  if block.params.size() == 0
    block_params = lower_block_free_vars(block, ctx)
  else
    i = 0
    while i < block.params.size()
      block_params.push(block.params[i])
      i += 1

  # Params shadow captures. find_captures sees an outer slot named like a
  # block param (an earlier inlined iterator leaks its loop var, e.g. `item`)
  # and lists it as a capture — and the capture load would then CLOBBER the
  # param's slot binding, so the block body read the stale outer value
  # instead of its own argument. A name that is a param is never a capture.
  if captures.size() > 0 && block_params.size() > 0
    kept = []
    ci = 0
    while ci < captures.size()
      if !block_params.include?(captures[ci])
        kept.push(captures[ci])
      ci += 1
    captures = kept

  if ctx[:class_name] != nil && !captures.include?("__self")
    has_self = wfn[:var_slots]["__self"] != nil || wfn[:params].include?("__self")
    if has_self && block_needs_implicit?(ctx, block.body, block_params, captures, false, true)
      captures.push("__self")

  # Build block function: ptr %__captures first, then i64 params
  captures_extra = [{type: "ptr", name: "%__captures"}]
  new_fn = build_function(fn_name, block_params, "i64", false, captures_extra)
  new_fn[:source_kind] = :block
  new_fn[:source_method] = ctx[:method_name]
  new_fn[:source_class] = ctx[:class_name]
  new_fn[:source_path] = ctx[:source_path]
  new_fn[:core_body] = core_body
  new_fn[:source_line] = block.line
  mod[:functions].push(new_fn)

  # In block function: load captured variables from captures array
  ci = 0
  while ci < captures.size()
    cap_name = captures[ci]
    gep_temp = next_temp(new_fn)
    emit_wire_gep_array(new_fn, "%__captures", captures.size(), ci, gep_temp)
    load_temp = next_temp(new_fn)
    emit_wire_load_ptr(new_fn, gep_temp, load_temp)
    cap_ptr = next_temp(new_fn)
    emit_wire_i64_to_ptr(new_fn, cap_ptr, load_temp)
    new_fn[:var_slots][cap_name] = cap_ptr
    # Record which frame OWNS this captured name's storage, chaining through
    # nested blocks (a passthrough capture inherits the outer block's origin).
    # An escaping closure deeper in the nest uses this to retarget the owning
    # frame's slot to a heap cell.
    origin = nil
    if wfn[:capture_origins] != nil
      origin = wfn[:capture_origins][cap_name]
    if origin == nil
      origin = {owner: wfn, name: cap_name}
    if new_fn[:capture_origins] == nil
      new_fn[:capture_origins] = {}
    new_fn[:capture_origins][cap_name] = origin
    ci += 1

  # Child context for block body
  child_var_types = {}
  # Inherit type info for captured variables
  ci = 0
  while ci < captures.size()
    cap_name = captures[ci]
    if ctx[:var_types][cap_name] != nil
      child_var_types[cap_name] = ctx[:var_types][cap_name]
    ci += 1
  if expected_param_types != nil
    pi = 0
    while pi < block_params.size() && pi < expected_param_types.size()
      expected_t = expected_param_types[pi]
      if expected_t != nil
        pname = block_params[pi]
        if is_ast_node?(pname)
          pname = param_runtime_name(pname)
        child_var_types[pname] = normalize_type_symbol(expected_t)
      pi += 1

  child_ctx = {
    mod: mod,
    func: new_fn,
    var_types: child_var_types,
    class_name: ctx[:class_name],
    source_path: ctx[:source_path],
    method_name: ctx[:method_name],
    bindings: {},
    unboxed_vars: {},
    fn_body: block.body,
    local_assignment_counts: local_assignment_counts(block.body, new_fn),
    straight_line_local_assignments: straight_line_local_assignments(block.body),
    verbose: ctx[:verbose],
    is_class_method: ctx[:is_class_method],
    is_block: true,
    parent_ctx: ctx,
    break_frame: break_frame,
    block_return_frame: nil,
    yield_block_name: inherited_yield_block_name,
    overflow_mode: ctx[:overflow_mode],
    math_mode_override: ctx[:math_mode_override]
  }

  if uses_block_return && captures.include?("__block_return_frame")
    child_ctx[:block_return_frame] = "__block_return_frame"

  # Pre-scan body for parameter reassignment
  body = block.body
  child_ctx[:raw_int_candidates] = raw_int_candidate_map(body, child_var_types, mod, false, false, child_ctx[:local_assignment_counts])
  reassigned = find_reassigned_params(body, block_params)
  if reassigned.size() > 0
    settle_assigned_params(child_ctx, reassigned)
  # A conditional nested closure must see this invocation's parameters even
  # when a later invocation skips constructing that closure.
  merge_capture_names(reassigned, find_captured_params_in_body(body, block_params))
  pi = 0
  while pi < reassigned.size()
    pname = reassigned[pi]
    ptr = ensure_var_slot(new_fn, pname)
    emit_wire_store_i64(new_fn, ptr, llvm_param_reg(pname))
    pi += 1

  # Lower block body with implicit return for last expression.
  # enclosing_stmts/enclosing_stmt_idx mirror lower_program and the
  # method-body loop in definitions.w — the statement-list context that
  # binding analyses (closure noalloc, range-materialization elision) walk.
  # child_ctx is fresh, so there is no previous value to save/restore.
  if body != nil && body.size() > 0
    child_ctx[:enclosing_stmts] = body
    i = 0
    while i < body.size() - 1
      if block_terminated(new_fn)
        break
      child_ctx[:enclosing_stmt_idx] = i
      lower_statement(child_ctx, body[i])
      i += 1

    if !block_terminated(new_fn)
      child_ctx[:enclosing_stmt_idx] = body.size() - 1
      last = body[body.size() - 1]
      last_t = ast_kind(last)
      if last_t in (:puts :print :while :method_def :fn_def :begin :raise :return :break :next)
        lower_statement(child_ctx, last)
      else
        result = lower_expression(child_ctx, last)
        result_reg = ensure_i64_value(new_fn, result)
        emit_wire_ret_i64(new_fn, nil, result_reg)

  finalize_function(new_fn)

  # Back in caller context: create closure with captures
  if captures.size() > 0
    # Closure construction copies all slot addresses before returning.
    # The guarded iterator instead borrows them across a loop, so keep
    # its buffer private.
    if array_iter == nil
      arr_ptr = wire_transient_words(wfn, captures.size())
    else
      arr_ptr = next_temp(wfn)
      wfn[:blocks][0][:instructions].unshift(wire_make_alloca_array(captures.size(), arr_ptr))
    # Store each captured variable's value into the array
    ci = 0
    while ci < captures.size()
      cap_name = captures[ci]
      if escaping
        # The capture array holds the ADDRESS of the variable's frame slot.
        # For a closure that outlives this frame, that slot must live on the
        # heap: mark it on the frame that owns the variable (chase the
        # passthrough chain when we are ourselves a nested block). The
        # emitter then materializes the slot as w_closure_cell_new instead
        # of an entry-block alloca — same shared-mutation semantics, heap
        # lifetime.
        owner_fn = wfn
        owner_name = cap_name
        if wfn[:capture_origins] != nil && wfn[:capture_origins][cap_name] != nil
          origin = wfn[:capture_origins][cap_name]
          owner_fn = origin[:owner]
          owner_name = origin[:name]
        if owner_fn[:heap_slot_names] == nil
          owner_fn[:heap_slot_names] = {}
        owner_fn[:heap_slot_names][owner_name] = true
      # Flush the live value into the frame slot before capturing its
      # address, so the closure sees it and a later reassignment cannot DCE
      # the flush (wire.w:dead_store_elim treats ptr_to_i64 as an escape) —
      # e.g. `i = 0; each { use i }; i = 1`. A slot that ALREADY exists
      # already holds the live value, so only flush when we are materializing
      # the slot for the first time OR a fresher register binding must be
      # pushed into it. Synthesizing a flush value onto a pre-existing slot
      # would clobber it: a control-flow-cleared local resolves to its stale
      # literal initializer (a closure-counted `npos` reset to its `= 0`),
      # and the symbolic `__block_return_frame` passthrough resolves to its
      # own name, emitting an invalid `store i64 __block_return_frame`.
      raw_type = ctx[:var_types][cap_name]
      slot_preexisted = wfn[:var_slots][cap_name] != nil
      cap_store = nil
      if !slot_preexisted || ctx[:bindings][cap_name] != nil
        cap_store = resolve_capture_store_value(ctx, wfn, cap_name, raw_type)
      slot_type = "i64"
      if is_raw_int_storage_type(raw_type)
        slot_type = machine_slot_type(raw_type)
      elsif is_machine_float_type(raw_type)
        slot_type = float_slot_type(raw_type)
      cap_slot = ensure_var_slot(wfn, cap_name, slot_type)
      cap_bits = next_temp(wfn)
      emit_wire_ptr_to_i64(wfn, cap_bits, cap_slot)
      gep_reg = next_temp(wfn)
      emit_wire_gep_array(wfn, arr_ptr, captures.size(), ci, gep_reg)
      emit_wire_store_ptr(wfn, gep_reg, cap_bits)
      if cap_store != nil
        if is_raw_int_storage_type(raw_type)
          emit_machine_store(wfn, raw_type, cap_slot, cap_store)
        elsif is_machine_float_type(raw_type)
          emit_float_store(wfn, raw_type, cap_slot, cap_store)
        else
          emit_wire_store_i64(wfn, cap_slot, cap_store)
      ci += 1
    cap_ptr = arr_ptr
  else
    cap_ptr = next_temp(wfn)
    emit_wire_null_ptr(wfn, cap_ptr)

  # block_arity encodes both declared vs implicit params and physical LLVM
  # param count: >= 0 is declared params (enabling Array destructuring in
  # w_closure_call_1 when >= 2), < 0 is -block_params.size() for implicit
  # free-var blocks (never destructured; calling with too few args raises a
  # clean runtime error instead of reading uninitialized registers).
  declared_arity = block.params.size()
  if declared_arity == 0 && block_params.size() > 0
    declared_arity = 0 - block_params.size()
  if array_iter != nil
    return lower_guarded_array_block(ctx, array_iter, fn_name, cap_ptr, captures.size(), declared_arity)
  closure = next_temp(wfn)
  emit_wire_closure_new(wfn, declared_arity, captures.size(), cap_ptr, fn_name, closure)
  typed_value(:i64, closure)

# The Core iterators run synchronously, but a dynamic receiver can also be
# a user iterator. Only borrow the captures on the native Array arm. Keep
# the real block function (and hence its per-invocation locals and nonlocal
# return protocol) on both arms. Do not duplicate the user's block body.
-> guarded_array_block?(ctx, method_name, block)
  if method_name != "each" && method_name != "each_with_index"
    return false
  if ast_kind(block) != :block || block.params == nil || block.params.size() != (method_name == "each" ? 1 : 2)
    return false
  mod = ctx[:mod]
  # Use the automatic whole-program proof for source calls. A method
  # table lock alone does not prove the original Core iterator is present.
  if mod[:auto_closed_world_devirt] != true || lowering_in_core_body?(ctx[:func])
    return false
  if !core_operator_untouched?(mod, "Array", method_name) || !core_operator_untouched?(mod, "ByteArray", method_name)
    return false
  if method_name == "each_with_index"
    if !core_operator_untouched?(mod, "Enumerable", method_name)
      return false
    # Core's indexed implementation also sends these selectors.
    dependencies = ["__enumerable_iteration_mode", "size", "\[]"]
    oi = 0
    while oi < dependencies.size()
      if !core_operator_untouched?(mod, "Array", dependencies[oi]) || !core_operator_untouched?(mod, "ByteArray", dependencies[oi])
        return false
      oi += 1
  true

-> emit_dynamic_send(ctx, node, recv, selector, arg_regs)
  wfn = ctx[:func]
  method = ensure_i64_value(wfn, lower_string(ctx, Tungsten:AST:String.new(selector)))
  ic = ctx[:mod][:next_ic]
  ctx[:mod][:next_ic] = ic + 1
  value = next_temp(wfn)
  argv = next_temp(wfn)
  wire_record_dynamic_method_call(wfn, selector, arg_regs.size())
  emit_wire_call_method_i64(wfn, arg_regs, nil, nil, nil, nil, ic, method, recv, nil, nil, node.col, node.line, value, argv)
  value

-> lower_guarded_array_block(ctx, iter, fn_name, cap_ptr, count, arity)
  wfn = ctx[:func]
  recv = iter[:receiver]
  node = iter[:node]
  selector = iter[:selector]
  pre = next_label(wfn, "each.array")
  head = next_label(wfn, "each.test")
  body = next_label(wfn, "each.invoke")
  fallback = next_label(wfn, "each.dynamic")
  done = next_label(wfn, "each.merge")

  # Exact 0xFFF4 tag, as in __wv_is_array?. Evaluate the receiver once.
  tag = next_temp(wfn)
  hit = next_temp(wfn)
  emit_wire_and_i64(wfn, recv, "-281474976710656", tag)
  emit_wire_icmp_i64(wfn, tag, "eq", "-3377699720527872", hit)
  emit_wire_cond_br(wfn, hit, fallback, nil, pre)

  start_block(wfn, pre)
  size = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [recv], nil, nil, "w_array_size", nil, nil, size)
  limit = nanunbox_int_emit(wfn, size)
  emit_wire_br(wfn, head, nil, nil)
  start_block(wfn, head)
  idx = next_temp(wfn)
  inc = next_temp(wfn)
  more = next_temp(wfn)
  emit_wire_phi_i64(wfn, pre, "0", body, inc, idx)
  emit_wire_icmp_i64(wfn, idx, "slt", limit, more)
  emit_wire_cond_br(wfn, more, done, nil, body)

  start_block(wfn, body)
  boxed = nanbox_int_emit(wfn, idx)[:value]
  elem = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [recv, boxed], nil, nil, "w_array_get", nil, nil, elem)
  args = [cap_ptr, elem]
  types = ["ptr", "i64"]
  if arity == 2
    args.push(boxed)
    types.push("i64")
  ignored = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, types, args, nil, nil, fn_name, nil, nil, ignored)
  emit_wire_add_i64(wfn, idx, "1", inc)
  emit_wire_br(wfn, head, nil, nil)

  start_block(wfn, fallback)
  cl = next_temp(wfn)
  emit_wire_closure_new(wfn, arity, count, cap_ptr, fn_name, cl)
  slow = emit_dynamic_send(ctx, node, recv, selector, [cl])
  emit_wire_br(wfn, done, nil, nil)

  start_block(wfn, done)
  result = next_temp(wfn)
  emit_wire_phi_i64(wfn, head, recv, fallback, slow, result)
  typed_value(:i64, result)
