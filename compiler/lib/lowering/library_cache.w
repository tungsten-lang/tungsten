# Lowering / library cache — persist raw WIRE for an unchanged imported
# library cohort. Core remains the stable base artifact; this layer begins at
# its exact counter/string boundary and stops before the entry file. Every
# restored function still traverses the ordinary CFG/SSA/ownership/hash/emitter
# pipeline, so this cache removes lowering work without creating a codegen or
# optimization boundary.

incremental_library_cache_state = {
  persistent_dir: nil,
  persistent_identity: nil,
  hits: 0,
  misses: 0,
  stores: 0,
  corruptions: 0
}

-> incremental_library_cache_configure_persistent(dir, identity)
  incremental_library_cache_state[:persistent_dir] = dir
  incremental_library_cache_state[:persistent_identity] = identity
  nil

-> incremental_library_cache_persistent_path(key)
  dir = incremental_library_cache_state[:persistent_dir]
  identity = incremental_library_cache_state[:persistent_identity]
  if dir == nil || identity == nil
    return nil
  dir + "/library-wire-v1-" + identity + "-" + key + ".twc"

-> incremental_library_cache_set_bypass(mod, reason)
  mod[:incremental_library_cache_status] = :bypass
  mod[:incremental_library_cache_reason] = reason
  nil

# Canonicalize only immutable scalar/container facts. AST and WIRE handles are
# deliberately unsupported here: if a new analysis map leaks either into the
# ABI context, reuse fails closed until that dependency gets an explicit row.
-> incremental_library_cache_canonical_value(value, state, depth = 0)
  if state[:ok] != true
    return ""
  if depth > 64
    state[:ok] = false
    return ""
  if value == nil
    return "n;"
  if value == true
    return "b1;"
  if value == false
    return "b0;"
  t = type(value)
  if t == "String"
    return "s" + core_abi_field(value)
  if t == "Symbol"
    return "y" + core_abi_field(value)
  if t == "Int"
    return "i" + core_abi_field(value)
  if t == "BigInt"
    return "z" + core_abi_field(value)
  if t == "Float" || t == "Decimal"
    return "f" + core_abi_field(value)
  if t == "Array"
    v_sz = value.size()
    if v_sz == 0
      return "a1:0;"
    out = StringBuffer(32 + v_sz * 12)
    out << "a" + core_abi_field(v_sz)
    i = 0
    while i < v_sz
      item = incremental_library_cache_canonical_value(value[i], state, depth + 1)
      if state[:ok] != true
        return ""
      out << core_abi_field(item)
      i += 1
    return out.to_s()
  if t == "Hash"
    v_sz = value.size()
    if v_sz == 0
      return "h1:0;"
    pairs = []
    keys = value.keys()
    i = 0
    while i < keys.size()
      k = keys[i]
      key_text = incremental_library_cache_canonical_value(k, state, depth + 1)
      value_text = incremental_library_cache_canonical_value(value[k], state, depth + 1)
      if state[:ok] != true
        return ""
      pairs.push(core_abi_field(key_text) + core_abi_field(value_text))
      i += 1
    pairs = incremental_core_cache_sort_strings(pairs)
    return "h" + core_abi_field(pairs.size()) + pairs.join("")
  state[:ok] = false
  ""

-> incremental_library_cache_digest(value)
  state = {ok: true}
  canonical = incremental_library_cache_canonical_value(value, state)
  if state[:ok] != true
    return nil
  wyhash64_hex_string(canonical)

-> incremental_library_cache_context_fields
  [
    :known_calls,
    :known_fn_param_counts,
    :known_fn_splat_info,
    :known_static_methods,
    :known_fn_overloads,
    :known_typed_overload_counts,
    :known_unique_typed_overload_keys,
    :known_unique_typed_overload_param_types,
    :known_pure_calls,
    :raw_callable_fns,
    :raw_fn_param_kinds,
    :fn_return_types,
    :return_class_sets,
    :return_class_set_workers,
    :no_raise_workers,
    :class_super_names,
    :class_method_fn_names,
    :class_constructor_fn_names,
    :class_static_new,
    :ivar_types,
    :exact_source_ivar_types,
    :confirmed_typed_array_ivars,
    :top_level_static_types,
    :top_level_assign_once,
    :top_level_var_types,
    :extern_var_refs,
    :observed_param_types,
    :param_infer_bailed,
    :constant_aliases,
    :block_method_names,
    :build_defines
  ]

# A hit puts back every table of incremental_library_cache_state_fields, for the
# files outside the cohort too. The passes before lowering have filled some of
# them from the whole program (constants, view layouts, math aliases), and the
# cohort's functions were lowered with those. So what the tables hold now
# belongs to the key: without it, a file that the cohort leaves out was compiled
# with the constants it had when the entry was stored.
-> incremental_library_cache_context_snapshot(mod)
  snapshot = {}
  fields = incremental_library_cache_state_fields()
  i = 0
  while i < fields.size()
    snapshot[fields[i]] = mod[fields[i]]
    i += 1
  snapshot[:top_level_float_literals] = incremental_library_cache_literal_values(mod[:top_level_float_literals])
  fields = incremental_library_cache_context_fields()
  i = 0
  while i < fields.size()
    snapshot[fields[i]] = mod[fields[i]]
    i += 1
  snapshot[:protect_core] = mod[:protect_core]
  snapshot[:type_tables_locked] = mod[:type_tables_locked]
  snapshot[:method_tables_locked] = mod[:method_tables_locked]
  snapshot[:fast_mode] = mod[:fast_mode]
  snapshot[:math_mode] = mod[:math_mode]
  snapshot[:no_static_slab] = mod[:no_static_slab]
  snapshot[:freezes] = mod[:freezes]
  snapshot[:ranges_passed] = mod[:ranges_passed]
  snapshot[:uses_argv] = mod[:uses_argv]
  snapshot[:kept_blocks] = kept_block_rows(mod)
  snapshot

# Float constants are kept as their literal's node.
-> incremental_library_cache_literal_values(literals)
  if literals == nil
    return nil
  values = {}
  names = literals.keys()
  i = 0
  while i < names.size()
    literal = literals[names[i]]
    values[names[i]] = literal == nil ? nil : ast_get(literal, :value)
    i += 1
  values

-> incremental_library_cache_param_row(param)
  if param == nil
    return "-"
  row = StringBuffer(64)
  row << core_abi_field(ast_get(param, :name))
  row << core_abi_field(ast_get(param, :keyword) == true)
  row << core_abi_field(ast_get(param, :splat) == true)
  row << core_abi_field(ast_get(param, :block_param) == true)
  row << core_abi_field(ast_get(param, :ivar_assign) == true)
  row << core_abi_field(ast_get(param, :default) != nil)
  row.to_s()

-> incremental_library_cache_definition_row(node, owner)
  row = StringBuffer(192)
  row << "D;"
  row << core_abi_field(ast_kind(node))
  row << core_abi_field(owner)
  row << core_abi_field(ast_get(node, :name))
  row << core_abi_field(ast_get(node, :is_class_method) == true)
  row << core_abi_field(ast_get(node, :from_fn) == true)
  params = ast_get(node, :params)
  if params == nil
    row << core_abi_field(0)
  else
    row << core_abi_field(params.size())
    i = 0
    while i < params.size()
      row << core_abi_field(incremental_library_cache_param_row(params[i]))
      i += 1
  param_types = ast_get(node, :param_types)
  if param_types == nil
    row << core_abi_field(0)
  else
    row << core_abi_field(param_types.size())
    i = 0
    while i < param_types.size()
      row << core_abi_field(param_types[i])
      i += 1
  row << core_abi_field(ast_get(node, :return_type))
  row << core_abi_field(ast_get(node, :typed_overload) == true)
  row.to_s()

-> incremental_library_cache_definition_rows(expressions, mod)
  rows = []
  i = 0
  while i < expressions.size()
    expr = expressions[i]
    kind = ast_kind(expr)
    if kind in (:fn_def :method_def)
      rows.push(incremental_library_cache_definition_row(expr, nil))
    elsif kind in (:class_def :module_def :trait_def)
      rows.push("T;" + core_abi_field(kind) + core_abi_field(expr.name) + core_abi_field(ast_get(expr, :superclass)))
      body = nil
      if mod[:prepared_class_bodies] != nil
        body = mod[:prepared_class_bodies][expr]
      if body == nil
        body = ast_get(expr, :body)
      if body != nil
        bi = 0
        while bi < body.size()
          child = body[bi]
          if is_ast_node?(child) && ast_kind(child) in (:fn_def :method_def)
            rows.push(incremental_library_cache_definition_row(child, expr.name))
          bi += 1
    i += 1

  class_names = mod[:known_classes].keys().sort()
  i = 0
  while i < class_names.size()
    name = class_names[i]
    node = mod[:known_classes][name]
    if node != nil && is_ast_node?(node)
      rows.push(core_abi_class_row(name, node, mod))
    i += 1
  incremental_core_cache_sort_strings(rows)

-> incremental_library_cache_context_digest(mod, expressions)
  context = incremental_library_cache_context_snapshot(mod)
  context_hash = incremental_library_cache_digest(context)
  if context_hash == nil
    return nil
  rows = incremental_library_cache_definition_rows(expressions, mod)
  text = StringBuffer(64 + rows.size() * 96)
  text << context_hash
  text << "\n"
  i = 0
  while i < rows.size()
    text << rows[i]
    text << "\n"
    i += 1
  wyhash64_hex_string(text.to_s())

-> incremental_library_cache_fast_text?(node, mod)
  if node == nil || !is_ast_node?(node)
    return false
  k = ast_kind(node)
  if k != :string && k != :symbol
    return false
  v = ast_get(node, :value)
  if v == nil
    return false
  s = v.to_s()
  n = s.size()
  max_len = (mod != nil && mod[:no_static_slab] != true) ? 61 : 5
  if n > max_len
    return false
  i = 0
  while i < n
    if s.byte_at(i) >= 128
      return false
    i += 1
  true

# Function-producing or module-counter-mutating expressions outside a definition
# would be lowered again on a hit, desynchronizing cached symbols/counters.
# Definition bodies are opaque here: all functions they create carry the
# declaring path and are part of the snapshot.
-> incremental_library_cache_nondef_safe?(value, mod = nil, in_machine_int = false)
  if value == nil
    return true
  if type(value) == "Array"
    i = 0
    while i < value.size()
      if !incremental_library_cache_nondef_safe?(value[i], mod, in_machine_int)
        return false
      i += 1
    return true
  if !is_ast_node?(value)
    return true
  kind = ast_kind(value)
  if kind in (:block :go :if :while :until :case :case_value :begin :rescue_expr :for :with :parallel_with :and :or :quantity :string_interp :byte_array_interp :compound_assign :index_assign :attr_assign :multi_assign :splat :hash_splat)
    return false
  if kind in (:fn_def :method_def :gpu_kernel_def)
    return true
  if kind == :int
    iv = ast_get(value, :value)
    return type(iv) == "Int" && iv >= -140737488355328 && iv <= 140737488355327
  if kind == :assign
    target = ast_get(value, :target)
    if target == nil || !is_ast_node?(target) || !(ast_kind(target) in (:var :cvar :gvar))
      return false
    hint = normalize_type_symbol(ast_get(value, :type_hint))
    rhs = ast_get(value, :value)
    rhs_machine_int = ast_kind(target) == :var && is_machine_int_type(hint) && (rhs == nil || !is_ast_node?(rhs) || ast_kind(rhs) != :if)
    return incremental_library_cache_nondef_safe?(rhs, mod, rhs_machine_int)
  if kind == :type_ascription
    hint = normalize_type_symbol(ast_get(value, :type_hint))
    expr = ast_get(value, :expression)
    if is_machine_int_type(hint) && expr != nil && is_ast_node?(expr) && ast_kind(expr) != :if
      return incremental_library_cache_nondef_safe?(expr, mod, true)
    return false
  if kind == :unary_op
    uop = ast_get(value, :op)
    uarg = ast_get(value, :operand)
    if uop in (:MINUS :PLUS) && uarg != nil && is_ast_node?(uarg) && ast_kind(uarg) == :int
      iv = ast_get(uarg, :value)
      return type(iv) == "Int" && iv >= -140737488355327 && iv <= 140737488355327
    return false
  if kind == :binary_op
    bop = ast_get(value, :op)
    lhs = ast_get(value, :left)
    rhs = ast_get(value, :right)
    if in_machine_int && bop in (:PLUS :MINUS :STAR :LSHIFT :RSHIFT :AMPERSAND :PIPE :CARET)
      return incremental_library_cache_nondef_safe?(lhs, mod, true) && incremental_library_cache_nondef_safe?(rhs, mod, true)
    if bop in (:EQ :NEQ)
      lhs_fast = (lhs != nil && is_ast_node?(lhs) && ast_kind(lhs) in (:nil_lit :bool)) || incremental_library_cache_fast_text?(lhs, mod)
      rhs_fast = (rhs != nil && is_ast_node?(rhs) && ast_kind(rhs) in (:nil_lit :bool)) || incremental_library_cache_fast_text?(rhs, mod)
      if lhs_fast || rhs_fast
        return incremental_library_cache_nondef_safe?(lhs, mod, false) && incremental_library_cache_nondef_safe?(rhs, mod, false)
    return false
  if kind == :in_test
    lhs = ast_get(value, :value)
    elems = ast_get(value, :elements)
    if elems == nil || elems.size() == 0 || !incremental_library_cache_nondef_safe?(lhs, mod, false)
      return false
    i = 0
    while i < elems.size()
      el = elems[i]
      if el == nil || !is_ast_node?(el)
        return false
      ek = ast_kind(el)
      if ek == :int
        iv = ast_get(el, :value)
        if type(iv) != "Int" || iv < -140737488355328 || iv > 140737488355327
          return false
      elsif !incremental_library_cache_fast_text?(el, mod)
        return false
      i += 1
    return true
  if kind == :array
    if ast_get(value, :const_safe) == true || ast_get(value, :reuse_safe) == true || ast_get(value, :recycle_safe) == true
      return false
    return incremental_library_cache_nondef_safe?(ast_get(value, :elements), mod, false)
  if kind == :hash_literal
    if ast_get(value, :reuse_safe) == true || ast_get(value, :recycle_safe) == true || ast_get(value, :drain_safe) == true
      return false
    entries = ast_get(value, :entries)
    if entries == nil
      return true
    i = 0
    while i < entries.size()
      pair = entries[i]
      if type(pair) != "Array" || pair.size() != 2 || pair[0] == nil
        return false
      if !incremental_library_cache_nondef_safe?(pair[0], mod, false) || !incremental_library_cache_nondef_safe?(pair[1], mod, false)
        return false
      i += 1
    return true
  if kind == :call
    if mod == nil || ast_get(value, :receiver) != nil || ast_get(value, :block) != nil || ast_get(value, :reuse_safe) == true || ast_get(value, :recycle_safe) == true
      return false
    cname = ast_get(value, :name)
    if cname == nil || cname in ("ccall" "ccall_nobox" "ccall_rawargs" "eval" "constant_alias" "wymix" "StringBuffer" "slab_offset_for_id" "raw_load_u8" "raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_u32" "raw_load_i32" "raw_load_u64" "raw_load_f32" "raw_load_f64" "raw_store_u8" "raw_store_u16" "raw_store_u32" "raw_store_u64" "raw_store_f32" "raw_store_f64" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64" "ptr_store_u16" "ptr_store_u32" "ptr_store_u64" "raw_memcpy" "raw_memmove" "raw_memset" "raw_memcmp" "raw_malloc" "raw_calloc" "raw_realloc" "raw_free" "raw_atomic_load_u32" "raw_atomic_store_u32" "raw_atomic_load_u64" "raw_atomic_store_u64" "raw_atomic_cas_u64" "raw_atomic_fetch_add_u64" "raw_f64_to_bits" "raw_bits_to_f64" "raw_f32_to_bits" "raw_bits_to_f32" "bswap16" "bswap32" "bswap64" "l1d_cache_bytes" "l2_cache_bytes" "cpus_per_l2" "popcount" "cttz" "clz" "clz32" "ctz" "ctz32" "popcount32" "array_load_u64" "array_store_u64" "prefetch" "slab_alloc_init")
      return false
    if mod[:known_calls][cname] == nil || mod[:known_fn_overloads][cname] == true || mod[:known_fn_splat_info][cname] != nil || mod[:raw_callable_fns][cname] != nil
      return false
    if mod[:math_alias_fns] != nil && mod[:math_alias_fns][cname] == true
      return false
    if mod[:fn_memo_tables] != nil && mod[:fn_memo_tables][mod[:known_calls][cname]] != nil
      return false
    cargs = ast_get(value, :args)
    arity = cargs == nil ? 0 : cargs.size()
    if mod[:known_typed_overload_counts][typed_overload_arity_key(cname, arity)] != nil
      return false
    if cargs != nil
      i = 0
      while i < cargs.size()
        carg = cargs[i]
        if carg != nil && is_ast_node?(carg) && ast_kind(carg) == :hash_literal && ast_get(carg, :from_kwargs) == true
          return false
        if !incremental_library_cache_nondef_safe?(carg, mod, false)
          return false
        i += 1
    return true
  children = ast_children_nested(value)
  i = 0
  while i < children.size()
    if !incremental_library_cache_nondef_safe?(children[i], mod, false)
      return false
    i += 1
  true

-> incremental_library_cache_expression_safe?(expr, mod)
  kind = ast_kind(expr)
  if kind in (:fn_def :method_def :gpu_kernel_def)
    return true
  if kind in (:class_def :module_def :trait_def)
    body = nil
    if mod[:prepared_class_bodies] != nil
      body = mod[:prepared_class_bodies][expr]
    if body == nil
      body = ast_get(expr, :body)
    if body == nil
      return true
    i = 0
    while i < body.size()
      child = body[i]
      if is_ast_node?(child) && ast_kind(child) in (:fn_def :method_def :gpu_kernel_def :view_decl :field_decl :layout_def)
        nil
      elsif is_ast_node?(child) && ast_kind(child) == :call && (ast_get(child, :name) == "ro" || ast_get(child, :name) == "rw")
        nil
      elsif !incremental_library_cache_nondef_safe?(child, mod, false)
        return false
      i += 1
    return true
  incremental_library_cache_nondef_safe?(expr, mod, false)

# Some launchers (including compiler/tungsten.w) import libraries, initialize
# an object, then import their driver. Only the cache may take the leading
# complete files. Reachability and emission must keep their original roots.
-> incremental_library_cache_partition(mod, expressions, source_manifest, allow_startup_tail = false)
  if source_manifest == nil || source_manifest.size() == 0 || type(source_manifest[0]) != "Array"
    return {ok: false, reason: "source manifest is unavailable"}
  entry_path = source_manifest[0][0]
  alt_entry_path = mod[:source_path]
  if entry_path == nil && alt_entry_path == nil
    return {ok: false, reason: "entry path is unavailable"}
  paths = {}
  prefix_count = 0
  entry_seen = false
  tail_paths = nil
  i = 0
  while i < expressions.size()
    expr = expressions[i]
    path = ast_get(expr, :source_path)
    if path == nil
      return {ok: false, reason: "a user expression has no declaring-file provenance"}
    if path == entry_path || (alt_entry_path != nil && path == alt_entry_path)
      entry_seen = true
    elsif entry_seen
      # Definition skipping is by file. Never skip the rest of a file
      # whose first expressions happened to precede the entry.
      if !allow_startup_tail || paths[path] == true
        return {ok: false, reason: "library expressions are not a contiguous entry prefix"}
      if tail_paths == nil
        tail_paths = {}
        tail_paths[entry_path != nil ? entry_path : alt_entry_path] = true
      tail_paths[path] = true
    else
      paths[path] = true
      prefix_count += 1
    i += 1
  if !entry_seen
    return {ok: false, reason: "entry expressions were not observed"}
  if prefix_count == 0 || paths.size() == 0
    return {ok: false, reason: "the entry has no imported library prefix"}
  {ok: true, entry_path: entry_path != nil ? entry_path : alt_entry_path, paths: paths, prefix_count: prefix_count, tail_paths: tail_paths}

-> incremental_library_cache_manifest_rows(source_manifest, library_paths, versions)
  rows = []
  found = {}
  i = 0
  while i < source_manifest.size()
    item = source_manifest[i]
    if type(item) != "Array" || item.size() != 2
      return nil
    path = item[0]
    if library_paths[path] == true
      mtime = item[1]
      stat = File.stat(path)
      if stat == nil || stat.mtime_ns() == nil || stat.ctime_ns() == nil || stat.size() == nil || mtime != stat.mtime_ns()
        return nil
      digest = incremental_core_cache_file_digest(path, mtime, stat.ctime_ns(), stat.size())
      if digest == nil
        return nil
      rows.push(core_abi_field(path) + core_abi_field(mtime) + core_abi_field(stat.ctime_ns()) + core_abi_field(stat.size()) + core_abi_field(digest))
      versions[path] = rows[rows.size() - 1]
      found[path] = true
    i += 1
  if found.size() != library_paths.size()
    return nil
  incremental_core_cache_sort_strings(rows)

-> incremental_library_cache_prepare(mod, expressions, source_manifest)
  # Reachability only needs the stable imported-file boundary, not a usable
  # disk cache. Discover it even for cache-off and cold-Core runs so cache
  # toggles and cold/warm Core states never change the emitted program.
  reachability_partition = nil
  closed_world_methods = mod[:method_tables_locked] == true || mod[:auto_closed_world_reachability] == true
  if mod[:protect_core] == true && closed_world_methods && mod[:core_reuse_contract] == :stable
    candidate = incremental_library_cache_partition(mod, expressions, source_manifest)
    if candidate[:ok] == true
      reachability_partition = candidate
      mod[:library_reachability_paths] = candidate[:paths]
  if env("TUNGSTEN_LIBRARY_WIRE_CACHE") == "0" || env("TUNGSTEN_LIBRARY_WIRE_DISK_CACHE") == "0"
    return incremental_library_cache_set_bypass(mod, "disabled")
  if incremental_library_cache_state[:persistent_dir] == nil || incremental_library_cache_state[:persistent_identity] == nil
    return incremental_library_cache_set_bypass(mod, "persistent cache is unavailable")
  if mod[:protect_core] != true || !closed_world_methods || mod[:core_reuse_contract] != :stable
    return incremental_library_cache_set_bypass(mod, "protected Core and locked method tables are required")
  # A cold Core build has a different pre-canonical string/counter history.
  # Prime that exact artifact first, then bind libraries to its stable boundary.
  if mod[:incremental_core_cache_hit] != true
    return incremental_library_cache_set_bypass(mod, "waiting for a warm Core artifact")

  partition = reachability_partition
  if partition == nil
    partition = incremental_library_cache_partition(mod, expressions, source_manifest, true)
  if partition[:ok] != true
    return incremental_library_cache_set_bypass(mod, partition[:reason])
  paths = partition[:paths]
  prefix_count = partition[:prefix_count]
  i = 0
  bad_index = -1
  while i < prefix_count
    if !incremental_library_cache_expression_safe?(expressions[i], mod)
      bad_index = i
      i = prefix_count
    else
      i += 1
  if bad_index >= 0
    if partition[:tail_paths] != nil
      return incremental_library_cache_set_bypass(mod, "unsafe startup before the entry")
    first_idx = {}
    i = 0
    while i < prefix_count
      p = ast_get(expressions[i], :source_path)
      if first_idx[p] == nil
        first_idx[p] = i
      i += 1
    trimmed = bad_index
    j = bad_index
    while j < prefix_count
      p = ast_get(expressions[j], :source_path)
      fi = first_idx[p]
      if fi < trimmed
        trimmed = fi
        j = trimmed
      else
        j += 1
    if trimmed <= 0
      return incremental_library_cache_set_bypass(mod, "library startup can create uncached functions")
    prefix_count = trimmed
    paths = {}
    i = 0
    while i < prefix_count
      paths[ast_get(expressions[i], :source_path)] = true
      i += 1
  if prefix_count < expressions.size() && ast_kind(expressions[prefix_count - 1]) == :compound_assign && ast_kind(expressions[prefix_count]) == :compound_assign
    return incremental_library_cache_set_bypass(mod, "a lowering fusion can cross the library boundary")

  specs = mod[:generic_specialization_order]
  if specs != nil
    i = 0
    while i < specs.size()
      spec_path = ast_get(specs[i], :source_path)
      if paths[spec_path] == true
        return incremental_library_cache_set_bypass(mod, "a cached library generic was specialized by this program")
      i += 1

  versions = {}
  rows = incremental_library_cache_manifest_rows(source_manifest, paths, versions)
  if rows == nil
    return incremental_library_cache_set_bypass(mod, "library manifest changed during compilation")
  context_hash = incremental_library_cache_context_digest(mod, expressions)
  if context_hash == nil
    return incremental_library_cache_set_bypass(mod, "ABI context contains an unsupported value")
  if partition[:tail_paths] != nil
    # Later imports can supply declarations to earlier methods. Bind both
    # exact hits and the checkpoint index to the complete uncached tail,
    # including the launcher's own file. Replay that tail on every compile.
    tail_rows = incremental_library_cache_manifest_rows(source_manifest, partition[:tail_paths], {})
    if tail_rows == nil
      return incremental_library_cache_set_bypass(mod, "startup tail changed during compilation")
    context_hash = wyhash64_hex_string("startup-tail-v1|" + context_hash + "|" + tail_rows.join(""))
    mod[:library_startup_tail] = true
  key_text = StringBuffer(128 + rows.size() * 96)
  key_text << "library-wire-v1\n"
  key_text << core_abi_field(mod[:incremental_core_cache_key])
  key_text << core_abi_field(mod[:incremental_core_cache_entry][:core_abi_hash])
  key_text << core_abi_field(context_hash)
  key_text << core_abi_field(w_ast_schema_hash_tungsten())
  i = 0
  while i < rows.size()
    key_text << rows[i]
    key_text << "\n"
    i += 1
  key = wyhash64_hex_string(key_text.to_s())
  report = env("TUNGSTEN_LIBRARY_CACHE_KEY_REPORT")
  if report != nil && report != ""
    write_file(report + "." + key, key_text.to_s())
  mod[:incremental_library_cache_key] = key
  mod[:incremental_library_cache_path] = incremental_library_cache_persistent_path(key)
  mod[:incremental_library_cache_paths] = paths
  mod[:incremental_library_cache_prefix_count] = prefix_count
  mod[:incremental_library_cache_file_count] = paths.size()
  mod[:incremental_library_cache_context_hash] = context_hash
  mod[:library_dependency_inputs] = [expressions, versions, source_manifest]
  mod[:incremental_library_cache_status] = :prepared
  nil

-> incremental_library_cache_counter_fields
  [:next_bigint_literal, :next_block, :next_core_block, :next_ic, :next_call_site, :next_reuse_site, :next_fuse_site, :next_inline_block_id, :next_custom_unit_id]

-> incremental_library_cache_capture_boundary(mod)
  counters = {}
  fields = incremental_library_cache_counter_fields()
  i = 0
  while i < fields.size()
    value = mod[fields[i]]
    if value == nil
      value = 0
    counters[fields[i]] = value
    i += 1
  reuse_sites = []
  i = 0
  while i < mod[:reuse_sites].size()
    reuse_sites.push(mod[:reuse_sites][i])
    i += 1
  used = {}
  if mod[:used_memo_tables] != nil
    keys = mod[:used_memo_tables].keys()
    i = 0
    while i < keys.size()
      used[keys[i]] = mod[:used_memo_tables][keys[i]]
      i += 1
  string_texts = []
  i = 0
  while i < mod[:strings].size()
    string_texts.push(mod[:strings][i][:text])
    i += 1
  {counters: counters, reuse_sites: reuse_sites, used_memo_tables: used, string_texts: string_texts}

-> incremental_library_cache_state_fields
  [
    :known_calls,
    :known_fn_param_counts,
    :known_fn_splat_info,
    :known_static_methods,
    :known_fn_overloads,
    :known_typed_overload_counts,
    :known_unique_typed_overload_keys,
    :known_unique_typed_overload_param_types,
    :known_pure_calls,
    :raw_callable_fns,
    :raw_fn_param_kinds,
    :fn_return_types,
    :return_class_sets,
    :return_class_set_workers,
    :no_raise_workers,
    :class_super_names,
    :class_method_fn_names,
    :class_constructor_fn_names,
    :class_static_new,
    :fn_memo_tables,
    :used_memo_tables,
    :cvar_globals,
    :top_level_vars,
    :top_level_var_types,
    :top_level_const_values,
    :top_level_float_literals,
    :top_level_int_literals,
    :top_level_wide_int_literals,
    :top_level_static_types,
    :top_level_assign_once,
    :ccall_fns,
    :math_alias_fns,
    :small_array_consts,
    :custom_units,
    :view_layouts,
    :view_raw_classes,
    :tag_report_gates,
    :tag_report_infix,
    :reuse_sites,
    :specialized_methods,
    :used_builtin_classes
  ]

-> incremental_library_cache_capture_state(mod)
  snapshot = {}
  fields = incremental_library_cache_state_fields()
  i = 0
  while i < fields.size()
    snapshot[fields[i]] = mod[fields[i]]
    i += 1
  snapshot

-> incremental_library_cache_entry_valid?(entry, mod, key)
  if type(entry) != "Hash" || entry[:version] != "library-wire-v1" || entry[:key] != key || entry[:core_key] != mod[:incremental_core_cache_key] || entry[:core_abi_hash] != mod[:incremental_core_cache_entry][:core_abi_hash] || entry[:context_hash] != mod[:incremental_library_cache_context_hash]
    return false
  if type(entry[:functions]) != "Array" || type(entry[:finish]) != "Hash" || type(entry[:state]) != "Hash" || type(entry[:start_hash]) != "String" || type(entry[:start_function_count]) != "Int"
    return false
  finish = entry[:finish]
  if type(finish[:counters]) != "Hash" || type(finish[:string_texts]) != "Array"
    return false
  counter_fields = incremental_library_cache_counter_fields()
  i = 0
  while i < counter_fields.size()
    if type(finish[:counters][counter_fields[i]]) != "Int"
      return false
    i += 1
  state_fields = incremental_library_cache_state_fields()
  i = 0
  while i < state_fields.size()
    if !entry[:state].has_key?(state_fields[i])
      return false
    i += 1
  n_lib_fns = entry[:functions].size()
  if n_lib_fns > 0
    first_fn = entry[:functions][0]
    last_fn = entry[:functions][n_lib_fns - 1]
    if ccall_nobox("w_is_wire_extern", first_fn) != 1 || type(first_fn[:name]) != "String" || type(first_fn[:blocks]) != "Array" || type(first_fn[:source_path]) != "String"
      return false
    if ccall_nobox("w_is_wire_extern", last_fn) != 1 || type(last_fn[:name]) != "String" || type(last_fn[:blocks]) != "Array" || type(last_fn[:source_path]) != "String"
      return false
  true

-> incremental_library_cache_seed_finish_strings(mod, finish)
  target = finish[:string_texts]
  if type(target) != "Array" || target.size() < mod[:strings].size()
    return false
  i = 0
  while i < mod[:strings].size()
    if mod[:strings][i][:text] != target[i]
      return false
    i += 1
  while i < target.size()
    id = module_string_constant(mod, target[i])
    if id != i
      return false
    i += 1
  true

# A prefix before the first affected caller or definition keeps its original
# ids. A suffix after a rebuilt class group may need relocation. Only cut
# between complete files and always replay the enclosing startup code.
# No checkpoint is needed on the ordinary exact-library hit.

-> library_dependency_plan(mod, expressions, versions, manifest)
  n = mod[:incremental_library_cache_prefix_count]
  if versions.size() < 2 || env("TUNGSTEN_LIBRARY_PREFIX_CACHE") == "0"
    return nil
  # The index points to an exact, checksummed library object. Never take
  # source versions from the index itself. A race can only cost a hit.
  shape = StringBuffer(4096)
  shape << core_abi_field(mod[:incremental_core_cache_key])
  shape << core_abi_field(mod[:incremental_library_cache_context_hash])
  i = 0
  while i < manifest.size()
    shape << core_abi_field(manifest[i][0])
    i += 1
  paths = []
  starts = {}
  ends = {}
  owners = {}
  plain = {}
  i = 0
  while i < n
    node = expressions[i]
    path = ast_get(node, :source_path)
    if starts[path] == nil
      paths.push(path)
      starts[path] = i
      plain[path] = true
    ends[path] = i + 1
    shape << core_abi_field(path)
    kind = ast_kind(node)
    shape << core_abi_field(kind)
    if kind in (:method_def :fn_def)
      name = node.name
      shape << core_abi_field(name)
      if owners[name] == nil
        owners[name] = []
      owners[name].push(path)
    else
      # A class/trait can supply implicit operators and synthesized methods.
      # Never resume a prefix across edits in these files.
      plain[path] = false
    i += 1
  # A file can import another file between definitions. Take checkpoints
  # only when all files seen so far are complete.
  cuts = {}
  joins = {}
  last_join = 0
  stride = 1 + n / 8
  early = stride < 8 ? 8 : stride
  limit = 0
  i = 0
  while i < paths.size()
    p = paths[i]
    if starts[p] == limit && limit > 0
      cuts[limit] = true
      # Early class workers tend to be adjacent reopenings. Lower the
      # entire group together, then try to reuse the *following* files.
      # Bound the extra fingerprints even on class-heavy programs.
      if limit <= early && joins.size() < 3 && starts[paths[i - 1]] == limit - 1 && ast_kind(expressions[limit - 1]) == :class_def
        prev = expressions[limit - 1]
        if ast_kind(expressions[limit]) != :class_def || expressions[limit].name != prev.name
          joins[limit] = true
          last_join = limit
    if ends[p] > limit
      limit = ends[p]
    i += 1
  key = wyhash64_hex_string(shape.to_s())
  dir = incremental_library_cache_state[:persistent_dir]
  identity = incremental_library_cache_state[:persistent_identity]
  index_path = dir + "/library-wire-index-v1-" + identity + "-" + key + ".twc"
  {
    index_path: index_path, shape: key, versions: versions, paths: paths,
    starts: starts, ends: ends, cuts: cuts, plain: plain, owners: owners,
    expressions: expressions, checkpoints: [], last: 0, stride: stride,
    joins: joins, last_join: last_join, boundaries: {}, workers: {}, string_uses: []
  }

# Follow the source references, including bodies folded or specialized away
# before a WIRE call exists. A bare variable may be a zero-argument call or
# a function reference. Overloads conservatively depend on every provider.
-> library_dependency_walk(node, names, receivers = false)
  if node == nil
    return nil
  if ccall_nobox("w_is_node_extern", node) == 1
    kid = ccall_nobox("w_node_kind_extern", node)
    if kid == KIND_VAR || (receivers && kid == KIND_SYMBOL)
      names[ccall_nobox("w_ast_intern_str_of", node)] = true
      return nil
    if kid == KIND_CALL && (receivers || ccall_nobox("w_node_field_load", node, 0) == nil)
      names[ccall_nobox("w_node_field_load", node, 1)] = true
    offsets = slab_child_offsets_table[kid]
    if offsets != nil
      i = 0
      while i < offsets.size()
        library_dependency_walk(ccall_nobox("w_node_field_load", node, offsets[i]), names, receivers)
        i += 1
  elsif type(node) == "Array"
    i = 0
    while i < node.size()
      library_dependency_walk(node[i], names, receivers)
      i += 1
  elsif is_ast_node?(node)
    kind = ast_kind(node)
    if kind == :var || (kind == :call && (receivers || node.receiver == nil))
      names[node.name] = true
    if receivers && kind == :symbol
      names[node.value.to_s()] = true
    if kind in (:fastmath_block :strictmath_block :overflow_block)
      library_dependency_walk(node[:body], names, receivers)
    else
      library_dependency_walk(ast_children_nested(node), names, receivers)
  nil

-> library_dependency_cut(plan, previous)
  paths = plan[:paths]
  versions = plan[:versions]
  dirty = {}
  work = []
  i = 0
  while i < paths.size()
    p = paths[i]
    if previous[p] != versions[p]
      if i == 0 || plan[:plain][p] != true
        return 0
      dirty[p] = true
      work.push(p)
    i += 1
  if work.size() == 0
    return 0
  # Build reverse edges only for an edit with a compatible old graph.
  incoming = {}
  expressions = plan[:expressions]
  i = 0
  while i < paths.size()
    path = paths[i]
    if dirty[path] != true
      names = {}
      j = plan[:starts][path]
      while j < plan[:ends][path]
        if ast_get(expressions[j], :source_path) == path
          library_dependency_walk(expressions[j], names)
        j += 1
      refs = names.keys()
      j = 0
      while j < refs.size()
        providers = plan[:owners][refs[j]]
        if providers != nil
          k = 0
          while k < providers.size()
            provider = providers[k]
            if provider != path
              if incoming[provider] == nil
                incoming[provider] = []
              incoming[provider].push(path)
            k += 1
        j += 1
    i += 1
  cut = expressions.size()
  while work.size() > 0
    path = work.pop()
    if plan[:starts][path] < cut
      cut = plan[:starts][path]
    callers = incoming[path]
    if callers != nil
      i = 0
      while i < callers.size()
        parent = callers[i]
        if dirty[parent] != true
          dirty[parent] = true
          work.push(parent)
        i += 1
  cut

# Restrict a suffix hit to body edits in ordinary instance methods. Keep
# constructors, operators, accessors, defaults and overloads in the fixed
# part of the fingerprint. A file containing startup code is never a worker.
-> library_worker_fingerprint(node)
  if node.type_params != nil || node.superclass != nil || node.body == nil
    return nil
  fixed = StringBuffer(512)
  fixed << core_abi_field(node.name)
  fixed << core_abi_field(ast_get(node, :class_role))
  methods = {}
  body = node.body
  i = 0
  while i < body.size()
    child = body[i]
    if ast_kind(child) == :method_def
      name = child.name
      if methods[name] != nil
        return nil
      ordinary = name.byte_at(0) >= 97 && name.byte_at(0) <= 122 && !name.ends_with?("=")
      implicit = name in ("new" "call" "each" "to_s" "inspect" "hash" "eql?" "method_missing")
      if ordinary && !implicit && child.is_class_method != true && ast_get(child, :typed_overload) != true
        fixed << core_abi_field(incremental_library_cache_definition_row(child, node.name))
        fixed << core_abi_field(ast_canonical_value(child.params))
        fixed << core_abi_field(ast_canonical_value(ast_get(child, :type_hints)))
        methods[name] = wyhash64_hex_string(ast_canonical_value(child.body))
      else
        fixed << core_abi_field(ast_to_canonical(child))
    elsif ast_kind(child) == :call && child.name in ("ro" "rw")
      fixed << core_abi_field(ast_to_canonical(child))
    else
      return nil
    i += 1
  {fixed: wyhash64_hex_string(fixed.to_s()), methods: methods}

-> library_worker_collect(plan, previous)
  i = 0
  while i < plan[:paths].size()
    path = plan[:paths][i]
    start = plan[:starts][path]
    if start >= plan[:last_join]
      break
    node = plan[:expressions][start]
    if plan[:ends][path] == start + 1 && ast_kind(node) == :class_def
      if previous != nil && type(previous[:workers]) == "Hash" && previous[:versions][path] == plan[:versions][path]
        plan[:workers][path] = previous[:workers][path]
      else
        plan[:workers][path] = library_worker_fingerprint(node)
    i += 1
  nil

# The anchor is immutable. Check *all* differences from it, including past
# edits that have not been published as a new graph. A named call anywhere
# in the skipped source can depend on a body before a WIRE call even exists.
-> library_prepare_suffix(plan, entry, n)
  if type(entry[:boundaries]) != "Hash" || type(entry[:workers]) != "Hash"
    return nil
  changed = {}
  last = 0
  i = 0
  while i < plan[:paths].size()
    path = plan[:paths][i]
    if plan[:versions][path] != entry[:versions][path]
      old = entry[:workers][path]
      fresh = plan[:workers][path]
      if fresh == nil || type(old) != "Hash" || old[:fixed] != fresh[:fixed] || type(old[:methods]) != "Hash"
        return nil
      names = fresh[:methods].keys()
      if old[:methods].size() != names.size()
        return nil
      j = 0
      while j < names.size()
        name = names[j]
        if old[:methods][name] != fresh[:methods][name]
          changed[name] = true
        j += 1
      last = plan[:ends][path]
    i += 1
  if changed.size() == 0
    return nil
  while last < plan[:last_join] && plan[:joins][last] != true
    last += 1
  if plan[:joins][last] != true || type(entry[:boundaries][last]) != "Hash"
    return nil
  refs = {}
  i = last
  while i < n
    library_dependency_walk(plan[:expressions][i], refs, true)
    i += 1
  names = changed.keys()
  i = 0
  while i < names.size()
    if refs[names[i]] == true
      return nil
    i += 1
  plan[:suffix_start] = last
  plan[:suffix] = entry
  nil

# Replay the suffix's interning requests against the freshly lowered prefix.
# Use only the old ids as keys. Equal text in the new prefix may have an
# entirely different number. A removed prefix literal must not leave a hole.
-> library_suffix_strings(mod, entry, old, texts)
  target = entry[:finish][:string_texts]
  ids = entry[:string_uses]
  i = old[:use_start]
  if type(ids) != "Array" || type(i) != "Int" || i < 0 || i > ids.size()
    return nil
  remap = {}
  while i < ids.size()
    id = ids[i]
    if type(id) != "Int" || id < 0 || id >= target.size()
      return nil
    if remap[id] == nil
      text = target[id]
      fresh = mod[:string_ids_by_text][text]
      if fresh == nil
        fresh = texts.size()
        texts.push(text)
      remap[id] = fresh
    i += 1
  remap

# Only mutate the private graph read for this candidate. Validate the
# site ranges and string references before publishing anything to mod.
-> library_relocate_suffix(mod, entry, old, point, count, texts)
  finish = entry[:finish]
  counters = finish[:counters]
  if type(old[:ic]) != "Int" || type(old[:call]) != "Int" || type(old[:strings]) != "Int"
    return false
  if old[:ic] < 0 || old[:ic] > counters[:next_ic] || old[:call] < 0 || old[:call] > counters[:next_call_site]
    return false
  if old[:strings] < 0 || old[:strings] > finish[:string_texts].size() || type(old[:strings_hash]) != "String"
    return false
  ic_delta = point[:ic] - old[:ic]
  call_delta = point[:call] - old[:call]
  string_delta = point[:strings] - old[:strings]
  remap = nil
  if string_delta != 0 || point[:strings_hash] != old[:strings_hash]
    remap = library_suffix_strings(mod, entry, old, texts)
    if remap == nil
      return false
  if remap == nil && ic_delta == 0 && call_delta == 0
    return true
  functions = entry[:functions]
  fi = count
  ics = 0
  calls = 0
  while fi < functions.size()
    blocks = functions[fi][:blocks]
    bi = 0
    while bi < blocks.size()
      instructions = blocks[bi][:instructions]
      ii = 0
      while ii < instructions.size()
        inst = instructions[ii]
        op = wire_kind(inst)
        if op == :call_method_i64
          id = wire_get(inst, :ic_id)
          if id != nil
            if id < old[:ic] || id >= counters[:next_ic]
              return false
            ics += 1
            if ic_delta != 0
              wire_set(inst, :ic_id, id + ic_delta)
        elsif op == :call_direct_i64
          id = wire_get(inst, :loc_site_id)
          if id != nil
            if id < old[:call] || id >= counters[:next_call_site]
              return false
            calls += 1
            if call_delta != 0
              wire_set(inst, :loc_site_id, id + call_delta)
        elsif remap != nil && !incremental_core_cache_rewrite_inst_strings(inst, remap)
          return false
        ii += 1
      bi += 1
    fi += 1
  # Leave interleaved allocations outside cached functions to fresh lowering.
  if ics != counters[:next_ic] - old[:ic] || calls != counters[:next_call_site] - old[:call]
    if env("TUNGSTEN_LIBRARY_FILE_PROFILE") == "1"
      << "  library sites incomplete ic=" + ics.to_s() + "/" + (counters[:next_ic] - old[:ic]).to_s() + " calls=" + calls.to_s() + "/" + (counters[:next_call_site] - old[:call]).to_s()
    return false
  if remap != nil
    finish[:string_texts] = texts
  # Subsequent driver code must allocate after the translated suffix.
  counters[:next_ic] = counters[:next_ic] + ic_delta
  counters[:next_call_site] = counters[:next_call_site] + call_delta
  if env("TUNGSTEN_LIBRARY_FILE_PROFILE") == "1"
    << "  library relocation strings=" + string_delta.to_s() + " ic=" + ic_delta.to_s() + " calls=" + call_delta.to_s() + " sites=" + ics.to_s() + "/" + calls.to_s()
  true

# Keep the relocatable fields separate. The rest of the module state must
# still match exactly, including block, bigint, reuse and fusion counters.
-> library_suffix_checkpoint(mod, plan, completed)
  count = mod[:functions].size() - mod[:incremental_library_cache_start_function_count]
  state = incremental_library_cache_context_snapshot(mod)
  boundary = incremental_library_cache_capture_boundary(mod)
  texts = boundary[:string_texts]
  counters = boundary[:counters]
  point = {
    strings: texts.size(), strings_hash: incremental_library_cache_digest(texts),
    ic: counters[:next_ic], call: counters[:next_call_site],
    use_start: plan[:string_uses].size()
  }
  boundary[:string_texts] = nil
  counters[:next_ic] = nil
  counters[:next_call_site] = nil
  digest = incremental_library_cache_digest([count, state, boundary])
  if env("TUNGSTEN_LIBRARY_FILE_PROFILE") == "1"
    << "  library boundary " + completed.to_s() + " size " + count.to_s() + " digest " + digest.to_s() + " strings=" + point[:strings].to_s() + " ic=" + point[:ic].to_s() + " calls=" + point[:call].to_s()
  if digest == nil || point[:strings_hash] == nil
    return false
  point[:digest] = digest
  plan[:boundaries][completed] = point
  mod[:library_string_trace] = {ids: plan[:string_uses], seen: {}}
  if plan[:suffix_start] != completed
    return false
  entry = plan[:suffix]
  functions = entry[:functions]
  old = entry[:boundaries][completed]
  if old[:digest] != digest || count >= functions.size()
    return false
  restored = {}
  i = 0
  while i < plan[:paths].size()
    path = plan[:paths][i]
    if plan[:starts][path] >= completed
      restored[path] = true
    i += 1
  i = 0
  while i < functions.size()
    fn = functions[i]
    if i < count
      live = mod[:functions][mod[:incremental_library_cache_start_function_count] + i]
      if fn[:source_path] != live[:source_path] || fn[:name] != live[:name] || restored[fn[:source_path]] == true
        return false
    elsif restored[fn[:source_path]] != true
      return false
    i += 1
  if !library_relocate_suffix(mod, entry, old, point, count, texts)
    return false
  mod[:library_string_trace] = nil
  if !incremental_library_cache_seed_finish_strings(mod, entry[:finish])
    return false
  i = count
  while i < functions.size()
    mod[:functions].push(functions[i])
    i += 1
  mod[:library_dependency_plan] = nil
  mod[:library_restored_paths] = restored
  mod[:library_restored_count] = functions.size() - count
  mod[:library_suffix_start] = completed
  mod[:incremental_library_cache_entry] = entry
  mod[:incremental_library_cache_function_count] = mod[:library_restored_count]
  mod[:incremental_library_cache_file_count] = restored.size()
  mod[:incremental_library_cache_status] = :hit
  incremental_library_cache_state[:hits] = incremental_library_cache_state[:hits] + 1
  true

# Copy mutable state at a bounded number of boundaries. The functions and
# string texts themselves are stored once in the complete library graph.
-> library_dependency_checkpoint(mod, plan, completed)
  if completed <= plan[:last] || completed >= mod[:incremental_library_cache_prefix_count]
    return nil
  if plan[:cuts][completed] != true || (plan[:last] > 0 && completed - plan[:last] < plan[:stride])
    return nil
  size = mod[:functions].size() - mod[:incremental_library_cache_start_function_count]
  if size <= 0
    return nil
  state = incremental_library_cache_capture_state(mod)
  # Hash slots and appended array elements can change in subsequent files.
  # Keep the historical values separate from the live mutable module.
  state = ast_deep_clone(state)
  finish = incremental_library_cache_capture_boundary(mod)
  finish[:string_count] = finish[:string_texts].size()
  finish[:string_texts] = nil
  if env("TUNGSTEN_LIBRARY_FILE_PROFILE") == "1"
    << "  library checkpoint " + completed.to_s() + " size " + size.to_s()
  plan[:checkpoints].push({completed: completed, function_count: size, state: state, finish: finish})
  plan[:last] = completed
  nil

-> library_dependency_resume(mod, plan)
  index = ccall("w_core_cache_read", plan[:index_path])
  if type(index) != "Hash" || index[:shape] != plan[:shape] || type(index[:key]) != "String" || index[:key] == mod[:incremental_library_cache_key]
    return nil
  entry = ccall("w_core_cache_read", incremental_library_cache_persistent_path(index[:key]))
  if !incremental_library_cache_entry_valid?(entry, mod, index[:key]) || entry[:shape] != plan[:shape] || entry[:start_hash] != mod[:incremental_library_cache_start_hash] || entry[:start_function_count] != mod[:functions].size()
    return nil
  if type(entry[:versions]) != "Hash" || type(entry[:checkpoints]) != "Array"
    return nil
  cut = library_dependency_cut(plan, entry[:versions])
  points = entry[:checkpoints]
  i = 0
  while i < points.size()
    if type(points[i]) != "Hash" || type(points[i][:completed]) != "Int"
      return nil
    if points[i][:completed] > cut
      break
    if plan[:cuts][points[i][:completed]] != true
      return nil
    i += 1
  if env("TUNGSTEN_LIBRARY_FILE_PROFILE") == "1"
    << "  library invalidation before expression " + cut.to_s() + ", checkpoints " + i.to_s() + "/" + points.size().to_s()
  if i == 0
    if plan[:joins].size() > 0
      plan[:candidate] = entry
    return nil
  kept = i
  point = points[i - 1]
  finish = point[:finish]
  count = point[:function_count]
  if type(count) != "Int" || type(finish) != "Hash" || type(finish[:string_count]) != "Int" || type(finish[:counters]) != "Hash" || type(point[:state]) != "Hash"
    return nil
  if count < 1 || count > entry[:functions].size() || finish[:string_count] > entry[:finish][:string_texts].size()
    return nil
  restored = {}
  i = 0
  while i < plan[:paths].size() && plan[:starts][plan[:paths][i]] < point[:completed]
    restored[plan[:paths][i]] = true
    i += 1
  i = 0
  while i < count
    if restored[entry[:functions][i][:source_path]] != true
      return nil
    i += 1
  texts = []
  i = 0
  while i < finish[:string_count]
    texts.push(entry[:finish][:string_texts][i])
    i += 1
  finish[:string_texts] = texts
  if !incremental_library_cache_seed_finish_strings(mod, finish)
    return nil
  finish[:string_texts] = nil
  i = 0
  while i < count
    mod[:functions].push(entry[:functions][i])
    i += 1
  plan[:checkpoints] = points.slice(0, kept)
  plan[:last] = point[:completed]
  plan[:resume] = point
  mod[:library_restored_paths] = restored
  mod[:library_restored_count] = count
  nil

-> incremental_library_cache_begin(mod)
  if mod[:incremental_library_cache_status] != :prepared
    return nil
  start = incremental_library_cache_capture_boundary(mod)
  start_hash = incremental_library_cache_digest(start)
  if start_hash == nil
    return incremental_library_cache_set_bypass(mod, "the Core boundary cannot be fingerprinted")
  mod[:incremental_library_cache_start_hash] = start_hash
  mod[:incremental_library_cache_start_function_count] = mod[:functions].size()

  path = mod[:incremental_library_cache_path]
  load_started_at = clock()
  entry = ccall("w_core_cache_read", path)
  mod[:incremental_library_cache_load_seconds] = clock() - load_started_at
  inputs = mod[:library_dependency_inputs]
  mod[:library_dependency_inputs] = nil
  if !incremental_library_cache_entry_valid?(entry, mod, mod[:incremental_library_cache_key])
    plan = library_dependency_plan(mod, inputs[0], inputs[1], inputs[2])
    if plan != nil
      library_dependency_resume(mod, plan)
      mod[:incremental_library_cache_load_seconds] = clock() - load_started_at
      if mod[:library_startup_tail] == true && plan[:resume] != nil
        # The loaded checkpoint owns its maps. Finish replay there and
        # lower the remainder normally, leaving the on-disk graph intact.
        # This avoids cloning all checkpoints and writing the whole library
        # again on every body edit in a large launcher.
        mod[:incremental_library_cache_prefix_count] = plan[:last]
        mod[:incremental_library_cache_entry] = plan[:resume]
        mod[:incremental_library_cache_function_count] = mod[:library_restored_count]
        mod[:incremental_library_cache_file_count] = mod[:library_restored_paths].size()
        mod[:incremental_library_cache_status] = :hit
        incremental_library_cache_state[:hits] = incremental_library_cache_state[:hits] + 1
        return nil
      if plan[:joins].size() > 0
        library_worker_collect(plan, plan[:candidate])
        if plan[:candidate] != nil
          library_prepare_suffix(plan, plan[:candidate], mod[:incremental_library_cache_prefix_count])
          plan[:candidate] = nil
      mod[:library_dependency_plan] = plan
    mod[:incremental_library_cache_status] = :miss
    return nil
  if entry[:start_hash] != start_hash || entry[:start_function_count] != mod[:functions].size()
    mod[:incremental_library_cache_status] = :miss
    mod[:incremental_library_cache_reason] = "the warm Core boundary changed"
    return nil
  if !incremental_library_cache_seed_finish_strings(mod, entry[:finish])
    mod[:incremental_library_cache_status] = :miss
    mod[:incremental_library_cache_reason] = "the cached string boundary changed"
    return nil

  functions = entry[:functions]
  i = 0
  while i < functions.size()
    mod[:functions].push(functions[i])
    i += 1
  mod[:incremental_library_cache_entry] = entry
  mod[:incremental_library_cache_hit] = true
  mod[:library_restored_paths] = mod[:incremental_library_cache_paths]
  mod[:incremental_library_cache_function_count] = functions.size()
  mod[:incremental_library_cache_string_count] = entry[:finish][:string_texts].size()
  mod[:incremental_library_cache_status] = :hit
  incremental_library_cache_state[:hits] = incremental_library_cache_state[:hits] + 1
  nil

-> incremental_library_cache_skip_definition?(mod, definition_path)
  mod[:library_restored_paths] != nil && mod[:library_restored_paths][definition_path] == true

-> incremental_library_cache_apply_finish(mod, entry)
  finish = entry[:finish]
  fields = incremental_library_cache_counter_fields()
  i = 0
  while i < fields.size()
    field = fields[i]
    current = mod[field]
    if current == nil
      current = 0
    target = finish[:counters][field]
    if target == nil || current > target
      raise "incremental library counter mismatch for " + field.to_s()
    mod[field] = target
    i += 1
  state = entry[:state]
  fields = incremental_library_cache_state_fields()
  i = 0
  while i < fields.size()
    field = fields[i]
    mod[field] = state[field]
    i += 1
  nil

-> incremental_library_cache_collect_functions(mod)
  functions = []
  paths = mod[:incremental_library_cache_paths]
  start = mod[:incremental_library_cache_start_function_count]
  if start == nil
    return nil
  i = start
  while i < mod[:functions].size()
    func = mod[:functions][i]
    if func[:is_toplevel] == true || paths[func[:source_path]] != true
      return nil
    functions.push(func)
    i += 1
  functions

-> incremental_library_cache_finish(mod)
  if mod[:incremental_library_cache_finished] == true
    return nil
  status = mod[:incremental_library_cache_status]
  if !(status in (:hit :miss))
    return nil
  mod[:incremental_library_cache_finished] = true
  mod[:library_string_trace] = nil
  if status == :hit
    incremental_library_cache_apply_finish(mod, mod[:incremental_library_cache_entry])
    return nil

  # Count a miss only once the opportunity to restore a suffix has passed.
  incremental_library_cache_state[:misses] = incremental_library_cache_state[:misses] + 1
  functions = incremental_library_cache_collect_functions(mod)
  if functions == nil
    mod[:incremental_library_cache_reason] = "a library definition produced a function with external provenance"
    return nil
  if functions.size() == 0
    mod[:incremental_library_cache_reason] = "the library cohort produced no WIRE functions"
    return nil
  finish = incremental_library_cache_capture_boundary(mod)
  mod[:incremental_library_cache_string_count] = finish[:string_texts].size()
  entry = {
    version: "library-wire-v1",
    key: mod[:incremental_library_cache_key],
    core_key: mod[:incremental_core_cache_key],
    core_abi_hash: mod[:incremental_core_cache_entry][:core_abi_hash],
    context_hash: mod[:incremental_library_cache_context_hash],
    start_hash: mod[:incremental_library_cache_start_hash],
    start_function_count: mod[:incremental_library_cache_start_function_count],
    finish: finish,
    state: incremental_library_cache_capture_state(mod),
    functions: functions,
    function_count: functions.size(),
    file_count: mod[:incremental_library_cache_file_count]
  }
  plan = mod[:library_dependency_plan]
  mod[:library_dependency_plan] = nil
  if plan != nil
    entry[:shape] = plan[:shape]
    entry[:versions] = plan[:versions]
    entry[:checkpoints] = plan[:checkpoints]
    entry[:boundaries] = plan[:boundaries]
    entry[:string_uses] = plan[:string_uses]
    entry[:workers] = plan[:workers]
  if ccall("w_core_cache_write", mod[:incremental_library_cache_path], entry) == true
    if plan != nil && (plan[:checkpoints].size() > 0 || plan[:boundaries].size() > 0)
      ccall("w_core_cache_write", plan[:index_path], {key: entry[:key], shape: plan[:shape]})
    mod[:incremental_library_cache_stored] = true
    mod[:incremental_library_cache_function_count] = functions.size()
    incremental_library_cache_state[:stores] = incremental_library_cache_state[:stores] + 1
  nil

-> incremental_library_cache_maybe_finish(ctx, statements, completed)
  target = ctx[:incremental_library_cache_statements]
  if target == nil || wvalue_bits(target) != wvalue_bits(statements)
    return nil
  prefix_count = ctx[:incremental_library_cache_prefix_count]
  if prefix_count != nil && completed >= prefix_count
    incremental_library_cache_finish(ctx[:mod])
  elsif prefix_count != nil
    mod = ctx[:mod]
    plan = mod[:library_dependency_plan]
    if plan != nil
      if completed > plan[:last] && plan[:joins][completed] == true && library_suffix_checkpoint(mod, plan, completed)
        return nil
      if plan[:resume] != nil && completed == plan[:last]
        # The same historical checkpoint can be published again. Keep its
        # maps separate from those mutated by lowering the remaining files.
        incremental_library_cache_apply_finish(mod, ast_deep_clone(plan[:resume]))
        plan[:resume] = nil
      else
        library_dependency_checkpoint(mod, plan, completed)
  nil

-> incremental_library_cache_verbose_text(mod)
  status = mod[:incremental_library_cache_status]
  if status == :hit
    if mod[:library_suffix_start] != nil
      return "  library WIRE cache: reused suffix (functions=" + mod[:library_restored_count].to_s() + ", files=" + mod[:library_restored_paths].size().to_s() + ", after=" + mod[:library_suffix_start].to_s() + ")"
    if mod[:library_restored_count] != nil
      return "  library WIRE cache: resumed " + mod[:library_restored_count].to_s() + " functions from " + mod[:library_restored_paths].size().to_s() + " files"
    return "  library WIRE cache: hit " + mod[:incremental_library_cache_key] + " (" + mod[:incremental_library_cache_function_count].to_s() + " functions, " + mod[:incremental_library_cache_file_count].to_s() + " files)"
  if status == :miss
    suffix = mod[:incremental_library_cache_stored] == true ? ", disk stored" : ""
    if mod[:library_restored_count] != nil
      suffix += ", resumed " + mod[:library_restored_count].to_s() + " functions from " + mod[:library_restored_paths].size().to_s() + " files"
    count = mod[:incremental_library_cache_function_count]
    if count == nil
      count = 0
    return "  library WIRE cache: miss " + mod[:incremental_library_cache_key] + " (" + count.to_s() + " functions" + suffix + ")"
  reason = mod[:incremental_library_cache_reason]
  if reason == nil
    reason = "not eligible"
  "  library WIRE cache: bypass (" + reason + ")"

-> incremental_library_cache_file_profile_text(mod)
  if env("TUNGSTEN_LIBRARY_FILE_PROFILE") != "1" || mod[:library_reachability_paths] == nil
    return nil
  rows = {}
  i = 0
  while i < mod[:functions].size()
    func = mod[:functions][i]
    path = func[:source_path]
    if mod[:library_reachability_paths][path] == true
      row = rows[path]
      if row == nil
        row = {functions: 0, blocks: 0, instructions: 0}
        rows[path] = row
      row[:functions] = row[:functions] + 1
      row[:blocks] = row[:blocks] + func[:blocks].size()
      bi = 0
      while bi < func[:blocks].size()
        row[:instructions] = row[:instructions] + func[:blocks][bi][:instructions].size()
        bi += 1
    i += 1
  paths = rows.keys().sort()
  out = StringBuffer(paths.size() * 96)
  i = 0
  while i < paths.size()
    path = paths[i]
    row = rows[path]
    if i > 0
      out << "\n"
    out << "  library file: "
    out << path
    out << " ("
    out << row[:functions].to_s()
    out << " functions, "
    out << row[:blocks].to_s()
    out << " blocks, "
    out << row[:instructions].to_s()
    out << " instructions)"
    i += 1
  out.to_s()
