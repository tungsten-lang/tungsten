# Lowering / elision — escape analyses that let assignment lowering
# skip materializing single-use closure and range bindings (consumed
# by lower_assign_expr / lower_multi_assign in assign.w).
#
# This file deliberately has no `use` directives — see pass_registry.w
# for the rationale (path resolution from compiler/lib/lowering/).

-> closure_binding_safe_use?(node, name)
  if node == nil
    return true
  if type(node) == "Array"
    i = 0
    while i < node.size()
      if !closure_binding_safe_use?(node[i], name)
        return false
      i += 1
    return true
  if !is_ast_node?(node)
    return true
  if ast_kind(node) in (:method_def :fn_def :class_def :module_def :trait_def)
    return true
  if ast_kind(node) == :var && node.name == name
    return false
  if ast_kind(node) == :assign
    return closure_binding_safe_use?(node.value, name)
  if ast_kind(node) == :block
    params = node.params
    if params != nil
      pi = 0
      while pi < params.size()
        pname = params[pi]
        if is_ast_node?(pname)
          pname = pname.name
        if pname == name
          return true
        pi += 1
  if ast_kind(node) == :call
    # A bare call `name(...)` directly invokes the closure-bound variable. The
    # callee is encoded in Call.name (a string), not as a :var child, so the
    # generic child traversal below never sees it as a use — and the closure
    # would be wrongly elided, leaving the call to load nil ("expected
    # closure"). A direct invocation needs a materialized closure WValue, so it
    # is an escaping use. (`name.call(...)` is already caught: its receiver is a
    # real :var child handled above.)
    if node.receiver == nil && node.name == name
      return false
    args = node.args
    if node.receiver != nil && node.block == nil && args != nil && args.size() >= 1 && inline_closure_arg_iterator_method?(node.name)
      last = args[args.size() - 1]
      if last != nil && is_ast_node?(last) && ast_kind(last) == :var && last.name == name
        if !closure_binding_safe_use?(node.receiver, name)
          return false
        ai = 0
        while ai < args.size() - 1
          if !closure_binding_safe_use?(args[ai], name)
            return false
          ai += 1
        return true
  children = ast_children_nested(node)
  i = 0
  while i < children.size()
    if !closure_binding_safe_use?(children[i], name)
      return false
    i += 1
  true

-> closure_binding_var_use_count(node, name)
  if node == nil
    return 0
  if type(node) == "Array"
    total = 0
    i = 0
    while i < node.size()
      total += closure_binding_var_use_count(node[i], name)
      i += 1
    return total
  if !is_ast_node?(node)
    return 0
  if ast_kind(node) in (:method_def :fn_def :class_def :module_def :trait_def)
    return 0
  if ast_kind(node) == :var && node.name == name
    return 1
  if ast_kind(node) == :call && node.receiver == nil && node.name == name
    return 1
  if ast_kind(node) == :assign
    return closure_binding_var_use_count(node.value, name)
  if ast_kind(node) == :block
    params = node.params
    if params != nil
      pi = 0
      while pi < params.size()
        pname = params[pi]
        if is_ast_node?(pname)
          pname = pname.name
        if pname == name
          return 0
        pi += 1
  total = 0
  ast_children_nested(node).each -> (c)
    total += closure_binding_var_use_count(c, name)
  total

-> closure_binding_consumed_as_iter_arg?(node, name)
  if node == nil || !is_ast_node?(node)
    return false
  if ast_kind(node) == :call
    args = node.args
    if node.receiver != nil && node.block == nil && args != nil && args.size() >= 1 && inline_closure_arg_iterator_method?(node.name)
      last = args[args.size() - 1]
      return last != nil && is_ast_node?(last) && ast_kind(last) == :var && last.name == name
  if ast_kind(node) in (:assign :return :puts :print)
    return closure_binding_consumed_as_iter_arg?(node.value, name)
  if ast_kind(node) == :passthrough
    return closure_binding_consumed_as_iter_arg?(node.expression, name) || closure_binding_consumed_as_iter_arg?(node.value, name)
  if ast_kind(node) == :type_ascription
    return closure_binding_consumed_as_iter_arg?(node.expression, name)
  false

# May the variable that `name = ...` binds here be left without a value,
# because every read of it is rewritten? The statement list being lowered can
# be the body of a branch or a loop, so it does not show the reads after it.
# The variable must be new here (not a parameter, a capture or an earlier
# binding) and the whole function must hold no other assignment or read of it.
-> binding_confined_to_stmts?(ctx, name, stmts)
  wfn = ctx[:func]
  body = ctx[:fn_body]
  if body == nil || stmts == nil
    return false
  if wfn[:var_slots][name] != nil || ctx[:bindings][name] != nil || wfn[:params].include?(name)
    return false
  if range_elision_assign_count(body, name) != 1 || range_elision_assign_count(stmts, name) != 1
    return false
  closure_binding_var_use_count(body, name) == closure_binding_var_use_count(stmts, name)

-> closure_binding_consumed_by_next_stmt?(ctx, name)
  stmts = ctx[:enclosing_stmts]
  idx = ctx[:enclosing_stmt_idx]
  if stmts == nil || idx == nil || idx + 1 >= stmts.size()
    return false
  if !binding_confined_to_stmts?(ctx, name, stmts)
    return false
  if closure_binding_var_use_count(ctx[:fn_body], name) != 1
    return false
  closure_binding_consumed_as_iter_arg?(stmts[idx + 1], name)

# An arm may assign the closure and leave it for a read after the join.
# The arm alone is never enough to establish that the binding is dead.
-> closure_binding_no_escape?(ctx, name)
  stmts = ctx[:enclosing_stmts]
  if !binding_confined_to_stmts?(ctx, name, stmts)
    return false
  closure_binding_safe_use?(stmts, name)

# --- Raw float slots --------------------------------------------------------
#
# The first float assigned to a local gives it a raw `double` slot for the
# whole function. That is only right when every other assignment stores a
# float too: `x = ~0.0` and later `x = nil` or `x = f(y)` needs a boxed slot.
# An annotated assignment (`x = v ## f64`) declares the local a float.

# Every assignment to each name in this body and its blocks, as
# [type hint, value] pairs. The value of `a, b = f()` is unknown (nil).
-> collect_scope_assignments(node, into)
  if node == nil
    return nil
  if type(node) == "Array"
    i = 0
    while i < node.size()
      collect_scope_assignments(node[i], into)
      i += 1
    return nil
  if !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  if k in (:method_def :fn_def :class_def :module_def :trait_def)
    return nil
  if k == :assign
    note_scope_assignment(into, node.target, node.type_hint, node.value)
  elsif k == :compound_assign
    note_scope_assignment(into, node.target, nil, Tungsten:AST:BinaryOp.new(node.target, node.op, node.value))
  elsif k == :multi_assign
    targets = multi_assign_leaf_targets(node)
    one_each = multi_assign_parallel_literal?(node)
    i = 0
    while targets != nil && i < targets.size()
      note_scope_assignment(into, targets[i], nil, one_each ? node.value.elements[i] : nil)
      i += 1
  collect_scope_assignments(ast_children_nested(node), into)

-> note_scope_assignment(into, target, hint, value)
  if target != nil && is_ast_node?(target) && ast_kind(target) == :var
    if into[target.name] == nil
      into[target.name] = []
    into[target.name].push([hint, value])
  nil

-> float_local_may_change_type?(ctx, name)
  if ctx[:scope_assignments] == nil
    ctx[:scope_assignments] = {}
    collect_scope_assignments(ctx[:fn_body] || ctx[:top_level_body], ctx[:scope_assignments])
  entries = ctx[:scope_assignments][name]
  if entries == nil || entries.size() < 2
    return false
  i = 0
  while i < entries.size()
    if entries[i][0] != nil && is_machine_float_type(normalize_type_symbol(entries[i][0]))
      return false
    i += 1
  types = {}
  known = ctx[:var_types].keys()
  i = 0
  while i < known.size()
    types[known[i]] = ctx[:var_types][known[i]]
    i += 1
  types[name] = :float
  i = 0
  while i < entries.size()
    if !scope_value_float?(ctx, entries[i][1], types, {})
      return true
    i += 1
  false

# Whether the value is a float, looking through locals not lowered yet.
# Arithmetic with one float operand counts, as it does in the runtime for
# every number.
-> scope_value_float?(ctx, value, types, visiting)
  if value == nil || !is_ast_node?(value)
    return false
  resolve_scope_types(ctx, value, types, visiting)
  t = infer_type(value, types, ctx[:mod][:fn_return_types], lowering_infer_maps)
  if t != nil
    return is_machine_float_type(t)
  case ast_kind(value)
  when :binary_op
    return value.op in (:PLUS :MINUS :STAR :SLASH) && (scope_value_float?(ctx, value.left, types, visiting) || scope_value_float?(ctx, value.right, types, visiting))
  when :unary_op
    return value.op in (:PLUS :MINUS) && scope_value_float?(ctx, value.operand, types, visiting)
  when :if
    if value.elsif_clauses != nil && value.elsif_clauses.size() > 0
      return false
    then_body = value.then_body
    else_body = value.else_body
    if then_body == nil || else_body == nil || then_body.size() == 0 || else_body.size() == 0
      return false
    return scope_value_float?(ctx, then_body[then_body.size() - 1], types, visiting) && scope_value_float?(ctx, else_body[else_body.size() - 1], types, visiting)
  when :call
    return value.name == "to_f"
  when :var
    # Mid-resolution: `s = s + v` leaves s what its other assignments make it.
    return visiting[value.name] == :open
  false

# Record in `types` each local the value reads that only ever holds floats.
# visiting[name] is :open while its assignments are read and :closed after.
-> resolve_scope_types(ctx, node, types, visiting)
  if node == nil || !is_ast_node?(node)
    return nil
  if ast_kind(node) == :var
    name = node.name
    if types[name] != nil || visiting[name] != nil
      return nil
    entries = ctx[:scope_assignments][name]
    if entries == nil
      return nil
    visiting[name] = :open
    floats = true
    i = 0
    while floats && i < entries.size()
      hint = entries[i][0]
      if hint != nil
        floats = is_machine_float_type(normalize_type_symbol(hint))
      else
        floats = scope_value_float?(ctx, entries[i][1], types, visiting)
      i += 1
    visiting[name] = :closed
    if floats
      types[name] = :float
    return nil
  children = ast_children_nested(node)
  i = 0
  while i < children.size()
    resolve_scope_types(ctx, children[i], types, visiting)
    i += 1
  nil

# --- Range-materialization elision (#49 completion) -------------------------
#
# `r = (lo..hi)` lowers through lower_range, which MATERIALIZES the range:
# an empty array plus a push loop over every element — O(N) time and memory.
# The range-elision substitution (ctx[:range_bindings], consumed by the
# `.each` handler in receiver_iteration.w and lower_pipeline in pipeline_fusion.w)
# already rewrites every elidable USE to the range literal, so when every
# use is elidable the materialization is dead weight: a (1..10^9) binding
# feeding a folded `range/Σ(…)` costs seconds and gigabytes for a value
# nothing reads. These walkers prove that, letting lower_assign_expr skip
# the materialization entirely.
#
# Elidable uses — exactly the shapes the substitution sites rewrite:
#   - `r.each -> (…) …`         (method_call.w range-elision)
#   - pipeline base: `r/…`, `r/…:sum`, `r/….take(n)`   (lower_pipeline)
# Everything else (bare `r`, `r.size`, `r.map(:sym)`, passing `r` along) is
# a real use and keeps the materialization.
#
# Soundness gates (range_assign_elidable?):
#   - not main's top level: a top-level single-assign var promotes to
#     @global.<name>, readable from functions this walk can't see.
#   - fresh name: no existing slot/binding/type and not a param — a capture
#     or reassignment writes storage other scopes may read.
#   - single binding in the enclosing statement list (counting :assign,
#     :compound_assign AND :multi_assign targets), no use before or inside
#     the assign statement, every later use elidable.
#   - uses inside nested :block subtrees are rejected wholesale: a block
#     lowered as a real closure gets a fresh child ctx WITHOUT
#     range_bindings, so the substitution could not fire there.
#   - bounds are :int literals or plain :var reads, and no bound var is
#     rebound after the assign — substitution re-evaluates bounds at the
#     use site, which must observe the same values.

-> range_elision_assign_count(node, name)
  if node == nil
    return 0
  if type(node) == "Array"
    total = 0
    i = 0
    while i < node.size()
      total += range_elision_assign_count(node[i], name)
      i += 1
    return total
  if !is_ast_node?(node)
    return 0
  k = ast_kind(node)
  if k in (:method_def :fn_def :class_def :module_def :trait_def)
    return 0
  if k == :assign || k == :compound_assign
    total = 0
    target = node.target
    if target != nil && is_ast_node?(target) && ast_kind(target) == :var && target.name == name
      total += 1
    else
      total += range_elision_assign_count(target, name)
    total += range_elision_assign_count(node.value, name)
    return total
  if k == :multi_assign
    total = 0
    targets = multi_assign_leaf_targets(node)
    if targets != nil
      ti = 0
      while ti < targets.size()
        t = targets[ti]
        if t != nil && is_ast_node?(t) && ast_kind(t) == :var && t.name == name
          total += 1
        ti += 1
    total += range_elision_assign_count(node.value, name)
    return total
  if k == :block
    params = node.params
    if params != nil
      pi = 0
      while pi < params.size()
        pname = params[pi]
        if is_ast_node?(pname)
          pname = pname.name
        if pname == name
          return 0
        pi += 1
  total = 0
  ast_children_nested(node).each -> (c)
    total += range_elision_assign_count(c, name)
  total

# The pipeline chain `base /stage… [:terminal]` is nested Map/Calc nodes.
# Walk the chain: every non-source child (stage funcs, args) must be a safe
# use; the final base being our var is the one position the substitution
# rewrites. Mirrors fuse_pipeline's flattening (including the `.lazy` unwrap).
-> range_elision_pipeline_safe?(node, name)
  cur = node
  while is_ast_node?(cur) && ast_kind(cur) in (:map :calc)
    src = ast_get(cur, :source)
    kids = ast_children(cur)
    i = 0
    while i < kids.size()
      if kids[i] != src
        if !range_elision_safe_use?(kids[i], name)
          return false
      i += 1
    cur = src
  if is_ast_node?(cur) && ast_kind(cur) == :call && ast_get(cur, :name) == "lazy" && cur.receiver != nil
    a = ast_get(cur, :args)
    if a == nil || a.size() == 0
      cur = cur.receiver
  if is_ast_node?(cur) && ast_kind(cur) == :var && cur.name == name
    return true
  range_elision_safe_use?(cur, name)

-> range_elision_safe_use?(node, name)
  if node == nil
    return true
  if type(node) == "Array"
    i = 0
    while i < node.size()
      if !range_elision_safe_use?(node[i], name)
        return false
      i += 1
    return true
  if !is_ast_node?(node)
    return true
  k = ast_kind(node)
  if k in (:method_def :fn_def :class_def :module_def :trait_def)
    return true
  if k == :var
    return node.name != name
  if k == :block
    # A block param shadows the name — inner uses are the param's.
    params = node.params
    if params != nil
      pi = 0
      while pi < params.size()
        pname = params[pi]
        if is_ast_node?(pname)
          pname = pname.name
        if pname == name
          return true
        pi += 1
    # A block lowered as a closure gets a fresh ctx without range_bindings,
    # so no use of the name inside any block subtree can substitute.
    return closure_binding_var_use_count(node, name) == 0
  if k in (:map :calc)
    return range_elision_pipeline_safe?(node, name)
  if k == :call
    # A bare call `name(…)` is a direct use (callee lives in Call.name, not
    # a :var child, so the generic traversal below would miss it).
    if node.receiver == nil && node.name == name
      return false
    recv = node.receiver
    if recv != nil && is_ast_node?(recv) && ast_kind(recv) == :var && recv.name == name
      # Only `.each` with a trailing block elides at the use site.
      if node.name == "each" && node.block != nil
        if !range_elision_safe_use?(ast_get(node, :args), name)
          return false
        return range_elision_safe_use?(node.block, name)
      return false
  if k == :assign || k == :compound_assign
    target = node.target
    if target != nil && is_ast_node?(target) && ast_kind(target) == :var && target.name == name
      return range_elision_safe_use?(node.value, name)
    if !range_elision_safe_use?(target, name)
      return false
    return range_elision_safe_use?(node.value, name)
  children = ast_children_nested(node)
  i = 0
  while i < children.size()
    if !range_elision_safe_use?(children[i], name)
      return false
    i += 1
  true

# A bound expression the substitution may legally re-evaluate at the use
# site: pure arithmetic over literals and plain variable reads. Calls (side
# effects would replay per use) and ivars (mutable behind method calls the
# walkers can't see) disqualify the whole range from ctx[:range_bindings].
-> range_binding_pure_bound?(bound)
  if bound == nil || !is_ast_node?(bound)
    return false
  k = ast_kind(bound)
  if k in (:int :float :var)
    return true
  if k in (:binary_op :unary_op)
    kids = ast_children(bound)
    i = 0
    while i < kids.size()
      if !range_binding_pure_bound?(kids[i])
        return false
      i += 1
    return true
  false

# Rebinding `name` invalidates its own recorded range AND any recorded range
# whose bounds read `name` — the substitution re-evaluates bounds at the use
# site, which must observe the values the bounds had at the assignment.
-> range_binding_invalidate(ctx, name)
  if ctx[:range_bindings] == nil
    return nil
  ctx[:range_bindings][name] = nil
  ctx[:range_bindings].keys().each -> (rk)
    rn = ctx[:range_bindings][rk]
    if rn != nil
      if closure_binding_var_use_count(ast_get(rn, :from), name) > 0 || closure_binding_var_use_count(ast_get(rn, :to), name) > 0
        ctx[:range_bindings][rk] = nil

-> range_elision_bound_stable?(stmt, bound)
  if !is_ast_node?(bound)
    return true
  if ast_kind(bound) == :var
    return range_elision_assign_count(stmt, bound.name) == 0
  kids = ast_children(bound)
  i = 0
  while i < kids.size()
    if !range_elision_bound_stable?(stmt, kids[i])
      return false
    i += 1
  true

-> range_assign_elidable?(ctx, name, value)
  wfn = ctx[:func]
  if wfn[:name] == "main"
    return false
  stmts = ctx[:enclosing_stmts]
  idx = ctx[:enclosing_stmt_idx]
  if stmts == nil || idx == nil
    return false
  if ctx[:var_types][name] != nil || !binding_confined_to_stmts?(ctx, name, stmts)
    return false
  from = ast_get(value, :from)
  to = ast_get(value, :to)
  if !range_binding_pure_bound?(from) || !range_binding_pure_bound?(to)
    return false
  i = 0
  while i <= idx
    if closure_binding_var_use_count(stmts[i], name) != 0
      return false
    i += 1
  j = idx + 1
  while j < stmts.size()
    if !range_elision_safe_use?(stmts[j], name)
      return false
    if !range_elision_bound_stable?(stmts[j], from) || !range_elision_bound_stable?(stmts[j], to)
      return false
    j += 1
  true

# --- Scalar Replacement of Aggregates (SROA) for non-escaping instances ------
#
# When a local `o = Cls.new(a0, a1, ...)` in statement position is assigned
# once in the enclosing function, all of its reads occur later in the same
# statement list as 0-arg pure ivar reader calls (`o.x`), and `Cls#new` only
# initializes `@ivar` fields from its positional parameters, we can elide the
# heap WObject allocation, constructor call, reader dispatch, and recycle by
# binding scalar slots for each read field directly.

-> sroa_var_use_count(node, name)
  if node == nil
    return 0
  if type(node) == "Array"
    total = 0
    n_node = node.size()
    i = 0
    while i < n_node
      total += sroa_var_use_count(node[i], name)
      i += 1
    return total
  if !is_ast_node?(node)
    return 0
  k = ast_kind(node)
  if k in (:method_def :fn_def :class_def :module_def :trait_def)
    return 0
  if k == :var && node.name == name
    return 1
  if k == :assign
    target = node.target
    total = sroa_var_use_count(node.value, name)
    if target != nil && !(is_ast_node?(target) && ast_kind(target) == :var && target.name == name)
      total += sroa_var_use_count(target, name)
    return total
  total = 0
  if k == :call && node.receiver == nil && node.name == name
    total += 1
  kids = ast_children_nested(node)
  n_kids = kids.size()
  i = 0
  while i < n_kids
    total += sroa_var_use_count(kids[i], name)
    i += 1
  total

-> sroa_reader_ivar_name(mod, cls_name, mname, has_trailing_ro, ctor_params)
  method_asts = mod[:class_method_asts]
  if method_asts == nil
    return nil
  r_ast = method_asts[cls_name + "." + mname + "/0"]
  if r_ast == nil
    r_ast = method_asts[cls_name + "." + mname]
  if r_ast != nil && is_ast_node?(r_ast)
    rparams = r_ast.params
    if rparams != nil && rparams.size() > 0
      return nil
    rbody = r_ast.body
    if rbody == nil || rbody.size() != 1
      return nil
    st0 = rbody[0]
    if st0 != nil && is_ast_node?(st0) && ast_kind(st0) == :ivar
      return st0.name
    return nil
  if has_trailing_ro && ctor_params != nil
    n_cparams = ctor_params.size()
    pi = 0
    while pi < n_cparams
      p = ctor_params[pi]
      if is_ast_node?(p) && p.ivar_assign == true && p.name == mname
        return "@" + mname
      pi += 1
  nil

-> sroa_collect_readers(node, name, cls_name, ivar_to_param_idx, has_trailing_ro, ctor_params, mod, reader_to_param_idx)
  if node == nil
    return true
  if type(node) == "Array"
    n_node = node.size()
    i = 0
    while i < n_node
      if !sroa_collect_readers(node[i], name, cls_name, ivar_to_param_idx, has_trailing_ro, ctor_params, mod, reader_to_param_idx)
        return false
      i += 1
    return true
  if !is_ast_node?(node)
    return true
  k = ast_kind(node)
  if k in (:method_def :fn_def :class_def :module_def :trait_def)
    return true
  if k == :var
    return node.name != name
  if k == :block
    return sroa_var_use_count(node, name) == 0
  if k == :call
    if node.receiver == nil && node.name == name
      return false
    recv = node.receiver
    if recv != nil && is_ast_node?(recv) && ast_kind(recv) == :var && recv.name == name
      if node.block != nil
        return false
      cargs = node.args
      if cargs != nil && cargs.size() > 0
        return false
      mname = node.name
      ivar_name = sroa_reader_ivar_name(mod, cls_name, mname, has_trailing_ro, ctor_params)
      if ivar_name == nil
        return false
      param_idx = ivar_to_param_idx[ivar_name]
      if param_idx == nil
        return false
      reader_to_param_idx[mname] = param_idx
      return true
  kids = ast_children_nested(node)
  n_kids = kids.size()
  i = 0
  while i < n_kids
    if !sroa_collect_readers(kids[i], name, cls_name, ivar_to_param_idx, has_trailing_ro, ctor_params, mod, reader_to_param_idx)
      return false
    i += 1
  true

-> sroa_analyze_assign(ctx, name, cls_name, value)
  wfn = ctx[:func]
  if wfn == nil || wfn[:name] == "main"
    return nil
  fn_body = ctx[:fn_body]
  stmts = ctx[:enclosing_stmts]
  idx = ctx[:enclosing_stmt_idx]
  if fn_body == nil || stmts == nil || idx == nil
    return nil
  if wfn[:var_slots][name] != nil || ctx[:bindings][name] != nil || ctx[:var_types][name] != nil
    return nil
  if wfn[:params].include?(name)
    return nil
  if ctx[:unboxed_vars] != nil && ctx[:unboxed_vars][name] != nil
    return nil
  mod = ctx[:mod]
  if mod[:top_level_vars] != nil && mod[:top_level_vars][name] == true
    return nil
  if mod[:class_super_names] != nil && mod[:class_super_names][cls_name] != nil
    return nil
  if mod[:view_layouts] != nil && mod[:view_layouts][cls_name] != nil
    return nil
  if value == nil || !is_ast_node?(value) || ast_kind(value) != :call || value.block != nil
    return nil
  cargs = value.args
  nargs = cargs != nil ? cargs.size() : 0
  method_asts = mod[:class_method_asts]
  if method_asts == nil
    return nil
  ctor_ast = method_asts[cls_name + ".new/" + nargs.to_s()]
  if ctor_ast == nil || !is_ast_node?(ctor_ast)
    return nil
  cparams = ctor_ast.params
  if cparams == nil || cparams.size() != nargs
    return nil
  param_idx_by_name = {}
  ivar_to_param_idx = {}
  pi = 0
  while pi < nargs
    p = cparams[pi]
    if !is_ast_node?(p) || p.default != nil || p.keyword == true || p.splat == true || p.block_param == true
      return nil
    pname = p.name
    param_idx_by_name[pname] = pi
    if p.ivar_assign == true
      ivar_to_param_idx["@" + pname] = pi
    pi += 1
  cbody = ctor_ast.body
  has_trailing_ro = false
  if cbody != nil
    n_cbody = cbody.size()
    bi = 0
    while bi < n_cbody
      st = cbody[bi]
      if st == nil || !is_ast_node?(st)
        return nil
      sk = ast_kind(st)
      if sk == :self_ref
        nil
      elsif sk == :call
        st_name = st.name
        st_args = st.args
        if st.receiver == nil && (st_name == "ro" || st_name == "rw") && (st_args == nil || st_args.size() == 0)
          has_trailing_ro = true
        else
          return nil
      elsif sk == :assign
        st_target = st.target
        st_val = st.value
        if st.type_hint == nil && st_target != nil && is_ast_node?(st_target) && ast_kind(st_target) == :ivar && st_val != nil && is_ast_node?(st_val) && ast_kind(st_val) == :var
          src_pi = param_idx_by_name[st_val.name]
          if src_pi == nil
            return nil
          ivar_to_param_idx[st_target.name] = src_pi
        else
          return nil
      else
        return nil
      bi += 1
  if ivar_to_param_idx.size() == 0
    return nil
  if range_elision_assign_count(fn_body, name) != 1
    return nil
  total_uses = sroa_var_use_count(fn_body, name)
  tail_uses = 0
  n_stmts = stmts.size()
  j = idx + 1
  while j < n_stmts
    tail_uses += sroa_var_use_count(stmts[j], name)
    j += 1
  if total_uses != tail_uses
    return nil
  reader_to_param_idx = {}
  j = idx + 1
  while j < n_stmts
    if !sroa_collect_readers(stmts[j], name, cls_name, ivar_to_param_idx, has_trailing_ro, cparams, mod, reader_to_param_idx)
      return nil
    j += 1
  {readers: reader_to_param_idx}

