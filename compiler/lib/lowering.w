# Lowering — transforms AST nodes into WIRE IR.
#
# This file is the thin orchestrator of the lowering module: its `use`
# block below merges the compiler/lib/lowering/ workers (the order is
# the worker dependency chain — `make lowering-graph` prints it), and
# lower_ast drives them in order: module setup, the top-level
# registration walk, return-type inference, class initialization, then
# body lowering through lower_program (pass_registry.w). Worker roles
# are documented in each worker's header.

use runtime_types
use wire
use target
use naming
use error_formatter
use name_hints
use hashing
# Cross-tower dependencies the workers reference through the flat
# namespace: unit superscripts (ops.w's quantity desugar) live in the
# lexer's unit registry, the return-type fixed point calls
# infer_return_type, and core_cache.w's finalize step records its
# function renames and hashes through content_hash's rename_map_* /
# fn_hash_* tables. In the full compiler all three are loaded long before
# this file (dedup no-ops); declared here so `use lib/lowering`
# STANDALONE (compiler unit specs) is a complete program.
use ../../languages/tungsten/lexers/known_units
use return_inference
use content_hash
use builtin_arity
use array_params
use deprecation
use lowering/pass_registry
use lowering/signatures
use lowering/types
use lowering/fold
use lowering/program_index
use lowering/inference
use lowering/kept_blocks
use lowering/analysis
use lowering/class_sets
use lowering/no_raise
use lowering/core_abi
use lowering/core_cache
use lowering/library_cache
use lowering/entry_cache
use lowering/affected
use lowering/elision
use lowering/program
use lowering/monomorphize
use lowering/literals
use lowering/ops
use lowering/blocks
use lowering/lane_kernel
use lowering/loop_lanes
use lowering/reverse_loops
use lowering/float_params
use lowering/small_loops
use lowering/frozen_arrays
use lowering/range_indices
use lowering/control_flow
use lowering/poly_sum
use lowering/pipeline_fusion
use lowering/views
use lowering/undefined_names
use lowering/assign
use lowering/calls
use lowering/receiver_facts
use lowering/receiver_iteration
use lowering/receiver_arrays
use lowering/receiver_names
use lowering/receiver_values
use lowering/method_call
use lowering/definitions

# -- Main entry point --

# True iff `s` parses cleanly as a (possibly negative) decimal integer.
# Used by lower_var to decide whether a -D value is an int literal vs
# a string literal. We can't use s.to_i directly because Tungsten's
# .to_i is forgiving ("abc".to_i = 0) — we'd silently swallow typos.
-> build_define_is_int?(s)
  if s == nil
    return false
  n_s = s.size()
  if n_s == 0
    return false
  start = 0
  if s.slice(0, 1) == "-"
    start = 1
    if n_s == 1
      return false
  i = start
  while i < n_s
    c = s.slice(i, 1)
    if c < "0" || c > "9"
      return false
    i += 1
  true

# Emit a string literal for a -D define value. Mirrors lower_string but
# operates on a raw string (not an AST node) and writes into the
# current function builder.
-> lower_build_define_string(ctx, s)
  byte_len = utf8_byte_length(s)
  # SSO-5: strings ≤5 bytes encode as an i64 constant — no global needed.
  if byte_len <= 5
    v = (w_tag_stringsym + byte_len * 2) ## i64
    bytes = s.bytes()
    i = 0
    while i < byte_len
      v = (v + bytes[i] * (1 << (4 + 8 * i))) ## i64
      i += 1
    return typed_value(:i64, wvalue_literal_text(machine_i64_box(v)))
  str_id = module_string_constant(ctx[:mod], s)
  temp_ptr = next_temp(ctx[:func])
  temp = next_temp(ctx[:func])
  emit_wire_string_i64(ctx[:func], byte_len + 1, str_id, temp, temp_ptr)
  typed_value(:i64, temp)

-> parse_build_defines_env
  # Parse the TUNGSTEN_DEFINES env var, format "NAME1=VAL1;NAME2=VAL2".
  # Returns a hash mapping uppercase name → raw value string. Empty if
  # the env var is unset or malformed.
  defs = {}
  raw = env("TUNGSTEN_DEFINES")
  if raw == nil || raw == ""
    return defs
  pairs = raw.split(";")
  n_pairs = pairs.size()
  i = 0
  while i < n_pairs
    pair = pairs[i]
    eq = pair.index("=")
    if eq != nil && eq > 0
      key = pair.slice(0, eq).strip()
      val = pair.slice(eq + 1, pair.size() - eq - 1).strip()
      if key != ""
        defs[key] = val
    i += 1
  defs


# Create and seed the WIRE module: bignum source invariants, build
# defines, monomorphization registries, builtin-class tables, and the
# known_calls registry for bare C-runtime bridges.
-> init_lowering_module(source_path, fast_mode, math_mode, no_static_slab, build_defines, retained_wire_mark = 0)
  mod = wire_module(source_path, retained_wire_mark)
  # Root loading always injects native BigInt comparison and bitwise support.
  # Carry the invariants to emission so a loader/cache regression cannot
  # silently bind the runtime's weak C bootstrap implementations.
  mod[:require_bigint_compare_src] = true
  mod[:require_bigint_bitwise_src] = true
  mod[:require_bigint_bitwise_mut_src] = true
  mod[:fast_mode] = fast_mode
  mod[:math_mode] = math_mode
  # Must be set BEFORE body lowering: the slab-freeze emission below
  # reads it mid-lowering. compile() historically stamped it onto mod
  # only after lower_ast returned, so the flag never suppressed the
  # freeze — no-static-slab builds froze the intern table anyway and
  # their lazily-materialized literals paid heap-string minting.
  mod[:no_static_slab] = no_static_slab
  # Build-time defines come from two sources, in priority order:
  #   1. `build_defines` arg — populated from `-D NAME=VALUE` CLI flags
  #   2. TUNGSTEN_DEFINES env var — useful for shell scripts and tests
  # The arg wins if both are present.
  if build_defines != nil && build_defines.size() > 0
    mod[:build_defines] = build_defines
  else
    env_defs = parse_build_defines_env()
    if env_defs.size() > 0
      mod[:build_defines] = env_defs
  register_ast_constructor_return_types(mod)

  # Built-in runtime classes are available to top-level expressions; source
  # classes with the same name still take precedence.
  builtin_classes = builtin_runtime_classes
  mod[:builtin_class_order] = builtin_classes
  mod[:builtin_class_names] = {}
  mod[:used_builtin_classes] = {}
  mod[:uses_argv] = false

  # Monomorphization registries.
  # - class_method_asts[Class.method] → original method_def AST node
  #   (so specialize_method can clone it without re-parsing source).
  # - specialized_methods[Class.method.variant] → mangled fn name. Stub
  #   inserted before lowering body so recursive calls resolve via the cache.
  # - small_array_consts: list of {name, ebits, size, bytes} records for
  #   compile-time const array literals. Emitter writes each
  #   as a private LLVM global; lowering ptrtoint's them at the load site.
  mod[:class_method_asts] = {}
  mod[:kept_block_roots] = nil
  mod[:kept_blocks] = nil
  mod[:class_method_fn_names] = {}
  mod[:class_constructor_fn_names] = {}
  mod[:class_static_new] = {}
  mod[:specialized_methods] = {}
  mod[:small_array_consts] = []
  # The class-registration prepass expands traits/accessors/typed overloads
  # before body lowering needs the exact same transformed body. Keep that
  # work by AST-node identity so lower_class_def can reuse it instead of
  # rebuilding arrays and synthesized nodes a second time.
  mod[:prepared_class_bodies] = {}
  mod[:deprecation_warnings] = {}
  mod[:deprecated_classes] = {}
  mod[:deprecated_calls] = {}
  mod[:deprecation_flags] = {}
  # First-declaration superclass links, resolved exactly as class creation
  # resolves them.  Reopens intentionally cannot replace this structural
  # relationship.  Exact-ivar proofs use the completed map to exclude both
  # ends of every inheritance edge: a parent method can run on a child, and a
  # child can inherit a parent writer.
  mod[:class_super_names] = {}
  # Top-level user fns whose entire param list is `## i64:`-annotated.
  # Maps source-name → mangled fn name. Callers pass raw i64 args
  # directly (no nanbox at the call site, no nanunbox at fn entry,
  # no nanbox on return). Detected during lower_method_def.
  mod[:raw_callable_fns] = {}
  mod[:view_raw_classes] = {}
  lowering_infer_maps[:boxed_mode] = env("TUNGSTEN_INFER") == "boxed"
  lowering_infer_maps[:typed_fn_return_names] = {}
  lowering_infer_maps[:raw_view_classes] = mod[:view_raw_classes]
  lowering_infer_maps[:view_layouts] = mod[:view_layouts]
  n_builtin_classes = builtin_classes.size()
  builtin_class_names = mod[:builtin_class_names]
  bi = 0
  while bi < n_builtin_classes
    builtin_class_names[builtin_classes[bi]] = true
    bi += 1

  # Runtime intrinsic methods that consume their own trailing block. They are
  # implemented in C (not .w), so the def-walk that populates block_method_names
  # never records them; without this seed, method_takes_no_block? assumes they
  # take no block and mis-rewrites `sock.serve_http { }` into
  # `serve_http().each { }` — serve_http then gets 0 args and dies on its block.
  mod[:block_method_names]["serve_http"] = true

  # Register built-in runtime functions so they aren't rewritten to self.method()
  # inside class bodies. These map to __w_<name> in the C runtime.
  #
  # This table is now LOAD-BEARING for correctness, not just dispatch
  # hygiene: an unseeded bare call no longer falls back to a fabricated
  # `__w_<name>` symbol (which died at link time, or worse got DCE'd at
  # higher opt levels and never died) — lower_call raises
  # E_LOWER_UNKNOWN_FN instead. A new C-runtime bridge callable as a bare
  # fn MUST be seeded here. The 2026-08-08 whole-corpus sweep (compiler,
  # every spec, every bit) found exactly one unseeded bridge: argv.
  mod[:known_calls]["argv"] = "__w_argv"
  mod[:known_calls]["read_file"] = "__w_read_file"
  mod[:known_calls]["read_file_bytes"] = "__w_read_file_bytes"
  mod[:known_calls]["file?"] = "__w_file_exists"
  mod[:known_calls]["file_exists?"] = "__w_file_exists"
  mod[:known_calls]["file_directory?"] = "__w_file_directory"
  mod[:known_calls]["file_mtime_ns"] = "__w_file_mtime_ns"
  mod[:known_calls]["file_size"] = "__w_file_size"
  mod[:known_calls]["file_expand_path"] = "__w_file_expand_path"
  mod[:known_calls]["file_expand_path_base"] = "__w_file_expand_path_base"
  mod[:known_calls]["file_join"] = "__w_file_join"
  mod[:known_calls]["file_basename"] = "__w_file_basename"
  mod[:known_calls]["file_dirname"] = "__w_file_dirname"
  mod[:known_calls]["file_extname"] = "__w_file_extname"

  mod[:known_calls]["file_realpath"] = "__w_file_realpath"
  mod[:known_calls]["file_readlink"] = "__w_file_readlink"
  mod[:known_calls]["file_symlink"] = "__w_file_symlink"
  mod[:known_calls]["read_dir"] = "__w_file_read_dir"
  mod[:known_calls]["write_file"] = "__w_write_file"
  mod[:known_calls]["write_file_bytes"] = "__w_write_file"
  mod[:known_calls]["write_file_bytes_n"] = "__w_write_file_n"
  mod[:known_calls]["file_rm"] = "__w_file_rm"
  mod[:known_calls]["file_stat_data"] = "__w_file_stat_data"
  mod[:known_calls]["tempfile_create"] = "__w_tempfile_create"
  mod[:known_calls]["file_unlink"] = "__w_unlink"
  mod[:known_calls]["file_unlink_strict"] = "__w_file_unlink_strict"
  mod[:known_calls]["file_link"] = "__w_file_link"
  mod[:known_calls]["file_chmod"] = "__w_file_chmod"
  mod[:known_calls]["file_touch"] = "__w_file_touch"
  mod[:known_calls]["file_pwd"] = "__w_file_pwd"
  mod[:known_calls]["file_chdir"] = "__w_file_chdir"
  mod[:known_calls]["file_mkdir"] = "__w_file_mkdir"
  mod[:known_calls]["file_rmdir"] = "__w_file_rmdir"
  mod[:known_calls]["file_rename"] = "__w_rename"
  mod[:known_calls]["file_temp_for"] = "__w_temp_file_for"
  mod[:known_calls]["file_fsync"] = "__w_fsync_path"
  mod[:known_calls]["file_fsync_parent"] = "__w_fsync_parent"
  mod[:known_calls]["digest_bytes64"] = "__w_digest_bytes64"
  mod[:known_calls]["digest_file64"] = "__w_digest_file64"
  mod[:known_calls]["digest_string64"] = "__w_digest_string64"
  mod[:known_calls]["cache_read"] = "__w_cache_read"
  mod[:known_calls]["cache_write"] = "__w_cache_write"
  mod[:known_calls]["system"] = "__w_system"
  mod[:known_calls]["sleep"] = "__w_sleep"
  mod[:known_calls]["capture"] = "__w_capture"
  mod[:known_calls]["exit"] = "__w_exit"
  mod[:known_calls]["raise"] = "w_raise"
  mod[:known_calls]["type"] = "__w_type"
  mod[:known_calls]["wymix"] = "__w_wymix"  # inlined, never actually called
  mod[:known_calls]["clock"] = "__w_clock"
  mod[:known_calls]["cpu_count"] = "__w_cpu_count"
  mod[:known_calls]["l1d_cache_bytes"] = "__w_l1d_cache_bytes"
  mod[:known_calls]["l2_cache_bytes"] = "__w_l2_cache_bytes"
  mod[:known_calls]["cpus_per_l2"] = "__w_cpus_per_l2"
  mod[:known_calls]["clock_ms"] = "__w_clock_ms"
  mod[:known_calls]["env"] = "__w_env"
  mod[:known_calls]["runtime_identity"] = "__w_runtime_identity"
  mod[:known_calls]["print"] = "__w_print"
  mod[:known_calls]["flush"] = "w_flush"
  mod[:known_calls]["read_bytes"] = "w_read_bytes"
  mod[:known_calls]["gets"] = "w_read_line_stdin"
  mod[:known_calls]["freeze_slab"] = "w_slab_freeze_safe"
  mod[:known_calls]["no_more_interns"] = "w_slab_freeze_safe"
  mod[:known_calls]["the_internship_is_over"] = "w_slab_freeze_safe"
  mod[:known_calls]["freeze_the_slab"] = "w_slab_freeze_safe"

  # ccall target registry (populated by lower_call when ccall() is used)
  mod[:ccall_fns] = {}
  mod

# Registration walk over the top-level expressions: constant aliases,
# traits, fn/method defs (call keys, param counts, typed overloads,
# math-intrinsic aliases, memo tables), and class/module defs. Returns
# the list of methods whose return types still need inference.
-> register_top_level_defs(mod, expressions, source_path)
  # Flag top-level typed-overload sets so they get distinct symbols (must
  # run before the registration walk below reads function_name_for_def).
  mark_fn_overload_groups(expressions)
  # Reject true duplicate top-level defs (same final symbol) before the
  # content-hash topo-sort would infinite-loop on them.
  check_duplicate_fn_defs(expressions, source_path)
  # Collect methods and process class/module defs in a single walk.
  inferable_methods = []
  n_exprs = expressions.size()
  ei = 0
  while ei < n_exprs
    expr = expressions[ei]
    expr_kind = ast_kind(expr)
    expr_name = nil
    if expr_kind in (:call :trait_def :method_def :fn_def :class_def :module_def)
      expr_name = expr.name
    # `constant_alias "WC"` — the parser stamped the declaring file's `in`
    # namespace as a second string arg (parser.w), so registration needs no
    # file context. Collected in this prepass so aliases resolve in every
    # method body regardless of statement order; the statement itself stays
    # a no-op in lower_statement (pass_registry.w).
    if expr_kind == :call && expr.receiver == nil && expr_name == "constant_alias"
      ca_args = expr.args
      if ca_args != nil && ca_args.size() == 2
        ca0 = ca_args[0]
        ca1 = ca_args[1]
        if ast_kind(ca0) == :string && ast_kind(ca1) == :string
          mod[:constant_aliases][ca0.value] = ca1.value
    if expr_kind == :trait_def
      mod[:known_traits][expr_name] = expr
    if expr_kind in (:method_def :fn_def)
      expr_params = expr.params
      n_expr_params = expr_params.size()
      call_key = method_call_key_for_def(expr)
      if ast_get(expr, :deprecation) != nil
        mod[:deprecated_calls][call_key] = deprecation_warning(expr)
      fn_name = function_name_for_def(expr)
      param_count = n_expr_params
      analysis = method_lowering_analysis(expr)
      yield_blk_name = analysis[:yield_block_name]
      if yield_blk_name == "__block"
        param_count += 1
      # Record every method NAME that takes a block (declares `&` or yields).
      # The call-site block-passthrough rewrite consults this set: a trailing
      # block on a name that's NOT here iterates the call's result instead.
      if yield_blk_name != nil || explicit_block_param_name(expr_params) != nil
        mod[:block_method_names][expr_name] = true
      mod[:known_calls][call_key] = fn_name
      mod[:known_fn_param_counts][call_key] = param_count
      mod[:known_fn_defs][call_key] = expr
      splat_index = method_splat_index(expr)
      if splat_index >= 0
        mod[:known_fn_splat_info][call_key] = {
          splat_index: splat_index,
          param_count: n_expr_params,
          kw_count: method_trailing_kw_count(expr),
          block_param_index: method_block_param_index(expr)
        }
      # `use math/globals`: an untyped top-level fn that exactly delegates
      # to the same-named Math intrinsic registers as an alias, so call
      # sites can lower as the intrinsic itself — raw f64 operands reach
      # libm directly instead of boxing through the wrapper fn.
      if expr.param_types == nil && math_intrinsic_runtime_name(expr_name, n_expr_params) != nil
        if math_global_alias_def?(expr)
          if mod[:math_alias_fns] == nil
            mod[:math_alias_fns] = {}
          mod[:math_alias_fns][expr_name] = true
      if expr.param_types != nil
        arity_key = typed_overload_arity_key(expr_name, n_expr_params)
        overload_counts = mod[:known_typed_overload_counts]
        overload_count = overload_counts[arity_key]
        if overload_count == nil
          overload_count = 0
        overload_counts[arity_key] = overload_count + 1
        mod[:known_unique_typed_overload_keys][arity_key] = call_key
        mod[:known_unique_typed_overload_param_types][arity_key] = expr.param_types
      if expr.return_type != nil
        mod[:fn_return_types][call_key] = normalize_type_symbol(expr.return_type)
      else
        inferable_methods.push(expr)
      if expr_kind == :fn_def
        # Skip memoization for fns whose body contains a ccall to a
        # known-impure C function (Metal allocators, syscalls, etc.), or
        # whose typed signature uses unboxed float registers (the runtime
        # memo wrapper only speaks WValue i64).
        impure_ccall = fn_body_calls_impure_ccall?(expr.body)
        expr.calls_impure_ccall = impure_ccall
        has_float_abi = expr.param_types != nil && expr.return_type != nil && raw_float_signature_types?(expr.param_types, expr.return_type)
        if !impure_ccall && !has_float_abi
          mod[:known_pure_calls][call_key] = fn_name
          memo_tables = mod[:fn_memo_tables]
          if memo_tables[call_key] == nil
            memo_tables[call_key] = fn_name + ".memo"
    if expr_kind in (:class_def :module_def)
      if ast_get(expr, :deprecation) != nil
        warning = deprecation_warning(expr)
        mod[:deprecated_classes][expr_name] = warning
        if ast_get(expr, :explicit_use) == true
          warn_deprecated_once(mod[:deprecation_warnings], warning)
      # Skip generic templates from known_classes / builtin marking —
      # they're not real classes. The specialization pass synthesizes
      # concrete defs that go through this path normally.
      if expr_kind == :class_def && expr.type_params != nil
        if mod[:generic_class_templates] == nil
          mod[:generic_class_templates] = {}
        mod[:generic_class_templates][expr_name] = expr
      else
        mod[:known_classes][expr_name] = expr
        if expr.superclass != nil
          mark_builtin_class_used(mod, expr.superclass)
    ei += 1
  inferable_methods

# Infer return types over the condensed call graph. Callee SCCs are processed
# before callers, so an arbitrarily deep acyclic chain needs one pass instead
# of one whole-program sweep per edge. Recursive SCCs iterate only their own
# members and use explicit/base-case evidence to seed mutual recursion.
-> infer_return_types_fixed_point(mod, inferable_methods)
  plan = return_inference_sccs(inferable_methods)
  components = plan[:components]
  defs = plan[:definitions]
  fn_return_types = mod[:fn_return_types]
  n_components = components.size()
  ci = 0
  while ci < n_components
    component = components[ci]
    n_comp = component.size()
    scc_names = {}
    enriched_list = []
    im = 0
    while im < n_comp
      m = defs[component[im]]
      if m.name != nil
        scc_names[m.name] = true
      # Seed inference with declared param types (canonical spelling) and
      # `## i64`-style body hints. With an empty map, a typed fn whose tail
      # expression flows through hinted locals inferred nil — its callers
      # then fell off the native machine-int path, boxing every arithmetic
      # op that consumed the call result (w_int + w_add per index expression
      # in the flip-graph walkers).
      pmap = {}
      populate_definition_var_types(m, pmap, mod)
      pts2 = m.param_types
      m_params = m.params
      if pts2 != nil && m_params != nil
        n_pts2 = pts2.size()
        n_m_params = m_params.size()
        pi2 = 0
        while pi2 < n_pts2 && pi2 < n_m_params
          pmap[param_runtime_name(m_params[pi2])] = canonical_signature_type(pts2[pi2])
          pi2 += 1
      enriched_list.push(enrich_int_locals(m.body, pmap))
      im += 1
    iter = 0
    max_iter = n_comp + 2
    changed = true
    while changed && iter < max_iter
      changed = false
      im = 0
      while im < n_comp
        m = defs[component[im]]
        call_key = method_call_key_for_def(m)
        old_rt = fn_return_types[call_key]
        enriched = enriched_list[im]
        new_rt = infer_return_type(m, enriched, fn_return_types, lowering_infer_maps)
        if new_rt == nil
          new_rt = infer_return_type_evidence(m, enriched, fn_return_types, lowering_infer_maps, scc_names)
        if new_rt != nil && new_rt != old_rt
          fn_return_types[call_key] = normalize_type_symbol(new_rt)
          changed = true
        im += 1
      iter += 1
    # Strict verification pass: any SCC member seeded via deferred recursive
    # calls must now justify every return path without deferrals. Shrinking
    # monotonically drops unsound optimistic guesses (e.g. `x + rec(...)` where
    # `x` is untyped) and any sibling that depended on them.
    v_iter = 0
    v_changed = true
    while v_changed && v_iter < max_iter
      v_changed = false
      im = 0
      while im < n_comp
        m = defs[component[im]]
        call_key = method_call_key_for_def(m)
        cur_rt = fn_return_types[call_key]
        if cur_rt != nil
          enriched = enriched_list[im]
          strict_rt = infer_return_type(m, enriched, fn_return_types, lowering_infer_maps)
          if strict_rt == nil
            strict_rt = infer_return_type_evidence(m, enriched, fn_return_types, lowering_infer_maps, nil)
          if strict_rt == nil
            fn_return_types[call_key] = nil
            v_changed = true
          else
            norm_strict = normalize_type_symbol(strict_rt)
            if norm_strict != cur_rt
              fn_return_types[call_key] = norm_strict
              v_changed = true
        im += 1
      v_iter += 1
    ci += 1
  nil

# Emit startup init calls for the built-in runtime classes a program
# actually uses (mark_builtin_runtime_class_uses fills the used set).
-> emit_builtin_class_inits(main_fn, mod)
  bc_order = mod[:builtin_class_order]
  n_bc_order = bc_order.size()
  used_bc = mod[:used_builtin_classes]
  bci = 0
  while bci < n_bc_order
    bc_name = bc_order[bci]
    if used_bc[bc_name] == true
      bc_str_id = module_string_constant(mod, bc_name)
      bc_byte_len = utf8_byte_length(bc_name) + 1
      emit_wire_builtin_class_init(main_fn, bc_name, bc_byte_len, bc_str_id)
    bci += 1
  nil

# Initialize classes in stable dependency order. Autoload discovery order is
# demand-driven, so a thin program can contain `Int < Real` before Real's
# definition even though a wider program happens to load the same files in
# parent-first order. Build the class-only stream in passes: ready classes
# retain source order, children wait for their parent, and reopens retain
# their per-class order behind the first declaration.
-> order_class_exprs(mod, expressions)
  program_index = mod[:program_index]
  runtime_class_names = nil
  pending_class_exprs = nil
  if program_index != nil
    runtime_class_names = program_index[:runtime_class_names]
    pending_class_exprs = program_index[:runtime_class_exprs]
  else
    runtime_class_names = {}
    pending_class_exprs = []
    n_exprs = expressions.size()
    ci = 0
    while ci < n_exprs
      expr = expressions[ci]
      is_generic_template = ast_kind(expr) == :class_def && expr.type_params != nil
      if !is_generic_template && ast_kind(expr) in (:class_def :module_def)
        runtime_class_names[expr.name] = true
        pending_class_exprs.push(expr)
      ci += 1

  ordered_class_exprs = []
  ordered_class_names = {}
  known_classes = mod[:known_classes]
  while true
    n_pending = pending_class_exprs.size()
    if n_pending == 0
      break
    next_pending = []
    blocked_names = {}
    progressed = false
    ci = 0
    while ci < n_pending
      expr = pending_class_exprs[ci]
      cname = expr.name
      ready = blocked_names[cname] != true
      if ready && ordered_class_names[cname] == nil
        order_super = expr.superclass
        if order_super != nil && !order_super.include?(":") && known_classes[order_super] == nil
          ns_super = resolve_class_in_namespace(mod, cname, order_super)
          if ns_super != nil
            order_super = ns_super
        if order_super != nil && runtime_class_names[order_super] == true && ordered_class_names[order_super] == nil
          ready = false
          blocked_names[cname] = true
      if ready
        ordered_class_exprs.push(expr)
        ordered_class_names[cname] = true
        progressed = true
      else
        next_pending.push(expr)
      ci += 1
    if !progressed
      raise "cyclic class inheritance prevents runtime initialization"
    pending_class_exprs = next_pending
  ordered_class_exprs

# A class may be re-opened by multiple `class_def` / `+ ClassName` blocks
# across files. For each class we instantiate w_class_new ONCE on the
# first encounter; subsequent re-opens skip class creation and add their
# own methods, accessors, and ivars to the existing class via the
# register_class_method / load_class helpers. Last-defined method wins
# (backed by runtime-side replace-on-duplicate in w_class_add_method).
#
# First-declaration wins for structural fields (superclass, dispatch
# key). Re-opens can only add methods/accessors and append ivars.
# Each class_def processes its OWN body (`expr.body`), not the
# canonical one in mod[:known_classes] (which is the last-registered).
-> register_classes(main_fn, mod, ordered_class_exprs)
  processed_classes = {}
  known_classes = mod[:known_classes]
  fn_return_types = mod[:fn_return_types]
  memo_tables = mod[:fn_memo_tables]
  n_ordered = ordered_class_exprs.size()
  ci = 0
  while ci < n_ordered
    expr = ordered_class_exprs[ci]
    if ast_kind(expr) in (:class_def :module_def)
      cname = expr.name
      is_reopen = processed_classes[cname] != nil

      if !is_reopen
        # First encounter: create the class object.
        name_str_id = module_string_constant(mod, cname)
        name_byte_len = utf8_byte_length(cname) + 1
        cls_temp = next_temp(main_fn)
        # Resolve an unqualified superclass via the enclosing namespace
        # chain so cross-file inheritance links to the right class — e.g.
        # a `Tungsten:Bit:Commands` subclass written `< Command` finds
        # `Tungsten:Bit:Command`. Bare names that already name a class or
        # a runtime builtin (StandardError, …) pass through unchanged.
        super_name = expr.superclass
        if super_name != nil && !super_name.include?(":") && known_classes[super_name] == nil
          ns_super = resolve_class_in_namespace(mod, cname, super_name)
          if ns_super != nil
            super_name = ns_super
        if super_name != nil && known_classes[super_name] == nil && !mark_builtin_class_used(mod, super_name)
          raise_undefined_superclass(mod, main_fn, expr, super_name)
        mod[:class_super_names][cname] = super_name
        super_reg = nil
        if super_name != nil
          super_reg = next_temp(main_fn)
          emit_wire_load_class(main_fn, super_name, super_reg)
        emit_wire_class_new(main_fn, name_byte_len, name_str_id, super_reg, cls_temp)
        emit_wire_class_store(main_fn, cname, cls_temp)

        # Register type dispatch key if this class maps to a built-in type.
        # ByteArray/BoolArray/TypedArray are Array FACADES (same WArray
        # struct, same subtag 0x0A, distinguished only by ebits) — their
        # scaffold classes must NOT register, or they clobber the Array
        # class binding for every array in the program: dynamic dispatch
        # consults g_type_class[0x0A] and the empty facade class hides all
        # of Array's ported methods ("undefined method 'size' for Array").
        # Their `.new` is intercepted by name in runtime dispatch instead.
        dkey = type_dispatch_key(cname)
        if dkey != nil && !(cname in ("ByteArray" "BoolArray" "TypedArray"))
          emit_wire_type_class_register(main_fn, cls_temp, dkey)
        # The runtime looks at this one for u8 arrays only, before Array.
        elsif cname == "ByteArray"
          emit_wire_type_class_register(main_fn, cls_temp, 256)

        # Per-kind node dispatch: AST [slab] classes register for their
        # kind id so packed nodes route to the specialized class. The
        # kind symbol comes from the constructor-return-type map
        # (register_ast_constructor_return_types); kind_id_table turns
        # it into the integer the runtime indexes by.
        ast_kind_sym = fn_return_types[cname + ".new"]
        if ast_kind_sym != nil
          kind_id = kind_id_table[ast_kind_sym]
          if kind_id != nil
            emit_wire_node_kind_class_register(main_fn, cls_temp, kind_id)

        # Inherit superclass ivar offsets for this class's fresh layout.
        # Use the namespace-resolved super_name so a cross-file parent's
        # ivar layout is found (bare expr.superclass may not be a key).
        ivar_offsets = {}
        offset = 0
        if super_name != nil
          super_node = known_classes[super_name]
          if super_node != nil
            super_offsets = ast_ivar_offsets_get(super_node)
            if super_offsets != nil
              super_keys = super_offsets.keys()
              n_super_keys = super_keys.size()
              ski = 0
              while ski < n_super_keys
                k = super_keys[ski]
                so_k = super_offsets[k]
                ivar_offsets[k] = so_k
                if so_k >= offset
                  offset = so_k + 1
                ski += 1
        processed_classes[cname] = {ivar_offsets: ivar_offsets, offset: offset}

      ivar_state = processed_classes[cname]
      ivar_offsets = ivar_state[:ivar_offsets]
      offset = ivar_state[:offset]
      # Platform guards first: a class-body `on arm64` holds method_defs and
      # accessors that must be registered here like any other member. This
      # walk used to see the raw body, so a guarded method was lowered (by
      # lower_class_def's own expand_on_guards) but never added to the class
      # — undefined at runtime, and invisible to bare-call resolution.
      class_body = expr.body
      if class_body != nil
        class_body = expand_on_guards(class_body, detect_target())
      class_body = expand_class_traits(mod, class_body, ast_get(expr, :source_path))
      class_body = expand_class_body_accessors(class_body)
      # Apply the same typed-overload rewrite lower_class_def uses, so the
      # synthesized worker methods (`*__ovl_Vec3`, …) and the dispatcher get
      # registered here. The transform is deterministic, so the method names
      # registered match the function names lower_class_def later defines.
      class_body = synthesize_overload_dispatchers(mod, cname, class_body)
      mod[:prepared_class_bodies][expr] = class_body

      # Populate view_layouts in this pre-pass so that
      # specialize_method's clone+re-lower (which can fire from user code
      # that runs BEFORE the class_def's own lower_class_def) finds the
      # layout when resolving `$field` accesses inside cloned method bodies.
      vfields = collect_view_fields(class_body)
      if vfields != nil
        if mod[:view_layouts] == nil
          mod[:view_layouts] = {}
        mod[:view_layouts][cname] = vfields
        lowering_infer_maps[:view_layouts] = mod[:view_layouts]
        if collect_view_raw_mode?(class_body)
          if mod[:view_raw_classes] == nil
            mod[:view_raw_classes] = {}
          mod[:view_raw_classes][cname] = true
          lowering_infer_maps[:raw_view_classes] = mod[:view_raw_classes]

      # Append any local ivars not already present (additive on reopen).
      local_ivars = collect_class_ivars(class_body)
      n_local_ivars = local_ivars.size()
      li = 0
      while li < n_local_ivars
        iname = local_ivars[li]
        if ivar_offsets[iname] == nil
          ivar_offsets[iname] = offset
          offset = offset + 1
          ivar_str_id = module_string_constant(mod, iname)
          ivar_byte_len = utf8_byte_length(iname) + 1
          cls_reload = next_temp(main_fn)
          emit_wire_load_class(main_fn, cname, cls_reload)
          emit_wire_class_add_ivar(main_fn, cls_reload, ivar_byte_len, ivar_str_id)
        li += 1
      processed_classes[cname] = {ivar_offsets: ivar_offsets, offset: offset}

      # Propagate the merged layout to BOTH the canonical class_node AND this
      # class_def node (expr), so every reopen shares the full ivar_offsets
      # map and indexed ivar access (:ivar_get_idx / :ivar_set_idx) never
      # falls back to string-hashed w_ivar_{get,set}_wv on reopened classes.
      ast_ivar_offsets_set(expr, ivar_offsets)
      ast_ivar_count_set(expr, offset)
      canonical = known_classes[cname]
      if canonical != nil
        ast_ivar_offsets_set(canonical, ivar_offsets)
        ast_ivar_count_set(canonical, offset)

      # Register methods and accessors from THIS body.
      if class_body != nil
        n_class_body = class_body.size()
        mi2 = 0
        while mi2 < n_class_body
          mnode = class_body[mi2]
          mnode_kind = ast_kind(mnode)
          mnode_name = mnode.name
          if mnode_kind == :method_def
            if ast_get(mnode, :deprecation) != nil
              register_deprecated_method(mod, cname, mnode)
            mnode_params = mnode.params
            n_mnode_params = mnode_params.size()
            mnode_body = mnode.body
            # Record class methods that take a block (declare `&` or use
            # `yield`) in the global block-method name set, exactly as the
            # top-level fn-def walk does. Without this, a trailing block on
            # an instance call to a yielding method (`box.configure -> …`)
            # was mis-routed by method_takes_no_block? into an implicit
            # `.each` on the RESULT, so the method ran with no block and
            # `yield` died with "expected closure".
            if method_lowering_analysis(mnode)[:yield_block_name] != nil || explicit_block_param_name(mnode_params) != nil
              mod[:block_method_names][mnode_name] = true
            if mnode.is_class_method == true
              register_static_method(main_fn, mod, cname, mnode)
              if mnode.return_type != nil
                static_rt = normalize_type_symbol(mnode.return_type)
                static_key = cname + "." + mnode_name
                fn_return_types[static_key] = static_rt
                # Bodyless (abstract/intrinsic) statics are not in the
                # direct-dispatch registry — see register_static_method.
                static_info = known_static_method_for(mod, static_key, n_mnode_params)
                if static_info != nil
                  static_info[:return_type] = static_rt
            elsif mnode.from_fn == true && mnode.param_types != nil && embedded_body_directive(mnode) != nil
              # Embedded ll/asm kernels are raw-ABI helpers, not dispatchable
              # methods — registering one would hand the dynamic dispatcher a
              # function expecting raw machine args. lower_class_method owns
              # their raw-callable registration.
              nil
            else
              register_class_method_def(main_fn, mod, cname, mnode)
              # `-> new(@x, @y) ro` — a bare ro/rw body statement generates
              # accessors for the @-bound params (lower_class_def emits the
              # bodies via desugar_trailing_accessors; this pre-pass makes
              # dispatch see the symbols, mirroring the class-body ro arm).
              if mnode_body != nil
                n_mnode_body = mnode_body.size()
                tmi = 0
                while tmi < n_mnode_body
                  tst = mnode_body[tmi]
                  if is_ast_node?(tst) && ast_kind(tst) == :call && tst.receiver == nil && (ast_get(tst, :name) == "ro" || ast_get(tst, :name) == "rw")
                    tst_args = tst.args
                    if tst_args == nil || tst_args.size() == 0
                      tpi = 0
                      while tpi < n_mnode_params
                        tp = mnode_params[tpi]
                        if ast_get(tp, :ivar_assign) == true
                          register_class_method(main_fn, mod, cname, ast_get(tp, :name), 1)
                          if ast_get(tst, :name) == "rw"
                            register_class_method(main_fn, mod, cname, ast_get(tp, :name) + "=", 2)
                        tpi += 1
                  tmi += 1
              # Type-annotated instance methods get a static-dispatch
              # entry so `self.foo()` calls inside the same class
              # bypass w_method_call_cached. We populate the registry
              # dict directly rather than calling register_static_method
              # (which has class-method-only side effects). `fn`-defined
              # methods (mnode.from_fn == true) also get a memo table
              # — same caching behavior as top-level fn defs.
              if mnode.return_type != nil
                static_rt = normalize_type_symbol(mnode.return_type)
                static_key = cname + "." + mnode_name
                inst_fn_name = class_method_function_name(cname, mnode)
                inst_raw_abi = static_method_raw_abi?(mnode)
                fn_return_types[static_key] = static_rt
                info = {
                  fn_name: inst_fn_name,
                  method_fn_name: inst_fn_name,
                  arity: method_runtime_arity(mnode),
                  return_type: static_rt,
                  param_types: normalized_static_param_types(mnode),
                  raw_abi: inst_raw_abi,
                  from_fn: mnode.from_fn == true,
                  accepts_block: false,
                  param_count: n_mnode_params,
                  splat_index: method_splat_index(mnode),
                  block_param_index: method_block_param_index(mnode)
                }
                register_known_static_method_info(mod, static_key, info, n_mnode_params, n_mnode_params)
                if mnode.from_fn == true
                  impure_ccall = fn_body_calls_impure_ccall?(mnode_body)
                  mnode.calls_impure_ccall = impure_ccall
                  if !impure_ccall
                    mod[:known_pure_calls][static_key] = inst_fn_name
                    if memo_tables[static_key] == nil
                      memo_tables[static_key] = inst_fn_name + ".memo"
          if mnode_kind == :call && mnode_name in ("ro" "rw")
            mnode_args = mnode.args
            n_mnode_args = mnode_args.size()
            mnode_is_rw = mnode_name == "rw"
            ai = 0
            while ai < n_mnode_args
              field = mnode_args[ai].value
              register_class_method(main_fn, mod, cname, field, 1)
              if mnode_is_rw
                register_class_method(main_fn, mod, cname, field + "=", 2)
              ai += 1
          if mnode_kind == :view_decl && ast_get(mnode, :kind) == "struct"
            # Data block (`- data; T components[4]`) — register a method
            # per field so bare `components` resolves at dispatch time.
            # lower_class_def emits the corresponding getter body; this
            # pre-pass just ensures runtime dispatch sees the symbol.
            # BigInt is excluded in BOTH places: its view is an internal
            # header mirror and synthesizes no public accessors (see
            # lower_class_def), so registering the symbols here would
            # reference getters that are never emitted.
            if cname != "BigInt"
              vd_layout = ast_get(mnode, :count)
              if vd_layout != nil && type(vd_layout) == "Hash"
                vd_fields = vd_layout[:fields]
                if vd_fields != nil
                  n_vd_fields = vd_fields.size()
                  vdf = 0
                  while vdf < n_vd_fields
                    vfield = vd_fields[vdf]
                    vfname = vfield[:name]
                    # Data getters are synthesized later by lower_class_def.
                    # Keep their ASTs out of class_method_asts (that registry
                    # feeds exact-ivar write analysis), but record the same
                    # plain ABI symbol in the independent devirtualization
                    # index so exact-class call sites can guard and call it.
                    # Fields that synthesize NO accessor (see
                    # data_field_getter_body — a native class's pointer and
                    # fixed-array fields) must be skipped here for the same
                    # reason BigInt is: the symbol would never be emitted.
                    if data_field_getter_body(cname, vfname, vfield[:type], vd_layout[:struct_name] == "raw") != nil
                      register_class_method(main_fn, mod, cname, vfname, 1)
                      vgetter = Tungsten:AST:MethodDef.new(vfname, [], [])
                      mod[:class_method_fn_names][cname + "." + vfname + "/0"] = class_method_function_name(cname, vgetter)
                    vdf += 1
          mi2 += 1
    ci += 1
  nil

# Register custom units (if any were assigned during lowering).
# Prepend to main function so they run before any quantity display.
# They live on mod, not ctx — see assign_custom_unit in literals.w.
-> prepend_custom_unit_registrations(main_fn, mod)
  if mod[:custom_units] != nil && mod[:custom_units].size() > 0
    cu_keys = mod[:custom_units].keys()
    n_cu_keys = cu_keys.size()
    reg_instructions = []
    cui = 0
    while cui < n_cu_keys
      unit_name = cu_keys[cui]
      unit_id = mod[:custom_units][unit_name]
      str_id = module_string_constant(mod, unit_name)
      byte_len = utf8_byte_length(unit_name) + 1
      reg_instructions.push(wire_make_register_unit(byte_len, str_id, unit_id))
      cui += 1
    # Prepend into the entry block, same shape as prepend_memo_table_initializers.
    cu_entry = main_fn[:blocks][0]
    cu_old = cu_entry[:instructions]
    cu_new = []
    n_reg_instrs = reg_instructions.size()
    cui = 0
    while cui < n_reg_instrs
      cu_new.push(reg_instructions[cui])
      cui += 1
    n_cu_old = cu_old.size()
    cui = 0
    while cui < n_cu_old
      cu_new.push(cu_old[cui])
      cui += 1
    cu_entry[:instructions] = cu_new
  nil

-> lowering_contract_name(node)
  if node == nil || !is_ast_node?(node) || ast_kind(node) != :call
    return nil
  receiver = node.receiver
  if receiver == nil || !is_ast_node?(receiver) || ast_kind(receiver) != :class_ref || receiver.name != "Tungsten"
    return nil
  if node.name in ("PROTECT_THE_CORE!" "STOP_THE_PRESS!" "LOCK_THE_DOORS!")
    return node.name
  nil

-> lowering_definition_key(node)
  kind = ast_kind(node)
  if kind in (:class_def :module_def :trait_def)
    return "type:" + node.name
  if kind in (:fn_def :method_def)
    arity = 0
    if node.params != nil
      arity = node.params.size()
    return "fn:" + node.name + "/" + arity.to_s()
  nil

# Record the contracts before any analysis consumes closed-world facts. Loader
# performs the full autoload-registry validation; this duplicate structural
# check keeps compile_to_wire safe for tests/tools that hand it an AST directly.
-> collect_lowering_contracts(mod, expressions, source_path)
  stop_seen = false
  lock_seen = false
  known_types = {}
  core_keys = {}
  n_exprs = expressions.size()
  i = 0
  while i < n_exprs
    node = expressions[i]
    contract = lowering_contract_name(node)
    if contract != nil
      node_args = node.args
      if node_args == nil || node_args.size() != 0 || node.block != nil
        raise compile_error_for_node(:E_CONTRACT_ARITY, "Tungsten." + contract + " takes no arguments or block", source_path, node)
      if contract == "PROTECT_THE_CORE!"
        mod[:protect_core] = true
      elsif contract == "STOP_THE_PRESS!"
        mod[:type_tables_locked] = true
        stop_seen = true
      else
        mod[:type_tables_locked] = true
        mod[:method_tables_locked] = true
        stop_seen = true
        lock_seen = true
      ast_set(node, :validated_program_contract, true)
    else
      key = lowering_definition_key(node)
      if lock_seen && key != nil
        path = ast_get(node, :source_path)
        if path == nil
          path = source_path
        raise compile_error_for_node(:E_CONTRACT_LOCK_ORDER, "method and type definitions must appear before Tungsten.LOCK_THE_DOORS!", path, node)
      node_kind = ast_kind(node)
      node_name = nil
      if node_kind in (:class_def :module_def :trait_def)
        node_name = node.name
      if stop_seen && node_name != nil && known_types[node_name] != true
        path = ast_get(node, :source_path)
        if path == nil
          path = source_path
        raise compile_error_for_node(:E_CONTRACT_TYPE_ORDER, "new type definitions must appear before Tungsten.STOP_THE_PRESS!", path, node)
      if key != nil && definition_from_core?(node)
        core_keys[key] = true
      if node_name != nil
        known_types[node_name] = true
    i += 1

  if mod[:protect_core] == true
    i = 0
    while i < n_exprs
      node = expressions[i]
      key = lowering_definition_key(node)
      if key != nil && !definition_from_core?(node) && core_keys[key] == true
        path = ast_get(node, :source_path)
        if path == nil
          path = source_path
        raise compile_error_for_node(:E_CONTRACT_CORE_MUTATION, "Tungsten.PROTECT_THE_CORE! forbids replacing or reopening Core definition '" + node.name + "'", path, node)
      i += 1
  nil

# BigInt's typed leaf workers (sub1/mul1/sqr/mul) live in core/numeric/big_int.w,
# which the loader schedules on demand — unlike the comparison/bitwise support
# modules, which root loading always injects. A program that never pulls BigInt
# in legitimately uses the runtime's kernels for those seams (the emitter
# defines them, see emit_bigint_seam_default), so their source invariants are
# carried only once the class is actually in the AST.
-> require_bigint_source_seams(mod, expressions)
  has_bigint = false
  n_exprs = expressions.size()
  i = 0
  while i < n_exprs
    expr = expressions[i]
    if ast_kind(expr) == :class_def && expr.name == "BigInt"
      has_bigint = true
    i += 1
  if !has_bigint
    return nil
  mod[:require_bigint_sub1_1_src] = true
  mod[:require_bigint_sqr16_src] = true
  mod[:require_bigint_mul5_src] = true
  mod[:require_bigint_mul6_src] = true
  mod[:require_bigint_mul7_src] = true
  mod[:require_bigint_mul8_src] = true
  mod[:require_bigint_mul12_src] = true
  mod[:require_bigint_mul15_src] = true
  mod[:require_bigint_mul16_src] = true
  mod[:require_bigint_mul17_src] = true
  mod[:require_bigint_mul21_src] = true
  mod[:require_bigint_mul24_src] = true
  mod[:require_bigint_mul1_16_src] = true
  mod[:require_bigint_mul1_24_src] = true
  mod[:require_bigint_mul1_32_src] = true
  mod[:require_bigint_mul1_40_src] = true
  mod[:require_bigint_mul1_48_src] = true
  mod[:require_bigint_mul1_64_src] = true
  # The remaining seams wrap whole-function AArch64 kernels that exist only
  # under `on macos && arm64` in big_int.w. Every other target (Linux, x86_64,
  # wasm32-wasi) has no source worker to require and correctly uses the
  # runtime's kernel.
  target = detect_target()
  if target[:os] != "macos" || target[:arch] != "arm64"
    return nil
  mod[:require_bigint_sub1_2_src] = true
  mod[:require_bigint_mul1_1_src] = true
  mod[:require_bigint_sqr2_src] = true
  mod[:require_bigint_sqr3_src] = true
  mod[:require_bigint_sqr4_src] = true
  mod[:require_bigint_sqr5_src] = true
  mod[:require_bigint_sqr6_src] = true
  mod[:require_bigint_sqr7_src] = true
  mod[:require_bigint_sqr8_src] = true
  mod[:require_bigint_mul2_src] = true
  mod[:require_bigint_mul3_src] = true
  mod[:require_bigint_mul4_src] = true
  mod[:require_bigint_mul1_2_src] = true
  mod[:require_bigint_mul1_3_src] = true
  mod[:require_bigint_mul1_4_src] = true
  mod[:require_bigint_mul1_5_src] = true
  mod[:require_bigint_mul1_6_src] = true
  mod[:require_bigint_mul1_7_src] = true
  mod[:require_bigint_mul1_8_src] = true
  nil

-> lower_ast(ast, source_path, verbose = false, fast_mode = false, build_defines = nil, math_mode = :precise, no_static_slab = false, source_manifest = nil, release_mode = false, auto_closed_world = false, explain = false)
  ranges_passed = mark_range_indices(ast.expressions)
  freezes = program_freezes?(ast.expressions)
  cache_probe = incremental_core_cache_prepare(ast, source_manifest, fast_mode, build_defines, math_mode, no_static_slab, release_mode, freezes, auto_closed_world)
  mod = init_lowering_module(source_path, fast_mode, math_mode, no_static_slab, build_defines, cache_probe[:retain_mark])
  if explain
    mod[:elementwise_decisions] = []
  mod[:incremental_core_cache_probe] = cache_probe
  # Inline typed-array element accesses are bounds-checked in every build
  # but --release (TUNGSTEN_BOUNDS_CHECKS=1 forces them on, =0 off).
  bounds_env = env("TUNGSTEN_BOUNDS_CHECKS")
  mod[:bounds_checks] = bounds_env == "1" || (!release_mode && bounds_env != "0")
  mod[:release_mode] = release_mode
  # Stores into typed arrays test for a frozen one (frozen_arrays.w).
  mod[:freezes] = freezes
  mod[:ranges_passed] = ranges_passed
  require_bigint_source_seams(mod, ast.expressions)
  collect_lowering_contracts(mod, ast.expressions, source_path)
  if auto_closed_world
    mod[:protect_core] = true
    mod[:auto_closed_world_reachability] = true
    mod[:auto_closed_world_devirt] = true

  # Generic class monomorphization runs BEFORE the main expressions walk
  # so specialized classes are visible to every downstream pass.
  monomorphize_generics(ast, mod)

  program_index = nil
  if env("TUNGSTEN_PROGRAM_INDEX") != "0"
    program_index = build_program_index(ast.expressions, mod)
    # Desugar `SmallArray<T, N>.new` → `T[N]` only when the program index
    # actually observed a `SmallArray<...>.new` call (avoids a redundant
    # whole-AST walk on the 99.9% of programs that don't use that sugar).
    if program_index[:has_smallarray_generic] == true
      rewrite_smallarray_generic_ctors(ast)
      program_index = build_program_index(ast.expressions, mod)
    mod[:program_index] = program_index
  else
    rewrite_smallarray_generic_ctors(ast)

  # PROTECT_THE_CORE turns Core ownership into an optimization boundary. Core
  # registration and SCC return inference run before user declarations exist,
  # then user inference may consume the frozen Core facts in the forward
  # direction. This prevents a declared or inferred user return from changing
  # how a Core caller lowers while retaining Core facts for user code.
  core_expressions = nil
  user_expressions = nil
  if mod[:protect_core] == true
    partition = stable_core_partition_expressions(ast.expressions)
    core_expressions = partition[:core]
    user_expressions = partition[:user]
    prepare_stable_core_contract(mod, core_expressions, user_expressions, partition[:missing])
    incremental_core_cache_activate(mod, cache_probe)

    core_inferable = register_top_level_defs(mod, core_expressions, source_path)
    infer_return_types_fixed_point(mod, core_inferable)
    user_inferable = register_top_level_defs(mod, user_expressions, source_path)
    infer_return_types_fixed_point(mod, user_inferable)
  else
    incremental_core_cache_activate(mod, cache_probe)
    inferable_methods = register_top_level_defs(mod, ast.expressions, source_path)
    infer_return_types_fixed_point(mod, inferable_methods)

  # Freeze every top-level function's boxed-vs-raw ABI before any body is
  # lowered.  Forward typed calls must use the same ABI as callees declared
  # earlier; discovering raw-callable functions incrementally made source
  # order silently change the meaning of identical LLVM i64 parameters.
  if core_expressions != nil
    preregister_top_level_raw_abis(mod, core_expressions)
    preregister_top_level_raw_abis(mod, user_expressions)
    collect_top_level_static_types(mod, core_expressions)
    mod[:core_top_level_static_types] = copy_core_abi_map(mod[:top_level_static_types])
    collect_top_level_static_types(mod, user_expressions)
  else
    preregister_top_level_raw_abis(mod, ast.expressions)
    collect_top_level_static_types(mod, ast.expressions)
  if program_index == nil
    collect_extern_var_refs(mod, ast.expressions)
  else
    apply_program_index_extern_refs(mod, program_index)
  if core_expressions != nil
    mark_stable_core_global_exports(mod, core_expressions)

  # Tier-a call-site parameter type inference: seed unannotated top-level
  # fn params from the unanimous concrete type seen across all call sites
  # (typed arrays / floats only, no ABI change, no clone). Needs the
  # top-level static types just collected; consumed in
  # populate_definition_var_types when each body is lowered below.
  obs_summary = collect_param_type_observations(mod, ast.expressions, core_expressions, mod[:core_top_level_static_types])
  if core_expressions != nil
    if obs_summary != nil && obs_summary[:user] == true
      infer_return_types_fixed_point(mod, user_inferable)
      preregister_top_level_raw_abis(mod, user_expressions)
  elsif obs_summary != nil && obs_summary[:any] == true
    infer_return_types_fixed_point(mod, inferable_methods)
    preregister_top_level_raw_abis(mod, ast.expressions)

  # ARGV use is discovered by the combined runtime-use walk below. Build the
  # function first, then attach argc/argv before emission if that walk finds a
  # use. No instructions are emitted between these points.
  main_fn = build_function("main", [], "i32", true, nil)
  main_fn[:source_kind] = :entry
  main_fn[:source_path] = source_path
  mod[:functions].push(main_fn)

  var_types = {}
  main_assign_counts = local_assignment_counts(ast.expressions, main_fn)
  main_raw_cands = raw_int_candidate_map(ast.expressions, var_types, mod, false, true)
  ctx = {
    mod: mod,
    func: main_fn,
    var_types: var_types,
    class_name: nil,
    source_path: source_path,
    bindings: {},
    unboxed_vars: {},
    local_assignment_counts: main_assign_counts,
    straight_line_local_assignments: straight_line_local_assignments(ast.expressions),
    top_level_body: ast.expressions,
    raw_int_candidates: main_raw_cands,
    mut_accumulators: mut_accumulator_candidates(ast.expressions, main_raw_cands, var_types, main_assign_counts),
    method_name: nil,
    is_class_method: false,
    is_block: false,
    verbose: verbose
  }

  if program_index == nil
    mark_builtin_runtime_class_uses(ast.expressions, mod)
  else
    apply_program_index_runtime_uses(mod, program_index)

  # Initialize argv subsystem only for programs that touch ARGV / argv().
  if mod[:uses_argv]
    main_fn[:extra_params] = [{type: "i32", name: "%argc"}, {type: "ptr", name: "%argv"}]
    emit_wire_argv_init(main_fn)

  emit_builtin_class_inits(main_fn, mod)
  ordered_class_exprs = order_class_exprs(mod, ast.expressions)
  register_classes(main_fn, mod, ordered_class_exprs)
  # A memoized top-level `fn` must remain non-memoized when any ordinary
  # top-level wrapper/helper in its call graph reaches a known-impure ccall.
  # Registration is complete and body lowering has not started, so forward
  # and recursive calls are source-order independent here.
  propagate_memo_impurity(mod, ast.expressions)
  infer_return_class_sets_fixed_point(mod, ast.expressions, ordered_class_exprs)
  infer_no_raise_fixed_point(mod, ast.expressions, ordered_class_exprs)

  # All source definitions allowed by the selected closed-world contract have
  # now been emitted as startup registrations. LOCK_THE_DOORS implies the type
  # barrier; STOP_THE_PRESS alone closes only type construction, so existing
  # types may still receive methods. Runtime enforcement covers native/FFI
  # registration paths as well as Tungsten source.
  if mod[:method_tables_locked] == true
    method_lock_tmp = next_temp(main_fn)
    emit_wire_call_direct_i64(main_fn, nil, [], nil, nil, "w_method_tables_lock_safe", nil, nil, method_lock_tmp)
  elsif mod[:type_tables_locked] == true
    type_lock_tmp = next_temp(main_fn)
    emit_wire_call_direct_i64(main_fn, nil, [], nil, nil, "w_type_tables_lock_safe", nil, nil, type_lock_tmp)

  # Freeze the string slab once startup registration is fully emitted (every
  # class/method-name intern above precedes this point in main). The compiled
  # binary's literals all live in the STATIC slab, so post-freeze w_string_n
  # canonicalizes by lookup: content matching any literal returns the slab
  # value (bit-equality with literals, case arms, and hash keys all intact),
  # and only content no literal can match mints a mode-7 heap string. Without
  # the freeze every unique runtime string (i.to_s() in a loop!) was INSERTED
  # into the intern table — 65% of new_string's profile was w_slab_intern plus
  # table growth, and the slab grew without bound. no-static-slab builds keep
  # interning: their literals materialize lazily in USER code, after this
  # point, and must still canonicalize into the slab.
  if mod[:no_static_slab] != true
    slab_freeze_tmp = next_temp(main_fn)
    emit_wire_call_direct_i64(main_fn, nil, [], nil, nil, "w_slab_freeze_safe", nil, nil, slab_freeze_tmp)

  # Native programs can select a compact, automatically collected heap at
  # compile time. Use the ordinary GC entries so reachability, link slicing
  # and stack-root setup see exactly the same calls as explicit GC.enable.
  # Build defines already participate in the incremental cache key.
  defs = mod[:build_defines]
  if defs != nil && defs["TUNGSTEN_MANAGED_HEAP"] == "true"
    enabled = next_temp(main_fn)
    emit_wire_call_direct_i64(main_fn, nil, [], nil, nil, "w_gc_enable", nil, nil, enabled)
    young = nanbox_int_emit(main_fn, "524288")
    old = nanbox_int_emit(main_fn, "1048576")
    young_set = next_temp(main_fn)
    old_set = next_temp(main_fn)
    emit_wire_call_direct_i64(main_fn, nil, [young[:value]], nil, nil, "w_gc_young_threshold_set", nil, nil, young_set)
    emit_wire_call_direct_i64(main_fn, nil, [old[:value]], nil, nil, "w_gc_old_threshold_set", nil, nil, old_set)

  # Pre-pass (gap #2) over class method ASTs to collect ivar
  # types, so dispatch on `self.@arr.method()` can specialize when
  # @arr is statically typed. Runs after all class methods are
  # registered (mod[:class_method_asts] populated) so cross-method
  # ivar writes are visible.
  collect_ivar_types(mod)

  mod[:kept_block_roots] = ast.expressions

  # v0 AST-level escape pre-pass for SmallArray.new at top
  # level. Non-recursive (no nested-body walks); flips the # stack
  # annotation default to "on" for safe top-level patterns.
  mark_nonescaping_small_arrays(ast.expressions)

  # Bind an unchanged imported-library prefix to the exact warmed Core and
  # whole-program ABI/type-fact context. The raw functions remain in the
  # ordinary mid-end; only their source body lowering can be restored.
  if user_expressions != nil
    incremental_library_cache_prepare(mod, user_expressions, source_manifest)
    if core_expressions != nil && mod[:core_reuse_contract] == :stable && mod[:incremental_core_cache_key] != nil
      entry_wire_begin(mod, user_expressions, source_manifest)

  if verbose
    << "  lowering..."
  incremental_core_cache_attach_functions(mod)
  if core_expressions != nil && mod[:core_reuse_contract] == :stable && mod[:incremental_core_cache_key] != nil
    if mod[:incremental_core_cache_hit] != true
      mark_stackable_typed_arrays(core_expressions, false, nil)
    incremental_core_cache_begin_core_partition(mod, main_fn)
    lower_program(ctx, core_expressions)
    incremental_core_cache_finish_core_partition(mod, main_fn)
    incremental_library_cache_begin(mod)
    skip_lib_paths = mod[:library_restored_paths]
    mark_stackable_typed_arrays(user_expressions, true, skip_lib_paths)
    if mod[:incremental_library_cache_status] in (:hit :miss)
      ctx[:incremental_library_cache_statements] = user_expressions
      ctx[:incremental_library_cache_prefix_count] = mod[:incremental_library_cache_prefix_count]
    # Core and user expressions are two roots lowered through the same main
    # context. Nested lower_program calls must share their root's facts, but
    # the user root needs a fresh analysis after the Core root completes.
    ctx[:class_set_analysis_ready] = false
    lower_program(ctx, user_expressions)
    entry_wire_finish(mod)
    ctx[:incremental_library_cache_statements] = nil
    ctx[:incremental_library_cache_prefix_count] = nil
  else
    mark_stackable_typed_arrays(ast.expressions, mod[:incremental_core_cache_hit] == true, nil)
    lower_program(ctx, ast.expressions)

  # Give cached Core functions stable module position and stable string ids;
  # both are independent of the entry-program overlay.
  incremental_core_cache_order_and_mark_functions(mod)
  incremental_core_cache_canonicalize_strings(mod)

  # Initialize memo tables only for pure fns that are actually called.
  prepend_memo_table_initializers(main_fn, mod)
  ast_set(ast, :deprecation_warnings, mod[:deprecation_warnings].keys())

  if verbose
    << ""
    << "  done (" + mod[:functions].size().to_s() + " functions)"

  prepend_custom_unit_registrations(main_fn, mod)

  # Drain any pending goroutines before main exits.
  # If no goroutines were spawned, the run queue is empty and this returns immediately.
  # If the HTTP server's scheduler is running (persistent mode), main never reaches here.
  if !block_terminated(main_fn)
    # Unconditional by design, not oversight: (1) language semantics — main
    # DRAINS pending goroutines before exit (unlike Go, where main's return
    # kills them); (2) servers depend on it — an http accept loop RUNS INSIDE
    # this end-of-main scheduler loop (g_scheduler_persistent), and goroutines
    # can be enqueued from C (http/channels/timers) without w_goroutine_spawn
    # appearing in this module's IR, so an IR probe could not gate it safely;
    # (3) it costs ~nothing — the first line of w_scheduler_run returns when
    # no goroutine was ever spawned (two global loads).
    emit_wire_call_direct_void(main_fn, [], "w_scheduler_run")

  finalize_function(main_fn)
  if core_expressions != nil
    finalize_stable_core_abi(mod, core_expressions)
    incremental_core_cache_validate_hit(mod)
    if affected_state[:active] == true
      affected_select(mod, user_expressions, main_fn)
  mod

# -- Emit WIRE flag: dump WIRE as text --

-> emit_wire_text(mod)
  out = StringBuffer(65536)
  out << "=== WIRE IR ===\n"
  out << "source: "
  out << mod[:source_path]
  out << "\nstrings: "
  out << mod[:strings].size().to_s()
  out << "\nfunctions: "
  out << mod[:functions].size().to_s()
  out << "\n\n"
  if mod[:core_abi_hash] != nil
    out << "core abi: "
    out << mod[:core_abi_hash]
    out << " ("
    out << mod[:core_abi_function_count].to_s()
    out << " functions, "
    out << mod[:core_abi_class_count].to_s()
    out << " classes, "
    out << mod[:core_abi_global_count].to_s()
    out << " globals)\n"
    if mod[:core_reuse_contract] == :stable
      out << "core reuse: stable\n\n"
    else
      out << "core reuse: monolithic fallback ("
      out << mod[:core_reuse_fallback_reason]
      out << ")\n\n"

  mod_fns = mod[:functions]
  n_mod_fns = mod_fns.size()
  i = 0
  while i < n_mod_fns
    wfn = mod_fns[i]
    out << "function "
    out << wfn[:name]
    out << "("
    out << wfn[:params].join(", ")
    out << ") -> "
    out << wfn[:return_type]
    out << "\n"

    wfn_blocks = wfn[:blocks]
    n_wfn_blocks = wfn_blocks.size()
    j = 0
    while j < n_wfn_blocks
      blk = wfn_blocks[j]
      out << "  "
      out << blk[:label]
      out << ":\n"
      blk_instrs = blk[:instructions]
      n_blk_instrs = blk_instrs.size()
      k = 0
      while k < n_blk_instrs
        inst = blk_instrs[k]
        out << "    "
        out << wire_kind(inst).to_s()
        # Print key fields
        if wire_get(inst, :temp) != nil
          out << " "
          out << wire_get(inst, :temp)
        if wire_get(inst, :name) != nil
          out << " @"
          out << wire_get(inst, :name)
        if wire_get(inst, :devirt_fn) != nil
          out << " devirt=@"
          out << wire_get(inst, :devirt_fn)
          out << " class="
          out << wire_get(inst, :devirt_class)
        if wire_get(inst, :construct_fn) != nil
          out << " construct=@"
          out << wire_get(inst, :construct_fn)
          out << " class="
          out << wire_get(inst, :construct_class)
        if wire_get(inst, :value) != nil
          out << " "
          out << wire_get(inst, :value).to_s()
        if wire_get(inst, :ptr) != nil
          out << " ptr="
          out << wire_get(inst, :ptr).to_s()
        if wire_get(inst, :left) != nil
          out << " l="
          out << wire_get(inst, :left).to_s()
        if wire_get(inst, :right) != nil
          out << " r="
          out << wire_get(inst, :right).to_s()
        if wire_get(inst, :args) != nil
          out << " args="
          out << wire_get(inst, :args).to_s()
        if wire_get(inst, :label) != nil
          out << " %"
          out << wire_get(inst, :label)
        out << "\n"
        k += 1
      j += 1
    out << "\n"
    i += 1
  out.to_s()

# `use math/globals` alias detection: true when a top-level fn def is an
# exact delegation to the same-named Math intrinsic — a single-expression
# body `Math.<name>(params...)` passing the params through in order. The
# prepass registers matches in mod[:math_alias_fns]; lower_call consults
# that to lower alias calls as the intrinsic itself.
-> math_global_alias_def?(expr)
  body = expr.body
  if body == nil || body.size() != 1
    return false
  b = body[0]
  if !is_ast_node?(b) || ast_kind(b) != :call
    return false
  if b.block != nil
    return false
  if b.name != expr.name
    return false
  recv = b.receiver
  if recv == nil || !is_ast_node?(recv) || ast_kind(recv) != :class_ref
    return false
  if recv.name != "Math"
    return false
  params = expr.params
  bargs = b.args
  if bargs == nil || params == nil
    return false
  n_bargs = bargs.size()
  if n_bargs != params.size()
    return false
  i = 0
  while i < n_bargs
    a = bargs[i]
    if !is_ast_node?(a) || ast_kind(a) != :var
      return false
    if a.name != param_runtime_name(params[i])
      return false
    i += 1
  true
