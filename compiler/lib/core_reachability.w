# Closed-world Core function reachability.
#
# PROTECT_THE_CORE gives the compiler a stable Core cohort and
# LOCK_THE_DOORS closes the complete method universe. For that combination we
# can emit only the Core functions reachable from the program delta, direct
# function references, and the literal dynamic sends in live bodies. The full
# Core graph remains on the module so a cold incremental-cache compile still
# stores the reusable 929-function cohort after emission.

-> core_reachability_add_function(name, functions_by_name, live, queue)
  if name == nil || live[name] == true
    return nil
  func = functions_by_name[name]
  if func != nil
    live[name] = true
    queue.push(func)
  nil

-> core_reachability_fast_helper_targets(sym)
  case sym
  when "__w_add_fast"
    ["w_add"]
  when "__w_sub_fast"
    ["w_sub"]
  when "__w_mul_fast"
    ["w_mul"]
  when "__w_div_fast"
    ["w_div"]
  when "__w_mod_fast"
    ["w_mod"]
  when "__w_bxor_fast"
    ["w_bit_xor"]
  when "__w_band_fast"
    ["w_bit_and"]
  when "__w_bor_fast"
    ["w_bit_or"]
  when "__w_shl_fast"
    ["w_bit_shl"]
  when "__w_shr_fast"
    ["w_bit_shr"]
  when "__w_int_fast"
    ["w_int"]
  when "__w_to_i64_fast"
    ["w_expect_i64"]
  when "__w_cast_i64_fast"
    ["w_cast_i64"]
  when "__w_case_int_key_fast"
    ["w_case_int_key"]
  when "__w_case_int_key_lit_fast"
    ["w_case_int_key_lit"]
  when "__w_num_to_f64_fast"
    ["w_num_to_f64"]
  when "__w_f64_to_int_fast"
    ["w_f64_bits_to_int"]
  when "__w_ta_bounds_check"
    ["w_typed_index_error"]
  when "__w_ta_bounds_check_boxed"
    ["w_typed_index_error_boxed"]
  when "__w_array_get_i64_fast", "__w_array_idx_i64_fast"
    ["w_array_get_i64", "w_array_idx_i64"]
  when "__w_array_set_i64_fast"
    ["w_array_set", "w_int"]
  when "__w_eq_fast", "__w_streq_fast", "__w_streq2_fast", "__w_eq0_big_fast"
    ["w_eq"]
  when "__w_neq_fast"
    ["w_neq"]
  when "__w_eq_lit_fast"
    ["w_eq_lit"]
  when "__w_neq_lit_fast"
    ["w_neq_lit"]
  when "__w_lt_fast", "__w_lt0_big_fast"
    ["w_lt"]
  when "__w_gt_fast", "__w_gt0_big_fast"
    ["w_gt"]
  when "__w_lte_fast", "__w_lte0_big_fast"
    ["w_lte"]
  when "__w_gte_fast", "__w_gte0_big_fast"
    ["w_gte"]
  when "__w_switch_canonical_fast"
    ["w_switch_canonical"]
  when "__w_string_idx_fast"
    ["w_string_idx_raw"]
  when "__w_string_byte_length_fast"
    ["w_string_byte_length"]
  when "__w_int_temp_release"
    ["w_int_temp_release"]
  when "__w_int_alias_seal"
    ["w_int_alias_seal"]
  when "__w_int_result_seal"
    ["w_int_result_seal"]
  when "__w_bigint_addsub_mut_fast"
    ["w_bigint_add_mut", "w_bigint_sub_mut"]
  when "__w_value_release_loop_fast"
    ["w_value_release_loop"]
  else
    nil

-> core_reachability_visit_symbol(sym, functions_by_name, exports_by_sym, live, queue)
  if sym == nil
    return nil
  core_reachability_add_function(sym, functions_by_name, live, queue)
  exp_target = exports_by_sym[sym]
  if exp_target != nil
    core_reachability_add_function(exp_target, functions_by_name, live, queue)
  slow_list = core_reachability_fast_helper_targets(sym)
  if slow_list != nil
    si = 0
    while si < slow_list.size()
      slow_sym = slow_list[si]
      core_reachability_add_function(slow_sym, functions_by_name, live, queue)
      slow_exp = exports_by_sym[slow_sym]
      if slow_exp != nil
        core_reachability_add_function(slow_exp, functions_by_name, live, queue)
      si += 1
  nil

-> core_reachability_inst_export_targets(inst)
  op = wire_kind(inst)
  case op
  when :string_i64
    ["w_string"]
  when :symbol_i64
    ["w_string", "w_str_to_sym"]
  when :free_value
    ["w_value_free"]
  when :recycle_object
    ["w_object_recycle"]
  when :puts_i64
    ["w_puts"]
  when :print_i64
    ["w_print"]
  when :closure_new
    ["w_closure_new_a"]
  when :call_num_to_f64
    ["w_num_to_f64"]
  when :call_loc_set_col
    ["__w_loc_set_col"]
  when :bigint_literal_i64
    ["w_bigint_literal_cached"]
  when :argv_init
    ["w_argv_init"]
  when :const_decimal
    ["w_decimal"]
  when :const_currency
    ["w_currency"]
  when :const_quantity
    ["w_quantity"]
  when :const_duration_ns
    ["w_duration_ns"]
  when :const_duration_months_ms
    ["w_duration_months_ms"]
  when :const_uuid
    ["w_uuid_from_hex"]
  when :const_date
    ["w_date"]
  when :const_ipv4
    ["w_ipv4"]
  when :const_ipv6
    ["w_ipv6_from_string"]
  when :const_rational
    ["w_rational"]
  when :const_char
    ["w_box_char"]
  when :const_color
    ["w_color"]
  when :register_unit
    ["w_string", "w_register_unit_wv"]
  when :slab_alloc_init
    ["w_ast_freeze_if_array", "w_node_alloc"]
  when :slab_node_get_idx
    ["w_node_field_load"]
  when :slab_node_set_idx
    ["w_node_field_store"]
  when :memo_init
    ["w_memo_init"]
  when :memo_call0_i64
    ["__w_memo_call0_i64"]
  when :memo_call1_i64
    ["__w_memo_call1_i64"]
  when :memo_call2_i64
    ["__w_memo_call2_i64"]
  when :class_new, :builtin_class_init
    ["w_string", "w_class_new_wv"]
  when :type_class_register
    ["w_type_class_register_wv"]
  when :node_kind_class_register
    ["w_node_kind_class_register_wv"]
  when :class_add_method
    ["w_string", "w_class_add_method_wv", "w_class_add_method_range_wv", "w_class_add_method_splat_wv"]
  when :class_add_static_method
    ["w_string", "w_class_add_static_method_wv", "w_class_add_static_method_range_wv", "w_class_add_static_method_splat_wv"]
  when :class_add_ivar
    ["w_string", "w_class_add_ivar_wv"]
  when :ivar_get
    ["w_string", "w_ivar_get_wv"]
  when :ivar_set
    ["w_string", "w_ivar_set_wv"]
  when :call_reuse_or_new_array
    ["w_array_reuse_or_new_empty"]
  when :call_reuse_or_new_hash
    ["w_hash_reuse_or_new"]
  when :call_reuse_or_new_typed
    ["w_array_reuse_or_new"]
  when :call_fused_out_reuse
    ["w_fused_out_reuse_or_new"]
  when :call_reuse_or_new_strbuf
    ["w_strbuf_reuse_or_new"]
  when :call_reuse_and_drain_or_new_hash
    ["w_hash_reuse_and_drain_or_new"]
  when :call_recycle_or_new_array
    ["w_array_recycle_or_new_empty"]
  when :call_recycle_or_new_hash
    ["w_hash_recycle_or_new"]
  when :call_recycle_or_new_typed
    ["w_array_recycle_or_new"]
  when :call_recycle_or_new_strbuf
    ["w_strbuf_recycle_or_new"]
  when :call_recycle_array
    ["w_array_recycle_public"]
  when :call_recycle_hash
    ["w_hash_recycle"]
  when :call_recycle_typed
    ["w_array_recycle"]
  when :call_recycle_strbuf
    ["w_strbuf_recycle"]
  when :cleanup_push_array
    ["w_cleanup_push", "w_array_recycle_public"]
  when :cleanup_push_hash
    ["w_cleanup_push", "w_hash_recycle"]
  when :cleanup_push_typed
    ["w_cleanup_push", "w_array_recycle"]
  when :cleanup_push_strbuf
    ["w_cleanup_push", "w_strbuf_recycle"]
  when :cleanup_pop
    ["w_cleanup_pop"]
  when :switch_i64
    ["w_switch_canonical"]
  when :view_load_byte, :view_load_bit
    ["w_int"]
  when :add_i48_guarded, :sub_i48_guarded, :mul_i48_guarded
    fb = wire_get(inst, :rt_fallback)
    fb != nil ? [fb] : nil
  when :call_method_i64
    out = ["w_method_call_cached", "w_method_call_cached_0", "w_method_call_cached_1", "w_method_call_cached_2", "w_method_call_cached_1_any", "w_method_call_cached_2_any", "w_method_call_cached_3_any"]
    if wire_get(inst, :construct_fn) != nil
      out.push(wire_get(inst, :construct_recycle) == true ? "w_object_recycle_or_new" : "w_object_new")
    if wire_get(inst, :sym_idx_get) == true
      out.push("w_fast_sym_get")
    if wire_get(inst, :sym_idx_set) == true
      out.push("w_fast_sym_set")
    fb = wire_get(inst, :fast_builtin)
    if fb != nil
      out.push("w_fast_" + fb.to_s())
    out
  else
    nil

-> core_reachability_root_method(registrations_by_name, name, call_arity, functions_by_name, live, queue)
  registrations = registrations_by_name[name]
  if registrations == nil
    return nil
  i = 0
  while i < registrations.size()
    registration = registrations[i]
    # Runtime dispatch first asks for a compatible arity, then deliberately
    # falls back to the name-only entry for nil padding and its historical
    # arity diagnostics. Without receiver-class facts every same-name Core
    # registration is therefore a possible target, even when its declared
    # arity differs from this call site.
    core_reachability_add_function(registration[:fn_name], functions_by_name, live, queue)
    i += 1
  nil

# What a pattern is sent when a text method is called with one
# (__ask_pattern in core/runtime/strings.w): a send that WIRE does not show.
# Methods that the pattern has under the same name need no entry, unless the
# compiler calls the runtime function directly.
core_pattern_answers = {
  "\[]" => "slice", "[]" => "slice", "include?" => "match?", "replace" => "gsub", "match?" => "=~",
  "w_string_index" => "index", "w_string_rindex" => "rindex", "w_string_count" => "count"
}

-> core_reachability_root_pattern_answer(registrations_by_name, sent, functions_by_name, live, queue)
  answer = core_pattern_answers[sent]
  return nil if answer == nil
  registrations = registrations_by_name[answer]
  return nil if registrations == nil
  registrations.each -> (registration)
    func = functions_by_name[registration[:fn_name]]
    if func != nil && func[:source_class] == "Regex"
      core_reachability_add_function(registration[:fn_name], functions_by_name, live, queue)
  nil

-> core_reachability_string_text_by_id(mod)
  by_id = {}
  i = 0
  while i < mod[:strings].size()
    entry = mod[:strings][i]
    by_id[entry[:id]] = entry[:text]
    i += 1
  by_id

-> core_reachability_collect_registrations(mod, core_names)
  text_by_id = core_reachability_string_text_by_id(mod)
  by_name = {}
  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    bi = 0
    while bi < func[:blocks].size()
      instructions = func[:blocks][bi][:instructions]
      ii = 0
      while ii < instructions.size()
        inst = instructions[ii]
        op = wire_kind(inst)
        if op in (:class_add_method :class_add_static_method)
          fn_name = wire_get(inst, :fn_name)
          if core_names[fn_name] == true
            name = text_by_id[wire_get(inst, :method_str_id)]
            if name == nil
              return {ok: false, reason: "method registration has no string text"}
            registrations = by_name[name]
            if registrations == nil
              registrations = []
              by_name[name] = registrations
            registrations.push({
              fn_name: fn_name,
              arity: wire_get(inst, :arity),
              min_arity: wire_get(inst, :min_arity),
              splat_index: wire_get(inst, :splat_index)
            })
        ii += 1
      bi += 1
    fi += 1
  {ok: true, by_name: by_name}

-> core_reachability_library_paths(mod)
  env("TUNGSTEN_LIBRARY_REACHABILITY") == "0" ? nil : mod[:library_reachability_paths]

-> core_reachability_library_function?(mod, func)
  if func[:is_toplevel] == true || func[:name] == "main"
    return false
  paths = core_reachability_library_paths(mod)
  paths != nil && paths[func[:source_path]] == true

-> core_reachability_unsafe_runtime_call?(name)
  name != nil && name.index("w_method_call") == 0

-> core_reachability_direct_target(inst)
  op = wire_kind(inst)
  if op == :call_direct_i64 || op == :call_direct_void
    return wire_get(inst, :name)
  if op == :load_i64 || op == :store_i64 || op == :br || op == :cond_br || op == :ret_i64 || op == :ret_void || op == :call_method_i64 || op == :string_i64 || op == :symbol_i64 || op == :call_loc_set_col || op == :load_global || op == :load_class || op == :icmp_i64 || op == :add_i64 || op == :sub_i64 || op == :truthy_inline || op == :nanbox_int || op == :nanunbox_int || op == :nanbox_bool || op == :phi_ssa || op == :scope_push || op == :scope_pop || op == :alloca_i64 || op == :free_value
    return nil
  if op in (:call_direct_i128 :call_direct_ptr :call_direct_i64_ptr1 :call_direct_void_ptr1 :fn_addr_i64)
    return wire_get(inst, :name)
  if op in (:closure_new :memo_call0_i64 :memo_call1_i64 :memo_call2_i64)
    return wire_get(inst, :fn_name)
  nil

# emit_artifact synthesizes stable BigInt source seams after ordinary function
# rendering. Those wrapper references are not represented by WIRE edges, so
# their source targets are explicit roots of the emission slice.
-> core_reachability_emitter_root?(func)
  method = func[:source_method]
  if func[:source_class] == nil && method in (
      "__bigint_and_raw" "__bigint_or_raw" "__bigint_xor_raw"
      "__bigint_and_mut_raw" "__bigint_or_mut_raw" "__bigint_xor_mut_raw"
      "__bigint_compare_raw" "__bigint_sub1_1_raw" "__bigint_sub1_2_raw"
      "__bigint_mul1_1_raw"
      "__bigint_sqr2_raw" "__bigint_sqr3_raw" "__bigint_sqr4_raw"
      "__bigint_sqr5_raw" "__bigint_sqr6_raw" "__bigint_sqr7_raw"
      "__bigint_sqr8_raw" "__bigint_sqr16_raw"
      "__bigint_mul2_raw" "__bigint_mul3_raw" "__bigint_mul4_raw"
      "__bigint_mul5_raw" "__bigint_mul6_raw" "__bigint_mul7_raw"
      "__bigint_mul8_raw" "__bigint_mul12_raw" "__bigint_mul15_raw"
      "__bigint_mul16_raw" "__bigint_mul17_raw" "__bigint_mul21_raw"
      "__bigint_mul24_raw"
      "__bigint_mul1_2_raw" "__bigint_mul1_3_raw" "__bigint_mul1_4_raw"
      "__bigint_mul1_5_raw" "__bigint_mul1_6_raw" "__bigint_mul1_7_raw"
      "__bigint_mul1_8_raw" "__bigint_mul1_16_raw" "__bigint_mul1_24_raw"
      "__bigint_mul1_32_raw" "__bigint_mul1_40_raw" "__bigint_mul1_48_raw"
      "__bigint_mul1_64_raw")
    return true
  if func[:source_class] == "BigInt" && method in ("+" "-" "*" "&" "|" "^" "/" "%" "<<" ">>" "isqrt" "+__ovl_BigInt" "-__ovl_BigInt" "*__ovl_BigInt" "&__ovl_BigInt" "|__ovl_BigInt" "^__ovl_BigInt" "/__ovl_BigInt" "%__ovl_BigInt" "<<__ovl_Int" ">>__ovl_Int")
    return true
  false

-> core_reachability_filter_registrations(mod, core_names, live, functions = nil)
  if functions == nil
    functions = mod[:functions]
  removed = 0
  restore = []
  fi = 0
  while fi < functions.size()
    func = functions[fi]
    bi = 0
    while bi < func[:blocks].size()
      block = func[:blocks][bi]
      old_instructions = block[:instructions]
      new_instructions = []
      block_changed = false
      ii = 0
      while ii < old_instructions.size()
        inst = old_instructions[ii]
        op = wire_kind(inst)
        target = nil
        if op in (:class_add_method :class_add_static_method)
          target = wire_get(inst, :fn_name)
        if target != nil && core_names[target] == true && live[target] != true
          removed += 1
          block_changed = true
        else
          new_instructions.push(inst)
        ii += 1
      if block_changed
        restore.push({block: block, instructions: old_instructions})
        block[:instructions] = new_instructions
      bi += 1
    fi += 1
  mod[:core_reachability_registration_restore] = restore
  removed

# Rebuild the name sets after content hashing has compacted the live slice.
# Function handles are shared with `all_functions`, so their current names are
# visible there too; unreachable frozen Core functions retain their cached
# names. This keeps registration filtering at its historical post-hash point
# while allowing earlier passes to operate on the smaller live closure.
-> core_reachability_filter_current_registrations(mod, all_functions, live_functions)
  prunable_names = {}
  live = {}
  i = 0
  while i < all_functions.size()
    func = all_functions[i]
    if incremental_core_cache_function?(func) || core_reachability_library_function?(mod, func)
      prunable_names[func[:name]] = true
    i += 1
  i = 0
  while i < live_functions.size()
    live[live_functions[i][:name]] = true
    i += 1
  core_reachability_filter_registrations(mod, prunable_names, live, all_functions)

-> core_reachability_restore_full_graph(mod)
  restore = mod[:core_reachability_registration_restore]
  if restore == nil
    return nil
  i = 0
  while i < restore.size()
    item = restore[i]
    item[:block][:instructions] = item[:instructions]
    i += 1
  mod[:core_reachability_registration_restore] = []
  nil

-> core_reachability_fallback(mod, reason)
  mod[:core_reachability_status] = :fallback
  mod[:core_reachability_reason] = reason
  mod[:core_reachability_emit_functions] = nil
  nil

-> core_reachability_prepare(mod, filter_registrations = true, pre_escape = false)
  mod[:core_reachability_registration_restore] = []
  if env("TUNGSTEN_CORE_REACHABILITY") == "0"
    mod[:core_reachability_status] = :disabled
    return nil
  if mod[:incremental_core_cache_key] == nil || mod[:protect_core] != true
    return core_reachability_fallback(mod, "PROTECT_THE_CORE! is absent")
  if mod[:method_tables_locked] != true && mod[:auto_closed_world_reachability] != true
    return core_reachability_fallback(mod, "LOCK_THE_DOORS! is absent")

  functions_by_name = {}
  exports_by_sym = {}
  core_names = {}
  library_names = {}
  prunable_names = {}
  core_total = 0
  library_total = 0
  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    functions_by_name[func[:name]] = func
    if func[:export_symbol] != nil
      exports_by_sym[func[:export_symbol]] = func[:name]
    if incremental_core_cache_function?(func)
      core_names[func[:name]] = true
      prunable_names[func[:name]] = true
      core_total += 1
    elsif core_reachability_library_function?(mod, func)
      library_names[func[:name]] = true
      prunable_names[func[:name]] = true
      library_total += 1
    fi += 1
  mod[:core_reachability_total] = core_total
  mod[:library_reachability_total] = library_total
  if core_total == 0
    return core_reachability_fallback(mod, "stable Core cohort is empty")

  registration_result = core_reachability_collect_registrations(mod, prunable_names)
  if registration_result[:ok] != true
    return core_reachability_fallback(mod, registration_result[:reason])
  registrations_by_name = registration_result[:by_name]

  live = {}
  queue = []
  keep_slice_exports = env("TUNGSTEN_RUNTIME_SLICE") == "1"
  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    is_non_core_export = func[:export_symbol] != nil && (core_names[func[:name]] != true || keep_slice_exports)
    if prunable_names[func[:name]] != true || core_reachability_emitter_root?(func) || func[:export_keep] == true || is_non_core_export
      core_reachability_add_function(func[:name], functions_by_name, live, queue)
    fi += 1

  export_syms = exports_by_sym.keys()
  if export_syms.size() > 0
    core_reachability_visit_symbol("w_preflight", functions_by_name, exports_by_sym, live, queue)
    core_reachability_visit_symbol("w_trace_tables", functions_by_name, exports_by_sym, live, queue)
    core_reachability_visit_symbol("w_slab_init_static", functions_by_name, exports_by_sym, live, queue)
    core_reachability_visit_symbol("w_scheduler_run", functions_by_name, exports_by_sym, live, queue)
    core_reachability_visit_symbol("w_method_tables_lock_safe", functions_by_name, exports_by_sym, live, queue)
    core_reachability_visit_symbol("w_memo_save", functions_by_name, exports_by_sym, live, queue)
    if pre_escape
      post_escape_syms = ["w_value_free", "w_object_recycle_or_new", "w_object_recycle", "w_array_reuse_or_new_empty", "w_array_reuse_or_new", "w_fused_out_reuse_or_new", "w_array_recycle_or_new_empty", "w_array_recycle_or_new", "w_array_recycle_public", "w_array_recycle", "w_hash_reuse_or_new", "w_hash_reuse_and_drain_or_new", "w_hash_recycle_or_new", "w_hash_recycle", "w_strbuf_reuse_or_new", "w_strbuf_recycle_or_new", "w_strbuf_recycle", "w_cleanup_push", "w_cleanup_pop", "w_int_temp_release", "w_int_alias_seal", "w_int_result_seal", "w_value_release_loop", "w_bigint_release_dead_distinct", "w_str_concat_free_lhs", "w_str_concat_free_rhs"]
      pesi = 0
      while pesi < post_escape_syms.size()
        core_reachability_visit_symbol(post_escape_syms[pesi], functions_by_name, exports_by_sym, live, queue)
        pesi += 1

  # Runtime helpers can re-enter source method tables even when a WIRE body
  # contains no explicit send. Keep those language hooks. `new` is unbounded
  # because erased-receiver construction can select any observed call arity.
  implicit_methods = [
    {name: "+", arity: 2}, {name: "-", arity: 2},
    {name: "*", arity: 2}, {name: "/", arity: 2},
    {name: "%", arity: 2}, {name: "**", arity: 2},
    {name: "&", arity: 2}, {name: "|", arity: 2},
    {name: "^", arity: 2}, {name: "<<", arity: 2},
    {name: ">>", arity: 2},
    {name: "-@", arity: 1}, {name: "+@", arity: 1},
    {name: "==", arity: 2}, {name: "!=", arity: 2},
    {name: "<", arity: 2}, {name: "<=", arity: 2},
    {name: ">", arity: 2}, {name: ">=", arity: 2},
    {name: "<=>", arity: 2}, {name: "to_s", arity: 1},
    {name: "[]", arity: 2}, {name: "[]=", arity: 3},
    {name: "method_missing", arity: nil},
    {name: "method_missing_set", arity: nil},
    {name: "new", arity: nil}
  ]
  i = 0
  while i < implicit_methods.size()
    item = implicit_methods[i]
    core_reachability_root_method(registrations_by_name, item[:name], item[:arity], functions_by_name, live, queue)
    i += 1

  # Extra C translation units can call the public runtime dispatch API with a
  # computed method name, an edge that WIRE cannot see. They cannot name
  # content-addressed internal helpers, so retaining every registered Core
  # method (and then its ordinary direct-call closure) is the conservative FFI
  # boundary while still allowing unregistered helper pruning.
  rooted_all_registrations = false
  c_includes = env("TUNGSTEN_C_INCLUDES")
  if c_includes != nil && c_includes != ""
    rooted_all_registrations = true
    method_names = registrations_by_name.keys()
    i = 0
    while i < method_names.size()
      core_reachability_root_method(registrations_by_name, method_names[i], nil, functions_by_name, live, queue)
      i += 1

  qi = 0
  while qi < queue.size()
    func = queue[qi]
    qi += 1
    if func[:reflective_method_access] == true
      return core_reachability_fallback(mod, "live reflective method access in " + func[:name])
    calls = func[:dynamic_method_calls]
    if calls == nil || type(calls) != "Array"
      return core_reachability_fallback(mod, "live function has no dynamic-send summary: " + func[:name])
    i = 0
    while i < calls.size()
      call = calls[i]
      core_reachability_root_method(registrations_by_name, call[:name], call[:arity], functions_by_name, live, queue)
      core_reachability_root_pattern_answer(registrations_by_name, call[:name], functions_by_name, live, queue)
      # Any failed type-class send can invoke one of these hooks.
      core_reachability_root_method(registrations_by_name, "method_missing", nil, functions_by_name, live, queue)
      core_reachability_root_method(registrations_by_name, "method_missing_set", nil, functions_by_name, live, queue)
      i += 1

    if func[:heap_slot_names] != nil && export_syms.size() > 0
      core_reachability_visit_symbol("w_closure_cell_new", functions_by_name, exports_by_sym, live, queue)
    if func[:embedded_ll] != nil && export_syms.size() > 0
      esi = 0
      while esi < export_syms.size()
        esym = export_syms[esi]
        if func[:embedded_ll].index("@" + esym) != nil
          core_reachability_visit_symbol(esym, functions_by_name, exports_by_sym, live, queue)
        esi += 1

    bi = 0
    while bi < func[:blocks].size()
      instructions = func[:blocks][bi][:instructions]
      ii = 0
      while ii < instructions.size()
        inst = instructions[ii]
        target = core_reachability_direct_target(inst)
        if core_reachability_unsafe_runtime_call?(target)
          if !rooted_all_registrations
            rooted_all_registrations = true
            method_names = registrations_by_name.keys()
            mi = 0
            while mi < method_names.size()
              core_reachability_root_method(registrations_by_name, method_names[mi], nil, functions_by_name, live, queue)
              mi += 1
          core_reachability_visit_symbol(target, functions_by_name, exports_by_sym, live, queue)
        else
          core_reachability_visit_symbol(target, functions_by_name, exports_by_sym, live, queue)
          core_reachability_root_pattern_answer(registrations_by_name, target, functions_by_name, live, queue) if target != nil
        if export_syms.size() > 0
          inst_targets = core_reachability_inst_export_targets(inst)
          if inst_targets != nil
            iti = 0
            while iti < inst_targets.size()
              core_reachability_visit_symbol(inst_targets[iti], functions_by_name, exports_by_sym, live, queue)
              iti += 1
        if wire_kind(inst) == :call_method_i64
          core_reachability_add_function(wire_get(inst, :devirt_fn), functions_by_name, live, queue)
          core_reachability_add_function(wire_get(inst, :construct_fn), functions_by_name, live, queue)
        ii += 1
      bi += 1

  emit_functions = []
  core_kept = 0
  library_kept = 0
  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    if live[func[:name]] == true
      emit_functions.push(func)
      if core_names[func[:name]] == true
        core_kept += 1
      elsif library_names[func[:name]] == true
        library_kept += 1
    fi += 1

  if filter_registrations
    core_reachability_filter_registrations(mod, prunable_names, live)
  mod[:core_reachability_emit_functions] = emit_functions
  mod[:core_reachability_kept] = core_kept
  mod[:core_reachability_pruned] = core_total - core_kept
  mod[:library_reachability_kept] = library_kept
  mod[:library_reachability_pruned] = library_total - library_kept
  mod[:core_reachability_status] = :active
  nil

-> core_reachability_emission_functions(mod)
  if mod[:core_reachability_status] == :active
    return mod[:core_reachability_emit_functions]
  nil

-> core_reachability_verbose_text(mod)
  status = mod[:core_reachability_status]
  if status == :active
    text = "  core reachability: " + mod[:core_reachability_kept].to_s() + "/" + mod[:core_reachability_total].to_s() + " kept (" + mod[:core_reachability_pruned].to_s() + " pruned)"
    if mod[:library_reachability_total] != nil && mod[:library_reachability_total] > 0
      text = text + "; library " + mod[:library_reachability_kept].to_s() + "/" + mod[:library_reachability_total].to_s() + " kept (" + mod[:library_reachability_pruned].to_s() + " pruned)"
    return text
  if status == :fallback
    return "  core reachability: fallback (" + mod[:core_reachability_reason] + ")"
  "  core reachability: disabled"
