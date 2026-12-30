# Opt-in native test selection. All definitions and tests have already
# lowered successfully. Derive edges from unoptimized WIRE, before inlining
# can hide a dependency. Anything outside the proven subset runs in full.
affected_state = {active: false, empty: false}

-> affected_guard(node, start)
  if ast_kind(node) != :if || node.else_body != nil || (node.elsif_clauses != nil && node.elsif_clauses.size() != 0) || node.then_body.size() != 1
    return nil
  failure = node.then_body[0]
  text = StringBuffer(256)
  width = 2
  if ast_kind(failure) == :raise && failure.value != nil && ast_kind(failure.value) == :string
    text << "raise"
    text << core_abi_field(failure.value.value)
    width = 4
  elsif ast_kind(failure) == :call && failure.receiver == nil && failure.block == nil && failure.name == "exit" && failure.args.size() == 1
    status = failure.args[0]
    if ast_kind(status) != :int || type(status.value) != "Int" || status.value < 1 || status.value > 255
      return nil
    text << "exit"
    text << core_abi_field(status.value)
  else
    return nil
  locals = {}
  if !entry_wire_tree(node.condition, text, locals, []) || locals.size() != 0
    return nil
  {key: wyhash64_hex_string(text.to_s()), start: start, finish: start + width}

# lower_raise branches to discard and full error construction. Only a
# constant message may be skipped. Interpolation can perform arbitrary work.
-> affected_raise_path?(blocks, b, fail)
  if wire_kind(fail[1]) != :call_direct_i64 || wire_get(fail[1], :name) != "w_exception_wants_error" || wire_kind(fail[2]) != :icmp_ne_zero || wire_kind(fail[3]) != :cond_br
    return false
  if wire_get(fail[3], :else_label) != blocks[b + 2][:label] || wire_get(fail[3], :then_label) != blocks[b + 3][:label]
    return false
  discard = blocks[b + 2][:instructions]
  full = blocks[b + 3][:instructions]
  if discard.size() != 2 || wire_kind(discard[0]) != :call_direct_void || wire_get(discard[0], :name) != "w_raise" || wire_kind(discard[1]) != :unreachable
    return false
  n = full.size()
  if !(n in (3 4)) || wire_kind(full[0]) != :string_i64 || (n == 4 && wire_kind(full[1]) != :call_loc_set_col)
    return false
  wire_kind(full[n - 2]) == :call_direct_void && wire_get(full[n - 2], :name) == "w_raise" && wire_kind(full[n - 1]) == :unreachable

# Recognize a complete guard and account for every instruction, including
# entry initialization and the failure path. No mutable state crosses tests.
-> affected_guard_edges(blocks, guard, calls)
  b = guard[:start]
  code = blocks[b][:instructions]
  fail = blocks[b + 1][:instructions]
  if code.size() < 2 || fail.size() != 4 || wire_kind(fail[0]) != :scope_push
    return false
  if guard[:finish] == b + 4
    if !affected_raise_path?(blocks, b, fail)
      return false
  elsif wire_kind(fail[1]) != :nanbox_int || wire_kind(fail[2]) != :call_direct_i64 || wire_get(fail[2], :name) != "__w_exit" || wire_kind(fail[3]) != :unreachable
    return false
  edge = code[code.size() - 1]
  if wire_kind(edge) != :cond_br || wire_get(edge, :then_label) != blocks[b + 1][:label] || wire_get(edge, :else_label) != blocks[guard[:finish]][:label]
    return false
  i = 0
  while i < code.size() - 1
    op = wire_kind(code[i])
    if op == :call_direct_i64
      name = wire_get(code[i], :name)
      if b != 0 || i != 0 || name != "w_slab_freeze_safe"
        calls.push(name)
    elsif !entry_wire_scalar_op?(op)
      return false
    i += 1
  true

# No edits to main until the *entire* graph and all guards have been
# validated. Per-definition hashes include coordinates and signatures.
-> affected_select(mod, expressions, main_fn)
  if mod[:core_reuse_contract] != :stable || mod[:incremental_core_cache_key] == nil || mod[:raw_abi_flags_memo] == nil
    return nil
  keys = {}
  guards = []
  cursor = 0
  declarations = StringBuffer(512)
  declarations << core_abi_field(mod[:incremental_core_cache_key])
  i = 0
  while i < expressions.size()
    node = expressions[i]
    i += 1
    if ast_kind(node) == :method_def && guards.size() == 0
      digest = entry_wire_key(mod, node, [])
      if digest == nil
        return nil
      name = function_name_for_def(node)
      if keys[name] != nil
        return nil
      keys[name] = digest
      declarations << incremental_library_cache_definition_row(node, nil)
    else
      guard = affected_guard(node, cursor)
      if guard == nil
        return nil
      guards.push(guard)
      cursor = guard[:finish]
  blocks = main_fn[:blocks]
  if guards.size() == 0 || blocks.size() != cursor + 1
    return nil
  tail = blocks[blocks.size() - 1][:instructions]
  if tail.size() != 2 || wire_kind(tail[0]) != :call_direct_void || wire_get(tail[0], :name) != "w_scheduler_run" || wire_kind(tail[1]) != :ret_i32
    return nil

  graph = {}
  i = 0
  while i < mod[:functions].size()
    func = mod[:functions][i]
    name = func[:name]
    if keys[name] != nil
      calls = []
      if graph[name] != nil || !entry_wire_edges(func, calls)
        return nil
      graph[name] = calls
    i += 1
  if graph.size() != keys.size()
    return nil
  i = 0
  while i < guards.size()
    calls = []
    if !affected_guard_edges(blocks, guards[i], calls)
      return nil
    name = "#" + i.to_s()
    graph[name] = calls
    keys[name] = guards[i][:key]
    i += 1

  context = wyhash64_hex_string(declarations.to_s())
  previous = affected_state[:previous]
  baseline = {}
  if previous != nil && previous[:context] == context && type(previous[:keys]) == "Hash"
    baseline = previous[:keys]
  reverse = {}
  dirty = {}
  queue = []
  names = graph.keys()
  i = 0
  while i < names.size()
    name = names[i]
    calls = graph[name]
    keys[name] = wyhash64_hex_string(keys[name] + core_abi_field(calls.join(",")))
    if baseline[name] != keys[name]
      dirty[name] = true
      queue.push(name)
    j = 0
    while j < calls.size()
      callee = calls[j]
      if graph[callee] == nil
        return nil
      if reverse[callee] == nil
        reverse[callee] = []
      reverse[callee].push(name)
      j += 1
    i += 1
  entry_wire_propagate(reverse, dirty, queue)

  selected = []
  kept = []
  i = 0
  while i < guards.size()
    b = guards[i][:start]
    finish = guards[i][:finish]
    kept.push(blocks[b])
    if dirty["#" + i.to_s()] == true
      selected.push((i + 1).to_s())
      j = b + 1
      while j < finish
        kept.push(blocks[j])
        j += 1
    else
      code = blocks[b][:instructions]
      bypass = []
      if b == 0 && wire_kind(code[0]) == :call_direct_i64 && wire_get(code[0], :name) == "w_slab_freeze_safe"
        bypass.push(code[0])
      bypass.push(wire_make_br(blocks[finish][:label], nil, nil))
      blocks[b][:instructions] = bypass
    i += 1
  kept.push(blocks[blocks.size() - 1])
  main_fn[:blocks] = kept
  affected_state[:empty] = selected.size() == 0
  affected_state[:selected] = selected
  snapshot = affected_state[:inputs]
  snapshot[:context] = context
  snapshot[:keys] = keys
  snapshot[:count] = guards.size()
  nil
