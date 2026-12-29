# Lowering / no_raise — closed-world may-raise summaries.
#
# This is a deliberately small effect analysis, not a general effect system.
# It proves only the cases needed to remove redundant rescue setup and to
# propagate `cannot raise` through direct function/method SCCs. Any dynamic or
# unclassified operation stays may-raise. `## no_raise` on a definition is an
# executable-owner promise and acts as a trusted seed, matching Tungsten's
# developer-chosen closed-world contracts.

-> definition_declares_no_raise?(node)
  hints = ast_get(node, :type_hints)
  hints != nil && hints["__function_no_raise"] == :no_raise

-> no_raise_safe_bare_builtin?(mod, node, var_types)
  name = node.name
  argc = node.args == nil ? 0 : node.args.size()
  if argc == 0 && name in ("clock" "argv" "runtime_identity" "flush" "StringBuffer")
    return true
  if argc == 1 && name in ("wvalue_bits" "wvalue_from_bits" "type" "typeof" "is_ast_node?" "ast_kind")
    return true
  if argc == 1 && name == "StringBuffer" && is_ast_node?(node.args[0]) && ast_kind(node.args[0]) == :int
    cap_v = node.args[0].value
    return type(cap_v) == "Int" && cap_v >= 0 && cap_v <= 1073741824
  if argc == 1 && name == "env"
    at = normalize_type_symbol(infer_type(node.args[0], var_types, mod[:fn_return_types], lowering_infer_maps))
    return at == :string
  if argc == 1 && name in ("popcount" "cttz" "clz" "clz32" "ctz" "ctz32" "popcount32")
    at = normalize_type_symbol(infer_type(node.args[0], var_types, mod[:fn_return_types], lowering_infer_maps))
    return is_integer_like_type(at)
  false

-> no_raise_scalar_type?(t)
  if t == nil
    return false
  is_integer_like_type(t) || (t in (:bigint :float :f64 :f32 :string :symbol :bool :char))

-> no_raise_nonzero_int_const?(rhs, is_machine_int)
  if rhs == nil || !is_ast_node?(rhs)
    return false
  rk = ast_kind(rhs)
  if rk == :int
    v = rhs.value
    if type(v) == "Int"
      return v != 0
    if type(v) == "BigInt"
      return true
    return false
  if rk == :unary_op && rhs.op in (:MINUS :PLUS) && rhs.operand != nil && is_ast_node?(rhs.operand) && ast_kind(rhs.operand) == :int
    v = rhs.operand.value
    if type(v) == "Int"
      if v == 0
        return false
      if is_machine_int && rhs.op == :MINUS && v == 1
        return false
      return true
    if type(v) == "BigInt"
      return true
  false

-> no_raise_builtin_receiver_call_safe?(mod, node, var_types)
  recv = node.receiver
  if recv == nil || node.block != nil
    return false
  argc = node.args == nil ? 0 : node.args.size()
  mname = node.name
  if is_ast_node?(recv) && ast_kind(recv) == :class_ref && recv.name == "Math" && argc == 1
    at = normalize_type_symbol(infer_type(node.args[0], var_types, mod[:fn_return_types], lowering_infer_maps))
    if (at in (:float :f64 :f32)) || is_integer_like_type(at)
      return mname in ("sin" "cos" "tan" "atan" "sinh" "cosh" "tanh" "exp" "expm1" "cbrt" "abs")
    return false
  rt = normalize_type_symbol(infer_type(recv, var_types, mod[:fn_return_types], lowering_infer_maps))
  if rt == nil
    return false
  if argc == 0
    if (no_raise_scalar_type?(rt) || rt in (:array :hash :string_buffer) || is_typed_array_type?(rt)) && mname in ("nil?" "class" "frozen?")
      return true
    if no_raise_scalar_type?(rt) && mname in ("to_s" "inspect")
      return true
    if rt == :string
      return mname in ("size" "length" "bytesize" "empty?" "ascii?" "valid_utf8?")
    if rt == :symbol
      return mname in ("size" "length" "empty?" "to_s" "ascii?")
    if rt == :array
      return mname in ("size" "length" "empty?" "first" "last")
    if rt == :hash
      return mname in ("size" "length" "empty?" "keys" "values")
    if rt == :string_buffer
      return mname in ("size" "length" "empty?" "to_s" "clear")
    if is_typed_array_type?(rt)
      return mname in ("size" "length" "empty?")
    if is_integer_like_type(rt)
      return mname in ("abs" "even?" "odd?" "zero?" "positive?" "negative?" "to_i" "to_f" "to_s" "bit_length" "popcount" "sign")
    if rt in (:float :f64 :f32)
      return mname in ("abs" "to_f" "to_s" "nan?" "infinite?" "finite?" "zero?" "positive?" "negative?")
    return false
  if argc == 1
    at0 = normalize_type_symbol(infer_type(node.args[0], var_types, mod[:fn_return_types], lowering_infer_maps))
    if rt == :string && at0 == :string
      return mname in ("starts_with?" "ends_with?" "include?")
    if rt == :array
      if mname == "\[]" && is_integer_like_type(at0)
        return true
      if mname == "push" && is_ast_node?(recv) && ast_kind(recv) == :var && type(recv.name) == "String" && var_types != nil && var_types["__fresh_arr." + recv.name] == :array
        return true
    if rt == :hash && no_raise_scalar_type?(at0)
      return mname in ("has_key?" "key?" "include?" "\[]")
    if rt == :string_buffer && at0 == :string
      return mname in ("append" "<<")
  if argc == 2 && rt == :hash && mname == "\[]=" && is_ast_node?(recv) && ast_kind(recv) == :var && type(recv.name) == "String" && var_types != nil && var_types["__fresh_hash." + recv.name] == :hash
    kt = normalize_type_symbol(infer_type(node.args[0], var_types, mod[:fn_return_types], lowering_infer_maps))
    return no_raise_scalar_type?(kt)
  false

-> no_raise_seed_var_types(node)
  types = {}
  hints = ast_get(node, :type_hints)
  if hints != nil
    hint_keys = hints.keys()
    hi = 0
    while hi < hint_keys.size()
      name = hint_keys[hi]
      if name != "__function_no_raise"
        types[name] = normalize_type_symbol(hints[name])
      hi += 1
  if node.param_types != nil && node.params != nil
    i = 0
    while i < node.param_types.size() && i < node.params.size()
      types[param_runtime_name(node.params[i])] = canonical_signature_type(node.param_types[i])
      i += 1
  enrich_int_locals(node.body, types)

-> no_raise_add_worker_dependencies(mod, workers, dependencies)
  if workers == nil || workers.size() == 0
    return false
  i = 0
  while i < workers.size()
    key = mod[:return_class_set_workers][workers[i]]
    if key == nil
      return false
    dependencies[key] = true
    i += 1
  true

-> no_raise_call_safe?(mod, node, class_name, var_types, dependencies)
  if node.receiver != nil && !no_raise_node_safe?(mod, node.receiver, class_name, var_types, dependencies)
    return false
  if node.args != nil
    i = 0
    while i < node.args.size()
      if !no_raise_node_safe?(mod, node.args[i], class_name, var_types, dependencies)
        return false
      i += 1

  if node.block != nil
    return false

  if node.receiver != nil && ast_kind(node.receiver) == :class_ref && node.receiver.name == "Tungsten" && node.name in ("PROTECT_THE_CORE!" "STOP_THE_PRESS!" "LOCK_THE_DOORS!" "FREEZE_THE_SLAB!" "NO_MORE_INTERNS!" "THE_INTERNSHIP_IS_OVER!")
    return true

  ctor_ctx = {mod: mod, class_name: class_name}
  ctor = class_set_ctor_name(ctor_ctx, node)
  if ctor != nil
    # Resolve the initializer the way lower_method_call does — up the
    # superclass chain, keyed by the CALL SITE's argument count.
    constructor_worker = nil
    ctor_owner = ctor
    ctor_guard = 0
    while ctor_owner != nil && ctor_guard < 64
      constructor_worker = mod[:class_constructor_fn_names][ctor_owner + ".new/" + node.args.size().to_s()]
      if constructor_worker != nil
        break
      ctor_owner = mod[:class_super_names][ctor_owner]
      ctor_guard += 1
    if constructor_worker == nil
      # No summarized initializer for this arity. `.new` either dispatches to
      # one the registry does not index (defaults, keywords, splat, or a block
      # param — see definitions.w's `plain` gate) or, with no constructor at
      # all, raises the arity error the constructor protocol mandates. Neither
      # is a no-raise fact.
      return false
    return no_raise_add_worker_dependencies(mod, [constructor_worker], dependencies)

  receiver_fact = nil
  recv = node.receiver
  if recv != nil && ast_kind(recv) == :self_ref && class_name != nil
    receiver_fact = class_set_compatible(class_name, true)
  elsif recv != nil && ast_kind(recv) == :call
    recv_ctor = class_set_ctor_name(ctor_ctx, recv)
    if recv_ctor != nil
      receiver_fact = class_set_exact_one(recv_ctor)
  workers = return_class_call_worker_keys(mod, node, class_name, receiver_fact)
  if workers.size() > 0
    return no_raise_add_worker_dependencies(mod, workers, dependencies)

  if node.receiver == nil && no_raise_safe_bare_builtin?(mod, node, var_types)
    return true
  if node.receiver != nil && no_raise_builtin_receiver_call_safe?(mod, node, var_types)
    return true
  false

-> no_raise_binary_safe?(mod, node, class_name, var_types, dependencies)
  if !no_raise_node_safe?(mod, node.left, class_name, var_types, dependencies) || !no_raise_node_safe?(mod, node.right, class_name, var_types, dependencies)
    return false
  lt = normalize_type_symbol(infer_type(node.left, var_types, mod[:fn_return_types], lowering_infer_maps))
  rt = normalize_type_symbol(infer_type(node.right, var_types, mod[:fn_return_types], lowering_infer_maps))
  if is_integer_like_type(lt) && is_integer_like_type(rt)
    # Integer division/remainder can raise on zero unless the divisor is a
    # proven non-zero integer constant. Add/sub/mul, comparisons, and bit
    # operations are total over Tungsten integers (overflow promotes).
    if node.op in (:SLASH :PERCENT)
      return no_raise_nonzero_int_const?(node.right, is_machine_int_type(lt) || is_machine_int_type(rt))
    return true
  if (lt in (:float :f64 :f32)) && (rt in (:float :f64 :f32))
    # IEEE float division produces infinities/NaN; it is not a language raise.
    return true
  if ((is_integer_like_type(lt) && (rt in (:float :f64 :f32))) || ((lt in (:float :f64 :f32)) && is_integer_like_type(rt))) && (node.op in (:PLUS :MINUS :STAR :SLASH :PERCENT :LT :GT :LTE :GTE :EQ :NEQ))
    return true
  if lt == :string && rt == :string && (node.op in (:PLUS :EQ :NEQ :LT :GT :LTE :GTE))
    return true
  if (node.op in (:EQ :NEQ)) && no_raise_scalar_type?(lt) && no_raise_scalar_type?(rt)
    return true
  false

-> no_raise_node_safe?(mod, node, class_name, var_types, dependencies)
  if node == nil
    return true
  if type(node) == "Array"
    i = 0
    while i < node.size()
      if !no_raise_node_safe?(mod, node[i], class_name, var_types, dependencies)
        return false
      i += 1
    return true
  if !is_ast_node?(node)
    return true
  kind = ast_kind(node)
  # A variable spelling n! can dispatch factorial after name resolution.
  # Its negative-input exception must retain the enclosing rescue frame.
  if kind == :var && node.name.ends_with?("!")
    return false
  if kind == :raise
    return false
  if kind == :call
    return no_raise_call_safe?(mod, node, class_name, var_types, dependencies)
  # A bare identifier that names a source function, or an instance method of
  # the enclosing class hierarchy (implicit `self.name`), is a zero-argument
  # CALL (lower_var resolves it that way); treating it as a plain variable
  # read summarized `begin boom0 rescue ...` and `begin verify! rescue ...`
  # as no-raise and let the raise escape the landing pad. Locals shadow both,
  # so a name with a recorded local type stays a read.
  if kind == :var && (var_types == nil || var_types[node.name] == nil) && ((mod[:known_calls] != nil && mod[:known_calls][node.name] != nil) || class_has_instance_method?(mod, class_name, node.name))
    synthetic_call = Tungsten:AST:Call.new(nil, node.name, [], nil)
    return no_raise_call_safe?(mod, synthetic_call, class_name, var_types, dependencies)
  if kind == :binary_op
    return no_raise_binary_safe?(mod, node, class_name, var_types, dependencies)
  if kind == :compound_assign
    # A property/index assignment also dispatches a writer. Proving its
    # read and arithmetic safe does not prove the setter cannot raise.
    if !(ast_kind(node.target) in (:var :ivar))
      return false
    synthetic = Tungsten:AST:BinaryOp.new(node.target, node.op, node.value)
    return no_raise_binary_safe?(mod, synthetic, class_name, var_types, dependencies)
  if kind == :assign
    if node.target == nil || !(ast_kind(node.target) in (:var :ivar))
      return false
    safe = no_raise_node_safe?(mod, node.value, class_name, var_types, dependencies)
    if safe && node.target != nil && ast_kind(node.target) == :var && type(node.target.name) == "String"
      tname = node.target.name
      inferred = infer_type(node.value, var_types, mod[:fn_return_types], lowering_infer_maps)
      if inferred != nil
        var_types[tname] = normalize_type_symbol(inferred)
      if node.value != nil && is_ast_node?(node.value) && ast_kind(node.value) == :array
        var_types["__fresh_arr." + tname] = :array
      else
        var_types.delete("__fresh_arr." + tname)
      if node.value != nil && is_ast_node?(node.value) && ast_kind(node.value) == :hash_literal
        var_types["__fresh_hash." + tname] = :hash
      else
        var_types.delete("__fresh_hash." + tname)
    return safe
  if kind == :unary_op
    if !no_raise_node_safe?(mod, node.operand, class_name, var_types, dependencies)
      return false
    ut = normalize_type_symbol(infer_type(node.operand, var_types, mod[:fn_return_types], lowering_infer_maps))
    if (node.op in (:MINUS :PLUS :TILDE)) && is_integer_like_type(ut)
      return true
    if (node.op in (:MINUS :PLUS)) && (ut in (:float :f64 :f32))
      return true
    return false
  if kind == :type_ascription
    if fold_type_hint?(node.type_hint)
      return false
    if !no_raise_node_safe?(mod, node.expression, class_name, var_types, dependencies)
      return false
    et = normalize_type_symbol(infer_type(node.expression, var_types, mod[:fn_return_types], lowering_infer_maps))
    ht = normalize_type_symbol(node.type_hint)
    if et == nil || ht == nil
      return false
    if is_integer_like_type(et) && is_integer_like_type(ht)
      return true
    if ((et in (:float :f64 :f32)) || is_integer_like_type(et)) && (ht in (:float :f64 :f32))
      return true
    return et == ht
  if kind == :passthrough
    return no_raise_node_safe?(mod, node.expression, class_name, var_types, dependencies) && no_raise_node_safe?(mod, node.value, class_name, var_types, dependencies)
  if kind == :range
    if !no_raise_node_safe?(mod, node.from, class_name, var_types, dependencies) || !no_raise_node_safe?(mod, node.to, class_name, var_types, dependencies)
      return false
    ft = normalize_type_symbol(infer_type(node.from, var_types, mod[:fn_return_types], lowering_infer_maps))
    if !is_integer_like_type(ft)
      return false
    if node.to != nil
      tt = normalize_type_symbol(infer_type(node.to, var_types, mod[:fn_return_types], lowering_infer_maps))
      if !is_integer_like_type(tt)
        return false
    return true
  if kind == :hash_literal
    entries = node.entries
    if entries == nil || entries.size() == 0
      return true
    ei = 0
    while ei < entries.size()
      entry = entries[ei]
      ek = entry[0]
      ev = entry[1]
      if ek == nil || !is_ast_node?(ek) || !(ast_kind(ek) in (:key :symbol :string :int :float :bool))
        return false
      if !no_raise_node_safe?(mod, ek, class_name, var_types, dependencies) || !no_raise_node_safe?(mod, ev, class_name, var_types, dependencies)
        return false
      ei += 1
    return true
  if kind == :string_interp
    parts = node.parts
    if parts == nil
      return true
    pi = 0
    while pi < parts.size()
      part = parts[pi]
      if part[0] != :str
        pexpr = part[1]
        if !no_raise_node_safe?(mod, pexpr, class_name, var_types, dependencies)
          return false
        pt = normalize_type_symbol(infer_type(pexpr, var_types, mod[:fn_return_types], lowering_infer_maps))
        if !no_raise_scalar_type?(pt)
          return false
      pi += 1
    return true
  if kind == :typed_array_new
    if !(node.element_type in ("i8" "u8" "i16" "u16" "i32" "u32" "i64" "u64" "f32" "f64" "bool"))
      return false
    if node.size == nil || !is_ast_node?(node.size) || ast_kind(node.size) != :int
      return false
    sv = node.size.value
    return type(sv) == "Int" && sv >= 0 && sv <= 67108864
  if kind == :with
    wbindings = node.bindings
    if wbindings == nil || wbindings.size() == 0
      return false
    inner_types = class_set_copy_env(var_types)
    wbi = 0
    while wbi < wbindings.size()
      wb = wbindings[wbi]
      wvar = wb[0]
      wcoll = wb[1]
      if wvar == nil || wcoll == nil || !is_ast_node?(wcoll) || ast_kind(wcoll) != :range
        return false
      if !no_raise_node_safe?(mod, wcoll, class_name, inner_types, dependencies)
        return false
      inner_types[wvar.name] = :int
      wbi += 1
    return no_raise_node_safe?(mod, node.body, class_name, inner_types, dependencies)
  if kind == :begin
    # A real rescue consumes every raise from its try body. The rescue and
    # ensure bodies execute outside that protection and must prove safe.
    has_rescue = node.rescue_body != nil || node.rescue_var != nil
    if !has_rescue && !no_raise_node_safe?(mod, node.body, class_name, class_set_copy_env(var_types), dependencies)
      return false
    if !no_raise_node_safe?(mod, node.rescue_body, class_name, class_set_copy_env(var_types), dependencies)
      return false
    return no_raise_node_safe?(mod, node.ensure_body, class_name, class_set_copy_env(var_types), dependencies)
  if kind == :rescue_expr
    # The guarded expression cannot escape through raise; only the fallback's
    # effects can make the enclosing function raise.
    return no_raise_node_safe?(mod, node.fallback, class_name, class_set_copy_env(var_types), dependencies)
  if kind in (:fn_def :method_def :class_def :module_def :trait_def :block)
    return true
  # Everything else stays may-raise, as the contract at the top of this file
  # states. Only forms that perform NO dispatch of their own — literals, plain
  # reads, and structural control flow — delegate the question to their
  # children below. `yield`, `super`, `<<`, string interpolation, `case`
  # comparisons and every dated/quantity/regex literal all invoke code this
  # analysis has not summarized; walking their children would prove nothing
  # and used to elide the enclosing landing pad, silently skipping `ensure`
  # and letting a rescued exception escape.
  if !(kind in (:program :if :while :and :or :not :return :break :next :nil_lit :bool :int :float :string :symbol :char :codepoint :array :var :ivar :cvar :gvar :self_ref :class_ref :key :param :magic_constant :return_nil))
    return false
  children = ast_children_nested(node)
  i = 0
  while i < children.size()
    if !no_raise_node_safe?(mod, children[i], class_name, var_types, dependencies)
      return false
    i += 1
  true

-> infer_no_raise_fixed_point(mod, expressions, ordered_class_exprs)
  if mod[:method_tables_locked] != true && mod[:auto_closed_world_devirt] != true
    return nil
  collected = mod[:return_class_collected]
  if collected == nil
    collected = collect_return_class_definitions(mod, expressions, ordered_class_exprs)
  definitions = collected[:definitions]
  keys = definitions.keys()
  candidates = {}
  dependencies_by_key = {}
  promised = {}
  core_prepass = mod[:incremental_core_cache_hit] == true && mod[:incremental_core_cache_entry] != nil ? mod[:incremental_core_cache_entry][:core_prepass] : nil
  cached_nr = core_prepass != nil ? core_prepass[:no_raise_candidates] : nil
  i = 0
  while i < keys.size()
    key = keys[i]
    definition = definitions[key]
    node = definition[:node]
    if cached_nr != nil && definition_from_core?(node)
      is_safe = cached_nr[key] == true
      candidates[key] = is_safe
      if is_safe
        promised[key] = true
      dependencies_by_key[key] = {}
    elsif definition_declares_no_raise?(node)
      candidates[key] = true
      promised[key] = true
      dependencies_by_key[key] = {}
    else
      dependencies = {}
      candidates[key] = no_raise_node_safe?(mod, node.body, definition[:class_name], no_raise_seed_var_types(node), dependencies)
      dependencies_by_key[key] = dependencies
    i += 1

  # Greatest fixed point: a recursive SCC whose local operations are total
  # remains no-raise; one may-raise member invalidates its callers until the
  # graph converges.
  changed = true
  while changed
    changed = false
    i = 0
    while i < keys.size()
      key = keys[i]
      if candidates[key] == true && promised[key] != true
        deps = dependencies_by_key[key].keys()
        di = 0
        while di < deps.size()
          if candidates[deps[di]] != true
            candidates[key] = false
            changed = true
            break
          di += 1
      i += 1

  result = {}
  worker_names = collected[:workers].keys()
  i = 0
  while i < worker_names.size()
    worker = worker_names[i]
    canonical = collected[:workers][worker]
    if candidates[canonical] == true
      result[worker] = true
    i += 1
  mod[:no_raise_workers] = result
  if mod[:incremental_core_cache_status] == :miss
    if mod[:core_prepass_snapshot] == nil
      mod[:core_prepass_snapshot] = {}
    core_nr = {}
    i = 0
    while i < keys.size()
      key = keys[i]
      if candidates[key] == true && definition_from_core?(definitions[key][:node])
        core_nr[key] = true
      i += 1
    mod[:core_prepass_snapshot][:no_raise_candidates] = core_nr
  nil

-> body_cannot_raise?(ctx, body)
  if ctx[:overflow_mode] == :trap
    return false
  dependencies = {}
  types = class_set_copy_env(ctx[:var_types])
  if !no_raise_node_safe?(ctx[:mod], body, ctx[:class_name], types, dependencies)
    return false
  deps = dependencies.keys()
  i = 0
  while i < deps.size()
    if ctx[:mod][:no_raise_workers][deps[i]] != true
      return false
    i += 1
  true

-> direct_callee_cannot_raise?(mod, fn_name)
  if fn_name == nil
    return false
  if fn_name in ("w_bigint_abs_alias" "__w_bigint_compare_src")
    return true
  mod != nil && mod[:no_raise_workers] != nil && mod[:no_raise_workers][fn_name] == true

-> recycle_scope_needs_cleanup?(ctx, wfn)
  if ctx == nil || wfn == nil || ctx[:block_return_frame] != nil || ctx[:overflow_mode] == :trap
    return true
  depth = wfn[:scope_recycle_stack].size()
  if depth <= 0
    return true
  scope_body = nil
  scope_eh = 0
  if depth == 1
    scope_body = ctx[:fn_body]
    scope_eh = 0
  else
    bodies = wfn[:scope_ast_bodies]
    if bodies != nil && depth - 1 < bodies.size() && bodies[depth - 1] != nil
      entry = bodies[depth - 1]
      scope_body = entry[:body]
      scope_eh = entry[:eh_depth]
  if scope_body == nil || wfn[:eh_depth] != scope_eh
    return true
  !body_cannot_raise?(ctx, scope_body)
