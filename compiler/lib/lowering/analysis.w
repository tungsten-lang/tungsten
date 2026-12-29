# Lowering / analysis — pre-passes that analyze AST shape before
# lowering. Depends on pass_registry.w and types.w.
#
# Includes loop-var unboxing detection, integer-promotion / escape
# classification, raw-int candidate maps, param reassignment scans, and
# scan_assigns_for_params.
#
# This file deliberately has no `use` directives — see pass_registry.w
# for the rationale (path resolution from compiler/lib/lowering/).


# Find variables safe to keep unboxed through a while loop:
# must be :int in var_types, only modified via compound_assign, never full-assigned,
# and only use compound ops that cannot overflow the raw i64 slot representation.
-> find_unboxable_loop_vars(body, condition, var_types)
  # Collect all vars modified via compound assign
  compound_vars = {}
  # Collect all vars fully assigned (disqualifying)
  assigned_vars = {}
  scan_loop_vars(body, compound_vars, assigned_vars, var_types)
  scan_loop_vars([condition], compound_vars, assigned_vars, var_types)

  # As of 2026-04-15: overflow_vars exclusion removed. Under the
  # silent-wrap semantics locked in by the plan, any compound +/-/* on
  # a loop-local int can stay in a raw i64 slot and run as native
  # add_i64/sub_i64/mul_i64 with no bigint-promotion fallback. Users
  # who explicitly want bigint promotion can annotate `## int` to opt
  # back into the boxed path. This change is the primary perf
  # unblocker for the hot-loop story.
  result = []
  keys = compound_vars.keys()
  n_keys = keys.size()
  i = 0
  while i < n_keys
    name = keys[i]
    loop_vt = var_types[name]
    # 128-bit vars live in i128 slots; the unboxed path reads and writes
    # 64-bit raw slots, so they stay on the ordinary typed path.
    if (loop_vt == :int || is_machine_int64_type(loop_vt) || loop_vt == :raw_int || loop_vt == :raw_i64) && assigned_vars[name] == nil
      result.push(name)
    i += 1
  result

# Names of every var assigned (plain or compound) anywhere in a loop's body or
# condition. lower_while uses this to invalidate ONLY the bindings the loop
# actually made stale, so a var the loop never touches (e.g. an `## i64`-typed
# param used after the loop) keeps its binding and its raw-int type. Reuses
# scan_assigns_for_params (the trusted reassignment walker: recurses if / while /
# case / case_value) rather than scan_loop_vars — for a binding-clear a MISSED
# assignment is harmful (a stale binding survives), so err toward completeness.
-> find_loop_assigned_vars(body, condition)
  assigned = {}
  scan_assigns_for_params(body, assigned)
  scan_assigns_for_params([condition], assigned)
  assigned

-> scan_loop_vars(nodes, compound_vars, assigned_vars, var_types)
  if nodes == nil
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    node = nodes[i]
    if node == nil
      i += 1
      next
    t = ast_kind(node)
    if t == :compound_assign || t == :assign
      ntarget = node.target
      if ast_kind(ntarget) == :var
        ntarget_name = ntarget.name
        # Only keep a var unboxable if its assign/compound-assign RHS is
        # int-shaped. A non-int RHS — e.g. an accumulator summing f64
        # (`acc += item * components[i]` in Vector#dot) — must stay a
        # boxed WValue so the runtime `w_add` promotes int+double; raw
        # unboxing would feed a double to ensure_raw_int and die with
        # "expected int, got numeric". Route those to assigned_vars so
        # the unbox filter below skips them.
        # A `## T`-hinted plain assignment stays on the ordinary assign
        # path, which lowers its RHS in the hinted machine type. The unboxed
        # path lowered it generically and nanunboxed the result: `hi = hi +
        # addcarry(a, b) ## u64` on a var first assigned before the loop
        # boxed both operands, promoted the sum to a BigInt, and stored its
        # pointer bits as the u64 value.
        if t == :assign && node.type_hint != nil
          assigned_vars[ntarget_name] = true
        elsif int_shaped_node?(node.value, var_types)
          compound_vars[ntarget_name] = true
        else
          assigned_vars[ntarget_name] = true
    # Recurse into if branches but NOT into nested while loops
    # (nested loops get their own unboxing pass)
    if t == :if
      scan_loop_vars(node.then_body, compound_vars, assigned_vars, var_types)
      scan_loop_vars(node.else_body, compound_vars, assigned_vars, var_types)
      elsifs = node.elsif_clauses
      if elsifs != nil
        n_elsifs = elsifs.size()
        j = 0
        while j < n_elsifs
          clause = elsifs[j]
          scan_loop_vars(clause[1], compound_vars, assigned_vars, var_types)
          j += 1
    # For nested while/with: mark all modified vars as assigned (disqualify from outer unboxing)
    if t == :while || t == :with
      scan_loop_vars(node.body, assigned_vars, assigned_vars, var_types)
    i += 1

# Scan function body for assignments to parameter names.
# Returns a list of parameter names that are reassigned somewhere in the body.
# ── Local int escape analysis ─────────────────────────────────────────
# Detect local vars that are exclusively used as raw machine ints (assigned
# from int literals or arithmetic, read only in arithmetic / comparisons /
# conditions / typed-array indices, never escape via string interp / method
# dispatch / fn arg / closure / return slot).
#
# Promoted vars get :i64 in child_var_types BEFORE body lowering runs, so
# the existing machine-int code paths handle them as if the user had written
# `## i64: name`.

promote_scan_state = {filter: nil, def_filter: nil, skip_defs: false}

-> ensure_promote_record(records, name)
  if records[name] == nil
    records[name] = {has_int_assign: false, has_other_assign: false, has_escape: false}
  records[name]

-> mark_subtree_escape(node, records)
  if node == nil
    return nil
  node_type = type(node)
  if node_type == "Array"
    n_node = node.size()
    i = 0
    while i < n_node
      mark_subtree_escape(node[i], records)
      i += 1
    return nil
  if !is_ast_node?(node)
    return nil
  t = ast_kind(node)
  if t in (:fastmath_block :strictmath_block :overflow_block)
    mark_subtree_escape(node[:body], records)
    return nil

  if t == :var
    flt = promote_scan_state[:filter]
    if flt == nil || flt[node.name] == true
      rec = ensure_promote_record(records, node.name)
      rec[:has_escape] = true
    return nil

  case t
  when :call
    # Raw-consuming intrinsics take their arguments as machine ints with no
    # WValue boundary — mirror visit_promote_node's is_raw_ccall/is_raw_load
    # exemption here, so operands inside an escape position (e.g. `return
    # wvalue_from_bits(tag | x)`) are not force-boxed. wvalue_bits is NOT
    # exempt: its argument is a boxed WValue read.
    if node.receiver == nil && node.name in ("stack_alloc" "ccall_nobox" "ccall_rawargs" "wvalue_from_bits" "raw_load_u8" "raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_u32" "raw_load_i32" "raw_load_u64" "raw_load_f32" "raw_load_f64" "raw_store_u8" "raw_store_u16" "raw_store_u32" "raw_store_u64" "raw_store_f32" "raw_store_f64" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64" "ptr_store_u16" "ptr_store_u32" "ptr_store_u64" "raw_memcpy" "raw_memmove" "raw_memset" "raw_memcmp" "raw_malloc" "raw_calloc" "raw_realloc" "raw_free" "raw_atomic_load_u32" "raw_atomic_store_u32" "raw_atomic_load_u64" "raw_atomic_store_u64" "raw_atomic_cas_u64" "raw_atomic_fetch_add_u64" "raw_bits_to_f64" "raw_bits_to_f32" "raw_f64_to_bits" "raw_f32_to_bits" "bswap16" "bswap32" "bswap64" "popcount" "cttz" "clz" "clz32" "ctz" "ctz32" "popcount32" "array_load_u64" "array_store_u64" "prefetch" "mulhi" "addcarry" "subborrow")
      return nil
    mark_subtree_escape(node.receiver, records)
    mark_subtree_escape(node.args, records)
    mark_subtree_escape(node.block, records)

  when :program
    mark_subtree_escape(node.expressions, records)

  when :array
    mark_subtree_escape(node.elements, records)

  when :hash_literal
    mark_subtree_escape(node.entries, records)

  when :string_interp, :byte_array_interp
    mark_subtree_escape(node.parts, records)

  when :typed_array_new, :typed_array, :view_access
    mark_subtree_escape(node.size, records)
    mark_subtree_escape(node.index, records)

  when :assign, :compound_assign
    mark_subtree_escape(node.target, records)
    mark_subtree_escape(node.value, records)

  when :multi_assign
    mark_subtree_escape(node.targets, records)
    mark_subtree_escape(node.value, records)

  when :binary_op, :and, :or, :target_and, :target_or
    mark_subtree_escape(node.left, records)
    mark_subtree_escape(node.right, records)

  when :unary_op, :not
    mark_subtree_escape(node.operand, records)

  when :target_not
    mark_subtree_escape(node.expression, records)

  when :in_test
    mark_subtree_escape(node.lhs, records)
    mark_subtree_escape(node.elements, records)

  when :passthrough
    mark_subtree_escape(node.expression, records)
    mark_subtree_escape(node.value, records)

  when :type_ascription
    mark_subtree_escape(node.expression, records)

  when :range
    mark_subtree_escape(node.from, records)
    mark_subtree_escape(node.to, records)

  when :if
    mark_subtree_escape(node.condition, records)
    mark_subtree_escape(node.then_body, records)
    mark_subtree_escape(node.elsif_clauses, records)
    mark_subtree_escape(node.else_body, records)

  when :while
    mark_subtree_escape(node.condition, records)
    mark_subtree_escape(node.body, records)

  when :with, :parallel_with
    mark_subtree_escape(node.bindings, records)
    mark_subtree_escape(node.body, records)

  when :case
    mark_subtree_escape(node.whens, records)
    mark_subtree_escape(node.else_body, records)

  when :when
    mark_subtree_escape(node.conditions, records)
    mark_subtree_escape(node.body, records)

  when :case_value
    mark_subtree_escape(node.subject, records)
    mark_subtree_escape(node.arms, records)
    mark_subtree_escape(node.else_body, records)

  when :case_arm
    mark_subtree_escape(node.pattern, records)
    mark_subtree_escape(node.guard, records)
    mark_subtree_escape(node.body, records)

  when :safe_nav
    mark_subtree_escape(node.receiver, records)
    mark_subtree_escape(node.args, records)
    mark_subtree_escape(node.block, records)

  when :rescue_expr
    mark_subtree_escape(node.body, records)
    mark_subtree_escape(node.fallback, records)

  when :puts
    # node.value is a list of print-args; each escapes (consumed by print).
    vals = node.value
    n_vals = vals.size()
    i = 0
    while i < n_vals
      mark_subtree_escape(vals[i], records)
      i += 1

  when :return, :print, :raise, :recase
    mark_subtree_escape(node.value, records)

  when :class_def, :module_def, :trait_def
    if promote_scan_state[:skip_defs] == true
      return nil
    df = promote_scan_state[:def_filter]
    if df != nil && df.size() == 0
      return nil
    mark_subtree_escape(node.superclass, records)
    free_scan_list(node.body, {}, records)

  when :method_def, :fn_def, :gpu_kernel_def
    if promote_scan_state[:skip_defs] == true
      return nil
    df = promote_scan_state[:def_filter]
    if df != nil && df.size() == 0
      return nil
    mark_nested_def_free_reads(node, records)

  when :param
    mark_subtree_escape(node.default, records)

  when :block
    mark_subtree_escape(node.params, records)
    mark_subtree_escape(node.body, records)

  when :begin
    mark_subtree_escape(node.body, records)
    mark_subtree_escape(node.rescue_body, records)
    mark_subtree_escape(node.ensure_body, records)

  when :yield, :super
    mark_subtree_escape(node.args, records)

  when :go
    mark_subtree_escape(node.body, records)

  when :schedule_def, :layout_def
    mark_subtree_escape(node.directives, records)

  when :on_guard
    mark_subtree_escape(node.predicate, records)
    mark_subtree_escape(node.body, records)

  when :regex_match
    mark_subtree_escape(node.regex, records)
    mark_subtree_escape(node.subject, records)

  when :cidr_match
    mark_subtree_escape(node.subject, records)
    mark_subtree_escape(node.cidr, records)
  nil

# ── Scoped escape walk for nested definitions ────────────────────────────
# A nested definition (fn/method/class body) is its own scope: assigning a
# name inside it shadows the enclosing body's var from the point of
# assignment onward (`<< gx; gx = 9` reads the enclosing global slot, then
# binds a fresh local — both engines). Only FREE reads — a :var read at a
# point no binding dominates — reach the enclosing scope's global slot and
# must pin that var boxed. Walking def bodies position-blind (every :var an
# escape) made promotion depend on which names happen to be locals in
# autoloaded core methods: `x = <big>.to_i; << x % 97` stayed boxed while
# the identical program spelled `ab` promoted and wrapped. Binds are
# tracked in statement order; a branch arm's binds dominate only the rest
# of that arm, so each arm scans a copy of the bound set. Unmodeled kinds
# fall back to the position-blind walk (conservative, never unsound).

-> free_bound_copy(bound)
  if bound.size() == 0
    return {}
  copy = {}
  ks = bound.keys()
  n_ks = ks.size()
  i = 0
  while i < n_ks
    copy[ks[i]] = true
    i += 1
  copy

-> free_bind_name(entry, bound)
  if entry == nil
    return nil
  nm = nil
  if is_ast_node?(entry)
    nm = entry.name
  elsif type(entry) == "String"
    nm = entry
  if nm != nil
    df = promote_scan_state[:def_filter]
    if df == nil || df[nm] == true
      bound[nm] = true
  nil

-> free_bind_params(params, bound)
  if params == nil
    return nil
  n_params = params.size()
  i = 0
  while i < n_params
    free_bind_name(params[i], bound)
    i += 1
  nil

-> mark_nested_def_free_reads(def_node, records)
  bound = {}
  params = def_node.params
  if params != nil
    n_params = params.size()
    i = 0
    while i < n_params
      p = params[i]
      free_bind_name(p, bound)
      # Defaults evaluate in a scope with no binds established yet —
      # keep them position-blind.
      if p != nil && is_ast_node?(p) && ast_kind(p) == :param
        mark_subtree_escape(p.default, records)
      i += 1
  free_scan_list(def_node.body, bound, records)
  nil

-> free_scan_list(list, bound, records)
  if list == nil
    return nil
  if type(list) != "Array"
    free_scan_node(list, bound, records)
    return nil
  n_list = list.size()
  i = 0
  while i < n_list
    free_scan_node(list[i], bound, records)
    i += 1
  nil

-> free_scan_node(node, bound, records)
  if node == nil
    return nil
  if type(node) == "Array"
    n_node = node.size()
    i = 0
    while i < n_node
      free_scan_node(node[i], bound, records)
      i += 1
    return nil
  if !is_ast_node?(node)
    return nil
  t = ast_kind(node)
  if t == :var
    df = promote_scan_state[:def_filter]
    if (df == nil || df[node.name] == true) && bound[node.name] != true
      rec = ensure_promote_record(records, node.name)
      rec[:has_escape] = true
    return nil
  if t == :int || t == :string || t == :symbol || t == :nil_lit || t == :bool || t == :ivar || t == :gvar || t == :cvar || t == :class_ref || t == :self_ref || t == :float || t == :char || t == :return_nil
    return nil
  if t in (:fastmath_block :strictmath_block :overflow_block)
    free_scan_list(node[:body], free_bound_copy(bound), records)
    return nil

  case t
  when :assign
    free_scan_node(node.value, bound, records)
    target = node.target
    if target != nil && is_ast_node?(target) && ast_kind(target) == :var
      df = promote_scan_state[:def_filter]
      if df == nil || df[target.name] == true
        bound[target.name] = true
    else
      free_scan_node(target, bound, records)

  when :compound_assign
    free_scan_node(node.value, bound, records)
    target = node.target
    if target != nil && is_ast_node?(target) && ast_kind(target) == :var
      # `x += v` reads x before binding it — a free read when unbound.
      free_scan_node(target, bound, records)
      df = promote_scan_state[:def_filter]
      if df == nil || df[target.name] == true
        bound[target.name] = true
    else
      free_scan_node(target, bound, records)

  when :multi_assign
    free_scan_node(node.value, bound, records)
    targets = multi_assign_leaf_targets(node)
    if targets != nil
      df = promote_scan_state[:def_filter]
      n_targets = targets.size()
      i = 0
      while i < n_targets
        tg = targets[i]
        if tg != nil && is_ast_node?(tg) && ast_kind(tg) == :var
          if df == nil || df[tg.name] == true
            bound[tg.name] = true
        else
          free_scan_node(tg, bound, records)
        i += 1

  when :call
    free_scan_node(node.receiver, bound, records)
    free_scan_node(node.args, bound, records)
    if node.block != nil
      blk = node.block
      if is_ast_node?(blk) && ast_kind(blk) == :block
        inner = free_bound_copy(bound)
        free_bind_params(blk.params, inner)
        free_scan_list(blk.body, inner, records)
      else
        mark_subtree_escape(blk, records)

  when :block
    inner = free_bound_copy(bound)
    free_bind_params(node.params, inner)
    free_scan_list(node.body, inner, records)

  when :if
    free_scan_node(node.condition, bound, records)
    free_scan_list(node.then_body, free_bound_copy(bound), records)
    elsifs = node.elsif_clauses
    if elsifs != nil
      n_elsifs = elsifs.size()
      j = 0
      while j < n_elsifs
        clause = elsifs[j]
        if clause != nil && type(clause) == "Array" && clause.size() >= 2
          # An elsif condition only runs when earlier arms failed, so its
          # binds dominate this arm's body but never the code after the if.
          arm_bound = free_bound_copy(bound)
          free_scan_node(clause[0], arm_bound, records)
          free_scan_list(clause[1], arm_bound, records)
        j += 1
    free_scan_list(node.else_body, free_bound_copy(bound), records)

  when :while
    free_scan_node(node.condition, bound, records)
    free_scan_list(node.body, free_bound_copy(bound), records)

  when :with, :parallel_with
    w_bound = free_bound_copy(bound)
    wbindings = node.bindings
    if wbindings != nil
      n_wb = wbindings.size()
      wi = 0
      while wi < n_wb
        wb = wbindings[wi]
        if wb != nil
          free_scan_node(wb[1], w_bound, records)
          free_bind_name(wb[0], w_bound)
        wi += 1
    free_scan_list(node.body, w_bound, records)

  when :case
    whens = node.whens
    if whens != nil
      n_whens = whens.size()
      j = 0
      while j < n_whens
        w = whens[j]
        if w != nil
          # A when-condition only runs when earlier arms failed — its binds
          # dominate this arm's body but never the code after the case.
          w_bound = free_bound_copy(bound)
          w_conds = w.conditions
          if w_conds != nil
            n_w_conds = w_conds.size()
            k = 0
            while k < n_w_conds
              free_scan_node(w_conds[k], w_bound, records)
              k += 1
          free_scan_list(w.body, w_bound, records)
        j += 1
    free_scan_list(node.else_body, free_bound_copy(bound), records)

  when :case_value
    if node.subject != nil
      free_scan_node(node.subject, bound, records)
    arms = node.arms
    if arms != nil
      n_arms = arms.size()
      j = 0
      while j < n_arms
        a = arms[j]
        if a != nil
          free_scan_list(a.body, free_bound_copy(bound), records)
        j += 1
    free_scan_list(node.else_body, free_bound_copy(bound), records)

  when :begin
    free_scan_list(node.body, free_bound_copy(bound), records)
    if node.rescue_body != nil
      inner = free_bound_copy(bound)
      free_bind_name(node.rescue_var, inner)
      free_scan_list(node.rescue_body, inner, records)
    free_scan_list(node.ensure_body, free_bound_copy(bound), records)

  when :binary_op, :and, :or, :target_and, :target_or
    free_scan_node(node.left, bound, records)
    free_scan_node(node.right, bound, records)

  when :unary_op, :not
    free_scan_node(node.operand, bound, records)

  when :target_not
    free_scan_node(node.expression, bound, records)

  when :in_test
    free_scan_node(node.lhs, bound, records)
    free_scan_node(node.elements, bound, records)

  when :range
    free_scan_node(node.from, bound, records)
    free_scan_node(node.to, bound, records)

  when :array
    free_scan_node(node.elements, bound, records)

  when :hash_literal
    free_scan_node(node.entries, bound, records)

  when :string_interp, :byte_array_interp
    free_scan_node(node.parts, bound, records)

  when :typed_array_new, :typed_array, :view_access
    free_scan_node(node.size, bound, records)
    free_scan_node(node.index, bound, records)

  when :puts
    vals = node.value
    if vals != nil
      n_vals = vals.size()
      i = 0
      while i < n_vals
        free_scan_node(vals[i], bound, records)
        i += 1

  when :return, :print, :raise, :recase
    free_scan_node(node.value, bound, records)

  when :passthrough
    free_scan_node(node.expression, bound, records)
    free_scan_node(node.value, bound, records)

  when :type_ascription
    free_scan_node(node.expression, bound, records)

  when :yield, :super
    free_scan_node(node.args, bound, records)

  when :program
    free_scan_list(node.expressions, bound, records)

  when :method_def, :fn_def, :gpu_kernel_def
    mark_nested_def_free_reads(node, records)

  when :class_def, :module_def, :trait_def
    mark_subtree_escape(node.superclass, records)
    free_scan_list(node.body, {}, records)

  when :int, :float, :string, :symbol, :nil, :boolean
    return nil

  else
    # Unmodeled kind: fall back to the position-blind escape walk. This
    # over-marks locally-bound names in the subtree — conservative, and
    # exactly the pre-scoping behavior.
    mark_subtree_escape(node, records)
  nil

# Return the exact machine return type of a call whose lowering is already
# proven to use a raw ABI.  The return annotation alone is insufficient:
# dynamic dispatch and boxed-ABI methods can also be annotated `i64`, but
# their LLVM register still contains a WValue at this point.
# declared_types (optional) types the arguments, which a typed-signature
# callee needs: its raw ABI is registered under the overload key.
-> resolved_raw_machine_call_return_type(node, mod, declared_types = nil)
  if mod == nil || node == nil || !is_ast_node?(node) || ast_kind(node) != :call
    return nil
  # Attached blocks bypass both direct-static and raw top-level call paths.
  if node.block != nil
    return nil
  # Built-in constructors are intercepted before known-static dispatch.  A
  # same-named registry entry therefore does not prove which implementation
  # lower_method_call will select.
  node_name = node.name
  if node_name == "new"
    return nil

  recv = node.receiver
  if recv == nil
    if mod[:raw_callable_fns] != nil && mod[:raw_callable_fns][node_name] != nil && (mod[:known_fn_overloads] == nil || mod[:known_fn_overloads][node_name] == nil)
      fn_def = mod[:known_fn_defs] == nil ? nil : mod[:known_fn_defs][node_name]
      explicit_zero_arg_fn = fn_def != nil && (ast_kind(fn_def) == :fn_def || fn_def.from_fn == true) && fn_def.return_type != nil && (fn_def.params == nil || fn_def.params.size() == 0)
      if fn_def != nil && (!definition_from_core?(fn_def) || mod[:protect_core] == true || explicit_zero_arg_fn) && node.args != nil && mod[:known_fn_param_counts][node_name] == node.args.size() && !pi_args_have_kwargs?(node.args)
        rt = mod[:fn_return_types] == nil ? nil : mod[:fn_return_types][node_name]
        if is_machine_int64_type(rt)
          return rt
    # A typed-signature fn registers its raw ABI under the overload key
    # (`name|i64,f64[]`), never the bare name, so resolve that key the way
    # lower_call's typed-overload arm does. Without this, `x = mix(x)` in a
    # typed caller kept x in a boxed slot: every raw result was re-boxed
    # through w_int, a heap BigInt from 2^47 up.
    nargs_list = node.args
    if declared_types != nil && nargs_list != nil && nargs_list.size() > 0 && mod[:known_calls] != nil && mod[:raw_callable_fns] != nil && !pi_args_have_kwargs?(nargs_list)
      arg_types = inferred_arg_types(nargs_list, declared_types, mod[:fn_return_types], lowering_infer_maps)
      typed_key = typed_call_signature_key(node_name, arg_types)
      if typed_key != node_name && mod[:known_calls][typed_key] == nil
        wkey = widened_typed_key(mod[:known_calls], node_name, arg_types, "__widen_call_index")
        if wkey != nil
          typed_key = wkey
      if typed_key == node_name || mod[:known_calls][typed_key] == nil
        # lower_call's fallback: an argument of unknown type binds the call
        # to the name's only typed overload of this arity.
        typed_key = nil
        has_unknown_arg = false
        ati = 0
        while ati < arg_types.size()
          if arg_types[ati] == nil
            has_unknown_arg = true
          ati += 1
        arity_key = typed_overload_arity_key(node_name, nargs_list.size())
        if has_unknown_arg && mod[:known_calls][node_name] == nil && mod[:known_typed_overload_counts] != nil && mod[:known_typed_overload_counts][arity_key] == 1
          typed_key = mod[:known_unique_typed_overload_keys][arity_key]
      if typed_key != nil && mod[:known_calls][typed_key] != nil && mod[:raw_callable_fns][typed_key] != nil
        rt = mod[:fn_return_types] == nil ? nil : mod[:fn_return_types][typed_key]
        if is_machine_int64_type(rt)
          return rt
    return nil

  # Mirror lower_method_call's direct-static receiver shapes exactly. Parser
  # output uses both ClassRef and Var for constant-like names, and the lowering
  # route resolves either through known_static_methods before generic dispatch.
  if !(ast_kind(recv) in (:var :class_ref :call)) || recv.name == nil
    return nil
  methods = mod[:known_static_methods]
  if methods == nil
    return nil
  recv_name = recv.name
  n_node_args = node.args.size()
  info = known_static_method_for(mod, recv_name + "." + node_name, n_node_args)

  # Mirror lower_method_call's inherited-static lookup. Only real static
  # entries participate in the superclass walk; the same registry also holds
  # typed instance methods used for `self.foo` devirtualization.
  if info == nil && node_name != "new"
    classes = mod[:known_classes]
    supers = mod[:class_super_names]
    if classes != nil && supers != nil && classes[recv_name] != nil
      current = recv_name
      guard = 0
      while info == nil && guard < 64
        current = supers[current]
        if current == nil
          break
        candidate = known_static_method_for(mod, current + "." + node_name, n_node_args)
        if candidate != nil && candidate[:is_static] == true
          info = candidate
        guard += 1

  # The same registry also contains typed instance-method entries used only
  # for `self.foo` devirtualization.  A class-style receiver must prove this
  # is a real static method before its raw worker ABI can justify a raw local.
  if info == nil || info[:is_static] != true || info[:raw_abi] != true
    return nil
  rt = info[:return_type]
  if is_machine_int64_type(rt)
    return rt
  nil

# True iff the expression is structurally raw-int — a literal int, an exactly
# resolved raw machine-returning call, or an arithmetic/bitwise op tree where
# every leaf is a known int source. Var references are accepted only if the
# referenced var is already declared or tentatively promoted with a
# machine-int type.
-> int_shaped_node?(node, declared_types, mod = nil)
  if node == nil
    return false
  if !is_ast_node?(node)
    return false
  t = ast_kind(node)
  case t
  when :int
    # A beyond-64-bit literal (classified :dec_big / :hex_big at parse time)
    # cannot live in a raw machine slot — admitting it makes the enclosing tree
    # a machine-int candidate and the stored value wraps. `format` is an
    # eager field; reading the sparse raw/value fields here instead would
    # materialize packed nodes and break stage identity.
    return !(node.format in (:dec_big :hex_big))
  when :char
    return true
  when :var
    vt = declared_types[node.name]
    return is_machine_int_type(vt) || vt in (:i32 :u32 :i16 :u16 :i8 :u8 :i4 :u4)
  # `$value` is the receiver's raw NaN-boxed word — always a machine int in
  # compiled method bodies. Other gvars hold boxed WValues and stay non-int.
  when :gvar
    return node.name == "$value"
  when :view_field_var
    # Only scalar machine fields of a proven raw layout. A w64/object
    # already holds a WValue. A pointer or an inline array is not an int.
    if mod == nil || mod[:view_raw_classes] == nil || node.receiver == nil || node.field == "value"
      return false
    recv = infer_type(node.receiver, declared_types, mod[:fn_return_types], lowering_infer_maps)
    if recv == nil || mod[:view_raw_classes][recv.to_s()] != true
      return false
    layout = mod[:view_layouts][recv.to_s()]
    if layout == nil || layout[node.field] == nil
      return false
    return layout[node.field][:type] in ("i64" "u64" "i32" "u32" "i16" "u16" "i8" "u8")
  when :unary_op
    return int_shaped_node?(node.operand, declared_types, mod)
  # `expr ## i64` / `## u64` names a machine-int representation for the whole
  # expression, so a chain containing it (`x ^ ((r >> s) & (255 ## u64))`) is
  # int-shaped whatever the inner literal or var would be on its own.  Without
  # this arm the ascription fell to the `else` branch, the enclosing assign
  # was classed non-int, and a u64 hash accumulator dropped to a boxed slot.
  when :type_ascription
    return assign_int_hint_type(node.type_hint) != nil
  when :call
    if resolved_raw_machine_call_return_type(node, mod, declared_types) != nil
      return true
    name = node.name
    if name == "wvalue_bits" && node.receiver == nil && node.args != nil && node.args.size() == 1
      return true
    if name == "ccall_nobox"
      # Exclude w_node_alloc / w_node_field_load: their return is a
      # WValue (W_PACKED_NODE / arbitrary slab slot), not a raw int.
      # Marking them int-shaped would trigger the raw_int_candidate
      # path during assignment, which then calls w_to_i64 on the
      # WValue and dies with "expected int, got packed". calls.w tags
      # these as :i64 so the binding stays as boxed-style storage.
      args_list = node.args
      if args_list != nil && args_list.size() >= 1 && ast_kind(args_list[0]) == :string
        fname = args_list[0].value
        if ccall_nobox_returns_wvalue?(fname)
          return false
      return true
    if name in ("stack_alloc" "raw_load_u8" "raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_u32" "raw_load_i32" "raw_load_u64" "raw_store_u8" "raw_store_u16" "raw_store_u32" "raw_store_u64" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64" "ptr_store_u16" "ptr_store_u32" "ptr_store_u64" "raw_memcpy" "raw_memmove" "raw_memset" "raw_memcmp" "raw_malloc" "raw_calloc" "raw_realloc" "raw_free" "raw_atomic_load_u32" "raw_atomic_store_u32" "raw_atomic_load_u64" "raw_atomic_store_u64" "raw_atomic_cas_u64" "raw_atomic_fetch_add_u64" "raw_f64_to_bits" "raw_f32_to_bits" "bswap16" "bswap32" "bswap64") && node.receiver == nil
      return true
    # popcount/cttz/array_load_u64/array_store_u64/prefetch return raw i64
    # (calls.w); a local bound to one stays in a raw slot.
    if name in ("popcount" "cttz" "clz" "clz32" "ctz" "ctz32" "popcount32" "array_load_u64" "array_store_u64" "prefetch") && node.receiver == nil
      return true
    # mulhi(a,b) returns a raw u64 (high half of a 64x64 product). Mark it
    # int-shaped so a loop-reassigned local `phi = mulhi(...)` stays unboxed and
    # composes with u64 carry chains (the SSA/multi-word pointwise multiply).
    if name == "mulhi" && node.receiver == nil && node.args != nil && node.args.size() == 2
      return true
    if name in ("addcarry" "subborrow") && node.receiver == nil && node.args != nil && node.args.size() == 2
      return true
    if name == "to_i" && node.args != nil && node.args.size() == 0
      ret_types = mod == nil ? nil : mod[:fn_return_types]
      return machine_to_i_receiver?(infer_type(node.receiver, declared_types, ret_types || {}))
    if name in ("\[]" "[]") && node.receiver != nil && node.args != nil && node.args.size() == 1
      recv = node.receiver
      if ast_kind(recv) == :var && is_typed_array_type?(declared_types[recv.name])
        return int_shaped_node?(node.args[0], declared_types, mod)
    # `n = a.size` on a typed array is a raw machine int (infer_type's size
    # rule), so a manual `while i < n` loop compares raw instead of boxing n.
    if name in ("size" "length") && node.receiver != nil && is_ast_node?(node.receiver) && ast_kind(node.receiver) == :var && (node.args == nil || node.args.size() == 0) && node.block == nil
      if is_typed_array_type?(declared_types[node.receiver.name])
        return true
  when :binary_op
    op = node.op
    if op == :LSHIFT
      if node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int
        if node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int
          lv = node.left.value
          rv = node.right.value
          if lv >= 0 && lv <= 140737488355327 && rv >= 0 && rv <= 46 && lv <= (140737488355327 >> rv)
            return true
          return false
        # `1 << n` in typed code: a machine-int amount makes it a machine
        # shift (infer_type's LSHIFT arm), so the local stays raw.
        if mod != nil && mod[:promote_typed_context] == true && lowering_infer_maps[:typed_def] == true && node.left.format != :dec_big
          return int_shaped_node?(node.right, declared_types, mod)
        return false
      if node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int
        rv_lim = node.right.value
        lhs_ascribed_128 = node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :type_ascription && assign_int_hint_type(node.left.type_hint) == :i128
        max_sh = lhs_ascribed_128 ? 127 : ((mod != nil && mod[:promote_typed_context] == true) ? 127 : 46)
        if rv_lim < 0 || rv_lim > max_sh
          return false
      lhs_ascribed_int = node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :type_ascription && assign_int_hint_type(node.left.type_hint) != nil
      if lhs_ascribed_int || (mod != nil && mod[:promote_typed_context] == true)
        return int_shaped_node?(node.left, declared_types, mod) && int_shaped_node?(node.right, declared_types, mod)
      return false
    if op in (:PLUS :MINUS :STAR :SLASH :PERCENT :AMPERSAND :PIPE :CARET :RSHIFT)
      return int_shaped_node?(node.left, declared_types, mod) && int_shaped_node?(node.right, declared_types, mod)
  # `c ? a : b` (an if/else with single-expression arms) is one of its arms,
  # so `x = c ? lo[i] : hi[i]` promotes exactly like the statement form
  # `if c / x = lo[i] / else / x = hi[i]` (infer_type's :if arm types it).
  when :if
    then_body = node.then_body
    else_body = node.else_body
    elsifs = node.elsif_clauses
    if (elsifs == nil || elsifs.size() == 0) && then_body != nil && then_body.size() == 1 && else_body != nil && else_body.size() == 1
      return int_shaped_node?(then_body[0], declared_types, mod) && int_shaped_node?(else_body[0], declared_types, mod)
    return false
  else
    false

# `## i64`-style inline hints arrive here as raw strings on assign nodes —
# this analysis runs before lowering normalizes them. Decode the machine-int
# spellings; anything else (floats, big, typed arrays) is not an int hint.
-> assign_int_hint_type(hint)
  if hint == nil
    return nil
  if hint in ("i128" "u128")
    return :i128
  if hint in ("i64" "u64" "w64" "i32" "u32" "i16" "u16" "i8" "u8" "i4" "u4" "char")
    return :i64
  nil

-> collect_raw_candidate_names_list(nodes, names, hints, declared_types)
  if nodes == nil
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    collect_raw_candidate_names_node(nodes[i], names, hints, declared_types)
    i += 1

-> collect_raw_candidate_names_node(node, names, hints, declared_types)
  if node == nil
    return nil
  if !is_ast_node?(node)
    return nil
  t = ast_kind(node)
  if t in (:fastmath_block :strictmath_block :overflow_block)
    collect_raw_candidate_names_list(node[:body], names, hints, declared_types)
    return nil


  case t
  when :assign, :compound_assign
    target = node.target
    if target != nil && ast_kind(target) == :var
      vname = target.name
      # A `x = <expr> ## i64` hint types the slot authoritatively at its
      # assignment, exactly like a declared type. Recording it here lets the
      # promotion fixed point see hinted vars as machine ints, so unhinted
      # temps assigned FROM them (`t = b` / `r = a % b`) still promote
      # instead of paying a boxed w_int/w_to_i64 round-trip per loop pass.
      if t == :assign && assign_int_hint_type(node.type_hint) != nil
        hints[vname] = true
      if declared_types[vname] == nil
        names[vname] = true
    if node.value != nil
      collect_raw_candidate_names_node(node.value, names, hints, declared_types)
    return nil

  when :if
    collect_raw_candidate_names_node(node.condition, names, hints, declared_types)
    collect_raw_candidate_names_list(node.then_body, names, hints, declared_types)
    collect_raw_candidate_names_list(node.else_body, names, hints, declared_types)
    elsifs = node.elsif_clauses
    if elsifs != nil
      n_elsifs = elsifs.size()
      j = 0
      while j < n_elsifs
        clause = elsifs[j]
        if clause != nil && type(clause) == "Array" && clause.size() >= 2
          collect_raw_candidate_names_node(clause[0], names, hints, declared_types)
          collect_raw_candidate_names_list(clause[1], names, hints, declared_types)
        j += 1
    return nil

  when :while
    collect_raw_candidate_names_node(node.condition, names, hints, declared_types)
    collect_raw_candidate_names_list(node.body, names, hints, declared_types)
    return nil

  when :with
    collect_raw_candidate_names_list(node.body, names, hints, declared_types)
    return nil

  when :case
    whens = node.whens
    if whens != nil
      n_whens = whens.size()
      j = 0
      while j < n_whens
        w = whens[j]
        if w != nil
          w_conds = w.conditions
          if w_conds != nil
            n_w_conds = w_conds.size()
            k = 0
            while k < n_w_conds
              collect_raw_candidate_names_node(w_conds[k], names, hints, declared_types)
              k += 1
          collect_raw_candidate_names_list(w.body, names, hints, declared_types)
        j += 1
    collect_raw_candidate_names_list(node.else_body, names, hints, declared_types)
    return nil

  when :case_value
    collect_raw_candidate_names_node(node.subject, names, hints, declared_types)
    arms = node.arms
    if arms != nil
      n_arms = arms.size()
      j = 0
      while j < n_arms
        arm = arms[j]
        if arm != nil
          collect_raw_candidate_names_node(arm.pattern, names, hints, declared_types)
          collect_raw_candidate_names_node(arm.guard, names, hints, declared_types)
          collect_raw_candidate_names_list(arm.body, names, hints, declared_types)
        j += 1
    collect_raw_candidate_names_list(node.else_body, names, hints, declared_types)
    return nil

  when :binary_op
    collect_raw_candidate_names_node(node.left, names, hints, declared_types)
    collect_raw_candidate_names_node(node.right, names, hints, declared_types)
    return nil

  when :unary_op, :not
    collect_raw_candidate_names_node(node.operand, names, hints, declared_types)
    return nil

  when :and, :or
    collect_raw_candidate_names_node(node.left, names, hints, declared_types)
    collect_raw_candidate_names_node(node.right, names, hints, declared_types)
    return nil

  when :call
    collect_raw_candidate_names_node(node.receiver, names, hints, declared_types)
    nargs = node.args
    if nargs != nil
      n_nargs = nargs.size()
      i = 0
      while i < n_nargs
        collect_raw_candidate_names_node(nargs[i], names, hints, declared_types)
        i += 1
    if node.block != nil
      collect_raw_candidate_names_node(node.block, names, hints, declared_types)
    return nil

  else
    nil

-> visit_promote_list(nodes, records, declared_types, mod = nil)
  if nodes == nil
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    visit_promote_node(nodes[i], records, declared_types, mod)
    i += 1

# A `recv.each { … }` (and find/detect/all?/any?/none?) whose receiver is a range,
# an int (`n.each` → `0...n`), or an array/typed-array is lowered as a frame-local
# INLINED loop — no closure allocation, the block body runs in the enclosing
# scope. So an int accumulator mutated inside is safe to raw-promote, exactly like
# a `while` body — unlike a genuine closure (a stored/passed block, or map/reduce's
# closure-arg form), whose captured slots must stay boxed. This returns the block
# param's element type (so `acc += i` is int-shaped and promotes) for those
# provably-inlined int-yielding iterators, and nil otherwise (→ the caller
# bulk-escapes the block, unchanged). Float typed-arrays return :f64 and poly
# arrays return nil-element (param left untyped), so their accumulators stay boxed
# via int_shaped_node?'s machine-int-only rule — the fix can't corrupt them. The
# receiver-type gate mirrors the lowering's inline condition (method_call.w), so
# we never recurse into a real closure.
# Returns [inlined?, elem_type_or_nil].
-> inlined_iterator_elem_type(node, declared_types)
  if node.receiver == nil
    return [false, nil]
  # Scoped to `.each` on an integer RANGE (the `(0..n).each` / `n.each` counting
  # loop) — the provably-safe, primary case. Array `.each` is deliberately
  # EXCLUDED: its inline path owns per-iteration `## recycle` lexical scopes that
  # the old bulk-escape kept intact, and recursing there segfaulted the recycle
  # validation. Range `.each` has no such scope interaction, so int accumulators
  # promote cleanly. Only `each` (not find/all?/… — those had no measured need
  # and add control-flow surface) to keep the change minimal.
  if node.name != "each"
    return [false, nil]
  rk = ast_kind(node.receiver)
  # range literal, int literal, or integer-like var (`n.each` → `(0...n).each`)
  if rk == :range || rk == :int
    return [true, :i64]
  if rk == :var && is_integer_like_type(declared_types[node.receiver.name])
    return [true, :i64]
  [false, nil]

# The block param name (explicit `-> (x)` first param), or nil.
-> iterator_block_param_name(block)
  if block == nil
    return nil
  params = block.params
  if params == nil || params.size() == 0
    return nil
  p = params[0]
  if is_ast_node?(p) && p.name != nil
    return p.name
  if type(p) == "String"
    return p
  nil

-> visit_promote_node(node, records, declared_types, mod = nil)
  if node == nil
    return nil
  if !is_ast_node?(node)
    return nil
  t = ast_kind(node)
  if t in (:fastmath_block :strictmath_block :overflow_block)
    visit_promote_list(node[:body], records, declared_types, mod)
    return nil


  case t
  when :assign, :compound_assign
    target = node.target
    value = node.value
    if target != nil && ast_kind(target) == :var
      vname = target.name
      # Track View.at(ptr) in this round's scratch type map. The ordinary
      # candidate seed is i64 until the first round eliminates the view
      # itself. Never let a reassignment establish a layout across a join.
      if t == :assign && value != nil && ast_kind(value) == :call && value.name == "at" && node.type_hint == nil && promote_scan_state[:writes] != nil && promote_scan_state[:writes][vname] == 1
        if value.receiver != nil && ast_kind(value.receiver) in (:class_ref :var) && value.block == nil && value.args.size() == 1 && mod[:view_raw_classes][value.receiver.name] == true
          declared_types[vname] = normalize_type_symbol(value.receiver.name)
      rec = ensure_promote_record(records, vname)
      if int_shaped_node?(value, declared_types, mod)
        rec[:has_int_assign] = true
      else
        rec[:has_other_assign] = true
    # Always walk the value with the contextual visitor — never bulk-escape.
    # The visitor's internal handlers (string interp, non-index calls, etc.)
    # mark only the truly escaping leaves, so a non-int-shaped RHS like
    # `sum + foo()` flags `foo()` args without dragging unrelated `sum` reads
    # along with it.
    visit_promote_node(value, records, declared_types, mod)
    return nil

  when :string_interp
    parts = node.parts
    if parts != nil
      n_parts = parts.size()
      i = 0
      while i < n_parts
        mark_subtree_escape(parts[i], records)
        i += 1
    return nil

  when :call
    name = node.name
    is_index_call = name in ("\[]" "\[]=")
    # mulhi(a,b) is a pure machine-int value intrinsic — it consumes its args as
    # raw u64 (no WValue boundary), exactly like an array index. So its args do
    # NOT escape: visit them as values so an inner index var (`mulhi(a[i],b[j])`)
    # still promotes. Without this, mulhi's args were bulk-escaped, un-promoting
    # the loop counter and collapsing the whole multi-word cascade.
    # ccall_nobox / ccall_rawargs forward their (non-string) arguments as raw
    # machine ints straight to the C function — no WValue boundary — so a
    # raw-int-candidate local passed as such an arg does NOT escape. Without
    # this, `data_ptr = ccall_nobox("w_array_data_ptr", lc)` then
    # `ccall_nobox("...", data_ptr, …)` un-promoted data_ptr/pos, boxing them
    # (w_int + corrupted nanbox of a raw pointer) and routing the packed-int
    # bit math through w_bit_or / w_bit_shl instead of native or/shl.
    is_raw_ccall = name in ("ccall_nobox" "ccall_rawargs" "wvalue_from_bits") && node.receiver == nil
    # raw_load_u8/u32/u64(ptr, idx) and raw_store_u8(ptr, idx, value) consume
    # every operand as raw machine ints
    # (inline pointer loads — no WValue boundary), so an int-candidate local
    # used as the pointer or index does NOT escape. Without this, a parser's
    # `data`/`pos` locals un-promoted to boxed, then ensure_raw_machine_int
    # ran w_to_i64 on a raw pointer and died ("expected int, got object").
    is_raw_load = name in ("stack_alloc" "raw_load_u8" "raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_u32" "raw_load_i32" "raw_load_u64" "raw_load_f32" "raw_load_f64" "raw_store_u8" "raw_store_u16" "raw_store_u32" "raw_store_u64" "raw_store_f32" "raw_store_f64" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64" "ptr_store_u16" "ptr_store_u32" "ptr_store_u64" "raw_memcpy" "raw_memmove" "raw_memset" "raw_memcmp" "raw_malloc" "raw_calloc" "raw_realloc" "raw_free" "raw_atomic_load_u32" "raw_atomic_store_u32" "raw_atomic_load_u64" "raw_atomic_store_u64" "raw_atomic_cas_u64" "raw_atomic_fetch_add_u64" "raw_bits_to_f64" "raw_bits_to_f32" "raw_f64_to_bits" "raw_f32_to_bits" "bswap16" "bswap32" "bswap64" "popcount" "cttz" "clz" "clz32" "ctz" "ctz32" "popcount32" "array_load_u64" "array_store_u64" "prefetch") && node.receiver == nil
    args_are_values = is_index_call || is_raw_ccall || is_raw_load || ((name == "mulhi" || name == "addcarry" || name == "subborrow") && node.receiver == nil && node.args != nil && node.args.size() == 2)
    # Receiver of any method call needs WValue at the dispatch boundary,
    # except for methods lowered directly on raw integers. BigInt#to_i
    # returns the receiver itself. Reboxing a promoted receiver on each
    # read would allocate a different object at every use.
    is_raw_recv_method = node.receiver != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && name in ("zero?" "nonzero?" "one?" "even?" "odd?" "positive?" "negative?" "sqrt")
    if node.receiver != nil
      if is_raw_recv_method
        visit_promote_node(node.receiver, records, declared_types, mod)
      else
        mark_subtree_escape(node.receiver, records)
    # Argument position is a VALUE use, not a storage escape: a raw-int
    # slot passed as an argument is boxed at the call site
    # (ensure_i64_value → checked w_int, which promotes >i48 to BigInt),
    # exactly like a `## i64`-hinted var passed to a call. Passing an
    # accumulator to a function therefore must not force its slot to
    # stay boxed — that conservatism kept `total = total + i; << total`
    # loops paying a per-iteration w_int box. Real storage escapes
    # remain: block/closure literals appearing in argument position hit
    # visit_promote_node's else branch and bulk-escape (closures capture
    # environment slots, which raw stack slots are invisible to), and
    # the explicit node.block below stays a hard escape.
    #
    # EXCEPTION — plain `ccall`: its lowering forwards raw-typed args RAW
    # (no box at the call site; both directions of that ABI are
    # load-bearing, see calls.w). The "boxed at the call site"
    # justification above therefore does not hold, and a promoted local
    # crossing a plain-ccall boundary would arrive as raw bits where the
    # C function expects a WValue. Restore the documented contract
    # (calls.w: "analysis.w deliberately keeps ccall out of its
    # raw-intrinsic exemption list"): plain-ccall args ESCAPE, so untyped
    # candidates stay boxed. Declared `## i64` locals are not promotion
    # candidates and keep the raw path (`ccall("w_int", n)` idiom).
    is_plain_ccall = name == "ccall" && node.receiver == nil
    nargs = node.args
    if nargs != nil
      n_nargs = nargs.size()
      i = 0
      while i < n_nargs
        arg_i = nargs[i]
        if is_plain_ccall
          mark_subtree_escape(arg_i, records)
        else
          visit_promote_node(arg_i, records, declared_types, mod)
        i += 1
    if node.block != nil
      inl = inlined_iterator_elem_type(node, declared_types)
      if inl[0] == true
        # Provably-inlined loop iterator: recurse into the block body (like a
        # `while` body) instead of bulk-escaping, so int accumulators promote.
        # Type the block param to the element type only when it is provably
        # integer — a nil or float element leaves the param untyped/float, and
        # int_shaped_node?'s machine-int-only rule then keeps the accumulator
        # boxed. Real escapes INSIDE the block (return, escaping call arg, a
        # nested closure) are still caught by visit_promote_list's contextual
        # walk. Param typing is applied to `declared_types` and restored after
        # (it is a loop-local element binding, not an outer fact).
        pname = iterator_block_param_name(node.block)
        elem_t = inl[1]
        had_key = false
        old_val = nil
        if pname != nil && elem_t != nil
          had_key = declared_types.has_key?(pname)
          old_val = declared_types[pname]
          declared_types[pname] = elem_t
        visit_promote_list(node.block.body, records, declared_types, mod)
        if pname != nil && elem_t != nil
          if had_key
            declared_types[pname] = old_val
          else
            declared_types.delete(pname)
      else
        mark_subtree_escape(node.block, records)
    return nil

  when :return, :recase
    if node.value != nil && !(t == :return && mod != nil && mod[:promote_raw_return] == true)
      mark_subtree_escape(node.value, records)
    return nil

  # `<< x` / `<- x` / `<! x` are value uses: the printed/raised value is
  # boxed at the emit site, so printing an accumulator must not force
  # its slot to stay boxed. :puts carries a LIST of value nodes
  # (`<< a, b, c`); :print and :raise carry one.
  when :puts
    vals = node.value
    if vals != nil
      n_vals = vals.size()
      j = 0
      while j < n_vals
        visit_promote_node(vals[j], records, declared_types, mod)
        j += 1
    return nil

  when :print, :raise
    if node.value != nil
      visit_promote_node(node.value, records, declared_types, mod)
    return nil

  when :if
    visit_promote_node(node.condition, records, declared_types, mod)
    visit_promote_list(node.then_body, records, declared_types, mod)
    visit_promote_list(node.else_body, records, declared_types, mod)
    elsifs = node.elsif_clauses
    if elsifs != nil
      n_elsifs = elsifs.size()
      j = 0
      while j < n_elsifs
        clause = elsifs[j]
        if clause != nil && type(clause) == "Array" && clause.size() >= 2
          visit_promote_node(clause[0], records, declared_types, mod)
          visit_promote_list(clause[1], records, declared_types, mod)
        j += 1
    return nil

  when :while
    visit_promote_node(node.condition, records, declared_types, mod)
    visit_promote_list(node.body, records, declared_types, mod)
    return nil

  when :with
    wbindings = node.bindings
    saved_keys = []
    saved_had = []
    saved_vals = []
    if wbindings != nil
      n_wb = wbindings.size()
      wi = 0
      while wi < n_wb
        wb = wbindings[wi]
        if wb != nil
          wvar = wb[0]
          wcoll = wb[1]
          if wcoll != nil && is_ast_node?(wcoll) && ast_kind(wcoll) == :range
            visit_promote_node(wcoll.from, records, declared_types, mod)
            visit_promote_node(wcoll.to, records, declared_types, mod)
            if wvar != nil && is_ast_node?(wvar) && ast_kind(wvar) == :var && wvar.name != nil
              wname = wvar.name
              saved_keys.push(wname)
              saved_had.push(declared_types.has_key?(wname))
              saved_vals.push(declared_types[wname])
              declared_types[wname] = :i64
          else
            visit_promote_node(wcoll, records, declared_types, mod)
        wi += 1
    visit_promote_list(node.body, records, declared_types, mod)
    n_saved = saved_keys.size()
    si = n_saved - 1
    while si >= 0
      sk = saved_keys[si]
      if saved_had[si]
        declared_types[sk] = saved_vals[si]
      else
        declared_types.delete(sk)
      si -= 1
    return nil

  when :case
    whens = node.whens
    if whens != nil
      n_whens = whens.size()
      j = 0
      while j < n_whens
        w = whens[j]
        if w != nil
          w_conds = w.conditions
          if w_conds != nil
            n_w_conds = w_conds.size()
            k = 0
            while k < n_w_conds
              visit_promote_node(w_conds[k], records, declared_types, mod)
              k += 1
          visit_promote_list(w.body, records, declared_types, mod)
        j += 1
    visit_promote_list(node.else_body, records, declared_types, mod)
    return nil

  when :case_value
    if node.subject != nil
      visit_promote_node(node.subject, records, declared_types, mod)
    arms = node.arms
    if arms != nil
      n_arms = arms.size()
      j = 0
      while j < n_arms
        a = arms[j]
        if a != nil
          visit_promote_list(a.body, records, declared_types, mod)
        j += 1
    visit_promote_list(node.else_body, records, declared_types, mod)
    return nil

  when :binary_op
    visit_promote_node(node.left, records, declared_types, mod)
    visit_promote_node(node.right, records, declared_types, mod)
    return nil

  when :unary_op
    visit_promote_node(node.operand, records, declared_types, mod)
    return nil

  when :and, :or
    visit_promote_node(node.left, records, declared_types, mod)
    visit_promote_node(node.right, records, declared_types, mod)
    return nil

  when :not
    visit_promote_node(node.operand, records, declared_types, mod)
    return nil

  # `expr ## T` is a conversion boundary, not storage.  The ascribed value
  # is consumed by the enclosing context exactly like the bare expression
  # would be (a machine-int ascription hands over raw bits), so the vars
  # under it are value uses, not escapes.  Letting this fall into the
  # else-branch bulk escape un-promoted every local whose only "escape" was
  # an argument spelled `f(x ## u64)`: once the raw-typed assign arm began
  # honoring the candidate gate (typed-target assignment commit), such a
  # local became a boxed slot, and a 63-bit word boxes into a heap BigInt,
  # so `x & (x - 1)` bit walks paid a BigInt allocation per step.
  when :type_ascription
    visit_promote_node(node.expression, records, declared_types, mod)
    return nil

  # `T[n]` typed-array constructor: the size is consumed as a raw machine
  # int (lower_typed_array_new boxes-then-unboxes it at the site), so a
  # candidate used as the size does NOT escape. Without this, `n = 1000000;
  # a = i64[n]; while i < n` pinned `n` boxed and every loop-exit test paid
  # a w_int box + tagged compare — which also kept the loop unvectorizable.
  when :typed_array
    visit_promote_node(ast_get(node, :size), records, declared_types, mod)
    return nil

  # Safe leaves — known to never carry a var that flows to a non-int sink.
  when :int, :var, :symbol, :nil, :boolean, :float, :string
    return nil

  # Unknown / not-yet-modeled context. Conservative: any var inside this
  # subtree is treated as escaping. This keeps array/hash literals, ranges,
  # closures, exception handlers, etc. on the safe side until we add
  # explicit handlers for them.
  else
    mark_subtree_escape(node, records)
    nil

-> analyze_int_promotions(body, params, declared_types)
  promoted = {}
  iter = 0
  changed = true
  dkeys = declared_types.keys()
  n_dkeys = dkeys.size()
  n_body = body != nil ? body.size() : 0
  last_body_stmt = n_body > 0 ? body[n_body - 1] : nil
  # Iterative widening: each pass uses last pass's promotions as known
  # machine-int types. New candidates surface when an earlier-promoted
  # var's reference unblocks a downstream RHS. Capped at 10 iterations
  # to bound worst-case work.
  while changed && iter < 10
    changed = false
    iter += 1
    # Build the "known machine-int" view: declared types plus promotions.
    known = {}
    dki = 0
    while dki < n_dkeys
      dk = dkeys[dki]
      known[dk] = declared_types[dk]
      dki += 1
    pkeys = promoted.keys()
    n_pkeys = pkeys.size()
    ppi = 0
    while ppi < n_pkeys
      known[pkeys[ppi]] = :i64
      ppi += 1

    records = {}
    visit_promote_list(body, records, known)

    # The last value-producing statement in the body is the function's
    # implicit return. Treat it as escape (return slot expects WValue).
    if last_body_stmt != nil && is_ast_node?(last_body_stmt)
      lt = ast_kind(last_body_stmt)
      if lt in (:var :binary_op :unary_op :int :call)
        mark_subtree_escape(last_body_stmt, records)

    names = records.keys()
    n_names = names.size()
    i = 0
    while i < n_names
      name = names[i]
      rec = records[name]
      if rec[:has_int_assign] == true && rec[:has_other_assign] != true && rec[:has_escape] != true && declared_types[name] == nil && promoted[name] != true
        promoted[name] = true
        changed = true
      i += 1
  promoted

-> raw_int_candidate_map(body, declared_types, mod = nil, raw_return = false, is_toplevel = false, writes = nil)
  candidates = {}
  hinted = {}
  collect_raw_candidate_names_list(body, candidates, hinted, declared_types)

  # Most scopes have no untyped local assignment at all.  The collection
  # walk deliberately stops at nested definitions, but visit_promote_list's
  # conservative fallback walks through them; returning here avoids a second
  # full AST traversal (and, for class/main scopes, all nested method bodies)
  # when there is nothing the promotion pass could retain.
  candidate_names = candidates.keys()
  if candidate_names.size() == 0
    return candidates

  # declared_types is immutable during this analysis.  Reuse its key list
  # across fixed-point rounds instead of materializing it every time.
  declared_names = declared_types.keys()
  n_declared_names = declared_names.size()
  hinted_names = hinted.keys()
  n_hinted_names = hinted_names.size()
  def_filter = candidates
  if is_toplevel && mod != nil && mod[:extern_var_refs] != nil
    ext = mod[:extern_var_refs]
    def_filter = {}
    ei = 0
    while ei < candidate_names.size()
      cn = candidate_names[ei]
      if ext[cn] == true
        def_filter[cn] = true
      ei += 1
  first_round = true
  loop
    known = {}
    dki = 0
    while dki < n_declared_names
      dn = declared_names[dki]
      known[dn] = declared_types[dn]
      dki += 1
    # `## i64`-hinted assigns are authoritative machine-int facts, like
    # declared types — they persist across rounds rather than competing as
    # candidates.
    hki = 0
    while hki < n_hinted_names
      known[hinted_names[hki]] = :i64
      hki += 1
    n_cand_names = candidate_names.size()
    cki = 0
    while cki < n_cand_names
      known[candidate_names[cki]] = :i64
      cki += 1

    records = {}
    # raw_return: the enclosing fn has the raw-i64 ABI, so `return x` hands x
    # back as a machine int — no WValue boundary, no escape. Carried on mod
    # for the duration of this walk (lowering is single-threaded).
    has_typed_ctx = raw_return || n_declared_names > 0 || n_hinted_names > 0
    if mod != nil && raw_return
      mod[:promote_raw_return] = true
    if mod != nil && has_typed_ctx
      mod[:promote_typed_context] = true
    if mod != nil && mod[:view_raw_classes] != nil
      promote_scan_state[:writes] = writes
    promote_scan_state[:filter] = candidates
    promote_scan_state[:def_filter] = def_filter
    promote_scan_state[:skip_defs] = !first_round
    visit_promote_list(body, records, known, mod)
    promote_scan_state[:writes] = nil
    promote_scan_state[:filter] = nil
    promote_scan_state[:def_filter] = nil
    promote_scan_state[:skip_defs] = false
    first_round = false
    if mod != nil && raw_return
      mod[:promote_raw_return] = nil
    if mod != nil && has_typed_ctx
      mod[:promote_typed_context] = nil
    next_candidates = {}
    kept = 0
    i = 0
    while i < n_cand_names
      name = candidate_names[i]
      rec = records[name]
      # Mirror analyze_int_promotions's filter: a var that escapes (passed to
      # a call, mutated inside a block, returned) crosses a WValue boundary,
      # so it must stay boxed — never a raw-machine-int slot. The `has_escape`
      # clause is load-bearing for float accumulators captured by a closure
      # (e.g. `dot/1 0` → `components.each_with_index -> acc += …`): without it
      # the accumulator promotes to raw :i64 and the float `+=` dies in
      # w_to_i64. (This only became effective once mark_subtree_escape was
      # fixed to walk slab nodes; see the gate there.)
      if rec != nil && rec[:has_int_assign] == true && rec[:has_other_assign] != true && rec[:has_escape] != true && declared_types[name] == nil
        next_candidates[name] = true
        kept += 1
      i += 1

    # next_candidates is constructed exclusively from candidate_names, so it
    # is always a subset.  Equal cardinality therefore proves the fixed point;
    # an empty subset is terminal too.  This replaces two key-list allocations
    # and two membership scans per round, and avoids rescanning the body after
    # the last candidate is removed.
    if kept == 0 || kept == n_cand_names
      return next_candidates
    candidates = next_candidates
    candidate_names = candidates.keys()

-> find_reassigned_params(body, param_names, assign_counts = nil)
  if body == nil || param_names == nil || param_names.size() == 0
    return []
  n_param_names = param_names.size()
  if assign_counts != nil
    any_assigned = false
    i = 0
    while i < n_param_names
      if assign_counts[param_names[i]] != nil
        any_assigned = true
        break
      i += 1
    if !any_assigned
      return []
  assigned = {}
  scan_assigns_for_params(body, assigned)
  result = []
  i = 0
  while i < n_param_names
    pname = param_names[i]
    if assigned[pname] == true
      result.push(pname)
    i += 1
  result

-> scan_assigns_for_params(nodes, assigned)
  if nodes == nil
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    node = nodes[i]
    if node == nil
      i += 1
      next
    t = ast_kind(node)
    if t in (:on_guard :fastmath_block :strictmath_block :overflow_block)
      scan_assigns_for_params(node[:body], assigned)
      i += 1
      next
    case t
    when :assign, :compound_assign
      ntarget = node.target
      if ast_kind(ntarget) == :var
        assigned[ntarget.name] = true
    when :multi_assign
      mtargets = multi_assign_leaf_targets(node)
      if mtargets != nil
        mi = 0
        while mi < mtargets.size()
          mt = mtargets[mi]
          if mt != nil && is_ast_node?(mt) && ast_kind(mt) == :var
            assigned[mt.name] = true
          mi += 1
    when :begin
      if node.rescue_var != nil
        assigned[node.rescue_var] = true
      scan_assigns_for_params(node.body, assigned)
      scan_assigns_for_params(node.rescue_body, assigned)
      scan_assigns_for_params(node.ensure_body, assigned)
    when :call
      if node.block != nil && is_ast_node?(node.block)
        scan_assigns_for_params(node.block.body, assigned)
    when :if
      scan_assigns_for_params(node.then_body, assigned)
      scan_assigns_for_params(node.else_body, assigned)
      elsifs = node.elsif_clauses
      if elsifs != nil
        n_elsifs = elsifs.size()
        j = 0
        while j < n_elsifs
          scan_assigns_for_params(elsifs[j][1], assigned)
          j += 1
    when :while
      scan_assigns_for_params(node.body, assigned)
    when :with, :parallel_with
      wbindings = node.bindings
      if wbindings != nil
        n_wb = wbindings.size()
        wi = 0
        while wi < n_wb
          wb = wbindings[wi]
          if wb != nil && wb[0] != nil && is_ast_node?(wb[0]) && ast_kind(wb[0]) == :var && wb[0].name != nil
            assigned[wb[0].name] = true
          wi += 1
      scan_assigns_for_params(node.body, assigned)
    when :case
      clauses = node.clauses
      if clauses != nil
        n_clauses = clauses.size()
        j = 0
        while j < n_clauses
          scan_assigns_for_params(clauses[j].body, assigned)
          j += 1
      scan_assigns_for_params(node.else_body, assigned)
    when :case_value
      arms = node.arms
      if arms != nil
        n_arms = arms.size()
        j = 0
        while j < n_arms
          scan_assigns_for_params(arms[j].body, assigned)
          j += 1
      scan_assigns_for_params(node.else_body, assigned)
    i += 1

# Round-5 (2026-07-22): params whose body carries a machine-int annotated
# reassign (`p = … ## u64`) get materialized as RAW machine entry slots in
# definitions.w — the same representation a local gets from an annotated
# first assignment. That gives full-width raw reads, native 2^64 wrap on
# UNANNOTATED arithmetic reassigns in the same chain (previously those
# promoted through the boxed :bigint path while identical local chains
# wrapped), and no mid-branch retype. Returns pname → :i64/:u64, first
# hint wins. Positions this walker doesn't reach (or captured params,
# filtered by the caller) simply stay boxed — the correct-but-promoting
# round-4 behavior — so misses degrade gracefully, never miscompile.
-> find_param_machine_hints(body, param_names)
  if body == nil || param_names == nil || param_names.size() == 0
    return {}
  names = {}
  n_param_names = param_names.size()
  i = 0
  while i < n_param_names
    names[param_names[i]] = true
    i += 1
  hints = {}
  scan_param_machine_hints(body, names, hints)
  hints

-> scan_param_machine_hints(nodes, names, hints)
  if nodes == nil
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    node = nodes[i]
    if node == nil
      i += 1
      next
    t = ast_kind(node)
    if t in (:on_guard :fastmath_block :strictmath_block :overflow_block)
      scan_param_machine_hints(node[:body], names, hints)
      i += 1
      next
    case t
    when :assign
      ntarget = node.target
      nhint = node.type_hint
      if ast_kind(ntarget) == :var && nhint != nil
        ntarget_name = ntarget.name
        if names[ntarget_name] == true && nhint in ("i64" "u64") && hints[ntarget_name] == nil
          hints[ntarget_name] = nhint.to_sym()
    when :if
      scan_param_machine_hints(node.then_body, names, hints)
      scan_param_machine_hints(node.else_body, names, hints)
      elsifs = node.elsif_clauses
      if elsifs != nil
        n_elsifs = elsifs.size()
        j = 0
        while j < n_elsifs
          scan_param_machine_hints(elsifs[j][1], names, hints)
          j += 1
    when :while, :with, :parallel_with
      scan_param_machine_hints(node.body, names, hints)
    when :begin
      scan_param_machine_hints(node.body, names, hints)
      scan_param_machine_hints(node.rescue_body, names, hints)
      scan_param_machine_hints(node.ensure_body, names, hints)
    when :case
      clauses = node.clauses
      if clauses != nil
        n_clauses = clauses.size()
        j = 0
        while j < n_clauses
          scan_param_machine_hints(clauses[j].body, names, hints)
          j += 1
      scan_param_machine_hints(node.else_body, names, hints)
    when :case_value
      arms = node.arms
      if arms != nil
        n_arms = arms.size()
        j = 0
        while j < n_arms
          scan_param_machine_hints(arms[j].body, names, hints)
          j += 1
      scan_param_machine_hints(node.else_body, names, hints)
    i += 1

# ── Escaping-closure detection (iterator-inline gate) ─────────────────
# True when the subtree creates a closure that can OUTLIVE the enclosing
# frame: a `go` body, a bare `-> (…)` lambda in expression position
# (assignment RHS, argument, element, tail), or a Thread.new trailing
# block. Iterator-inline paths (array.each inline, range.each with-loop,
# monomorphize yield-substitution) must not inline a block whose body
# creates such a closure: inlining collapses the per-invocation block
# param into ONE enclosing-frame slot, so every escaping closure would
# alias the last iteration's value instead of its own.
#
# Ordinary trailing blocks of calls are NOT flagged (they run within the
# call and per-invocation frames keep captures fresh), but their bodies
# are still walked — a `go` nested inside an inner `.each` still poisons
# the outer inline.
-> spawns_escaping_closure?(node)
  if node == nil || !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k == :go
    return true
  if k == :block
    return true
  if k == :call
    blk = ast_get(node, :block)
    if blk != nil && is_ast_node?(blk)
      recv = ast_get(node, :receiver)
      # Thread.new's trailing block escapes to an OS thread.
      if ast_get(node, :name) == "new" && recv != nil && ast_kind(recv) in (:var :call :class_ref) && ast_get(recv, :name) == "Thread"
        return true
      if spawns_escaping_closure_in_body?(ast_get(blk, :body))
        return true
      if spawns_escaping_closure?(recv)
        return true
      args = ast_get(node, :args)
      if args != nil && type(args) == "Array"
        n_args = args.size()
        ai = 0
        while ai < n_args
          if spawns_escaping_closure?(args[ai])
            return true
          ai += 1
      return false
  kids = ast_children_nested(node)
  n_kids = kids.size()
  ki = 0
  while ki < n_kids
    if spawns_escaping_closure?(kids[ki])
      return true
    ki += 1
  false

-> spawns_escaping_closure_in_body?(body)
  if body == nil || type(body) != "Array"
    return false
  n_body = body.size()
  i = 0
  while i < n_body
    if spawns_escaping_closure?(body[i])
      return true
    i += 1
  false

# Convenience gate for a block literal: walks only its body.
-> block_spawns_escaping_closure?(blk)
  if blk == nil || !is_ast_node?(blk)
    return false
  spawns_escaping_closure_in_body?(ast_get(blk, :body))

# ── Call-site parameter type inference (Tier a, no-clone) ─────────────────
# Whole-program pre-pass: for every UNANNOTATED top-level function, collect
# the static type of each argument across ALL of its call sites. When a
# parameter is unanimously passed exactly one concrete whitelisted type
# (a typed array, or a float), populate_definition_var_types seeds
# child_var_types[param] with it — so the body's `p[i]` / float arithmetic
# lowers to raw loads / native fadd instead of boxed `[]` dispatch + w_add.
# No ABI change (a typed-array handle and a nanboxed float both pass as an
# i64 WValue either way), no body clone: the identical machinery the manual
# `(f64[] f64)` param-type-list annotation already drives.
#
# Sound by construction — it BAILS (leaves the param boxed, today's exact
# behavior) on any of:
#   * the fn is a class method / redefined / already annotated
#   * the fn NAME is used as a first-class value (closure/.call), or as a
#     symbol (send/reflection)
#   * a call site has mismatched arity or a trailing kwargs hash
#   * a param carries a default / keyword / splat / block
#   * any argument's static type is unknown at some call site
#   * the observed set is non-singleton, or the type is off-whitelist
# A variable passed as an argument has a type only if it has the same one after
# every assignment (pi_settled_types).
# Gated by env TUNGSTEN_PARAM_INFER (default on) so it can be bisected.
-> param_infer_enabled?
  env("TUNGSTEN_PARAM_INFER") != "0"

# Call-site observations are a whole-program optimization input, not an ABI
# declaration. Definitions parsed from the canonical prelude therefore form a
# hard boundary: user calls may consume their ABI facts but never rewrite them.
# Parser-attached source_path is stable across autoload flattening, unlike
# expression order (which is demand-driven).
-> definition_from_core?(node)
  if node == nil
    return false
  core_source_path?(ast_get(node, :source_path))

# Does the program replace one of the Integer methods the ownership pass's
# integer releases rely on (ownership.w, int_temp_releases)?  Those assume
# core semantics: an arithmetic result is fresh or a shared-marked operand,
# and the readers keep nothing.  A reopen that only adds new methods is fine.
# Same for the read-only container methods (runtime_types.w
# container_reader_method?): a fresh Array/String/Hash passed to one stays
# owned by the caller.
-> container_contract_reopened?(mod)
  asts = mod[:class_method_asts]
  if asts == nil
    return false
  keys = asts.keys()
  ki = 0
  while ki < keys.size()
    k = keys[ki]
    ki += 1
    dot = k.index(".")
    next if dot == nil
    cls = k.slice(0, dot)
    kind = nil
    kind = :array if cls == "Array"
    kind = :string if cls == "String"
    kind = :hash if cls == "Hash"
    next if kind == nil && !(cls in ("Enumerable" "Comparable"))
    sel = k.slice(dot + 1, k.size() - dot - 1)
    slash = sel.index("/")
    sel = sel.slice(0, slash) if slash != nil
    hit = false
    if kind != nil
      hit = container_reader_method?(kind, sel)
    else
      hit = container_reader_method?(:array, sel) || container_reader_method?(:string, sel) || container_reader_method?(:hash, sel)
    if hit && !definition_from_core?(asts[k]) && ast_get(asts[k], :overload_dispatcher) != true
      return true
  false

-> integer_contract_reopened?(mod)
  asts = mod[:class_method_asts]
  if asts == nil
    return false
  keys = asts.keys()
  ki = 0
  while ki < keys.size()
    k = keys[ki]
    ki += 1
    dot = k.index(".")
    next if dot == nil
    cls = k.slice(0, dot)
    next if !(cls in ("Integer" "Int" "BigInt" "Numeric" "Comparable"))
    sel = k.slice(dot + 1, k.size() - dot - 1)
    # BigInt.//1 is the one-argument division operator. Only the last
    # slash separates the selector from its arity.
    slash = sel.rindex("/")
    sel = sel.slice(0, slash) if slash != nil
    if sel in ("+" "-" "*" "/" "%" "**" "<<" ">>" "&" "|" "^" "~" "-@" "+@" "<=>" "==" "!=" "<" ">" "<=" ">=" "===" "eql?" "equal?" "coerce" "div" "mod" "modulo" "divmod" "quo" "pow" "to_int" "to_i") || int_temp_reader_method?(sel)
      if !definition_from_core?(asts[k]) && ast_get(asts[k], :overload_dispatcher) != true
        return true
  false

# Count writes to lexical locals across control flow and nested blocks, while
# stopping at nested method/type definitions (fresh scopes). LOCK_THE_DOORS
# may remove a receiver-class guard only when the constructor binding has one
# write in its complete scope AND straight_line_local_assignments proves that
# write is not conditional; the old speculative exact fact deliberately
# tolerated stale closure/control-flow facts because its runtime guard caught
# them.
-> count_local_assignments(node, counts)
  if node == nil
    return nil
  if type(node) == "Array"
    n_node = node.size()
    i = 0
    while i < n_node
      count_local_assignments(node[i], counts)
      i += 1
    return nil
  if !is_ast_node?(node)
    return nil
  kind = ast_kind(node)
  if kind in (:var :int :float :string :symbol :nil :nil_lit :bool :boolean :ivar :cvar :gvar :constant :class_ref :self :next :break :field_decl :view_decl :namespace_decl :ivars_decl :fn_def :method_def :class_def :module_def :trait_def :gpu_kernel_def)
    return nil
  if kind == :assign || kind == :compound_assign
    target = node.target
    if target != nil && is_ast_node?(target) && ast_kind(target) == :var
      tname = target.name
      old = counts[tname]
      if old == nil
        old = 0
      counts[tname] = old + 1
    count_local_assignments(node.value, counts)
    return nil
  if kind == :call
    count_local_assignments(node.receiver, counts)
    count_local_assignments(node.args, counts)
    count_local_assignments(node.block, counts)
    return nil
  if kind == :binary_op || kind == :and || kind == :or
    count_local_assignments(node.left, counts)
    count_local_assignments(node.right, counts)
    return nil
  if kind == :unary_op || kind == :not
    count_local_assignments(node.operand, counts)
    return nil
  if kind == :while
    count_local_assignments(node.condition, counts)
    count_local_assignments(node.body, counts)
    return nil
  if kind == :return || kind == :puts || kind == :print || kind == :raise
    count_local_assignments(node.value, counts)
    return nil
  if kind == :block
    count_local_assignments(node.body, counts)
    return nil
  if kind == :array
    count_local_assignments(node.elements, counts)
    return nil
  if kind == :multi_assign
    targets = multi_assign_leaf_targets(node)
    if targets != nil
      n_targets = targets.size()
      i = 0
      while i < n_targets
        target = targets[i]
        if target != nil && is_ast_node?(target) && ast_kind(target) == :var
          tname = target.name
          old = counts[tname]
          if old == nil
            old = 0
          counts[tname] = old + 1
        i += 1
    count_local_assignments(node.value, counts)
    return nil

  # These fields contain arrays-of-arrays; ast_children intentionally visits
  # only one array level, so recurse through their raw structure explicitly.
  if kind == :if
    count_local_assignments(node.condition, counts)
    count_local_assignments(node.then_body, counts)
    count_local_assignments(node.elsif_clauses, counts)
    count_local_assignments(node.else_body, counts)
    return nil
  if kind == :with || kind == :parallel_with
    wbindings = node.bindings
    if wbindings != nil
      n_wb = wbindings.size()
      wi = 0
      while wi < n_wb
        wb = wbindings[wi]
        if wb != nil && wb[0] != nil && is_ast_node?(wb[0]) && ast_kind(wb[0]) == :var && wb[0].name != nil
          wname = wb[0].name
          old = counts[wname]
          if old == nil
            old = 0
          counts[wname] = old + 1
          if ast_kind(wb[1]) != :range
            if counts[:with_elements] == nil
              counts[:with_elements] = {}
            counts[:with_elements][wname] = true
        wi += 1
    count_local_assignments(wbindings, counts)
    count_local_assignments(node.body, counts)
    return nil
  if kind == :hash_literal
    count_local_assignments(node.entries, counts)
    return nil

  kids = ast_children(node)
  n_kids = kids.size()
  i = 0
  while i < n_kids
    count_local_assignments(kids[i], counts)
    i += 1
  nil

# A single lexical write is not necessarily a dominating write: `if cond;
# x = C.new; end; x.m()` contains one assignment but can reach the call with x
# unset. Stable exact facts therefore admit only assignments that are direct
# members of the current function/block statement list. This deliberately
# leaves branch/loop joins guarded until WIRE has a real dataflow lattice.
-> straight_line_local_assignments(body)
  result = {}
  if body == nil || type(body) != "Array"
    return result
  n_body = body.size()
  i = 0
  while i < n_body
    node = body[i]
    if node != nil && is_ast_node?(node) && ast_kind(node) == :assign
      target = node.target
      if target != nil && is_ast_node?(target) && ast_kind(target) == :var
        result[target.name] = true
    i += 1
  result

-> local_assignment_counts(body, wfn = nil)
  counts = {}
  count_local_assignments(body, counts)
  # Keep the collection-binding names found by the same scope walk out
  # of the string-keyed write counts used for dataflow and alias analysis.
  if counts[:with_elements] != nil
    if wfn != nil
      wfn[:with_elements] = counts[:with_elements]
    counts.delete(:with_elements)
  counts

# Eligible seed type, or nil. Typed arrays pass through unchanged; floats
# normalize to :f64 to match the proven param-type-list annotation path.
-> param_infer_whitelist_type(t)
  if t == nil
    return nil
  if is_typed_array_type?(t)
    return t
  if t == :float || t == :f64
    return :f64
  nil

# Given the observed-type set (Hash type_sym→true) for one param, return the
# seed type iff the set is a whitelisted singleton, else nil.
-> param_infer_seed_type(obs_set)
  if obs_set == nil
    return nil
  ks = obs_set.keys()
  if ks.size() != 1
    return nil
  param_infer_whitelist_type(ks[0])

-> all_observed_params_int?(params, obs, child_var_types)
  if params == nil || obs == nil || params.size() == 0 || params.size() != obs.size()
    return false
  pidx = 0
  while pidx < params.size()
    p = params[pidx]
    if is_ast_node?(p) && (p.block_param == true || p.default != nil || p.keyword == true || p.splat == true)
      return false
    pname = param_runtime_name(p)
    if child_var_types[pname] != nil
      return false
    obs_set = obs[pidx]
    if obs_set == nil
      return false
    ks = obs_set.keys()
    if ks.size() == 0
      return false
    ki = 0
    while ki < ks.size()
      kt = ks[ki]
      if !(kt in (:int :i64 :raw_int :raw_i64))
        return false
      ki += 1
    pidx += 1
  true

-> non_expanding_int_expr?(expr, known_vars, guarded_nonzero_var, state = nil, allow_self_call = false)
  if expr == nil || !is_ast_node?(expr)
    return false
  k = ast_kind(expr)
  if k == :var
    return known_vars[expr.name] == true
  if k == :int
    return expr.value != nil && type(expr.value) == "Int"
  if k == :binary_op
    op = expr.op
    # A negative count shifts left, and the raw instruction takes the count
    # modulo 64, so only a literal count is known to shrink the value.
    if op == :RSHIFT
      count = expr.right
      if count == nil || !is_ast_node?(count) || ast_kind(count) != :int || type(count.value) != "Int" || count.value < 0 || count.value > 63
        return false
      return non_expanding_int_expr?(expr.left, known_vars, guarded_nonzero_var, state, false)
    if op in (:AMPERSAND :PIPE :CARET)
      return non_expanding_int_expr?(expr.left, known_vars, guarded_nonzero_var, state, false) && non_expanding_int_expr?(expr.right, known_vars, guarded_nonzero_var, state, false)
    if op == :PERCENT
      if !non_expanding_int_expr?(expr.left, known_vars, guarded_nonzero_var, state, false)
        return false
      r = expr.right
      if r == nil || !is_ast_node?(r)
        return false
      rk = ast_kind(r)
      if rk == :int
        return r.value != nil && type(r.value) == "Int" && r.value != 0
      if rk == :var
        return r.name != nil && r.name == guarded_nonzero_var && known_vars[r.name] == true
      return false
  if k == :call && allow_self_call && state != nil && state[:self_name] != nil
    if expr.receiver == nil && expr.block == nil && expr.name == state[:self_name]
      args = expr.args
      if args != nil && args.size() == state[:arity] && state[:self_calls] == 0
        state[:self_calls] = 1
        ai = 0
        while ai < args.size()
          if !non_expanding_int_expr?(args[ai], known_vars, guarded_nonzero_var, state, false)
            return false
          ai += 1
        return true
  if k == :if && allow_self_call
    if expr.elsif_clauses != nil && expr.elsif_clauses.size() > 0
      return false
    if expr.then_body == nil || expr.else_body == nil
      return false
    if !non_expanding_int_cmp?(expr.condition, known_vars, guarded_nonzero_var, state)
      return false
    then_gvar = if_then_nonzero_guard_var(expr.condition, known_vars)
    if then_gvar == nil
      then_gvar = guarded_nonzero_var
    else_gvar = if_else_nonzero_guard_var(expr.condition, known_vars)
    if else_gvar == nil
      else_gvar = guarded_nonzero_var
    return non_expanding_int_stmts?(expr.then_body, known_vars, then_gvar, true, state) && non_expanding_int_stmts?(expr.else_body, known_vars, else_gvar, true, state)
  false

-> non_expanding_int_cmp?(cond, known_vars, guarded_nonzero_var, state = nil)
  if cond == nil || !is_ast_node?(cond)
    return false
  ck = ast_kind(cond)
  if ck == :binary_op
    if !(cond.op in (:EQ :NEQ :LT :GT :LTE :GTE))
      return false
    return non_expanding_int_expr?(cond.left, known_vars, guarded_nonzero_var, state, false) && non_expanding_int_expr?(cond.right, known_vars, guarded_nonzero_var, state, false)
  if ck == :call && cond.receiver != nil && cond.block == nil && (cond.args == nil || cond.args.size() == 0)
    if cond.name in ("zero?" "nonzero?" "one?" "even?" "odd?" "positive?" "negative?")
      return non_expanding_int_expr?(cond.receiver, known_vars, guarded_nonzero_var, state, false)
  false

-> if_then_nonzero_guard_var(cond, known_vars)
  if cond == nil || !is_ast_node?(cond)
    return nil
  ck = ast_kind(cond)
  if ck == :binary_op
    if cond.op in (:NEQ :GT)
      l = cond.left
      r = cond.right
      if l != nil && is_ast_node?(l) && ast_kind(l) == :var && known_vars[l.name] == true
        if r != nil && is_ast_node?(r) && ast_kind(r) == :int && r.value == 0
          return l.name
      if cond.op == :NEQ && r != nil && is_ast_node?(r) && ast_kind(r) == :var && known_vars[r.name] == true
        if l != nil && is_ast_node?(l) && ast_kind(l) == :int && l.value == 0
          return r.name
    return nil
  if ck == :call && cond.receiver != nil && cond.block == nil && (cond.args == nil || cond.args.size() == 0)
    if cond.name in ("nonzero?" "positive?" "one?" "odd?")
      recv = cond.receiver
      if is_ast_node?(recv) && ast_kind(recv) == :var && known_vars[recv.name] == true
        return recv.name
  nil

-> if_else_nonzero_guard_var(cond, known_vars)
  if cond == nil || !is_ast_node?(cond)
    return nil
  ck = ast_kind(cond)
  if ck == :binary_op && cond.op == :EQ
    l = cond.left
    r = cond.right
    if l != nil && is_ast_node?(l) && ast_kind(l) == :var && known_vars[l.name] == true
      if r != nil && is_ast_node?(r) && ast_kind(r) == :int && r.value == 0
        return l.name
    if r != nil && is_ast_node?(r) && ast_kind(r) == :var && known_vars[r.name] == true
      if l != nil && is_ast_node?(l) && ast_kind(l) == :int && l.value == 0
        return r.name
    return nil
  if ck == :call && cond.receiver != nil && cond.block == nil && (cond.args == nil || cond.args.size() == 0)
    if cond.name == "zero?"
      recv = cond.receiver
      if is_ast_node?(recv) && ast_kind(recv) == :var && known_vars[recv.name] == true
        return recv.name
  nil

-> while_nonzero_guard_var(cond, known_vars)
  if_then_nonzero_guard_var(cond, known_vars)

-> stmts_end_with_return?(stmts)
  if stmts == nil || stmts.size() == 0
    return false
  last = stmts[stmts.size() - 1]
  last != nil && is_ast_node?(last) && ast_kind(last) == :return

-> non_expanding_int_stmts?(stmts, known_vars, guarded_nonzero_var, allow_tail_expr, state = nil)
  if stmts == nil || stmts.size() == 0
    return false
  gvar = guarded_nonzero_var
  n = stmts.size()
  i = 0
  while i < n
    st = stmts[i]
    if st == nil || !is_ast_node?(st)
      return false
    k = ast_kind(st)
    if k == :assign
      t = st.target
      if t == nil || !is_ast_node?(t) || ast_kind(t) != :var || t.name == nil
        return false
      if !non_expanding_int_expr?(st.value, known_vars, gvar, state, false)
        return false
      known_vars[t.name] = true
      if gvar != nil && t.name == gvar
        gvar = nil
    elsif k == :return
      if st.value == nil || !non_expanding_int_expr?(st.value, known_vars, gvar, state, true)
        return false
    elsif k == :while
      if !non_expanding_int_cmp?(st.condition, known_vars, gvar, state)
        return false
      wgvar = while_nonzero_guard_var(st.condition, known_vars)
      if !non_expanding_int_stmts?(st.body, known_vars, wgvar, false, state)
        return false
      gvar = nil
    elsif k == :if
      if st.elsif_clauses != nil && st.elsif_clauses.size() > 0
        return false
      if !non_expanding_int_cmp?(st.condition, known_vars, gvar, state)
        return false
      then_gvar = if_then_nonzero_guard_var(st.condition, known_vars)
      if then_gvar == nil
        then_gvar = gvar
      else_gvar = if_else_nonzero_guard_var(st.condition, known_vars)
      if else_gvar == nil
        else_gvar = gvar
      if !non_expanding_int_stmts?(st.then_body, known_vars, then_gvar, allow_tail_expr && i == n - 1, state)
        return false
      if st.else_body != nil && !non_expanding_int_stmts?(st.else_body, known_vars, else_gvar, allow_tail_expr && i == n - 1, state)
        return false
      if st.else_body == nil && stmts_end_with_return?(st.then_body)
        gvar = else_gvar
      else
        gvar = nil
    elsif allow_tail_expr && i == n - 1
      if !non_expanding_int_expr?(st, known_vars, gvar, state, true)
        return false
    else
      return false
    i += 1
  true

-> body_is_non_expanding_int?(body, params, self_name = nil)
  if body == nil || params == nil || params.size() == 0
    return false
  known_vars = {}
  i = 0
  while i < params.size()
    p = params[i]
    if is_ast_node?(p) && (p.block_param == true || p.default != nil || p.keyword == true || p.splat == true)
      return false
    known_vars[param_runtime_name(p)] = true
    i += 1
  state = {self_name: self_name, arity: params.size(), self_calls: 0}
  non_expanding_int_stmts?(body, known_vars, nil, true, state)

# Inlined twin of calls.w's call_args_has_kwargs? (that worker is `use`d
# after analysis, so it is not referenceable here): a kwargs group is a
# single trailing hash_literal marked from_kwargs.
-> pi_args_have_kwargs?(args)
  if args == nil || args.size() == 0
    return false
  last = args[args.size() - 1]
  last != nil && is_ast_node?(last) && ast_kind(last) == :hash_literal && last.from_kwargs == true

-> pi_tentative_param_type(obs_set)
  if obs_set == nil
    return nil
  ks = obs_set.keys()
  if ks.size() == 0
    return nil
  if ks.size() == 1
    return ks[0]
  all_int = true
  i = 0
  while i < ks.size()
    if !(ks[i] in (:int :i64 :raw_int :raw_i64))
      all_int = false
    i += 1
  if all_int
    return :int
  nil

-> collect_param_type_observations(mod, expressions, core_expressions = nil, core_top_local = nil)
  if env("TUNGSTEN_PARAM_INFER") == "0"
    return nil
  mod[:observed_param_types] = {}
  param_infer_bailed = {}
  mod[:param_infer_bailed] = param_infer_bailed
  mod[:pi_self_calls] = {}
  # Parameters of the blocks around the node pi_walk is at: [name, type or nil].
  mod[:pi_block_scope] = []
  if expressions == nil
    return nil

  # (1) Candidate untyped top-level functions. A name defined more than once
  # at top level is ambiguous → bail it outright.
  candidates = {}
  core_candidates = {}
  user_candidates = {}
  core_set = {}
  if core_expressions != nil
    n_core_exprs = core_expressions.size()
    csi = 0
    while csi < n_core_exprs
      core_set[core_expressions[csi]] = true
      csi += 1
  seen = {}
  candidate_expressions = expressions
  if mod[:program_index] != nil
    candidate_expressions = mod[:program_index][:top_level_functions]
  n_cand_exprs = candidate_expressions.size()
  i = 0
  while i < n_cand_exprs
    expr = candidate_expressions[i]
    if expr != nil && is_ast_node?(expr) && ast_kind(expr) in (:fn_def :method_def)
      eligible_owner = !definition_from_core?(expr) || core_expressions != nil
      nm = expr.name
      if expr.is_class_method != true && expr.param_types == nil && nm != nil && eligible_owner
        if seen[nm] == nil
          seen[nm] = true
          candidates[nm] = expr
          if core_set[expr] == true
            core_candidates[nm] = expr
          else
            user_candidates[nm] = expr
        else
          # Observation storage is name-keyed today. A cross-boundary
          # same-name overload therefore stays boxed rather than allowing one
          # partition's evidence to specialize the other's parameters.
          param_infer_bailed[nm] = true
    i += 1

  # (2)+(3) One complete walk of the whole program: record call-site arg
  # types and flag any candidate name used as a value/symbol.
  top_local = pi_settled_top_level(mod[:top_level_static_types], expressions, mod)
  if core_top_local != nil
    core_top_local = pi_settled_top_level(core_top_local, core_expressions, mod)
  n_exprs = expressions.size()
  ci = 0
  while ci < n_exprs
    expr_ci = expressions[ci]
    visible_candidates = candidates
    visible_local = top_local
    if core_expressions != nil
      if core_set[expr_ci] == true
        if mod[:incremental_core_cache_hit] == true
          ci += 1
          next
        visible_candidates = core_candidates
        if core_top_local != nil
          visible_local = core_top_local
      else
        visible_candidates = user_candidates
    elsif definition_from_core?(expr_ci)
      ci += 1
      next
    pi_walk(expr_ci, visible_local, visible_candidates, mod, nil)
    ci += 1

  # Interprocedural + inductive verification for calls inside candidate fns:
  # seed each caller with its tentative observed param types across 2 rounds so
  # call chains (caller -> helper) and self-recursive calls propagate concrete
  # parameter types regardless of source definition order.
  self_calls = mod[:pi_self_calls]
  if self_calls != nil
    skeys = self_calls.keys()
    param_names_by_fn = {}
    reassigned_by_fn = {}
    ski = 0
    while ski < skeys.size()
      snm = skeys[ski]
      def_node = candidates[snm]
      if def_node != nil && def_node.params != nil
        param_names = []
        pi = 0
        while pi < def_node.params.size()
          param_names.push(param_runtime_name(def_node.params[pi]))
          pi += 1
        param_names_by_fn[snm] = param_names
        reassigned = find_reassigned_params(def_node.body, param_names)
        reassigned_set = {}
        ri = 0
        while ri < reassigned.size()
          reassigned_set[reassigned[ri]] = true
          ri += 1
        reassigned_by_fn[snm] = reassigned_set
      ski += 1
    round = 0
    while round < 2
      ski = 0
      while ski < skeys.size()
        snm = skeys[ski]
        ski += 1
        def_node = candidates[snm]
        obs = mod[:observed_param_types][snm]
        param_names = param_names_by_fn[snm]
        if def_node != nil && param_names != nil
          reassigned_set = reassigned_by_fn[snm]
          inner = {}
          if param_infer_bailed[snm] != true && obs != nil && obs.size() == def_node.params.size()
            pi = 0
            while pi < param_names.size()
              pname = param_names[pi]
              if reassigned_set[pname] != true
                t_seed = pi_tentative_param_type(obs[pi])
                if t_seed != nil
                  inner[pname] = t_seed
              pi += 1
          inner = pi_settled_types(def_node.body, inner, def_node.params, mod)
          sc_list = self_calls[snm]
          sci = 0
          while sci < sc_list.size()
            sc_entry = sc_list[sci]
            callee_node = candidates[sc_entry[0]]
            if callee_node != nil && (round == 1 || inner.size() > 0 || def_node.params.size() == 0)
              saved = pi_enter_scope(sc_entry[2], inner)
              pi_record_call(callee_node, sc_entry[1], inner, mod)
              pi_show_block_params(saved, inner)
            sci += 1
      round += 1
  mod[:pi_self_calls] = nil
  mod[:pi_block_scope] = nil
  any_seeded = false
  user_seeded = false
  obs_map = mod[:observed_param_types]
  if obs_map != nil && obs_map.size() > 0
    okeys = obs_map.keys()
    oi = 0
    while oi < okeys.size()
      oname = okeys[oi]
      if param_infer_bailed[oname] != true
        any_seeded = true
        if user_candidates[oname] != nil
          user_seeded = true
          break
      oi += 1
  {any: any_seeded, user: user_seeded}

# The entries of `types` (collect_top_level_static_types) that hold at every
# use: names assigned once, or always a value of that type.
-> pi_settled_top_level(types, expressions, mod)
  result = {}
  if types == nil
    return result
  counts = local_assignment_counts(expressions)
  settled = nil
  names = types.keys()
  i = 0
  while i < names.size()
    name = names[i]
    i += 1
    if counts[name] != nil && counts[name] > 1
      if settled == nil
        settled = pi_settled_types(expressions, nil, nil, mod)
      next if pi_join_types(types[name], settled[name]) == nil
    result[name] = types[name]
  result

-> pi_walk_stmts(stmts, local, candidates, mod, enclosing_fn = nil)
  if stmts == nil
    return nil
  n_stmts = stmts.size()
  i = 0
  while i < n_stmts
    pi_walk(stmts[i], local, candidates, mod, enclosing_fn)
    i += 1
  nil

-> pi_walk_list(list, local, candidates, mod, enclosing_fn)
  n = list.size()
  i = 0
  while i < n
    elt = list[i]
    if elt != nil
      if is_ast_node?(elt)
        pi_walk(elt, local, candidates, mod, enclosing_fn)
      elsif type(elt) == "Array"
        pi_walk_list(elt, local, candidates, mod, enclosing_fn)
    i += 1
  nil

-> pi_walk(node, local, candidates, mod, enclosing_fn = nil)
  if node == nil || !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  # Leaf: a candidate name appearing as a plain var is a first-class
  # reference (direct calls store the name as an attribute, not a var).
  if k == :var
    nname = node.name
    if candidates[nname] != nil
      mod[:param_infer_bailed][nname] = true
    return nil
  if k == :symbol
    sv = ast_get(node, :value)
    if sv != nil
      if candidates[sv] != nil
        mod[:param_infer_bailed][sv] = true
      else
        sv_s = sv.to_s()
        if candidates[sv_s] != nil
          mod[:param_infer_bailed][sv_s] = true
    return nil
  if k in (:int :string :bool :nil_val :nil_lit :return_nil :float :char :ivar :cvar :gvar :self_ref :class_ref :break :next :param)
    return nil
  # Nested def: fresh scope, params unknown (they shadow any outer name).
  if k in (:fn_def :method_def)
    nbody = node.body
    inner = pi_settled_types(nbody, nil, node.params, mod)
    next_enclosing = nil
    if node.name != nil && candidates[node.name] == node
      next_enclosing = node.name
    pi_walk_stmts(nbody, inner, candidates, mod, next_enclosing)
    return nil
  # Direct call to a candidate: record its arguments' inferred types.
  if k == :call && node.receiver == nil
    nname = node.name
    if nname != nil && candidates[nname] != nil
      if enclosing_fn != nil
        sc = mod[:pi_self_calls][enclosing_fn]
        if sc == nil
          sc = []
          mod[:pi_self_calls][enclosing_fn] = sc
        scope = []
        i = 0
        while i < mod[:pi_block_scope].size()
          scope.push(mod[:pi_block_scope][i])
          i += 1
        sc.push([nname, node, scope])
      else
        pi_record_call(candidates[nname], node, local, mod)
  if k == :with
    wbindings = node.bindings
    saved_keys = []
    saved_had = []
    saved_vals = []
    if wbindings != nil
      n_wb = wbindings.size()
      wi = 0
      while wi < n_wb
        wb = wbindings[wi]
        if wb != nil
          wvar = wb[0]
          wcoll = wb[1]
          pi_walk(wcoll, local, candidates, mod, enclosing_fn)
          if wvar != nil && is_ast_node?(wvar) && ast_kind(wvar) == :var && wvar.name != nil && wcoll != nil && is_ast_node?(wcoll) && ast_kind(wcoll) == :range
            ft = infer_type(wcoll.from, local, mod[:fn_return_types], nil)
            if ft in (:int :i64)
              wname = wvar.name
              saved_keys.push(wname)
              saved_had.push(local.has_key?(wname))
              saved_vals.push(local[wname])
              local[wname] = :int
        wi += 1
    pi_walk_stmts(node.body, local, candidates, mod, enclosing_fn)
    si = saved_keys.size() - 1
    while si >= 0
      skey = saved_keys[si]
      if saved_had[si]
        local[skey] = saved_vals[si]
      else
        local.delete(skey)
      si -= 1
    return nil
  if k == :call && node.name == "each" && node.receiver != nil && is_ast_node?(node.receiver) && ast_kind(node.receiver) == :range && node.block != nil && is_ast_node?(node.block) && ast_kind(node.block) == :block
    pi_walk(node.receiver, local, candidates, mod, enclosing_fn)
    ft = infer_type(node.receiver.from, local, mod[:fn_return_types], nil)
    tt = infer_type(node.receiver.to, local, mod[:fn_return_types], nil)
    pname = iterator_block_param_name(node.block)
    if pname != nil && ft in (:int :i64) && tt in (:int :i64)
      had_key = local.has_key?(pname)
      old_val = local[pname]
      local[pname] = :int
      mod[:pi_block_scope].push([pname, :int])
      pi_walk_stmts(node.block.body, local, candidates, mod, enclosing_fn)
      mod[:pi_block_scope].pop()
      if had_key
        local[pname] = old_val
      else
        local.delete(pname)
      return nil
  if k == :block || k == :lambda
    saved = pi_hide_block_params(node, local)
    i = 0
    while i < saved.size()
      mod[:pi_block_scope].push([saved[i][0], nil])
      i += 1
    pi_walk_children(node, local, candidates, mod, enclosing_fn)
    i = 0
    while i < saved.size()
      mod[:pi_block_scope].pop()
      i += 1
    pi_show_block_params(saved, local)
    return nil
  pi_walk_children(node, local, candidates, mod, enclosing_fn)

# Recurse into every child directly via slab offsets when packed (zero
# temporary ast_children Array allocation per AST node).
-> pi_walk_children(node, local, candidates, mod, enclosing_fn)
  if ccall_nobox("w_is_node_extern", node) == 1
    kid = ccall_nobox("w_node_kind_extern", node)
    if kid == nil || kid < 1 || kid > KIND_MAX
      return nil
    offsets = slab_child_offsets_table[kid]
    if offsets == nil
      return nil
    n_off = offsets.size()
    i = 0
    while i < n_off
      v = ccall_nobox("w_node_field_load", node, offsets[i])
      if v != nil
        if is_ast_node?(v)
          pi_walk(v, local, candidates, mod, enclosing_fn)
        elsif type(v) == "Array"
          pi_walk_list(v, local, candidates, mod, enclosing_fn)
      i += 1
    return nil
  kids = ast_children(node)
  n_kids = kids.size()
  ki = 0
  while ki < n_kids
    pi_walk(kids[ki], local, candidates, mod, enclosing_fn)
    ki += 1
  nil

# The static types of a body's variables that hold wherever they are read, by
# name. `known` has the types of its parameters, `params` all their names.
#
# pi_collect_local_types visits assignments in source order and ignores
# control flow, so a variable has a type only when every assignment to it was
# visited and all of them agree: one variable may hold an i32[] at the first
# call and an f64[] at the second. A type found with the help of a variable
# that turns out to have none may be wrong too, hence the loop; each turn
# drops at least one variable.
-> pi_settled_types(body, known, params, mod)
  counts = local_assignment_counts(body)
  names = counts.keys()
  dropped = {}
  # A parameter that is assigned held something else before.
  if params != nil
    i = 0
    while i < params.size()
      pname = param_runtime_name(params[i])
      if counts[pname] != nil
        dropped[pname] = true
      i += 1
  while true
    local = {}
    if known != nil
      kk = known.keys()
      i = 0
      while i < kk.size()
        local[kk[i]] = known[kk[i]]
        i += 1
    seen = {}
    pi_collect_local_types(body, local, mod, seen, dropped)
    settled = true
    i = 0
    while i < names.size()
      if dropped[names[i]] != true && seen[names[i]] != counts[names[i]]
        dropped[names[i]] = true
        settled = false
      i += 1
    if settled
      return local
  nil

# The type of a variable assigned values of types a and b, or nil.
-> pi_join_types(a, b)
  if a == nil || b == nil
    return nil
  if a == b
    return a
  if a in (:float :f64) && b in (:float :f64)
    return :float
  if a in (:int :i64 :raw_int :raw_i64) && b in (:int :i64 :raw_int :raw_i64)
    return :int
  nil

# One assignment of type t to `name`. `seen` counts the assignments that agree;
# -1 is a disagreement or an unknown type.
-> pi_note_assignment(name, t, local, seen, dropped)
  if dropped[name] == true || seen[name] == -1
    return nil
  if t != nil
    t = normalize_type_symbol(t)
    if seen[name] != nil
      t = pi_join_types(local[name], t)
  if t == nil
    seen[name] = -1
    return nil
  local[name] = t
  if seen[name] == nil
    seen[name] = 0
  seen[name] = seen[name] + 1
  nil

# Hide a block's parameters from the outer variables of the same name. Returns
# what pi_show_block_params needs to bring those back.
-> pi_hide_block_params(blk, local)
  names = []
  params = blk.params
  if params == nil || params.size() == 0
    names.push("item")
  else
    i = 0
    while i < params.size()
      p = params[i]
      if type(p) == "String"
        names.push(p)
      elsif is_ast_node?(p) && p.name != nil
        names.push(p.name)
      i += 1
  saved = []
  i = 0
  while i < names.size()
    saved.push([names[i], local[names[i]]])
    local.delete(names[i])
    i += 1
  saved

# Give the block parameters in `scope` ([name, type or nil], outermost first)
# their types; returns what pi_show_block_params needs, like the above.
-> pi_enter_scope(scope, local)
  saved = []
  i = 0
  while i < scope.size()
    name = scope[i][0]
    saved.push([name, local[name]])
    if scope[i][1] == nil
      local.delete(name)
    else
      local[name] = scope[i][1]
    i += 1
  saved

-> pi_show_block_params(saved, local)
  i = saved.size() - 1
  while i >= 0
    if saved[i][1] == nil
      local.delete(saved[i][0])
    else
      local[saved[i][0]] = saved[i][1]
    i -= 1
  nil

-> pi_collect_local_types(stmts, local, mod, seen, dropped)
  if stmts == nil || type(stmts) != "Array"
    return nil
  n_stmts = stmts.size()
  fn_ret_types = mod[:fn_return_types]
  i = 0
  while i < n_stmts
    node = stmts[i]
    if node != nil && is_ast_node?(node)
      k = ast_kind(node)
      if k == :assign
        ntarget = node.target
        if ntarget != nil && is_ast_node?(ntarget) && ast_kind(ntarget) == :var
          t = nil
          if node.type_hint != nil && !(node.type_hint in ("w64" "big" "bigint" "bignum")) && array_hint_element_type(node.type_hint) == nil
            t = node.type_hint
          else
            t = infer_type(node.value, local, fn_ret_types, nil)
          pi_note_assignment(ntarget.name, t, local, seen, dropped)
      if k == :compound_assign
        ntarget = node.target
        if ntarget != nil && is_ast_node?(ntarget) && ast_kind(ntarget) == :var
          # `x += y`: numbers of one kind stay so, a float and a number is a float.
          lt = local[ntarget.name]
          rt = infer_type(node.value, local, fn_ret_types, nil)
          rt = normalize_type_symbol(rt) if rt != nil
          t = pi_join_types(lt, rt)
          if t == nil && lt in (:float :f64) && rt in (:int :i64)
            t = :float
          if !(t in (:float :f64 :int :i64))
            t = nil
          pi_note_assignment(ntarget.name, t, local, seen, dropped)
      if k == :if
        pi_collect_local_types(node.then_body, local, mod, seen, dropped)
        pi_collect_local_types(node.else_body, local, mod, seen, dropped)
        elsifs = node.elsif_clauses
        if elsifs != nil
          n_elsifs = elsifs.size()
          j = 0
          while j < n_elsifs
            pi_collect_local_types(elsifs[j][1], local, mod, seen, dropped)
            j += 1
      if k == :while
        pi_collect_local_types(node.body, local, mod, seen, dropped)
      if k == :with
        wbindings = node.bindings
        if wbindings != nil
          n_wb = wbindings.size()
          wi = 0
          while wi < n_wb
            wb = wbindings[wi]
            if wb != nil
              wvar = wb[0]
              wcoll = wb[1]
              if wvar != nil && is_ast_node?(wvar) && ast_kind(wvar) == :var && wvar.name != nil && wcoll != nil && is_ast_node?(wcoll) && ast_kind(wcoll) == :range
                ft = infer_type(wcoll.from, local, fn_ret_types, nil)
                if ft in (:int :i64)
                  pi_note_assignment(wvar.name, :int, local, seen, dropped)
            wi += 1
        pi_collect_local_types(node.body, local, mod, seen, dropped)
      if k == :call && node.block != nil && is_ast_node?(node.block) && ast_kind(node.block) == :block
        pname = nil
        if node.name == "each" && node.receiver != nil && is_ast_node?(node.receiver) && ast_kind(node.receiver) == :range
          ft = infer_type(node.receiver.from, local, fn_ret_types, nil)
          tt = infer_type(node.receiver.to, local, fn_ret_types, nil)
          if ft in (:int :i64) && tt in (:int :i64)
            pname = iterator_block_param_name(node.block)
        saved = pi_hide_block_params(node.block, local)
        if pname != nil
          local[pname] = :int
        pi_collect_local_types(node.block.body, local, mod, seen, dropped)
        pi_show_block_params(saved, local)
      if k == :case
        clauses = node.clauses
        if clauses != nil
          n_clauses = clauses.size()
          j = 0
          while j < n_clauses
            pi_collect_local_types(clauses[j].body, local, mod, seen, dropped)
            j += 1
        pi_collect_local_types(node.else_body, local, mod, seen, dropped)
      if k == :case_value
        arms = node.arms
        if arms != nil
          n_arms = arms.size()
          j = 0
          while j < n_arms
            pi_collect_local_types(arms[j].body, local, mod, seen, dropped)
            j += 1
        pi_collect_local_types(node.else_body, local, mod, seen, dropped)
    i += 1
  nil

# Record one call site's argument types into the callee's observation slots,
# bailing the whole callee on arity / kwargs mismatch.
-> pi_record_call(def_node, call_node, local, mod)
  nm = def_node.name
  param_infer_bailed = mod[:param_infer_bailed]
  if param_infer_bailed[nm] == true
    return nil
  params = def_node.params
  if params == nil
    param_infer_bailed[nm] = true
    return nil
  args = call_node.args
  if args == nil
    args = []
  n_params = params.size()
  n_args = args.size()
  if n_args != n_params || pi_args_have_kwargs?(args)
    param_infer_bailed[nm] = true
    return nil
  obs = mod[:observed_param_types][nm]
  if obs == nil
    obs = []
    j = 0
    while j < n_params
      obs.push({})
      j += 1
    mod[:observed_param_types][nm] = obs
  fn_ret_types = mod[:fn_return_types]
  ai = 0
  while ai < n_args
    at = infer_type(args[ai], local, fn_ret_types, nil)
    key = :unknown
    if at != nil
      key = normalize_type_symbol(at)
    obs[ai][key] = true
    ai += 1
  nil

# ── Masked-index loop detection (LLVM loop-vectorizer opt-out) ─────────
# Wraparound array indexing in a while loop — `tab[i & 1023]` (and the `%`
# equivalent) — makes LLVM's loop vectorizer mis-peel: it vectorizes only a
# fraction of one array period and runs the remaining iterations scalar
# single-accumulator, ~2.6x slower than never vectorizing at all (whose
# unroller emits a clean multi-accumulator interleave — how clang treats
# the identical C loop). No clang flag or IR attribute redirects the cost
# model for just this shape (force-interleave, no-epilogue-vec, inbounds
# GEPs: all tested, all no-ops), so lower_while stamps
# `llvm.loop.vectorize.enable=false` metadata on the latch of exactly
# these loops (the emitter's :br novec flag). Sequential-index loops are
# untouched and keep full vectorization (~15.8B ops/s headerless reads).
#
# Detection: the loop body contains an array read/write (`[]` / `[]=`)
# whose index expression masks (& / %) a value referencing a var assigned
# in this loop — i.e. the index wraps as the loop advances. A mask over
# only loop-invariant vars is a uniform load and stays vectorizable.
-> loop_masked_array_index?(nodes, assigned)
  if nodes == nil
    return false
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    if expr_masked_array_index?(nodes[i], assigned)
      return true
    i += 1
  false

-> expr_masked_array_index?(node, assigned)
  if node == nil
    return false
  case ast_kind(node)
  when :call
    nm = node.name
    args = node.args
    if nm == "[]" || nm == "[]="
      if args != nil && args.size() > 0 && index_masks_loop_var?(args[0], assigned)
        return true
    if node.receiver != nil && expr_masked_array_index?(node.receiver, assigned)
      return true
    return loop_masked_array_index?(args, assigned)
  when :assign, :compound_assign
    return expr_masked_array_index?(node.value, assigned)
  when :binary_op
    if expr_masked_array_index?(node.left, assigned)
      return true
    return expr_masked_array_index?(node.right, assigned)
  when :if
    if expr_masked_array_index?(node.condition, assigned)
      return true
    if loop_masked_array_index?(node.then_body, assigned)
      return true
    if loop_masked_array_index?(node.else_body, assigned)
      return true
    ec = node.elsif_clauses
    if ec != nil
      n_ec = ec.size()
      j = 0
      while j < n_ec
        clause = ec[j]
        if expr_masked_array_index?(clause[0], assigned)
          return true
        if loop_masked_array_index?(clause[1], assigned)
          return true
        j += 1
    return false
  # Nested while loops run their own lower_while pass and stamp their own
  # latch; the outer loop's metadata would land on the wrong loop.
  false

-> index_masks_loop_var?(node, assigned)
  if node == nil
    return false
  if ast_kind(node) != :binary_op
    return false
  op = node.op
  if op == :AMPERSAND || op == :PERCENT
    if masked_subtree_refs?(node.left, assigned) || masked_subtree_refs?(node.right, assigned)
      return true
  if index_masks_loop_var?(node.left, assigned)
    return true
  index_masks_loop_var?(node.right, assigned)

-> masked_subtree_refs?(node, assigned)
  if node == nil
    return false
  case ast_kind(node)
  when :var
    return assigned[node.name] != nil
  when :binary_op
    if masked_subtree_refs?(node.left, assigned)
      return true
    return masked_subtree_refs?(node.right, assigned)
  false

# ── Carry-intrinsic loop detection (LLVM unroller opt-in) ──────────────
# A while loop whose body calls `addcarry`/`subborrow` is a multi-word
# carry-chain kernel (bignum add_n / sub_n / addmul_1 shapes). LLVM will
# not unroll these on its own (runtime trip count + flag-carried
# dependence), and the carry flag spills across the back-edge (llvm.org
# #74493), so lower_while stamps `llvm.loop.unroll.count N` on exactly
# these latches (the emitter's :br unroll_count field) to amortize the spill
# and loop overhead. N defaults to the measured value 8 and can be tuned with
# TUNGSTEN_CARRY_UNROLL. Measured on Apple M5: +25% on the add_n shape, +8%
# on addmul_1, neutral on sub_n / mul_1. Vectorization is deliberately
# left ENABLED — a vectorize-disable on these loops measured
# neutral-to-harmful (and badly hurts neighboring vectorizable shifts).
# Nested while loops run their own lower_while pass and stamp their own
# latch, so this walker does not descend into them (same convention as
# loop_masked_array_index?).
-> carry_chain_unroll_count(ctx, node)
  raw = env("TUNGSTEN_CARRY_UNROLL")
  if raw == nil || raw == ""
    return 8
  value_text = raw.strip()
  value = value_text.to_i()
  if value_text != value.to_s() || value < 0 || value > 64
    raise compile_error_for_node(
      :E_LOWER_CARRY_UNROLL,
      "TUNGSTEN_CARRY_UNROLL must be an integer from 0 through 64 (0 disables the hint), got '" + raw + "'",
      ctx[:source_path],
      node)
  value

-> loop_has_carry_intrinsic?(nodes)
  if nodes == nil
    return false
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    if expr_has_carry_intrinsic?(nodes[i])
      return true
    i += 1
  false

-> expr_has_carry_intrinsic?(node)
  if node == nil
    return false
  case ast_kind(node)
  when :call
    nrecv = node.receiver
    if nrecv == nil && (node.name == "addcarry" || node.name == "subborrow")
      return true
    if nrecv != nil && is_ast_node?(nrecv) && expr_has_carry_intrinsic?(nrecv)
      return true
    return loop_has_carry_intrinsic?(node.args)
  when :assign, :compound_assign
    return expr_has_carry_intrinsic?(node.value)
  when :binary_op
    if expr_has_carry_intrinsic?(node.left)
      return true
    return expr_has_carry_intrinsic?(node.right)
  when :if
    if expr_has_carry_intrinsic?(node.condition)
      return true
    if loop_has_carry_intrinsic?(node.then_body)
      return true
    if loop_has_carry_intrinsic?(node.else_body)
      return true
    ec = node.elsif_clauses
    if ec != nil
      n_ec = ec.size()
      j = 0
      while j < n_ec
        clause = ec[j]
        if expr_has_carry_intrinsic?(clause[0])
          return true
        if loop_has_carry_intrinsic?(clause[1])
          return true
        j += 1
    return false
  false

-> scan_loop_expr_flags(node, assigned, state, check_mask)
  if node == nil || (state[0] && state[1])
    return nil
  case ast_kind(node)
  when :call
    nm = node.name
    nrecv = node.receiver
    args = node.args
    if !state[1] && nrecv == nil && (nm == "addcarry" || nm == "subborrow")
      state[1] = true
    if check_mask && !state[0] && (nm == "[]" || nm == "[]=")
      if args != nil && args.size() > 0 && index_masks_loop_var?(args[0], assigned)
        state[0] = true
    if nrecv != nil && is_ast_node?(nrecv)
      scan_loop_expr_flags(nrecv, assigned, state, check_mask)
    scan_loop_nodes_flags(args, assigned, state, check_mask)
  when :assign, :compound_assign
    scan_loop_expr_flags(node.value, assigned, state, check_mask)
  when :binary_op
    scan_loop_expr_flags(node.left, assigned, state, check_mask)
    if !(state[0] && state[1])
      scan_loop_expr_flags(node.right, assigned, state, check_mask)
  when :if
    scan_loop_expr_flags(node.condition, assigned, state, check_mask)
    scan_loop_nodes_flags(node.then_body, assigned, state, check_mask)
    scan_loop_nodes_flags(node.else_body, assigned, state, check_mask)
    ec = node.elsif_clauses
    if ec != nil
      n_ec = ec.size()
      j = 0
      while j < n_ec && !(state[0] && state[1])
        clause = ec[j]
        scan_loop_expr_flags(clause[0], assigned, state, check_mask)
        scan_loop_nodes_flags(clause[1], assigned, state, check_mask)
        j += 1
  nil

-> scan_loop_nodes_flags(nodes, assigned, state, check_mask)
  if nodes == nil || (state[0] && state[1])
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes && !(state[0] && state[1])
    scan_loop_expr_flags(nodes[i], assigned, state, check_mask)
    i += 1
  nil

-> scan_loop_body_flags(nodes, assigned)
  state = [false, false]
  check_mask = assigned != nil && assigned.size() > 0
  scan_loop_nodes_flags(nodes, assigned, state, check_mask)
  state

# ── Loop versioning for untyped-array element loops ────────────────────
# `while i < a.size` / `while i < n` bodies whose array accesses go through
# the polymorphic __w_array_*_fast helpers keep a per-iteration bounds check
# whose failure edge CALLS the runtime — a may-write call inside the loop, so
# LLVM can neither hoist the header loads nor vectorize, no matter what
# metadata is attached (both annotation audits converged on this; a hoisted
# one-time guard measured 4.8x, equal to the typed path). lower_while
# versions qualifying loops: a runtime guard (receiver is a live polymorphic
# WArray, counter starts >= 0, bound <= size for var bounds) selects between
# the loop body lowered with the receiver retyped :typed_array_w64 — the
# existing UNCHECKED inline path, byte-compatible since poly slots hold
# boxed WValues — and the original checked lowering. Locals live in shared
# alloca slots, so the two copies merge with no phi plumbing.
#
# Qualification is deliberately tight (soundness first, coverage later):
#   condition   i < a.size  (a statically :array)  |  i < n (int var,
#               never assigned in the body — loop-invariant bound)
#   index       every a[...] index is EXACTLY the var i
#   counter     i int-typed; body assigns it only via i = i + <pos int lit>
#               or i += <pos int lit> (monotone non-decreasing; the guard
#               adds i >= 0 at entry, so accesses stay in [0, size))
#   body        no calls of any kind except []/[]=/size on locals (element
#               get/set never resizes; anything else — push, method calls,
#               bare calls, string interpolation — could grow/shrink/alias
#               a and invalidate the hoisted guard), no bare reference to a,
#               no blocks/closures, no nested loops (they version themselves).
# Returns {arr:, ivar:, bound_kind: :size | :var, bound_name:, writes:, guards:} or nil.
-> loop_version_spec(node, var_types, wfn)
  cond = node.condition
  if cond == nil || !is_ast_node?(cond) || ast_kind(cond) != :binary_op
    return nil
  if cond.op != :LT
    return nil
  lhs = cond.left
  if lhs == nil || !is_ast_node?(lhs) || ast_kind(lhs) != :var
    return nil
  ivar = lhs.name
  ivt = var_types[ivar]
  if !(ivt == :int || ivt == :i64 || ivt == :raw_int || ivt == :raw_i64)
    return nil
  rhs = cond.right
  if rhs == nil || !is_ast_node?(rhs)
    return nil
  arr = nil
  bound_kind = nil
  bound_name = nil
  if ast_kind(rhs) == :call && rhs.name == "size" && (rhs.args == nil || rhs.args.size() == 0)
    rrecv = rhs.receiver
    if rrecv == nil || !is_ast_node?(rrecv) || ast_kind(rrecv) != :var
      return nil
    if !(var_types[rrecv.name] in (:array :typed_array_w64))
      return nil
    arr = rrecv.name
    bound_kind = :size
  elsif ast_kind(rhs) == :var
    bvt = var_types[rhs.name]
    if !(bvt == :int || bvt == :i64 || bvt == :raw_int || bvt == :raw_i64)
      return nil
    bound_kind = :var
    bound_name = rhs.name
  else
    return nil
  st = {ok: true, arr: arr, ivar: ivar, bound_name: bound_name, i_stepped: false}
  lv_walk_body(node.body, st, var_types)
  if st[:ok] != true
    return nil
  # var-bound loops must access SOME array to be worth versioning; the walk
  # fills st[:arr] with the single a[i]-accessed :array var it finds.
  if st[:arr] == nil
    return nil
  # Explicit w64[] reads are already direct. Only version those loops
  # when a store needs an ownership guard.
  if var_types[st[:arr]] == :typed_array_w64 && !st[:writes]
    return nil
  # With a variable bound the first access discovered the receiver.
  # Reject a rebinding or escape earlier in the body as well.
  if arr == nil && st[:writes]
    lv_walk_body(node.body, st, var_types)
    if st[:ok] != true
      return nil
  guards = nil
  if st[:writes] && st[:may_dispatch]
    guards = lv_integer_store_guards(node.body, st, var_types, wfn)
    if guards == nil
      return nil
  {arr: st[:arr], ivar: st[:ivar], bound_kind: bound_kind, bound_name: bound_name, writes: st[:writes], guards: guards}

# A dynamic getter or operator can dup the destination. In a simple
# element update, test the operands before the first effect and resume
# the checked loop at this same index if either needs dynamic dispatch.
# The counter must already live in its machine slot on both paths.
-> lv_integer_store_guards(body, st, var_types, wfn)
  it = var_types[st[:ivar]]
  if body.size() != 2 || !(is_machine_int_type(it) || it in (:raw_int :raw_i64))
    return nil
  store = body[0]
  step = body[1]
  if ast_kind(store) != :call || store.name != "\[]=" || store.block != nil
    return nil
  if ast_kind(store.receiver) != :var || store.receiver.name != st[:arr]
    return nil
  if !(ast_kind(step) in (:assign :compound_assign)) || ast_kind(step.target) != :var || step.target.name != st[:ivar]
    return nil
  rhs = store.args[1]
  if ast_kind(rhs) != :binary_op || !(rhs.op in (:PLUS :MINUS :STAR))
    return nil
  guards = []
  k = 0
  while k < 2
    operand = k == 0 ? rhs.left : rhs.right
    k += 1
    if !lv_scalar_operand?(operand, var_types)
      if ast_kind(operand) == :var
        # A bare name can otherwise call an implicit method.
        if !wfn[:params].include?(operand.name) || operand.name.ends_with?("!")
          return nil
      elsif ast_kind(operand) == :call
        # lv_walk_expr already proved this is exactly arr[i].
        if operand.name != "\[]" || operand.block != nil || ast_kind(operand.receiver) != :var || operand.receiver.name != st[:arr]
          return nil
      else
        return nil
      guards.push(operand)
  guards

-> lv_walk_body(nodes, st, var_types)
  if nodes == nil || st[:ok] != true
    return nil
  n_nodes = nodes.size()
  i = 0
  while i < n_nodes
    lv_walk_stmt(nodes[i], st, var_types)
    i += 1
  nil

-> lv_walk_stmt(node, st, var_types)
  if node == nil || st[:ok] != true
    return nil
  if !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  if k == :assign
    tgt = node.target
    if tgt != nil && is_ast_node?(tgt) && ast_kind(tgt) == :var
      tname = tgt.name
      if tname == st[:arr] || tname == st[:bound_name]
        st[:ok] = false
        return nil
      if tname == st[:ivar]
        # counter: only i = i + <positive int literal>
        v = node.value
        if v == nil || !is_ast_node?(v) || ast_kind(v) != :binary_op || v.op != :PLUS
          st[:ok] = false
          return nil
        if !(is_ast_node?(v.left) && ast_kind(v.left) == :var && v.left.name == st[:ivar])
          st[:ok] = false
          return nil
        if !(is_ast_node?(v.right) && ast_kind(v.right) == :int && v.right.value > 0)
          st[:ok] = false
          return nil
        return nil
      lv_walk_expr(node.value, st, var_types)
      return nil
    st[:ok] = false
    return nil
  if k == :compound_assign
    tgt = node.target
    if tgt != nil && is_ast_node?(tgt) && ast_kind(tgt) == :var
      tname = tgt.name
      if tname == st[:arr] || tname == st[:bound_name]
        st[:ok] = false
        return nil
      if tname == st[:ivar]
        if node.op != :PLUS || !(is_ast_node?(node.value) && ast_kind(node.value) == :int && node.value.value > 0)
          st[:ok] = false
        return nil
      st[:may_dispatch] = true
      lv_walk_expr(node.value, st, var_types)
      return nil
    st[:ok] = false
    return nil
  if k == :if
    lv_walk_expr(node.condition, st, var_types)
    lv_walk_body(node.then_body, st, var_types)
    lv_walk_body(node.else_body, st, var_types)
    ec = node.elsif_clauses
    if ec != nil
      n_ec = ec.size()
      j = 0
      while j < n_ec
        clause = ec[j]
        lv_walk_expr(clause[0], st, var_types)
        lv_walk_body(clause[1], st, var_types)
        j += 1
    return nil
  if k == :break || k == :next
    st[:may_dispatch] = true
    return nil
  # everything else must qualify as a pure expression
  lv_walk_expr(node, st, var_types)
  nil

# A boxed operand can dispatch a user-defined operator, including one
# that takes a snapshot. Only elide write barriers for known arithmetic.
-> lv_scalar_operand?(node, var_types)
  if !is_ast_node?(node)
    return false
  if ast_kind(node) == :var
    t = var_types[node.name]
    return is_machine_int_type(t) || t in (:raw_int :raw_i64 :raw_u64 :int)
  ast_kind(node) in (:int :float :bool :nil)

-> lv_walk_expr(node, st, var_types)
  if node == nil || st[:ok] != true
    return nil
  if !is_ast_node?(node)
    if type(node) == "Array"
      n_node = node.size()
      i = 0
      while i < n_node
        lv_walk_expr(node[i], st, var_types)
        i += 1
    return nil
  k = ast_kind(node)
  if k == :var
    # bare reference to the versioned array would let it escape/alias
    if node.name == st[:arr]
      st[:ok] = false
    return nil
  if k == :int || k == :float || k == :bool || k == :nil || k == :string || k == :symbol
    return nil
  if k == :binary_op
    if !lv_scalar_operand?(node.left, var_types) || !lv_scalar_operand?(node.right, var_types)
      st[:may_dispatch] = true
    lv_walk_expr(node.left, st, var_types)
    lv_walk_expr(node.right, st, var_types)
    return nil
  if k == :unary_op
    st[:may_dispatch] = true if !lv_scalar_operand?(node.operand, var_types)
    lv_walk_expr(node.operand, st, var_types)
    return nil
  if k == :call
    recv = node.receiver
    nm = node.name
    if recv != nil && is_ast_node?(recv) && ast_kind(recv) == :var
      rname = recv.name
      if node.block != nil || (var_types[rname] != :array && !is_typed_array_type?(var_types[rname]))
        st[:may_dispatch] = true
      if nm == "[]" || nm == "\[]"
        if rname == st[:arr] || (st[:arr] == nil && var_types[rname] in (:array :typed_array_w64))
          # candidate array access: index must be exactly the loop var
          args = node.args
          if args == nil || args.size() != 1 || !(is_ast_node?(args[0]) && ast_kind(args[0]) == :var && args[0].name == st[:ivar])
            st[:ok] = false
            return nil
          if st[:arr] == nil
            if rname == st[:bound_name] || rname == st[:ivar]
              st[:ok] = false
              return nil
            st[:arr] = rname
          return nil
        # element read on some OTHER var: safe (never resizes), args checked
        lv_walk_expr(node.args, st, var_types)
        return nil
      if nm == "[]=" || nm == "\[]="
        args = node.args
        if args == nil || args.size() != 2
          st[:ok] = false
          return nil
        if rname == st[:arr] || (st[:arr] == nil && var_types[rname] in (:array :typed_array_w64))
          if !(is_ast_node?(args[0]) && ast_kind(args[0]) == :var && args[0].name == st[:ivar])
            st[:ok] = false
            return nil
          if st[:arr] == nil
            if rname == st[:bound_name] || rname == st[:ivar]
              st[:ok] = false
              return nil
            st[:arr] = rname
          st[:writes] = true
          lv_walk_expr(args[1], st, var_types)
          return nil
        # element write on another var: in-place, never resizes — safe
        lv_walk_expr(args[0], st, var_types)
        lv_walk_expr(args[1], st, var_types)
        return nil
      if nm == "size" && (node.args == nil || node.args.size() == 0)
        return nil
    st[:ok] = false
    return nil
  # anything unrecognized (blocks, interpolation, nested loops, case, …)
  st[:ok] = false
  nil

# ==== Automatic fused-array destination reuse ====
#
# A reassigned fused result can consume its old output buffer when that value
# is unique. This pass deliberately proves a narrow, useful shape:
#
#   y = <fresh typed-array expression>       # direct dominating seed
#   ...
#   while ...
#     y = <pure elementwise tree>            # old y dies here
#
# Every other use of y in the lexical scope must be a scalar []/size/length
# receiver use or one of those update RHS trees. A bare copy, call argument,
# capture, store, return, or unknown use rejects the candidate. The seed and
# each update are pure dot/libm trees, so they cannot retain an alias; the
# first result is fresh and uniqueness is preserved inductively. This is the
# array analogue of mutate-if-unique, kept separate because arrays have no
# shared-bit/refcount fallback if the static proof is wrong.

-> fused_reuse_tree?(node)
  if node == nil || !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k in (:var :int :float)
    return true
  if k == :binary_op && node.op in (:DOT_PLUS :DOT_MINUS :DOT_STAR :DOT_SLASH :DOT_PIPE :DOT_AMP :DOT_CARET :DOT_LSHIFT :DOT_RSHIFT :PLUS :MINUS :STAR :SLASH :PERCENT :PIPE :AMPERSAND :CARET :LSHIFT :RSHIFT)
    return fused_reuse_tree?(node.left) && fused_reuse_tree?(node.right)
  if k == :call && node.receiver != nil && node.name in ("sin" "cos" "sqrt" "exp" "log" "tan")
    argc = node.args == nil ? 0 : node.args.size()
    return argc == 0 && node.block == nil && fused_reuse_tree?(node.receiver)
  false

-> fused_reuse_seed?(node)
  if node == nil || !is_ast_node?(node) || ast_get(node, :reuse_safe) == true || ast_get(node, :recycle_safe) == true
    return false
  k = ast_kind(node)
  if k in (:typed_array_new :typed_array)
    return true
  # Leaves and ordinary scalar arithmetic are valid *inside* a fused tree,
  # but are not fresh array seeds. In particular, `y = x` must never start
  # the uniqueness induction: x would retain an alias to the reused buffer.
  if k == :binary_op && node.op in (:DOT_PLUS :DOT_MINUS :DOT_STAR :DOT_SLASH :DOT_PIPE :DOT_AMP :DOT_CARET :DOT_LSHIFT :DOT_RSHIFT)
    return fused_reuse_tree?(node)
  if k == :call && node.receiver != nil && node.name in ("sin" "cos" "sqrt" "exp" "log" "tan")
    argc = node.args == nil ? 0 : node.args.size()
    return argc == 0 && node.block == nil && fused_reuse_tree?(node.receiver)
  false

-> fused_reuse_walk(node, var_name, st)
  if node == nil || st[:rejection] != nil
    return nil
  if !is_ast_node?(node)
    if type(node) == "Array"
      n_node = node.size()
      i = 0
      while i < n_node
        fused_reuse_walk(node[i], var_name, st)
        i += 1
    return nil
  k = ast_kind(node)
  # Nested definitions open another lexical scope. A block does not, and the
  # generic schema walk below sees a captured bare var and rejects it.
  if k in (:method_def :fn_def :class_def :module_def :trait_def :gpu_kernel_def)
    return nil
  if k == :assign
    target = node.target
    if target != nil && is_ast_node?(target) && ast_kind(target) == :var && target.name == var_name
      st[:assigns] = st[:assigns] + 1
      nval = node.value
      if st[:assigns] == 1
        if !fused_reuse_seed?(nval)
          st[:rejection] = :no_fresh_seed
      else
        if ast_get(nval, :reuse_safe) == true || !fused_reuse_tree?(nval)
          st[:rejection] = :unsupported_update
        else
          st[:updates].push(node)
      return nil
  if k == :call
    recv = node.receiver
    if recv != nil && is_ast_node?(recv) && ast_kind(recv) == :var && recv.name == var_name
      # A range subscript exposes the destination's storage to another array.
      if node.name == "[]" && node.args != nil && node.args.size() == 1 && range_index?(node.args[0])
        st[:rejection] = :possible_alias
        return nil
      if node.block == nil && node.name in ("[]" "\[]" "size" "length")
        fused_reuse_walk(node.args, var_name, st)
        return nil
      st[:rejection] = :unsafe_receiver
      return nil
  if k == :var && node.name == var_name
    st[:rejection] = :possible_alias
    return nil

  kid = kind_id_table[k]
  if kid == nil
    st[:rejection] = :unknown_use
    return nil
  keys = slab_keys_table[kid]
  if keys == nil
    st[:rejection] = :unknown_use
    return nil
  n_keys = keys.size()
  i = 0
  while i < n_keys
    fused_reuse_walk(ast_get(node, keys[i]), var_name, st)
    i += 1
  nil

# Mark only reassignments; the first assignment must allocate the unique seed.
-> mark_fused_reuse_assignments(body, explain)
  if body == nil || type(body) != "Array"
    return nil
  proofs = explain ? {} : nil
  seeds = []
  n_body = body.size()
  i = 0
  while i < n_body
    node = body[i]
    if node != nil && is_ast_node?(node) && ast_kind(node) == :assign
      target = node.target
      if target != nil && is_ast_node?(target) && ast_kind(target) == :var && fused_reuse_seed?(node.value)
        seeds.push({name: target.name, node: node})
    i += 1

  n_seeds = seeds.size()
  si = 0
  while si < n_seeds
    candidate = seeds[si]
    st = {rejection: nil, assigns: 0, updates: []}
    fused_reuse_walk(body, candidate[:name], st)
    if explain && proofs[candidate[:name]] == nil
      proofs[candidate[:name]] = {seed: candidate[:node], rejection: st[:rejection]}
    updates = st[:updates]
    n_updates = updates.size()
    if st[:rejection] == nil && st[:assigns] > 1 && n_updates > 0
      ui = 0
      while ui < n_updates
        upd = updates[ui]
        ast_set(upd, :auto_reuse_safe, true)
        ast_set(upd.value, :auto_reuse_target, true)
        ui += 1
    si += 1
  proofs

# ==== Mutate-if-unique accumulator analysis (E4 stage 1) ====
#
# A local qualifies when every value it ever holds is provably safe to
# mutate in place at its `r = r + e` / `r += e` sites: nobody else can hold
# a reference to it. Two assignment shapes are allowed, chosen because the
# runtime guards close their aliasing holes:
#   (a) literal-leaf arithmetic (`r = 1 << 4096`): mints fresh;
#   (b) one supported arithmetic op whose LEFT operand is the var itself
#       (`r = r + anything`), or its compound assignment: lowered through
#       the corresponding w_bigint_*_mut entry, whose every return is either
#       in-place (unique by induction), fresh, the dying receiver, or an
#       operand alias MARKED SHARED (w_bigint_mut_fallback) — which the
#       next mut attempt refuses and copies.
# Shapes like `r = x + r` or `r = r + i + j` are DISQUALIFIED: their outer
# ops lower through plain w_add, whose identity returns (x + 0 -> x) can
# seed the var with an unmarked alias of a live value.
#
# Uses are whitelisted positionally: binary/unary operands and branch
# conditions are plain reads. The walker is FAIL-CLOSED — any node kind it
# does not explicitly handle kills every var named inside it (calls,
# blocks/closures, returns, container/ivar/global stores, interpolation).
# A wrong "unique" proof is a silently wrong number, so unknown constructs
# must never default to safe.

-> mut_mark_all_dead(node, dead)
  if node == nil || dead["__scope_poisoned__"] == true
    return nil
  if type(node) == "Array"
    n_node = node.size()
    i = 0
    while i < n_node
      mut_mark_all_dead(node[i], dead)
      if dead["__scope_poisoned__"] == true
        return nil
      i += 1
    return nil
  if !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  if k == :var
    dead[node.name] = true
    return nil
  if k in (:int :float :string :symbol :nil :bool :char)
    return nil
  case k
  when :call
    mut_mark_all_dead(node.receiver, dead)
    mut_mark_all_dead(node.args, dead)
    mut_mark_all_dead(node.block, dead)
  when :binary_op, :and, :or, :target_and, :target_or
    mut_mark_all_dead(node.left, dead)
    mut_mark_all_dead(node.right, dead)
  when :unary_op, :not
    mut_mark_all_dead(node.operand, dead)
  when :string_interp, :byte_array_interp
    mut_mark_all_dead(node.parts, dead)
  when :array
    mut_mark_all_dead(node.elements, dead)
  when :hash_literal
    mut_mark_all_dead(node.entries, dead)
  when :range
    mut_mark_all_dead(node.from, dead)
    mut_mark_all_dead(node.to, dead)
  when :assign, :compound_assign
    mut_mark_all_dead(node.target, dead)
    mut_mark_all_dead(node.value, dead)
  when :return, :print, :puts, :raise, :recase
    mut_mark_all_dead(node.value, dead)
  when :if
    mut_mark_all_dead(node.condition, dead)
    mut_mark_all_dead(node.then_body, dead)
    mut_mark_all_dead(node.elsif_clauses, dead)
    mut_mark_all_dead(node.else_body, dead)
  when :while
    mut_mark_all_dead(node.condition, dead)
    mut_mark_all_dead(node.body, dead)
  when :block
    mut_mark_all_dead(node.params, dead)
    mut_mark_all_dead(node.body, dead)
  else
    # Unknown kind: its children cannot be enumerated here, so no candidate
    # in this scope may survive it. mark_subtree_escape's silent fall-through
    # is exactly the walker-coverage bug class this pass must not inherit —
    # a missed var here is a silently wrong number, not a leak.
    dead["__scope_poisoned__"] = true
  nil

-> mut_literal_leaves_only?(node)
  if node == nil || !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k == :int
    return true
  if k == :binary_op
    return mut_literal_leaves_only?(node.left) && mut_literal_leaves_only?(node.right)
  if k == :unary_op
    return mut_literal_leaves_only?(node.operand)
  false

-> mut_self_compound_rhs?(node, name)
  if node == nil || !is_ast_node?(node)
    return false
  if ast_kind(node) != :binary_op
    return false
  if !(node.op in (:PLUS :MINUS :STAR :SLASH :PERCENT))
    return false
  nleft = node.left
  nleft != nil && is_ast_node?(nleft) && ast_kind(nleft) == :var && nleft.name == name

# ==== Word-overwrite destination shape (E4 stage 3) ====
#
# `r = a + w` / `r = a - w` / `r = a * w` overwriting a candidate var: r's
# OLD value provably dies at the assignment, so lowering hands it to a
# dest-taking runtime entry (w_bigint_{add,sub,mul}_word_dest) that
# computes into the dying buffer. This predicate is purely syntactic and
# SHARED between walker admission and emission, keeping the proof and the
# transform aligned. Leaves are int literals or plain vars OTHER than the
# target: a self-reading spelling stays with the mutate-if-unique family,
# and excluding the target from operand position means the dest can only
# dynamically equal an operand through an alias — which the fresh-or-
# MARKED invariant forces to carry a shared mark (and the entries also
# pointer-compare, belt and suspenders).
-> bigint_word_dest_leaf?(n, name)
  if n == nil || !is_ast_node?(n)
    return false
  k = ast_kind(n)
  if k == :int
    return true
  k == :var && n.name != name

-> bigint_word_dest_rhs_shape(node, name)
  if env("TUNGSTEN_BIGINT_DEST_OPS") == "0"
    return nil
  if node == nil || !is_ast_node?(node) || ast_kind(node) != :binary_op
    return nil
  if !(node.op in (:PLUS :MINUS :STAR))
    return nil
  nleft = node.left
  nright = node.right
  if !(bigint_word_dest_leaf?(nleft, name) && bigint_word_dest_leaf?(nright, name))
    return nil
  # at least one side must be a var — an all-literal RHS is a seed
  # (mut_literal_leaves_only? claims it first), never an overwrite that
  # wants the dying buffer
  if ast_kind(nleft) != :var && ast_kind(nright) != :var
    return nil
  node

# A binary/unary arithmetic tree whose leaves are ints or plain var reads:
# exactly the shapes mut_walk_expr treats as read positions, and whose values
# only ever come from runtime arithmetic entries. Callers require the ROOT to
# be an operator: a bare `r = y` is a slot copy that mints an unmarked alias
# and must keep taking the kill arm.
# Core readers that neither retain their receiver nor hand back an
# unmarked alias of it (abs/negation aliases are shared-marked by the
# runtime). Only admitted for the LAST top-level statement of a body.
-> mut_tail_reader_call?(node)
  if node == nil || !is_ast_node?(node) || ast_kind(node) != :call
    return false
  nrecv = node.receiver
  if node.block != nil || nrecv == nil || !is_ast_node?(nrecv)
    return false
  if !(node.name in ("to_s" "to_f" "bit_length" "abs" "zero?" "even?" "odd?" "negative?" "positive?" "hash" "inspect"))
    return false
  if !mut_pure_arith_rhs?(nrecv)
    return false
  nargs = node.args
  if nargs != nil
    n_nargs = nargs.size()
    j = 0
    while j < n_nargs
      if !mut_pure_arith_rhs?(nargs[j])
        return false
      j += 1
  true

-> mut_tail_reader?(st)
  k = ast_kind(st)
  if k == :call
    return mut_tail_reader_call?(st)
  if k in (:print :puts :return)
    v = st.value
    if v == nil || !is_ast_node?(v)
      return false
    return mut_pure_arith_rhs?(v) || mut_tail_reader_call?(v)
  false

-> mut_pure_arith_rhs?(node)
  if node == nil || !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k in (:var :int)
    return true
  if k == :binary_op
    return mut_pure_arith_rhs?(node.left) && mut_pure_arith_rhs?(node.right)
  if k == :unary_op
    return mut_pure_arith_rhs?(node.operand)
  false

-> mut_walk_expr(node, assigned, dead)
  # expression position: operands of arithmetic/comparisons are plain reads
  if node == nil || !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  if k == :var
    return nil
  if k == :binary_op
    mut_walk_expr(node.left, assigned, dead)
    mut_walk_expr(node.right, assigned, dead)
    return nil
  if k == :unary_op
    mut_walk_expr(node.operand, assigned, dead)
    return nil
  if k == :int
    return nil
  # anything else in operand position (calls, indexing, interpolation…)
  # retains-or-escapes as far as this analysis is concerned
  mut_mark_all_dead(node, dead)
  nil

-> mut_walk_stmts(body, assigned, dead, seeds, depth)
  if body == nil
    return nil
  n_body = body.size()
  last_idx = n_body - 1
  i = 0
  while i < n_body
    if dead["__scope_poisoned__"] == true
      return nil
    st = body[i]
    if st == nil || !is_ast_node?(st)
      i += 1
      next
    k = ast_kind(st)
    st_val = st.value
    st_tgt = st.target
    # The LAST top-level statement of a body handing the var itself back
    # (implicit `r` or `return r`) is the ownership transfer that ends the
    # scope: nothing follows that could mutate or release the buffer the
    # caller now holds, so it does not disqualify r. Any earlier return, or
    # one nested in control flow, still kills (fail closed).
    if depth == 0 && i == last_idx
      if k == :var
        i += 1
        next
      if k == :return && st_val != nil && is_ast_node?(st_val) && ast_kind(st_val) == :var
        i += 1
        next
      # A final read-only use of the candidate — a non-retaining Core
      # reader (`acc.to_s`, `acc.bit_length`), a print, or a return of such
      # a call — is also an ownership transfer at scope end: no statement
      # follows that could release or mutate the buffer it observes.
      if mut_tail_reader?(st)
        i += 1
        next
    if k == :assign && st_tgt != nil && is_ast_node?(st_tgt) && ast_kind(st_tgt) == :var
      name = st_tgt.name
      if st.type_hint != nil && !(st.type_hint in ("big" "bigint" "bignum"))
        dead[name] = true
      if mut_self_compound_rhs?(st_val, name)
        # A self-update does not establish ownership. In particular, a
        # parameter may still be referenced by its caller; only a prior
        # literal-only local seed proves this scope owns the buffer it may
        # later consume.
        if assigned[name] != true
          dead[name] = true
        # the right operand is an ordinary read position
        mut_walk_expr(st_val.right, assigned, dead)
      elsif mut_literal_leaves_only?(st_val)
        assigned[name] = true
        # Word-overwrite admission (below) demands a DOMINATING seed: a
        # direct top-level statement of this body, textually earlier. That
        # proves both ownership of the dying buffer (a parameter's incoming
        # value is caller-owned and must never be consumed) and that the
        # slot is initialized on every path reaching the overwrite — the
        # dest entry READS the old value, a load the user never wrote, so
        # a conditionally-executed seed would let it read an undef slot.
        if depth == 0
          seeds[name] = true
      elsif bigint_word_dest_rhs_shape(st_val, name) != nil
        # Word-overwrite shape (E4 stage 3): `r = a op w` consumes r's OLD
        # value as the op's destination. Admitted only over a dominating
        # literal seed; the RHS operands are ordinary read positions
        # (leaves exclude the target itself).
        if seeds[name] != true
          dead[name] = true
        mut_walk_expr(st_val, assigned, dead)
      elsif seeds[name] == true && ast_kind(st_val) in (:binary_op :unary_op) && mut_pure_arith_rhs?(st_val)
        # Loop-carried overwrite (E4 stage 4): `r = <arithmetic>` where every
        # leaf is a literal or a plain var read. The dominating literal seed
        # proves this scope owns whatever r held, and a pure arithmetic RHS
        # only reaches BigInt runtime entries, which shared-mark any operand
        # alias they hand back. r's OLD value is therefore dead once the RHS
        # has been computed and lowering releases it (assign.w). Reads of r
        # inside the RHS are ordinary operand positions.
        mut_walk_expr(st_val, assigned, dead)
      else
        dead[name] = true
        # A bare-var RHS is a plain slot copy — an alias minted with NO
        # runtime entry involved, so no shared mark can guard it. The
        # SOURCE var dies too (`y = r` then `r += 1` must not move y).
        if st_val != nil && is_ast_node?(st_val) && ast_kind(st_val) == :var
          dead[st_val.name] = true
        mut_walk_expr(st_val, assigned, dead)
    elsif k == :compound_assign && st_tgt != nil && is_ast_node?(st_tgt) && ast_kind(st_tgt) == :var
      name = st_tgt.name
      if st.op in (:PLUS :MINUS :STAR :SLASH :PERCENT :AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT)
        # Multiplication and division join once their mutating entries make
        # every identity return dying-receiver-owned or shared-marked, the
        # same invariant that admits PLUS/MINUS.
        if assigned[name] != true
          dead[name] = true
        mut_walk_expr(st_val, assigned, dead)
      else
        # any other compound op keeps failing closed
        dead[name] = true
        mut_walk_expr(st_val, assigned, dead)
    elsif k == :while
      mut_walk_expr(st.condition, assigned, dead)
      mut_walk_stmts(st.body, assigned, dead, seeds, depth + 1)
    elsif k == :if
      mut_walk_expr(st.condition, assigned, dead)
      mut_walk_stmts(st.then_body, assigned, dead, seeds, depth + 1)
      mut_walk_stmts(st.else_body, assigned, dead, seeds, depth + 1)
      elsifs = st.elsif_clauses
      if elsifs != nil
        n_elsifs = elsifs.size()
        j = 0
        while j < n_elsifs
          clause = elsifs[j]
          mut_walk_expr(clause[0], assigned, dead)
          mut_walk_stmts(clause[1], assigned, dead, seeds, depth + 1)
          j += 1
    elsif k in (:binary_op :unary_op :not :and :or)
      # A pure-arithmetic expression statement (commonly the implicit
      # return, `r % m`): its RESULT is fresh-or-caller-owned, and its
      # operands are plain reads. A BARE var in tail position does NOT
      # land here (:var is not in this list) — it falls to the kill arm
      # below, because returning the var itself hands out an alias.
      mut_walk_expr(st, assigned, dead)
    else
      # statements this walker does not model (calls, puts, returns,
      # blocks, nested defs, stores…) kill every var they mention
      mut_mark_all_dead(st, dead)
    i += 1
  nil

-> has_mut_accumulator_seed?(body, raw_int_candidates, declared_types, assign_counts)
  if body == nil
    return false
  n_body = body.size()
  i = 0
  while i < n_body
    st = body[i]
    if st != nil && is_ast_node?(st)
      k = ast_kind(st)
      if k == :assign
        st_tgt = st.target
        if st_tgt != nil && is_ast_node?(st_tgt) && ast_kind(st_tgt) == :var
          name = st_tgt.name
          if (raw_int_candidates == nil || raw_int_candidates[name] != true) && (declared_types == nil || declared_types[name] == nil || is_bigint_type(declared_types[name])) && (assign_counts == nil || (assign_counts[name] != nil && assign_counts[name] > 1))
            if mut_literal_leaves_only?(st.value)
              return true
      elsif k == :while
        if has_mut_accumulator_seed?(st.body, raw_int_candidates, declared_types, assign_counts)
          return true
      elsif k == :if
        if has_mut_accumulator_seed?(st.then_body, raw_int_candidates, declared_types, assign_counts) || has_mut_accumulator_seed?(st.else_body, raw_int_candidates, declared_types, assign_counts)
          return true
        elsifs = st.elsif_clauses
        if elsifs != nil
          n_elsifs = elsifs.size()
          j = 0
          while j < n_elsifs
            if has_mut_accumulator_seed?(elsifs[j][1], raw_int_candidates, declared_types, assign_counts)
              return true
            j += 1
    i += 1
  false

-> mut_accumulator_candidates(body, raw_int_candidates = nil, declared_types = nil, assign_counts = nil)
  # Reproducible performance control: production/default compilation keeps
  # mutate-if-unique enabled, while the BigInt loop A/B can force ordinary
  # immutable result churn from the same source program.
  if env("TUNGSTEN_BIGINT_MUTATE_UNIQUE") == "0"
    return {}
  if !has_mut_accumulator_seed?(body, raw_int_candidates, declared_types, assign_counts)
    return {}
  assigned = {}
  dead = {}
  mut_walk_stmts(body, assigned, dead, {}, 0)
  result = {}
  if dead["__scope_poisoned__"] == true
    return result
  assigned.keys().each -> (name)
    # A raw-promoted local (raw_int_candidate_map) or explicitly machine-typed
    # local (declared_types) lives in a machine-int slot; the mutate-if-unique
    # and sum-chunk seams read and write the same slot as a boxed WValue. Both
    # analyses claiming one var (`n = 0; while …; n += a[z]; …; k * 8 - n` or
    # `## u64: steps; steps = 0; while …; steps += 1`) stored a raw 0 that the
    # chunk flush then added as nil. Raw promotion and declared machine types
    # win: only untyped boxed locals or explicit `## big` locals qualify.
    if dead[name] != true && (raw_int_candidates == nil || raw_int_candidates[name] != true) && (declared_types == nil || declared_types[name] == nil || is_bigint_type(declared_types[name]))
      result[name] = true
  result

# ==== Sum-chunk detection (E4 stage 1.5) ====
#
# A while loop qualifies for chunked accumulation when a mut-candidate var
# r is touched ONLY by direct-body `r = r ± e` / `r ±= e` statements whose
# addends are int-shaped (evaluable as raw i64) and don't read r. The
# transform keeps a raw i64 partial sum in a register/slot and flushes it
# into r with ONE boxed mut-add per ~2^63 of accumulated magnitude — the
# per-iteration cost degrades to a fused add+overflow-flag check.
# Everything else about r (reads in the condition, other statements,
# unknown constructs) rejects, using the same fail-closed collector as
# the candidate walker.

-> sum_chunk_accum_stmt_var(st)
  # returns the accumulated var name if st is a qualifying accumulation
  if st == nil || !is_ast_node?(st)
    return nil
  k = ast_kind(st)
  st_tgt = st.target
  if k == :compound_assign && st_tgt != nil && is_ast_node?(st_tgt) && ast_kind(st_tgt) == :var && st.op in (:PLUS :MINUS)
    return st_tgt.name
  if k == :assign && st_tgt != nil && is_ast_node?(st_tgt) && ast_kind(st_tgt) == :var
    v = st.value
    if v != nil && is_ast_node?(v) && ast_kind(v) == :binary_op && v.op in (:PLUS :MINUS)
      vleft = v.left
      st_tgt_name = st_tgt.name
      if vleft != nil && is_ast_node?(vleft) && ast_kind(vleft) == :var && vleft.name == st_tgt_name
        return st_tgt_name
  nil

-> sum_chunk_addend(st)
  if ast_kind(st) == :compound_assign
    return st.value
  st.value.right

-> sum_chunk_var(node, mut_accumulators, declared_types, mod)
  nbody = node.body
  if mut_accumulators == nil || mut_accumulators.size() == 0 || nbody == nil
    return nil
  # gather accumulation counts per var over direct body statements
  counts = {}
  n_nbody = nbody.size()
  ncond = node.condition
  i = 0
  while i < n_nbody
    nm = sum_chunk_accum_stmt_var(nbody[i])
    if nm != nil
      old_c = counts[nm]
      if old_c == nil
        old_c = 0
      counts[nm] = old_c + 1
    i += 1
  candidates = counts.keys()
  n_candidates = candidates.size()
  ci = 0
  while ci < n_candidates
    name = candidates[ci]
    ci += 1
    if mut_accumulators[name] != true
      next
    if declared_types != nil && declared_types[name] != nil && !is_bigint_type(declared_types[name])
      next
    ok = true
    refs = {}
    # the condition must not read r
    mut_mark_all_dead(ncond, refs)
    if refs[name] == true || refs["__scope_poisoned__"] == true
      next
    j = 0
    while j < n_nbody
      st = nbody[j]
      j += 1
      if sum_chunk_accum_stmt_var(st) == name
        addend = sum_chunk_addend(st)
        if !int_shaped_node?(addend, declared_types, mod)
          ok = false
          break
        arefs = {}
        mut_mark_all_dead(addend, arefs)
        if arefs[name] == true || arefs["__scope_poisoned__"] == true
          ok = false
          break
      else
        srefs = {}
        mut_mark_all_dead(st, srefs)
        if srefs[name] == true || srefs["__scope_poisoned__"] == true
          ok = false
          break
    if ok
      return name
  nil

# ==== Rotation-shape detection (E4 stage 2) ====
#
# The Fibonacci-style triple inside a while body:
#     t = a + b
#     a = b
#     b = t
# rotates values: old-a provably DIES at the group (nothing reads it
# after the first statement), so the sum may be computed into its buffer
# (w_bigint_add_dest) and the steady state allocates nothing.
#
# Fail-closed proof obligations, all checked here:
#   * the three statements are ADJACENT and in this exact data-flow shape
#     (t = a + b / a = b / b = t, with t, a, b three distinct plain vars);
#   * a, b, t are referenced NOWHERE else in the loop body or condition
#     (any other read of a could observe the clobbered buffer; any alias
#     store escapes it) — checked with the same mut_mark_all_dead
#     collector, so unknown constructs poison the proof;
#   * none of the three is a mut/sum-chunk candidate elsewhere (the
#     transforms must not stack on the same var).
# Returns {t:, a:, b:, index:} for the first qualifying triple, or nil.

-> rotation_triple_at(body, i)
  if i + 2 >= body.size()
    return nil
  s1 = body[i]
  s2 = body[i + 1]
  s3 = body[i + 2]
  if s1 == nil || s2 == nil || s3 == nil
    return nil
  if !(is_ast_node?(s1) && is_ast_node?(s2) && is_ast_node?(s3))
    return nil
  if !(ast_kind(s1) == :assign && ast_kind(s2) == :assign && ast_kind(s3) == :assign)
    return nil
  s1_tgt = s1.target
  s2_tgt = s2.target
  s3_tgt = s3.target
  if !(ast_kind(s1_tgt) == :var && ast_kind(s2_tgt) == :var && ast_kind(s3_tgt) == :var)
    return nil
  t_name = s1_tgt.name
  a_name = s2_tgt.name
  b_name = s3_tgt.name
  if t_name == a_name || t_name == b_name || a_name == b_name
    return nil
  # s1: t = a + b (either operand order), or t = a - b (E4 stage 4 —
  # strict left orientation: the dying var, s2's target, must be the
  # MINUEND, because the subtract entry computes x - y into old-a's
  # buffer and only the x side may alias that dying destination)
  v1 = s1.value
  if v1 == nil || !is_ast_node?(v1) || ast_kind(v1) != :binary_op
    return nil
  v1_op = v1.op
  if !(v1_op == :PLUS || (v1_op == :MINUS && env("TUNGSTEN_BIGINT_SUB_DEST") != "0"))
    return nil
  v1_left = v1.left
  v1_right = v1.right
  if v1_left == nil || v1_right == nil || !is_ast_node?(v1_left) || !is_ast_node?(v1_right)
    return nil
  if ast_kind(v1_left) != :var || ast_kind(v1_right) != :var
    return nil
  n1 = v1_left.name
  n2 = v1_right.name
  if v1_op == :PLUS
    if !((n1 == a_name && n2 == b_name) || (n1 == b_name && n2 == a_name))
      return nil
  else
    if !(n1 == a_name && n2 == b_name)
      return nil
  # s2: a = b
  s2_val = s2.value
  if s2_val == nil || !is_ast_node?(s2_val) || ast_kind(s2_val) != :var || s2_val.name != b_name
    return nil
  # s3: b = t
  s3_val = s3.value
  if s3_val == nil || !is_ast_node?(s3_val) || ast_kind(s3_val) != :var || s3_val.name != t_name
    return nil
  {t: t_name, a: a_name, b: b_name, index: i, op: v1_op}

-> rotation_shape_spec(node)
  nbody = node.body
  if nbody == nil
    return nil
  n_nbody = nbody.size()
  ncond = node.condition
  i = 0
  while i < n_nbody
    spec = rotation_triple_at(nbody, i)
    if spec != nil
      # isolation: t/a/b referenced nowhere else in body or condition
      refs = {}
      mut_mark_all_dead(ncond, refs)
      spec_idx = spec[:index]
      spec_end = spec_idx + 2
      j = 0
      while j < n_nbody
        if j < spec_idx || j > spec_end
          mut_mark_all_dead(nbody[j], refs)
        j += 1
      if refs["__scope_poisoned__"] != true && refs[spec[:t]] != true && refs[spec[:a]] != true && refs[spec[:b]] != true
        return spec
    i += 1
  nil
