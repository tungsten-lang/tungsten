# Dispatch shim — the AST-node-type dispatchers (lower_program,
# lower_statement, lower_expression) plus the binding/error helpers
# they share. Sits first in the worker dep chain because every other
# lowering module recurses through these dispatchers.
#
# All worker modules depend on this module; it imports NO worker
# modules. The case statements below name the per-node lowerers
# directly (lower_if, lower_var, ...); those identifiers resolve via
# Tungsten's flat top-level namespace once lowering.w's worker imports
# are merged.
#
# This file has no `use` directives: from `compiler/lib/lowering/`,
# `use wire` would resolve to `compiler/lib/lowering/wire.w` (not the
# real `compiler/lib/wire.w`). All names referenced by the dispatchers
# (`block_terminated`, `emit_instruction`, `typed_value`, `w_nil`, type
# predicates, lowerer functions) live in the flat top-level namespace
# once lowering.w's worker imports are merged.

# -- Program --

-> lower_program(ctx, statements)
  prepare_class_set_analysis(ctx, statements)
  prev_stmts = ctx[:enclosing_stmts]
  ctx[:enclosing_stmts] = statements
  # The loader flattens imported initializers into main. Keep the file of
  # the enclosing top-level statement for decisions inside its subexpressions.
  track_source = prev_stmts == nil && ctx[:func][:source_kind] == :entry && ctx[:mod][:elementwise_decisions] != nil
  library_cache_target = ctx[:incremental_library_cache_statements]
  library_cache_active = library_cache_target != nil && wvalue_bits(library_cache_target) == wvalue_bits(statements)
  i = 0
  while i < statements.size()
    if block_terminated(ctx[:func])
      if library_cache_active
        incremental_library_cache_maybe_finish(ctx, statements, i)
      ctx[:enclosing_stmts] = prev_stmts
      return nil
    ctx[:enclosing_stmt_idx] = i
    if track_source
      ctx[:optimization_source] = ast_get(statements[i], :source_path)
    if i + 1 < statements.size() && try_lower_bigint_modular_pair(ctx, statements[i], statements[i + 1])
      i += 2
    else
      lower_statement(ctx, statements[i])
      i += 1
    if library_cache_active
      incremental_library_cache_maybe_finish(ctx, statements, i)
  if library_cache_active
    incremental_library_cache_maybe_finish(ctx, statements, i)
  ctx[:enclosing_stmts] = prev_stmts

# -- Source positions of runtime calls --
#
# `a + b` lowers to a call into the runtime, which raises when the operands do
# not fit. Record the position of the node on every such call that has none, so
# an uncaught error can name the line (compiler/lib/call_sites.w). The
# innermost node is lowered, and so recorded, first.

# Runtime helpers that never raise. Later passes also match some of them by the
# absence of a position (compiler.w, emitter/artifact.w).
runtime_calls_without_site = {
  "w_int" => true, "__w_int_fast" => true, "w_i64" => true, "w_u64" => true, "w_float" => true, "w_box_char" => true,
  "w_bool" => true, "w_truthy" => true, "__w_truthy_fast" => true, "w_eq" => true, "w_neq" => true,
  "__w_eq_fast" => true, "__w_neq_fast" => true, "__w_string_byte_length_fast" => true, "__w_array_lit_store" => true,
  "w_node_kind_extern" => true, "w_is_node_extern" => true, "w_node_alloc" => true, "w_node_field_load" => true,
  "w_node_field_store" => true, "w_wire_kind_extern" => true, "w_is_wire_extern" => true, "w_wire_slot_load" => true,
  "w_puts" => true, "w_print" => true, "w_closure_new" => true, "__w_exit" => true
}

# Where the calls of a node about to be lowered will start, or nil when their
# positions are not wanted: release builds, and the functions of core itself.
-> call_site_mark(ctx)
  func = ctx[:func]
  wanted = func[:call_sites]
  # `main` runs the top-level code of core files as well as the program's.
  if wanted == nil || func[:call_sites_path] != ctx[:source_path]
    wanted = ctx[:mod][:release_mode] != true && !core_source_path?(ctx[:source_path])
    func[:call_sites] = wanted
    func[:call_sites_path] = ctx[:source_path]
  if !wanted
    return nil
  blocks = func[:blocks]
  n = blocks.size()
  (n << 32) | blocks[n - 1][:instructions].size()

# The top-level code of every file runs in `main`, whose source file is the
# entry program. Number of the other file a node is from, counted from 1 in
# call_site_files (wire.w), or 0. It is kept above the 16 bits of a call's
# column.
-> call_site_file(ctx, node)
  func = ctx[:func]
  mod = ctx[:mod]
  fid = ccall_nobox("w_unbox_location_file_id_extern", node.loc)
  return 0 if fid == func[:call_sites_home] || func[:source_path] != mod[:source_path]
  ids = mod[:call_site_file_ids]
  if ids == nil
    ids = {}
    mod[:call_site_file_ids] = ids
    # Not `clear`: stage 0 runs this too, and its Arrays have no such method.
    while call_site_files.size() > 0
      call_site_files.pop()
  id = ids[fid]
  return id if id != nil
  path = recorded_path(location_path(node.loc))
  if path == nil || path == func[:source_path]
    func[:call_sites_home] = fid
    return 0
  call_site_files.push(path)
  ids[fid] = call_site_files.size()
  call_site_files.size()

-> stamp_call_sites(ctx, node, mark)
  if mark == nil
    return nil
  return nil if node.loc == nil
  line = node.line
  file = call_site_file(ctx, node)
  col = node.col
  if col != nil && col > 65535
    col = 65535
  if file > 0
    col = (col == nil ? 0 : col) + (file << 16)
  blocks = ctx[:func][:blocks]
  first_block = (mark >> 32) - 1
  bi = blocks.size() - 1
  while bi >= first_block
    instrs = blocks[bi][:instructions]
    stop = bi == first_block ? (mark & 0xFFFFFFFF) : 0
    ii = instrs.size() - 1
    while ii >= stop
      inst = instrs[ii]
      if wire_kind(inst) in (:call_direct_i64 :call_direct_void)
        # Everything before a recorded call is part of an inner node.
        return nil if wire_get(inst, :src_line) != nil
        name = wire_get(inst, :name)
        if (name.starts_with?("w_") || name.starts_with?("__w_")) && runtime_calls_without_site[name] != true
          wire_set(inst, :src_line, line)
          wire_set(inst, :src_col, col)
      elsif file > 0 && wire_kind(inst) == :call_method_i64
        own = wire_get(inst, :src_col)
        wire_set(inst, :src_col, own + (file << 16)) if own != nil && own < 65536
      ii -= 1
    bi -= 1
  nil

# -- Statements --

-> lower_statement(ctx, node)
  kid = 0 ## i64
  if ccall_nobox("w_is_node_extern", node) == 1
    kid = ccall_nobox("w_node_kind_extern", node)
  elsif node != nil
    kid = ast_kind_id_slow(node)

  case kid
  when KIND_ASSIGN
    # Statement position (value discarded) — lower_assign_expr consumes the
    # marker, so nested assigns in the RHS see expression position.
    ctx[:assign_stmt_position] = true
    lower_assign_expr(ctx, node)
    return nil
  when KIND_IF
    materialize_bindings(ctx)
    return lower_if(ctx, node)
  when KIND_CALL
    if node.receiver == nil && node.name == "constant_alias"
      return nil
    lower_expression(ctx, node)
    return nil
  when KIND_RETURN, KIND_RETURN_NIL
    return lower_return(ctx, node)
  when KIND_COMPOUND_ASSIGN
    lower_expression(ctx, node)
    return nil
  when KIND_BINARY_OP
    lower_expression(ctx, node)
    return nil
  when KIND_WHILE
    materialize_bindings(ctx)
    return lower_while(ctx, node)
  when KIND_METHOD_DEF
    return lower_method_def(ctx, node)
  when KIND_PUTS
    return lower_puts(ctx, node, false)
  when KIND_PRINT
    return lower_print(ctx, node, false)
  when KIND_FN_DEF
    return lower_fn_def(ctx, node)
  # GPU kernel defs get emitted to a sibling .metal file (or embedded MSL
  # string constant) by a separate pass after lowering — here we just
  # skip them so the normal pipeline doesn't try to lower GPU primitives
  # as ordinary Tungsten expressions.
  when KIND_GPU_KERNEL_DEF
    record_gpu_kernel(ctx, node)
    return nil
  # @fastmath / @strictmath scoped math-mode override blocks.
  when SYNTH_KIND_FASTMATH_BLOCK
    return lower_mathmode_block(ctx, node, :fast)
  when SYNTH_KIND_STRICTMATH_BLOCK
    return lower_mathmode_block(ctx, node, :strict)
  # `Math.promote / trap / wrap` scoped integer-overflow-mode blocks.
  when SYNTH_KIND_OVERFLOW_BLOCK
    return lower_overflow_block(ctx, node)
  # Schedule and layout defs are picked up by the metal_emitter pass
  # alongside gpu_kernel_def. Skip here so the normal pipeline doesn't
  # try to lower the directive list as ordinary expressions.
  when KIND_SCHEDULE_DEF, KIND_LAYOUT_DEF
    record_gpu_schedule(ctx, node)
    return nil
  when KIND_CLASS_DEF, KIND_MODULE_DEF
    return lower_class_def(ctx, node)
  when KIND_TRAIT_DEF, KIND_TRAIT_INCLUDE
    return nil
  when KIND_NAMESPACE_DECL
    # `in Foo:Bar` directive — purely structural; the parser used it
    # to qualify class names at parse time. Nothing left to lower.
    return nil
  when KIND_IVARS_DECL
    # `- ivars` class-body block — declarative slab layout. Consumer
    # passes can read entries off the class_def body; the lowerer
    # itself has nothing to emit.
    return nil
  when KIND_CASE
    materialize_bindings(ctx)
    lower_case(ctx, node)
    return nil
  when KIND_CASE_VALUE
    materialize_bindings(ctx)
    lower_case_value(ctx, node, true)
    return nil
  when KIND_BEGIN
    materialize_bindings(ctx)
    return lower_begin(ctx, node)
  when KIND_RAISE
    return lower_raise(ctx, node)
  when KIND_BREAK
    return lower_break(ctx, node)
  when KIND_NEXT, KIND_NEXT_NIL
    return lower_next(ctx, node)
  when KIND_RECASE
    return lower_recase(ctx, node)
  when KIND_WITH, KIND_PARALLEL_WITH
    return lower_with(ctx, node)
  when KIND_YIELD
    lower_yield(ctx, node)
    return nil
  when KIND_PASSTHROUGH, KIND_TYPE_ASCRIPTION
    lower_expression(ctx, node)
    return nil
  when KIND_GO
    lower_go(ctx, node)
    return nil
  when KIND_MULTI_ASSIGN
    lower_multi_assign(ctx, node, false)
    return nil
  when KIND_ON_GUARD
    return lower_on_guard(ctx, node)
  when KIND_VIEW_DECL
    return nil
  when KIND_FIELD_DECL
    return nil
  else
    # Expression statement — evaluate and discard
    lower_expression(ctx, node)
    nil

# -- Expressions --
# Returns a typed_value {type:, value:}

-> lower_expression(ctx, node)
  kid = 0 ## i64
  if ccall_nobox("w_is_node_extern", node) == 1
    kid = ccall_nobox("w_node_kind_extern", node)
  elsif node != nil
    kid = ast_kind_id_slow(node)

  # Dispatched via integer KIND_* constants so lowering emits a single O(1)
  # LLVM `switch i64` jump table instead of w_node_kind_sym + linear w_eq chain.
  case kid

  when KIND_VAR
    return lower_var(ctx, node)
  when KIND_CALL
    mark = call_site_mark(ctx)
    value = lower_call(ctx, node)
    stamp_call_sites(ctx, node, mark)
    return value
  when KIND_SYMBOL
    return lower_symbol(ctx, node)
  when KIND_BINARY_OP
    mark = call_site_mark(ctx)
    value = lower_binary_op(ctx, node)
    stamp_call_sites(ctx, node, mark)
    return value
  when KIND_STRING
    return lower_string(ctx, node)
  when KIND_INT, KIND_INT_COMPACT, KIND_INT_DEC
    return lower_int(ctx, node)
  when KIND_NIL_LIT
    return typed_value(:i64, w_nil.to_s())
  when KIND_IVAR
    return lower_ivar(ctx, node)
  when KIND_AND
    materialize_bindings(ctx)
    return lower_short_circuit(ctx, node, :and)
  when KIND_HASH_LITERAL
    return lower_hash_literal(ctx, node)
  when KIND_BOOL
    return lower_bool(node)
  when KIND_OR
    materialize_bindings(ctx)
    return lower_short_circuit(ctx, node, :or)
  when KIND_ARRAY
    return lower_array(ctx, node)
  when KIND_CHAR
    return lower_char(ctx, node)
  when KIND_IN_TEST
    materialize_bindings(ctx)
    return lower_in_test(ctx, node)
  when KIND_NOT
    return lower_not(ctx, node)
  when KIND_CLASS_REF
    # ClassRef lowering: pass the ClassRef node DIRECTLY to lower_var.
    # lower_var only reads `node.name` and ClassRef shares the same
    # interned layout as Var, so the accessor returns the same value.
    return lower_var(ctx, node)
  when KIND_GVAR
    return lower_gvar(ctx, node)

  # Mid-frequency
  when KIND_CASE_VALUE
    materialize_bindings(ctx)
    return lower_case_value(ctx, node)
  when KIND_BLOCK
    materialize_bindings(ctx)
    # A bare lambda in expression position (assignment RHS, argument, tail
    # expression) can outlive this frame — capture slots must be heap cells.
    return lower_block_closure(ctx, node, nil, true)
  when KIND_UNARY_OP
    mark = call_site_mark(ctx)
    value = lower_unary_op(ctx, node)
    stamp_call_sites(ctx, node, mark)
    return value
  when KIND_MAP, KIND_CALC
    materialize_bindings(ctx)
    return lower_pipeline(ctx, node)
  when KIND_STRING_INTERP
    return lower_string_interp(ctx, node)
  when KIND_ASSIGN
    return lower_assign_expr(ctx, node)
  when KIND_COMPOUND_ASSIGN
    mark = call_site_mark(ctx)
    value = lower_compound_assign(ctx, node)
    stamp_call_sites(ctx, node, mark)
    return value
  when KIND_IF
    # if-expression (inline if). Arms that share a 64-bit machine-int type
    # (infer_type's :if arm) merge raw, like the operands of a raw binary op.
    materialize_bindings(ctx)
    if_type = infer_type(node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    if if_type in (:i64 :u64 :f64 :float :f32)
      return lower_if_expr(ctx, node, if_type)
    return lower_if_expr(ctx, node)
  when KIND_WITH, KIND_PARALLEL_WITH
    return lower_with(ctx, node, true)
  when KIND_CASE
    materialize_bindings(ctx)
    return lower_case(ctx, node)
  when KIND_PASSTHROUGH
    lower_statement(ctx, node.expression)
    return lower_expression(ctx, node.value)
  when KIND_TYPE_ASCRIPTION
    if fold_type_hint?(node.type_hint)
      return lower_fold_ascription(ctx, node)
    hint = normalize_type_symbol(node.type_hint)
    if is_machine_int_type(hint) && ast_kind(node.expression) == :if && node.expression.else_body != nil && node.expression.else_body.size() > 0
      materialize_bindings(ctx)
      return lower_if_expr(ctx, node.expression, hint)
    if is_machine_int_type(hint)
      raw = lower_machine_int_expression(ctx, node.expression, hint)
      return typed_value(raw_machine_value_type(hint), raw)
    # `## i32`, `## u8`, ... convert like their assignment form `x = e ## i32`
    # (a 64-bit machine value, not narrowed; a float truncated toward zero)
    # instead of passing a float through unchanged.
    if is_small_int_type(hint) && hint != :char
      raw = lower_machine_int_expression(ctx, node.expression, hint)
      return typed_value(raw_machine_value_type(hint), raw)
    array_etype = array_hint_element_type(node.type_hint)
    if array_etype == "f64" || array_etype == "f32"
      if ast_kind(node.expression) == :array
        return lower_float_typed_array_literal(ctx, node.expression, array_etype)
      value = lower_expression(ctx, node.expression)
      target_type = typed_array_etype_to_sym(array_etype)
      if value[:type] == target_type
        return value
      source = ensure_i64_value(ctx[:func], value)
      converted = next_temp(ctx[:func])
      helper = array_etype == "f32" ? "w_array_to_f32" : "w_array_to_f64"
      emit_wire_call_direct_i64(ctx[:func], nil, [source], nil, nil, helper, nil, nil, converted)
      return typed_value(target_type, converted)
    value = lower_expression(ctx, node.expression)
    if node.type_hint == "w64" || node.type_hint in ("big" "bigint" "bignum")
      return typed_value(:i64, ensure_i64_value(ctx[:func], value))
    if is_machine_float_type(hint)
      if hint in (:f32 :raw_f32)
        return typed_value(:raw_f32, ensure_raw_f32(ctx[:func], value))
      return typed_value(:raw_f64, ensure_raw_f64(ctx[:func], value))
    return value
  # @fastmath / @strictmath blocks in expression position (e.g. a method whose
  # entire body is the block, or the block as an if/case arm) — return the
  # block body's value. Mirrors the statement dispatch in lower_statement.
  when SYNTH_KIND_FASTMATH_BLOCK
    return lower_mathmode_block(ctx, node, :fast)
  when SYNTH_KIND_STRICTMATH_BLOCK
    return lower_mathmode_block(ctx, node, :strict)
  when SYNTH_KIND_OVERFLOW_BLOCK
    return lower_overflow_block(ctx, node)
  # `recase` as an arm-body tail (lower_body_value lowers the last stmt via
  # lower_expression). It terminates the block with a branch; the typed_value
  # return is a formality the caller discards.
  when KIND_RECASE
    return lower_recase(ctx, node)
  when KIND_WVALUE
    return lower_wvalue(ctx, node)
  when KIND_PUTS
    return lower_puts(ctx, node)
  when KIND_PRINT
    return lower_print(ctx, node)
  when KIND_CVAR
    return lower_cvar(ctx, node)
  when KIND_YIELD
    return lower_yield(ctx, node)
  when KIND_REGEX
    return lower_regex(ctx, node)
  when KIND_REGEX_CAPTURE
    return lower_regex_capture(ctx, node)
  when KIND_TYPED_ARRAY_NEW, KIND_TYPED_ARRAY
    return lower_typed_array_new(ctx, node)
  when KIND_RANGE
    materialize_bindings(ctx)
    return lower_range(ctx, node)
  when KIND_FLOAT
    return lower_float(ctx, node)
  when KIND_DECIMAL
    return lower_decimal(ctx, node)
  when KIND_CURRENCY
    return lower_currency(ctx, node)
  when KIND_QUANTITY
    return lower_quantity(ctx, node)
  when KIND_DURATION
    return lower_duration(ctx, node)
  when KIND_UUID
    return lower_uuid(ctx, node)

  # Deep-wired literal types
  when KIND_DATE
    return lower_date(ctx, node)
  when KIND_DATETIME
    return lower_datetime(ctx, node)
  when KIND_TIME
    return lower_time(ctx, node)
  when KIND_IP4
    return lower_ipv4(ctx, node)
  when KIND_CIDR4
    return lower_cidr4(ctx, node)
  when KIND_IP6
    return lower_ipv6(ctx, node)
  when KIND_CIDR6
    return lower_cidr6(ctx, node)
  when KIND_RATIONAL
    return lower_rational(ctx, node)
  when KIND_CODEPOINT
    return lower_codepoint(ctx, node)
  when KIND_COLOR
    return lower_color(ctx, node)

  # CIDR pattern match: case ip when 10.0.0.0/8
  when KIND_CIDR_MATCH
    return lower_cidr_match(ctx, node)
  when KIND_REGEX_MATCH
    return lower_regex_match(ctx, node)
  when KIND_PARG
    # `@N` positional ref. `:index` is an inline(32) integer (the digit
    # N); bind it to `__argN` — the param name that the .each rewrites
    # and the /N-arity method synthesizer (`__arg1`, …) both produce.
    name = "__arg" + node.index.to_s()
    return lower_var(ctx, Tungsten:AST:Var.new(name))

  when KIND_WORD_ARRAY     # `%w[a b c]` → Array of String literals
    return lower_word_or_symbol_array(ctx, node.words)
  when KIND_SYMBOL_ARRAY   # `%i[a b c]` → Array of Symbol literals
    return lower_symbol_array(ctx, node.symbols)
  when KIND_BYTE_ARRAY     # `« 68 65 6c 6c 6f »` → ByteArray (WArray<u8>)
    return lower_byte_array(ctx, node)

  # Shallow-wired literal types (return nil at runtime)
  when KIND_MONTH, KIND_KEY, KIND_MAP_OP, KIND_LAMBDA_ARITY, KIND_SUPERSCRIPT, KIND_ENCODED
    return unsupported_node(ctx, node)

  when KIND_VIEW_ACCESS
    return lower_view_access(ctx, node)
  when KIND_VIEW_FIELD
    return lower_view_field(ctx, node)
  when KIND_VIEW_FIELD_VAR
    return lower_view_field_var(ctx, node)
  when KIND_VIEW_BASE
    return lower_view_base(ctx)
  when KIND_VIEW_VALUE
    return lower_view_value(ctx)
  when KIND_MULTI_ASSIGN
    return lower_multi_assign(ctx, node)
  when KIND_SAFE_NAV
    materialize_bindings(ctx)
    return lower_safe_nav(ctx, node)
  when KIND_RESCUE_EXPR
    materialize_bindings(ctx)
    return lower_rescue_expr(ctx, node)
  when KIND_BEGIN
    # begin/rescue in value position produces the taken arm's last
    # expression (round-3 bug 2 fix, 2026-07-22).
    materialize_bindings(ctx)
    return lower_begin(ctx, node, true)

  when KIND_GO
    return lower_go(ctx, node)
  when KIND_MAGIC_CONSTANT
    return lower_magic_constant(ctx, node)
  when KIND_SELF_REF
    return lower_var(ctx, Tungsten:AST:Var.new("__self"))
  when KIND_SUPER
    return lower_super(ctx, node)
  else
    # Unsupported node
    unsupported_node(ctx, node)

# -- Binding materialization --

# The parameters of a block lowered inline are variables of their own. Set the
# enclosing function's slot, type and binding for each name aside while the
# block runs, so that neither overwrites the other, and return what
# restore_block_params needs to put them back.
-> shadow_block_params(ctx, names)
  wfn = ctx[:func]
  # Outer bindings must reach their own slots before the names change owner.
  materialize_bindings(ctx)
  saved = {names: names, slots: [], slot_types: [], types: [], bindings: [], outer: ctx[:block_param_names], unboxed: ctx[:unboxed_vars]}
  unboxed = ctx[:unboxed_vars]
  if unboxed != nil && unboxed.size() > 0
    kept = {}
    unboxed.keys().each -> (k)
      kept[k] = unboxed[k] unless names.include?(k)
    ctx[:unboxed_vars] = kept
  own = {}
  if saved[:outer] != nil
    saved[:outer].keys().each -> (k)
      own[k] = true
  i = 0
  while i < names.size()
    name = names[i]
    own[name] = true
    saved[:slots].push(wfn[:var_slots][name])
    saved[:slot_types].push(wfn[:var_slot_types][name])
    saved[:types].push(ctx[:var_types][name])
    saved[:bindings].push(ctx[:bindings][name])
    wfn[:var_slots].delete(name)
    wfn[:var_slot_types].delete(name)
    ctx[:var_types].delete(name)
    ctx[:bindings].delete(name)
    i += 1
  ctx[:block_param_names] = own
  saved

-> restore_block_params(ctx, saved)
  wfn = ctx[:func]
  names = saved[:names]
  i = 0
  while i < names.size()
    name = names[i]
    # The block's slot still needs its alloca: keep it under a private name.
    slot = wfn[:var_slots][name]
    if slot != nil
      key = "__block_param" + slot
      wfn[:var_slots][key] = slot
      wfn[:var_slot_types][key] = wfn[:var_slot_types][name]
    restore_name(wfn[:var_slots], name, saved[:slots][i])
    restore_name(wfn[:var_slot_types], name, saved[:slot_types][i])
    restore_name(ctx[:var_types], name, saved[:types][i])
    restore_name(ctx[:bindings], name, saved[:bindings][i])
    i += 1
  ctx[:block_param_names] = saved[:outer]
  ctx[:unboxed_vars] = saved[:unboxed]

-> restore_name(table, name, value)
  if value == nil
    table.delete(name)
  else
    table[name] = value

# A top-level assignment is also stored to a global, so that functions can read
# it. A block parameter is not a top-level variable even when its block runs there.
-> stores_top_level?(ctx, name)
  if ctx[:func][:name] != "main"
    return false
  own = ctx[:block_param_names]
  own == nil || own[name] != true

-> materialize_bindings(ctx)
  wfn = ctx[:func]
  terminated = block_terminated(wfn)
  bindings = ctx[:bindings]
  names = bindings.keys()
  preserved = {}
  i = 0
  while i < names.size()
    name = names[i]
    reg = bindings[name]
    if reg != nil
      # A pristine machine-int parameter (a raw-int param with no var_slot — so
      # never reassigned, since find_reassigned_params slots reassigned params at
      # entry) is bound by the prologue to its i48 untag, emitted in the ENTRY
      # block. That value dominates every block, so it survives branches without
      # materialization. Materializing it into a var_slot is unsafe: the promotion
      # pass strips the slot's alloca, leaving this store and the later load
      # dangling — which surfaced as `use of undefined value %vN` when such a
      # param was passed as an inline-asm builtin operand after a branch/loop.
      # Preserve the dominating binding instead. (Narrowed to raw-int params to
      # leave object/default-param materialization behavior unchanged.)
      if is_raw_int_storage_type(ctx[:var_types][name]) && wfn[:params].include?(name) && wfn[:var_slots][name] == nil
        preserved[name] = reg
      else
        materialize_binding(ctx, name, reg, terminated)
    i += 1
  ctx[:bindings] = preserved

# Give one variable its slot and store the register it is bound to there.
-> materialize_binding(ctx, name, reg, terminated)
  wfn = ctx[:func]
  type = ctx[:var_types][name]
  slot_type = "i64"
  if is_raw_int_storage_type(type)
    slot_type = machine_slot_type(type)
  elsif is_machine_float_type(type)
    slot_type = float_slot_type(type)
  ptr = ensure_var_slot(wfn, name, slot_type)
  if terminated
    return nil
  if is_raw_int_storage_type(type)
    # Binding may already be raw (from ## i64 param unboxing) — store directly
    emit_machine_store(wfn, type, ptr, reg)
  elsif is_machine_float_type(type)
    emit_float_store(wfn, type, ptr, reg)
  else
    emit_wire_store_i64(wfn, ptr, reg)

# Store the variables bound since `before`, a copy of the bindings, was taken.
# A while loop calls this wherever control leaves its condition or its body: a
# register made there does not reach the code behind the loop, or the next
# turn. mem2reg removes the store when nothing reads the variable there.
-> materialize_bindings_since(ctx, before)
  bindings = ctx[:bindings]
  names = bindings.keys()
  i = 0
  while i < names.size()
    name = names[i]
    reg = bindings[name]
    if reg != nil && reg != before[name]
      materialize_binding(ctx, name, reg, false)
      bindings[name] = nil
    i += 1
  nil

# -- Fallback for unsupported AST nodes --

-> unsupported_node(ctx, node)
  kind = "unknown"
  if node != nil && ast_kind(node) != nil
    kind = ast_kind(node).to_s()
  # Return nil as the value but emit a comment
  typed_value(:i64, w_nil.to_s())

# -- Top-level constant globals --
#
# A top-level binding with one `## i64` assignment from a literal int is
# emitted as an LLVM `constant` initializer with that value. Skip the
# runtime store_global so we don't write to a `constant` (illegal IR).

-> emit_store_global_unless_const(wfn, ctx, name, value_reg, value_type = nil)
  cv = ctx[:mod][:top_level_const_values]
  if cv != nil && cv[name] != nil
    return
  # Global demotion (collect_extern_var_refs): a top-level var never
  # referenced from a nested scope needs no @global mirror — main reads it
  # through its slot/binding. Skipping the store un-pins the value from
  # ownership analysis (a :store_global marks it escaped), restoring frees
  # for top-level loop temps.
  #
  # $-sigil gvars are EXEMPT: they are the explicit global mechanism —
  # written through lower_gvar_set from ANY scope and read via load_global
  # everywhere — so the "fn-body assignment shadows, main-only needs no
  # mirror" premise never holds for them (evr_walk records :var reads
  # only; a demoted $global made the spec DSL's $spec_depth read nil).
  evr = ctx[:mod][:extern_var_refs]
  if evr != nil && evr[name] != true && !name.starts_with?("$")
    return
  if value_type == nil
    value_type = "i64"
  emit_wire_store_global(wfn, name, value_type, value_reg)


# l1d_cache_bytes / l2_cache_bytes / cpus_per_l2 fold to literals in a native
# build: the binary runs where it was compiled, so the size is a compile-time
# constant and array sizes / loop trip counts derived from it are too. A cross
# build (TUNGSTEN_TARGET set) keeps the runtime sysctl call.
-> host_native_build?
  tgt = env("TUNGSTEN_TARGET")
  tgt == nil || tgt == ""

# Memoized per module: the fold must read the host exactly once per name so
# every use site (and stage 1 vs stage 2) sees the same literal.
-> host_cache_bytes(mod, name)
  if mod[:host_cache_consts] == nil
    mod[:host_cache_consts] = {}
  cached = mod[:host_cache_consts][name]
  return cached if cached != nil
  fast_v = ccall_nobox("w_host_cache_bytes_extern", name)
  if fast_v != nil && fast_v > 0
    mod[:host_cache_consts][name] = fast_v
    return fast_v
  cmd = "sysctl -n hw.perflevel0.l1dcachesize 2>/dev/null || sysctl -n hw.l1dcachesize 2>/dev/null || getconf LEVEL1_DCACHE_SIZE 2>/dev/null"
  fallback = 131072
  if name == "l2_cache_bytes"
    cmd = "sysctl -n hw.perflevel0.l2cachesize 2>/dev/null || sysctl -n hw.l2cachesize 2>/dev/null || getconf LEVEL2_CACHE_SIZE 2>/dev/null"
    fallback = 4194304
  if name == "cpus_per_l2"
    # cores sharing one L2: P-core cluster on Apple Silicon, else the third
    # field of hw.cacheconfig; on Linux the size of cpu0's L2 sharing list
    cmd = "sysctl -n hw.perflevel0.cpusperl2 2>/dev/null || sysctl -n hw.cacheconfig 2>/dev/null | awk '{print $3}' || (tr ',' '\\n' < /sys/devices/system/cpu/cpu0/cache/index2/shared_cpu_list 2>/dev/null | wc -l)"
    fallback = 1
  out = capture(cmd)
  v = 0
  v = out.strip().to_i if out != nil
  v = fallback if v <= 0
  mod[:host_cache_consts][name] = v
  v

# Tag the instruction just emitted (a typed-array subscript get/set/compound
# op or an array_load/store_u64) with the payload scope of a stable
# receiver (borrowed parameter, fresh local or a direct alias, see
# alias_scope_slots in definitions.w). No-op otherwise.
-> stamp_alias_scope(ctx, wfn, recv_node)
  slots = ctx[:alias_slots]
  if slots == nil || recv_node == nil || !is_ast_node?(recv_node) || ast_kind(recv_node) != :var
    return nil
  slot = slots[recv_node.name]
  if slot == nil
    return nil
  instrs = current_block(wfn)[:instructions]
  if instrs.size() == 0
    return nil
  wire_set(instrs[instrs.size() - 1], :ascope, slot)
  nil
