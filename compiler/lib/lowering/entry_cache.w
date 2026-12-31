# Entry methods have no unchanged file prefix to restore. Keep one replaceable
# snapshot per entry and target. Reuse only plain, registered, raw i64 methods
# whose entire input tree we understand, before any optimizing pass mutates it.
# The tree key includes source coordinates for call sites and diagnostics.
-> entry_wire_tree(node, text, locals, calls)
  if type(node) == "Array"
    text << "("
    i = 0
    while i < node.size()
      if !entry_wire_tree(node[i], text, locals, calls)
        return false
      i += 1
    text << ")"
    return true
  if node == nil || ccall_nobox("w_is_node_extern", node) != 1
    return false
  kind = ast_kind(node)
  text << kind.to_s()
  text << ":"
  text << node.line.to_s()
  text << ":"
  text << node.col.to_s()
  text << ";"
  if kind == :int
    val = node.value
    if type(val) != "Int" || val < -140737488355328 || val > 140737488355327
      return false
    text << core_abi_field(val)
    text << core_abi_field(node.format)
    text << core_abi_field(node.raw)
    return true
  if kind == :var
    text << core_abi_field(node.name)
    return locals[node.name] == true
  if kind == :assign
    if node.type_hint != nil || ast_kind(node.target) != :var || !entry_wire_tree(node.value, text, locals, calls)
      return false
    locals[node.target.name] = true
    return entry_wire_tree(node.target, text, locals, calls)
  if kind == :binary_op
    if !(node.op in (:PLUS :MINUS :STAR :LSHIFT :RSHIFT :AMPERSAND :PIPE :CARET :EQ :NEQ :LT :GT :LTE :GTE))
      return false
    text << core_abi_field(node.op)
    return entry_wire_tree(node.left, text, locals, calls) && entry_wire_tree(node.right, text, locals, calls)
  if kind == :return
    return entry_wire_tree(node.value, text, locals, calls)
  if kind == :if
    if (node.elsif_clauses != nil && node.elsif_clauses.size() != 0) || node.then_body.size() != 1 || ast_kind(node.then_body[0]) != :return
      return false
    if !entry_wire_tree(node.condition, text, locals, calls) || !entry_wire_tree(node.then_body, text, locals, calls)
      return false
    # Both arms terminate, so no branch-local state reaches the join.
    # Include the second arm and its dependencies in the method key.
    if node.else_body == nil
      return true
    if node.else_body.size() != 1 || ast_kind(node.else_body[0]) != :return
      return false
    text << "else:"
    return entry_wire_tree(node.else_body, text, locals, calls)
  if kind == :call && node.receiver == nil && node.block == nil
    text << core_abi_field(node.name)
    calls.push(node.name)
    return entry_wire_tree(node.args, text, locals, calls)
  false

-> entry_wire_key(mod, node, calls)
  if ast_kind(node) != :method_def || node.return_type != :i64 || node.param_types == nil || node.params.size() != node.param_types.size()
    return nil
  if node.is_class_method == true || node.from_fn == true || node.type_hints != nil || node.typed_overload == true || node.body == nil || node.body.size() == 0
    return nil
  memo = mod[:raw_abi_flags_memo][node]
  if memo == nil || !memo[1][0] || mod[:raw_callable_fns][method_call_key_for_def(node)] != function_name_for_def(node)
    return nil
  locals = {}
  i = 0
  while i < node.params.size()
    param = node.params[i]
    if node.param_types[i] != :i64 || param.default != nil || param.splat || param.keyword || param.ivar_assign || param.block_param
      return nil
    locals[param.name] = true
    i += 1
  text = StringBuffer(512)
  text << core_abi_field(node.source_path)
  text << core_abi_field(node.line)
  text << incremental_library_cache_definition_row(node, nil)
  if !entry_wire_tree(node.body, text, locals, calls)
    return nil
  wyhash64_hex_string(text.to_s())

# Walk the current graph backwards. Missing, ambiguous or unsupported callees
# are dirty too. An imported definition participates but is never restored here.
-> entry_wire_dependencies(mod, defs, previous, keys)
  reverse = {}
  dirty = {}
  queue = []
  names = defs.keys()
  i = 0
  while i < names.size()
    name = names[i]
    i += 1
    calls = []
    digest = entry_wire_key(mod, defs[name], calls)
    if digest != nil
      keys[name] = digest
      j = 0
      while j < calls.size()
        callee = calls[j]
        j += 1
        if reverse[callee] == nil
          reverse[callee] = []
        reverse[callee].push(name)
        if defs[callee] == nil && dirty[callee] == nil
          dirty[callee] = true
          queue.push(callee)
    if digest == nil || previous[:keys][name] != digest
      dirty[name] = true
      queue.push(name)
  entry_wire_propagate(reverse, dirty, queue)

# Both lowering reuse and test selection invalidate callers transitively.
-> entry_wire_propagate(reverse, dirty, queue)
  i = 0
  while i < queue.size()
    callers = reverse[queue[i]]
    if callers != nil
      j = 0
      while j < callers.size()
        caller = callers[j]
        j += 1
        if dirty[caller] == nil
          dirty[caller] = true
          queue.push(caller)
    i += 1
  dirty

# A raw signature alone does not guarantee that lowering emitted only
# scalar operations. In particular, never retain module-relative references
# such as existing string IDs, global slots, dynamic calls or closures.
-> entry_wire_scalar_op?(op)
  op in (:add_i64 :sub_i64 :mul_i64 :and_i64 :or_i64 :xor_i64 :shl_i64 :ashr_i64 :lshr_i64 :icmp_i64 :nanbox_int :nanunbox_int :nanbox_bool :truthy_inline :zext_i1_i64)

-> entry_wire_edges(func, calls)
  if func[:raw_i64_signature] != true || func[:raw_return_type] != :i64 || func[:blocks].size() == 0
    return false
  b = 0
  while b < func[:blocks].size()
    instructions = func[:blocks][b][:instructions]
    i = 0
    while i < instructions.size()
      inst = instructions[i]
      op = wire_kind(inst)
      if op == :call_direct_i64
        callee = wire_get(inst, :name)
        if callee == nil || !callee.starts_with?("__w_")
          return false
        calls.push(callee)
      elsif !entry_wire_scalar_op?(op) && !(op in (:scope_push :scope_pop :alloca_i64 :load_i64 :store_i64 :cond_br :br :ret_i64))
        return false
      i += 1
    b += 1
  true

-> entry_wire_valid?(old, node)
  if ccall_nobox("w_is_wire_extern", old) != 1 || type(old[:blocks]) != "Array" || old[:raw_i64_signature] != true
    return false
  old[:name] == function_name_for_def(node) && old[:source_path] == node.source_path && old[:source_line] == node.line

# Use the same closed-world ABI digest as the library cache, including on
# the first compile before Core lowering changes any of those facts. The
# persistent identity scopes the compiler and root. The Core key includes
# the target, CPU, backend, compilation mode and lowering switches.
-> entry_wire_begin(mod, expressions, manifest)
  dir = incremental_library_cache_state[:persistent_dir]
  identity = incremental_library_cache_state[:persistent_identity]
  if dir == nil || identity == nil || manifest == nil || manifest.size() == 0 || type(manifest[0]) != "Array" || mod[:raw_abi_flags_memo] == nil
    return nil
  # Building the ABI digest and reading a graph costs more than lowering a
  # handful of tiny functions. Avoid the cost on short scripts.
  minimum = 32
  if expressions.size() < minimum
    return nil
  if env("TUNGSTEN_ENTRY_WIRE_CACHE") == "0" || env("TUNGSTEN_INCREMENTAL") == "0" || mod[:elementwise_decisions] != nil || mod[:protect_core] != true
    return nil
  if mod[:method_tables_locked] != true && mod[:auto_closed_world_reachability] != true
    return nil
  entry = manifest[0][0]
  if entry == nil
    return nil
  defs = {}
  candidates = {}
  i = 0
  while i < expressions.size()
    node = expressions[i]
    kind = ast_kind(node)
    if kind in (:class_def :module_def :trait_def :on_guard)
      return nil
    if kind in (:method_def :fn_def)
      name = node.name
      if defs[name] != nil
        return nil
      defs[name] = node
      if (node.source_path == entry || node.source_path == mod[:source_path]) && node.return_type == :i64
        candidates[name] = node
    i += 1
  if candidates.size() < minimum
    return nil
  context = mod[:incremental_library_cache_context_hash]
  if context == nil
    context = incremental_library_cache_context_digest(mod, expressions)
  if context == nil
    return nil
  key = wyhash64_hex_string(core_abi_field(entry) + core_abi_field(mod[:incremental_core_cache_key]))
  path = dir + "/entry-wire-v1-" + identity + "-" + key + ".twc"
  previous = ccall("w_core_cache_read", path)
  if type(previous) != "Hash" || previous[:context] != context || previous[:key] != key || type(previous[:keys]) != "Hash" || type(previous[:functions]) != "Hash"
    previous = {keys: {}, functions: {}}
  keys = {}
  dirty = entry_wire_dependencies(mod, defs, previous, keys)
  hits = {}
  pending = {}
  functions = {}
  names = candidates.keys()
  i = 0
  while i < names.size()
    name = names[i]
    i += 1
    if keys[name] != nil
      node = candidates[name]
      old = previous[:functions][name]
      if dirty[name] == nil && entry_wire_valid?(old, node)
        hits[node] = old
        functions[name] = old
      else
        pending[node] = true
  if hits.size() + pending.size() < minimum
    return nil
  mod[:entry_wire_hits] = hits.size()
  mod[:entry_wire_misses] = pending.size()
  mod[:entry_wire_restore] = hits
  mod[:entry_wire_pending] = pending
  mod[:entry_wire_path] = path
  mod[:entry_wire_snapshot] = {context: context, key: key, keys: keys, functions: functions}
  nil

# A reusable body contributes exactly one function and no shared string,
# block, call site, literal or other module-numbered resource.
-> entry_wire_boundary(mod)
  values = [mod[:strings].size(), mod[:functions].size()]
  fields = incremental_library_cache_counter_fields()
  i = 0
  while i < fields.size()
    values.push(mod[fields[i]])
    i += 1
  values

-> entry_wire_finish(mod)
  if mod[:entry_wire_snapshot] != nil
    if mod[:entry_wire_misses] > 0
      ccall("w_core_cache_write", mod[:entry_wire_path], mod[:entry_wire_snapshot])
    mod[:entry_wire_snapshot] = nil
    mod[:entry_wire_restore] = nil
    mod[:entry_wire_pending] = nil
  nil
