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

-> receiver_source_class_fact(ctx, recv_node)
  if recv_node == nil || !is_ast_node?(recv_node)
    return nil
  kind = ast_kind(recv_node)
  if kind == :self_ref && ctx[:class_name] != nil && normal_source_instance_class?(ctx[:mod], ctx[:class_name])
    # `self` is permanently compatible with the method's defining class. It
    # may be an already-defined subclass, but unlike a user type hint this
    # relationship is established by runtime method lookup rather than an
    # unchecked optimizer promise. LOCK_THE_DOORS can therefore consume it
    # after proving every known descendant resolves the selector identically.
    return {class_name: ctx[:class_name], certainty: :compatible, stable: true}
  if kind == :var && ctx[:local_class_facts] != nil
    fact = ctx[:local_class_facts][recv_node.name]
    if fact != nil
      return fact
  if kind in (:var :parg)
    key = recv_node.name
    if kind == :parg
      key = "__arg" + recv_node.index.to_s()
    declared = ctx[:var_types][key]
    if declared != nil
      cname = "" + declared.to_s()
      if ctx[:class_name] != nil && ctx[:class_name].starts_with?(cname + "$")
        cname = ctx[:class_name]
      if normal_source_instance_class?(ctx[:mod], cname)
        return {class_name: cname, certainty: :compatible}
  if kind == :ivar && ctx[:class_name] != nil
    exact_ivars = ctx[:mod][:exact_source_ivar_types][ctx[:class_name]]
    if exact_ivars != nil && exact_ivars[recv_node.name] != nil
      return {class_name: exact_ivars[recv_node.name], certainty: :exact}
  if kind == :call && recv_node.name == "new" && recv_node.block == nil && recv_node.receiver != nil && is_ast_node?(recv_node.receiver)
    ctor_recv = recv_node.receiver
    if ast_kind(ctor_recv) in (:var :class_ref)
      ctor_class = resolve_exact_source_class_name(ctx[:mod], ctx[:class_name], ctor_recv.name)
      if ctor_class != nil && source_constructor_returns_exact_class?(ctx[:mod], ctor_class)
        return {class_name: ctor_class, certainty: :exact, stable: true}
  if kind == :regex && normal_source_instance_class?(ctx[:mod], "Regex")
    return {class_name: "Regex", certainty: :exact, stable: true}
  nil

# Resolve the exact implementation ordinary runtime lookup would select for a
# plain source method. Encountering a non-plain override is a hard stop: it owns
# the selector but cannot use the simple (receiver, args...) direct-call ABI.
-> locked_direct_method_fn(mod, class_name, method_name, arg_count)
  current = class_name
  suffix = "." + method_name + "/" + arg_count.to_s()
  guard = 0
  method_asts = mod[:class_method_asts]
  super_names = mod[:class_super_names]
  while current != nil && guard < 64
    if current == "Array" && method_name in ("sort" "stable_sort" "each")
      return nil
    key = current + suffix
    method_ast = method_asts[key]
    if method_ast != nil
      # A bodyless declaration (`-> ord` on Char, `Number#<=>`) is
      # implemented by a runtime intrinsic or a subclass the walk has
      # already passed; its compiled stub is not the runtime's selection.
      if !is_ast_node?(method_ast)
        return nil
      mbody = method_ast.body
      if mbody == nil || mbody.size() == 0
        return nil
      return mod[:class_method_fn_names][key]
    # Runtime lookup probes this class's own table before walking to the
    # superclass, and a method registered with a default-parameter range
    # (or a splat) accepts every call arity it covers. class_method_asts is
    # keyed by parameter count, so a plain superclass entry keyed by the
    # call arity would otherwise be resolved past the range entry the
    # runtime selects first. Fail closed on that shape.
    if locked_range_entry_covers?(mod, current, method_name, arg_count)
      return nil
    current = super_names[current]
    guard += 1
  nil

-> locked_range_entry_covers?(mod, class_name, method_name, arg_count)
  prefix = class_name + "." + method_name + "/"
  params = 0
  method_asts = mod[:class_method_asts]
  while params <= arg_count + 8
    if params != arg_count
      method_ast = method_asts[prefix + params.to_s()]
      if method_ast != nil && is_ast_node?(method_ast)
        if method_splat_index(method_ast) >= 0 || params > arg_count
          if method_min_runtime_arity(method_ast) <= arg_count + 1
            return true
    params += 1
  false

# Declared Core value receivers. A `(BigInt ...)` signature or `## big` hint
# gives the receiver the class symbol :BigInt / :bigint, which the
# source-class devirtualizer rejects because BigInt carries a runtime
# dispatch tag. That tag is exactly what makes the receiver devirtualizable:
# a heap BigInt has no IC table, so the runtime resolves it through
# g_type_class to the compiled Core method the superclass walk selects,
# which locked_direct_method_fn reproduces. The slot may still hold a
# demoted inline int (or nil), so the direct call is guarded by the tag test
# with the ordinary IC send as the slow arm; a program subclass of BigInt is
# a WObject without the tag and takes the slow arm too.
-> receiver_core_tagged_class_fact(ctx, recv_type)
  if recv_type == nil
    return nil
  cname = nil
  if recv_type == :BigInt || recv_type == :bigint
    cname = "BigInt"
  entry = nil
  if cname != nil
    entry = overload_exact_tag_entry(cname)
  elsif env("TUNGSTEN_CORE_TAGGED_DEVIRT_ALL") != "0"
    # Other Core value classes whose dispatch key has no inline-cache
    # table resolve purely through the type-class walk as well. Tag/mask
    # spellings follow w_dispatch_key: Instant is the bare 0xFFF8 top tag;
    # Char carries subtype 3 in bits 46-47 of the 0xFFFC family; Rational
    # and Date are packed (0xFFFE) subtypes 2 and 4 in bits 45-47.
    if recv_type == :Instant
      cname = "Instant"
      entry = {shape: :top_tag, tag: "-2251799813685248", mask: "-281474976710656"}
    elsif recv_type == :Char || recv_type == :codepoint
      cname = "Char"
      entry = {shape: :top_tag, tag: "-914793674309632", mask: "-70368744177664"}
    elsif recv_type == :Rational
      cname = "Rational"
      entry = {shape: :top_tag, tag: "-492581209243648", mask: "-35184372088832"}
    elsif recv_type == :Date
      cname = "Date"
      entry = {shape: :top_tag, tag: "-422212465065984", mask: "-35184372088832"}
  if cname == nil || entry == nil
    return nil
  class_node = ctx[:mod][:known_classes][cname]
  if class_node == nil || !is_ast_node?(class_node) || ast_kind(class_node) != :class_def
    return nil
  {class_name: cname, entry: entry}

# `a <=> b` on two heap BigInts resolves to Core's Real#<=>, whose body is
# two polymorphic comparisons. When both operands are guard-proven BigInts
# and the target is that unmodified Core method, w_spaceship (one
# bigint_compare) is the same function.
-> core_tagged_spaceship_intrinsic?(ctx, node, method_name, core_fn)
  if method_name != "<=>" || node.args == nil || node.args.size() != 1
    return false
  real_key = "Real.<=>/1"
  real_ast = ctx[:mod][:class_method_asts][real_key]
  if real_ast == nil || !definition_from_core?(real_ast)
    return false
  if ctx[:mod][:class_method_fn_names][real_key] != core_fn
    return false
  arg_type = receiver_static_type(ctx, node.args[0])
  arg_type == :BigInt || arg_type == :bigint

# Emit the tag test and the fast arm; leave the current block positioned at
# the start of the slow arm so the ordinary IC lowering that follows lands
# there. Returns the join record core_guard_finish consumes.
-> emit_core_tag_guard_fast_arm(ctx, node, receiver_reg, arg_regs, core_fn, entry, intrinsic)
  wfn = ctx[:func]
  gm = next_temp(wfn)
  emit_wire_and_i64(wfn, receiver_reg, entry[:mask], gm)
  cond = next_temp(wfn)
  emit_wire_icmp_i64(wfn, gm, "eq", entry[:tag], cond)
  if intrinsic
    am = next_temp(wfn)
    emit_wire_and_i64(wfn, arg_regs[0], entry[:mask], am)
    ac = next_temp(wfn)
    emit_wire_icmp_i64(wfn, am, "eq", entry[:tag], ac)
    both = next_temp(wfn)
    emit_wire_and_i1(wfn, cond, ac, both)
    cond = both
  fast_label = next_label(wfn, "coretag.fast")
  slow_label = next_label(wfn, "coretag.slow")
  done_label = next_label(wfn, "coretag.done")
  slot = ensure_var_slot(wfn, "__coretag." + done_label)
  emit_wire_cond_br(wfn, cond, slow_label, nil, fast_label)
  start_block(wfn, fast_label)
  args = [receiver_reg]
  i = 0
  n_arg_regs = arg_regs.size()
  while i < n_arg_regs
    args.push(arg_regs[i])
    i += 1
  fast_fn = intrinsic ? "__w_bigint_compare_src" : core_fn
  site_id = nil
  site_col = nil
  site_line = nil
  if node.line != nil && !direct_callee_cannot_raise?(ctx[:mod], fast_fn)
    site_id = next_call_site_id(ctx[:mod])
    site_col = node.col
    site_line = node.line
  fast = next_temp(wfn)
  if intrinsic
    # Both operands are guard-proven heap BigInts: __w_bigint_compare_src
    # already returns -1, 0, or 1, so box it inline (int tag | raw & 2^48-1).
    cmp_raw = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, args, nil, site_id, "__w_bigint_compare_src", site_col, site_line, cmp_raw)
    cmp_masked = next_temp(wfn)
    emit_wire_and_i64(wfn, cmp_raw, "281474976710655", cmp_masked)
    emit_wire_xor_i64(wfn, cmp_masked, "-1688849860263936", fast)
  elsif core_fn == "w_bigint_abs_alias"
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, site_id, core_fn, site_col, site_line, fast)
  else
    emit_wire_call_direct_i64(wfn, nil, args, nil, site_id, core_fn, site_col, site_line, fast)
  emit_wire_store_i64(wfn, slot, fast)
  emit_wire_br(wfn, done_label, nil, nil)
  start_block(wfn, slow_label)
  {slot: slot, done_label: done_label}

-> core_guard_finish(ctx, guard, result)
  if guard == nil
    return result
  wfn = ctx[:func]
  slow = ensure_i64_value(wfn, result)
  emit_wire_store_i64(wfn, guard[:slot], slow)
  emit_wire_br(wfn, guard[:done_label], nil, nil)
  start_block(wfn, guard[:done_label])
  joined = next_temp(wfn)
  emit_wire_load_i64(wfn, guard[:slot], joined)
  typed_value(:i64, joined)

# A locked table makes `self` devirtualizable without pretending its runtime
# class is exact. New subclasses created after the barrier cannot install an
# override, and every source subclass that already exists is in
# class_super_names. Direct dispatch is sound only when the base and every
# known descendant resolve to the SAME plain-ABI worker.
-> locked_compatible_method_fn(mod, class_name, method_name, arg_count)
  target = locked_direct_method_fn(mod, class_name, method_name, arg_count)
  if target == nil
    return nil
  class_names = mod[:known_classes].keys()
  super_names = mod[:class_super_names]
  ci = 0
  n_class_names = class_names.size()
  while ci < n_class_names
    candidate = class_names[ci]
    if candidate != class_name
      current = candidate
      descendant = false
      guard = 0
      while current != nil && guard < 64
        current = super_names[current]
        if current == class_name
          descendant = true
          break
        guard += 1
      if descendant
        candidate_target = locked_direct_method_fn(mod, candidate, method_name, arg_count)
        if candidate_target != target
          return nil
    ci += 1
  target

# Resolve a bounded exact class set to its permanent plain-ABI workers. Nil
# means at least one class has no direct-call-safe implementation and the site
# must retain normal dispatch. Multiple classes may intentionally name the
# same worker through inheritance; callers collapse that case to one call.
# ── Compile-time arity checks for resolved receivers ─────────────────────
# Both helpers only ever RAISE; a miss they cannot prove to be an arity error
# returns nil and the call keeps ordinary dispatch. Class statics are
# arity-indexed in known_static_methods (`Cls.name/N`, is_static entries);
# instance methods in class_method_asts (`Cls.name/N` plus a base key). Both
# walk the superclass chain, and any accepting definition anywhere on the
# chain keeps the call legal (conservative: never a false error).
-> static_method_arities(mod, recv_name, method_name)
  arities = []
  cur = recv_name
  guard = 0
  static_methods = mod[:known_static_methods]
  super_names = mod[:class_super_names]
  while cur != nil && guard < 64
    k = 0
    while k <= 16
      info = static_methods[cur + "." + method_name + "/" + k.to_s()]
      if info != nil && info[:is_static] == true
        # The registry only indexes the FIXED arities of a def; a `*rest`
        # splat or a block parameter makes the real maximum open-ended, so
        # such a static is never checked here (nil = no contract known).
        splat_idx = info[:splat_index]
        blk_idx = info[:block_param_index]
        if (splat_idx != nil && splat_idx >= 0) || (blk_idx != nil && blk_idx >= 0) || info[:accepts_block] == true
          return nil
        arities.push(k)
      k += 1
    if arities.size() > 0
      return arities
    cur = super_names[cur]
    guard += 1
  arities

-> check_static_method_arity_miss(ctx, node, recv_name, method_name, argc)
  if env("TUNGSTEN_ARITY") == "off" || recv_name.include?("$")
    return nil
  arities = static_method_arities(ctx[:mod], recv_name, method_name)
  if arities == nil || arities.size() == 0
    return nil
  i = 0
  n_arities = arities.size()
  while i < n_arities
    if arities[i] == argc
      return nil
    i += 1
  accepted = arities[0].to_s()
  if n_arities > 1
    accepted = arities[0].to_s() + ".." + arities[n_arities - 1].to_s()
  raise compile_error_for_node(:E_LOWER_ARITY, recv_name + "." + method_name + " takes " + accepted + " argument" + (accepted == "1" ? "" : "s") + ", got " + argc.to_s() + " — arguments are never silently dropped or padded", ctx[:source_path], node)

-> constructor_accepts_arg_count?(mod, class_name, argc)
  cur = class_name
  guard = 0
  while cur != nil && guard < 64
    ctor = mod[:class_method_asts][cur + ".new/" + argc.to_s()]
    ctor = mod[:class_method_asts][cur + ".new"] if ctor == nil
    if ctor != nil && def_accepts_arg_count?(ctor, argc)
      return true
    cur = mod[:class_super_names][cur]
    guard += 1
  false

-> check_instance_method_arity(ctx, node, fact, method_name, argc)
  if env("TUNGSTEN_ARITY") == "off"
    return nil
  classes = class_set_fact_classes(fact)
  if classes == nil || classes.size() == 0
    return nil
  # Monomorphized generic instances (`Complex$f64`) keep their method ASTs
  # under the template name; their registry shape is not the plain one this
  # walk understands, so they are not checked here.
  ci = 0
  n_classes = classes.size()
  while ci < n_classes
    if classes[ci].include?("$")
      return nil
    ci += 1
  mod = ctx[:mod]
  method_asts = mod[:class_method_asts]
  super_names = mod[:class_super_names]
  found_any = false
  ci = 0
  while ci < n_classes
    cur = classes[ci]
    guard = 0
    while cur != nil && guard < 64
      base = method_asts[cur + "." + method_name]
      if base != nil
        found_any = true
        if def_accepts_arg_count?(base, argc)
          return nil
        # Several arguments for one parameter construct it from the receiver's
        # class: p.distance(2, 3, 4) is p.distance(Point.new(2, 3, 4)).
        if argc > 1 && def_max_arg_count(base) == 1 && constructor_accepts_arg_count?(mod, classes[ci], argc)
          return nil
        k = 0
        while k <= 16
          alt = method_asts[cur + "." + method_name + "/" + k.to_s()]
          if alt != nil && def_accepts_arg_count?(alt, argc)
            return nil
          k += 1
      cur = super_names[cur]
      guard += 1
    ci += 1
  if !found_any
    return nil
  raise compile_error_for_node(:E_LOWER_ARITY, classes[0] + "#" + method_name + " does not accept " + argc.to_s() + " argument" + (argc == 1 ? "" : "s") + " — no definition of '" + method_name + "' on " + classes[0] + " or its ancestors has that arity; arguments are never silently dropped or padded", ctx[:source_path], node)

# ── Compile-time arity checks for builtin-typed receivers ─────────────────
# The runtime class a statically typed receiver dispatches through. Every
# array tier shares the Array table (typed, bool and byte arrays are WArray
# variants); machine and small integers box to Int; f64 to Float. A boxed
# :int may have promoted to a BigInt at runtime, which has no table and whose
# source methods agree with Int's rows on every shared name, so Int is
# checked against its rows only — never against Int's source methods.
-> builtin_receiver_class_name(recv_type)
  if recv_type == nil
    return nil
  if recv_type == :array || recv_type == :bool_array || is_typed_array_type?(recv_type)
    return "Array"
  if is_big_array_type?(recv_type)
    return "BigArray"
  if is_small_array_type?(recv_type)
    return "SmallArray"
  if recv_type == :string
    return "String"
  if recv_type == :hash
    return "Hash"
  if recv_type == :float || recv_type == :f64
    return "Float"
  if recv_type != :char && is_integer_like_type(recv_type)
    return "Int"
  if recv_type == :string_buffer
    return "StringBuffer"
  if recv_type == :decimal
    return "Decimal"
  if recv_type == :quantity
    return "Quantity"
  if recv_type == :Date
    return "Date"
  nil

-> check_builtin_receiver_arity(ctx, node, method_name)
  class_name = builtin_receiver_class_name(receiver_static_type(ctx, node.receiver))
  if class_name == nil
    return nil
  argc = node.args.size()
  contract = builtin_method_arity(class_name, method_name)
  if contract != nil
    native_argc = argc
    if node.block != nil && is_ast_node?(node.block)
      native_argc += 1
    if !builtin_arity_accepts?(contract, native_argc)
      raise compile_error_for_node(:E_LOWER_ARITY, builtin_arity_message(class_name, method_name, contract, native_argc), ctx[:source_path], node)
    return nil
  if class_name == "Int"
    return nil
  check_instance_method_arity(ctx, node, {class_name: class_name, certainty: :exact}, method_name, argc)

-> locked_class_set_targets(mod, fact, method_name, arg_count)
  if fact == nil
    return nil
  if fact[:certainty] == :compatible
    fn_name = locked_compatible_method_fn(mod, fact[:class_name], method_name, arg_count)
    if fn_name == nil
      return nil
    return [{class_name: fact[:class_name], fn_name: fn_name}]
  if fact[:certainty] != :exact
    return nil
  classes = class_set_fact_classes(fact)
  n_classes = classes.size()
  if n_classes == 0
    return nil
  targets = []
  i = 0
  while i < n_classes
    cls_name = classes[i]
    fn_name = locked_direct_method_fn(mod, cls_name, method_name, arg_count)
    if fn_name == nil
      return nil
    targets.push({class_name: cls_name, fn_name: fn_name})
    i += 1
  targets

-> locked_targets_share_fn?(targets)
  if targets == nil || targets.size() == 0
    return false
  fn_name = targets[0][:fn_name]
  i = 1
  n_targets = targets.size()
  while i < n_targets
    if targets[i][:fn_name] != fn_name
      return false
    i += 1
  true

-> emit_locked_direct_method_call(ctx, node, receiver_reg, arg_regs, fn_name)
  args = [receiver_reg]
  i = 0
  n_arg_regs = arg_regs.size()
  while i < n_arg_regs
    args.push(arg_regs[i])
    i += 1
  site_id = nil
  site_col = nil
  site_line = nil
  if node.line != nil && !direct_callee_cannot_raise?(ctx[:mod], fn_name)
    site_id = next_call_site_id(ctx[:mod])
    site_col = node.col
    site_line = node.line
  temp = next_temp(ctx[:func])
  emit_wire_call_direct_i64(ctx[:func], nil, args, nil, site_id, fn_name, site_col, site_line, temp)
  typed_value(:i64, temp)

# -- super --
#
# Resolve the worker `super` / `super(...)` names: the same-named method,
# looked up from the SUPERCLASS of the class that defines the method being
# lowered (doc/specification 5.8), so an override never re-enters itself.
# Initializers live in their own registry (class_constructor_fn_names) —
# `super(name)` inside `-> new(...)` must run the parent's initializer against
# the already-allocated receiver, which is exactly what that worker's
# (self, args…) ABI does; the registry is separate only so that a guarded
# `Klass.new(...)` site allocates before invoking it.
#
# Returns nil when the super target is not a plain-ABI SOURCE method — no
# superclass, a runtime/builtin parent, a static method of the same name, or a
# signature (defaults/keywords/splat/block/yield) outside the direct-call ABI.
# The superclass method `super(args)` calls: [function symbol, parameter count]. The
# devirtualization registry holds only plain signatures, so a parent method whose
# parameters past argc all have defaults (and that takes no keywords, splat or block)
# is found through its AST: it is called with the missing arguments as nil, which is
# how a defaulted parameter receives "absent". (Without this, such a super returned nil
# without calling anything.)
-> super_target(mod, class_name, method_name, argc)
  if class_name == nil || method_name == nil
    return nil
  super_names = mod[:class_super_names]
  current = super_names[class_name]
  key_suffix = "." + method_name + "/" + argc.to_s()
  guard = 0
  while current != nil && guard < 64
    hit = nil
    if method_name == "new"
      hit = mod[:class_constructor_fn_names][current + ".new/" + argc.to_s()]
    else
      hit = mod[:class_method_fn_names][current + key_suffix]
    if hit != nil
      # class_method_fn_names is keyed by name+arity only, so a static method
      # of the same name would collide with the instance selector `super`
      # means. Confirm the owner is an instance method before calling it.
      owner_ast = mod[:class_method_asts][current + key_suffix]
      if owner_ast == nil || owner_ast.is_class_method != true
        return [hit, argc]
      return nil
    if method_name != "new"
      pc = argc
      while pc <= argc + 16
        ast = mod[:class_method_asts][current + "." + method_name + "/" + pc.to_s()]
        if ast != nil && is_ast_node?(ast) && ast.is_class_method != true && super_defaults_ok?(ast, argc)
          return [class_method_function_name(current, ast), pc]
        pc += 1
    current = super_names[current]
    guard += 1
  nil

-> super_defaults_ok?(ast, argc)
  params = ast.params
  if params == nil || ast.body == nil || ast.body.size() == 0
    return false
  if method_lowering_analysis(ast)[:yield_block_name] != nil
    return false
  i = 0
  while i < params.size()
    p = params[i]
    if p.keyword == true || p.splat == true || p.block_param == true
      return false
    if i >= argc && p.default == nil
      return false
    i += 1
  true

# `super` had no lowering arm at all: it fell through lower_expression's
# `else` to unsupported_node, which silently produced nil — so a subclass
# constructor's `super(name)` never ran the parent's `-> new(@name)` binding
# and the field stayed empty with no diagnostic. Emit the direct call to the
# resolved parent worker on the CURRENT receiver. An unresolvable super keeps
# the historical nil so the synthesized overload dispatcher's fall-through
# arm (definitions.w, build_overload_dispatcher) is unchanged where the
# parent has no matching source method.
-> lower_super(ctx, node)
  wfn = ctx[:func]
  args = node.args
  if args == nil
    args = []
  n_args = args.size()
  target = nil
  if ctx[:is_class_method] != true
    target = super_target(ctx[:mod], ctx[:class_name], ctx[:method_name], n_args)
  if target == nil
    return typed_value(:i64, w_nil.to_s())
  fn_name = target[0]
  call_args = [ensure_i64_value(wfn, lower_var(ctx, Tungsten:AST:Var.new("__self")))]
  i = 0
  while i < n_args
    call_args.push(ensure_i64_value(wfn, lower_expression(ctx, args[i])))
    i += 1
  while i < target[1]
    call_args.push(w_nil.to_s())
    i += 1
  temp = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, call_args, nil, nil, fn_name, nil, nil, temp)
  typed_value(:i64, temp)

# Emit an exhaustive closed-world class decision with direct-call arms. The
# fact proves the receiver is one of these exact classes; the explicit failure
# block is still unreachable rather than silently choosing an arm if a future
# analysis bug violates that invariant.
-> emit_locked_class_set_call(ctx, node, receiver_reg, arg_regs, targets)
  wfn = ctx[:func]
  class_value = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_class_of", nil, nil, class_value)

  n_targets = targets.size()
  arm_labels = []
  i = 0
  while i < n_targets
    arm_labels.push(next_label(wfn, "classset.arm"))
    i += 1
  fail_label = next_label(wfn, "classset.fail")
  done_label = next_label(wfn, "classset.done")

  i = 0
  while i < n_targets
    class_temp = next_temp(wfn)
    emit_wire_load_class(wfn, targets[i][:class_name], class_temp)
    same = next_temp(wfn)
    emit_wire_icmp_i64(wfn, class_value, "eq", class_temp, same)
    next_check = fail_label
    if i + 1 < n_targets
      next_check = next_label(wfn, "classset.check")
    emit_wire_cond_br(wfn, same, next_check, nil, arm_labels[i])
    if next_check != fail_label
      start_block(wfn, next_check)
    i += 1

  incoming = []
  n_arg_regs = arg_regs.size()
  node_line = node.line
  node_col = node.col
  i = 0
  while i < n_targets
    arm_label = arm_labels[i]
    start_block(wfn, arm_label)
    args = [receiver_reg]
    ai = 0
    while ai < n_arg_regs
      args.push(arg_regs[ai])
      ai += 1
    arm_fn = targets[i][:fn_name]
    site_id = nil
    arm_col = nil
    arm_line = nil
    if node_line != nil && !direct_callee_cannot_raise?(ctx[:mod], arm_fn)
      site_id = next_call_site_id(ctx[:mod])
      arm_col = node_col
      arm_line = node_line
    arm_temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, args, nil, site_id, arm_fn, arm_col, arm_line, arm_temp)
    incoming.push(arm_temp)
    incoming.push(arm_label)
    emit_wire_br(wfn, done_label, nil, nil)
    i += 1

  start_block(wfn, fail_label)
  emit_wire_unreachable(wfn)
  start_block(wfn, done_label)
  result = next_temp(wfn)
  emit_wire_phi_ssa(wfn, incoming, result)
  typed_value(:i64, result)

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


# May `body` change the size of the arrays named in `names`? Conservative:
# any resizing method on any receiver, any assignment to one of the names,
# or a mention of one other than as the receiver of `[]`, `[]=`, size or
# length (an argument could reach a resizing callee, a closure could
# capture it).
-> iteration_body_may_resize?(node, names)
  if node == nil
    return false
  if !is_ast_node?(node)
    if type(node) == "Array"
      i = 0
      while i < node.size()
        if iteration_body_may_resize?(node[i], names)
          return true
        i += 1
    return false
  k = ast_kind(node)
  if k == :call
    if node.name in ("push" "pop" "shift" "unshift" "clear" "insert" "concat" "delete" "delete_at" "delete_if" "<<" "<</1" "resize" "truncate" "replace" "slice!" "compact!" "reject!" "select!" "keep_if" "uniq!" "append" "prepend")
      return true
    recv = node.receiver
    if recv != nil && is_ast_node?(recv) && ast_kind(recv) == :var && names[recv.name] == true
      if !(node.name in ("\[]" "[]" "\[]=" "[]=" "size" "length"))
        return true
      return iteration_body_may_resize?(node.args, names) || iteration_body_may_resize?(node.block, names)
  if k == :var && names[node.name] == true
    return true
  if (k == :assign || k == :compound_assign) && node.target != nil && is_ast_node?(node.target) && ast_kind(node.target) == :var && names[node.target.name] == true
    return true
  kid = kind_id_table[k]
  if kid == nil
    return true
  keys = slab_keys_table[kid]
  if keys == nil
    return true
  j = 0
  while j < keys.size()
    if iteration_body_may_resize?(ast_get(node, keys[j]), names)
      return true
    j += 1
  false

# Lower `(0...recv.size).each -> (idx) body` with idx proven in range for
# every array in `arrays` (a list of var names) when the body cannot resize
# them. Returns the lowered range-each value.
-> lower_typed_index_loop(ctx, recv_node, idx_name, body, arrays)
  names = {}
  ai = 0
  while ai < arrays.size()
    names[arrays[ai]] = true
    ai += 1
  new_block = Tungsten:AST:Block.new([idx_name], body)
  size_call = Tungsten:AST:Call.new(recv_node, "size", [], nil)
  range_node = Tungsten:AST:Range.new(Tungsten:AST:Int.new(0), size_call, true)
  range_each = Tungsten:AST:Call.new(range_node, "each", [], new_block)
  proven = ctx[:proven_indices]
  if !iteration_body_may_resize?(body, names) && !body_assigns_name?(body, idx_name)
    if proven == nil
      proven = {}
      ctx[:proven_indices] = proven
    proven[idx_name] = names
  result = lower_method_call(ctx, range_each)
  if proven != nil
    proven[idx_name] = nil
  result

-> body_assigns_name?(node, name)
  if node == nil
    return false
  if !is_ast_node?(node)
    if type(node) == "Array"
      i = 0
      while i < node.size()
        if body_assigns_name?(node[i], name)
          return true
        i += 1
    return false
  k = ast_kind(node)
  if (k == :assign || k == :compound_assign) && node.target != nil && is_ast_node?(node.target) && ast_kind(node.target) == :var && node.target.name == name
    return true
  kid = kind_id_table[k]
  if kid == nil
    return true
  keys = slab_keys_table[kid]
  if keys == nil
    return true
  j = 0
  while j < keys.size()
    if body_assigns_name?(ast_get(node, keys[j]), name)
      return true
    j += 1
  false

-> fresh_iteration_name(ctx, stem)
  stem + lowering_next_block_id(ctx, 1).to_s()

# The block's explicit parameter names, or nil when the shape is unsupported
# (implicit params, `&` params, a count other than `want`).
-> simple_block_param_names(block, want)
  if block == nil
    return nil
  bparams = block.params
  if bparams == nil || bparams.size() != want
    return nil
  out = []
  i = 0
  while i < bparams.size()
    p = bparams[i]
    pn = nil
    if is_ast_node?(p) && p.name != nil
      pn = p.name
    elsif type(p) == "String"
      pn = p
    if pn == nil || pn.starts_with?("&") || pn.starts_with?("*")
      return nil
    out.push(pn)
    i += 1
  out

-> typed_element_assign(recv_node, recv_type, name, idx_name)
  subscript_call = Tungsten:AST:Call.new(recv_node, "[]", [Tungsten:AST:Var.new(idx_name)], nil)
  elem_value_type = typed_array_element_value_type(recv_type)
  hint = elem_value_type == nil ? nil : elem_value_type.to_s()
  Tungsten:AST:Assign.new(Tungsten:AST:Var.new(name), subscript_call, hint)

# Typed-array iterators with a literal block lower to raw index loops: no
# closure, no boxing, bounds-safe by construction (see lower_typed_index_loop).
# Supported: each_with_index -> (v, i), each_index -> (i), map -> (v) (a plain
# Array result, as Enumerable#map builds), map! -> (v), reduce(init) ->
# (acc, v), and a.zip(b).each -> (x, y) over two typed arrays of equal size.
-> lower_typed_array_iterator(ctx, node, recv_node, recv_type, method_name)
  block = node.block
  blk_body = block.body
  if method_name == "each_with_index"
    pn = simple_block_param_names(block, 2)
    if pn == nil || node.args.size() != 0 || pn.include?(recv_node.name)
      return nil
    body = [typed_element_assign(recv_node, recv_type, pn[0], pn[1])]
    bi = 0
    while bi < blk_body.size()
      body.push(blk_body[bi])
      bi += 1
    own = shadow_block_params(ctx, [pn[0]])
    lower_typed_index_loop(ctx, recv_node, pn[1], body, [recv_node.name])
    restore_block_params(ctx, own)
    return lower_expression(ctx, recv_node)
  if method_name == "each_index"
    pn = simple_block_param_names(block, 1)
    if pn == nil || node.args.size() != 0 || pn.include?(recv_node.name)
      return nil
    lower_typed_index_loop(ctx, recv_node, pn[0], blk_body, [recv_node.name])
    return lower_expression(ctx, recv_node)
  if method_name == "map!" || method_name == "map"
    pn = simple_block_param_names(block, 1)
    if pn == nil || node.args.size() != 0 || blk_body.size() == 0 || pn.include?(recv_node.name)
      return nil
    idx_name = fresh_iteration_name(ctx, "__map_idx_")
    dest_node = recv_node
    if method_name == "map"
      dest_name = fresh_iteration_name(ctx, "__map_out_")
      lower_statement(ctx, Tungsten:AST:Assign.new(Tungsten:AST:Var.new(dest_name), Tungsten:AST:Call.new(Tungsten:AST:ClassRef.new("Array"), "new", [Tungsten:AST:Call.new(recv_node, "size", [], nil)], nil), nil))
      dest_node = Tungsten:AST:Var.new(dest_name)
    body = [typed_element_assign(recv_node, recv_type, pn[0], idx_name)]
    bi = 0
    while bi < blk_body.size() - 1
      body.push(blk_body[bi])
      bi += 1
    store = Tungsten:AST:Call.new(dest_node, "[]=", [Tungsten:AST:Var.new(idx_name), blk_body[blk_body.size() - 1]], nil)
    body.push(store)
    arrays = [recv_node.name]
    if method_name == "map"
      arrays.push(dest_node.name)
    own = shadow_block_params(ctx, pn)
    lower_typed_index_loop(ctx, recv_node, idx_name, body, arrays)
    restore_block_params(ctx, own)
    return lower_expression(ctx, dest_node)
  if method_name == "reduce"
    pn = simple_block_param_names(block, 2)
    if pn == nil || node.args.size() != 1 || blk_body.size() == 0 || pn.include?(recv_node.name)
      return nil
    acc_name = fresh_iteration_name(ctx, "__reduce_acc_")
    idx_name = fresh_iteration_name(ctx, "__reduce_idx_")
    # `reduce(0 ## i64)` (or another machine type) keeps the accumulator raw
    # at that width; a bare literal keeps Enumerable#reduce's promoting sum.
    init = node.args[0]
    acc_hint = nil
    if is_ast_node?(init) && ast_kind(init) == :type_ascription && (is_machine_int_type(normalize_type_symbol(init.type_hint)) || is_machine_float_type(normalize_type_symbol(init.type_hint)))
      acc_hint = init.type_hint
    lower_statement(ctx, Tungsten:AST:Assign.new(Tungsten:AST:Var.new(acc_name), init, acc_hint))
    body = [Tungsten:AST:Assign.new(Tungsten:AST:Var.new(pn[0]), Tungsten:AST:Var.new(acc_name), acc_hint), typed_element_assign(recv_node, recv_type, pn[1], idx_name)]
    bi = 0
    while bi < blk_body.size() - 1
      body.push(blk_body[bi])
      bi += 1
    body.push(Tungsten:AST:Assign.new(Tungsten:AST:Var.new(acc_name), blk_body[blk_body.size() - 1], acc_hint))
    own = shadow_block_params(ctx, pn)
    lower_typed_index_loop(ctx, recv_node, idx_name, body, [recv_node.name])
    restore_block_params(ctx, own)
    return lower_expression(ctx, Tungsten:AST:Var.new(acc_name))
  nil

-> lower_method_call(ctx, node)
  wfn = ctx[:func]
  method_name = node.name

  recv_node = node.receiver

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
        if bound != nil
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

  # Range-elision (#49): if recv is a :var with a stashed range-literal
  # binding, substitute the range expression so the with-loop fast path
  # at `range.each` fires directly. The Range allocation from `r = (0...n)`
  # is left in place (eliding the assign would require escape analysis),
  # but the .each call avoids dispatching on the heap range and instead
  # iterates inline with the original bounds.
  if recv_node != nil && method_name == "each" && node.block != nil && ast_kind(recv_node) == :var && ctx[:range_bindings] != nil && ctx[:range_bindings][recv_node.name] != nil
    recv_node = ctx[:range_bindings][recv_node.name]

  recv_type = receiver_static_type(ctx, recv_node)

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
    if ast_kind(recv_node) in (:int :view_field) || is_integer_like_type(recv_type)
      range_node = Tungsten:AST:Range.new(Tungsten:AST:Int.new(0), recv_node, true)
      range_each = Tungsten:AST:Call.new(range_node, "each", [], node.block)
      return lower_method_call(ctx, range_each)

    # typed-array.each (with explicit single block param) →
    # range with-loop over indices, with `param = recv[i]` synthesized
    # as the first body statement. Existing range.each path lowers as
    # a with-loop (no closure allocation, body inlined). Inside the
    # loop, `recv[i]` lowers to typed_array_get_inline (raw int) so
    # nothing is boxed in the inner loop. Eliminates the per-element
    # w_closure_call_1 function-call overhead.
    #
    # Only fires when:
    #   - receiver is a simple :var or `self` (avoids re-evaluating
    #     expressions with side effects like `make_arr().each(...)`)
    #   - block has exactly one explicit parameter (positional-ref
    #     blocks need different rewriting and aren't covered yet)
    if ast_kind(recv_node) in (:var :self_ref) && is_array_type?(recv_type) && call_has_ast_block?(node) && !block_spawns_escaping_closure?(node.block)
      block = node.block
      bparams = block.params
      # Implicit-free-var shape (`arr.each -> << v`) parses as block with
      # empty params and a body that references `v` as a free var.
      # Mirror the range.each path: collect free vars and use the first
      # as the iteration param name.
      if bparams == nil || bparams.size() == 0
        bparams = lower_block_free_vars(block, ctx)
      if bparams != nil && bparams.size() == 1
        param = bparams[0]
        param_name = nil
        if is_ast_node?(param) && param.name != nil
          param_name = param.name
        elsif type(param) == "String"
          param_name = param
        if param_name != nil && !param_name.starts_with?("&") && param_name != recv_node.name
          # Allocate a unique iteration index variable
          idx_id = lowering_next_block_id(ctx, 1)
          idx_name = "__each_idx_" + idx_id.to_s()
          # v = recv[idx_name]
          subscript_call = Tungsten:AST:Call.new(recv_node, "[]", [Tungsten:AST:Var.new(idx_name)], nil)
          elem_value_type = typed_array_element_value_type(recv_type)
          type_hint_val = nil
          if elem_value_type != nil
            type_hint_val = elem_value_type.to_s()
          v_assign = Tungsten:AST:Assign.new(Tungsten:AST:Var.new(param_name), subscript_call, type_hint_val)
          new_body = [v_assign]
          blk_body = block.body
          n_blk_body = blk_body.size()
          bi = 0
          while bi < n_blk_body
            new_body.push(blk_body[bi])
            bi += 1
          own = shadow_block_params(ctx, [param_name])
          # Use a bare string for the param (not a :param hash) — matches
          # the AST shape the parser produces for explicit block params,
          # which is what range.each / lower_with expect at params[0].
          # (0...recv.size).each -> (idx) ..., the subscript proven in range
          lower_typed_index_loop(ctx, recv_node, idx_name, new_body, [recv_node.name])
          restore_block_params(ctx, own)
          return typed_value(:i64, w_nil.to_s())

  if recv_node != nil && ast_kind(recv_node) == :var && method_name in ("each_with_index" "each_index" "map" "map!" "reduce") && call_has_ast_block?(node) && !block_spawns_escaping_closure?(node.block)
    it_type = receiver_static_type(ctx, recv_node)
    if is_typed_array_type?(it_type)
      lowered = lower_typed_array_iterator(ctx, node, recv_node, it_type, method_name)
      if lowered != nil
        return lowered

  # `a.zip(b).each -> (x, y)` over typed arrays of equal size: an index loop
  # reading both, no pair arrays. Unequal sizes keep the generic zip.
  if recv_node != nil && method_name == "each" && ctx[:in_generic_zip] != true && call_has_ast_block?(node) && ast_kind(recv_node) == :call && recv_node.name == "zip" && recv_node.receiver != nil && recv_node.args != nil && recv_node.args.size() == 1 && recv_node.block == nil && !block_spawns_escaping_closure?(node.block)
    za = recv_node.receiver
    zb = recv_node.args[0]
    zpn = simple_block_param_names(node.block, 2)
    if zpn != nil && is_ast_node?(za) && is_ast_node?(zb) && ast_kind(za) == :var && ast_kind(zb) == :var && za.name != zb.name && !zpn.include?(za.name) && !zpn.include?(zb.name)
      za_t = receiver_static_type(ctx, za)
      zb_t = receiver_static_type(ctx, zb)
      if is_typed_array_type?(za_t) && is_typed_array_type?(zb_t)
        zidx = fresh_iteration_name(ctx, "__zip_idx_")
        zbody = [typed_element_assign(za, za_t, zpn[0], zidx), typed_element_assign(zb, zb_t, zpn[1], zidx)]
        zbi = 0
        while zbi < node.block.body.size()
          zbody.push(node.block.body[zbi])
          zbi += 1
        loop_call = Tungsten:AST:Call.new(Tungsten:AST:Range.new(Tungsten:AST:Int.new(0), Tungsten:AST:Call.new(za, "size", [], nil), true), "each", [], Tungsten:AST:Block.new([zidx], zbody))
        same = Tungsten:AST:BinaryOp.new(Tungsten:AST:Call.new(za, "size", [], nil), :EQ, Tungsten:AST:Call.new(zb, "size", [], nil))
        generic = Tungsten:AST:Call.new(recv_node, "each", [], node.block)
        materialize_bindings(ctx)
        zthen = next_label(wfn, "zip.same")
        zelse = next_label(wfn, "zip.generic")
        zend = next_label(wfn, "zip.end")
        zc = lower_expression(ctx, same)
        if zc[:type] == :i1
          zcb = zc[:value]
        else
          zcb = next_temp(wfn)
          emit_wire_truthy_inline(wfn, zcb, ensure_i64_value(wfn, zc))
        emit_wire_cond_br(wfn, zcb, zelse, nil, zthen)
        start_block(wfn, zthen)
        zproven = ctx[:proven_indices]
        znames = {}
        znames[za.name] = true
        znames[zb.name] = true
        if !iteration_body_may_resize?(zbody, znames)
          if zproven == nil
            zproven = {}
            ctx[:proven_indices] = zproven
          zproven[zidx] = znames
        own = shadow_block_params(ctx, zpn)
        lower_method_call(ctx, loop_call)
        restore_block_params(ctx, own)
        if zproven != nil
          zproven[zidx] = nil
        materialize_bindings(ctx)
        emit_wire_br(wfn, zend, nil, nil)
        start_block(wfn, zelse)
        ctx[:in_generic_zip] = true
        lower_method_call(ctx, generic)
        ctx[:in_generic_zip] = nil
        materialize_bindings(ctx)
        emit_wire_br(wfn, zend, nil, nil)
        start_block(wfn, zend)
        return typed_value(:i64, w_nil.to_s())

  # Range.each with block → lower as with-loop (scope-stack, no closure allocation).
  # Skipped when the body creates an escaping closure (go / bare lambda /
  # Thread.new): the with-loop collapses the per-iteration param into one
  # enclosing-frame slot, so every closure would alias the last value.
  if recv_node != nil && ast_kind(recv_node) == :range && method_name == "each" && node.block != nil && !block_spawns_escaping_closure?(node.block)
    block = node.block
    params = block.params
    if params == nil || params.size() == 0
      params = lower_block_free_vars(block, ctx)
    param_name = "_"
    if params.size() > 0
      param_name = params[0]
    with_node = Tungsten:AST:With.new([[Tungsten:AST:Var.new(param_name), recv_node]], block.body)
    lower_with(ctx, with_node, false, true)
    # `.each` is a statement in Ruby — it doesn't produce a meaningful value.
    # But the method-body lowering treats any :call as value-producing and
    # passes the result into ensure_i64_value. Return a nil WValue so that
    # boundary doesn't receive nil (which crashes ensure_i64_value).
    return typed_value(:i64, w_nil.to_s())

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

  # range.each(block) → inline for-loop (no array allocation).
  # Skipped when the body creates an escaping closure (go / bare lambda /
  # Thread.new): inlining would collapse the per-iteration param into one
  # shared slot and every closure would alias the last value. The generic
  # dispatch below keeps a fresh block frame per iteration instead.
  if recv_node != nil && ast_kind(recv_node) == :range && method_name == "each" && node.block != nil && !block_spawns_escaping_closure?(node.block)
    range_node = recv_node
    block = node.block

    # Lower bounds
    from_tv = lower_expression(ctx, range_node.from)
    from_reg = ensure_i64_value(wfn, from_tv)
    to_tv = lower_expression(ctx, range_node.to)
    to_reg = ensure_i64_value(wfn, to_tv)

    # nanunbox_int_emit is raw bit extraction with no type check — correct
    # only when the bound is genuinely an inline-boxed int. A bound that's
    # statically known non-int (e.g. a Decimal literal like `1e10`, common
    # scientific-notation shorthand for a big integer) would otherwise
    # silently reinterpret its sig/scale bits as a small garbage int
    # (`(1..1e10)` iterating ~130 times instead of ten billion). Route
    # those through w_range_bound_i64 (real type check + coercion,
    # catchable TypeError on a non-whole bound) instead; leave the fast
    # nanunbox path untouched for the common case (known int, or a
    # non-statically-typed expression that's an int at runtime).
    from_static_type = infer_type(range_node.from, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    to_static_type = infer_type(range_node.to, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    if from_static_type != nil && !is_integer_like_type(from_static_type)
      from_raw = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [from_reg], nil, nil, "w_range_bound_i64", nil, nil, from_raw)
    else
      from_raw = nanunbox_int_emit(wfn, from_reg)
    if to_static_type != nil && !is_integer_like_type(to_static_type)
      to_raw = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [to_reg], nil, nil, "w_range_bound_i64", nil, nil, to_raw)
    else
      to_raw = nanunbox_int_emit(wfn, to_reg)

    # Materialize bindings before the loop (for capture correctness)
    materialize_bindings(ctx)

    pre_label = next_label(wfn, "each.pre")
    header_label = next_label(wfn, "each.hdr")
    body_label = next_label(wfn, "each.body")
    exit_label = next_label(wfn, "each.exit")

    emit_wire_br(wfn, pre_label, nil, nil)
    start_block(wfn, pre_label)
    emit_wire_br(wfn, header_label, nil, nil)

    start_block(wfn, header_label)
    phi_reg = next_temp(wfn)
    inc_reg = next_temp(wfn)
    emit_wire_phi_i64(wfn, pre_label, from_raw, body_label, inc_reg, phi_reg)

    cmp_op = "sle"
    if range_node.exclusive == true
      cmp_op = "slt"
    cmp_reg = next_temp(wfn)
    emit_wire_icmp_i64(wfn, phi_reg, cmp_op, to_raw, cmp_reg)
    emit_wire_cond_br(wfn, cmp_reg, exit_label, nil, body_label)

    # Body: box counter, bind block param, execute body inline
    start_block(wfn, body_label)
    boxed_i = next_temp(wfn)
    emit_wire_nanbox_int(wfn, phi_reg, boxed_i, boxed_i + ".m")

    # Bind the iteration variable (named param or first free var)
    block_params = block.params
    if block_params.size() == 0
      block_params = lower_block_free_vars(block, ctx)
    range_param_name = nil
    range_var_types = ctx[:var_types]
    range_absent_type = :__range_each_absent_type
    range_saved_param_type = range_absent_type
    range_outer_unboxed = ctx[:unboxed_vars]
    if block_params.size() > 0
      range_param_name = block_params[0]
      if range_var_types.has_key?(range_param_name)
        range_saved_param_type = range_var_types[range_param_name]
      if range_outer_unboxed != nil && range_outer_unboxed[range_param_name] != nil
        range_unboxed = {}
        rkeys = range_outer_unboxed.keys()
        ri = 0
        while ri < rkeys.size()
          if rkeys[ri] != range_param_name
            range_unboxed[rkeys[ri]] = range_outer_unboxed[rkeys[ri]]
          ri += 1
        ctx[:unboxed_vars] = range_unboxed
      ptr = ensure_var_slot(wfn, range_param_name)
      emit_wire_store_i64(wfn, ptr, boxed_i)
      ctx[:bindings][range_param_name] = nil
      ctx[:var_types][range_param_name] = :int

    # Lower block body inline
    blk_body = block.body
    if blk_body != nil
      n_blk_body = blk_body.size()
      bi = 0
      while bi < n_blk_body
        if block_terminated(wfn)
          break
        lower_statement(ctx, blk_body[bi])
        bi += 1

    if !block_terminated(wfn)
      # Find the actual back-edge label: if any instruction in the body created
      # inline blocks (checked arithmetic → ovf.merge.N), the phi must reference
      # the last merge block, not the original body label.
      back_label = body_label
      body_blk = current_block(wfn)
      body_instrs = body_blk[:instructions]
      n_body_instrs = body_instrs.size()
      bi2 = 0
      while bi2 < n_body_instrs
        inst2 = body_instrs[bi2]
        if wire_kind(inst2) in (:add_i48_checked :sub_i48_checked :mul_i48_checked)
          back_label = "ovf.merge." + inst2[:block_id].to_s()
        bi2 += 1

      emit_wire_add_i64(wfn, phi_reg, "1", inc_reg)
      emit_wire_br(wfn, header_label, nil, nil)

      # Patch the phi's back-edge label
      hdr_block = nil
      wfn_blocks = wfn[:blocks]
      n_wfn_blocks = wfn_blocks.size()
      bi = 0
      while bi < n_wfn_blocks
        cand_blk = wfn_blocks[bi]
        if cand_blk[:label] == header_label
          hdr_block = cand_blk
          break
        bi += 1
      if hdr_block != nil
        hdr_instrs = hdr_block[:instructions]
        n_hdr_instrs = hdr_instrs.size()
        pi = 0
        while pi < n_hdr_instrs
          inst = hdr_instrs[pi]
          if wire_kind(inst) == :phi_i64 && wire_get(inst, :b_label) == body_label
            wire_set(inst, :b_label, back_label)
          pi += 1

    start_block(wfn, exit_label)
    if range_param_name != nil
      if range_saved_param_type == range_absent_type
        range_var_types.delete(range_param_name)
      else
        range_var_types[range_param_name] = range_saved_param_type
    ctx[:unboxed_vars] = range_outer_unboxed
    return typed_value(:i64, w_nil.to_s())

  # arr[from..to] or arr[from...to] → zero-copy view via
  # w_array_view_range. Formerly a copy through w_array_copy_range;
  # now view semantics by default (Rust-style explicit
  # aliasing — mutations to the slice affect the parent). Callers that
  # want the legacy copy can explicitly call `arr.copy(from, len)`.
  if method_name == "\[]" && node.args.size() == 1 && ast_kind(node.args[0]) == :range
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    range_node = node.args[0]
    from_val = lower_expression(ctx, range_node.from)
    from_reg = ensure_i64_value(wfn, from_val)
    # Right-unbounded range (`arr[n..]`): range.to is nil. Pass w_nil as the
    # sentinel so w_array_view_range slices through the end — lowering nil would
    # yield 0, giving `arr[n..0]` (empty, or a 1-element slice for n==0).
    to_reg = w_nil.to_s()
    if range_node.to != nil
      to_val = lower_expression(ctx, range_node.to)
      to_reg = ensure_i64_value(wfn, to_val)
    excl_reg = w_false.to_s()
    if range_node.exclusive in (true 2)
      excl_reg = w_true.to_s()
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg, from_reg, to_reg, excl_reg], nil, nil, "w_array_view_range", nil, nil, temp)
    return typed_value(:i64, temp)

  # Range#step(n): same desugar as `range / n` (lower_range_step in ops.w) —
  # exposed as a method too since `range / n` needs a space before the `/`
  # to avoid lexing as the `/name` pipeline-map operator.
  if method_name == "step" && node.args != nil && node.args.size() == 1 && recv_node != nil && ast_kind(recv_node) == :range
    return lower_range_step(ctx, recv_node, node.args[0], node.block)

  # Range#to_a optimization: (0..255).to_a → pre-sized array
  if method_name == "to_a" && node.args.size() == 0 && recv_node != nil && ast_kind(recv_node) == :range
    from_node = recv_node.from
    to_node = recv_node.to
    if from_node != nil && ast_kind(from_node) == :int && to_node != nil && ast_kind(to_node) == :int
      from_v = from_node.value
      to_v = to_node.value
      size = to_v - from_v
      if recv_node.exclusive != true
        size = size + 1
      # Emit: create array, push each value in a loop
      arr_temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [], nil, nil, "w_array_new_empty", nil, nil, arr_temp)
      # Use a compile-time unrolled fill if small enough, otherwise emit a loop
      if size <= 256
        i = 0
        while i < size
          val_temp = next_temp(wfn)
          emit_wire_nanbox_int(wfn, (from_v + i).to_s(), val_temp, next_temp(wfn))
          push_temp = next_temp(wfn)
          emit_wire_call_direct_i64(wfn, nil, [arr_temp, val_temp], nil, nil, "w_array_push", nil, nil, push_temp)
          i += 1
        return typed_value(:i64, arr_temp)

  # Infer receiver type for direct dispatch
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

  # String byte length: mirror the :array size route — raw i64 result so a
  # consuming machine op (`chk ^ s.size()`) never boxes. The emitted helper
  # extracts SSO-5 length with a memory(none) leaf; its read-only fallback
  # reads slab/heap/rope lengths without flattening ropes.
  if recv_node != nil && node.block == nil && (node.args == nil || node.args.size() == 0) && recv_type == :string && method_name in ("to_i" "to_f" "to_d") && env("TUNGSTEN_STRING_TYPED_CONVERT") != "0"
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
      emit_wire_bool_array_set_inline(wfn, receiver_reg, idx_raw, temp, val_reg)
      return typed_value(:i64, temp)

    if method_name == "size" && node.args.size() == 0
      receiver_val = lower_expression(ctx, recv_node)
      receiver_reg = ensure_i64_value(wfn, receiver_val)
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_bool_array_size", nil, nil, temp)
      return typed_value(:i64, temp)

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
      emit_wire_typed_array_set_inline(wfn, receiver_reg, elem_bits, idx_reg, idx_raw, scratch, elem_signed, temp, val_reg)
      stamp_alias_scope(ctx, wfn, recv_node)
      return val_expr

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
          node_args = node.args
          n_node_args = node_args.size()
          si = 0
          while si < n_node_args
            arg_val = lower_expression(ctx, node_args[si])
            spec_args.push(ensure_i64_value(wfn, arg_val))
            si += 1
          if caller_has_block
            materialize_bindings(ctx)
            closure_tv = lower_block_closure(ctx, node.block, iterator_block_param_types(recv_type, method_name))
            spec_args.push(ensure_i64_value(wfn, closure_tv))
          temp = next_temp(wfn)
          emit_wire_call_direct_i64(wfn, nil, spec_args, nil, nil, mangled, nil, nil, temp)
          return typed_value(:i64, temp)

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

  receiver_val = lower_expression(ctx, recv_node)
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
  if method_name == "each" && n_call_args == 0 && blk != nil && is_ast_node?(blk) && each_body_break?(blk.body)
    materialize_bindings(ctx)
    return lower_breakable_each(ctx, node, receiver_reg, recv_type)
  if blk != nil && is_ast_node?(blk)
    materialize_bindings(ctx)
    if n_call_args == 0 && guarded_array_block?(ctx, method_name, blk)
      iter = {receiver: receiver_reg, node: node, selector: method_name}
      return lower_block_closure(ctx, blk, iterator_block_param_types(recv_type, method_name), false, nil, iter)
    closure_tv = lower_block_closure(ctx, blk, iterator_block_param_types(recv_type, method_name))
    closure_reg = ensure_i64_value(wfn, closure_tv)
    arg_regs.push(closure_reg)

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
-> each_body_break?(node)
  if node == nil
    return false
  if type(node) == "Array"
    i = 0
    while i < node.size()
      if each_body_break?(node[i])
        return true
      i += 1
    return false
  if !is_ast_node?(node)
    return false
  kind = ast_kind(node)
  if kind == :break
    return true
  if kind in (:while :with :parallel_with :block :lambda :method_def :fn_def)
    return false
  each_body_break?(ast_children(node))

# Use the same non-local exit mechanism as return, but scope it to the
# dynamic each call. Normal completion preserves a custom iterator's
# result. On break the value is the original receiver, evaluated once.
-> lower_breakable_each(ctx, node, recv, recv_type)
  wfn = ctx[:func]
  buf = next_temp(wfn)
  frame = next_temp(wfn)
  name = "#each_break" + frame
  slot = ensure_var_slot(wfn, name)
  result = ensure_var_slot(wfn, "#each_result" + frame)
  emit_wire_store_i64(wfn, result, recv)
  emit_wire_call_direct_ptr(wfn, [], "w_block_return_push", buf)
  emit_wire_call_direct_i64_ptr1(wfn, buf, "w_block_return_bits", frame)
  emit_wire_store_i64(wfn, slot, frame)
  sj = next_temp(wfn)
  emit_wire_setjmp(wfn, buf, sj)
  normal = next_temp(wfn)
  emit_wire_icmp_eq_i32(wfn, sj, "0", normal)
  body = next_label(wfn, "each.call")
  done = next_label(wfn, "each.done")
  emit_wire_cond_br(wfn, normal, done, nil, body)
  start_block(wfn, body)
  types = iterator_block_param_types(recv_type, "each")
  if guarded_array_block?(ctx, "each", node.block)
    iter = {receiver: recv, node: node, selector: "each"}
    temp = ensure_i64_value(wfn, lower_block_closure(ctx, node.block, types, false, name, iter))
  else
    closure = lower_block_closure(ctx, node.block, types, false, name)
    temp = emit_dynamic_iterator(ctx, node, recv, "each", ensure_i64_value(wfn, closure))
  emit_wire_store_i64(wfn, result, temp)
  emit_wire_br(wfn, done, nil, nil)
  start_block(wfn, done)
  emit_wire_call_direct_void_ptr1(wfn, buf, "w_block_return_pop")
  value = next_temp(wfn)
  emit_wire_load_i64(wfn, result, value)
  typed_value(:i64, value)

-> resolve_raw_view_receiver_class(ctx, recv_node, recv_type)
  cmod = ctx[:mod]
  if cmod == nil || cmod[:view_raw_classes] == nil
    return nil
  rk = ast_kind(recv_node)
  if rk == :self_ref && ctx[:is_class_method] != true && raw_view_class?(cmod, ctx[:class_name])
    return ctx[:class_name]
  if rk == :call && recv_node.name == "at" && recv_node.block == nil && recv_node.args != nil && recv_node.args.size() == 1 && recv_node.receiver != nil && is_ast_node?(recv_node.receiver)
    cname = ast_get(recv_node.receiver, :name)
    if raw_view_class?(cmod, cname)
      return cname
  if rk == :var && ctx[:local_class_facts] != nil
    lfact = ctx[:local_class_facts][recv_node.name]
    if lfact != nil && raw_view_class?(cmod, lfact[:class_name])
      return lfact[:class_name]
  if recv_type != nil
    tname = "" + recv_type.to_s()
    if raw_view_class?(cmod, tname)
      return tname
  inferred = infer_type(recv_node, ctx[:var_types], cmod[:fn_return_types], lowering_infer_maps)
  if inferred != nil
    iname = "" + inferred.to_s()
    if raw_view_class?(cmod, iname)
      return iname
  nil

-> resolve_raw_view_method_fn(cmod, raw_cls, method_name, argc)
  cur = raw_cls
  guard = 0
  arity_suffix = "." + method_name + "/" + argc.to_s()
  while cur != nil && guard < 64
    dfn = cmod[:class_method_fn_names][cur + arity_suffix]
    if dfn != nil
      return dfn
    mast = cmod[:class_method_asts][cur + arity_suffix]
    if mast == nil && argc == 0
      mast = cmod[:class_method_asts][cur + "." + method_name]
    if mast != nil && mast.params != nil && mast.params.size() == argc
      return class_method_function_name(cur, mast)
    cur = cmod[:class_super_names][cur]
    guard += 1
  nil
