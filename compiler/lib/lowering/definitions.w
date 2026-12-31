# Lowering / definitions — everything that defines new named things:
# methods, functions, classes, traits, ivars, cvars, plus go and yield.
#
# Includes the method-body analysis suite (fn_body_*, has_yield_*,
# returns_only_int?, all_params_i64?, body_is_param_passthrough?,
# method_lowering_analysis, method_runtime_arity, memo-table tracking),
# the actual lowerers (lower_method_def, lower_fn_def, lower_class_def,
# lower_class_method, lower_static_method_boxed_wrapper, lower_accessors,
# lower_cvar / lower_ivar / lower_cvar_set / lower_ivar_set_expr,
# lower_on_guard), and lower_go / lower_yield.
#
# Depends on pass_registry.w, analysis.w, blocks.w, calls.w,
# control_flow.w. This file deliberately has no `use` directives —
# see pass_registry.w.


# A typed float parameter (f64/f32) that a block captures gets a FLOAT slot
# holding the raw value, like every machine-float local: lower_var reads a
# machine-float name's slot with float_load_op, and a block that captured it
# reads the shared slot the same way. The parameter itself arrives boxed (the
# boxed float ABI), so it is unboxed here. Spilling the boxed entry bits into
# an i64 slot instead made both readers see the NaN-box bias in the mantissa
# (0.8 -> 0.83125, -1.8 -> -1.8625): spec/compiler/typed_float_param_capture_spec.w.
-> captured_float_param?(t)
  t != nil && !is_raw_int_storage_type(t) && is_machine_float_type(t)

-> store_captured_float_param(child_ctx, new_fn, pname, ptr, t)
  src = child_ctx[:bindings][pname]
  if src == nil
    src = llvm_param_reg(pname)
  raw = nil
  if new_fn[:llvm_param_types] != nil
    raw = src
  elsif t in (:f32 :raw_f32)
    raw = ensure_raw_f32(new_fn, typed_value(:i64, src))
  else
    raw = ensure_raw_f64(new_fn, typed_value(:i64, src))
  emit_float_store(new_fn, t, ptr, raw)
  child_ctx[:bindings][pname] = nil
  nil

-> raw_float_signature_types?(param_types, return_type)
  if param_types == nil || return_type == nil
    return false
  rt = normalize_type_symbol(return_type)
  if !(rt in (:f64 :f32 :i64 :u64))
    return false
  has_float = rt in (:f64 :f32)
  i = 0
  while i < param_types.size()
    pts = param_types[i].to_s()
    ptsl = pts.size()
    pt = nil
    if ptsl >= 3 && pts.slice(ptsl - 2, 2) == "\[]"
      pt = typed_array_etype_to_sym(pts.slice(0, ptsl - 2))
    else
      pt = normalize_type_symbol(param_types[i])
    if pt in (:f64 :f32)
      has_float = true
    elsif !(pt in (:i64 :u64)) && !is_typed_array_type?(pt)
      return false
    i += 1
  has_float

-> has_yield_node(body)
  if body == nil
    return false
  i = 0
  while i < body.size()
    if has_yield_in_node(body[i])
      return true
    i += 1
  false

-> explicit_block_param_name(params)
  if params == nil
    return nil
  i = 0
  while i < params.size()
    if params[i].block_param == true
      return param_runtime_name(params[i])
    i += 1
  nil

-> param_runtime_name(param)
  if param.block_param == true && param.name == "&"
    return "__yield_block"
  param.name

-> method_yield_block_name(params, body)
  explicit_name = explicit_block_param_name(params)
  if explicit_name != nil
    return explicit_name
  # A block-presence query needs the same hidden closure slot as `yield`, even
  # when the method never invokes the block. This keeps `-> probe; block?`
  # entirely self-hosted in the compiler ABI rather than consulting runtime C.
  if !has_yield_node(body)
    return nil
  "__block"

# -- Keyword-argument entry prologue --
# Call sites pass a kwargs group (`f(x, align: "r")`) as ONE hash argument
# marked W_HASH_FLAG_KWARGS (literals.w; the interpreter marks in eval). A
# callee that declares keyword params (`align: "l"`) rebinds its slots by
# NAME at entry through the shared runtime algorithm (w_kwargs_remap12 in
# runtime.c, mirrored by interpreter.w call_w_method): positional args
# before the group keep their slots, a trailing closure right-aligns, each
# keyword slot takes hash[name] (else nil, so the existing default guard
# fires), and leftover keys form a residual hash placed at the first free
# non-keyword slot. Signatures without keyword params emit nothing — the
# group stays an ordinary trailing hash (`options = {}` collapse).
#
# arg_slot_names are the value-receiving LLVM params in declaration order
# (declared params plus any implicit __block; __self excluded). Rebinding
# goes through child_ctx bindings plus a kw_rebound map that the unbox /
# ivar-assign / default-guard emitters consult for their inputs.
-> emit_kwargs_prologue(child_ctx, new_fn, params, arg_slot_names)
  has_kw = false
  i = 0
  while i < params.size()
    if is_ast_node?(params[i]) && params[i].keyword == true
      has_kw = true
    i += 1
  if !has_kw
    return nil
  n = arg_slot_names.size()
  if n > 12
    return nil
  blk = -1
  i = 0
  while i < params.size()
    if params[i].block_param == true
      blk = i
    i += 1
  if blk == -1 && n > params.size()
    blk = params.size()
  pairs = ""
  i = 0
  while i < params.size()
    if params[i].keyword == true
      if pairs != ""
        pairs = pairs + ","
      pairs = pairs + i.to_s() + ":" + params[i].name
    i += 1
  spec = n.to_s() + ";" + pairs + ";" + blk.to_s()
  spec_tv = lower_string(child_ctx, Tungsten:AST:String.new(spec))
  spec_reg = ensure_i64_value(new_fn, spec_tv)
  remap_args = [spec_reg]
  i = 0
  while i < 12
    if i < n
      remap_args.push(llvm_param_reg(arg_slot_names[i]))
    else
      remap_args.push(w_nil.to_s())
    i += 1
  did = next_temp(new_fn)
  emit_wire_call_direct_i64(new_fn, nil, remap_args, nil, nil, "w_kwargs_remap12", nil, nil, did)
  kw_rebound = {}
  i = 0
  while i < n
    slot_temp = next_temp(new_fn)
    emit_wire_call_direct_i64(new_fn, nil, [did, llvm_param_reg(arg_slot_names[i])], nil, nil, "w_kwargs_slot_" + i.to_s(), nil, nil, slot_temp)
    kw_rebound[arg_slot_names[i]] = slot_temp
    child_ctx[:bindings][arg_slot_names[i]] = slot_temp
    i += 1
  child_ctx[:kw_rebound] = kw_rebound
  nil

# The remapped entry value for a param slot: the kwargs-prologue rebind
# when one was emitted, the raw %param otherwise. Inputs for the unbox /
# ivar-assign / default-guard emitters.
-> kwargs_param_input(child_ctx, pname)
  kw_rebound = child_ctx[:kw_rebound]
  if kw_rebound != nil && kw_rebound[pname] != nil
    return kw_rebound[pname]
  llvm_param_reg(pname)

# Resolve the boxed missing-argument sentinel before a typed entry unboxes it.
# Earlier parameter bindings are already available to dependent defaults.
-> defaulted_param_input(child_ctx, new_fn, param)
  pname = param_runtime_name(param)
  input = kwargs_param_input(child_ctx, pname)
  if param.default == nil
    return input
  is_nil = next_temp(new_fn)
  emit_wire_icmp_i64(new_fn, input, "eq", w_nil.to_s(), is_nil)
  default_val = lower_expression(child_ctx, param.default)
  default_reg = ensure_i64_value(new_fn, default_val)
  result = next_temp(new_fn)
  emit_wire_select_i64(new_fn, is_nil, input, result, default_reg)
  result

# A parameter also used as a collection binding needs a boxed entry
# value: an empty loop leaves the original parameter in that same slot.
-> bind_with_element_param(ctx, name, input, raw_abi)
  wfn = ctx[:func]
  pt = ctx[:var_types][name]
  if raw_abi && is_raw_int_storage_type(pt)
    input = ensure_i64_value(wfn, typed_value(raw_machine_value_type(pt), input))
  elsif raw_abi && is_machine_float_type(pt)
    input = ensure_i64_value(wfn, typed_value(raw_float_value_type(pt), input))
  ctx[:bindings][name] = input
  ctx[:var_types].delete(name)

-> method_lowering_analysis(node)
  cached = ast_analysis_get(node)
  if cached != nil
    return cached

  yield_block_name = method_yield_block_name(node.params, node.body)
  needs_block_return = has_nonlocal_block_return(node.body)
  cached = {
    yield_block_name: yield_block_name,
    needs_block_return: needs_block_return
  }
  node.lowering_analysis = cached
  cached

-> method_runtime_arity(node)
  arity = node.params.size() + 1
  if method_lowering_analysis(node)[:yield_block_name] == "__block"
    arity += 1
  arity

# Widest signature the runtime's dynamic dispatch calls through the native
# spread entry (self + this many arguments) — runtime.h W_METHOD_SPREAD_MAX,
# which must agree. A wider method registers its argv entry instead (see
# lower_method_argv_entry), so dynamic dispatch reaches every arity.
-> method_spread_max
  8

-> method_needs_argv_entry?(node)
  method_runtime_arity(node) - 1 > method_spread_max()

-> method_argv_entry_name(fn_name)
  fn_name + "__argv"

# The function a method def registers in the runtime method table: the method
# itself, or the boxed wrapper of a raw-ABI class method.
-> method_dispatch_fn_name(cname, node)
  if node.is_class_method == true && static_method_raw_abi?(node)
    return static_method_wrapper_name(cname, node)
  class_method_function_name(cname, node)

# What the runtime method table holds for a method def: its dispatch function,
# or that function's argv entry when the method is wider than method_spread_max.
-> method_table_fn_name(cname, node)
  fn_name = method_dispatch_fn_name(cname, node)
  if method_needs_argv_entry?(node)
    return method_argv_entry_name(fn_name)
  fn_name

# The argv entry a method wider than method_spread_max registers in place of
# its native one: `entry(__self, __argv)` loads the bound argument slots from
# the address __argv carries (the runtime has already nil-padded them and
# collected any *rest) and calls the method with them.
-> lower_method_argv_entry(mod, class_name, node, target_fn_name, definition_path)
  argc = method_runtime_arity(node) - 1
  entry_fn = build_function(method_argv_entry_name(target_fn_name), ["__self", "__argv"], "i64", false, [])
  entry_fn[:source_kind] = node.is_class_method == true ? :static_wrapper : :method
  entry_fn[:source_method] = node.name
  entry_fn[:source_class] = class_name
  entry_fn[:source_path] = definition_path
  entry_fn[:source_line] = node.line
  replace_or_append_function(mod, entry_fn)
  slots = next_temp(entry_fn)
  emit_wire_inttoptr_i64(entry_fn, slots, llvm_param_reg("__argv"))
  call_args = [llvm_param_reg("__self")]
  i = 0
  while i < argc
    slot_ptr = next_temp(entry_fn)
    emit_wire_gep_array(entry_fn, slots, argc, i, slot_ptr)
    arg = next_temp(entry_fn)
    emit_wire_load_ptr(entry_fn, slot_ptr, arg)
    call_args.push(arg)
    i += 1
  result = next_temp(entry_fn)
  emit_wire_call_direct_i64(entry_fn, nil, call_args, nil, nil, target_fn_name, nil, nil, result)
  emit_wire_ret_i64(entry_fn, nil, result)
  finalize_function(entry_fn)

-> method_splat_index(node)
  if node.params == nil
    return -1
  i = 0
  while i < node.params.size()
    if node.params[i].splat == true
      return i
    i += 1
  -1

-> method_trailing_kw_count(node)
  if node.params == nil
    return 0
  splat = method_splat_index(node)
  count = 0
  i = splat + 1
  while i < node.params.size()
    if node.params[i].keyword == true
      count += 1
    i += 1
  count

# Packed signature flags passed to w_class_add_method_splat_wv /
# w_class_add_static_method_splat_wv when dynamic argument binding needs
# splat, trailing keyword-param count, or block-slot right-alignment:
#   -1: plain/range signature (no splat, no optional-before-block)
#   0..254: legacy plain splat index (no trailing kwargs, no block slot)
#   0x100000 | ((splat+1)&0xFF) | ((kw_count&0xFF)<<8) | (has_block<<16)
-> method_encoded_splat_flags(node, arity, min_arity)
  splat = method_splat_index(node)
  kw_count = method_trailing_kw_count(node)
  has_block = 0
  if method_lowering_analysis(node)[:yield_block_name] != nil || method_block_param_index(node) >= 0
    has_block = 1
  if splat < 0
    if has_block == 1 && min_arity < arity
      return 1048576 + (has_block << 16)
    return -1
  if kw_count == 0 && has_block == 0
    return splat
  1048576 + ((splat + 1) & 255) + ((kw_count & 255) << 8) + (has_block << 16)

-> method_block_param_index(node)
  if node.params == nil
    return -1
  i = 0
  while i < node.params.size()
    if node.params[i].block_param == true
      return i
    i += 1
  -1

# Minimum runtime arity accepted without falling back by name. A block slot is
# supplied separately by source calls and is optional; trailing default-valued
# parameters are optional too. Recording their range lets a subclass defaulted
# method override an ancestor's smaller exact-arity stub.
-> method_min_runtime_arity(node)
  splat_index = method_splat_index(node)
  if splat_index >= 0
    # __self plus every required fixed positional parameter. The splat itself
    # accepts zero values; defaults, keywords, and the block slot are optional
    # regardless of whether they appear before or after it.
    arity = 1
    i = 0
    while i < node.params.size()
      p = node.params[i]
      if p.splat != true && p.block_param != true && p.keyword != true && p.default == nil
        arity += 1
      i += 1
    return arity
  arity = method_runtime_arity(node)
  if method_lowering_analysis(node)[:yield_block_name] == "__block"
    arity -= 1
  i = 0
  while i < node.params.size()
    if node.params[i].block_param == true
      arity -= 1
    i += 1
  i = node.params.size() - 1
  while i >= 0
    if node.params[i].block_param == true
      i -= 1
      next
    if node.params[i].default == nil && node.params[i].keyword != true
      break
    arity -= 1
    i -= 1
  arity

-> mark_memo_table_used(mod, call_key)
  mod[:used_memo_tables][call_key] = true
  nil

# Hash iteration is insertion order (spec §4.2.3), so used_memo_tables
# itself carries first-use order — no side array needed.
-> prepend_memo_table_initializers(main_fn, mod)
  memo_keys = mod[:used_memo_tables].keys()
  if memo_keys.size() == 0
    return nil

  init_instructions = []
  mi = 0
  while mi < memo_keys.size()
    global_name = mod[:fn_memo_tables][memo_keys[mi]]
    if global_name != nil
      init_temp = next_temp(main_fn)
      init_instructions.push(wire_make_memo_init(init_temp))
      init_instructions.push(wire_make_store_memo_ptr(global_name, init_temp))
    mi += 1

  if init_instructions.size() == 0
    return nil

  entry = main_fn[:blocks][0]
  old_instructions = entry[:instructions]
  new_instructions = []
  i = 0
  while i < init_instructions.size()
    new_instructions.push(init_instructions[i])
    i += 1
  i = 0
  while i < old_instructions.size()
    new_instructions.push(old_instructions[i])
    i += 1
  entry[:instructions] = new_instructions
  nil

-> has_yield_in_node(node)
  if node == nil
    return false
  t = ast_kind(node)
  case t
  when :var
    # Bare zero-argument calls are represented as :var nodes. Both spellings
    # reserve the hidden block slot; only block? is idiomatic Tungsten.
    return node.name in ("block?" "block_given?")
  when :yield
    return true
  when :return
    return has_yield_in_node(node.value)
  when :if
    # Conditions count too: `block? ? a : b` and `if block?` need the slot.
    if has_yield_in_node(node.condition) || has_yield_node(node.then_body)
      return true
    if node.elsif_clauses != nil
      i = 0
      while i < node.elsif_clauses.size()
        if has_yield_in_node(node.elsif_clauses[i][0]) || has_yield_node(node.elsif_clauses[i][1])
          return true
        i += 1
    if has_yield_node(node.else_body)
      return true
    return false
  when :while
    return has_yield_in_node(node.condition) || has_yield_node(node.body)
  when :with, :parallel_with
    return has_yield_node(node.body)
  when :assign, :compound_assign
    # `acc = &(acc, item)` (Enumerable#reduce) — the yield is the RHS of an
    # assignment. Without this, reduce analyzes as taking no block and drops its
    # block param while still yielding to %__block (undefined IR).
    if has_yield_in_node(node.value)
      return true
    return has_yield_in_node(node.target)
  when :passthrough
    # `$size -> &(self[i]) : self` (SmallArray/BigArray#each) parses as a
    # passthrough whose expression is `$size.each { &(self[i]) }` — the yield
    # is buried in the call's block. Without recursing here (and through :call
    # / :block below), a specialized each whose `&` param flag didn't survive
    # the clone analyzes as taking no block, so its signature drops the block
    # param while its body still yields to %__block (undefined IR). Only a real
    # :yield node returns true, so plain blocks stay false.
    if has_yield_in_node(node.expression)
      return true
    return has_yield_in_node(node.value)
  when :type_ascription
    return has_yield_in_node(node.expression)
  when :block
    return has_yield_node(node.body)
  when :call
    if node.receiver == nil && node.name in ("block?" "block_given?") && (node.args == nil || node.args.size() == 0)
      return true
    if node.block != nil && has_yield_in_node(node.block)
      return true
    if node.args != nil
      ai = 0
      while ai < node.args.size()
        if has_yield_in_node(node.args[ai])
          return true
        ai += 1
    return false
  when :case
    if node.whens != nil
      i = 0
      while i < node.whens.size()
        if has_yield_node(node.whens[i].body)
          return true
        i += 1
    return has_yield_node(node.else_body)
  when :case_value
    if node.arms != nil
      i = 0
      while i < node.arms.size()
        if has_yield_node(node.arms[i].body)
          return true
        i += 1
    return has_yield_node(node.else_body)
  when :begin
    if has_yield_node(node.body)
      return true
    return has_yield_node(node.rescue_body)
  else
    false

# Enrich a base type map (params) with int-shaped LOCAL types via a conservative
# forward scan. body_returns_only_int? only sees param types in child_var_types, so
# a fn that returns a COMPUTED local (`hi = mulhi(a,b); hi`) infers nil at the tail
# and is wrongly denied the raw ABI — boxing/truncating its u64 params. int_shaped_node?
# is conservative (clearly-int exprs only), so this only marks definitely-int locals.
# With fn_return_types, a local bound to a typed-signature call whose declared or
# inferred return is a 64-bit machine int counts too (see typed_call_machine_int_type).
# The raw-ABI prepass only runs for typed definitions, so shift trees over
# machine-int leaves count as int-shaped there, as in the promotion walk.
TYPED_INT_SHAPE_CTX = {promote_typed_context: true}

-> enrich_int_locals(body, base, fn_return_types = nil)
  m = {}
  ks = base.keys()
  ki = 0
  while ki < ks.size()
    m[ks[ki]] = base[ks[ki]]
    ki += 1
  scan_int_local_assigns(body, m, fn_return_types)
  m

# A bare call that resolves to a typed-signature overload returning a 64-bit
# machine int. The raw-ABI prepass runs before every callee's ABI is known, so
# this reads the overload's return type, never raw_callable_fns: the answer must
# not depend on definition order. The tail check (body_returns_only_int?) already
# trusts the same fn_return_types entry for a tail call; this extends it to a
# local that carries such a call's result to the tail (`x = mix(a); mix(x ^ b)`).
-> typed_call_machine_int_type(node, var_types, fn_return_types)
  if fn_return_types == nil || node == nil || !is_ast_node?(node) || ast_kind(node) != :call
    return nil
  if node.receiver != nil || node.block != nil
    return nil
  args = node.args
  if args == nil || args.size() == 0
    return nil
  arg_types = inferred_arg_types(args, var_types, fn_return_types, lowering_infer_maps)
  typed_key = typed_call_signature_key(node.name, arg_types)
  if typed_key == node.name
    return nil
  if fn_return_types[typed_key] == nil
    wkey = widened_typed_key(fn_return_types, node.name, arg_types, "__widen_rt_index")
    if wkey != nil
      typed_key = wkey
  rt = normalize_type_symbol(fn_return_types[typed_key])
  if is_machine_int64_type(rt)
    return rt
  nil

-> scan_int_local_assigns(nodes, m, fn_return_types = nil)
  if nodes == nil
    return nil
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if n != nil && is_ast_node?(n)
      t = ast_kind(n)
      if t == :assign && n.target != nil && ast_kind(n.target) == :var
        name = n.target.name
        if m[name] == nil
          hint_type = nil
          if n.type_hint != nil
            hint_type = normalize_type_symbol(n.type_hint)
          # Explicit local machine annotations are stronger evidence than
          # structural inference and must participate in the raw-ABI prepass.
          # Without this, a chain of u128/u64 temporaries can lower natively in
          # the body yet make its bare tail local infer as nil, causing callers
          # and the callee to fall back to the boxed ABI.
          if hint_type != nil && is_raw_int_storage_type(hint_type)
            m[name] = hint_type
          elsif int_shaped_node?(n.value, m, TYPED_INT_SHAPE_CTX)
            m[name] = :i64
          else
            call_rt = typed_call_machine_int_type(n.value, m, fn_return_types)
            if call_rt != nil
              m[name] = call_rt
      if t == :if
        scan_int_local_assigns(n.then_body, m, fn_return_types)
        scan_int_local_assigns(n.else_body, m, fn_return_types)
        if n.elsif_clauses != nil
          j = 0
          while j < n.elsif_clauses.size()
            scan_int_local_assigns(n.elsif_clauses[j][1], m, fn_return_types)
            j += 1
      if t == :while || t == :with
        scan_int_local_assigns(n.body, m, fn_return_types)
    i += 1

# Type-shape predicate for return values. Accepts any int-compatible
# inference; rejects :bool, :string, :nil, :float, etc. so the raw-
# callable optimization doesn't forward a tagged WValue as a raw int.
-> int_compatible_return_type?(t)
  if t == nil
    return false
  t in (:int :i64 :u64 :i32 :u32 :i16 :u16 :i8 :u8 :i4 :u4 :raw_int :raw_i64 :raw_u64)

-> body_returns_only_int?(body, var_types, fn_return_types)
  if body == nil
    return false
  i = 0
  while i < body.size()
    if !node_returns_only_int?(body[i], var_types, fn_return_types, i == body.size() - 1)
      return false
    i += 1
  true

-> node_returns_only_int?(node, var_types, fn_return_types, is_tail)
  if node == nil
    return true
  if !is_ast_node?(node)
    return true
  nt = ast_kind(node)
  if nt == :return
    if node.value == nil
      # bare `return` returns nil — not int.
      return false
    rt = infer_type(node.value, var_types, fn_return_types, lowering_infer_maps)
    return int_compatible_return_type?(rt)
  # A tail conditional without an else returns nil on fallthrough.
  # Even if every explicit return is an integer, that path needs a box.
  if is_tail && nt == :if && (node.else_body == nil || node.else_body.empty?())
    return false
  if is_tail && nt != :if && nt != :case && nt != :case_value && nt != :while
    rt = infer_type(node, var_types, fn_return_types, lowering_infer_maps)
    if rt == nil
      # nil inference is permissive for non-tail flow, but a tail
      # expression with unknown type is too risky to mark raw-callable.
      return false
    return int_compatible_return_type?(rt)
  # Recurse into branching nodes — every reachable :return inside must
  # also be int. Don't descend into nested defs / blocks (they're
  # separate fns).
  if nt in (:def :method_def :fn_def :class_def :block)
    return true
  children = ast_children_nested(node)
  ci = 0
  while ci < children.size()
    if !node_returns_only_int?(children[ci], var_types, fn_return_types, false)
      return false
    ci += 1
  true

-> all_params_i64?(params, child_var_types)
  if params == nil || params.size() == 0
    return false
  i = 0
  while i < params.size()
    p = params[i]
    if is_ast_node?(p) && (p.block_param == true || p.default != nil || p.keyword == true)
      return false
    pname = param_runtime_name(p)
    pt = child_var_types[pname]
    # u64 shares i64's machine ABI (same 64-bit register, raw value); the
    # raw_i64_sig path forces a raw return (raw_return_type=:i64) so there is
    # no w_u64 rebox to skip. Including u64 here keeps u64 params/args/returns
    # native end-to-end instead of nanboxing them (which truncated values >2^48).
    if pt != :i64 && pt != :u64
      return false
    i += 1
  true

# Typed-array raw ABI: i64/u64 scalars pass raw, typed-array params pass their
# boxed handle unchanged (an array WValue is already the i64 the callee
# subscripts through — nothing to unbox). Eligibility mirrors
# all_params_i64? plus typed-array params and requires at least one array
# (all-scalar is the plain raw ABI). All-array signatures still benefit on the
# return boundary: an integer result remains raw instead of taking a w_int /
# w_to_i64 round trip at every statically resolved call. Profiling
# motivation (flip-graph walkers, 2026-07-02): boxed calls to
# (arrays..., scalars...) fns spent ~45% of runtime in w_int/w_to_i64
# round-trips, w_add on boxed returns, and bigint alloc/free churn for
# scalar args >2^47.
# floats_ok (declared typed signatures only): f64/f32 params join the raw ABI
# as :boxed kinds. The callee reads a float param through its boxed WValue under
# either ABI (nothing is unboxed at entry), so the caller passes the same boxed
# float it always did; only the scalar ints and the int return go raw. Before,
# one float param sent the whole signature to the boxed ABI: `(f64[] i64 f64)
# i64` returned every result through w_int, a heap BigInt from 2^47 up.
-> mixed_raw_params?(params, child_var_types, floats_ok = false, is_fn_node = false)
  if params == nil || params.size() == 0
    return false
  has_scalar = false
  has_array = false
  has_float = false
  has_narrow_or_bool = false
  i = 0
  while i < params.size()
    p = params[i]
    if is_ast_node?(p) && (p.block_param == true || p.default != nil || p.keyword == true)
      return false
    pname = param_runtime_name(p)
    pt = child_var_types[pname]
    if pt == :i64 || pt == :u64
      has_scalar = true
    elsif is_typed_array_type?(pt)
      has_array = true
    elsif floats_ok && pt in (:f64 :f32)
      has_float = true
    elsif floats_ok && is_fn_node && pt in (:bool :i8 :u8 :i16 :u16 :i32 :u32)
      has_narrow_or_bool = true
    else
      return false
    i += 1
  has_array || has_float || has_narrow_or_bool

# Per-param raw ABI kinds: :scalar passes a raw machine int, :arr the typed-array
# handle unchanged, :boxed a float's or bool's boxed WValue unchanged.
-> raw_param_kinds(params, child_var_types)
  kinds = []
  i = 0
  while i < params.size()
    pname = param_runtime_name(params[i])
    pt = child_var_types[pname]
    if is_typed_array_type?(pt)
      kinds.push(:arr)
    elsif pt in (:f64 :f32 :bool)
      kinds.push(:boxed)
    else
      kinds.push(:scalar)
    i += 1
  kinds

# Any machine-int param: extends the raw-i64 ABI to sub-i64 ints
# (i8/u8/i16/u16/i32/u32) and i64/u64/bool. The fn body for these typed
# annotations is already a passthrough (`ret %x`), so the elision is
# entirely on the caller side: pass raw without nanbox, take return as
# raw. LLVM register width is i64 either way; the difference is the
# nanbox+nanunbox pair the call-site no longer needs.
-> all_params_machine_int?(params, child_var_types)
  if params == nil || params.size() == 0
    return false
  i = 0
  while i < params.size()
    p = params[i]
    if is_ast_node?(p) && (p.block_param == true || p.default != nil || p.keyword == true)
      return false
    pname = param_runtime_name(p)
    pt = child_var_types[pname]
    # Restricted to types whose typed identity-fn body actually lowers
    # to `ret %x` at the LLVM level (passthrough). bool, u64, and the
    # floats route through unbox→rebox helpers (w_u64, nanbox_float,
    # etc.) inside the fn, so callers can't safely skip the boxing on
    # the call boundary. Their typed-overload path stays boxed and
    # remains correct via the existing chain.
    if pt != :i4 && pt != :u4 && pt != :i8 && pt != :u8 && pt != :i16 && pt != :u16 && pt != :i32 && pt != :u32 && pt != :i64
      return false
    i += 1
  true

# True when `name` is rebound (`name = …` / `name += …`) anywhere in the
# body — such a param can no longer be assumed to be the array it arrived
# as, so it gets no alias scope.
-> alias_name_reassigned?(node, name)
  if !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k in (:assign :compound_assign)
    t = node.target
    if t != nil && is_ast_node?(t) && ast_kind(t) == :var && t.name == name
      return true
  kids = ast_children_nested(node)
  if kids != nil
    i = 0
    while i < kids.size()
      if alias_name_reassigned?(kids[i], name)
        return true
      i += 1
  false

# Automatic alias scopes:
# - In a typed-signature fn, non-reassigned array-typed parameters are assumed
#   PAIRWISE DISTINCT arrays (Fortran dummy-argument rule). Development builds
#   check that on entry (emit_array_params_check, array_params.w).
# - Top-level single-assignment local allocations (`buf = u8[n]` with no
#   `## reuse` and no stack promotion) are freshly allocated after function
#   entry, so each is provably disjoint from every parameter and from every
#   other such local allocation.
# Methods may receive overlapping arrays, so their parameters share one
# scope, and so does a second name for one of them. In a function with separate
# parameters a second name has no scope: the entry check knows nothing of it, and
# `into = dst  # dst may be src` is how a function allows an overlap. A second
# name for a local allocation always has the scope of that allocation.
# Payload accesses through distinct slotted names carry disjoint LLVM
# !alias.scope / !noalias metadata so loads can hoist and vectorize across
# stores. Fewer than two slotted arrays means nothing to separate.
# TUNGSTEN_NO_ALIAS_SCOPES=1 disables the whole feature.
-> alias_scope_slots(node, var_types, assign_counts = nil, separate_params = false)
  if env("TUNGSTEN_NO_ALIAS_SCOPES") == "1"
    return nil
  slots = {}
  nslots = 0
  param_names = {}
  if node.params != nil
    pi = 0
    while pi < node.params.size()
      param_names[param_runtime_name(node.params[pi])] = true
      pi += 1
  if node.param_types != nil && node.params != nil
    pti = 0
    while pti < node.param_types.size() && pti < node.params.size() && nslots < 32
      pname = param_runtime_name(node.params[pti])
      ptv = var_types[pname]
      reassigned = assign_counts != nil ? (assign_counts[pname] != nil && assign_counts[pname] > 0) : alias_name_reassigned?(node.body, pname)
      if ptv != nil && ptv.to_s().starts_with?("typed_array_") && !reassigned
        slots[pname] = separate_params ? nslots : 0
        nslots = separate_params ? nslots + 1 : 1
      pti += 1
  if node.body != nil && assign_counts != nil && nslots < 32
    si = 0
    while si < node.body.size() && nslots < 32
      stmt = node.body[si]
      if is_ast_node?(stmt) && ast_kind(stmt) == :assign
        target = stmt.target
        rhs = stmt.value
        if target != nil && is_ast_node?(target) && ast_kind(target) == :var && rhs != nil && is_ast_node?(rhs)
          vname = target.name
          if param_names[vname] != true && slots[vname] == nil && assign_counts[vname] == 1
            if ast_kind(rhs) == :var && slots[rhs.name] != nil
              slots[vname] = slots[rhs.name] unless separate_params && param_names[rhs.name] == true
            elsif ast_kind(rhs) in (:typed_array :typed_array_new) && ast_get(rhs, :reuse_safe) != true && !typed_array_new_stack_promoted?(rhs)
              slots[vname] = nslots
              nslots += 1
      si += 1
  if nslots < 2
    return nil
  slots

# A development build stops a call that hands the function overlapping arrays
# where alias_scope_slots assumes separate ones. The call has no source
# position of its own, so the error shows the place of the call.
-> emit_array_params_check(ctx, node, body)
  pairs = array_param_conflicts(node.params, node.param_types, body)
  if pairs == nil
    return nil
  wfn = ctx[:func]
  # The twin for writable arrays (frozen_arrays.w) goes by the function's name.
  name = node.name.to_s()
  name = name.replace("__writable", "") if ctx[:writable_arrays] != nil
  function = Tungsten:AST:String.new(name)
  i = 0
  while i < pairs.size()
    a = param_runtime_name(node.params[pairs[i][0]])
    b = param_runtime_name(node.params[pairs[i][1]])
    nodes = [Tungsten:AST:Var.new(a), Tungsten:AST:Var.new(b), function, Tungsten:AST:String.new(a), Tungsten:AST:String.new(b)]
    args = []
    j = 0
    while j < nodes.size()
      args.push(ensure_i64_value(wfn, lower_expression(ctx, nodes[j])))
      j += 1
    emit_wire_call_direct_i64(wfn, nil, args, nil, nil, "w_array_params_check", nil, nil, next_temp(wfn))
    i += 1
  nil

-> param_name_in_list?(name, params)
  i = 0
  while i < params.size()
    if name == param_runtime_name(params[i])
      return true
    i += 1
  false

-> body_is_param_passthrough?(body, params)
  if body == nil || body.size() != 1
    return false
  node = body[0]
  if node == nil || !is_ast_node?(node)
    return false
  if ast_kind(node) == :var
    return param_name_in_list?(node.name, params)
  if ast_kind(node) == :return
    value = node.value
    if value != nil && is_ast_node?(value) && ast_kind(value) == :var
      return param_name_in_list?(value.name, params)
  false

# Populate the type map that controls a definition's parameter lowering and
# raw-call ABI decision.  This runs both in the module-wide ABI prepass and
# again while lowering the body; keeping one implementation is essential
# because callers and callees must agree on whether each i64 register contains
# a raw machine integer or a boxed WValue.
-> populate_definition_var_types(node, child_var_types, mod = nil)
  if node.type_hints != nil
    hint_names = node.type_hints.keys()
    i = 0
    while i < hint_names.size()
      ht = node.type_hints[hint_names[i]]
      hts = ht.to_s()
      htl = hts.size()
      if htl >= 3 && hts.slice(htl - 2, 2) == "\[]"
        child_var_types[hint_names[i]] = typed_array_etype_to_sym(hts.slice(0, htl - 2))
      else
        child_var_types[hint_names[i]] = normalize_type_symbol(ht)
      i += 1

  if node.param_types != nil
    pt = node.param_types
    pti = 0
    while pti < pt.size() && pti < node.params.size()
      pname = param_runtime_name(node.params[pti])
      pts = pt[pti].to_s()
      ptsl = pts.size()
      if ptsl >= 3 && pts.slice(ptsl - 2, 2) == "\[]"
        child_var_types[pname] = typed_array_etype_to_sym(pts.slice(0, ptsl - 2))
      else
        child_var_types[pname] = normalize_type_symbol(pt[pti])
      pti += 1

  # Tier-a inferred param seeding: only for unannotated fns, only params
  # still unset, only a whitelisted (typed-array / float) unanimous type
  # observed across every call site. Never overrides an explicit annotation
  # (guarded on child_var_types[pname] == nil). Skips params with a
  # default/keyword/splat/block. Bailed callees are excluded upstream.
  observation_owner_ok = !definition_from_core?(node)
  if mod != nil && mod[:protect_core] == true
    # The collector exposes only Core call sites to Core candidates under the
    # protected partition. Those observations are stable prelude facts and may
    # recover the same raw ABI optimization user functions already receive.
    observation_owner_ok = true
  if mod != nil && node.param_types == nil && node.name != nil && mod[:observed_param_types] != nil && observation_owner_ok
    if mod[:param_infer_bailed] == nil || mod[:param_infer_bailed][node.name] != true
      obs = mod[:observed_param_types][node.name]
      if obs != nil && node.params != nil
        pidx = 0
        while pidx < node.params.size() && pidx < obs.size()
          p = node.params[pidx]
          if !(is_ast_node?(p) && (p.block_param == true || p.default != nil || p.keyword == true || p.splat == true))
            pname = param_runtime_name(p)
            if child_var_types[pname] == nil
              seed = param_infer_seed_type(obs[pidx])
              if seed != nil && (!is_machine_float_type(seed) || param_stays_float?(node, pname, child_var_types, mod))
                child_var_types[pname] = seed
          pidx += 1
        if !definition_from_core?(node) && all_observed_params_int?(node.params, obs, child_var_types) && body_is_non_expanding_int?(node.body, node.params, node.name)
          pidx = 0
          while pidx < node.params.size()
            child_var_types[param_runtime_name(node.params[pidx])] = :i64
            pidx += 1

  fname = node.name
  if fname != nil && (fname.starts_with?("hot_") || fname.starts_with?("bench_"))
    promotions = analyze_int_promotions(node.body, node.params, child_var_types)
    promote_names = promotions.keys()
    pj = 0
    while pj < promote_names.size()
      child_var_types[promote_names[pj]] = :i64
      pj += 1
  child_var_types

# A parameter every caller passes a float may get a raw float slot only when
# the body assigns it nothing but floats.
-> param_stays_float?(node, name, known, mod)
  if range_elision_assign_count(node.body, name) == 0
    return true
  assignments = {}
  collect_scope_assignments(node.body, assignments)
  assignments_store_type?(mod, assignments, known, name, :f64, {})

# Return [raw-i64 ABI, narrow-int passthrough ABI] for one definition.  The
# module prepass and body lowerer both call this exact predicate so source order
# cannot make a forward call use the boxed ABI while its eventual callee uses
# the raw ABI.
-> definition_raw_abi_flags(node, top_level, fn_return_types, rt, child_var_types)
  is_fn_node = node != nil && (ast_kind(node) == :fn_def || node.from_fn == true)
  zero_arg_typed_fn = is_fn_node && (node.params == nil || node.params.size() == 0) && node.return_type != nil
  if !top_level || (child_var_types.size() == 0 && !zero_arg_typed_fn)
    return [false, false]
  rt_int_ok = (rt == nil) || int_compatible_return_type?(rt)
  rt_bool_ok = (rt == :bool && (node.param_types != nil || zero_arg_typed_fn) && node.return_type != nil)
  if !rt_int_ok && !rt_bool_ok
    return [false, false]
  params = node.params
  lead_dirs = strip_leading_body_directives(node.body, top_level)
  eff_body = lead_dirs[0]
  export_sym = lead_dirs[5]
  i64_or_mixed = zero_arg_typed_fn || all_params_i64?(params, child_var_types) || mixed_raw_params?(params, child_var_types, node.param_types != nil, is_fn_node)
  machine_int_passthrough = !i64_or_mixed && rt_int_ok && all_params_machine_int?(params, child_var_types) && body_is_param_passthrough?(eff_body, params)
  if !i64_or_mixed && !machine_int_passthrough
    return [false, false]
  if i64_or_mixed && rt_bool_ok
    return [true, false]
  if zero_arg_typed_fn && rt_int_ok
    return [true, false]
  if i64_or_mixed && node.param_types != nil && node.return_type != nil && rt_int_ok && (export_sym != nil || is_fn_node)
    return [true, false]
  enriched_types = enrich_int_locals(eff_body, child_var_types, fn_return_types)
  body_int_ok = body_returns_only_int?(eff_body, enriched_types, fn_return_types)
  if !body_int_ok
    return [false, false]
  [i64_or_mixed, machine_int_passthrough]

-> definition_raw_float_abi_spec(node, top_level, rt, child_var_types)
  if !top_level || node == nil || !(ast_kind(node) == :fn_def || node.from_fn == true)
    return nil
  zero_arg_float_fn = node.params == nil || node.params.size() == 0
  if (node.param_types == nil && !zero_arg_float_fn) || node.return_type == nil || rt == nil || !(rt in (:f64 :f32 :i64 :u64))
    return nil
  params = node.params
  if params == nil || has_yield_node(node.body) || has_nonlocal_block_return(node.body)
    return nil
  has_float = rt in (:f64 :f32)
  has_float_param = false
  pkinds = []
  llvm_ptys = []
  i = 0
  while i < params.size()
    p = params[i]
    if is_ast_node?(p) && (p.block_param == true || p.default != nil || p.keyword == true || p.splat == true)
      return nil
    pname = param_runtime_name(p)
    pt = child_var_types[pname]
    if pt == :f64
      has_float = true
      has_float_param = true
      pkinds.push(:f64)
      llvm_ptys.push("double")
    elsif pt == :f32
      has_float = true
      has_float_param = true
      pkinds.push(:f32)
      llvm_ptys.push("float")
    elsif pt in (:i64 :u64 :i32 :u32 :i16 :u16 :i8 :u8)
      pkinds.push(:scalar)
      llvm_ptys.push("i64")
    elsif pt == :bool
      pkinds.push(:boxed)
      llvm_ptys.push("i64")
    elsif is_typed_array_type?(pt)
      pkinds.push(:arr)
      llvm_ptys.push("i64")
    else
      return nil
    i += 1
  if !has_float
    return nil
  ret_lty = "i64"
  if rt == :f64
    ret_lty = "double"
  elsif rt == :f32
    ret_lty = "float"
  {
    param_kinds: pkinds,
    llvm_param_types: has_float_param ? llvm_ptys : nil,
    return_llvm_type: ret_lty,
    raw_return_type: rt
  }

# Decide every top-level definition's ABI before lowering any body.  Previously
# raw_callable_fns was populated only as definitions were encountered, so a
# typed forward call was emitted boxed even when the later callee was lowered
# with a raw-i64 signature.  Both ABIs are LLVM i64, making the mismatch link
# cleanly and then corrupt values at runtime.
# Embedded LLVM IR / assembly bodies.  A top-level typed fn whose entire body
# is a single `ll <<~IR` or `asm <<~ASM` call (one string-literal argument,
# usually a heredoc — heredocs lex as raw text, so IR/asm brackets never
# interpolate) carries that text into the module verbatim:
#
#   fn add_carry_chain(rp, ap, bp, n) (u64[] u64[] u64[] i64) i64
#     ll <<~IR
#       ...LLVM IR; params are %rp %ap %bp %n (i64; arrays arrive as the
#       element-0 data address, start-corrected)...
#       ret i64 %carry
#     IR
#
# `asm` bodies are whole-function assembly for the target, emitted as
# module-level asm under the fn's symbol; parameters arrive in the C calling
# convention's registers (arrays as data addresses), the result travels in x0
# or rax, and the body must `ret`.
# Both forms are compile-only (no interpreter/stage-0 execution) and callers
# use the raw ABI — no boxing on either side.  This exists for kernels LLVM
# cannot pattern-match from portable code (multi-limb carry chains: the
# vectorizer cannot touch a loop-carried carry, and the flag spills across
# back-edges — LLVM issue #74493).
-> tungsten_body_directive_name(st)
  if st == nil || !is_ast_node?(st) || ast_kind(st) != :call || st.block != nil
    return nil
  recv = st.receiver
  if recv == nil || !is_ast_node?(recv) || ast_kind(recv) != :class_ref || recv.name != "Tungsten"
    return nil
  nm = st.name
  if nm in ("noinline!" "inline!" "alwaysinline!" "cold!") && (st.args == nil || st.args.size() == 0)
    return nm
  nil

-> export_directive_spec(st)
  if st == nil || !is_ast_node?(st) || ast_kind(st) != :call || st.name != "export!" || st.block != nil
    return nil
  recv = st.receiver
  if recv == nil || !is_ast_node?(recv) || ast_kind(recv) != :class_ref || recv.name != "Tungsten"
    return nil
  cargs = st.args
  if cargs == nil || cargs.size() < 1 || cargs.size() > 3
    return nil
  if !is_ast_node?(cargs[0]) || ast_kind(cargs[0]) != :string
    return nil
  sym = cargs[0].value
  if sym == nil || sym == ""
    return nil
  ret_abi = "i64"
  keep_flag = false
  idx = 1
  if idx < cargs.size() && is_ast_node?(cargs[idx]) && ast_kind(cargs[idx]) == :string
    ret_abi = cargs[idx].value
    if !(ret_abi in ("i64" "i32" "i16" "i8" "i128" "void" "ptr" "double" "float" "preserve_mostcc i64")) && ret_abi.index("(") == nil
      return nil
    idx += 1
  if idx < cargs.size()
    kw = cargs[idx]
    if !is_ast_node?(kw) || ast_kind(kw) != :hash_literal
      return nil
    entries = kw.entries
    if entries != nil
      ei = 0
      while ei < entries.size()
        pair = entries[ei]
        knode = pair[0]
        vnode = pair[1]
        kname = is_ast_node?(knode) && ast_kind(knode) in (:symbol :string) ? ("" + knode.value.to_s()) : nil
        if kname != "keep" || !is_ast_node?(vnode) || ast_kind(vnode) != :bool
          return nil
        keep_flag = vnode.value == true
        ei += 1
    idx += 1
  if idx != cargs.size()
    return nil
  [sym, ret_abi, keep_flag]

-> strip_leading_body_directives(body, allow_export)
  if body == nil || body.size() == 0
    return [body, false, false, false, false, nil, nil, false]
  noinline_flag = false
  inline_flag = false
  always_flag = false
  cold_flag = false
  export_sym = nil
  export_abi = nil
  export_keep = false
  idx = 0
  n = body.size()
  while idx < n
    st = body[idx]
    dname = tungsten_body_directive_name(st)
    if dname != nil
      if dname == "noinline!"
        noinline_flag = true
      elsif dname == "inline!"
        inline_flag = true
      elsif dname == "alwaysinline!"
        always_flag = true
      elsif dname == "cold!"
        cold_flag = true
      idx += 1
    elsif allow_export
      espec = export_directive_spec(st)
      if espec != nil
        export_sym = espec[0]
        export_abi = espec[1]
        export_keep = espec[2]
        idx += 1
      else
        break
    else
      break
  if idx == 0
    return [body, false, false, false, false, nil, nil, false]
  trimmed = []
  while idx < n
    trimmed.push(body[idx])
    idx += 1
  [trimmed, noinline_flag, inline_flag, always_flag, cold_flag, export_sym, export_abi, export_keep]

# Raw assembly goes to both LLVM and Cinder without the C preprocessor.
# Resolve ARM feature conditionals here, before hashing or assembling either
# variant. A nonmatching branch contributes no instructions or labels.
-> embedded_arm_asm(text)
  marker = "#ifdef __ARM_FEATURE_CSSC"
  return text if text.index(marker) == nil
  cssc = detect_target()[:features].include?("cssc")
  lines = text.split("\n")
  buf = StringBuffer(text.size())
  active = true
  depth = 0
  i = 0
  while i < lines.size()
    line = lines[i]
    directive = line.strip()
    if directive == marker
      raise "nested ARM feature conditional in asm" if depth != 0
      depth = 1
      active = cssc
    elsif depth != 0 && directive == "#else"
      raise "duplicate #else in ARM feature conditional" if depth == 2
      depth = 2
      active = !cssc
    elsif depth != 0 && directive == "#endif"
      depth = 0
      active = true
    elsif active
      buf << line
      buf << "\n"
    i += 1
  raise "unterminated ARM feature conditional in asm" if depth != 0
  buf.to_s()

-> embedded_body_directive(node)
  stripped = strip_leading_body_directives(node.body, true)
  body = stripped[0]
  if body == nil || body.size() != 1
    return nil
  st = body[0]
  if ast_kind(st) != :call
    return nil
  cname = st.name
  if cname != "ll" && cname != "asm"
    return nil
  cargs = st.args
  if cargs == nil || cargs.size() != 1
    return nil
  if ast_kind(cargs[0]) != :string
    return nil
  [cname, cargs[0].value]

-> embedded_param_kinds(node, child_var_types, source_path, directive)
  kinds = []
  i = 0
  while i < node.params.size()
    pname = param_runtime_name(node.params[i])
    pt = child_var_types[pname]
    if is_typed_array_type?(pt)
      kinds.push(:arrptr)
    elsif pt == :i64 || pt == :u64
      kinds.push(:scalar)
    else
      raise compile_error_for_node(:E_LOWER_EMBEDDED_BODY, "fn '" + node.name + "': embedded " + directive + " bodies take only machine-int (## i64/u64) or typed-array parameters", source_path, node)
    i += 1
  if directive == "asm" && kinds.size() > 8
    raise compile_error_for_node(:E_LOWER_EMBEDDED_BODY, "fn '" + node.name + "': asm bodies pass parameters in registers x0-x7 (max 8)", source_path, node)
  kinds

-> preregister_top_level_raw_abis(mod, expressions)
  i = 0
  while i < expressions.size()
    node = expressions[i]
    # Class-scoped embedded ll/asm kernels: pre-register their raw ABI so a
    # sibling method defined BEFORE the kernel in the class body still
    # lowers its call sites through the raw path. Symbol comes from the
    # class mangling; the registry key stays the call name, as at top level.
    if ast_kind(node) == :class_def && node.body != nil
      ci = 0
      while ci < node.body.size()
        cnode = node.body[ci]
        if is_ast_node?(cnode) && ast_kind(cnode) in (:method_def :fn_def) && cnode.from_fn == true && cnode.param_types != nil
          cembedded = embedded_body_directive(cnode)
          if cembedded != nil
            c_types = {}
            populate_definition_var_types(cnode, c_types, mod)
            c_key = method_call_key_for_def(cnode)
            c_sym = class_method_function_name(node.name, cnode)
            c_kinds = embedded_param_kinds(cnode, c_types, nil, cembedded[0])
            mod[:raw_callable_fns][c_key] = c_sym
            mod[:raw_fn_param_kinds][c_key] = c_kinds
            if mod[:raw_callable_fns][cnode.name] == nil
              mod[:known_calls][cnode.name] = c_sym
              mod[:known_fn_param_counts][cnode.name] = cnode.params.size()
              mod[:raw_callable_fns][cnode.name] = c_sym
              mod[:raw_fn_param_kinds][cnode.name] = c_kinds
              if mod[:fn_return_types][cnode.name] == nil
                mod[:fn_return_types][cnode.name] = :i64
        ci += 1
    if ast_kind(node) == :on_guard && node.body != nil
      if target_matches?(node.predicate, node.capabilities, detect_target())
        preregister_top_level_raw_abis(mod, node.body)
    if ast_kind(node) in (:method_def :fn_def)
      child_var_types = {}
      populate_definition_var_types(node, child_var_types, mod)
      embedded = nil
      if node.param_types != nil
        embedded = embedded_body_directive(node)
      if embedded != nil
        call_key = method_call_key_for_def(node)
        emb_rt = node.return_type == nil ? :i64 : normalize_type_symbol(node.return_type)
        mod[:known_calls][call_key] = function_name_for_def(node)
        mod[:known_fn_defs][call_key] = node
        mod[:known_fn_param_counts][call_key] = node.params == nil ? 0 : node.params.size()
        mod[:raw_callable_fns][call_key] = function_name_for_def(node)
        mod[:raw_fn_param_kinds][call_key] = embedded_param_kinds(node, child_var_types, nil, embedded[0])
        mod[:fn_return_types][call_key] = emb_rt
      elsif child_var_types.size() > 0 || ((ast_kind(node) == :fn_def || node.from_fn == true) && (node.params == nil || node.params.size() == 0) && node.return_type != nil)
        rt = nil
        if node.return_type != nil
          rt = normalize_type_symbol(node.return_type)
        else
          rt = infer_fn_return_type(node, lowering_infer_maps)
        float_abi = definition_raw_float_abi_spec(node, true, rt, child_var_types)
        if float_abi != nil
          call_key = method_call_key_for_def(node)
          mod[:known_calls][call_key] = function_name_for_def(node)
          mod[:known_fn_defs][call_key] = node
          mod[:known_fn_param_counts][call_key] = node.params == nil ? 0 : node.params.size()
          mod[:raw_callable_fns][call_key] = function_name_for_def(node)
          mod[:raw_fn_param_kinds][call_key] = float_abi[:param_kinds]
          mod[:fn_return_types][call_key] = float_abi[:raw_return_type]
        else
          saved_prepass_typed_def = lowering_infer_maps[:typed_def]
          lowering_infer_maps[:typed_def] = node.param_types != nil
          flags = definition_raw_abi_flags(node, true, mod[:fn_return_types], rt, child_var_types)
          lowering_infer_maps[:typed_def] = saved_prepass_typed_def
          if mod[:raw_abi_flags_memo] == nil
            mod[:raw_abi_flags_memo] = {}
          mod[:raw_abi_flags_memo][node] = [rt, flags]
          if flags[0] || flags[1]
            call_key = method_call_key_for_def(node)
            mod[:known_calls][call_key] = function_name_for_def(node)
            mod[:known_fn_defs][call_key] = node
            mod[:known_fn_param_counts][call_key] = node.params == nil ? 0 : node.params.size()
            mod[:raw_callable_fns][call_key] = function_name_for_def(node)
            if flags[0]
              mod[:raw_fn_param_kinds][call_key] = raw_param_kinds(node.params, child_var_types)
              if mod[:fn_return_types][call_key] == nil && rt != :bool
                mod[:fn_return_types][call_key] = :i64
    i += 1
  nil

-> lower_method_def(ctx, node, callback = nil)
  mod = ctx[:mod]
  name = node.name
  definition_path = ast_get(node, :source_path)
  if definition_path == nil
    definition_path = ctx[:source_path]
  if callback == nil && (incremental_core_cache_skip_definition?(mod, definition_path) || incremental_library_cache_skip_definition?(mod, definition_path))
    return nil
  if ctx[:verbose]
    <- "."
  params = node.params
  body = node.body
  analysis = method_lowering_analysis(node)

  # Build param name list
  param_names = []
  i = 0
  while i < params.size()
    param_names.push(param_runtime_name(params[i]))
    i += 1

  # `yield` consumes the explicit &block parameter if present; otherwise add
  # the hidden block slot used by calls with trailing blocks.
  yield_block_name = analysis[:yield_block_name]
  if yield_block_name == "__block"
    param_names.push("__block")

  # Mangled function name. Typed overloads include their signature in the
  # symbol name so multiple definitions with the same source name can coexist.
  fn_name = function_name_for_def(node)
  call_key = method_call_key_for_def(node)

  if callback != nil
    # The private entry point has no closure slot. Only actual captures
    # become additional raw arguments. Never change the public call key.
    fn_name = callback[:target]
    param_names.pop()
    if yield_block_name != "__block"
      params = []
      i = 0
      while i < node.params.size() - 1
        params.push(node.params[i])
        i += 1
    i = 0
    while i < callback[:hidden].size()
      param_names.push(callback[:hidden][i])
      i += 1
  else
    mod[:known_calls][call_key] = fn_name
    mod[:known_fn_param_counts][call_key] = param_names.size()
    mod[:known_fn_defs][call_key] = node
    if node.param_types != nil
      mod[:known_fn_overloads][name] = true

  # Infer return type
  rt = nil
  if node.return_type != nil
    rt = normalize_type_symbol(node.return_type)
  else
    rt = infer_fn_return_type(node, lowering_infer_maps)
  if rt != nil && callback == nil
    mod[:fn_return_types][call_key] = normalize_type_symbol(rt)

  # Keep the normal declaration updates above even on a hit. The raw i64
  # calling convention for these definitions was registered in the pre-pass.
  boundary = nil
  if callback == nil && ctx[:class_name] == nil && mod[:entry_wire_restore] != nil
    restored = mod[:entry_wire_restore][node]
    if restored != nil
      mod[:functions].push(restored)
      return nil
    if mod[:entry_wire_pending][node] == true
      boundary = entry_wire_boundary(mod)
      boundary[1] += 1

  # Build new function
  new_fn = build_function(fn_name, param_names, "i64", false, [])
  new_fn[:source_kind] = ast_kind(node)
  new_fn[:source_method] = name
  new_fn[:source_class] = ctx[:class_name]
  new_fn[:source_path] = definition_path
  new_fn[:source_line] = node.line
  mod[:functions].push(new_fn)

  lead_dirs = strip_leading_body_directives(body, ctx[:class_name] == nil)
  body = lead_dirs[0]
  if lead_dirs[1]
    new_fn[:noinline] = true
  if lead_dirs[2]
    new_fn[:inlinehint] = true
  if lead_dirs[3]
    new_fn[:alwaysinline] = true
  if lead_dirs[4]
    new_fn[:cold] = true
  if callback == nil && lead_dirs[5] != nil
    new_fn[:export_symbol] = lead_dirs[5]
    new_fn[:export_abi] = lead_dirs[6]
    if lead_dirs[7]
      new_fn[:export_keep] = true

  # A twin for arrays that are not frozen (frozen_arrays.w).
  twin = nil
  twin_arrays = nil
  if mod[:freezes] == true && ctx[:class_name] == nil && ctx[:writable_arrays] == nil
    twin_types = {}
    populate_definition_var_types(node, twin_types, mod)
    twin_arrays = frozen_twin_arrays(mod, node, twin_types)
    if twin_arrays != nil
      twin = lower_writable_twin(ctx, node, twin_arrays)

  # Embedded `ll` / `asm` body: the text goes to the emitter verbatim, no
  # normal body lowering.  Top-level typed fns only; see
  # embedded_body_directive for the contract.
  if ctx[:class_name] == nil && node.param_types != nil
    embedded = embedded_body_directive(node)
    if embedded != nil
      embed_types = {}
      populate_definition_var_types(node, embed_types, mod)
      mod[:raw_callable_fns][call_key] = fn_name
      mod[:raw_fn_param_kinds][call_key] = embedded_param_kinds(node, embed_types, definition_path, embedded[0])
      embedded_return = rt == nil ? :i64 : normalize_type_symbol(rt)
      if !is_machine_int_type(embedded_return)
        raise compile_error_for_node(:E_LOWER_EMBEDDED_BODY, "fn '" + node.name + "': embedded bodies return only i64/u64/i128/u128 machine integers", definition_path, node)
      mod[:fn_return_types][call_key] = embedded_return
      new_fn[:raw_i64_signature] = true
      new_fn[:raw_return_type] = embedded_return
      new_fn[:return_type] = is_machine_int128_type(embedded_return) ? "i128" : "i64"
      if embedded[0] == "ll"
        new_fn[:embedded_ll] = embedded[1]
      else
        new_fn[:embedded_asm] = embedded_arm_asm(embedded[1])
      return nil

  body = unroll_small_loops(mod, body, param_names)
  reuse_proofs = mark_fused_reuse_assignments(body, mod[:elementwise_decisions] != nil)

  needs_block_return = analysis[:needs_block_return]
  if needs_block_return
    new_fn[:result_slot] = "%__block_return_result"
    new_fn[:exit_label] = next_label(new_fn, "blockret.exit")

  # Create child context
  # Typed definitions (declared parameter types) opt into machine semantics
  # for literal-based shifts (`1 << n`, infer_type's LSHIFT arm).
  saved_typed_def = lowering_infer_maps[:typed_def]
  saved_confirmed_ta_ivars = lowering_infer_maps[:current_class_confirmed_ta_ivars]
  lowering_infer_maps[:typed_def] = node.param_types != nil
  lowering_infer_maps[:current_class_confirmed_ta_ivars] = nil
  child_var_types = {}
  child_ctx = {
    mod: mod,
    func: new_fn,
    var_types: child_var_types,
    class_name: ctx[:class_name],
    source_path: definition_path,
    method_name: name,
    bindings: {},
    unboxed_vars: {},
    fn_body: body,
    reuse_proofs: reuse_proofs,
    specialized_callback: callback,
    local_assignment_counts: local_assignment_counts(body, new_fn),
    straight_line_local_assignments: straight_line_local_assignments(body),
    verbose: ctx[:verbose],
    is_class_method: ctx[:is_class_method],
    is_block: false,
    block_return_frame: nil,
    yield_block_name: yield_block_name,
    writable_arrays: ctx[:writable_arrays],
    frozen_tests_placed: twin != nil || ctx[:writable_arrays] != nil
  }
  block_return_buf = nil
  if needs_block_return
    block_return_buf = next_temp(new_fn)
    emit_wire_alloca_i64(new_fn, new_fn[:result_slot])
    emit_wire_call_direct_ptr(new_fn, [], "w_block_return_push", block_return_buf)
    block_return_bits = next_temp(new_fn)
    # frame address + generation tag (stale-block detection with recycled frames)
    emit_wire_call_direct_i64_ptr1(new_fn, block_return_buf, "w_block_return_bits", block_return_bits)
    child_ctx[:block_return_frame] = block_return_bits
    sj = next_temp(new_fn)
    emit_wire_setjmp(new_fn, block_return_buf, sj)
    cmp = next_temp(new_fn)
    emit_wire_icmp_eq_i32(new_fn, sj, "0", cmp)
    body_label = next_label(new_fn, "blockret.body")
    catch_label = next_label(new_fn, "blockret.catch")
    emit_wire_cond_br(new_fn, cmp, catch_label, nil, body_label)
    start_block(new_fn, body_label)
    block_return_slot = ensure_var_slot(new_fn, "__block_return_frame")
    emit_wire_store_i64(new_fn, block_return_slot, block_return_bits)

  # Apply declared parameter/local types through the same helper used by the
  # module-wide raw-ABI prepass.
  populate_definition_var_types(node, child_var_types, mod)

  child_ctx[:alias_slots] = alias_scope_slots(node, child_var_types, child_ctx[:local_assignment_counts], true)

  # Detect raw-i64 ABI: when every param is ## i64:-annotated and there's
  # no block param or default, the fn takes raw int64_t directly. Callers
  # in lower_call see this and skip the nanbox+nanunbox round-trip on
  # both sides. The fn signature stays `i64 @name(i64, i64, ...)` at the
  # LLVM level (raw ints and WValues are both i64); the difference is
  # purely in the box/unbox elision at the call boundary. Top-level
  # functions only — class methods receive `__self` as a WValue.
  # Raw-callable opt-in requires the body's value flow to be int-shaped
  # too — predicate fns (`name?` returning true/false), string-builders,
  # nil-returners, etc. produce WValues that the raw ABI would mistakenly
  # forward as raw integers. Gate on the inferred / annotated return
  # type matching a machine int. Bodies with mixed returns (early
  # `return false if ...` plus a tail expression) likewise return
  # non-int through some paths — body_returns_only_int? walks every
  # :return node (and the final tail expression) and rejects the fn if
  # any path produces a non-int value.
  # rt comes from infer_fn_return_type which runs WITHOUT param types, so an
  # identity / param-dependent return (`f(x) = x`, `f(x) = x + 1` with a u64/i64
  # param) infers nil and would wrongly disqualify the raw ABI — boxing the param
  # and TRUNCATING values >2^48. When rt is nil, rely on body_int_ok below, which
  # is param-type-aware (walks returns via child_var_types). A non-nil rt must
  # still be machine-int.
  float_abi = definition_raw_float_abi_spec(node, ctx[:class_name] == nil && !needs_block_return, rt, child_var_types)
  raw_float_sig = float_abi != nil
  raw_abi_flags = nil
  if raw_float_sig
    raw_abi_flags = [false, false]
  else
    if ctx[:class_name] == nil && mod[:raw_abi_flags_memo] != nil
      memo_entry = mod[:raw_abi_flags_memo][node]
      if memo_entry != nil && memo_entry[0] == rt
        raw_abi_flags = memo_entry[1]
    if raw_abi_flags == nil
      raw_abi_flags = definition_raw_abi_flags(node, ctx[:class_name] == nil, mod[:fn_return_types], rt, child_var_types)
  raw_i64_sig = raw_abi_flags[0]
  raw_int_sig = raw_abi_flags[1]
  # Decided after the raw ABI: a raw-i64 fn returns its value unboxed, so a
  # returned local is not an escape and may stay in a raw slot.
  raw_int_return = (raw_i64_sig && rt != :bool) || (raw_float_sig && rt in (:i64 :u64))
  child_ctx[:raw_int_candidates] = raw_int_candidate_map(body, child_var_types, mod, raw_int_return, false, child_ctx[:local_assignment_counts])
  child_ctx[:mut_accumulators] = mut_accumulator_candidates(body, child_ctx[:raw_int_candidates], child_var_types, child_ctx[:local_assignment_counts])
  if raw_float_sig
    new_fn[:raw_i64_signature] = true
    new_fn[:raw_return_type] = float_abi[:raw_return_type]
    new_fn[:return_type] = float_abi[:return_llvm_type]
    new_fn[:llvm_param_types] = float_abi[:llvm_param_types]
    mod[:raw_callable_fns][call_key] = fn_name
    mod[:raw_fn_param_kinds][call_key] = float_abi[:param_kinds]
    mod[:fn_return_types][call_key] = float_abi[:raw_return_type]
  if raw_i64_sig
    new_fn[:raw_i64_signature] = true
    # ensure_return_value reads raw_return_type — explicit `return X`
    # statements need to produce raw too, not just the implicit-return
    # path at function tail.
    new_fn[:raw_return_type] = rt == :bool ? :bool : :i64
    mod[:raw_callable_fns][call_key] = fn_name
    # Callers consult the per-param kinds: :scalar args pass raw machine
    # ints, :arr args pass the typed-array handle unchanged.
    mod[:raw_fn_param_kinds][call_key] = raw_param_kinds(params, child_var_types)
    if mod[:fn_return_types][call_key] == nil && rt != :bool
      mod[:fn_return_types][call_key] = :i64
  if raw_int_sig
    # Sub-i64 / unsigned int variants. Fn body for these annotated
    # identity fns only. These lower to a passthrough at the LLVM level
    # (`ret %x`), so callers may skip the nanbox they would otherwise
    # emit for raw typed-array elements. Non-passthrough bodies still
    # need boxed arguments until full sub-i64 raw function bodies exist.
    new_fn[:raw_return_type] = normalize_type_symbol(rt)
    mod[:raw_callable_fns][call_key] = fn_name

  if twin != nil && same_signature?(new_fn, twin)
    emit_writable_entry(new_fn, twin, twin_arrays)

  # Keyword-param rebind runs first: it must precede unboxing, ivar
  # assignment, and default guards, all of which read the entry values.
  # Raw ABIs are exempt (raw callers pass machine ints, never a kwargs
  # hash; keyword signatures are excluded from raw eligibility).
  if !raw_i64_sig && !raw_int_sig && !raw_float_sig
    emit_kwargs_prologue(child_ctx, new_fn, params, param_names)

  # Defaults apply to boxed entry values; only then unbox machine parameters.
  i = 0
  while i < params.size()
    p = params[i]
    pname = param_runtime_name(p)
    pt = child_var_types[pname]
    input = defaulted_param_input(child_ctx, new_fn, p)
    if new_fn[:with_elements] != nil && new_fn[:with_elements][pname] == true
      bind_with_element_param(child_ctx, pname, input, raw_i64_sig || raw_int_sig || raw_float_sig)
    elsif is_raw_int_storage_type(pt)
      if raw_i64_sig || raw_int_sig || raw_float_sig
        child_ctx[:bindings][pname] = llvm_param_reg(pname)
      elsif pt in (:i64 :u64 :i128 :u128)
        raw = next_temp(new_fn)
        emit_machine_call_return(new_fn, pt, ["i64"], [input], machine_unbox_fn(pt), raw)
        child_ctx[:bindings][pname] = raw
      else
        child_ctx[:bindings][pname] = nanunbox_int_emit(new_fn, input)
    elsif raw_float_sig && pt in (:f64 :f32)
      child_ctx[:bindings][pname] = llvm_param_reg(pname)
    elsif p.default != nil
      child_ctx[:bindings][pname] = input
    i += 1

  # Pre-scan body for parameter reassignment: create var_slots and initialize
  # with parameter values so conditional reassignment doesn't leave slots uninitialized
  param_names_list = []
  pi = 0
  while pi < params.size()
    param_names_list.push(param_runtime_name(params[pi]))
    pi += 1
  reassigned = find_reassigned_params(body, param_names_list, child_ctx[:local_assignment_counts])
  # Round-5 (2026-07-22): a param reassigned with a machine-int annotation
  # anywhere in the body is promoted to a RAW machine entry slot — the same
  # representation a local gets from `y = x ## u64`. One representation for
  # the whole function: full-width raw reads (no nanunbox truncation),
  # native 2^64 wrap on unannotated arithmetic reassigns in the chain, no
  # mid-branch retype. Captured params stay boxed (closure capture
  # snapshots WValues), as do already-typed signature params.
  captured_params = find_captured_method_params(body, param_names_list, yield_block_name)
  if reassigned.size() > 0
    param_hint_map = find_param_machine_hints(body, reassigned)
    hi = 0
    while hi < reassigned.size()
      hname = reassigned[hi]
      if param_hint_map[hname] != nil && child_var_types[hname] == nil
        hcaptured = false
        hj = 0
        while hj < captured_params.size()
          if captured_params[hj] == hname
            hcaptured = true
          hj += 1
        if !hcaptured
          child_var_types[hname] = param_hint_map[hname]
      hi += 1
    settle_assigned_params(child_ctx, reassigned)
  pi = 0
  while pi < reassigned.size()
    pname = reassigned[pi]
    slot_type = "i64"
    if is_raw_int_storage_type(child_var_types[pname])
      slot_type = machine_slot_type(child_var_types[pname])
    elsif captured_float_param?(child_var_types[pname])
      # A typed f64/f32 param the body reassigns: its slot holds the raw
      # float (reads and writes of a float-typed variable are load/store
      # double), so the boxed entry value is converted once here.
      slot_type = float_slot_type(child_var_types[pname])
    ptr = ensure_var_slot(new_fn, pname, slot_type)
    # Use binding if one exists (e.g. from default-param override), otherwise use %param
    if captured_float_param?(child_var_types[pname]) && !is_raw_int_storage_type(child_var_types[pname])
      store_captured_float_param(child_ctx, new_fn, pname, ptr, child_var_types[pname])
    elsif child_ctx[:bindings][pname] != nil
      if is_raw_int_storage_type(child_var_types[pname])
        raw = ensure_raw_machine_int(new_fn, typed_value(raw_machine_value_type(child_var_types[pname]), child_ctx[:bindings][pname]), child_var_types[pname], child_var_types[pname])
        emit_machine_store(new_fn, child_var_types[pname], ptr, raw)
      else
        emit_wire_store_i64(new_fn, ptr, child_ctx[:bindings][pname])
    else
      if is_raw_int_storage_type(child_var_types[pname])
        raw = ensure_raw_machine_int(new_fn, typed_value(:i64, llvm_param_reg(pname)), child_var_types[pname], child_var_types[pname])
        emit_machine_store(new_fn, child_var_types[pname], ptr, raw)
      else
        emit_wire_store_i64(new_fn, ptr, llvm_param_reg(pname))
    # The slot is now the parameter's only home. A binding left behind holds
    # the ENTRY value: reads already prefer the slot, but materialize_bindings
    # (run before every if/while) stored it back over the slot, so
    # `size -= 1` followed by an `if` returned the old size.
    child_ctx[:bindings][pname] = nil
    pi += 1

  pi = 0
  while pi < captured_params.size()
    pname = captured_params[pi]
    if new_fn[:var_slots][pname] == nil
      slot_type = "i64"
      if is_raw_int_storage_type(child_var_types[pname])
        slot_type = machine_slot_type(child_var_types[pname])
      elsif captured_float_param?(child_var_types[pname])
        slot_type = float_slot_type(child_var_types[pname])
      ptr = ensure_var_slot(new_fn, pname, slot_type)
      if captured_float_param?(child_var_types[pname])
        store_captured_float_param(child_ctx, new_fn, pname, ptr, child_var_types[pname])
      elsif child_ctx[:bindings][pname] != nil
        if is_raw_int_storage_type(child_var_types[pname])
          raw = ensure_raw_machine_int(new_fn, typed_value(raw_machine_value_type(child_var_types[pname]), child_ctx[:bindings][pname]), child_var_types[pname], child_var_types[pname])
          emit_machine_store(new_fn, child_var_types[pname], ptr, raw)
        else
          emit_wire_store_i64(new_fn, ptr, child_ctx[:bindings][pname])
      elsif is_raw_int_storage_type(child_var_types[pname])
        raw = ensure_raw_machine_int(new_fn, typed_value(:i64, llvm_param_reg(pname)), child_var_types[pname], child_var_types[pname])
        emit_machine_store(new_fn, child_var_types[pname], ptr, raw)
      else
        emit_wire_store_i64(new_fn, ptr, llvm_param_reg(pname))
      # As above: the slot supersedes the entry binding.
      child_ctx[:bindings][pname] = nil
    pi += 1

  if child_ctx[:alias_slots] != nil && mod[:bounds_checks] == true
    emit_array_params_check(child_ctx, node, body)

  # Lower body with implicit return for last expression
  if body != nil && body.size() > 0
    prev_stmts = child_ctx[:enclosing_stmts]
    prev_idx = child_ctx[:enclosing_stmt_idx]
    child_ctx[:enclosing_stmts] = body
    # Lower all statements except the last
    i = 0
    while i < body.size() - 1
      if block_terminated(new_fn)
        break
      child_ctx[:enclosing_stmt_idx] = i
      lower_statement(child_ctx, body[i])
      i += 1

    # Lower the last expression as implicit return
    if !block_terminated(new_fn)
      child_ctx[:enclosing_stmt_idx] = body.size() - 1
      last = body[body.size() - 1]
      last_t = ast_kind(last)
      # Some nodes are statements that don't produce values. A bare tail `if`
      # (no else/elsif) is NOT one of them — it yields its then-value or nil,
      # so it must go through lower_expression (lower_if_expr), not
      # lower_statement, or the implicit return is always nil. Nor is a tail
      # `begin/rescue` — it yields the taken arm's last expression
      # (round-3 bug 2 fix, 2026-07-22).
      if last_t in (:puts :print :while :method_def :fn_def :raise)
        lower_statement(child_ctx, last)
      elsif last_t == :return
        lower_statement(child_ctx, last)
      else
        # Expression — lower and return its value
        # Raw-i64 ABI: return as raw int (no nanbox). Callers receive raw
        # and use the value directly. For non-raw fns, ensure_i64_value
        # boxes when the result was raw, matches WValue ABI.
        if raw_float_sig && new_fn[:raw_return_type] in (:f64 :f32)
          result = lower_expression(child_ctx, last)
          result_reg = new_fn[:raw_return_type] == :f32 ? ensure_raw_f32(new_fn, result) : ensure_raw_f64(new_fn, result)
        elsif (raw_i64_sig || raw_int_sig || raw_float_sig) && new_fn[:raw_return_type] != :bool
          ret_raw_type = new_fn[:raw_return_type]
          if ret_raw_type == nil
            ret_raw_type = :i64
          if last_t == :if && last.else_body != nil && last.else_body.size() > 0
            result = lower_if_expr(child_ctx, last, ret_raw_type)
          else
            result = lower_expression(child_ctx, last)
          result_type = infer_type(last, child_var_types, mod[:fn_return_types], lowering_infer_maps)
          result_reg = ensure_raw_machine_int(new_fn, result, ret_raw_type, result_type)
        else
          result = lower_expression(child_ctx, last)
          result_reg = ensure_i64_value(new_fn, result)
        # All arms of a tail conditional can return. A second return after
        # the branch would hide the live result store from dead-store analysis.
        if !block_terminated(new_fn)
          if new_fn[:exit_label] != nil && new_fn[:result_slot] != nil
            emit_recycles_above_depth(new_fn, 0)
            emit_wire_store_i64(new_fn, new_fn[:result_slot], result_reg)
            emit_wire_br(new_fn, new_fn[:exit_label], nil, nil)
          else
            emit_wire_ret_i64(new_fn, nil, result_reg)
            if new_fn[:return_type] == "double" || new_fn[:return_type] == "float"
              wire_set(last_emitted_instruction(new_fn), :ret_llvm_type, new_fn[:return_type])
    child_ctx[:enclosing_stmts] = prev_stmts
    child_ctx[:enclosing_stmt_idx] = prev_idx

  if needs_block_return
    if !block_terminated(new_fn)
      emit_recycles_above_depth(new_fn, 0)
      emit_wire_store_i64(new_fn, new_fn[:result_slot], w_nil.to_s())
      emit_wire_br(new_fn, new_fn[:exit_label], nil, nil)

    start_block(new_fn, catch_label)
    caught = next_temp(new_fn)
    emit_wire_call_direct_i64_ptr1(new_fn, block_return_buf, "w_block_return_value", caught)
    emit_wire_store_i64(new_fn, new_fn[:result_slot], caught)
    emit_wire_br(new_fn, new_fn[:exit_label], nil, nil)

    start_block(new_fn, new_fn[:exit_label])
    emit_wire_call_direct_void_ptr1(new_fn, block_return_buf, "w_block_return_pop")
    final_reg = next_temp(new_fn)
    emit_wire_load_i64(new_fn, new_fn[:result_slot], final_reg)
    emit_wire_ret_i64(new_fn, 0, final_reg)

  lowering_infer_maps[:typed_def] = saved_typed_def
  lowering_infer_maps[:current_class_confirmed_ta_ivars] = saved_confirmed_ta_ivars
  finalize_function(new_fn)
  if boundary != nil && entry_wire_boundary(mod) == boundary && entry_wire_edges(new_fn, [])
    mod[:entry_wire_snapshot][:functions][name] = new_fn
  nil

-> lower_fn_def(ctx, node)
  mod = ctx[:mod]
  name = node.name
  call_key = method_call_key_for_def(node)
  fn_name = function_name_for_def(node)

  # Register as known call and pure call (skip pure for impure-ccall fns
  # so they don't get memoized — see Metal dispatch_n smoke).
  mod[:known_calls][call_key] = fn_name
  impure_ccall = ast_get(node, :calls_impure_ccall)
  if impure_ccall == nil
    impure_ccall = fn_body_calls_impure_ccall?(node.body)
    node.calls_impure_ccall = impure_ccall
  has_float_abi = node.param_types != nil && node.return_type != nil && raw_float_signature_types?(node.param_types, node.return_type)
  if !impure_ccall && !has_float_abi
    mod[:known_pure_calls][call_key] = fn_name
    if mod[:fn_memo_tables][call_key] == nil
      mod[:fn_memo_tables][call_key] = fn_name + ".memo"
  if node.param_types != nil
    mod[:known_fn_overloads][name] = true

  # Lower the function body (identical to method_def)
  lower_method_def(ctx, node)

# GPU kernel collector. The kernel body is NOT lowered via the WIRE
# pipeline — it's lowered by metal_emitter.w to MSL text instead.
# Here we just stash the AST on mod[:gpu_kernels] so the emitter pass
# can pick them up after lowering finishes.
-> record_gpu_kernel(ctx, node)
  mod = ctx[:mod]
  kernels = mod[:gpu_kernels]
  if kernels == nil
    kernels = []
    mod[:gpu_kernels] = kernels
  kernels.push(node)
  nil

# Schedule/layout collector. Same idea as record_gpu_kernel — stash on
# the module so a later metal_emitter pass can apply per-schedule
# transformations to the algorithm AST before MSL emission.
-> record_gpu_schedule(ctx, node)
  mod = ctx[:mod]
  schedules = mod[:gpu_schedules]
  if schedules == nil
    schedules = []
    mod[:gpu_schedules] = schedules
  schedules.push(node)
  nil

# -- Platform Guards --

-> lower_on_guard(ctx, node)
  target = detect_target()
  if !target_matches?(node.predicate, node.capabilities, target)
    return nil
  i = 0
  while i < node.body.size()
    lower_statement(ctx, node.body[i])
    i += 1
  nil

# -- Classes --

# --- Typed operator-overload dispatch -------------------------------------
#
# A class may declare several same-name / same-arity methods that differ only
# in a parameter type (`-> */1(Vec3)` vs `-> */1(Mat3)`, `-> */1(Vector)` vs
# `-> */1(Number)`). Each lowers to its own function, but they all register
# under the bare method name, so the runtime method table keeps only the last
# one and the rest mis-dispatch. This pass rewrites such a group into:
#   * one renamed type-specific worker per overload (a distinct method name,
#     e.g. `*__ovl_Vec3`), and
#   * a synthesized dispatcher under the original name that branches on
#     `@1.is_a?(ParamType)` — most-specific first — falling through to the
#     hierarchy-base overload (the param type that is an ancestor of all the
#     others, e.g. `Number`), or to `super` when the group has no such base.
# A bodyless abstract declaration that a concrete sibling satisfies is dropped
# so it cannot shadow the real implementation. Groups with a single concrete
# method are otherwise left untouched. The compiler's own classes declare no
# typed overloads, so the pass is inert there and self-host byte-identity is
# preserved.
-> overload_internal_name(base, param_types)
  out = "" + base + "__ovl"
  i = 0
  while i < param_types.size()
    out = out + "_" + param_types[i].to_s()
    i += 1
  out

-> overload_type_is_ancestor?(mod, anc, child)
  ancs = "" + anc.to_s()
  cur = "" + child.to_s()
  if cur == ancs
    return false
  # Number is the numeric-tower catch-all. A later `+ BigInt` reopen stores
  # a nil superclass over `+ BigInt < Int`, so walking known_classes cannot
  # prove the relation; without this, a leading `(Number)` arm wins.
  if ancs == "Number" && cur in ("Int" "Integer" "BigInt" "Float" "Decimal" "Rational" "Complex")
    return true
  guard = 0
  while guard < 64
    cls = mod[:known_classes][cur]
    if cls == nil
      # Number is the universal base of the numeric tower; treat it as the
      # ancestor of any class we cannot resolve here (load-order tolerant).
      return ancs == "Number"
    # Builtin runtime classes are placeholder hashes (superclass: nil), not
    # AST nodes — same guard as class_descends_from?.
    if !is_ast_node?(cls)
      return false
    sup = cls.superclass
    if sup == nil
      return false
    sup = "" + sup.to_s()
    if sup == ancs
      return true
    cur = sup
    guard += 1
  false

-> overload_dispatch_args(arity)
  out = []
  i = 1
  while i <= arity
    out.push(Tungsten:AST:Parg.new(i))
    i += 1
  out

-> overload_is_a_cond(ovl)
  # Match by type NAME, not a ClassRef: a ClassRef to a generic template
  # (`Vector`, `Vec3`) resolves unreliably, but the runtime stores ancestry
  # under base names, so `is_a?("Vector")` is exact. The runtime is_a?
  # intercept accepts a string target and walks the ancestry by base name.
  # This compiler-only intrinsic lowers to that ancestry check directly,
  # avoiding a full dynamic send for every overload gate.
  tname = Tungsten:AST:String.new("" + ovl.param_types[0].to_s())
  call = Tungsten:AST:Call.new(nil, "__compiler_overload_is_a", [Tungsten:AST:Parg.new(1), tname])
  ast_set(call, :compiler_intrinsic, :overload_is_a)
  call

-> overload_worker_call(class_name, name, ovl, arity)
  iname = overload_internal_name("" + name, ovl.param_types)
  worker = ast_deep_clone(ovl)
  worker.name = iname
  # A body containing `yield` gains an implicit runtime block parameter that
  # the synthesized dispatcher cannot forward. Preserve the old dynamic-call
  # behavior for that unusual shape instead of emitting a mismatched direct
  # call. Ordinary operator workers have exactly self + explicit arguments.
  if method_runtime_arity(worker) != arity + 1
    return Tungsten:AST:Call.new(Tungsten:AST:Self.new, iname, overload_dispatch_args(arity))
  target = class_method_function_name(class_name, worker)
  args = [Tungsten:AST:String.new(target), Tungsten:AST:Self.new]
  dispatch_args = overload_dispatch_args(arity)
  i = 0
  while i < dispatch_args.size()
    args.push(dispatch_args[i])
    i += 1
  # The dispatcher and workers are synthesized as one unit, so the target is
  # known exactly. Lower it as a direct internal call instead of re-entering
  # the runtime method table under the worker's private name.
  call = Tungsten:AST:Call.new(nil, "__compiler_overload_worker", args)
  ast_set(call, :compiler_intrinsic, :overload_worker)
  call

-> build_overload_dispatcher(class_name, name, arity, gated, catch_all)
  first = gated[0]
  elsifs = []
  gi = 1
  while gi < gated.size()
    g = gated[gi]
    elsifs.push([overload_is_a_cond(g), [overload_worker_call(class_name, name, g, arity)]])
    gi += 1
  if catch_all != nil
    else_body = [overload_worker_call(class_name, name, catch_all, arity)]
  else
    else_body = [Tungsten:AST:Super.new(overload_dispatch_args(arity))]
  branch = Tungsten:AST:If.new(overload_is_a_cond(first), [overload_worker_call(class_name, name, first, arity)], elsifs, else_body)
  params = []
  pi = 1
  while pi <= arity
    params.push(Tungsten:AST:Param.new("__arg" + pi.to_s(), nil, false, false, false, false))
    pi += 1
  dispatcher = Tungsten:AST:MethodDef.new(name, params, [branch], nil, false)
  # Mark the synthesized gate so downstream consumers can tell it apart
  # from a real (possibly reopened) body of the same name — the bigint
  # seam wrapper must never bind the gate (emitter.w, big_op_wrappers).
  ast_set(dispatcher, :overload_dispatcher, true)
  dispatcher

-> overload_group_dispatchable?(g)
  g[:arity] == 1 && g[:overloads].size() >= 2 && g[:plain_count] == 0

-> synthesize_overload_dispatchers(mod, class_name, body)
  # Pass 1: bucket instance method defs by (name, explicit-param-count).
  groups = {}
  order = []
  i = 0
  while i < body.size()
    expr = body[i]
    if ast_kind(expr) == :method_def && expr.is_class_method != true
      arity = expr.params.size()
      key = "" + expr.name + "/" + arity.to_s()
      g = groups[key]
      if g == nil
        g = {name: ("" + expr.name), arity: arity, overloads: [], abstract_count: 0, plain_count: 0}
        groups[key] = g
        order.push(key)
      has_body = expr.body != nil && expr.body.size() > 0
      if expr.param_types != nil && has_body
        g[:overloads].push(expr)
      elsif !has_body
        g[:abstract_count] = g[:abstract_count] + 1
      else
        g[:plain_count] = g[:plain_count] + 1
    i += 1

  # Any work to do? (a dispatchable group, or a droppable abstract)
  needs_work = false
  oi = 0
  while oi < order.size()
    g = groups[order[oi]]
    concrete = g[:overloads].size() + g[:plain_count]
    if overload_group_dispatchable?(g)
      needs_work = true
    if g[:abstract_count] > 0 && concrete > 0
      needs_work = true
    oi += 1
  if !needs_work
    return body

  # Pass 2: rebuild the body — drop satisfied abstracts, rename overload
  # workers in dispatchable groups, keep everything else.
  new_body = []
  i = 0
  while i < body.size()
    expr = body[i]
    if ast_kind(expr) != :method_def || expr.is_class_method == true
      new_body.push(expr)
    else
      key = "" + expr.name + "/" + expr.params.size().to_s()
      g = groups[key]
      concrete = g[:overloads].size() + g[:plain_count]
      has_body = expr.body != nil && expr.body.size() > 0
      if !has_body && concrete > 0
        nil
      elsif overload_group_dispatchable?(g) && expr.param_types != nil && has_body
        worker = ast_deep_clone(expr)
        if ast_get(expr, :deprecation) != nil
          ast_set(worker, :public_name, expr.name)
        worker.name = overload_internal_name("" + expr.name, expr.param_types)
        # Mark the worker as dispatcher-gated: every bare-name route to it
        # runs the synthesized dispatcher's is_a gate first, which is what
        # justifies seeding :structural tag facts for its typed params in
        # lower_method_def. The marker is load-bearing only for guard
        # ELISION — if it fails to round-trip, facts never seed and every
        # guard stays (the safe direction).
        ast_set(worker, :overload_gated_worker, true)
        new_body.push(worker)
      else
        new_body.push(expr)
    i += 1

  # Pass 3: synthesize one dispatcher per dispatchable group.
  oi = 0
  while oi < order.size()
    g = groups[order[oi]]
    if overload_group_dispatchable?(g)
      ovls = g[:overloads]
      # Catch-all: the overload whose param type is an ancestor of all others.
      catch_all_idx = 0 - 1
      ci = 0
      while ci < ovls.size()
        anc_of_all = true
        cj = 0
        while cj < ovls.size()
          if cj != ci
            if !overload_type_is_ancestor?(mod, ovls[ci].param_types[0], ovls[cj].param_types[0])
              anc_of_all = false
          cj += 1
        if anc_of_all
          catch_all_idx = ci
        ci += 1
      catch_all = nil
      if catch_all_idx >= 0
        catch_all = ovls[catch_all_idx]
      # Gated = the rest, with ancestors sorted after their descendants.
      gated = []
      gk = 0
      while gk < ovls.size()
        if gk != catch_all_idx
          gated.push(ovls[gk])
        gk += 1
      ga = 0
      while ga < gated.size()
        gb = ga + 1
        while gb < gated.size()
          if overload_type_is_ancestor?(mod, gated[ga].param_types[0], gated[gb].param_types[0])
            tmp = gated[ga]
            gated[ga] = gated[gb]
            gated[gb] = tmp
          gb += 1
        ga += 1
      new_body.push(build_overload_dispatcher(class_name, "" + g[:name], g[:arity], gated, catch_all))
    oi += 1
  new_body

-> lower_class_def(ctx, node)
  mod = ctx[:mod]
  class_name = node.name
  # Generic class template: register and skip body lowering. The
  # monomorphization pass synthesizes specialized class defs (e.g.
  # Quaternion$f32) which lower as regular non-generic classes.
  type_params = node.type_params
  if type_params != nil
    if mod[:generic_class_templates] == nil
      mod[:generic_class_templates] = {}
    mod[:generic_class_templates][class_name] = node
    return nil
  if mod[:known_classes][class_name] == nil
    mod[:known_classes][class_name] = node
  if ctx[:verbose]
    << ""
    <- "  + " + class_name + " "

  body = node.body
  if body == nil
    return nil
  # The flattened program context carries the entry file, but synthetic class
  # workers (ro/rw accessors, data-field getters, trailing @param accessors)
  # belong to the declaring class. Temporarily scope the context to that file
  # so every generated worker participates in the correct Core ABI partition.
  old_source_path = ctx[:source_path]
  class_source_path = ast_get(node, :source_path)
  if class_source_path != nil
    ctx[:source_path] = class_source_path
  prepared_body = nil
  if mod[:prepared_class_bodies] != nil
    prepared_body = mod[:prepared_class_bodies][node]
  if prepared_body != nil
    body = prepared_body
  else
    # Fallback for callers that lower an isolated class node without running
    # lower_ast's module-wide registration prepass first. Same order as the
    # prepass: guards, then traits, accessors and overload dispatchers.
    if body != nil
      body = expand_on_guards(body, detect_target())
    body = expand_class_traits(mod, body, ctx[:source_path])
    body = expand_class_body_accessors(body)
    body = synthesize_overload_dispatchers(mod, class_name, body)

  # Collect view layout declarations for $data.field access
  view_fields = collect_view_fields(body)
  if view_fields != nil
    if mod[:view_layouts] == nil
      mod[:view_layouts] = {}
    mod[:view_layouts][class_name] = view_fields
    lowering_infer_maps[:view_layouts] = mod[:view_layouts]
    if collect_view_raw_mode?(body)
      if mod[:view_raw_classes] == nil
        mod[:view_raw_classes] = {}
      mod[:view_raw_classes][class_name] = true
      lowering_infer_maps[:raw_view_classes] = mod[:view_raw_classes]

  target = detect_target()
  body = expand_on_guards(body, target)
  old_raw_int_candidates = ctx[:raw_int_candidates]
  need_raw_int_candidates = false
  bi_chk = 0
  while bi_chk < body.size()
    bexpr = body[bi_chk]
    bkind = ast_kind(bexpr)
    if bkind == :assign
      need_raw_int_candidates = true
      break
    if bkind == :method_def || (bkind == :call && (ast_get(bexpr, :name) == "ro" || ast_get(bexpr, :name) == "rw")) || (bkind == :view_decl && ast_get(bexpr, :kind) == "struct")
      bsp = ast_get(bexpr, :source_path)
      if bsp == nil || bsp == ""
        bsp = ctx[:source_path]
      if !(incremental_core_cache_skip_definition?(mod, bsp) || incremental_library_cache_skip_definition?(mod, bsp))
        need_raw_int_candidates = true
        break
    bi_chk += 1
  if need_raw_int_candidates
    class_raw_int_candidates = raw_int_candidate_map(body, ctx[:var_types], mod)
    if old_raw_int_candidates != nil
      merged_raw_int_candidates = {}
      old_keys = old_raw_int_candidates.keys()
      ok = 0
      while ok < old_keys.size()
        merged_raw_int_candidates[old_keys[ok]] = true
        ok += 1
      class_keys = class_raw_int_candidates.keys()
      ck = 0
      while ck < class_keys.size()
        merged_raw_int_candidates[class_keys[ck]] = true
        ck += 1
      ctx[:raw_int_candidates] = merged_raw_int_candidates
    else
      ctx[:raw_int_candidates] = class_raw_int_candidates
  i = 0
  while i < body.size()
    expr = body[i]
    expr_sp = ast_get(expr, :source_path)
    if expr_sp == nil || expr_sp == ""
      expr_sp = ctx[:source_path]
    expr_skipped = incremental_core_cache_skip_definition?(mod, expr_sp) || incremental_library_cache_skip_definition?(mod, expr_sp)
    if ast_kind(expr) == :method_def
      if !expr_skipped
        lower_class_method(ctx, class_name, desugar_trailing_accessors(ctx, class_name, expr))
    elsif ast_kind(expr) == :call && (ast_get(expr, :name) == "ro" || ast_get(expr, :name) == "rw")
      if !expr_skipped
        lower_accessors(ctx, class_name, expr)
    elsif ast_kind(expr) == :view_decl && ast_get(expr, :kind) == "struct"
      if !expr_skipped
        vd_layout = ast_get(expr, :count)
        if vd_layout != nil && type(vd_layout) == "Hash" && vd_layout[:fields] != nil
          df = 0
          while df < vd_layout[:fields].size()
            fname = vd_layout[:fields][df][:name]
            if class_name != "BigInt"
              getter_body = data_field_getter_body(class_name, fname, vd_layout[:fields][df][:type], raw_view_class?(mod, class_name))
              if getter_body != nil
                getter = Tungsten:AST:MethodDef.new(fname, [], [getter_body])
                lower_class_method(ctx, class_name, getter)
            df += 1
    elsif ast_kind(expr) == :assign && expr.target != nil && ast_kind(expr.target) == :cvar
      # Class variable initialization (@@all = []) — runs at class definition time
      cvar_ctx = {
        mod: mod, func: ctx[:func],
        var_types: ctx[:var_types], class_name: class_name,
        source_path: ctx[:source_path], bindings: ctx[:bindings],
        raw_int_candidates: ctx[:raw_int_candidates],
        method_name: ctx[:method_name],
        verbose: ctx[:verbose],
        is_block: false, block_return_frame: nil
      }
      lower_assign_expr(cvar_ctx, expr)
    elsif ast_kind(expr) == :assign && expr.target != nil && ast_kind(expr.target) == :var
      # Constant/variable initialization in class body — lower as top-level global
      lower_assign_expr(ctx, expr)
    i += 1
  ctx[:raw_int_candidates] = old_raw_int_candidates
  ctx[:source_path] = old_source_path
  nil

# Collect all ivar names from a class body (ro/rw fields, @param assigns, @ivar in method bodies)
-> collect_class_ivars(body)
  ivars = []
  if body == nil
    return ivars
  body.each -> (expr)
    if ast_kind(expr) == :call && (ast_get(expr, :name) == "ro" || ast_get(expr, :name) == "rw")
      expr.args.each -> (arg)
        iname = "@" + arg.value
        if !ivars.include?(iname)
          ivars.push(iname)
    elsif ast_kind(expr) == :method_def
      if expr.params != nil
        expr.params.each -> (p)
          if p.ivar_assign == true
            iname = "@" + p.name
            if !ivars.include?(iname)
              ivars.push(iname)
      if expr.body != nil
        collect_ivars_from_exprs(expr.body, ivars)
  ivars

# The allocation size is fixed before the constructor runs. A write first
# encountered in a block, call argument or case arm also needs a slot.
# Follow the schema (including nested arrays and hash-backed nodes) in
# source order without recursing down a long chain of receiver calls.
-> collect_ivars_from_exprs(exprs, ivars)
  pending = []
  i = exprs.size()
  while i > 0
    i -= 1
    pending.push(exprs[i])
  while pending.size() > 0
    expr = pending.pop()
    ek = ast_kind(expr)
    if ek == :ivar
      iname = ast_get(expr, :name)
      if !ivars.include?(iname)
        ivars.push(iname)
    elsif !(ek in (:class_def :trait_def :module_def :method_def))
      children = ast_children_nested(expr)
      i = children.size()
      while i > 0
        i -= 1
        pending.push(children[i])

-> register_class_method(main_fn, mod, cname, mname, arity)
  mfn_name = "__w_" + llvm_safe_name(cname.gsub(":", "__")) + "_" + mangle_method_name(mname) + "__a" + arity.to_s()
  mstr_id = module_string_constant(mod, mname)
  mbyte_len = utf8_byte_length(mname) + 1
  cls_reload = next_temp(main_fn)
  emit_wire_load_class(main_fn, cname, cls_reload)
  emit_wire_class_add_method(main_fn, arity, cls_reload, mfn_name, mbyte_len, mstr_id, nil, nil)

-> method_arity_suffix(node)
  "__a" + method_runtime_arity(node).to_s()

-> class_method_function_name(cname, node)
  prefix = "__w_" + llvm_safe_name(cname.gsub(":", "__")) + "_"
  # Static methods carry an arity suffix just like instance methods. The
  # runtime method table already indexes class methods by arity; using a bare
  # native symbol made `Tensor.zeros/1` and `Tensor.zeros/3` overwrite each
  # other and let a four-argument call target a two-argument function.
  if node.is_class_method == true
    return "__w_" + llvm_safe_name(cname.gsub(":", "__")) + "_S_" + mangle_method_name(node.name) + method_arity_suffix(node)
  prefix + mangle_method_name(node.name) + method_arity_suffix(node)

-> register_class_method_def(main_fn, mod, cname, node)
  mname = node.name
  arity = method_runtime_arity(node)
  min_arity = method_min_runtime_arity(node)
  mfn_name = class_method_function_name(cname, node)
  mstr_id = module_string_constant(mod, mname)
  mbyte_len = utf8_byte_length(mname) + 1
  cls_reload = next_temp(main_fn)
  emit_wire_load_class(main_fn, cname, cls_reload)
  emit_wire_class_add_method(main_fn, arity, cls_reload, method_table_fn_name(cname, node), mbyte_len, mstr_id, min_arity, method_encoded_splat_flags(node, arity, min_arity))
  # Stash the method-def AST so specialize_method can clone+re-lower
  # it under a child context with `__self` typed to a concrete variant.
  # Also stash an arity-keyed entry so monomorphization of an OVERLOADED method
  # (e.g. Enumerable `sum`/`sum(init)`) specializes the body matching the call's
  # argument count — the bare-name key keeps only the last-registered overload,
  # which made `a.sum()` specialize `sum(init)` and leave the accumulator nil.
  mod[:class_method_asts][cname + "." + mname] = node
  pcount = 0
  if node.params != nil
    pcount = node.params.size()
  mod[:class_method_asts][cname + "." + mname + "/" + pcount.to_s()] = node
  # Devirtualization index: map class.method/arity to its deterministic
  # function symbol, but ONLY for plain-signature methods (no defaults,
  # keywords, splats, or block params, and no yield) — the shapes whose
  # direct-call ABI is exactly (recv, a0..aN). Reopened redefinitions
  # derive the SAME symbol and replace the earlier function (last wins),
  # so the mapping never goes stale. lower_method_call consults this to
  # emit a class-id-guarded direct call instead of IC dispatch.
  plain = method_lowering_analysis(node)[:yield_block_name] == nil
  if plain && node.params != nil
    ppi = 0
    while ppi < node.params.size()
      pp = node.params[ppi]
      if pp.default != nil || pp.keyword == true || pp.splat == true || pp.block_param == true
        plain = false
      ppi += 1
  if plain
    if mname == "new"
      # Initializers cannot share the ordinary devirtualization registry:
      # directly calling `new` on an existing instance would initialize that
      # instance instead of allocating a fresh one.  Keep a constructor-only
      # index for guarded `class.new(...)` sites; their direct arm allocates
      # first, then invokes this worker.
      mod[:class_constructor_fn_names][cname + ".new/" + pcount.to_s()] = mfn_name
    else
      mod[:class_method_fn_names][cname + "." + mname + "/" + pcount.to_s()] = mfn_name

-> static_method_raw_abi?(node)
  # Only class methods have a raw worker plus a boxed dispatch wrapper.
  # Instance methods remain boxed in lower_class_method and in the method
  # table, including typed `fn` methods. Their direct-call registry must
  # describe that same ABI: annotations alone do not create a raw worker.
  # They can still bypass dynamic lookup while passing boxed values.
  return false if node.is_class_method != true
  # Defaults require boxed arguments so missing values resolve to nil.
  params = node.params
  if params != nil
    pi = 0
    while pi < params.size()
      if params[pi].default != nil || params[pi].splat == true || params[pi].keyword == true || params[pi].block_param == true
        return false
      pi += 1
  if node.return_type != nil && is_machine_int64_type(normalize_type_symbol(node.return_type))
    return true
  pt = node.param_types
  if pt != nil
    i = 0
    while i < pt.size()
      if is_machine_int64_type(normalize_type_symbol(pt[i]))
        return true
      i += 1
  false

-> static_method_wrapper_name(cname, node)
  "__w_" + llvm_safe_name(cname.gsub(":", "__")) + "_S_" + mangle_method_name(node.name) + method_arity_suffix(node) + "__boxed"

-> normalized_static_param_types(node)
  if node.param_types == nil
    return []
  normalized_signature_types(node.param_types)

-> register_static_method(main_fn, mod, cname, node)
  mname = node.name
  if mname == "new"
    # Any static `.new` shadows allocate-then-initialize dispatch, regardless
    # of arity or declaration order. Keep this separate from the mixed
    # known_static_methods registry, which also indexes typed instance calls.
    mod[:class_static_new][cname] = true
  arity = method_runtime_arity(node)
  min_arity = method_min_runtime_arity(node)
  mfn_name = class_method_function_name(cname, node)
  method_fn_name = mfn_name
  raw_abi = static_method_raw_abi?(node)
  if raw_abi
    method_fn_name = static_method_wrapper_name(cname, node)
  return_type = nil
  if node.return_type != nil
    return_type = normalize_type_symbol(node.return_type)
  # is_static marks a REAL class method (`-> .name`), as opposed to the
  # typed-instance-method entries lowering.w also stores in this registry
  # for `self.foo` fast dispatch. The inherited-static walk-up in
  # method_call.w only follows the superclass chain into is_static entries.
  #
  # Bodyless declarations stay OUT of this registry: a `-> .name` with no
  # body is an abstract/intrinsic declaration (e.g. Digest.file64), and
  # direct-dispatching it inlines the empty stub — returning nil BEFORE
  # method_call.w's intrinsic special-cases get a look. Runtime-side
  # registration below still happens so dynamic dispatch stays uniform.
  if node.body != nil && node.body.size() > 0
    lookup_key = cname + "." + mname
    accepts_block = method_lowering_analysis(node)[:yield_block_name] != nil
    info = {
      fn_name: mfn_name,
      method_fn_name: method_fn_name,
      arity: arity,
      return_type: return_type,
      param_types: normalized_static_param_types(node),
      raw_abi: raw_abi,
      is_static: true,
      deprecation: deprecation_warning(node, cname),
      accepts_block: accepts_block,
      param_count: node.params.size(),
      splat_index: method_splat_index(node),
      kw_count: method_trailing_kw_count(node),
      block_param_index: method_block_param_index(node)
    }
    register_known_static_method_info(mod, lookup_key, info, min_arity - 1, arity - 1)
  mstr_id = module_string_constant(mod, mname)
  mbyte_len = utf8_byte_length(mname) + 1
  cls_reload = next_temp(main_fn)
  emit_wire_load_class(main_fn, cname, cls_reload)
  emit_wire_class_add_static_method(main_fn, arity, cls_reload, method_table_fn_name(cname, node), mbyte_len, mstr_id, min_arity, method_encoded_splat_flags(node, arity, min_arity))

# Accessor methods synthesized from `ro :x` / `rw :x` (a class-body
# declaration or the constructor's trailing marker) carry the declaration's
# span, so the function map, backtraces and error locations name the `ro`
# line instead of line 0.
-> accessor_method_def(name, params, body, at)
  mdef = Tungsten:AST:MethodDef.new(name, params, body, nil, false, at.loc, at.loc_end)
  source_path = ast_get(at, :source_path)
  if source_path != nil
    mdef.source_path = source_path
  mdef

# `-> new(@x, @y) ro` — a bare ro/rw as a body statement of an @-binding
# method marks those params for accessor generation, mirroring a class-body
# `ro :x, :y`. Generates the getters (and setters for rw) and returns a
# MethodDef with the marker stripped; methods without the marker pass
# through untouched.
-> desugar_trailing_accessors(ctx, class_name, mdef)
  body = mdef.body
  if body == nil
    return mdef
  marker = nil
  kept = []
  i = 0
  while i < body.size()
    st = body[i]
    if marker == nil && trailing_accessor_marker?(st)
      marker = ast_get(st, :name)
    else
      kept.push(st)
    i += 1
  if marker == nil
    return mdef
  writable = marker == "rw"
  params = mdef.params
  i = 0
  while i < params.size()
    p = params[i]
    if ast_get(p, :ivar_assign) == true
      field = ast_get(p, :name)
      ivar = "@" + field
      getter = accessor_method_def(field, [], [Tungsten:AST:Ivar.new(ivar)], mdef)
      lower_class_method(ctx, class_name, getter)
      if writable
        setter = accessor_method_def(field + "=", [Tungsten:AST:Param.new("value", nil, false)], [Tungsten:AST:Assign.new(Tungsten:AST:Ivar.new(ivar), Tungsten:AST:Var.new("value"))], mdef)
        lower_class_method(ctx, class_name, setter)
    i += 1
  # The constructor itself, minus the marker: keep its span, file and
  # signature annotations so it does not become a line-0 method either.
  stripped = Tungsten:AST:MethodDef.new(mdef.name, params, kept, mdef.type_hints, mdef.is_class_method, mdef.loc, mdef.loc_end)
  if ast_get(mdef, :deprecation) != nil
    ast_set(stripped, :deprecation, ast_get(mdef, :deprecation))
  if ast_get(mdef, :source_path) != nil
    stripped.source_path = mdef.source_path
  if mdef.param_types != nil
    stripped.param_types = mdef.param_types
  if mdef.return_type != nil
    stripped.return_type = mdef.return_type
  stripped

-> lower_accessors(ctx, class_name, expr)
  writable = expr.name == "rw"
  args = expr.args
  default_expr = expr.default
  i = 0
  while i < args.size()
    arg = args[i]
    field = arg.value
    ivar = "@" + field

    getter_body = [Tungsten:AST:Ivar.new(ivar)]
    if default_expr != nil
      default_check = Tungsten:AST:If.new(Tungsten:AST:BinaryOp.new(Tungsten:AST:Ivar.new(ivar), :EQ, Tungsten:AST:Nil.new), [Tungsten:AST:Assign.new(Tungsten:AST:Ivar.new(ivar), default_expr)], [], nil)
      getter_body = [default_check, Tungsten:AST:Ivar.new(ivar)]

    # Getter: -> field; @field
    getter = accessor_method_def(field, [], getter_body, expr)
    lower_class_method(ctx, class_name, getter)

    if writable
      # Setter: -> field=(value); @field = value
      setter = accessor_method_def(field + "=", [Tungsten:AST:Param.new("value", nil, false)], [Tungsten:AST:Assign.new(Tungsten:AST:Ivar.new(ivar), Tungsten:AST:Var.new("value"))], expr)
      lower_class_method(ctx, class_name, setter)
    i += 1

-> class_body_accessor_methods(expr)
  writable = ast_get(expr, :name) == "rw"
  args = ast_get(expr, :args)
  default_expr = ast_get(expr, :default)
  out = []
  i = 0
  while i < args.size()
    arg = args[i]
    field = ast_get(arg, :value)
    ivar = "@" + field

    getter_body = [Tungsten:AST:Ivar.new(ivar)]
    if default_expr != nil
      default_check = Tungsten:AST:If.new(Tungsten:AST:BinaryOp.new(Tungsten:AST:Ivar.new(ivar), :EQ, Tungsten:AST:Nil.new), [Tungsten:AST:Assign.new(Tungsten:AST:Ivar.new(ivar), default_expr)], [], nil)
      getter_body = [default_check, Tungsten:AST:Ivar.new(ivar)]

    out.push(accessor_method_def(field, [], getter_body, expr))

    if writable
      setter = accessor_method_def(field + "=", [Tungsten:AST:Param.new("value", nil, false)], [Tungsten:AST:Assign.new(Tungsten:AST:Ivar.new(ivar), Tungsten:AST:Var.new("value"))], expr)
      out.push(setter)
    i += 1
  out

-> expand_class_body_accessors(body)
  if body == nil
    return []
  expanded = []
  i = 0
  while i < body.size()
    expr = body[i]
    if ast_kind(expr) == :call && (ast_get(expr, :name) == "ro" || ast_get(expr, :name) == "rw")
      methods = class_body_accessor_methods(expr)
      mi = 0
      while mi < methods.size()
        expanded.push(methods[mi])
        mi += 1
    else
      expanded.push(expr)
    i += 1
  expanded

-> replace_or_append_function(mod, new_fn)
  functions = mod[:functions]

  # Class-heavy programs call this once per lowered method. Scanning the full
  # function array each time made that path quadratic. Keep a name -> array
  # index alongside it, lazily catching up with functions appended by the
  # other lowering paths before each lookup. If a direct append introduced a
  # duplicate name, the newest index wins exactly as the old full scan did.
  function_index = mod[:function_index_by_name]
  if function_index == nil
    function_index = {}
    mod[:function_index_by_name] = function_index
    mod[:function_indexed_count] = 0
  indexed_count = mod[:function_indexed_count]
  while indexed_count < functions.size()
    function_index[functions[indexed_count][:name]] = indexed_count
    indexed_count += 1
  mod[:function_indexed_count] = indexed_count

  existing_idx = function_index[new_fn[:name]]
  if existing_idx != nil
    functions[existing_idx] = new_fn
    return nil

  new_idx = functions.size()
  functions.push(new_fn)
  function_index[new_fn[:name]] = new_idx
  mod[:function_indexed_count] = new_idx + 1
  nil

-> lower_static_method_boxed_wrapper(ctx, class_name, node, raw_fn_name, wrapper_fn_name, child_var_types)
  mod = ctx[:mod]
  params = node.params
  param_names = ["__self"]
  i = 0
  while i < params.size()
    param_names.push(param_runtime_name(params[i]))
    i += 1

  wrapper_fn = build_function(wrapper_fn_name, param_names, "i64", false, [])
  wrapper_fn[:source_kind] = :static_wrapper
  wrapper_fn[:source_method] = node.name
  wrapper_fn[:source_class] = class_name
  wrapper_path = ast_get(node, :source_path)
  if wrapper_path == nil
    wrapper_path = ctx[:source_path]
  wrapper_fn[:source_path] = wrapper_path
  wrapper_fn[:source_line] = node.line
  replace_or_append_function(mod, wrapper_fn)

  call_args = [llvm_param_reg("__self")]
  i = 0
  while i < params.size()
    pname = param_runtime_name(params[i])
    pt = child_var_types[pname]
    if is_machine_int64_type(pt)
      raw = ensure_raw_machine_int(wrapper_fn, typed_value(:i64, llvm_param_reg(pname)), pt, pt)
      call_args.push(raw)
    else
      call_args.push(llvm_param_reg(pname))
    i += 1

  temp = next_temp(wrapper_fn)
  emit_wire_call_direct_i64(wrapper_fn, nil, call_args, nil, nil, raw_fn_name, nil, nil, temp)

  ret_type = nil
  if node.return_type != nil
    ret_type = normalize_type_symbol(node.return_type)
  if is_machine_int64_type(ret_type)
    boxed = ensure_i64_value(wrapper_fn, typed_value(raw_machine_value_type(ret_type), temp))
    emit_wire_ret_i64(wrapper_fn, nil, boxed)
  else
    emit_wire_ret_i64(wrapper_fn, nil, temp)

  finalize_function(wrapper_fn)

# An erased receiver can select any implementation. Check at the selected
# method's entry, never by matching a call's spelling against other classes.
# Register the flag even on a cached WIRE hit, where the body isn't lowered.
-> register_deprecated_method(mod, owner, node)
  warning = deprecation_warning(node, owner)
  flag = "deprecated." + wyhash64_hex_string(warning)
  if mod[:deprecation_flags][flag] != nil
    return flag
  mod[:deprecation_flags][flag] = warning
  mod[:top_level_vars][flag] = true
  mod[:top_level_var_types][flag] = :i64
  mod[:ccall_fns]["__w_raw_atomic_cas_u64"] = 3
  mod[:ccall_fns]["w_eputs"] = 1
  flag

-> lower_deprecation_guard(ctx, node)
  mod = ctx[:mod]
  wfn = ctx[:func]
  flag = register_deprecated_method(mod, ctx[:class_name], node)
  address = next_temp(wfn)
  emit_wire_ptr_to_i64(wfn, address, "@global." + llvm_safe_name(flag))
  claimed = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, ["i64", "i64", "i64"], [address, "0", "1"], nil, nil, "__w_raw_atomic_cas_u64", nil, nil, claimed)
  first = next_temp(wfn)
  emit_wire_icmp_i64(wfn, claimed, "eq", "1", first)
  notice = next_label(wfn, "deprecated.warn")
  body = next_label(wfn, "deprecated.body")
  emit_wire_cond_br(wfn, first, body, nil, notice)
  start_block(wfn, notice)
  text = lower_string(ctx, Tungsten:AST:String.new(mod[:deprecation_flags][flag]))
  emit_wire_call_direct_i64(wfn, nil, [text[:value]], nil, nil, "w_eputs", nil, nil, next_temp(wfn))
  emit_wire_br(wfn, body, nil, nil)
  start_block(wfn, body)

-> lower_class_method(ctx, class_name, node, override = nil)
  mod = ctx[:mod]
  name = node.name
  definition_path = override != nil ? ctx[:source_path] : ast_get(node, :source_path)
  if definition_path == nil || definition_path == ""
    definition_path = ctx[:source_path]
  if override == nil && (incremental_core_cache_skip_definition?(mod, definition_path) || incremental_library_cache_skip_definition?(mod, definition_path))
    return nil
  if ctx[:verbose]
    <- "."
  params = node.params
  body = node.body
  analysis = method_lowering_analysis(node)
  fn_name = class_method_function_name(class_name, node)

  # Embedded `ll` / `asm` kernels inside a class body: a typed `fn` whose
  # body is a single ll/asm heredoc, exactly like the top-level form. The
  # kernel is a raw-ABI helper scoped to the class for organization — it
  # takes NO implicit __self (pass wvalue_bits-derived scalars or typed
  # arrays explicitly), never enters the method-dispatch tables, and its
  # symbol is class-mangled so kernels in different classes cannot collide.
  # In-class bare calls resolve through the raw-callable registry, which is
  # keyed by call name: keep kernel names program-unique, as with top-level
  # embedded fns. Compile-only, like every embedded body.
  if node.from_fn == true && node.param_types != nil
    embedded = embedded_body_directive(node)
    if embedded != nil
      embed_types = {}
      populate_definition_var_types(node, embed_types, mod)
      kernel_params = []
      kpi = 0
      while kpi < params.size()
        kernel_params.push(param_runtime_name(params[kpi]))
        kpi += 1
      kernel_fn = build_function(fn_name, kernel_params, "i64", false, [])
      kernel_fn[:source_kind] = :method
      kernel_fn[:source_method] = name
      kernel_fn[:source_class] = class_name
      kernel_fn[:source_path] = definition_path
      kernel_fn[:source_line] = node.line
      replace_or_append_function(mod, kernel_fn)
      call_key = method_call_key_for_def(node)
      kernel_kinds = embedded_param_kinds(node, embed_types, definition_path, embedded[0])
      mod[:known_calls][call_key] = fn_name
      mod[:known_fn_param_counts][call_key] = kernel_params.size()
      mod[:raw_callable_fns][call_key] = fn_name
      mod[:raw_fn_param_kinds][call_key] = kernel_kinds
      embedded_return = node.return_type == nil ? :i64 : normalize_type_symbol(node.return_type)
      if !is_machine_int_type(embedded_return)
        raise compile_error_for_node(:E_LOWER_EMBEDDED_BODY, "fn '" + node.name + "': embedded bodies return only i64/u64/i128/u128 machine integers", definition_path, node)
      mod[:fn_return_types][call_key] = embedded_return
      # Also register under the PLAIN name (single-definition kernels), the
      # same courtesy function_name_for_def extends to top-level typed fns:
      # in-class bare calls then skip the implicit-self intercept and reach
      # the plain-name raw path without depending on call-site inference.
      if mod[:known_calls][name] == nil
        mod[:known_calls][name] = fn_name
        mod[:known_fn_param_counts][name] = kernel_params.size()
        mod[:raw_callable_fns][name] = fn_name
        mod[:raw_fn_param_kinds][name] = kernel_kinds
        if mod[:fn_return_types][name] == nil
          mod[:fn_return_types][name] = embedded_return
      kernel_fn[:raw_i64_signature] = true
      kernel_fn[:raw_return_type] = embedded_return
      kernel_fn[:return_type] = is_machine_int128_type(embedded_return) ? "i128" : "i64"
      if embedded[0] == "ll"
        kernel_fn[:embedded_ll] = embedded[1]
      else
        kernel_fn[:embedded_asm] = embedded_arm_asm(embedded[1])
      return nil
  # Leading inline/cold/noinline directives on class methods: see lower_method_def.
  class_lead_dirs = strip_leading_body_directives(body, false)
  body = class_lead_dirs[0]
  noinline_body = class_lead_dirs[1]
  inlinehint_body = class_lead_dirs[2]
  alwaysinline_body = class_lead_dirs[3]
  cold_body = class_lead_dirs[4]
  reuse_proofs = mark_fused_reuse_assignments(body, mod[:elementwise_decisions] != nil)
  # Monomorphization override — uses a mangled fn name and pre-types
  # __self so dispatch in the body picks up the variant (e.g. typed_array_u8
  # → :typed_array_get_inline instead of method_call_dispatch).
  if override != nil && override[:fn_name] != nil
    fn_name = override[:fn_name]
  raw_abi = false
  wrapper_fn_name = nil
  if node.is_class_method == true
    static_info = known_static_method_for(mod, class_name + "." + name, params.size())
    if static_info != nil && static_info[:raw_abi] == true
      raw_abi = true
      wrapper_fn_name = static_info[:method_fn_name]

  # Build param list: __self first, then declared params
  param_names = ["__self"]
  i = 0
  while i < params.size()
    param_names.push(param_runtime_name(params[i]))
    i += 1
  yield_block_name = analysis[:yield_block_name]
  if yield_block_name == "__block"
    param_names.push("__block")
  # Tungsten intentionally permits surplus call arguments. A specialized
  # array method is reached by a direct LLVM call, so retain ignored physical
  # parameters instead of relying on a mismatched call-site signature. This
  # also keeps content-addressed symbols from merging `_a0` and `_a3` variants
  # that have identical bodies but different caller contracts.
  if override != nil && override[:physical_arg_count] != nil
    surplus_index = 0
    while param_names.size() < override[:physical_arg_count]
      param_names.push("__surplus" + surplus_index.to_s())
      surplus_index += 1

  # Build function. If a function with this name already exists (from a
  # prior class_def for the same re-opened class), remove it first — last
  # wins. Without this, mod[:functions] ends up with duplicate-named
  # entries that confuse the content-hash topo sort (keyed by name).
  new_fn = build_function(fn_name, param_names, "i64", false, [])
  if noinline_body
    new_fn[:noinline] = true
  if inlinehint_body
    new_fn[:inlinehint] = true
  if alwaysinline_body
    new_fn[:alwaysinline] = true
  if cold_body
    new_fn[:cold] = true
  if raw_view_class?(mod, class_name)
    new_fn[:raw_view_method] = true
  if node.is_class_method == true
    new_fn[:source_kind] = :static_method
  else
    new_fn[:source_kind] = :method
  new_fn[:source_method] = name
  new_fn[:source_class] = class_name
  new_fn[:source_path] = definition_path
  new_fn[:source_line] = node.line
  if ast_get(node, :overload_dispatcher) == true
    new_fn[:overload_dispatcher] = true
  # The public method name stays on the synthesized dispatcher for
  # typed reopens. Record who supplied the worker selected by the seam.
  if class_name == "BigInt" && name in ("+__ovl_BigInt" "-__ovl_BigInt" "*__ovl_BigInt") && !core_source_path?(definition_path)
    new_fn[:bigint_worker_reopened] = true
  replace_or_append_function(mod, new_fn)
  if node.return_type != nil
    raw_return_type = normalize_type_symbol(node.return_type)
    # Runtime-dispatched instance methods are registered directly in the
    # method table, whose ABI always returns a boxed WValue.  Returning a raw
    # machine integer here makes values such as `1` look like the W_FALSE tag
    # to w_method_call_cached.  Static methods may use a raw worker because
    # register_static_method installs the boxed wrapper generated below.
    if raw_abi && is_raw_int_storage_type(raw_return_type)
      new_fn[:raw_return_type] = raw_return_type
    # Static methods are called `Class.name(…)` — register the dotted key
    # infer_type's static-receiver lookup uses, so a declared return type
    # (e.g. `-> .atan2(y, x) f64` in core/math.w) drives call-site
    # inference the same way top-level fn annotations do.
    if node.is_class_method == true
      mod[:fn_return_types][class_name + "." + name] = raw_return_type

  needs_block_return = analysis[:needs_block_return]
  if needs_block_return
    new_fn[:result_slot] = "%__block_return_result"
    new_fn[:exit_label] = next_label(new_fn, "blockret.exit")

  # Child context with class_name set
  saved_typed_def = lowering_infer_maps[:typed_def]
  saved_confirmed_ta_ivars = lowering_infer_maps[:current_class_confirmed_ta_ivars]
  lowering_infer_maps[:typed_def] = node.param_types != nil
  if node.is_class_method != true && name != "new" && mod[:confirmed_typed_array_ivars] != nil
    lowering_infer_maps[:current_class_confirmed_ta_ivars] = mod[:confirmed_typed_array_ivars][class_name]
  else
    lowering_infer_maps[:current_class_confirmed_ta_ivars] = nil
  child_var_types = {}
  # Seed __self type for specialized variants. Drives downstream
  # dispatch (e.g. self[i] → :typed_array_get_inline at the variant's ebits).
  if override != nil && override[:self_type] != nil
    child_var_types["__self"] = override[:self_type]
  child_ctx = {
    mod: mod,
    func: new_fn,
    var_types: child_var_types,
    class_name: class_name,
    source_path: definition_path,
    method_name: name,
    bindings: {},
    unboxed_vars: {},
    fn_body: body,
    reuse_proofs: reuse_proofs,
    local_assignment_counts: local_assignment_counts(body, new_fn),
    straight_line_local_assignments: straight_line_local_assignments(body),
    verbose: ctx[:verbose],
    is_class_method: node.is_class_method == true,
    is_block: false,
    block_return_frame: nil,
    yield_block_name: yield_block_name
  }
  if ast_get(node, :deprecation) != nil
    lower_deprecation_guard(child_ctx, node)
  # `## i64: name` param ascriptions type the BODY, same as they do for
  # top-level defs (populate_definition_var_types). lower_class_method
  # historically seeded only node.param_types, so class-method hints typed
  # nothing — body bit-ops on the param stayed boxed runtime calls (the
  # lexer's packed_type_id/offset/length were the measured victims).
  # Seeded FIRST so an explicit native signature below still wins.
  if node.type_hints != nil
    hint_names = node.type_hints.keys()
    hi = 0
    while hi < hint_names.size()
      ht = node.type_hints[hint_names[hi]]
      hts = ht.to_s()
      htl = hts.size()
      if htl >= 3 && hts.slice(htl - 2, 2) == "\[]"
        child_var_types[hint_names[hi]] = typed_array_etype_to_sym(hts.slice(0, htl - 2))
      else
        child_var_types[hint_names[hi]] = normalize_type_symbol(ht)
      hi += 1
  if node.param_types != nil
    pt = node.param_types
    pti = 0
    while pti < pt.size() && pti < params.size()
      pname = param_runtime_name(params[pti])
      pts = pt[pti].to_s()
      ptsl = pts.size()
      if ptsl >= 3 && pts.slice(ptsl - 2, 2) == "\[]"
        child_var_types[pname] = typed_array_etype_to_sym(pts.slice(0, ptsl - 2))
      else
        child_var_types[pname] = normalize_type_symbol(pt[pti])
      pti += 1

  child_ctx[:alias_slots] = alias_scope_slots(node, child_var_types, child_ctx[:local_assignment_counts])
  child_ctx[:raw_int_candidates] = raw_int_candidate_map(body, child_var_types, mod, false, false, child_ctx[:local_assignment_counts])

  # Tag facts: seed the side map with what this body's ENTRY
  # CONDITIONS prove, never with what annotations claim.
  #   __self — an instance method of an exact-tag class only executes with
  #   a receiver carrying that tag: method-table dispatch routes by the
  #   receiver's dispatch key, and the weak seam's shape gate re-proves
  #   both operands before calling a source body directly. A registered
  #   subclass voids the rule (inheritance can route a heap instance
  #   here); overload_exact_tag_test already accounts for that.
  #   typed params — only on a dispatcher-gated overload worker (the
  #   :overload_gated_worker marker set by synthesize_overload_dispatchers):
  #   the dispatcher's exact-tag compare ran before the worker call. A
  #   stand-alone typed method has no gate and seeds nothing.
  # Params the body reassigns never seed (find_reassigned_params — the
  # same scan the slot logic trusts); lower_assign_expr / compound assigns
  # kill facts for every other write they lower. Blocks build fresh ctxs
  # without the map, so a fact never crosses a closure boundary.
  reassigned = find_reassigned_params(body, param_names, child_ctx[:local_assignment_counts])
  if reassigned.size() > 0
    settle_assigned_params(child_ctx, reassigned)
  tag_facts = {}
  if node.is_class_method != true
    self_tag = overload_exact_tag_test(mod, class_name)
    if self_tag != nil
      tag_facts["__self"] = {entry: self_tag, provenance: :structural}
  if node.param_types != nil && ast_get(node, :overload_gated_worker) == true
    seed_pts = node.param_types
    seed_reassigned = reassigned
    spi = 0
    while spi < seed_pts.size() && spi < params.size()
      seed_name = param_runtime_name(params[spi])
      seed_entry = overload_exact_tag_test(mod, "" + seed_pts[spi].to_s())
      seed_hit = false
      sri = 0
      while sri < seed_reassigned.size()
        if seed_reassigned[sri] == seed_name
          seed_hit = true
        sri += 1
      if seed_entry != nil && seed_hit == false
        tag_facts[seed_name] = {entry: seed_entry, provenance: :structural}
      spi += 1
  child_ctx[:tag_facts] = tag_facts

  child_ctx[:mut_accumulators] = mut_accumulator_candidates(body, child_ctx[:raw_int_candidates], child_var_types, child_ctx[:local_assignment_counts])

  block_return_buf = nil
  if needs_block_return
    block_return_buf = next_temp(new_fn)
    emit_wire_alloca_i64(new_fn, new_fn[:result_slot])
    emit_wire_call_direct_ptr(new_fn, [], "w_block_return_push", block_return_buf)
    block_return_bits = next_temp(new_fn)
    # frame address + generation tag (stale-block detection with recycled frames)
    emit_wire_call_direct_i64_ptr1(new_fn, block_return_buf, "w_block_return_bits", block_return_bits)
    child_ctx[:block_return_frame] = block_return_bits
    sj = next_temp(new_fn)
    emit_wire_setjmp(new_fn, block_return_buf, sj)
    cmp = next_temp(new_fn)
    emit_wire_icmp_eq_i32(new_fn, sj, "0", cmp)
    body_label = next_label(new_fn, "blockret.body")
    catch_label = next_label(new_fn, "blockret.catch")
    emit_wire_cond_br(new_fn, cmp, catch_label, nil, body_label)
    start_block(new_fn, body_label)
    block_return_slot = ensure_var_slot(new_fn, "__block_return_frame")
    emit_wire_store_i64(new_fn, block_return_slot, block_return_bits)

  # Keyword-param rebind runs first: it must precede unboxing, ivar
  # assignment, and default guards, all of which read the entry values.
  # The value-receiving slots are param_names minus the leading __self.
  if !raw_abi
    kwargs_slot_names = []
    i = 0
    while i < param_names.size()
      if i > 0
        kwargs_slot_names.push(param_names[i])
      i += 1
    emit_kwargs_prologue(child_ctx, new_fn, params, kwargs_slot_names)

  # Mirror the interpreter's parameter order: default, ivar store, unbox.
  i = 0
  while i < params.size()
    p = params[i]
    pname = param_runtime_name(p)
    pt = child_var_types[pname]
    input = defaulted_param_input(child_ctx, new_fn, p)
    if p.ivar_assign == true
      lower_ivar_set_expr(child_ctx, "@" + p.name, typed_value(:i64, input))
    if new_fn[:with_elements] != nil && new_fn[:with_elements][pname] == true
      bind_with_element_param(child_ctx, pname, input, raw_abi)
    elsif is_raw_int_storage_type(pt)
      if raw_abi && is_machine_int64_type(pt)
        child_ctx[:bindings][pname] = llvm_param_reg(pname)
      elsif pt in (:i64 :u64 :i128 :u128)
        raw = next_temp(new_fn)
        emit_machine_call_return(new_fn, pt, ["i64"], [input], machine_unbox_fn(pt), raw)
        child_ctx[:bindings][pname] = raw
      else
        child_ctx[:bindings][pname] = nanunbox_int_emit(new_fn, input)
    elsif p.default != nil
      child_ctx[:bindings][pname] = input
    i += 1

  # Pre-scan body for parameter reassignment (computed above)
  pi = 0
  while pi < reassigned.size()
    pname = reassigned[pi]
    slot_type = "i64"
    if is_raw_int_storage_type(child_var_types[pname])
      slot_type = machine_slot_type(child_var_types[pname])
    elsif captured_float_param?(child_var_types[pname])
      # As for functions: a reassigned typed float param lives in a raw float slot.
      slot_type = float_slot_type(child_var_types[pname])
    ptr = ensure_var_slot(new_fn, pname, slot_type)
    if captured_float_param?(child_var_types[pname])
      store_captured_float_param(child_ctx, new_fn, pname, ptr, child_var_types[pname])
    elsif child_ctx[:bindings][pname] != nil
      if is_raw_int_storage_type(child_var_types[pname])
        raw = ensure_raw_machine_int(new_fn, typed_value(raw_machine_value_type(child_var_types[pname]), child_ctx[:bindings][pname]), child_var_types[pname], child_var_types[pname])
        emit_machine_store(new_fn, child_var_types[pname], ptr, raw)
      else
        emit_wire_store_i64(new_fn, ptr, child_ctx[:bindings][pname])
    else
      if is_raw_int_storage_type(child_var_types[pname])
        raw = ensure_raw_machine_int(new_fn, typed_value(:i64, llvm_param_reg(pname)), child_var_types[pname], child_var_types[pname])
        emit_machine_store(new_fn, child_var_types[pname], ptr, raw)
      else
        emit_wire_store_i64(new_fn, ptr, llvm_param_reg(pname))
    # As in lower_method_def: the slot supersedes the entry binding, which
    # materialize_bindings would otherwise store back over a compound write.
    child_ctx[:bindings][pname] = nil
    pi += 1

  captured_params = find_captured_method_params(body, param_names, yield_block_name)
  pi = 0
  while pi < captured_params.size()
    pname = captured_params[pi]
    if new_fn[:var_slots][pname] == nil
      slot_type = "i64"
      if is_raw_int_storage_type(child_var_types[pname])
        slot_type = machine_slot_type(child_var_types[pname])
      elsif captured_float_param?(child_var_types[pname])
        slot_type = float_slot_type(child_var_types[pname])
      ptr = ensure_var_slot(new_fn, pname, slot_type)
      if captured_float_param?(child_var_types[pname])
        store_captured_float_param(child_ctx, new_fn, pname, ptr, child_var_types[pname])
      elsif child_ctx[:bindings][pname] != nil
        if is_raw_int_storage_type(child_var_types[pname])
          raw = ensure_raw_machine_int(new_fn, typed_value(raw_machine_value_type(child_var_types[pname]), child_ctx[:bindings][pname]), child_var_types[pname], child_var_types[pname])
          emit_machine_store(new_fn, child_var_types[pname], ptr, raw)
        else
          emit_wire_store_i64(new_fn, ptr, child_ctx[:bindings][pname])
      elsif is_raw_int_storage_type(child_var_types[pname])
        raw = ensure_raw_machine_int(new_fn, typed_value(:i64, llvm_param_reg(pname)), child_var_types[pname], child_var_types[pname])
        emit_machine_store(new_fn, child_var_types[pname], ptr, raw)
      else
        emit_wire_store_i64(new_fn, ptr, llvm_param_reg(pname))
      # As in lower_method_def: the slot supersedes the entry binding.
      child_ctx[:bindings][pname] = nil
    pi += 1

  # Lower body with implicit return for last expression
  if body != nil && body.size() > 0
    prev_stmts = child_ctx[:enclosing_stmts]
    prev_idx = child_ctx[:enclosing_stmt_idx]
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
      # A tail begin/rescue is a value expression, just as it is for top-level
      # functions. Treating it as a statement discarded the taken arm and
      # returned nil (and made no-raise handler elision appear to change the
      # result even though both paths were already wrong).
      if last_t in (:puts :print :while :method_def :fn_def :raise)
        lower_statement(child_ctx, last)
      elsif last_t == :return
        lower_statement(child_ctx, last)
      else
        result = lower_expression(child_ctx, last)
        result_reg = ensure_return_value(child_ctx, result, last)
        # All arms of a tail conditional can return. A second return after
        # the branch would hide the live result store from dead-store analysis.
        if !block_terminated(new_fn)
          if new_fn[:exit_label] != nil && new_fn[:result_slot] != nil
            emit_recycles_above_depth(new_fn, 0)
            emit_wire_store_i64(new_fn, new_fn[:result_slot], result_reg)
            emit_wire_br(new_fn, new_fn[:exit_label], nil, nil)
          else
            emit_wire_ret_i64(new_fn, nil, result_reg)
    child_ctx[:enclosing_stmts] = prev_stmts
    child_ctx[:enclosing_stmt_idx] = prev_idx

  if needs_block_return
    if !block_terminated(new_fn)
      emit_recycles_above_depth(new_fn, 0)
      emit_wire_store_i64(new_fn, new_fn[:result_slot], w_nil.to_s())
      emit_wire_br(new_fn, new_fn[:exit_label], nil, nil)

    start_block(new_fn, catch_label)
    caught = next_temp(new_fn)
    emit_wire_call_direct_i64_ptr1(new_fn, block_return_buf, "w_block_return_value", caught)
    emit_wire_store_i64(new_fn, new_fn[:result_slot], caught)
    emit_wire_br(new_fn, new_fn[:exit_label], nil, nil)

    start_block(new_fn, new_fn[:exit_label])
    emit_wire_call_direct_void_ptr1(new_fn, block_return_buf, "w_block_return_pop")
    final_reg = next_temp(new_fn)
    emit_wire_load_i64(new_fn, new_fn[:result_slot], final_reg)
    emit_wire_ret_i64(new_fn, 0, final_reg)

  lowering_infer_maps[:typed_def] = saved_typed_def
  lowering_infer_maps[:current_class_confirmed_ta_ivars] = saved_confirmed_ta_ivars
  finalize_function(new_fn)
  if raw_abi && wrapper_fn_name != nil && wrapper_fn_name != fn_name
    lower_static_method_boxed_wrapper(ctx, class_name, node, fn_name, wrapper_fn_name, child_var_types)
  # Specialized variants (override) are direct-call only; the registered
  # definition of a wide method also needs the argv entry its table slot
  # names (method_table_fn_name).
  if override == nil && method_needs_argv_entry?(node)
    lower_method_argv_entry(mod, class_name, node, method_dispatch_fn_name(class_name, node), definition_path)
  nil

# -- Class variables --

-> lower_cvar(ctx, node)
  wfn = ctx[:func]
  cvar_name = node.name
  class_name = ctx[:class_name]
  if class_name == nil
    raise compile_error_for_node(:E_LOWER_CVAR_OUTSIDE_CLASS, "class variable '" + cvar_name + "' used outside of a class", ctx[:source_path], node)
  # Strip @@ prefix for LLVM global name: @@all → all
  stripped = cvar_name.slice(2, cvar_name.size() - 2)
  cvar_key = class_name + "." + stripped
  ctx[:mod][:cvar_globals][cvar_key] = true
  temp = next_temp(wfn)
  emit_wire_load_cvar(wfn, cvar_key, temp)
  typed_value(:i64, temp)

-> lower_cvar_set(ctx, target, val_tv)
  wfn = ctx[:func]
  cvar_name = target.name
  val_reg = ensure_i64_value(wfn, val_tv)
  class_name = ctx[:class_name]
  if class_name == nil
    raise compile_error_for_node(:E_LOWER_CVAR_OUTSIDE_CLASS, "class variable '" + cvar_name + "' used outside of a class", ctx[:source_path], target)
  stripped = cvar_name.slice(2, cvar_name.size() - 2)
  cvar_key = class_name + "." + stripped
  ctx[:mod][:cvar_globals][cvar_key] = true
  emit_wire_store_cvar(wfn, cvar_key, val_reg)
  typed_value(:i64, val_reg)

# -- Instance variables --

-> lower_ivar(ctx, node)
  wfn = ctx[:func]
  ivar_name = node.name
  self_val = lower_var(ctx, Tungsten:AST:Var.new("__self"))
  self_reg = ensure_i64_value(wfn, self_val)

  # Try indexed access if class ivar offsets are known
  offset = nil
  if ctx[:class_name]
    class_node = ctx[:mod][:known_classes][ctx[:class_name]]
    if class_node && ast_ivar_offsets_get(class_node)
      offset = ast_ivar_offsets_get(class_node)[ivar_name]

  if offset != nil
    temp = next_temp(wfn)
    emit_wire_ivar_get_idx(wfn, offset, self_reg, temp)
    # Data-block typed reads: when the class declared the ivar as `int X`
    # (or any integer-like type) in its `- data` block, the polymorphic
    # ivar storage still holds a boxed Integer (w_int(...)) but we know
    # the dynamic type is always int. Unbox at the read site so callers
    # get a raw_int — letting `n <= @field` lower to a plain `icmp`
    # instead of a w_lte runtime call. The unbox is one shl/ashr pair;
    # the polymorphic compare is a function call, so this is a clear
    # win when the field is read inside a hot loop.
    field_type = ivar_data_block_type(ctx, ivar_name)
    if field_type != nil && field_type == :int
      raw = nanunbox_int_emit(wfn, temp)
      return typed_value(:raw_int, raw)
    # Array fields keep a boxed WArray handle in ivar storage, so preserving
    # the declared element representation changes only element access—not the
    # value ABI. This is safe for both `T elements[9]` after generic
    # specialization and concrete declarations such as `f64 values[2]`.
    if field_type in (:typed_array_f32 :typed_array_f64)
      return typed_value(field_type, temp)
    # Constructor and assignment analysis also records container types in
    # mod[:ivar_types]. Preserve that fact when an ivar is copied to a local:
    # `a = @elements; a[i]` must retain the same typed-array access path as
    # `@elements[i]`. Previously lower_ivar returned a generic WValue even when
    # the declared ivar was f64[], so the alias silently reintroduced boxed
    # arithmetic in fixed-size matrix kernels.
    class_ivars = ctx[:mod][:ivar_types][ctx[:class_name]]
    if class_ivars != nil
      declared_type = class_ivars[ivar_name]
      if declared_type != nil
        return typed_value(declared_type, temp)
    return typed_value(:i64, temp)

  # Fallback: string-based lookup
  str_id = module_string_constant(ctx[:mod], ivar_name)
  byte_len = utf8_byte_length(ivar_name) + 1
  temp_ptr = next_temp(wfn)
  temp = next_temp(wfn)
  emit_wire_ivar_get(wfn, byte_len, self_reg, str_id, temp, temp_ptr)
  typed_value(:i64, temp)

# Look up an ivar's declared type from the class's `- data` block, if any.
# Returns a normalized type symbol (:int, :i64, etc.) or nil. Used by the
# read-site to unbox at the boundary so downstream comparisons / arithmetic
# can specialize without going through w_lte / w_int / etc.
-> ivar_data_block_type(ctx, ivar_name)
  if ctx[:class_name] == nil
    return nil
  layouts = ctx[:mod][:view_layouts]
  if layouts == nil
    return nil
  class_layout = layouts[ctx[:class_name]]
  if class_layout == nil
    return nil
  # Strip the leading `@` to match the field name in the data block.
  field_name = ivar_name
  if field_name.starts_with?("@")
    field_name = field_name.slice(1, field_name.size() - 1)
  field = class_layout[field_name]
  if field == nil
    return nil
  ftype_str = field[:type]
  if ftype_str == nil
    return nil
  if ftype_str == "int"
    return :int
  array_etype = array_hint_element_type(ftype_str)
  if array_etype != nil
    return typed_array_etype_to_sym(array_etype)
  nil

-> lower_ivar_set_expr(ctx, ivar_name, val_tv)
  wfn = ctx[:func]
  self_val = lower_var(ctx, Tungsten:AST:Var.new("__self"))
  self_reg = ensure_i64_value(wfn, self_val)
  val_reg = ensure_i64_value(wfn, val_tv)

  offset = nil
  if ctx[:class_name]
    class_node = ctx[:mod][:known_classes][ctx[:class_name]]
    if class_node && ast_ivar_offsets_get(class_node)
      offset = ast_ivar_offsets_get(class_node)[ivar_name]

  if offset != nil
    temp = next_temp(wfn)
    emit_wire_ivar_set_idx(wfn, offset, self_reg, temp, val_reg)
    return typed_value(:i64, temp)

  # Fallback: string-based lookup
  str_id = module_string_constant(ctx[:mod], ivar_name)
  byte_len = utf8_byte_length(ivar_name) + 1
  temp_ptr = next_temp(wfn)
  temp = next_temp(wfn)
  emit_wire_ivar_set(wfn, byte_len, self_reg, str_id, temp, temp_ptr, val_reg)
  typed_value(:i64, temp)

# -- Go (goroutine spawn) --

-> lower_go(ctx, node)
  wfn = ctx[:func]

  # Flush pending bindings into real slots first — find_captures only sees
  # var_slots + fn_params, so a local still living in ctx[:bindings] would
  # be invisible to capture discovery and the body's reference would lower
  # as a bogus implicit-self method call. (Same as the Thread.new and
  # bare-lambda paths.)
  materialize_bindings(ctx)

  # Go bodies are zero-arg closures. Use an unused synthetic param to prevent
  # lower_block_closure's iterator shorthand from promoting free vars to params.
  # Must be a real Block node — lower_block_closure's is_ast_node? guard
  # silently returns nil for a plain {params:, body:} hash (slab-AST era).
  block = Tungsten:AST:Block.new(["__go_unused"], node.body)
  # Goroutines run after the spawning frame may have returned — escaping.
  closure_tv = lower_block_closure(ctx, block, nil, true)
  closure_reg = ensure_i64_value(wfn, closure_tv)

  temp = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [closure_reg], nil, nil, "w_goroutine_spawn", nil, nil, temp)
  typed_value(:i64, temp)

# -- Yield --

-> lower_yield(ctx, node)
  if ctx[:specialized_callback] != nil && ctx[:specialized_callback][:sites][node] == true
    return lower_callback_invocation(ctx, node, ctx[:specialized_callback])
  wfn = ctx[:func]
  args = node.args

  # Access the block as a function parameter (not a var slot). Explicit
  # `&block` and implicit `yield` share the same call-site closure.
  block_name = ctx[:yield_block_name]
  if block_name == nil
    block_name = "__block"
  block_reg = nil

  slot = wfn[:var_slots][block_name]
  if slot != nil
    block_reg = next_temp(wfn)
    emit_wire_load_i64(wfn, slot, block_reg)

  if block_reg == nil
    binding = ctx[:bindings][block_name]
    if binding != nil
      block_reg = binding

  if block_reg == nil
    i = 0
    while i < wfn[:params].size()
      if wfn[:params][i] == block_name
        block_reg = llvm_param_reg(block_name)
        break
      i += 1

  if block_reg == nil
    block_reg = llvm_param_reg(block_name)

  # Lower yield arguments
  arg_regs = []
  i = 0
  while i < args.size()
    val = lower_expression(ctx, args[i])
    arg_regs.push(ensure_i64_value(wfn, val))
    i += 1

  temp = next_temp(wfn)
  if arg_regs.size() == 0
    emit_wire_call_direct_i64(wfn, nil, [block_reg], nil, nil, "w_closure_call_0", nil, nil, temp)
  elsif arg_regs.size() == 1
    emit_wire_call_direct_i64(wfn, nil, [block_reg, arg_regs[0]], nil, nil, "w_closure_call_1", nil, nil, temp)
  elsif arg_regs.size() == 2
    emit_wire_call_direct_i64(wfn, nil, [block_reg, arg_regs[0], arg_regs[1]], nil, nil, "w_closure_call_2", nil, nil, temp)
  elsif arg_regs.size() == 3
    emit_wire_call_direct_i64(wfn, nil, [block_reg, arg_regs[0], arg_regs[1], arg_regs[2]], nil, nil, "w_closure_call_3", nil, nil, temp)
  elsif arg_regs.size() == 4
    emit_wire_call_direct_i64(wfn, nil, [block_reg, arg_regs[0], arg_regs[1], arg_regs[2], arg_regs[3]], nil, nil, "w_closure_call_4", nil, nil, temp)
  else
    # Fallback: use call_4 with first 4 args (best effort)
    emit_wire_call_direct_i64(wfn, nil, [block_reg, arg_regs[0], arg_regs[1], arg_regs[2], arg_regs[3]], nil, nil, "w_closure_call_4", nil, nil, temp)
  typed_value(:i64, temp)
