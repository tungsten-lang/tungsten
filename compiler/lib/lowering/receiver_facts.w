# Lowering / receiver_facts — what is known about the class of a receiver, and the direct calls,
# arity checks and `super` that follow from it.
#
# This file deliberately has no `use` directives — see pass_registry.w.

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
        if n_classes == 1 && mod[:deprecation_flags].size() > 0
          exact = method_asts[cur + "." + method_name + "/" + argc.to_s()]
          if exact == nil && def_accepts_arg_count?(base, argc)
            exact = base
          if exact != nil && ast_get(exact, :deprecation) != nil
            warn_deprecated_once(mod[:deprecation_warnings], deprecation_warning(exact, cur))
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
# `super` in a class method, or to a method with a block, keyword or splat
# parameter, or to one that is not known here: the runtime finds the inherited
# method and binds the arguments, or raises.
-> lower_super_dispatch(ctx, args)
  if ctx[:class_name] == nil || ctx[:method_name] == nil
    raise "super outside of method"
  wfn = ctx[:func]
  self_reg = ensure_i64_value(wfn, lower_var(ctx, Tungsten:AST:Var.new("__self")))
  args_reg = ensure_i64_value(wfn, lower_expression(ctx, Tungsten:AST:Array.new(args)))
  name_reg = ensure_i64_value(wfn, lower_expression(ctx, Tungsten:AST:Symbol.new(ctx[:method_name])))
  class_reg = next_temp(wfn)
  emit_wire_load_class(wfn, ctx[:class_name], class_reg)
  temp = next_temp(wfn)
  wire_record_dynamic_method_call(wfn, ctx[:method_name], args.size())
  emit_wire_call_direct_i64(wfn, nil, [self_reg, class_reg, name_reg, args_reg], nil, nil, "w_super_call", nil, nil, temp)
  typed_value(:i64, temp)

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
    return lower_super_dispatch(ctx, args)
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
