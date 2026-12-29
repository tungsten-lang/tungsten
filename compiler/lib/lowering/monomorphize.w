# Lowering / monomorphize — typed-array specialization and the
# typed-array encoding helpers that drive method specialization.
# Depends on pass_registry.w and types.w.
#
# Includes:
#   - recv_type_variant_tag, mangled_specialized_name (name mangling)
#   - mark_nonescaping_small_arrays + the "is the array used safely?"
#     helpers (escape analysis)
#   - collect_ivar_types / walk_ivar_assigns (per-class ivar typing)
#   - specialize_method, specialize_method_with_inlined_block
#   - inline-yields rewrite (substitute_vars_in_ast, inline_yields_in_ast)
#   - typed_array_element_bits / signed / kernel_suffix
#   - ebits encoding (ebits_symbol_to_int, ebits_arg_to_raw,
#     ebits_const_value, small_array_payload_bytes,
#     typed_array_etype_to_sym)
#
# This file deliberately has no `use` directives — see pass_registry.w.


# Monomorphization name mangling. Maps the receiver type symbol to
# a short, filesystem/symbol-safe variant tag used in the specialized
# function name. `:typed_array_u8` → `"u8"`, `:big_array_f32` → `"big_f32"`.
# Returns nil for non-array types (caller should bail to runtime dispatch).
-> recv_type_variant_tag(t)
  if t == nil
    return nil
  s = t.to_s()
  if s.starts_with?("typed_array_")
    return s.slice(12, s.size() - 12)
  if s == "typed_array"
    return "w64"
  if s.starts_with?("big_array_")
    return "big_" + s.slice(10, s.size() - 10)
  if s == "big_array"
    return "big_w64"
  if s.starts_with?("small_array_")
    return "small_" + s.slice(12, s.size() - 12)
  if s == "small_array"
    return "small_w64"
  nil

# Build the mangled symbol for a specialized method instance.
# Format: __w_<Class>_<method>_<variant> (e.g. __w_Array_each_u8). Mirrors
# class_method_function_name's transformation of `::` → `__` for namespaced
# classes. `mangle_method_name` handles symbol-y characters in the name.
-> mangled_specialized_name(class_name, method_name, recv_type)
  variant = recv_type_variant_tag(recv_type)
  if variant == nil
    return nil
  "__w_" + llvm_safe_name(class_name.gsub(":", "__")) + "_" + mangle_method_name(method_name) + "_" + variant

# v0: single-pass non-recursive escape pre-pass for SmallArray.new.
# Walks a single body (a flat list of statements), finds each assign of
# `var = SmallArray.new(:ebits, size_const)`, then scans the SAME body for
# subsequent uses of var. The classifier is intentionally minimal: each
# subsequent statement must either be a method call on var, an indexing
# of var, a print, or a statement that doesn't reference var at all.
# Anything else — return / ivar-store / call arg / block capture — is
# "unsafe" and the alloc stays on the heap. v0's safety guarantee: when
# in doubt, the alloc goes on the heap (correct).
-> mark_nonescaping_small_arrays(body)
  if body == nil
    return nil
  if type(body) != "Array"
    return nil
  i = 0
  while i < body.size()
    stmt = body[i]
    if is_small_array_new_assign?(stmt)
      var_name = stmt.target.name
      if all_subsequent_uses_safe?(body, i + 1, var_name)
        stmt.value.stack_safe = true
    i += 1
  nil

-> is_small_array_new_assign?(stmt)
  if !is_ast_node?(stmt)
    return false
  if ast_kind(stmt) != :assign
    return false
  if stmt.target == nil
    return false
  if ast_kind(stmt.target) != :var
    return false
  val = stmt.value
  if val == nil
    return false
  if ast_kind(val) != :call
    return false
  if val.name != "new"
    return false
  recv = val.receiver
  if recv == nil
    return false
  if recv.name != "SmallArray"
    return false
  if val.args == nil
    return false
  if val.args.size() != 2
    return false
  if ebits_const_value(val.args[0]) == nil
    return false
  size_arg = val.args[1]
  if ast_kind(size_arg) != :int
    return false
  if size_arg.value < 0
    return false
  if size_arg.value > 255
    return false
  true

-> all_subsequent_uses_safe?(body, start_idx, var_name)
  i = start_idx
  while i < body.size()
    if !stmt_safe_for_var?(body[i], var_name)
      return false
    i += 1
  true

-> stmt_safe_for_var?(stmt, var_name)
  if stmt == nil
    return true
  if !is_ast_node?(stmt)
    return true
  nt = ast_kind(stmt)
  if nt == :var && stmt.name == var_name
    return false
  if nt == :call
    return call_stmt_safe_for_var?(stmt, var_name)
  if nt == :puts
    return true
  if nt == :print
    return true
  if nt == :assign
    return assign_stmt_safe_for_var?(stmt, var_name)
  if nt == :return
    return !expr_escapes_var?(stmt.value, var_name)
  if nt == :yield
    return !expr_escapes_var?(stmt.value, var_name)
  if nt == :ivar_set
    return !expr_escapes_var?(stmt.value, var_name)
  # Top-level class/trait/method/fn definitions get their own scope and
  # don't auto-capture sibling locals. Safe by construction.
  if nt == :class_def
    return true
  if nt == :module_def
    return true
  if nt == :trait_def
    return true
  if nt == :method_def
    return true
  if nt == :fn_def
    return true
  if nt == :use
    return true
  if nt == :require
    return true
  false

-> stmt_value_is_var?(node, var_name)
  if node == nil
    return false
  if !is_ast_node?(node)
    return false
  if ast_kind(node) != :var
    return false
  node.name == var_name

-> call_stmt_safe_for_var?(stmt, var_name)
  args = stmt.args
  if args != nil
    ai = 0
    while ai < args.size()
      # Recursive, not just a bare-var test: `other.push([s])` and
      # `f(g(s))` leak the pointer just as surely as `other.push(s)`.
      if expr_escapes_var?(args[ai], var_name)
        return false
      ai += 1
  if stmt.block != nil
    return false
  true

-> assign_stmt_safe_for_var?(stmt, var_name)
  target = stmt.target
  if target == nil
    return true
  if ast_kind(target) == :ivar
    return !expr_escapes_var?(stmt.value, var_name)
  if ast_kind(target) == :cvar
    return !expr_escapes_var?(stmt.value, var_name)
  if ast_kind(target) == :var
    # `x = [s]` / `x = {k: s}` store the pointer into a heap structure that
    # outlives the frame — a bare-var test on the value would miss both.
    if expr_escapes_var?(stmt.value, var_name)
      return false
    return true
  true

# ── Stack-promote non-escaping i32[N] literals to WSmallArray ──────────────
# A `var = i32[N]` (typed_array_new) with a compile-time size 0..255 and a
# packable element type lowers to a heap WArray by default. When the local
# provably (a) never escapes — never passed as a call arg, returned, yielded,
# stored in an ivar/cvar/another var, or captured by a block — and (b) is never
# resized or sliced (only `[]` with an index, `[]=`, `size`, `length` on it;
# `push`/`<<`/etc. are blocked, matching WSmallArray's frozen contract), we stack-allocate it instead
# (small_array_alloca). infer_type + lower_typed_array_new share
# `typed_array_new_stack_promoted?` so the element-access ops (small vs typed)
# always match the allocation. Candidates inside a loop/block are skipped: an
# alloca whose address escapes into the boxed pointer can't be hoisted, so one
# in a loop body would grow the stack per iteration.
-> small_array_etype_to_sym(etype)
  case etype
  when "u4" then :small_array_u4
  when "i4" then :small_array_i4
  when "u8" then :small_array_u8
  when "i8" then :small_array_i8
  when "u16" then :small_array_u16
  when "i16" then :small_array_i16
  when "u32" then :small_array_u32
  when "i32" then :small_array_i32
  when "u64" then :small_array_u64
  when "i64" then :small_array_i64
  when "f32" then :small_array_f32
  when "f64" then :small_array_f64
  when "f16" then :small_array_f16
  when "bf16" then :small_array_bf16
  when "w64" then :small_array_w64
  else nil

# Max element count a typed-array literal may hold on the stack (headerless).
# Auto-promoted `i32[N]` literals stay conservative (255) so a stray large
# literal can't blow the stack. The explicit `SmallArray<T, N>` form (marked
# with :stack_explicit by rewrite_smallarray_ctor_node) is an opt-in request for
# a bigger fixed-size stack buffer, so it's allowed up to 4096 — the headerless
# raw `[N x T]` alloca has no header, so there's no u8-size limit to respect.
-> stack_size_cap(node)
  if ast_get(node, :stack_explicit) == true
    return 4096
  255

# Shared predicate: is this typed_array_new node cleared for stack promotion?
# Used by both infer_type (type = small_array_*) and lower_typed_array_new
# (alloca), so they never disagree.
-> typed_array_new_stack_promoted?(node)
  if node == nil
    return false
  if node.stack_safe != true
    return false
  et = node.element_type
  if et == nil
    return false
  if small_array_etype_to_sym(et) == nil
    return false
  sz = ast_get(node, :size)
  if sz == nil
    return false
  if !is_ast_node?(sz)
    return false
  if ast_kind(sz) != :int
    return false
  if sz.value < 0 || sz.value > stack_size_cap(node)
    return false
  true

-> is_stackable_ta_assign?(stmt)
  if !is_ast_node?(stmt)
    return false
  if ast_kind(stmt) != :assign
    return false
  tgt = stmt.target
  if tgt == nil || !is_ast_node?(tgt) || ast_kind(tgt) != :var
    return false
  val = stmt.value
  if val == nil || !is_ast_node?(val)
    return false
  vk = ast_kind(val)
  if vk != :typed_array_new && vk != :typed_array
    return false
  et = val.element_type
  if et == nil || small_array_etype_to_sym(et) == nil
    return false
  sz = ast_get(val, :size)
  if sz == nil || !is_ast_node?(sz) || ast_kind(sz) != :int
    return false
  if sz.value < 0 || sz.value > stack_size_cap(val)
    return false
  true

# Collect stackable candidates in this scope. Skips anything inside a loop or
# block body (alloca-in-loop would grow the stack). Does not descend into nested
# method/fn definitions — those are separate scopes.
-> collect_ta_candidates(node, in_loop, out, nested_scopes, skip_core = false, skip_paths = nil)
  if node == nil
    return nil
  if type(node) == "Array"
    i = 0
    while i < node.size()
      collect_ta_candidates(node[i], in_loop, out, nested_scopes, skip_core, skip_paths)
      i += 1
    return nil
  if !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  if k in (:int :string :symbol :bool :nil_val :float :var :ivar :cvar :gvar :self_ref :class_ref :break :next :param)
    return nil
  if k == :method_def || k == :fn_def
    sp = skip_paths != nil ? ast_get(node, :source_path) : nil
    if !(skip_core && definition_from_core?(node)) && !(sp != nil && skip_paths[sp] == true)
      nested_scopes.push(ast_get(node, :body))
    return nil
  if k in (:class_def :module_def :trait_def)
    if skip_core && definition_from_core?(node)
      return nil
    if skip_paths != nil && skip_paths[ast_get(node, :source_path)] == true
      return nil
  if !in_loop && is_stackable_ta_assign?(node)
    out.push({var: node.target.name, node: node.value})
  child_loop = in_loop
  if k == :while || k == :until || k == :loop || k == :for
    child_loop = true
  ch = ast_children(node)
  j = 0
  while j < ch.size()
    c = ch[j]
    ci_loop = child_loop
    if is_ast_node?(c) && ast_kind(c) == :block
      ci_loop = true
    collect_ta_candidates(c, ci_loop, out, nested_scopes, skip_core, skip_paths)
    j += 1
  nil

# Every reference to var_name in the scope must be either its single defining
# assignment or the receiver of a scalar read/write, size or length.
-> typed_array_var_stack_safe?(scope_body, var_name, top_level = false)
  st = {ok: true, assigns: 0, any_recv_call: false}
  # A top-level local is a global that functions and methods read too (`TA =
  # i32[8]` read as `TA ## i32[]` inside a typed fn). Those readers see the
  # typed-array layout, not the SmallArray one, so any mention inside a nested
  # definition is an escape.
  if top_level
    st[:see_defs] = true
  walk_escape_uses(scope_body, var_name, st)
  st[:ok] && st[:assigns] == 1

# Does `var_name` escape anywhere inside this expression? Used by the
# SmallArray.new pass to vet a call argument / assigned value, where a bare
# mention leaks the pointer. A call like `s.size` is safe, but a range
# subscript retains the receiver as a view's backing storage.
-> expr_escapes_var?(node, var_name)
  st = {ok: true, assigns: 0, any_recv_call: true}
  walk_escape_uses(node, var_name, st)
  st[:ok] == false

# Conservative escape walker shared by both stack-promotion passes.
#
#   st[:ok]            — cleared the instant an escaping mention is seen
#   st[:assigns]       — number of assignments whose target IS the var
#   st[:any_recv_call] — true allows other receiver calls on frozen SmallArray.
#                        Both passes reject range subscripts.
#
# EVERY other appearance of the var is treated as an escape: a bare mention
# (statement position, implicit return, `return e`), a call ARGUMENT, an
# element of an array or hash literal, an alias assignment, a block/closure
# capture, an ivar/cvar store. A missed promotion costs one heap allocation;
# a wrong promotion boxes a pointer into a frame that is about to be reclaimed.
#
# Traversal is deliberately NOT ast_children-based. ast_children keeps only the
# values for which is_ast_node? holds, so nested child-lists are dropped whole:
# hash_literal `entries` and if `elsif_clauses` hold W_PACKED_BODY refs, which
# `type()` reports as "Array" but which are not AST nodes. That blind spot is
# exactly how `{ "arr": e }` hid an escape and handed out a dangling stack
# pointer. Here every schema slot is visited and every nested Array descended,
# and an unknown node kind fails closed.
-> walk_escape_uses(node, var_name, st)
  if node == nil
    return nil
  if st[:ok] == false
    return nil
  if !is_ast_node?(node)
    if type(node) == "Array"
      i = 0
      while i < node.size()
        walk_escape_uses(node[i], var_name, st)
        i += 1
    return nil
  k = ast_kind(node)
  if k in (:int :string :symbol :bool :nil_val :float :ivar :cvar :gvar :self_ref :class_ref :break :next :param)
    return nil
  # A nested definition opens its own scope and cannot see this frame's locals.
  if k == :method_def || k == :fn_def
    if st[:see_defs] != true
      return nil
    saved_in_def = st[:in_block]
    st[:in_block] = true
    dkid = kind_id_table[k]
    dkeys = dkid == nil ? nil : slab_keys_table[dkid]
    if dkeys == nil
      st[:ok] = false
      return nil
    dj = 0
    while dj < dkeys.size()
      walk_escape_uses(ast_get(node, dkeys[dj]), var_name, st)
      dj += 1
    st[:in_block] = saved_in_def
    return nil
  if k == :assign
    tgt = node.target
    if tgt != nil && is_ast_node?(tgt) && ast_kind(tgt) == :var && tgt.name == var_name
      st[:assigns] = st[:assigns] + 1
      walk_escape_uses(node.value, var_name, st)
      return nil
  if k == :call
    recv = node.receiver
    if recv != nil && is_ast_node?(recv) && ast_kind(recv) == :var && recv.name == var_name
      nm = node.name
      # A safe receiver method (`[]`/`[]=`/size/length, or any when
      # any_recv_call) keeps the var stack-local — UNLESS the call sits inside a
      # closure/block body (st[:in_block]), where referencing the var CAPTURES
      # it: the closure can outlive the frame, so the var must escape to the heap.
      # `v = a[1..2]` is a view into the array, so it needs the heap as well.
      sliced = nm == "[]" && node.args != nil && node.args.size() == 1 && range_index?(node.args[0])
      if !sliced && st[:in_block] != true && (st[:any_recv_call] == true || nm == "[]" || nm == "[]=" || nm == "size" || nm == "length")
        walk_escape_uses(node.args, var_name, st)
        walk_escape_uses(node.block, var_name, st)
        return nil
      st[:ok] = false
      return nil
  if k == :var && node.name == var_name
    st[:ok] = false
    return nil
  # A block/closure literal captures enclosing locals. Walk its body with
  # in_block set so ANY reference to var_name inside (even a safe receiver call)
  # counts as an escaping capture. Restore the flag afterward so sibling uses
  # outside the closure are judged normally.
  if k == :block
    saved_in_block = st[:in_block]
    st[:in_block] = true
    bkid = kind_id_table[k]
    if bkid != nil
      bkeys = slab_keys_table[bkid]
      if bkeys != nil
        bj = 0
        while bj < bkeys.size()
          walk_escape_uses(ast_get(node, bkeys[bj]), var_name, st)
          bj += 1
    st[:in_block] = saved_in_block
    return nil
  kid = kind_id_table[k]
  if kid == nil
    st[:ok] = false
    return nil
  keys = slab_keys_table[kid]
  if keys == nil
    st[:ok] = false
    return nil
  j = 0
  while j < keys.size()
    walk_escape_uses(ast_get(node, keys[j]), var_name, st)
    j += 1
  nil

# Entry: process a scope's statement list, then recurse into nested fn bodies.
-> mark_stackable_typed_arrays(scope_body, skip_core = false, skip_paths = nil, top_level = true)
  if scope_body == nil
    return nil
  if type(scope_body) != "Array"
    return nil
  cands = []
  nested_scopes = []
  collect_ta_candidates(scope_body, false, cands, nested_scopes, skip_core, skip_paths)
  ci = 0
  while ci < cands.size()
    c = cands[ci]
    if typed_array_var_stack_safe?(scope_body, c[:var], top_level)
      c[:node].stack_safe = true
    ci += 1
  si = 0
  while si < nested_scopes.size()
    mark_stackable_typed_arrays(nested_scopes[si], false, nil, false)
    si += 1
  nil

-> clone_two_level_hash(src)
  out = {}
  if src == nil
    return out
  outer = src.keys()
  oi = 0
  while oi < outer.size()
    ok = outer[oi]
    sub = src[ok]
    sub_copy = {}
    if sub != nil
      inner = sub.keys()
      ii = 0
      while ii < inner.size()
        ik = inner[ii]
        sub_copy[ik] = sub[ik]
        ii += 1
    out[ok] = sub_copy
    oi += 1
  out

# Gap #2: walk every method body of every class, find ivar
# assignments, and record the inferred RHS type into mod[:ivar_types]
# [class_name][ivar_name]. Conflicting types across writes mark the ivar
# unknown (recorded as nil so dispatch bails to runtime). Pre-pass: runs
# AFTER all class methods are registered, BEFORE the lowering pass starts.
-> collect_ivar_types(mod)
  core_prepass = mod[:incremental_core_cache_hit] == true && mod[:incremental_core_cache_entry] != nil ? mod[:incremental_core_cache_entry][:core_prepass] : nil
  ivar_types = core_prepass != nil && core_prepass[:ivar_types] != nil ? clone_two_level_hash(core_prepass[:ivar_types]) : {}
  ivar_conflicts = core_prepass != nil && core_prepass[:ivar_conflicts] != nil ? clone_two_level_hash(core_prepass[:ivar_conflicts]) : {}
  skip_core_methods = core_prepass != nil && core_prepass[:ivar_types] != nil
  ast_keys = mod[:class_method_asts].keys()
  prev_cname = nil
  prev_ast = nil
  ki = 0
  while ki < ast_keys.size()
    key = ast_keys[ki]
    dot_idx = key.index(".")
    cname = key.slice(0, dot_idx)
    method_ast = mod[:class_method_asts][key]
    if ivar_types[cname] == nil
      ivar_types[cname] = {}
      ivar_conflicts[cname] = {}
    if !(skip_core_methods && definition_from_core?(method_ast)) && !(cname == prev_cname && method_ast == prev_ast)
      prev_cname = cname
      prev_ast = method_ast
      record_ivar_param_types(method_ast, cname, ivar_types, ivar_conflicts)
      walk_ivar_assigns(method_ast.body, cname, ivar_types, ivar_conflicts, mod)
    ki += 1
  propagate_accessor_ivar_types(mod, ivar_types, ivar_conflicts, skip_core_methods)
  # Conflicted ivars get nil-marked so the dispatch lookup bails cleanly.
  conflict_keys = ivar_conflicts.keys()
  ck = 0
  while ck < conflict_keys.size()
    cname = conflict_keys[ck]
    inner_keys = ivar_conflicts[cname].keys()
    ik = 0
    while ik < inner_keys.size()
      ivar_types[cname][inner_keys[ik]] = nil
      ik += 1
    ck += 1
  mod[:ivar_types] = ivar_types
  if mod[:incremental_core_cache_status] == :miss
    if mod[:core_prepass_snapshot] == nil
      mod[:core_prepass_snapshot] = {}
    core_it = {}
    core_ic = {}
    ckeys = mod[:known_classes].keys()
    ci = 0
    while ci < ckeys.size()
      cn = ckeys[ci]
      cnode = mod[:known_classes][cn]
      if cnode != nil && is_ast_node?(cnode) && definition_from_core?(cnode)
        if ivar_types[cn] != nil
          core_it[cn] = ivar_types[cn]
        if ivar_conflicts[cn] != nil
          core_ic[cn] = ivar_conflicts[cn]
      ci += 1
    mod[:core_prepass_snapshot][:ivar_types] = clone_two_level_hash(core_it)
    mod[:core_prepass_snapshot][:ivar_conflicts] = clone_two_level_hash(core_ic)
  collect_exact_source_ivar_types(mod)
  collect_confirmed_typed_array_ivars(mod, ivar_types, ivar_conflicts)

# Return true when `node` may return from the constructor or expose `self`
# (a `self` reference, a call on `self`, a bare call to an instance method of
# `cname`, or a closure/goroutine that could capture `self`). Used to prove
# that an ivar assignment in `new` runs before any method can read the ivar.
-> ctor_expr_may_return_or_observe_self?(node, cname, mod)
  if node == nil
    return false
  if type(node) == "Array"
    ai = 0
    while ai < node.size()
      if ctor_expr_may_return_or_observe_self?(node[ai], cname, mod)
        return true
      ai += 1
    return false
  if !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k in (:return :return_nil :self_ref :block :go :super_call :yield)
    return true
  if k == :call
    recv = node.receiver
    if recv == nil
      if class_has_instance_method?(mod, cname, node.name)
        return true
    elsif is_ast_node?(recv) && ast_kind(recv) == :self_ref
      return true
  children = ast_children_nested(node)
  ci = 0
  while ci < children.size()
    if ctor_expr_may_return_or_observe_self?(children[ci], cname, mod)
      return true
    ci += 1
  false

# Walk top-level statements of a constructor body and record every ivar name
# guaranteed to be assigned before any `return` or `self`-observing operation.
# Returns false when scanning halted due to `return` or `self` observation.
-> collect_ctor_guaranteed_ivars(stmts, cname, mod, assigned)
  if stmts == nil
    return true
  i = 0
  n = stmts.size()
  while i < n
    st = stmts[i]
    if is_ast_node?(st)
      sk = ast_kind(st)
      if sk == :assign && st.target != nil && is_ast_node?(st.target) && ast_kind(st.target) == :ivar
        if ctor_expr_may_return_or_observe_self?(st.value, cname, mod)
          return false
        assigned[st.target.name] = true
      elsif sk == :raise
        # A raise aborts construction; the object is never returned.
        nil
      elsif sk in (:return :return_nil)
        return false
      elsif sk == :if
        if ctor_expr_may_return_or_observe_self?(st.condition, cname, mod)
          return false
        tb = st.then_body
        eb = st.else_body
        elsifs = st.elsif_clauses
        if (elsifs == nil || elsifs.size() == 0) && tb != nil && eb != nil && eb.size() > 0
          t_set = {}
          e_set = {}
          t_ok = collect_ctor_guaranteed_ivars(tb, cname, mod, t_set)
          e_ok = collect_ctor_guaranteed_ivars(eb, cname, mod, e_set)
          if !t_ok || !e_ok
            return false
          tkeys = t_set.keys()
          ti = 0
          while ti < tkeys.size()
            tk = tkeys[ti]
            if e_set[tk] == true
              assigned[tk] = true
            ti += 1
        else
          if ctor_expr_may_return_or_observe_self?(st, cname, mod)
            return false
      else
        if ctor_expr_may_return_or_observe_self?(st, cname, mod)
          return false
    i += 1
  true

# Record any ivar written via compound_assign or multi_assign (which bypasses
# walk_ivar_assigns's simple `:assign` check).
-> collect_unsafe_ivar_writes(node, cname, unsafe)
  if node == nil
    return nil
  if is_ast_node?(node)
    nt = ast_kind(node)
    if nt == :compound_assign && node.target != nil && is_ast_node?(node.target) && ast_kind(node.target) == :ivar
      unsafe[cname + "#" + node.target.name] = true
    elsif nt == :multi_assign
      targets = node.targets
      if targets != nil
        ti = 0
        while ti < targets.size()
          t = targets[ti]
          if is_ast_node?(t) && ast_kind(t) == :ivar
            unsafe[cname + "#" + t.name] = true
          ti += 1
    children = ast_children_nested(node)
    ci = 0
    while ci < children.size()
      collect_unsafe_ivar_writes(children[ci], cname, unsafe)
      ci += 1
  elsif type(node) == "Array"
    ai = 0
    while ai < node.size()
      collect_unsafe_ivar_writes(node[ai], cname, unsafe)
      ai += 1
  nil

# Sound subset of `mod[:ivar_types]`: ivars that are provably non-nil typed
# arrays of a single concrete element width in every non-constructor method
# of a sealed (no superclass/subclass, no custom static `.new`) class.
# Requires:
#   1. No inheritance edge on `cname` and no static `.new` override;
#   2. Every write in `cname` agrees on one concrete `is_typed_array_type?`
#      (no conflicts, no untyped writes, no compound/multi-assign writes);
#   3. Every `new` constructor of `cname` unconditionally initializes the ivar
#      (via a typed `@ivar` param or straight-line assignment) before any
#      `return` or `self`-observing operation.
-> collect_confirmed_typed_array_ivars(mod, ivar_types, ivar_conflicts)
  core_prepass = mod[:incremental_core_cache_hit] == true && mod[:incremental_core_cache_entry] != nil ? mod[:incremental_core_cache_entry][:core_prepass] : nil
  confirmed = core_prepass != nil && core_prepass[:confirmed_typed_array_ivars] != nil ? clone_two_level_hash(core_prepass[:confirmed_typed_array_ivars]) : {}
  skip_core_methods = core_prepass != nil && core_prepass[:confirmed_typed_array_ivars] != nil
  inheritance_classes = {}
  super_names = mod[:class_super_names]
  if super_names != nil
    child_names = super_names.keys()
    si = 0
    while si < child_names.size()
      child_name = child_names[si]
      super_name = super_names[child_name]
      if super_name != nil
        inheritance_classes[child_name] = true
        inheritance_classes[super_name] = true
      si += 1

  # Identify only classes that actually have at least one concrete typed-array
  # ivar candidate before scanning method bodies or constructors. Programs
  # without typed-array ivars (e.g. the compiler itself) skip the AST walk.
  candidate_classes = {}
  it_cnames = ivar_types.keys()
  iti = 0
  while iti < it_cnames.size()
    cn = it_cnames[iti]
    if inheritance_classes[cn] != true && mod[:class_static_new][cn] == nil && known_static_method_for(mod, cn + ".new") == nil
      c_ivars = ivar_types[cn]
      if c_ivars != nil && c_ivars.size() > 0
        ik = c_ivars.keys()
        ii = 0
        while ii < ik.size()
          tv = c_ivars[ik[ii]]
          if tv != nil && is_typed_array_type?(tv) && !(tv in (:typed_array :typed_array_bool))
            candidate_classes[cn] = true
            break
          ii += 1
    iti += 1

  # Gather per-class constructor ASTs and unsafe ivar writes only for candidate classes.
  ctors_by_class = {}
  seen_ctor_ast = {}
  unsafe_writes = {}
  if candidate_classes.size() > 0
    ast_keys = mod[:class_method_asts].keys()
    prev_cname = nil
    prev_ast = nil
    ki = 0
    while ki < ast_keys.size()
      key = ast_keys[ki]
      dot_idx = key.index(".")
      cname = key.slice(0, dot_idx)
      if candidate_classes[cname] == true
        mname = key.slice(dot_idx + 1, key.size() - dot_idx - 1)
        method_ast = mod[:class_method_asts][key]
        if !(skip_core_methods && definition_from_core?(method_ast))
          if !(cname == prev_cname && method_ast == prev_ast)
            prev_cname = cname
            prev_ast = method_ast
            mparams = method_ast.params
            if mparams != nil
              mptypes = method_ast.param_types
              mphints = method_ast.type_hints
              mpi = 0
              while mpi < mparams.size()
                mp = mparams[mpi]
                if is_ast_node?(mp) && mp.ivar_assign == true
                  mdecl = (mptypes != nil && mpi < mptypes.size()) ? mptypes[mpi] : nil
                  if mdecl == nil && mphints != nil
                    mdecl = mphints[mp.name]
                  if mdecl == nil || array_hint_element_type(mdecl) == nil
                    unsafe_writes[cname + "#@" + mp.name] = true
                mpi += 1
            collect_unsafe_ivar_writes(method_ast.body, cname, unsafe_writes)
          if mname == "new" || mname.starts_with?("new/")
            if seen_ctor_ast[method_ast] != true
              seen_ctor_ast[method_ast] = true
              list = ctors_by_class[cname]
              if list == nil
                list = []
                ctors_by_class[cname] = list
              list.push(method_ast)
      ki += 1

  untyped = mod[:ivar_untyped_writes]
  if untyped == nil
    untyped = {}

  # Clear any Core-cached entry if a user class later inherited from it.
  if inheritance_classes.size() > 0
    ik = inheritance_classes.keys()
    ii = 0
    while ii < ik.size()
      if confirmed[ik[ii]] != nil
        confirmed[ik[ii]] = nil
      ii += 1

  cnames = ctors_by_class.keys()
  ci = 0
  while ci < cnames.size()
    cname = cnames[ci]
    class_ivars = ivar_types[cname]
    if class_ivars != nil && inheritance_classes[cname] != true && mod[:class_static_new][cname] == nil && known_static_method_for(mod, cname + ".new") == nil
      ctors = ctors_by_class[cname]
      if ctors != nil && ctors.size() > 0
        # Intersect guaranteed ivars across all constructors of `cname`.
        guaranteed = nil
        cti = 0
        while cti < ctors.size()
          ctor_ast = ctors[cti]
          c_set = {}
          # Typed `@ivar` binding params are initialized on constructor entry.
          cparams = ctor_ast.params
          cptypes = ctor_ast.param_types
          cphints = ctor_ast.type_hints
          if cparams != nil && (cptypes != nil || cphints != nil)
            pi = 0
            while pi < cparams.size()
              p = cparams[pi]
              if is_ast_node?(p) && p.ivar_assign == true
                decl = (cptypes != nil && pi < cptypes.size()) ? cptypes[pi] : nil
                if decl == nil && cphints != nil
                  decl = cphints[p.name]
                if decl != nil && array_hint_element_type(decl) != nil
                  c_set["@" + p.name] = true
              pi += 1
          collect_ctor_guaranteed_ivars(ctor_ast.body, cname, mod, c_set)
          if guaranteed == nil
            guaranteed = c_set
          else
            gkeys = guaranteed.keys()
            gi = 0
            while gi < gkeys.size()
              if c_set[gkeys[gi]] != true
                guaranteed[gkeys[gi]] = nil
              gi += 1
          cti += 1
        if guaranteed != nil
          gkeys = guaranteed.keys()
          gi = 0
          while gi < gkeys.size()
            iname = gkeys[gi]
            if guaranteed[iname] == true
              t = class_ivars[iname]
              if t != nil && is_typed_array_type?(t) && !(t in (:typed_array :typed_array_bool))
                if (ivar_conflicts[cname] == nil || ivar_conflicts[cname][iname] != true) && untyped[cname + "#" + iname] != true && unsafe_writes[cname + "#" + iname] != true
                  if confirmed[cname] == nil
                    confirmed[cname] = {}
                  confirmed[cname][iname] = t
            gi += 1
    ci += 1

  mod[:confirmed_typed_array_ivars] = confirmed
  if mod[:incremental_core_cache_status] == :miss && mod[:core_prepass_snapshot] != nil
    core_ct = {}
    ckeys = mod[:known_classes].keys()
    ci = 0
    while ci < ckeys.size()
      cn = ckeys[ci]
      cnode = mod[:known_classes][cn]
      if cnode != nil && is_ast_node?(cnode) && definition_from_core?(cnode) && confirmed[cn] != nil
        core_ct[cn] = confirmed[cn]
      ci += 1
    mod[:core_prepass_snapshot][:confirmed_typed_array_ivars] = clone_two_level_hash(core_ct)
  nil

# Return the fully-qualified class name when `node` constructs an ordinary
# source WObject whose runtime class is exact. Runtime-backed classes, packed
# AST nodes, and source classes with a static `.new` override can all return a
# non-WObject representation, so they are deliberately excluded.
-> normal_source_instance_class?(mod, cname)
  if cname == nil
    return false
  class_node = mod[:known_classes][cname]
  if class_node == nil || !is_ast_node?(class_node) || ast_kind(class_node) != :class_def
    return false
  # These names are intercepted by lower_method_call/runtime construction and
  # produce native handles or packed storage even when their interface is a
  # source class_def. Keep this list aligned with the constructor fast paths.
  if cname in ("Atomic" "Channel" "Mutex" "Thread" "Response" "BigArray" "SmallArray" "ByteArray" "BoolArray")
    return false
  if mod[:builtin_class_names][cname] == true || type_dispatch_key(cname) != nil
    return false
  if mod[:fn_return_types][cname + ".new"] != nil
    return false
  if known_static_method_for(mod, cname + ".new") != nil
    return false
  true

-> resolve_exact_source_class_name(mod, enclosing, name)
  if name == nil
    return nil
  cname = name
  if mod[:known_classes][cname] == nil
    cname = resolve_class_in_namespace(mod, enclosing, name)
  if normal_source_instance_class?(mod, cname)
    return cname
  nil

-> exact_source_class_from_value(node, enclosing, mod)
  if node == nil || !is_ast_node?(node)
    return nil
  if ast_kind(node) == :call && node.name == "new" && node.receiver != nil
    recv = node.receiver
    if is_ast_node?(recv) && ast_kind(recv) in (:var :class_ref)
      return resolve_exact_source_class_name(mod, enclosing, recv.name)
  nil

# This proof is intentionally separate from the general ivar type map above.
# Every write must prove the same exact ordinary source class; an unknown,
# compound, or destructuring write invalidates the fact for the entire class.
# An existing assignment type hint is accepted as the compiler/user contract
# for values recovered from containers (for example Interpreter's own saved
# Environment snapshot).
-> collect_exact_source_ivar_types(mod)
  core_prepass = mod[:incremental_core_cache_hit] == true && mod[:incremental_core_cache_entry] != nil ? mod[:incremental_core_cache_entry][:core_prepass] : nil
  exact_types = core_prepass != nil && core_prepass[:exact_ivar_types] != nil ? clone_two_level_hash(core_prepass[:exact_ivar_types]) : {}
  conflicts = core_prepass != nil && core_prepass[:exact_ivar_conflicts] != nil ? clone_two_level_hash(core_prepass[:exact_ivar_conflicts]) : {}
  skip_core_methods = core_prepass != nil && core_prepass[:exact_ivar_types] != nil
  inheritance_classes = {}
  super_names = mod[:class_super_names]
  if super_names != nil
    child_names = super_names.keys()
    si = 0
    while si < child_names.size()
      child_name = child_names[si]
      super_name = super_names[child_name]
      if super_name != nil
        inheritance_classes[child_name] = true
        inheritance_classes[super_name] = true
      si += 1
  ast_keys = mod[:class_method_asts].keys()
  prev_cname = nil
  prev_ast = nil
  ki = 0
  while ki < ast_keys.size()
    key = ast_keys[ki]
    dot_idx = key.index(".")
    cname = key.slice(0, dot_idx)
    if exact_types[cname] == nil
      exact_types[cname] = {}
      conflicts[cname] = {}
    if inheritance_classes[cname] == true && exact_types[cname] != nil
      exact_types[cname] = {}
    if inheritance_classes[cname] != true
      method_ast = mod[:class_method_asts][key]
      if !(skip_core_methods && definition_from_core?(method_ast)) && !(cname == prev_cname && method_ast == prev_ast)
        prev_cname = cname
        prev_ast = method_ast
        params = method_ast.params
        if params != nil
          pi = 0
          while pi < params.size()
            param = params[pi]
            if param.ivar_assign == true
              record_exact_source_ivar_write(cname, "@" + param.name, nil, exact_types, conflicts)
            pi += 1
        walk_exact_source_ivar_writes(method_ast.body, cname, exact_types, conflicts, mod)
    ki += 1
  mod[:exact_source_ivar_types] = exact_types
  if mod[:incremental_core_cache_status] == :miss && mod[:core_prepass_snapshot] != nil
    core_et = {}
    core_ec = {}
    ckeys = mod[:known_classes].keys()
    ci = 0
    while ci < ckeys.size()
      cn = ckeys[ci]
      cnode = mod[:known_classes][cn]
      if cnode != nil && is_ast_node?(cnode) && definition_from_core?(cnode)
        if exact_types[cn] != nil
          core_et[cn] = exact_types[cn]
        if conflicts[cn] != nil
          core_ec[cn] = conflicts[cn]
      ci += 1
    mod[:core_prepass_snapshot][:exact_ivar_types] = clone_two_level_hash(core_et)
    mod[:core_prepass_snapshot][:exact_ivar_conflicts] = clone_two_level_hash(core_ec)

-> record_exact_source_ivar_write(cname, iname, exact_class, exact_types, conflicts)
  if conflicts[cname][iname] == true
    return nil
  if exact_class == nil
    exact_types[cname][iname] = nil
    conflicts[cname][iname] = true
    return nil
  existing = exact_types[cname][iname]
  if existing != nil && existing != exact_class
    exact_types[cname][iname] = nil
    conflicts[cname][iname] = true
  else
    exact_types[cname][iname] = exact_class
  nil

-> invalidate_exact_source_ivar_targets(targets, cname, exact_types, conflicts)
  if targets == nil
    return nil
  if is_ast_node?(targets)
    if ast_kind(targets) == :ivar
      record_exact_source_ivar_write(cname, targets.name, nil, exact_types, conflicts)
      return nil
    children = ast_children(targets)
    ci = 0
    while ci < children.size()
      invalidate_exact_source_ivar_targets(children[ci], cname, exact_types, conflicts)
      ci += 1
    return nil
  if type(targets) == "Array"
    ti = 0
    while ti < targets.size()
      invalidate_exact_source_ivar_targets(targets[ti], cname, exact_types, conflicts)
      ti += 1
  nil

-> walk_exact_source_ivar_writes(node, cname, exact_types, conflicts, mod)
  if node == nil
    return nil
  if is_ast_node?(node)
    nt = ast_kind(node)
    if nt == :assign && node.target != nil && ast_kind(node.target) == :ivar
      exact_class = exact_source_class_from_value(node.value, cname, mod)
      if exact_class == nil && node.type_hint != nil
        exact_class = resolve_exact_source_class_name(mod, cname, node.type_hint)
      record_exact_source_ivar_write(cname, node.target.name, exact_class, exact_types, conflicts)
    elsif nt == :compound_assign && node.target != nil && ast_kind(node.target) == :ivar
      record_exact_source_ivar_write(cname, node.target.name, nil, exact_types, conflicts)
    elsif nt == :multi_assign
      invalidate_exact_source_ivar_targets(node.targets, cname, exact_types, conflicts)
    if ccall_nobox("w_is_node_extern", node) == 1
      kid = ccall_nobox("w_node_kind_extern", node)
      if kid != nil && kid >= 1 && kid <= KIND_MAX
        offsets = slab_child_offsets_table[kid]
        if offsets != nil
          ci = 0
          n_off = offsets.size()
          while ci < n_off
            walk_exact_source_ivar_writes(ccall_nobox("w_node_field_load", node, offsets[ci]), cname, exact_types, conflicts, mod)
            ci += 1
      return nil
    children = ast_children(node)
    ci = 0
    while ci < children.size()
      walk_exact_source_ivar_writes(children[ci], cname, exact_types, conflicts, mod)
      ci += 1
  elsif type(node) == "Array"
    ai = 0
    while ai < node.size()
      walk_exact_source_ivar_writes(node[ai], cname, exact_types, conflicts, mod)
      ai += 1
  nil

# An `@`-binding parameter with a DECLARED type tells us the ivar's type
# directly: `-> new(@arr, @n) (i64[], i64)` means @arr is an i64[] for the
# life of the object. Only body assignments were consulted before, so an ivar
# that is only ever bound through the constructor stayed untyped -- and an
# untyped ivar container costs a full inline-cache dispatch per element read
# (5.3ns, against 0.06ns for a typed one) at sites like
# `@packed_tokens[@pos]`. The declared type is a contract the compiler
# already enforces at call sites, so it is a sound source. Feeds the same
# conflict table as walk_ivar_assigns: an ivar declared one type here and
# assigned another in a body is nil-marked and bails to dynamic dispatch.
-> record_ivar_param_types(method_ast, cname, ivar_types, ivar_conflicts)
  if method_ast == nil
    return nil
  params = method_ast.params
  ptypes = method_ast.param_types
  phints = method_ast.type_hints
  if params == nil || (ptypes == nil && phints == nil)
    return nil
  if ptypes == nil
    ptypes = []
  pi = 0
  while pi < params.size()
    p = params[pi]
    if is_ast_node?(p) && p.ivar_assign == true
      decl = nil
      if pi < ptypes.size()
        decl = ptypes[pi]
      # Method-level parameter hints are another declaration source:
      # `## f64[9]: elements` followed by `-> new(@elements)`.
      if decl == nil && phints != nil
        decl = phints[p.name]
      if decl != nil
        # Preserve the representation, not merely the surface spelling.
        # Fixed-size declarations such as `f64[9]` and open declarations such
        # as `i64[]` both live in the corresponding typed-array storage class.
        # Recording `:"f64[9]"` here makes lower_ivar lose that fact again as
        # soon as the ivar is copied to a local.
        array_etype = array_hint_element_type(decl)
        itype = array_etype == nil ? normalize_type_symbol(decl) : typed_array_etype_to_sym(array_etype)
        if itype != nil
          iname = "@" + p.name
          existing = ivar_types[cname][iname]
          if existing != nil && existing != itype
            ivar_conflicts[cname][iname] = true
          else
            ivar_types[cname][iname] = itype
    pi += 1

# `@b = h.arr`, where `arr` is a field accessor (`ro`/`rw :arr`) that only one
# class in the program defines and whose ivar has a typed-array type, gives
# @b that type too. Any method of that name on another class (Core included)
# leaves the receiver ambiguous, so the ivar stays untyped. Fills only ivars
# the first pass left untyped and unconflicted.
-> propagate_accessor_ivar_types(mod, ivar_types, ivar_conflicts, skip_core_methods)
  owners = {}
  ast_keys = mod[:class_method_asts].keys()
  ki = 0
  while ki < ast_keys.size()
    key = ast_keys[ki]
    dot_idx = key.index(".")
    if dot_idx != nil
      cname = key.slice(0, dot_idx)
      mname = key.slice(dot_idx + 1, key.size() - dot_idx - 1)
      slash = mname.index("/")
      if slash != nil
        mname = mname.slice(0, slash)
      note_accessor_owner(owners, mname, cname)
    ki += 1
  ckeys = mod[:known_classes].keys()
  ci = 0
  while ci < ckeys.size()
    cn = ckeys[ci]
    cnode = mod[:known_classes][cn]
    if cnode != nil && is_ast_node?(cnode) && ast_kind(cnode) == :class_def && cnode.body != nil
      bi = 0
      while bi < cnode.body.size()
        st = cnode.body[bi]
        if is_ast_node?(st) && ast_kind(st) == :call && st.receiver == nil && (st.name == "ro" || st.name == "rw") && st.args != nil
          ai = 0
          while ai < st.args.size()
            arg = st.args[ai]
            if is_ast_node?(arg) && ast_kind(arg) == :symbol
              note_accessor_owner(owners, arg.value.to_s(), cn)
              # A typed-array field read through the accessor
              owners["@field:" + arg.value.to_s()] = cn
            ai += 1
        bi += 1
    ci += 1
  untyped = mod[:ivar_untyped_writes]
  if untyped == nil
    untyped = {}
  # A target ivar qualifies only if all of its writes are accessor reads of
  # one typed field: count the writes per ivar, then the resolvable ones.
  resolved = {}
  ki = 0
  while ki < ast_keys.size()
    key = ast_keys[ki]
    dot_idx = key.index(".")
    cname = key.slice(0, dot_idx)
    method_ast = mod[:class_method_asts][key]
    if ivar_types[cname] != nil && !(skip_core_methods && definition_from_core?(method_ast))
      walk_accessor_ivar_assigns(method_ast.body, cname, ivar_types, ivar_conflicts, owners, untyped, resolved)
    ki += 1
  rk = resolved.keys()
  ri = 0
  while ri < rk.size()
    entry = resolved[rk[ri]]
    if entry != :conflict
      ivar_types[entry[0]][entry[1]] = entry[2]
      if env("TUNGSTEN_DEBUG_IVAR_PROP") == "1"
        << "ivar-prop " + entry[0] + " " + entry[1] + " " + entry[2].to_s()
    ri += 1
  nil

-> note_accessor_owner(owners, mname, cname)
  prev = owners[mname]
  if prev == nil
    owners[mname] = cname
  elsif prev != cname
    owners[mname] = :ambiguous
  nil

-> walk_accessor_ivar_assigns(node, cname, ivar_types, ivar_conflicts, owners, untyped, resolved)
  if node == nil
    return nil
  if is_ast_node?(node)
    if ast_kind(node) == :assign && node.target != nil && ast_kind(node.target) == :ivar && node.type_hint == nil
      iname = node.target.name
      v = node.value
      rkey = cname + "#" + iname
      if ivar_types[cname][iname] == nil && ivar_conflicts[cname][iname] != true
        ft = nil
        if v != nil && is_ast_node?(v) && ast_kind(v) == :call && v.receiver != nil && v.block == nil && (v.args == nil || v.args.size() == 0)
          owner = owners[v.name]
          fkey = owner == nil || owner == :ambiguous ? nil : owner + "#@" + v.name
          if fkey != nil && owners["@field:" + v.name] == owner && ivar_types[owner] != nil && untyped[fkey] != true && ivar_conflicts[owner]["@" + v.name] != true
            ft = ivar_types[owner]["@" + v.name]
            if ft != nil && !is_typed_array_type?(ft)
              ft = nil
        prev = resolved[rkey]
        if ft == nil
          resolved[rkey] = :conflict
        elsif prev == nil
          resolved[rkey] = [cname, iname, ft]
        elsif prev != :conflict && prev[2] != ft
          resolved[rkey] = :conflict
    children = ast_children_nested(node)
    ci = 0
    while ci < children.size()
      walk_accessor_ivar_assigns(children[ci], cname, ivar_types, ivar_conflicts, owners, untyped, resolved)
      ci += 1
  elsif type(node) == "Array"
    ai = 0
    while ai < node.size()
      walk_accessor_ivar_assigns(node[ai], cname, ivar_types, ivar_conflicts, owners, untyped, resolved)
      ai += 1
  nil

# `@buf = h.data ## i32[]` states the ivar's type: element reads in the
# class's methods take the inline typed-array path, as a hinted local does.
-> ivar_assign_hint_type(hint)
  if hint == nil
    return nil
  etype = array_hint_element_type(hint)
  if etype != nil
    return typed_array_etype_to_sym(etype)
  nil

-> walk_ivar_assigns(node, cname, ivar_types, ivar_conflicts, mod)
  if node == nil
    return nil
  t = type(node)
  if is_ast_node?(node)
    if ast_kind(node) == :assign && node.target != nil && ast_kind(node.target) == :ivar
      iname = node.target.name
      itype = ivar_assign_hint_type(node.type_hint)
      if itype == nil
        itype = infer_type(node.value, {}, mod[:fn_return_types], lowering_infer_maps)
      if itype == nil
        # Remember writes of unknown type: accessor propagation only trusts
        # an ivar every write of which is typed.
        uw = mod[:ivar_untyped_writes]
        if uw == nil
          uw = {}
          mod[:ivar_untyped_writes] = uw
        uw[cname + "#" + iname] = true
      if itype != nil
        existing = ivar_types[cname][iname]
        if existing != nil && existing != itype
          ivar_conflicts[cname][iname] = true
        else
          ivar_types[cname][iname] = itype
    if ccall_nobox("w_is_node_extern", node) == 1
      kid = ccall_nobox("w_node_kind_extern", node)
      if kid != nil && kid >= 1 && kid <= KIND_MAX
        offsets = slab_child_offsets_table[kid]
        if offsets != nil
          ci = 0
          n_off = offsets.size()
          while ci < n_off
            walk_ivar_assigns(ccall_nobox("w_node_field_load", node, offsets[ci]), cname, ivar_types, ivar_conflicts, mod)
            ci += 1
      return nil
    children = ast_children(node)
    ci = 0
    while ci < children.size()
      walk_ivar_assigns(children[ci], cname, ivar_types, ivar_conflicts, mod)
      ci += 1
  elsif t == "Array"
    ai = 0
    while ai < node.size()
      walk_ivar_assigns(node[ai], cname, ivar_types, ivar_conflicts, mod)
      ai += 1
  nil

# Build a specialized variant of a user-defined class method,
# with `__self` typed to a concrete array variant. Returns the mangled
# function name so callers can emit a direct call. nil on bail-out
# (method not registered, recv_type unrecognized).
#
# Stub-then-fill recursion: the cache is populated with the mangled name
# *before* the body is lowered. Recursive calls to (class, method, recv_type)
# during body lowering hit the cache and emit a direct call to the same
# mangled symbol — LLVM resolves it once finalization completes.
-> specialize_method(parent_ctx, class_name, method_name, recv_type, call_arity = nil, physical_arg_count = nil)
  mod = parent_ctx[:mod]
  cache_key = class_name + "." + method_name + "." + recv_type.to_s()
  if call_arity != nil
    cache_key = cache_key + "/" + call_arity.to_s()
  cached = mod[:specialized_methods][cache_key]
  if cached != nil
    return cached
  # Resolve the overload whose param count matches the call (e.g. sum vs
  # sum(init)); fall back to the bare-name entry for non-overloaded methods.
  ast = nil
  if call_arity != nil
    ast = mod[:class_method_asts][class_name + "." + method_name + "/" + call_arity.to_s()]
  if ast == nil
    ast = mod[:class_method_asts][class_name + "." + method_name]
  if ast == nil
    return nil
  mangled = mangled_specialized_name(class_name, method_name, recv_type)
  if mangled == nil
    return nil
  if call_arity != nil
    mangled = mangled + "_a" + call_arity.to_s()
  # Cache the stub before lowering — recursive calls during body lowering
  # resolve to this same mangled name, producing a forward reference.
  mod[:specialized_methods][cache_key] = mangled
  cloned = ast_deep_clone(ast)
  override = {fn_name: mangled, self_type: recv_type, source_class: class_name, physical_arg_count: physical_arg_count}
  lower_class_method(parent_ctx, class_name, cloned, override)
  mangled

# Closure-escape inlining (#61) via :yield substitution.
#
# When a trait method's body invokes its block via `:yield(args)` (i.e.
# `&(args)` in source), and the call site supplies a single-expression
# captureless block literal, we can clone the method body and replace
# every :yield node with an inlined copy of the block's body — yield
# args bound to block params via :var → AST substitution. The result
# is a specialized fn that doesn't take the block at all, so the caller
# skips the closure allocation entirely.
#
# Inline conditions (conservative — fall back to closure call on any miss):
#   - block has no captures (block_inline_safe? checks free var set)
#   - block body is a single expression (multi-statement bodies would
#     need an inline `do { ... }` wrapper Tungsten doesn't have)
#   - block has no `return`, `break`, `next` (those would jump to wrong
#     scope after inlining)
-> block_inline_safe?(block, ctx)
  if block == nil || !is_ast_node?(block) || ast_kind(block) != :block
    return false
  body = block.body
  if body == nil || type(body) != "Array" || body.size() != 1
    return false
  if find_captures(block, ctx).size() != 0
    return false
  # Yield-substitution binds the block param to a callee local — one slot.
  # A body that creates an escaping closure (go / bare lambda / Thread.new)
  # capturing it would alias the last yielded value; keep the closure path.
  if block_spawns_escaping_closure?(block)
    return false
  block_has_unsafe_jumps?(body[0]) == false

-> block_has_unsafe_jumps?(node)
  if node == nil
    return false
  t = type(node)
  if !is_ast_node?(node)
    return false
  nt = ast_kind(node)
  if nt in (:return :break :next :rescue)
    return true
  # Don't descend into nested blocks/defs — their returns/breaks belong
  # to a different scope and don't affect the outer block.
  if nt in (:block :def :class_def :method_def)
    return false
  children = ast_children_nested(node)
  i = 0
  while i < children.size()
    if block_has_unsafe_jumps?(children[i])
      return true
    i += 1
  false

# Substitute :var references in a (cloned) AST node according to mapping
# (name → replacement AST). Recursively rewrites; replacement ASTs are
# cloned per occurrence so each reference is independent.
-> substitute_vars_in_ast(node, mapping)
  if node == nil
    return nil
  t = type(node)
  if !is_ast_node?(node)
    return node
  nt = ast_kind(node)
  if nt == :var && mapping.key?(node.name)
    return ast_deep_clone(mapping[node.name])
  # Don't substitute inside nested blocks/defs — they have their own
  # parameter scope.
  if nt in (:block :def :class_def :method_def)
    return node
  kid = kind_id_table[nt]
  if kid == nil
    return node
  schema = slab_offset_table_data[kid]
  if schema == nil
    return node
  ks = schema.keys()
  i = 0
  while i < ks.size()
    k = ks[i]
    v = ast_get(node, k)
    if is_ast_node?(v)
      ast_set(node, k, substitute_vars_in_ast(v, mapping))
    elsif type(v) == "Array"
      # Child-list arrays are immutable once frozen — rebuild and
      # write the whole field back rather than index-assigning into
      # `v` in place (see metal_emitter.w's substitute_children_with_offset
      # for the same fix applied to the schedule-rewrite walkers).
      any_replaced = false
      rebuilt_arr = []
      j = 0
      while j < v.size()
        elt = v[j]
        if is_ast_node?(elt)
          replaced = substitute_vars_in_ast(elt, mapping)
          if replaced != elt
            any_replaced = true
          rebuilt_arr.push(replaced)
        else
          rebuilt_arr.push(elt)
        j += 1
      if any_replaced
        ast_set(node, k, rebuilt_arr)
    i += 1
  node

# Walk a (cloned) AST and replace each :yield node with a clone of the
# block's single-expression body, with block params substituted by the
# yield's args. Stops at nested block/def boundaries (a yield inside a
# nested block refers to the inner block's `&`, not the user's outer one).
-> inline_yields_in_ast(node, block_params, block_body_expr)
  if node == nil
    return nil
  t = type(node)
  if !is_ast_node?(node)
    return node
  nt = ast_kind(node)
  if nt == :yield
    mapping = {}
    args = node.args
    if args == nil
      args = []
    pi = 0
    while pi < block_params.size() && pi < args.size()
      pname = block_params[pi]
      if is_ast_node?(pname)
        pname = pname.name
      mapping[pname] = args[pi]
      pi += 1
    cloned_body = ast_deep_clone(block_body_expr)
    return substitute_vars_in_ast(cloned_body, mapping)
  if nt in (:block :def :class_def :method_def)
    return node
  kid = kind_id_table[nt]
  if kid == nil
    return node
  schema = slab_offset_table_data[kid]
  if schema == nil
    return node
  ks = schema.keys()
  i = 0
  while i < ks.size()
    k = ks[i]
    v = ast_get(node, k)
    if is_ast_node?(v)
      ast_set(node, k, inline_yields_in_ast(v, block_params, block_body_expr))
    elsif type(v) == "Array"
      # Child-list arrays are immutable once frozen — rebuild and
      # write the whole field back rather than index-assigning into
      # `v` in place (see substitute_vars_in_ast above for the same fix).
      any_replaced = false
      rebuilt_arr = []
      j = 0
      while j < v.size()
        elt = v[j]
        if is_ast_node?(elt)
          replaced = inline_yields_in_ast(elt, block_params, block_body_expr)
          if replaced != elt
            any_replaced = true
          rebuilt_arr.push(replaced)
        else
          rebuilt_arr.push(elt)
        j += 1
      if any_replaced
        ast_set(node, k, rebuilt_arr)
    i += 1
  node

# True if a :yield node survives anywhere reachable from this method's body
# (recursing into iteration blocks, but NOT into nested def/method/class
# scopes — a `&` there is that def's own block). Used after the inline-yields
# rewrite to detect a yield the inliner left intact (e.g. map/select's `&(item)`
# nested inside the each-call's block, which the rewrite walks past). When that
# happens, inline specialization is unsound — the block param is stripped from
# the signature but a `&` still references it — so the caller must fall back to
# the closure (non-inline) path.
-> ast_contains_yield?(node)
  if node == nil
    return false
  if !is_ast_node?(node)
    if type(node) == "Array"
      i = 0
      while i < node.size()
        if ast_contains_yield?(node[i])
          return true
        i += 1
    return false
  nt = ast_kind(node)
  if nt == :yield
    return true
  if nt in (:def :class_def :method_def)
    return false
  kid = kind_id_table[nt]
  if kid == nil
    return false
  schema = slab_offset_table_data[kid]
  if schema == nil
    return false
  ks = schema.keys()
  i = 0
  while i < ks.size()
    if ast_contains_yield?(ast_get(node, ks[i]))
      return true
    i += 1
  false

# Specialize a trait method with the call site's literal block
# inlined at every :yield. The specialized fn has the block param removed
# (the closure is no longer needed at runtime). Returns mangled name or
# nil if specialization isn't applicable.
-> specialize_method_with_inlined_block(parent_ctx, class_name, method_name, recv_type, block_node)
  mod = parent_ctx[:mod]
  if mod[:next_inline_block_id] == nil
    mod[:next_inline_block_id] = 0
  inline_id = mod[:next_inline_block_id]
  mod[:next_inline_block_id] = inline_id + 1
  ast = mod[:class_method_asts][class_name + "." + method_name]
  if ast == nil
    return nil
  # Inlining only knows how to replace :yield nodes. A method with an
  # explicit named `&block` may invoke it as a local closure (`block(item)`),
  # which is deliberately not represented as :yield. Stripping that block
  # parameter would leave the closure call reading a nonexistent argument.
  if !ast_contains_yield?(ast.body)
    return nil
  base_mangled = mangled_specialized_name(class_name, method_name, recv_type)
  if base_mangled == nil
    return nil
  mangled = base_mangled + "_inl" + inline_id.to_s()
  cloned = ast_deep_clone(ast)
  # Strip the block param from the specialized fn's signature.
  if cloned.params != nil
    new_params = []
    pi = 0
    while pi < cloned.params.size()
      p = cloned.params[pi]
      if !is_ast_node?(p) || p.block_param != true
        new_params.push(p)
      pi += 1
    cloned.params = new_params
  # Reset cached lowering analysis (yield_block_name is now stale).
  cloned.lowering_analysis = nil
  # Inline yields throughout the body.
  block_body_expr = block_node.body[0]
  block_params = block_node.params
  if block_params == nil
    block_params = []
  cloned.body = inline_yields_in_ast(cloned.body, block_params, block_body_expr)
  # If a `&` yield survived (nested inside an iteration block the rewrite walks
  # past — e.g. map/select's `each -> ... &(item)`), inlining is unsound: the
  # block param was stripped but the body still yields to it. Bail so the call
  # site falls back to the closure (non-inline) path, which passes the block.
  if ast_contains_yield?(cloned.body)
    return nil
  override = {fn_name: mangled, self_type: recv_type, source_class: class_name}
  lower_class_method(parent_ctx, class_name, cloned, override)
  mangled

-> typed_array_element_bits(t)
  case t
  when :typed_array_u4, :typed_array_i4
    4
  when :typed_array_u8, :typed_array_i8, :typed_array_f8_e4m3, :typed_array_f8_e5m2
    8
  when :typed_array_u16, :typed_array_i16, :typed_array_bf16, :typed_array_f16
    16
  when :typed_array_u32, :typed_array_i32, :typed_array_f32
    32
  else
    64

-> typed_array_signed?(t)
  t in (:typed_array_i4 :typed_array_i8 :typed_array_i16 :typed_array_i32 :typed_array_i64 :typed_array :typed_array_f32 :typed_array_f64)

-> typed_array_kernel_suffix(t)
  if t in (:typed_array_f64 :typed_array_f32 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
    return "float"
  if t in (:typed_array_i4 :typed_array_i8 :typed_array_i16 :typed_array_i32 :typed_array_i64)
    return "signed"
  "unsigned"

# Lower an ebits argument (`:u8`, `:f32`, raw int 16, etc.) to the
# raw int code the C constructors expect. Symbol form covers the FP8/FP4/bf16
# additions cleanly without forcing a numeric encoding on the .w side.
-> ebits_symbol_to_int(name)
  case name
  when "bool", "u1" then 1   # bit-packed array; 1 bit per element
  when "u4"      then 4
  when "i4"      then -4    # negative carries the signedness convention
  when "u8"      then 8
  when "i8"      then 108   # extended signed int: 8-bit storage
  when "u16"     then 16
  when "i16"     then 116   # extended signed int: 16-bit storage
  when "u32"     then 32
  when "i32"     then 33    # distinct signed code: +100 band (132) overflows the
                            # signed ebits byte; 32 is u32, -32 is f32
  when "u64"     then 64
  when "i64"     then 66    # distinct signed code: 164 overflows, 64 is u64,
                            # 65 is w64, -64 is f64
  when "f32"     then -32   # WTypedArray uses negative bit-count for floats
  when "f64"     then -64
  when "w64"     then 65    # raw WValue slot
  when "bf16"    then -116  # extended float: 16-bit storage, f32 arithmetic
  when "f16"     then -16   # IEEE half: 16-bit storage, f32 arithmetic
  when "f8_e4m3" then -108  # all float ebits are negative — bit width = abs(value)
  when "f8_e5m2" then -109
  when "f4_e2m1" then -104
  else
    -1                       # unknown — runtime constructor will reject
-> ebits_arg_to_raw(ctx, arg)
  wfn = ctx[:func]
  if ast_kind(arg) == :symbol
    return ebits_symbol_to_int(arg.value).to_s()
  if ast_kind(arg) == :int
    return arg.value.to_s()
  # Fallback: lower at runtime, ensure it's a raw i64.
  tv = lower_expression(ctx, arg)
  inferred = infer_type(arg, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  ensure_raw_machine_int(wfn, tv, :i64, inferred)

# Extract compile-time ebits value from an arg node, or nil
# if it isn't a constant. Used by stack-allocation lowering to size the
# alloca correctly (only emitted when ebits is a literal).
-> ebits_const_value(arg)
  if arg == nil
    return nil
  if ast_kind(arg) == :symbol
    return ebits_symbol_to_int(arg.value)
  if ast_kind(arg) == :int
    return arg.value
  nil

# Bytes needed to hold `size` elements of the given ebits.
# Mirrors the C `array_byte_size` helper. 4-bit packs two-per-byte;
# wider widths are size * (bits/8). Extended ebits (>64/-64) are
# special-cased; ebits=65 (w64 polymorphic) takes 8 bytes/elt.
-> small_array_payload_bytes(ebits, size)
  if size == 0
    return 0
  abs_bits = ebits
  if abs_bits < 0
    abs_bits = 0 - abs_bits
  if abs_bits == 65
    abs_bits = 64
  if abs_bits == 116
    return size * 2
  if abs_bits == 108 || abs_bits == 109
    return size
  if abs_bits == 104
    return (size + 1) / 2
  if abs_bits == 4
    return (size + 1) / 2
  size * (abs_bits / 8)

-> typed_array_etype_to_sym(etype)
  case etype
  when "bool", "u1"
    :typed_array_bool
  when "u4"
    :typed_array_u4
  when "i4"
    :typed_array_i4
  when "u8"
    :typed_array_u8
  when "i8"
    :typed_array_i8
  when "u16"
    :typed_array_u16
  when "i16"
    :typed_array_i16
  when "u32"
    :typed_array_u32
  when "i32"
    :typed_array_i32
  when "u64"
    :typed_array_u64
  when "i64"
    :typed_array_i64
  when "f32"
    :typed_array_f32
  when "f64"
    :typed_array_f64
  when "bf16"
    :typed_array_bf16
  when "f16"
    :typed_array_f16
  when "f8_e4m3"
    :typed_array_f8_e4m3
  when "f8_e5m2"
    :typed_array_f8_e5m2
  when "f4_e2m1"
    :typed_array_f4_e2m1
  when "w64"
    :typed_array_w64
  else
    :typed_array

# ============================================================================
# Generic class monomorphization (hypercomplex-tower v0)
#
# Specializes `+ Name<T> < Parent<T>` class templates into concrete
# classes per `Name<f32>.new(...)` instantiation. The template is never
# lowered as a class (lower_class_def skips it); only its specializations
# reach class_init.
#
# Pipeline:
#   1. Register templates from ast.expressions (those with :type_params).
#   2. Walk AST collecting (template_name, [type_args]) tuples — both at
#      `Name<T>.method(args)` Call sites and bare `Name<T>` ClassRef sites.
#   3. For each tuple, deep-clone the template body, substitute T-params
#      with concrete types in :type_hints / :type_args / :type_hint slots,
#      and synthesize a ClassDef with name `Name$f32`. Recurse on the
#      parametric parent.
#   4. Insert specialized defs into ast.expressions immediately before
#      the first template.
#   5. Rewrite call/ref sites: ClassRef.name → mangled name, drop
#      :type_args.
#
# v0 limitations (follow-up work):
#   - No `T components[N]` data block substitution (data blocks today
#     carry no T-dependent slot type; storage stays as opaque WValue).
#   - No `class.new(...)` rewrite inside specialized methods (the
#     existing :self_ref → __self path covers most cases).
#   - No type inference: callers MUST write `Name<f32>.new(...)`
#     explicitly; bare `Name.new(...)` falls through to runtime
#     dispatch on the bare template name (which won't resolve).
# ============================================================================

-> mangle_generic_class_name(template_name, type_args)
  # "Quaternion" + ["f32"]      → "Quaternion$f32"
  # "Mat"        + ["f32","3","3"] → "Mat$f32_3_3"
  out = "" + template_name + "$"
  i = 0
  while i < type_args.size()
    if i > 0
      out = out + "_"
    out = out + type_args[i].to_s()
    i += 1
  out

-> collect_generic_instantiations_in_node(node, out, mod)
  if node == nil
    return nil
  if !is_ast_node?(node)
    return nil
  nk = ast_kind(node)
  # Don't descend into a generic template's own body. Instantiation
  # sites there use the template's unbound type params (e.g. a Quaternion
  # swizzle body referencing `Vec3<T>`); those become concrete only when
  # the enclosing template is specialized, at which point the ClassRef
  # rewrite in substitute_type_params_in_ast handles them. Collecting
  # them here would try to specialize `Vec3<T>` with the literal "T".
  if nk == :class_def && node.type_params != nil
    return nil
  type_args = node.type_args
  if type_args != nil
    template_name = nil
    if nk == :class_ref
      template_name = node.name
    elsif nk == :call && node.receiver != nil && ast_kind(node.receiver) == :class_ref
      template_name = node.receiver.name
    if template_name != nil
      key = mangle_generic_class_name(template_name, type_args)
      if out[key] == nil
        out[key] = [template_name, type_args]
  # Nested: an instantiation in an elsif arm, a hash value, or an
  # interpolation sits in a list inside a child list.
  children = ast_children_nested(node)
  ci = 0
  while ci < children.size()
    collect_generic_instantiations_in_node(children[ci], out, mod)
    ci += 1

-> collect_generic_instantiations(expressions, out, mod)
  i = 0
  while i < expressions.size()
    collect_generic_instantiations_in_node(expressions[i], out, mod)
    i += 1

-> substitute_type_param_in_string(s, mapping)
  # "T"      → "f32" (whole-string match)
  # "T[4]"   → "f32[4]" (head before `[`)
  # "Other"  → unchanged
  if s == nil
    return nil
  lbr = "\["
  bracket = s.index(lbr)
  if bracket == nil
    repl = mapping[s]
    if repl != nil
      return repl
    return s
  head = s.slice(0, bracket)
  rest = s.slice(bracket, s.size() - bracket)
  repl = mapping[head]
  if repl != nil
    return repl + rest
  s

# Fold a product of factors (`M * N`, `8`, `N`) to an integer, resolving
# const-int param names via int_map. Returns nil if any factor is unresolved
# (leave the size symbolic rather than guess).
-> fold_product(s, int_map)
  if s == ""
    return nil
  factors = s.split("*")
  result = 1
  fi = 0
  while fi < factors.size()
    f = factors[fi]
    v = nil
    if numeric_str?(f)
      v = f.to_i()
    else
      v = int_map[f]
    if v == nil
      return nil
    result = result * v
    fi += 1
  result

# Fold a `- data` array-size expression (`N`, `M * N`, `M*N+1`) to an integer
# after const-int substitution. Sum-of-products with + and - (no parens — data
# block sizes don't use them; `*` binds tighter via fold_product). Returns nil
# if unfoldable.
-> fold_size_expr(body, int_map)
  clean = ""
  i = 0
  while i < body.size()
    c = body[i]
    if c != " "
      clean = clean + c
    i += 1
  plus_parts = clean.split("+")
  total = 0
  pi = 0
  while pi < plus_parts.size()
    sub_parts = plus_parts[pi].split("-")
    si = 0
    while si < sub_parts.size()
      prod = fold_product(sub_parts[si], int_map)
      if prod == nil
        return nil
      if si == 0
        total = total + prod
      else
        total = total - prod
      si += 1
    pi += 1
  total

# Substitute a `- data` field type string: head via the type mapping
# (`T` → `i32`) and any array-size bracket via const-int folding
# (`T[N]` → `i32[8]`, `T[M*N]` → `i32[9]`). Downstream type_size needs a
# literal numeric bracket, so an unfoldable size is left as-is (best effort).
-> subst_field_type_string(s, mapping, int_map)
  if s == nil
    return nil
  lbr = "\["
  rbr = "\]"
  bracket = s.index(lbr)
  if bracket == nil
    repl = mapping[s]
    if repl != nil
      return repl
    return s
  head = s.slice(0, bracket)
  rbr_idx = s.index(rbr)
  new_head = head
  hrepl = mapping[head]
  if hrepl != nil
    new_head = hrepl
  body = ""
  if rbr_idx != nil && rbr_idx > bracket + 1
    body = s.slice(bracket + 1, rbr_idx - bracket - 1)
  if body == ""
    return new_head + lbr + rbr
  folded = fold_size_expr(body, int_map)
  if folded == nil
    return new_head + lbr + body + rbr
  new_head + lbr + folded.to_s() + rbr

-> substitute_type_params_in_ast(node, mapping, mod)
  if node == nil
    return nil
  if !is_ast_node?(node)
    return nil
  th = node.type_hint
  if th != nil
    new_th = substitute_type_param_in_string(th, mapping)
    if new_th != th
      node.type_hint = new_th
  hints = node.type_hints
  if hints != nil && type(hints) == "Hash"
    hkeys = hints.keys()
    ki = 0
    while ki < hkeys.size()
      k = hkeys[ki]
      old_sym = hints[k]
      old_str = old_sym.to_s()
      new_str = substitute_type_param_in_string(old_str, mapping)
      if new_str != old_str
        hints[k] = new_str.to_sym()
      ki += 1
  ptypes = node.param_types
  if ptypes != nil && type(ptypes) == "Array"
    new_ptypes = []
    pi = 0
    while pi < ptypes.size()
      old_ptype = ptypes[pi]
      new_ptypes.push(substitute_type_param_in_string(old_ptype.to_s(), mapping))
      pi += 1
    node.param_types = new_ptypes
  inner_args = node.type_args
  if inner_args != nil && type(inner_args) == "Array"
    # Child-list arrays are immutable once frozen (:type_args is a
    # sparse field but goes through the same freeze hook) — rebuild
    # and write the whole field back rather than index-assigning.
    any_replaced = false
    new_inner_args = []
    ji = 0
    while ji < inner_args.size()
      old_arg = inner_args[ji]
      repl = mapping[old_arg]
      if repl != nil
        new_inner_args.push(repl)
        any_replaced = true
      else
        new_inner_args.push(old_arg)
      ji += 1
    if any_replaced
      node.type_args = new_inner_args
  # ClassRef rewrite: bare references to OTHER generic templates inside
  # a specialization body get :type_args set from the current mapping
  # (Octonion's `half_class` returns `Quaternion` → becomes
  # `Quaternion<f32>` → rewrite_generic_call_sites mangles to
  # `Quaternion$f32`). Only annotate; don't trigger specialization
  # recursively here — the program-level instantiation pass picks up
  # the new ClassRef sites on its next iteration.
  if ast_kind(node) == :class_ref && mod != nil && mod[:generic_class_templates] != nil
    cref_name = node.name
    if cref_name != nil && mod[:generic_class_templates][cref_name] != nil
      tmpl = mod[:generic_class_templates][cref_name]
      tmpl_params = tmpl.type_params
      if tmpl_params != nil
        existing_args = node.type_args
        if existing_args == nil
          resolved = []
          ri = 0
          all_mapped = true
          while ri < tmpl_params.size()
            mv = mapping[tmpl_params[ri]]
            if mv == nil
              all_mapped = false
            else
              resolved.push(mv)
            ri += 1
          if all_mapped && resolved.size() == tmpl_params.size()
            node.type_args = resolved
            # Eagerly specialize so the new class def lands in
            # generic_specialization_order before the program-level
            # insertion runs. Guarded by generic_specializations_done
            # to avoid loops.
            if mod[:generic_specializations_done] != nil
              spec_key = mangle_generic_class_name(cref_name, resolved)
              if mod[:generic_specializations_done][spec_key] == nil
                mod[:generic_specializations_done][spec_key] = true
                inner_spec = specialize_generic_class(cref_name, resolved, mod)
                if inner_spec != nil
                  mod[:generic_specialization_order].push(inner_spec)
  # Nested, so a template body's elsif arms and hash values are substituted.
  children = ast_children_nested(node)
  ci = 0
  while ci < children.size()
    substitute_type_params_in_ast(children[ci], mapping, mod)
    ci += 1
  arr_fields = ast_array_fields(node)
  ai = 0
  while ai < arr_fields.size()
    arr = arr_fields[ai]
    aj = 0
    while aj < arr.size()
      substitute_type_params_in_ast(arr[aj], mapping, mod)
      aj += 1
    ai += 1

# True when `s` is a base-10 integer literal (optional leading `-`) — used to
# tell a const-int generic argument (`Foo<T, 8>` → "8") from a type argument
# (`Foo<T, f32>` → "f32"). Const-int args substitute as integer VALUES; type
# args substitute as type strings.
-> numeric_str?(s)
  if s == nil || s.size() == 0
    return false
  start = 0
  if s[0] == "-"
    start = 1
  if start >= s.size()
    return false
  i = start
  while i < s.size()
    c = s[i]
    if c < "0" || c > "9"
      return false
    i += 1
  true

# Substitute bare VALUE uses of a const-int generic parameter with an integer
# literal throughout a specialized class body: a `:var` node whose name is a
# const-int param (e.g. `N` in `-> capacity; N`, or `M`/`N` inside `(0...(M*N))`
# and `elements[c*M+item]`) becomes an `:int` literal. Type-position uses are
# handled separately by substitute_type_params_in_ast; this pass covers the
# value positions it can't (a var's kind can't change in place, so — like every
# kind-changing rewrite here — the replacement is returned and the parent writes
# it back via the schema-field walk below). Returns a replacement node when the
# node ITSELF must be replaced, else nil (having mutated descendants in place).
-> subst_const_int_node(node, int_map)
  if node == nil
    return nil
  if !is_ast_node?(node)
    return nil
  if ast_kind(node) == :var
    iv = int_map[node.name]
    if iv != nil
      return Tungsten:AST:Int.new(iv)
  # Fold a const-int bracket in this node's type_hint string (`## T[N]` →
  # `## i32[4]`). The head (`T`→`i32`) was already done by
  # substitute_type_params_in_ast; here we only fold the size, passing an empty
  # type-mapping so the head is left as-is.
  th = node.type_hint
  if th != nil
    lbr = "\["
    if th.index(lbr) != nil
      new_th = subst_field_type_string(th, {}, int_map)
      if new_th != th
        node.type_hint = new_th
  kid = kind_id_table[ast_kind(node)]
  if kid == nil
    return nil
  schema = slab_offset_table_data[kid]
  if schema == nil
    return nil
  ks = schema.keys()
  i = 0
  while i < ks.size()
    k = ks[i]
    v = ast_get(node, k)
    if is_ast_node?(v)
      replaced = subst_const_int_node(v, int_map)
      if replaced != nil
        ast_set(node, k, replaced)
    elsif type(v) == "Array"
      rebuilt = subst_const_int_in_list(v, int_map)
      if rebuilt != nil
        ast_set(node, k, rebuilt)
    i += 1
  nil

# subst_const_int_node over a child list, descending nested lists (elsif
# arms, hash entries, interpolation parts). Returns the rebuilt list, or nil
# when nothing was replaced — see rewrite_generic_call_sites_in_list.
-> subst_const_int_in_list(list, int_map)
  any_replaced = false
  rebuilt = []
  j = 0
  while j < list.size()
    elt = list[j]
    replaced = nil
    if is_ast_node?(elt)
      replaced = subst_const_int_node(elt, int_map)
    elsif type(elt) == "Array"
      replaced = subst_const_int_in_list(elt, int_map)
    if replaced != nil
      rebuilt.push(replaced)
      any_replaced = true
    else
      rebuilt.push(elt)
    j += 1
  if any_replaced
    return rebuilt
  nil

# Mathematical prime-field tags carry a value (`𝔽_5`, `F_7`) while a generic
# constraint names the implementation family (`FiniteField`). They are type
# arguments, not source classes: the algebra rewrite injects the concrete
# field object into the constructor, and the specialization keeps the tag so
# distinct surface types remain distinct. Accept only the prime-field spelling
# here; malformed or extension-looking tags still fail the generic constraint
# instead of being silently collapsed to FiniteField.
-> finite_field_generic_tag?(actual)
  if actual == nil
    return false
  text = actual.to_s()
  prefix_size = 0
  if text.starts_with?("𝔽_")
    prefix_size = "𝔽_".size()
  elsif text.starts_with?("F_")
    prefix_size = 2
  else
    return false
  if text.size() <= prefix_size
    return false
  digits = text.slice(prefix_size, text.size() - prefix_size)
  chars = digits.chars()
  i = 0
  while i < chars.size()
    if chars[i] < "0" || chars[i] > "9"
      return false
    i += 1
  true

-> generic_constraint_type_matches?(allowed, actual)
  return true if allowed == actual
  allowed == "FiniteField" && finite_field_generic_tag?(actual)

-> generic_constraint_for_param(template, param_name)
  constraints = template.type_constraints
  if constraints == nil
    return nil
  i = 0
  while i < constraints.size()
    if constraints[i][0] == param_name
      return constraints[i][1]
    i += 1
  nil

-> validate_generic_constraint_declaration(template)
  params = template.type_params
  constraints = template.type_constraints
  if params == nil || constraints == nil
    return nil
  seen = {}
  i = 0
  while i < constraints.size()
    pair = constraints[i]
    param_name = pair[0]
    allowed = pair[1]
    if !params.include?(param_name)
      raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT,
        "constraint names unknown parameter " + param_name + " of " + template.name,
        nil, template)
    if seen[param_name] == true
      raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT,
        "duplicate constraint for parameter " + param_name + " of " + template.name,
        nil, template)
    if allowed == nil || allowed.size() == 0
      raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT,
        "constraint for parameter " + param_name + " of " + template.name + " has no allowed types",
        nil, template)
    allowed_seen = {}
    j = 0
    while j < allowed.size()
      value = allowed[j]
      if allowed_seen[value] == true
        raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT,
          "constraint for parameter " + param_name + " of " + template.name +
          " repeats type '" + value.to_s() + "'",
          nil, template)
      allowed_seen[value] = true
      j += 1
    seen[param_name] = true
    i += 1
  nil

# Validate a generic definition before any use site asks for specialization.
# A child parameter passed into a constrained parent either narrows that bound
# or inherits it. This makes `Vec4<T> < Vector<T>` reject Vec4<String> directly
# while avoiding duplicate `with T ...` lists throughout the concrete tower.
-> validate_generic_template_definition(template, mod, visiting, validated)
  if validated[template.name] == true
    return nil
  if visiting[template.name] == true
    raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT,
      "cyclic generic parent chain involving " + template.name, nil, template)
  visiting[template.name] = true
  validate_generic_constraint_declaration(template)

  parent = nil
  if template.superclass != nil
    parent = mod[:generic_class_templates][template.superclass]
  if parent != nil
    validate_generic_template_definition(parent, mod, visiting, validated)
    parent_params = parent.type_params
    parent_args = template.parent_type_args
    if parent_args == nil
      raise compile_error_for_node(:E_LOWER_GENERIC_ARITY,
        "generic parent " + parent.name + " of " + template.name + " requires " +
        parent_params.size().to_s() + " type args",
        nil, template)
    if parent_args.size() != parent_params.size()
      raise compile_error_for_node(:E_LOWER_GENERIC_ARITY,
        "generic parent " + parent.name + " of " + template.name + " expects " +
        parent_params.size().to_s() + " type args, got " + parent_args.size().to_s(),
        nil, template)

    inherited = []
    pi = 0
    while pi < parent_params.size()
      parent_allowed = generic_constraint_for_param(parent, parent_params[pi])
      if parent_allowed != nil
        actual = parent_args[pi]
        if template.type_params.include?(actual)
          child_allowed = generic_constraint_for_param(template, actual)
          if child_allowed == nil
            inherited.push([actual, parent_allowed])
          else
            ai = 0
            while ai < child_allowed.size()
              match = false
              pai = 0
              while pai < parent_allowed.size()
                if generic_constraint_type_matches?(parent_allowed[pai], child_allowed[ai])
                  match = true
                pai += 1
              if !match
                raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT,
                  "constraint type '" + child_allowed[ai].to_s() + "' for parameter " +
                  actual + " of " + template.name + " is not allowed by parent " +
                  parent.name + " (must be one of: " + parent_allowed.join(", ") + ")",
                  nil, template)
              ai += 1
        else
          match = false
          pai = 0
          while pai < parent_allowed.size()
            if generic_constraint_type_matches?(parent_allowed[pai], actual)
              match = true
            pai += 1
          if !match
            raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT,
              "parent type argument '" + actual.to_s() + "' for " + template.name +
              " is not allowed for parameter " + parent_params[pi] + " of " +
              parent.name + " (must be one of: " + parent_allowed.join(", ") + ")",
              nil, template)
      pi += 1
    if inherited.size() > 0
      combined = []
      if template.type_constraints != nil
        ci = 0
        while ci < template.type_constraints.size()
          combined.push(template.type_constraints[ci])
          ci += 1
      ii = 0
      while ii < inherited.size()
        combined.push(inherited[ii])
        ii += 1
      template.type_constraints = combined
  elsif template.parent_type_args != nil
    raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT,
      "parent " + template.superclass.to_s() + " of " + template.name +
      " is not a generic template",
      nil, template)

  visiting.delete(template.name)
  validated[template.name] = true
  nil

# A bare reopening adds members to every instantiation. Keep the original
# class for unparameterized sends and run its startup expressions once.
# Match after substitution so an override replaces just its overload.
-> merge_specialized_members(items)
  members = {}
  result = []
  i = 0
  while i < items.size()
    item = items[i]
    pos = nil
    if ast_kind(item) == :method_def
      key = typed_call_signature_key(item.name, item.param_types) + "/" + item.params.size().to_s()
      if item.is_class_method == true
        key = "static " + key
      pos = members[key]
      if pos == nil
        members[key] = result.size()
    if pos != nil
      result[pos] = item
    else
      result.push(item)
    i += 1
  result

-> specialize_generic_class(template_name, type_args, mod)
  template = mod[:generic_class_templates][template_name]
  if template == nil
    return nil
  type_params = template.type_params
  if type_params == nil
    return nil
  if type_params.size() != type_args.size()
    raise compile_error_for_node(:E_LOWER_GENERIC_ARITY, "generic " + template_name + " expects " + type_params.size().to_s() + " type args, got " + type_args.size().to_s(), nil, template)
  # Validate type args against `with T in (...)` constraints. Each
  # constraint maps a param-name to the list of allowed concrete types;
  # numeric shape params (Mat<T,M,N>'s M and N) have no constraint and
  # pass through unchecked.
  constraints = template.type_constraints
  if constraints != nil
    pi = 0
    while pi < type_params.size()
      pname = type_params[pi]
      actual = type_args[pi]
      ci = 0
      while ci < constraints.size()
        pair = constraints[ci]
        if pair[0] == pname
          allowed = pair[1]
          found = false
          ai = 0
          while ai < allowed.size()
            if generic_constraint_type_matches?(allowed[ai], actual)
              found = true
            ai += 1
          if !found
            raise compile_error_for_node(:E_LOWER_GENERIC_CONSTRAINT, "type '" + actual.to_s() + "' not allowed for parameter " + pname + " of " + template_name + " (must be one of: " + allowed.join(", ") + ")", nil, template)
        ci += 1
      pi += 1
  spec_name = mangle_generic_class_name(template_name, type_args)
  mapping = {}
  # A bare reference to the enclosing generic class inside its own body means
  # this specialization. In `Mat3<T>`, for example, `*/1(Mat3)` accepts the
  # same concrete Mat3 type, not an erased family member. This also lets the
  # lowering prove the argument's data-accessor representation.
  mapping[template_name] = spec_name
  int_map = {}
  i = 0
  while i < type_params.size()
    mapping[type_params[i]] = type_args[i]
    # A numeric arg is a const-int param: keep it in `mapping` too (nested
    # generics substitute it in type_args positions) AND record its integer
    # value for the bare-value substitution pass.
    if numeric_str?(type_args[i])
      int_map[type_params[i]] = type_args[i].to_i()
    i += 1
  cloned_body = ast_deep_clone(template.body)
  extra = mod[:generic_reopenings] == nil ? nil : mod[:generic_reopenings][template_name]
  if extra != nil
    cloned_body = cloned_body + ast_deep_clone(extra)
  has_int_params = int_map.keys().size() > 0
  ci = 0
  while ci < cloned_body.size()
    substitute_type_params_in_ast(cloned_body[ci], mapping, mod)
    if has_int_params
      subst_const_int_node(cloned_body[ci], int_map)
    ci += 1
  # `- data` block field types live in a plain hash (view_decl :count), which
  # the AST walks above don't reach. Rewrite each field's type string so the
  # data-layout uses the concrete element type and const-int size
  # (`T slots[N]` → `i32 slots[8]`); type_size then computes real offsets.
  ci = 0
  while ci < cloned_body.size()
    stmt = cloned_body[ci]
    if is_ast_node?(stmt) && ast_kind(stmt) == :view_decl
      layout = ast_get(stmt, :count)
      if layout != nil && type(layout) == "Hash" && layout[:fields] != nil
        new_fields = []
        fj = 0
        while fj < layout[:fields].size()
          fld = layout[:fields][fj]
          new_fields.push({name: fld[:name], type: subst_field_type_string(fld[:type], mapping, int_map)})
          fj += 1
        ast_set(stmt, :count, {struct_name: layout[:struct_name], fields: new_fields})
    ci += 1
  if extra != nil
    cloned_body = merge_specialized_members(cloned_body)
  spec_super = template.superclass
  parent_type_args = template.parent_type_args
  if parent_type_args != nil && template.superclass != nil
    resolved_args = []
    pj = 0
    while pj < parent_type_args.size()
      arg = parent_type_args[pj]
      repl = mapping[arg]
      if repl != nil
        resolved_args.push(repl)
      else
        resolved_args.push(arg)
      pj += 1
    if mod[:generic_class_templates][template.superclass] != nil
      spec_super = mangle_generic_class_name(template.superclass, resolved_args)
      done_key = spec_super
      if mod[:generic_specializations_done][done_key] == nil
        mod[:generic_specializations_done][done_key] = true
        parent_spec = specialize_generic_class(template.superclass, resolved_args, mod)
        if parent_spec != nil
          mod[:generic_specialization_order].push(parent_spec)
  spec_class = Tungsten:AST:ClassDef.new(spec_name, spec_super, cloned_body, nil)
  # A specialization inherits the template's ownership. A Core template
  # instantiated by program use is consequently visible to the stable-Core
  # contract, which conservatively falls back until specialization artifacts
  # can live in the per-program partition.
  spec_class.source_path = ast_get(template, :source_path)
  spec_class

# Rewrite a bare `Foo<T>` class_ref into its mangled specialization
# name wherever one appears in the tree — as a call receiver
# (`Foo<T>.new`), a param/return type_hint's underlying node, etc.
# class_ref is an interned leaf kind (schema sentinel 257): its :name
# is part of the WValue's identity, not a mutable slot, so a rename
# can't happen in place — this returns the replacement class_ref and
# every caller (the schema-field walk below) writes it back via
# ast_set/array-rebuild, the same return-replacement discipline every
# other kind-changing rewrite in this compiler already follows.
-> rewrite_generic_call_sites_in_node(node, mod)
  if node == nil
    return nil
  if !is_ast_node?(node)
    return nil
  nk = ast_kind(node)
  if nk == :class_ref
    ta = node.type_args
    if ta != nil && mod[:generic_class_templates][node.name] != nil
      mangled = mangle_generic_class_name(node.name, ta)
      return Tungsten:AST:ClassRef.new(mangled)
    return nil
  # `Foo<T>.new(...)` — the parser moves the generic type args off the
  # interned `Foo` class_ref (shared by name) onto this distinct call node
  # (parser.w). collect_generic_instantiations reads them here too, so the
  # rewrite must mangle the receiver from the SAME call-node type_args;
  # otherwise the receiver stays a bare `Foo` that lowers to nil.
  if nk == :call && node.type_args != nil && node.receiver != nil && ast_kind(node.receiver) == :class_ref && mod[:generic_class_templates][node.receiver.name] != nil
    mangled = mangle_generic_class_name(node.receiver.name, node.type_args)
    ast_set(node, :receiver, Tungsten:AST:ClassRef.new(mangled))
  kid = kind_id_table[nk]
  if kid == nil
    return nil
  schema = slab_offset_table_data[kid]
  if schema == nil
    return nil
  ks = schema.keys()
  i = 0
  while i < ks.size()
    k = ks[i]
    v = ast_get(node, k)
    if is_ast_node?(v)
      replaced = rewrite_generic_call_sites_in_node(v, mod)
      if replaced != nil
        ast_set(node, k, replaced)
    elsif type(v) == "Array"
      rebuilt_arr = rewrite_generic_call_sites_in_list(v, mod)
      if rebuilt_arr != nil
        ast_set(node, k, rebuilt_arr)
    i += 1
  nil

# Rewrite each node of a child list, descending the lists nested inside it
# (elsif [condition, body] pairs, hash [key, value] entries, interpolation
# parts) — a generic call site there must be mangled too, or its receiver
# stays the bare template and lowers to nil. Child lists are immutable once
# frozen, so a changed list is rebuilt and returned for the caller to write
# back; nil means nothing in it was replaced.
-> rewrite_generic_call_sites_in_list(list, mod)
  any_replaced = false
  rebuilt = []
  j = 0
  while j < list.size()
    elt = list[j]
    replaced = nil
    if is_ast_node?(elt)
      replaced = rewrite_generic_call_sites_in_node(elt, mod)
    elsif type(elt) == "Array"
      replaced = rewrite_generic_call_sites_in_list(elt, mod)
    if replaced != nil
      rebuilt.push(replaced)
      any_replaced = true
    else
      rebuilt.push(elt)
    j += 1
  if any_replaced
    return rebuilt
  nil

-> rewrite_generic_call_sites(ast, mod)
  expressions = ast.expressions
  any_replaced = false
  rebuilt = []
  i = 0
  while i < expressions.size()
    expr = expressions[i]
    replaced = rewrite_generic_call_sites_in_node(expr, mod)
    if replaced != nil
      rebuilt.push(replaced)
      any_replaced = true
    else
      rebuilt.push(expr)
    i += 1
  if any_replaced
    ast.expressions = rebuilt

-> monomorphize_generics(ast, mod)
  if mod[:generic_class_templates] == nil
    mod[:generic_class_templates] = {}
  # Register templates first so definition checks and discovery see forward
  # parent references in the same module.
  i = 0
  while i < ast.expressions.size()
    expr = ast.expressions[i]
    if ast_kind(expr) == :class_def && expr.type_params != nil
      mod[:generic_class_templates][expr.name] = expr
    i += 1

  # Constraint declarations are definitions, not use-site hints. Validate all
  # generic classes (including parent arity/compatibility) and generic traits
  # even when the file never instantiates them.
  validated = {}
  visiting = {}
  template_names = mod[:generic_class_templates].keys()
  ti = 0
  while ti < template_names.size()
    validate_generic_template_definition(
      mod[:generic_class_templates][template_names[ti]], mod, visiting, validated)
    ti += 1
  i = 0
  while i < ast.expressions.size()
    expr = ast.expressions[i]
    if ast_kind(expr) == :trait_def && expr.type_params != nil
      validate_generic_constraint_declaration(expr)
    i += 1

  if mod[:generic_class_templates].keys().size() == 0
    return nil
  reopenings = {}
  i = 0
  while i < ast.expressions.size()
    expr = ast.expressions[i]
    if ast_kind(expr) == :class_def && expr.type_params == nil && mod[:generic_class_templates][expr.name] != nil
      body = expand_on_guards(expr.body, detect_target())
      j = 0
      while j < body.size()
        member = body[j]
        if ast_kind(member) == :method_def || (ast_kind(member) == :call && member.name in ("ro" "rw"))
          if reopenings[expr.name] == nil
            reopenings[expr.name] = []
          reopenings[expr.name].push(member)
        j += 1
    i += 1
  mod[:generic_reopenings] = reopenings
  instantiations = {}
  collect_generic_instantiations(ast.expressions, instantiations, mod)
  if instantiations.keys().size() == 0
    return nil
  mod[:generic_specializations_done] = {}
  mod[:generic_specialization_order] = []
  inst_keys = instantiations.keys()
  ki = 0
  while ki < inst_keys.size()
    key = inst_keys[ki]
    pair = instantiations[key]
    if mod[:generic_specializations_done][key] == nil
      mod[:generic_specializations_done][key] = true
      spec = specialize_generic_class(pair[0], pair[1], mod)
      if spec != nil
        mod[:generic_specialization_order].push(spec)
    ki += 1
  if mod[:generic_specialization_order].size() > 0
    entry_path = mod[:source_path]
    place_in_delta = entry_path != nil && entry_path != "" && !core_source_path?(entry_path)
    if place_in_delta
      spi = 0
      while spi < mod[:generic_specialization_order].size()
        spec_node = mod[:generic_specialization_order][spi]
        ast_set(spec_node, :source_path, entry_path)
        sbody = spec_node.body
        if sbody != nil
          sbi = 0
          while sbi < sbody.size()
            if is_ast_node?(sbody[sbi])
              ast_set(sbody[sbi], :source_path, entry_path)
            sbi += 1
        spi += 1
    new_expressions = []
    inserted = false
    si = 0
    while si < ast.expressions.size()
      expr = ast.expressions[si]
      should_insert = false
      if !inserted
        if place_in_delta
          if ast_get(expr, :source_path) == entry_path
            should_insert = true
        elsif ast_kind(expr) == :class_def && expr.type_params != nil
          should_insert = true
      if should_insert
        spi = 0
        while spi < mod[:generic_specialization_order].size()
          new_expressions.push(mod[:generic_specialization_order][spi])
          spi += 1
        inserted = true
      new_expressions.push(expr)
      si += 1
    if !inserted
      spi = 0
      while spi < mod[:generic_specialization_order].size()
        new_expressions.push(mod[:generic_specialization_order][spi])
        spi += 1
    ast.expressions = new_expressions
  rewrite_generic_call_sites(ast, mod)
  nil

# Element types that map to a SmallArray/typed-array storage tier (the ones
# ebits_symbol_to_int knows and the inline small_array ops support). bool/u1 and
# the fp8/fp4 variants are deliberately excluded — the stack small-array path
# doesn't cover them.
-> small_array_elem_type?(name)
  name in ("u4" "i4" "u8" "i8" "u16" "i16" "u32" "i32" "u64" "i64" "f32" "f64" "f16" "bf16" "w64")

# Desugar `SmallArray<T, N>.new` → the typed-array literal `T[N]`. SmallArray is a
# builtin, not a user generic template, so monomorphize_generics leaves the
# `<T,N>` sugar alone; this always-run pass rewrites it to `T[N]`, which the
# existing typed-array lowering stack-promotes to a HEADERLESS raw `[N x T]`
# alloca (SROA-able) when the var is a non-escaping local, and falls back to a
# heap typed array on escape. Its type infers to `:small_array_<T>`, so
# `[]`/`[]=`/`.size` use the inline ops and `.size` folds to the constant N.
# Node REPLACEMENT (a :call becomes a :typed_array), so this returns the
# replacement node or nil, and callers swap it into the child slot — the same
# return-based discipline rewrite_generic_call_sites_in_node uses for class_ref.
# T must be a small-array element type and N a numeric literal; anything else is
# left untouched.
-> rewrite_smallarray_ctor_node(node)
  if node == nil
    return nil
  if !is_ast_node?(node)
    return nil
  nk = ast_kind(node)
  if nk in (:int :string :symbol :bool :nil_val :float :var :ivar :cvar :gvar :self_ref :class_ref :break :next :param)
    return nil
  if nk == :call && node.name == "new" && node.receiver != nil && ast_kind(node.receiver) == :class_ref && node.receiver.name == "SmallArray"
    ta = node.type_args
    if ta != nil && ta.size() == 2 && small_array_elem_type?(ta[0]) && numeric_str?(ta[1])
      ta_node = Tungsten:AST:TypedArray.new(ta[0], Tungsten:AST:Int.new(ta[1].to_i()))
      # Mark as an explicit fixed-size stack request so the promotion gate
      # allows up to 4096 elements (vs 255 for an auto-promoted `i32[N]` literal).
      ast_set(ta_node, :stack_explicit, true)
      return ta_node
  packed = ccall_nobox("w_is_node_extern", node) == 1
  kid = nil
  if packed
    kid = ccall_nobox("w_node_kind_extern", node)
  else
    kid = kind_id_table[nk]
  if kid == nil || kid < 1 || kid > KIND_MAX
    return nil
  offsets = slab_child_offsets_table[kid]
  if offsets == nil
    return nil
  n_off = offsets.size()
  if n_off == 0
    return nil
  keys = slab_child_keys_table[kid]
  i = 0
  while i < n_off
    v = nil
    if packed
      v = ccall_nobox("w_node_field_load", node, offsets[i])
    else
      v = ast_get(node, keys[i])
    if v != nil
      if is_ast_node?(v)
        replaced = rewrite_smallarray_ctor_node(v)
        if replaced != nil
          ast_set(node, keys[i], replaced)
      elsif type(v) == "Array"
        rebuilt = rewrite_smallarray_ctor_in_list(v)
        if rebuilt != nil
          ast_set(node, keys[i], rebuilt)
    i += 1
  nil

# rewrite_smallarray_ctor_node over a child list, descending nested lists
# (elsif arms, hash entries, interpolation parts). Returns the rebuilt list,
# or nil when nothing was replaced — see rewrite_generic_call_sites_in_list.
# The copy is made only at the first replacement (this walk visits every node).
-> rewrite_smallarray_ctor_in_list(list)
  rebuilt = nil
  n = list.size()
  j = 0
  while j < n
    elt = list[j]
    replaced = nil
    if is_ast_node?(elt)
      replaced = rewrite_smallarray_ctor_node(elt)
    elsif type(elt) == "Array"
      replaced = rewrite_smallarray_ctor_in_list(elt)
    if replaced != nil
      if rebuilt == nil
        rebuilt = []
        k = 0
        while k < j
          rebuilt.push(list[k])
          k += 1
      rebuilt.push(replaced)
    elsif rebuilt != nil
      rebuilt.push(elt)
    j += 1
  rebuilt

-> rewrite_smallarray_generic_ctors(ast)
  exprs = ast.expressions
  n_exprs = exprs.size()
  rebuilt = nil
  i = 0
  while i < n_exprs
    elt = exprs[i]
    replaced = rewrite_smallarray_ctor_node(elt)
    if replaced != nil
      if rebuilt == nil
        rebuilt = []
        k = 0
        while k < i
          rebuilt.push(exprs[k])
          k += 1
      rebuilt.push(replaced)
    elsif rebuilt != nil
      rebuilt.push(elt)
    i += 1
  if rebuilt != nil
    ast.expressions = rebuilt
  nil
