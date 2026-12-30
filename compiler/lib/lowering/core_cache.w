# Lowered Core cache — retain post-mid-end Core WIRE across compile-batch
# members and reconstruct the same immutable graph in later compiler
# processes, while every entry program gets a fresh main/user overlay.
# Programs that do not satisfy the checked stable-Core contract keep the
# ordinary monolithic path.

incremental_core_cache_state = {
  entries: {},
  digest_memo: {},
  retain_mark: 0,
  persistent_dir: nil,
  persistent_identity: nil,
  hits: 0,
  misses: 0,
  stores: 0,
  disk_hits: 0,
  disk_misses: 0,
  disk_stores: 0
}

-> incremental_core_cache_configure_persistent(dir, identity)
  incremental_core_cache_state[:persistent_dir] = dir
  incremental_core_cache_state[:persistent_identity] = identity
  nil

-> incremental_core_cache_persistent_path(key)
  dir = incremental_core_cache_state[:persistent_dir]
  identity = incremental_core_cache_state[:persistent_identity]
  if dir == nil || identity == nil
    return nil
  dir + "/core-wire-" + identity + "-" + key + ".twc"

-> incremental_core_cache_entry_valid?(entry, key)
  if type(entry) != "Hash" || entry[:key] != key || type(entry[:core_abi_hash]) != "String"
    return false
  if type(entry[:functions]) != "Array" || type(entry[:strings]) != "Array" || type(entry[:name_map]) != "Hash" || type(entry[:fn_hashes]) != "Hash" || type(entry[:counter_prefix]) != "Hash" || type(entry[:core_cvar_globals]) != "Array"
    return false
  i = 0
  while i < entry[:strings].size()
    item = entry[:strings][i]
    if type(item) != "Hash" || item[:id] != i || type(item[:text]) != "String"
      return false
    i += 1
  n_core_fns = entry[:functions].size()
  if n_core_fns > 0
    first_fn = entry[:functions][0]
    last_fn = entry[:functions][n_core_fns - 1]
    if ccall_nobox("w_is_wire_extern", first_fn) != 1 || type(first_fn[:name]) != "String" || type(first_fn[:original_name]) != "String" || type(first_fn[:params]) != "Array" || type(first_fn[:extra_params]) != "Array" || type(first_fn[:return_type]) != "String" || type(first_fn[:blocks]) != "Array" || type(first_fn[:dynamic_method_calls]) != "Array" || type(first_fn[:dynamic_method_call_keys]) != "Hash"
      return false
    if ccall_nobox("w_is_wire_extern", last_fn) != 1 || type(last_fn[:name]) != "String" || type(last_fn[:original_name]) != "String" || type(last_fn[:params]) != "Array" || type(last_fn[:extra_params]) != "Array" || type(last_fn[:return_type]) != "String" || type(last_fn[:blocks]) != "Array" || type(last_fn[:dynamic_method_calls]) != "Array" || type(last_fn[:dynamic_method_call_keys]) != "Hash"
      return false
  true

# Keep the cache key independent of loader/autoload traversal order. Use an
# explicit lexical Shellsort here: the generic Core Array#sort may select
# different native algorithms across compiler modes, while this is called on
# both small file closures and multi-thousand-row library definition/hash sets.
-> incremental_core_cache_sort_strings(values)
  n = values.size()
  if n <= 1
    return values
  gaps = [1750, 701, 301, 132, 57, 23, 10, 4, 1]
  gi = 0
  while gi < 9
    gap = gaps[gi]
    i = gap
    while i < n
      current = values[i]
      j = i
      while j >= gap && current < values[j - gap]
        values[j] = values[j - gap]
        j -= gap
      values[j] = current
      i += 1
    gi += 1
  values

-> incremental_core_cache_contracts(expressions)
  found = {protect: false, types: false, methods: false}
  i = 0
  while i < expressions.size()
    name = lowering_contract_name(expressions[i])
    if name == "PROTECT_THE_CORE!"
      found[:protect] = true
    elsif name == "STOP_THE_PRESS!"
      found[:types] = true
    elsif name == "LOCK_THE_DOORS!"
      found[:types] = true
      found[:methods] = true
    i += 1
  found

-> incremental_core_cache_file_digest(path, mtime, ctime, size)
  memo = incremental_core_cache_state[:digest_memo][path]
  if memo != nil && memo[:mtime] == mtime && memo[:ctime] == ctime && memo[:size] == size
    return memo[:digest]
  digest = digest_file64(path)
  if digest == nil
    return nil
  text = u64_hex(digest)
  incremental_core_cache_state[:digest_memo][path] = {
    mtime: mtime,
    ctime: ctime,
    size: size,
    digest: text
  }
  text

-> incremental_core_cache_manifest_rows(source_manifest)
  if source_manifest == nil || type(source_manifest) != "Array"
    return nil
  rows = []
  i = 0
  while i < source_manifest.size()
    entry = source_manifest[i]
    if type(entry) != "Array" || entry.size() != 2
      return nil
    path = entry[0]
    rel_path = core_relative_source_path(path)
    if rel_path != nil
      mtime = entry[1]
      stat = file_stat_data(path, true)
      if stat == nil || stat.size() < 13
        return nil
      current_mtime = stat[11]
      size = stat[7]
      ctime = stat[12]
      # The manifest describes the source that was parsed. If the file moved
      # while that parse was in flight, bypass reuse rather than key old AST
      # data with the new on-disk digest.
      if mtime == nil || current_mtime == nil || current_mtime != mtime || size == nil || ctime == nil
        return nil
      digest = incremental_core_cache_file_digest(path, mtime, ctime, size)
      if digest == nil
        return nil
      rows.push(core_abi_field(rel_path) + core_abi_field(mtime) + core_abi_field(ctime) + core_abi_field(size) + core_abi_field(digest))
    i += 1
  if rows.size() == 0
    return nil
  incremental_core_cache_sort_strings(rows)

-> incremental_core_cache_defines_row(build_defines)
  defs = build_defines
  if defs == nil || defs.size() == 0
    defs = parse_build_defines_env()
  keys = defs.keys().sort()
  row = StringBuffer(64 + keys.size() * 24)
  row << core_abi_field(keys.size())
  i = 0
  while i < keys.size()
    row << core_abi_field(keys[i])
    row << core_abi_field(defs[keys[i]])
    i += 1
  row.to_s()

-> incremental_core_cache_env_row(name)
  value = env(name)
  if value == nil
    value = ""
  core_abi_field(name) + core_abi_field(value)

# Is `node` (a top-level program expression when top_level) free of the dynamic
# features that rule out closed-world lowering? `self_eval` is true inside a
# class whose own `eval` method an implicit-self `eval(...)` call reaches.
# `why` (an Array, or nil) receives the first offending node.
-> auto_closed_world_node_safe?(node, top_level, self_eval = false, why = nil)
  if node == nil
    return true
  if type(node) == "Array"
    i = 0
    while i < node.size()
      if !auto_closed_world_node_safe?(node[i], false, self_eval, why)
        return false
      i += 1
    return true
  if !is_ast_node?(node)
    return true
  kind = ast_kind(node)
  if kind in (:class_def :module_def :trait_def)
    if !top_level
      why.push(node) if why != nil
      return false
    body = ast_get(node, :body)
    if body != nil
      own_eval = self_eval || auto_closed_world_defines_eval?(body)
      i = 0
      while i < body.size()
        if !auto_closed_world_node_safe?(body[i], true, own_eval, why)
          return false
        i += 1
    return true
  if kind == :on_guard && top_level
    body = ast_get(node, :body)
    if body != nil
      i = 0
      while i < body.size()
        if !auto_closed_world_node_safe?(body[i], true, self_eval, why)
          return false
        i += 1
    return true
  if kind in (:fn_def :method_def :gpu_kernel_def)
    if !top_level
      why.push(node) if why != nil
      return false
    return auto_closed_world_node_safe?(ast_get(node, :body), false, self_eval, why)
  if kind == :call
    cname = ast_get(node, :name)
    if cname in ("class_eval" "module_eval" "instance_eval")
      why.push(node) if why != nil
      return false
    # A send to another object (e.g. Ruby's coverage.define_method) is an
    # ordinary host method. Its body is checked separately, including any
    # ccall that mutates the host method tables. Keep unqualified definitions
    # conservative. A class can also define its own implicit-self eval.
    if (cname == "eval" || cname == "define_method") && !auto_closed_world_user_call?(node, cname == "eval" && self_eval)
      why.push(node) if why != nil
      return false
    if ast_get(node, :receiver) == nil && cname in ("ccall" "ccall_nobox" "ccall_rawargs")
      cargs = ast_get(node, :args)
      if cargs != nil && cargs.size() > 0 && is_ast_node?(cargs[0]) && ast_kind(cargs[0]) == :string
        target = ast_get(cargs[0], :value)
        if target != nil && (target.starts_with?("w_class_add_") || target.starts_with?("w_define_") || target.starts_with?("w_eval"))
          why.push(node) if why != nil
          return false
  children = ast_children_nested(node)
  i = 0
  while i < children.size()
    if !auto_closed_world_node_safe?(children[i], false, self_eval, why)
      return false
    i += 1
  true

# Does a class body define an instance method named `eval`?
-> auto_closed_world_defines_eval?(body)
  i = 0
  while i < body.size()
    d = body[i]
    if is_ast_node?(d) && ast_kind(d) == :method_def && ast_get(d, :name) == "eval"
      return true
    i += 1
  false

-> auto_closed_world_user_call?(node, self_defined)
  recv = ast_get(node, :receiver)
  if recv == nil || (is_ast_node?(recv) && ast_kind(recv) == :self_ref)
    return self_defined
  true

# TUNGSTEN_EXPLAIN_CLOSED_WORLD=1: say on stderr why a program is not lowered
# closed-world (its untyped calls then keep dynamic dispatch).
-> auto_closed_world_explain(why_text)
  if env("TUNGSTEN_EXPLAIN_CLOSED_WORLD") == "1"
    ccall("w_eputs", "closed-world lowering off: " + why_text)
  false

-> auto_closed_world_node_where(top, node)
  where = ast_get(top, :source_path)
  where = "?" if where == nil
  line = is_ast_node?(node) ? node.line : nil
  where = where + ":" + line.to_s() if line != nil
  where + " (" + ast_kind(node).to_s() + (is_ast_node?(node) && ast_get(node, :name) != nil ? " " + ast_get(node, :name).to_s() : "") + ")"

-> auto_closed_world_enabled?(ast)
  if env("TUNGSTEN_AUTO_CLOSED_WORLD") == "0" || ast == nil || ast.expressions == nil
    return false
  c_inc = env("TUNGSTEN_C_INCLUDES")
  if c_inc != nil && c_inc != ""
    return auto_closed_world_explain("TUNGSTEN_C_INCLUDES is set")
  expressions = ast.expressions
  contracts = incremental_core_cache_contracts(expressions)
  if contracts[:protect] || contracts[:types] || contracts[:methods]
    return false
  core_keys = {}
  has_core = false
  i = 0
  while i < expressions.size()
    node = expressions[i]
    key = lowering_definition_key(node)
    if key != nil && definition_from_core?(node)
      core_keys[key] = true
      has_core = true
    i += 1
  if !has_core
    return false
  # Explaining lists every offending top-level expression, not just the first.
  explain = env("TUNGSTEN_EXPLAIN_CLOSED_WORLD") == "1"
  safe = true
  i = 0
  while i < expressions.size()
    node = expressions[i]
    key = lowering_definition_key(node)
    if key != nil && !definition_from_core?(node) && core_keys[key] == true
      return false if !explain
      safe = auto_closed_world_explain("the program redefines core's " + key + " at " + auto_closed_world_node_where(node, node))
    why = explain ? [] : nil
    if !definition_from_core?(node) && !auto_closed_world_node_safe?(node, true, false, why)
      return false if !explain
      safe = auto_closed_world_explain(why.size() > 0 ? auto_closed_world_node_where(node, why[0]) : auto_closed_world_node_where(node, node))
    i += 1
  safe

-> incremental_core_cache_prepare(ast, source_manifest, fast_mode, build_defines, math_mode, no_static_slab, release_mode, freezes, auto_closed_world = false)
  retain_mark = incremental_core_cache_state[:retain_mark]
  disabled = env("TUNGSTEN_CORE_LOWER_CACHE") == "0"
  if disabled || ast == nil || ast.expressions == nil
    return {enabled: false, retain_mark: retain_mark, reason: "disabled or missing AST"}

  contracts = incremental_core_cache_contracts(ast.expressions)
  if contracts[:protect] != true && !auto_closed_world
    return {enabled: false, retain_mark: retain_mark, reason: "PROTECT_THE_CORE! is absent"}

  rows = incremental_core_cache_manifest_rows(source_manifest)
  if rows == nil
    return {enabled: false, retain_mark: retain_mark, reason: "Core closure manifest is unavailable"}

  key_text = StringBuffer(rows.size() * 96 + 256)
  # v3 excludes user receivers of Core traits. Earlier snapshots could
  # retain a previous program's methods in the shared Core cohort.
  key_text << "lowered-core-v3\n"
  i = 0
  while i < rows.size()
    key_text << rows[i]
    key_text << "\n"
    i += 1
  key_text << core_abi_field(fast_mode)
  key_text << core_abi_field(math_mode)
  key_text << core_abi_field(no_static_slab)
  key_text << core_abi_field(wire_target[:cinder_arm64])
  key_text << core_abi_field(wire_target[:arm64])
  # The same -mcpu can select different source bodies through an `on`
  # guard, including on Cinder where LLVM tuning flags are always false.
  target = detect_target()
  key_text << core_abi_field(target[:os])
  key_text << core_abi_field(target[:arch])
  key_text << core_abi_field("features=" + target[:features].join(","))
  key_text << core_abi_field(wire_target[:llvm_apple_m3_max])
  key_text << core_abi_field(release_mode)
  key_text << core_abi_field(freezes)
  key_text << core_abi_field(contracts[:types] || auto_closed_world)
  key_text << core_abi_field(contracts[:methods] || auto_closed_world)
  key_text << incremental_core_cache_defines_row(build_defines)
  # Embedders may perform several compiles in one process while changing
  # tuning variables between calls. Include every switch that can affect
  # lowered Core WIRE, its post-pass shape, or its stable symbol names.
  lowering_env = [
    "TUNGSTEN_BOUNDS_CHECKS",
    "TUNGSTEN_BACKEND",
    "TUNGSTEN_LOOP_LANES",
    "TUNGSTEN_REVERSE_LOOPS",
    "TUNGSTEN_FLOAT_PARAMS",
    "TUNGSTEN_UNROLL_LOOPS",
    "TUNGSTEN_PARAM_INFER",
    "TUNGSTEN_FREE",
    "TUNGSTEN_DEMOTE_TOP_LEVEL",
    "TUNGSTEN_CARRY_UNROLL",
    "TUNGSTEN_BIGINT_LITERAL_CACHE",
    "TUNGSTEN_BIGINT_DEST_OPS",
    "TUNGSTEN_BIGINT_MUTATE_UNIQUE",
    "TUNGSTEN_BIGINT_SUB_DEST",
    "TUNGSTEN_BIGINT_ADDMUL_FUSION",
    "TUNGSTEN_BIGINT_MOD_RING_FUSION",
    "TUNGSTEN_BIGINT_SMALL_MUT",
    "TUNGSTEN_BIGINT_MOD_POW2",
    "TUNGSTEN_BIGINT_DIV_POW2",
    "TUNGSTEN_BIGINT_SQR_MUT",
    "TUNGSTEN_BIGINT_MOD_MUT",
    "TUNGSTEN_BIGINT_BITWISE_MUT",
    "TUNGSTEN_BIGINT_SHIFT_MUT",
    "TUNGSTEN_BIGINT_CMP0",
    "TUNGSTEN_SYMBOL_PREFIX_HEX",
    "TUNGSTEN_SERVICE_BINDINGS",
    "TUNGSTEN_TARGET",
    "TUNGSTEN_CPU",
    "TUNGSTEN_CROSS_TARGET",
    "TUNGSTEN_MARCH_ARGS"
  ]
  i = 0
  while i < lowering_env.size()
    key_text << incremental_core_cache_env_row(lowering_env[i])
    i += 1
  key_text << core_abi_field(w_ast_schema_hash_tungsten())

  key = wyhash64_hex_string(key_text.to_s())
  report = env("TUNGSTEN_CORE_CACHE_KEY_REPORT")
  if report != nil && report != ""
    write_file(report + "." + key, key_text.to_s())
  entry = incremental_core_cache_state[:entries][key]
  persistent_status = :memory
  load_seconds = 0
  if entry == nil
    persistent_path = incremental_core_cache_persistent_path(key)
    if persistent_path != nil
      load_started_at = clock()
      loaded = ccall("w_core_cache_read", persistent_path)
      load_seconds = clock() - load_started_at
      if incremental_core_cache_entry_valid?(loaded, key)
        entry = loaded
        incremental_core_cache_state[:entries][key] = entry
        retain_mark = ccall("w_int", ccall_nobox("w_wire_store_mark"))
        incremental_core_cache_state[:retain_mark] = retain_mark
        incremental_core_cache_state[:disk_hits] = incremental_core_cache_state[:disk_hits] + 1
        persistent_status = :hit
      else
        incremental_core_cache_state[:disk_misses] = incremental_core_cache_state[:disk_misses] + 1
        persistent_status = :miss
  {
    enabled: true,
    retain_mark: retain_mark,
    key: key,
    entry: entry,
    closure_files: rows.size(),
    persistent_status: persistent_status,
    load_seconds: load_seconds
  }

-> incremental_core_cache_seed_strings(mod, entry)
  strings = []
  by_text = {}
  cached = entry[:strings]
  i = 0
  while i < cached.size()
    text = cached[i][:text]
    strings.push({id: i, text: text})
    by_text[text] = i
    i += 1
  mod[:strings] = strings
  mod[:string_ids_by_text] = by_text
  mod[:next_string] = strings.size()
  mod[:incremental_core_string_count] = strings.size()
  nil

-> incremental_core_cache_activate(mod, probe)
  if probe == nil || probe[:enabled] != true || mod[:core_reuse_contract] != :stable
    if mod[:protect_core] == true && mod[:core_reuse_contract] != :stable
      mod[:incremental_core_cache_status] = :fallback
    else
      mod[:incremental_core_cache_status] = :bypass
    return nil

  mod[:incremental_core_cache_key] = probe[:key]
  mod[:incremental_core_cache_closure_files] = probe[:closure_files]
  mod[:incremental_core_cache_persistent_status] = probe[:persistent_status]
  mod[:incremental_core_cache_load_seconds] = probe[:load_seconds]
  entry = probe[:entry]
  if entry == nil
    mod[:incremental_core_cache_status] = :miss
    incremental_core_cache_state[:misses] = incremental_core_cache_state[:misses] + 1
    return nil

  incremental_core_cache_seed_strings(mod, entry)
  mod[:incremental_core_cache_entry] = entry
  mod[:incremental_core_fn_hashes] = entry[:fn_hashes]
  mod[:core_stored_globals] = entry[:core_stored_globals]
  mod[:core_loaded_globals] = entry[:core_loaded_globals]
  # A hit skips lowering Core method bodies, and lowering is what registers
  # each class variable's global. Restore the ones the cached functions use.
  cvars = entry[:core_cvar_globals]
  i = 0
  while i < cvars.size()
    mod[:cvar_globals][cvars[i]] = true
    i += 1
  mod[:incremental_core_cache_status] = :hit
  mod[:incremental_core_cache_hit] = true
  incremental_core_cache_state[:hits] = incremental_core_cache_state[:hits] + 1
  nil

-> incremental_core_cache_skip_definition?(mod, definition_path)
  mod[:incremental_core_cache_hit] == true && core_source_path?(definition_path)

-> incremental_core_cache_attach_functions(mod)
  entry = mod[:incremental_core_cache_entry]
  if entry == nil
    return nil
  functions = entry[:functions]
  i = 0
  while i < functions.size()
    mod[:functions].push(functions[i])
    i += 1
  nil

-> incremental_core_cache_counter_fields
  [:next_bigint_literal, :next_block, :next_core_block, :next_ic, :next_call_site, :next_reuse_site, :next_fuse_site, :next_inline_block_id]

-> incremental_core_cache_capture_boundary(mod)
  counters = {}
  fields = incremental_core_cache_counter_fields()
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
  memo = {}
  used = mod[:used_memo_tables]
  if used != nil
    keys = used.keys()
    i = 0
    while i < keys.size()
      memo[keys[i]] = used[keys[i]]
      i += 1
  # Only the texts Core lowering asked for. The module already holds the
  # program's own (its class and method names), and a snapshot that kept them
  # would put them into every later program with the same Core closure.
  core_texts = mod[:incremental_core_string_texts]
  mod[:incremental_core_string_texts] = nil
  string_texts = core_texts == nil ? [] : core_texts.keys().sort()
  {
    counters: counters,
    reuse_sites: reuse_sites,
    used_memo_tables: memo,
    string_texts: string_texts
  }

-> incremental_core_cache_apply_counter_prefix(mod, prefix)
  fields = incremental_core_cache_counter_fields()
  i = 0
  while i < fields.size()
    field = fields[i]
    current = mod[field]
    if current == nil
      current = 0
    target = prefix[:counters][field]
    if target < current
      raise "incremental Core counter mismatch for " + field.to_s()
    mod[field] = target
    i += 1
  reused = []
  i = 0
  while i < prefix[:reuse_sites].size()
    reused.push(prefix[:reuse_sites][i])
    i += 1
  mod[:reuse_sites] = reused
  used = mod[:used_memo_tables]
  if used == nil
    used = {}
    mod[:used_memo_tables] = used
  keys = prefix[:used_memo_tables].keys()
  i = 0
  while i < keys.size()
    used[keys[i]] = prefix[:used_memo_tables][keys[i]]
    i += 1
  mod[:incremental_core_cache_counter_prefix] = prefix
  nil

# Core top-level startup is deliberately relowered into each fresh main.
# On a warm hit, apply the cached Core counter boundary BEFORE lowering Core
# startup so main's IC/call-site ids start after every id embedded in cached
# Core functions (preventing @.ic[0] collisions). On a cold miss, record where
# Core startup begins in main so finish_core_partition can rebase main's Core
# startup ids past the cached Core boundary for byte-identical cold/warm IR.
-> incremental_core_cache_begin_core_partition(mod, main_fn)
  if mod[:incremental_core_cache_key] == nil
    return nil
  entry = mod[:incremental_core_cache_entry]
  if entry != nil
    prefix = entry[:counter_prefix]
    if prefix == nil
      raise "incremental Core cache entry has no counter prefix"
    incremental_core_cache_apply_counter_prefix(mod, prefix)
    return nil
  mod[:incremental_core_string_texts] = {}
  if main_fn != nil && main_fn[:blocks] != nil && main_fn[:blocks].size() > 0
    bidx = main_fn[:blocks].size() - 1
    iidx = main_fn[:blocks][bidx][:instructions].size()
    mod[:incremental_core_startup_mark] = {block_idx: bidx, inst_idx: iidx}
  nil

-> incremental_core_cache_finish_core_partition(mod, main_fn = nil)
  if mod[:incremental_core_cache_key] == nil
    return nil
  entry = mod[:incremental_core_cache_entry]
  if entry != nil
    prefix = entry[:counter_prefix]
    if prefix == nil
      raise "incremental Core cache entry has no counter prefix"
    if mod[:incremental_core_cache_counter_prefix] == nil
      incremental_core_cache_apply_counter_prefix(mod, prefix)
    return nil
  mod[:incremental_core_cache_counter_prefix] = incremental_core_cache_capture_boundary(mod)
  mark = mod[:incremental_core_startup_mark]
  if mark != nil && main_fn != nil && main_fn[:blocks] != nil
    bi = mark[:block_idx]
    while bi < main_fn[:blocks].size()
      instrs = main_fn[:blocks][bi][:instructions]
      ii = bi == mark[:block_idx] ? mark[:inst_idx] : 0
      while ii < instrs.size()
        inst = instrs[ii]
        if wire_get(inst, :ic_id) != nil
          new_ic = mod[:next_ic]
          wire_set(inst, :ic_id, new_ic)
          mod[:next_ic] = new_ic + 1
        if wire_get(inst, :loc_site_id) != nil
          new_cs = mod[:next_call_site]
          wire_set(inst, :loc_site_id, new_cs)
          mod[:next_call_site] = new_cs + 1
        ii += 1
      bi += 1
    mod[:incremental_core_startup_mark] = nil
  nil

-> incremental_core_cache_function?(func)
  func[:is_toplevel] != true && core_source_path?(func[:source_path])

-> incremental_core_cache_order_and_mark_functions(mod)
  if mod[:incremental_core_cache_key] == nil
    return nil
  roots = []
  core = []
  user = []
  i = 0
  while i < mod[:functions].size()
    func = mod[:functions][i]
    if func[:is_toplevel] == true
      roots.push(func)
    elsif incremental_core_cache_function?(func)
      core.push(func)
      func[:llvm_internal] = true
      if mod[:incremental_core_cache_hit] != true
        func[:incremental_core_candidate] = true
    else
      user.push(func)
    i += 1
  ordered = []
  i = 0
  while i < roots.size()
    ordered.push(roots[i])
    i += 1
  i = 0
  while i < core.size()
    ordered.push(core[i])
    i += 1
  i = 0
  while i < user.size()
    ordered.push(user[i])
    i += 1
  mod[:functions] = ordered
  mod[:incremental_core_function_count] = core.size()
  nil

-> incremental_core_cache_string_text_by_id(mod)
  index = {}
  i = 0
  while i < mod[:strings].size()
    index[mod[:strings][i][:id]] = mod[:strings][i][:text]
    i += 1
  index

-> incremental_core_cache_inst_string_field(op)
  if op == :string_i64 || op == :symbol_i64 || op == :bigint_literal_i64 || op == :const_uuid || op == :const_ipv6
    return :string_id
  if op == :ivar_get || op == :ivar_set || op == :register_unit
    return :str_id
  if op == :class_new || op == :builtin_class_init
    return :name_str_id
  if op == :class_add_method || op == :class_add_static_method
    return :method_str_id
  if op == :call_loc_set_col
    return :file_str_id
  if op == :class_add_ivar
    return :ivar_str_id
  nil

-> incremental_core_cache_collect_inst_strings(inst, text_by_id, texts)
  op = wire_kind(inst)
  field = incremental_core_cache_inst_string_field(op)
  if field != nil
    id = wire_get(inst, field)
    if id != nil && text_by_id[id] != nil
      texts[text_by_id[id]] = true
    return nil
  if op == :switch_i64
    cases = wire_get(inst, :cases)
    if cases != nil
      i = 0
      while i < wire_sequence_size(cases)
        item = wire_sequence_get(cases, i)
        id = item[:string_id]
        if id != nil && text_by_id[id] != nil
          texts[text_by_id[id]] = true
        i += 1
  nil

-> incremental_core_cache_rewrite_inst_strings(inst, remap)
  op = wire_kind(inst)
  field = incremental_core_cache_inst_string_field(op)
  if field != nil
    old_id = wire_get(inst, field)
    if old_id != nil
      new_id = remap[old_id]
      if new_id == nil
        return false
      if new_id != old_id
        wire_set(inst, field, new_id)
    return true
  if op == :switch_i64
    cases = wire_get(inst, :cases)
    if cases != nil
      i = 0
      while i < wire_sequence_size(cases)
        item = wire_sequence_get(cases, i)
        old_id = item[:string_id]
        if old_id != nil
          if remap[old_id] == nil
            return false
          item[:string_id] = remap[old_id]
        i += 1
  true

# Cached instructions embed module string ids. Put every Core-referenced text
# in a lexical prefix so those ids are independent of entry-program lowering.
-> incremental_core_cache_canonicalize_strings(mod)
  if mod[:incremental_core_cache_key] == nil
    return nil
  # The library snapshot records its boundary before Core strings are sorted
  # into their canonical prefix. Preserve the boundary by content through the
  # reorder/dedup step, then publish its new prefix count below.
  library_boundary = mod[:incremental_library_cache_string_count]
  if library_boundary == nil
    library_boundary = 0
  if mod[:incremental_core_cache_hit] == true && mod[:incremental_core_cache_entry] != nil
    mod[:incremental_core_string_count] = mod[:incremental_core_cache_entry][:strings].size()
    if library_boundary > mod[:strings].size()
      mod[:incremental_library_cache_string_count] = mod[:strings].size()
    return nil
  library_texts = {}
  i = 0
  while i < library_boundary && i < mod[:strings].size()
    library_texts[mod[:strings][i][:text]] = true
    i += 1
  core_texts = {}
  boundary = mod[:incremental_core_cache_counter_prefix]
  if boundary != nil && boundary[:string_texts] != nil
    i = 0
    while i < boundary[:string_texts].size()
      core_texts[boundary[:string_texts][i]] = true
      i += 1
  text_by_id = incremental_core_cache_string_text_by_id(mod)
  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    if incremental_core_cache_function?(func)
      bi = 0
      while bi < func[:blocks].size()
        instrs = func[:blocks][bi][:instructions]
        ii = 0
        while ii < instrs.size()
          incremental_core_cache_collect_inst_strings(instrs[ii], text_by_id, core_texts)
          ii += 1
        bi += 1
    fi += 1

  prefix_texts = core_texts.keys().sort()
  new_strings = []
  by_text = {}
  i = 0
  while i < prefix_texts.size()
    by_text[prefix_texts[i]] = new_strings.size()
    new_strings.push({id: new_strings.size(), text: prefix_texts[i]})
    i += 1
  i = 0
  while i < mod[:strings].size()
    text = mod[:strings][i][:text]
    if by_text[text] == nil
      by_text[text] = new_strings.size()
      new_strings.push({id: new_strings.size(), text: text})
    i += 1

  remap = {}
  needs_remap = false
  i = 0
  while i < mod[:strings].size()
    old = mod[:strings][i]
    old_id = old[:id]
    new_id = by_text[old[:text]]
    remap[old_id] = new_id
    if old_id != new_id
      needs_remap = true
    i += 1
  if needs_remap
    fi = 0
    while fi < mod[:functions].size()
      func = mod[:functions][fi]
      bi = 0
      while bi < func[:blocks].size()
        instrs = func[:blocks][bi][:instructions]
        ii = 0
        while ii < instrs.size()
          incremental_core_cache_rewrite_inst_strings(instrs[ii], remap)
          ii += 1
        bi += 1
      fi += 1

  mod[:strings] = new_strings
  mod[:string_ids_by_text] = by_text
  mod[:next_string] = new_strings.size()
  mod[:incremental_core_string_count] = prefix_texts.size()
  canonical_library_boundary = 0
  library_keys = library_texts.keys()
  i = 0
  while i < library_keys.size()
    new_id = by_text[library_keys[i]]
    if new_id != nil && new_id + 1 > canonical_library_boundary
      canonical_library_boundary = new_id + 1
    i += 1
  mod[:incremental_library_cache_string_count] = canonical_library_boundary
  nil

-> incremental_core_cache_validate_hit(mod)
  entry = mod[:incremental_core_cache_entry]
  if entry != nil && entry[:core_abi_hash] != mod[:core_abi_hash]
    raise "incremental Core ABI mismatch for cache key " + mod[:incremental_core_cache_key] + ": cached=" + entry[:core_abi_hash] + " current=" + mod[:core_abi_hash]
  nil

# Called only after all destructive mid-end passes and emission have finished.
# The retained watermark includes some first-program overlay records; cache
# entries reference only the selected Core functions and canonical strings.
-> incremental_core_cache_finalize(mod)
  if mod[:incremental_core_cache_status] != :miss
    return nil
  functions = []
  final_name_map = {}
  core_fn_hashes = {}
  core_stored_set = {}
  core_loaded_set = {}
  core_cvar_set = {}
  i = 0
  while i < mod[:functions].size()
    func = mod[:functions][i]
    if func[:incremental_core_candidate] == true
      original_name = func[:original_name]
      if original_name == nil
        original_name = func[:incremental_core_hash_source_name]
      if original_name != func[:name]
        rename_map_put(final_name_map, original_name, func[:name])
      hash_source = func[:incremental_core_hash_source_name]
      if hash_source != nil && hash_source != func[:name] && hash_source != original_name
        rename_map_put(final_name_map, hash_source, func[:name])
      hash_value = fn_hash_get(mod[:fn_hashes], hash_source)
      if hash_value != nil
        fn_hash_put(core_fn_hashes, func[:name], hash_value)
      fblocks = func[:blocks]
      bi = 0
      while bi < fblocks.size()
        binstrs = fblocks[bi][:instructions]
        ii = 0
        while ii < binstrs.size()
          gk = wire_kind(binstrs[ii])
          if gk == :store_global
            core_stored_set[wire_get(binstrs[ii], :name)] = true
          elsif gk == :load_global
            core_loaded_set[wire_get(binstrs[ii], :name)] = true
          elsif gk == :load_cvar || gk == :store_cvar
            core_cvar_set[wire_get(binstrs[ii], :cvar_key)] = true
          ii += 1
        bi += 1
      func[:incremental_core_candidate] = nil
      func[:incremental_core_frozen] = true
      functions.push(func)
    i += 1

  string_count = mod[:incremental_core_string_count]
  strings = []
  i = 0
  while i < string_count
    strings.push({id: i, text: mod[:strings][i][:text]})
    i += 1
  entry = {
    key: mod[:incremental_core_cache_key],
    core_abi_hash: mod[:core_abi_hash],
    core_abi_function_count: mod[:core_abi_function_count],
    core_abi_class_count: mod[:core_abi_class_count],
    core_abi_global_count: mod[:core_abi_global_count],
    core_prepass: mod[:core_prepass_snapshot],
    core_ic_sites: mod[:core_ic_sites_snapshot],
    core_stored_globals: core_stored_set.keys(),
    core_loaded_globals: core_loaded_set.keys(),
    core_cvar_globals: core_cvar_set.keys(),
    functions: functions,
    strings: strings,
    name_map: final_name_map,
    fn_hashes: core_fn_hashes,
    counter_prefix: mod[:incremental_core_cache_counter_prefix]
  }
  incremental_core_cache_state[:entries][mod[:incremental_core_cache_key]] = entry
  mark = ccall("w_int", ccall_nobox("w_wire_store_mark"))
  incremental_core_cache_state[:retain_mark] = mark
  incremental_core_cache_state[:stores] = incremental_core_cache_state[:stores] + 1
  persistent_path = incremental_core_cache_persistent_path(mod[:incremental_core_cache_key])
  if persistent_path != nil
    if ccall("w_core_cache_write", persistent_path, entry) == true
      incremental_core_cache_state[:disk_stores] = incremental_core_cache_state[:disk_stores] + 1
      mod[:incremental_core_cache_persistent_stored] = true
    else
      mod[:incremental_core_cache_persistent_stored] = false
  mod[:incremental_core_cache_stored] = true
  mod[:incremental_core_cache_retain_mark] = mark
  nil

-> incremental_core_cache_verbose_text(mod)
  status = mod[:incremental_core_cache_status]
  function_count = mod[:incremental_core_function_count]
  if function_count == nil || function_count == 0
    function_count = mod[:core_abi_function_count]
  if status == :hit
    source = mod[:incremental_core_cache_persistent_status] == :hit ? "disk" : "memory"
    return "  core cache: hit " + mod[:incremental_core_cache_key] + " (" + function_count.to_s() + " functions, " + source + ")"
  if status == :miss
    stored = mod[:incremental_core_cache_persistent_stored]
    suffix = stored == true ? ", disk stored" : ""
    return "  core cache: miss " + mod[:incremental_core_cache_key] + " (" + function_count.to_s() + " functions" + suffix + ")"
  if status == :fallback
    return "  core cache: fallback (" + mod[:core_reuse_fallback_reason] + ")"
  "  core cache: bypass"
