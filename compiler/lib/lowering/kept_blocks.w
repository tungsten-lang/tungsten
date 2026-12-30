# Lowering / kept_blocks — which methods can keep the block they are given.
#
# Most methods run their block and forget it. Such a block reads the variables
# around it in the frame of its function. A method can also keep the block
# (`@handlers.push(block)`, `block` as its result), and then the block can run
# when that frame is gone, so the variables need cells of their own.
#
# A method is judged by its name, since the class of a receiver is seldom known:
# a call keeps its block if any method of that name in the program can. A block
# passed on is followed into the method that gets it. Whatever else is done
# with it, other than calling and testing it, counts as keeping it.
#
# Nothing is computed before a call with a block asks. Core's own bodies are
# cached apart from the program that uses them, so for calls in Core only Core's
# methods count.

-> lowering_in_core_body?(wfn)
  return false if wfn == nil
  flag = wfn[:core_body]
  return flag if flag != nil
  wfn[:is_toplevel] != true && core_source_path?(wfn[:source_path])

# Can the method that `node` calls keep the block of the call?
-> call_keeps_block?(ctx, node)
  mod = ctx[:mod]
  core = lowering_in_core_body?(ctx[:func])
  answers = kept_block_state(mod)[core ? :core_answers : :answers]
  work = [[node, -1]]
  seen = {}
  while work.size() > 0
    step = work.pop()
    call = step[0]
    pos = step[1]
    key = kept_argument_key(call, pos)
    if seen[key] == true || answers[key] == false
      next
    seen[key] = true
    if answers[key] == true || kept_argument_step(mod, call, pos, core, work)
      answers[kept_argument_key(node, -1)] = true
      return true
  keys = seen.keys()
  i = 0
  while i < keys.size()
    answers[keys[i]] = false
    i += 1
  false

-> kept_argument_key(call, pos)
  key = call.name + "/" + kept_block_argument_count(call).to_s() + "/" + pos.to_s()
  if call.name == "new"
    owner = kept_block_constructed_class(call)
    key = (owner == nil ? "?" : owner) + "." + key
  key

-> kept_block_argument_count(call)
  call.args == nil ? 0 : call.args.size()

-> kept_block_constructed_class(call)
  recv = call.receiver
  if recv == nil || !(ast_kind(recv) in (:class_ref :var :call)) || type(recv.name) != "String" || recv.name.size() == 0
    return nil
  first = recv.name.byte_at(0)
  first >= 65 && first <= 90 ? recv.name : nil

# One call and one of its arguments (-1 is the block): true if it is kept there,
# else the calls it is passed on to are added to `work`.
-> kept_argument_step(mod, call, pos, core, work)
  name = call.name
  owner = name == "new" ? kept_block_constructed_class(call) : nil
  if owner == "Thread"
    return true
  if pos >= 0 && name in ("push" "unshift" "append" "prepend" "insert" "add" "fill" "put" "set" "store" "send" "\[]=" "<<")
    return true
  defs = owner == nil ? kept_block_definitions(mod, name, core) : kept_block_constructors(mod, owner)
  if defs.size() == 0
    # A native method runs a block during the call. What else becomes of an
    # argument is unknown.
    return pos >= 0 && !(name in ("each" "times" "map" "select" "reject" "any?" "all?" "none?" "count" "find" "find_index" "min" "max" "sum" "sort" "stable_sort" "sort_by" "is_a?" "type"))
  n_args = kept_block_argument_count(call)
  i = 0
  while i < defs.size()
    slots = kept_block_slots(defs[i].params, n_args, pos)
    facts = slots.size() == 0 ? nil : kept_block_facts(mod, defs[i])
    j = 0
    while j < slots.size()
      if facts[:kept][slots[j]] == true
        return true
      edges = facts[:passed][slots[j]]
      k = 0
      while edges != nil && k < edges.size()
        work.push(edges[k])
        k += 1
      j += 1
    i += 1
  false

# The parameters that can receive argument `pos` of a call with `n_args`
# arguments (-1: its block). None if the definition does not take such a call.
-> kept_block_slots(params, n_args, pos)
  if params == nil || params.size() == 0
    return []
  required = 0
  fixed = 0
  splat = -1
  last = params.size() - 1
  block_slot = ast_get(params[last], :block_param) == true ? last : -1
  i = 0
  while i < params.size() && i != block_slot
    if ast_get(params[i], :splat) == true
      splat = i
    else
      fixed += 1
      if ast_get(params[i], :default) == nil && ast_get(params[i], :keyword) != true
        required += 1
    i += 1
  if pos < 0 && block_slot >= 0
    return required <= n_args && (n_args <= fixed || splat >= 0) ? [block_slot] : []
  # Without a block parameter the block is one more argument: behind the
  # others, or the last one when defaults were filled in.
  given = pos < 0 ? n_args + 1 : n_args
  if block_slot >= 0 && pos == n_args - 1 && required <= n_args - 1 && n_args - 1 <= fixed
    return pos < block_slot ? [pos, block_slot] : [block_slot]
  if given < required || (given > fixed && splat < 0)
    return []
  at = pos < 0 ? n_args : pos
  slots = at <= last ? [at] : []
  slots.push(last) if pos < 0 && at < last
  slots.push(splat) if splat >= 0 && at > splat
  slots

-> kept_block_state(mod)
  state = mod[:kept_blocks]
  if state == nil
    state = {answers: {}, core_answers: {}, facts: {}, by_name: nil, core_by_name: nil}
    mod[:kept_blocks] = state
  state

# Every definition of `name`, for a call in Core only Core's.
-> kept_block_definitions(mod, name, core)
  state = kept_block_state(mod)
  if state[:by_name] == nil
    state[:by_name] = {}
    state[:core_by_name] = {}
    seen = {}
    nodes = mod[:class_method_asts].values()
    i = 0
    while i < nodes.size()
      kept_block_index_definition(state, seen, nodes[i])
      i += 1
    nodes = mod[:kept_block_roots]
    i = 0
    while nodes != nil && i < nodes.size()
      if ast_kind(nodes[i]) in (:method_def :fn_def)
        kept_block_index_definition(state, seen, nodes[i])
      i += 1
  found = state[core ? :core_by_name : :by_name][name]
  found == nil ? [] : found

-> kept_block_index_definition(state, seen, node)
  if node == nil || seen[node] == true
    return nil
  seen[node] = true
  tables = definition_from_core?(node) ? [state[:by_name], state[:core_by_name]] : [state[:by_name]]
  i = 0
  while i < tables.size()
    if tables[i][node.name] == nil
      tables[i][node.name] = []
    tables[i][node.name].push(node)
    i += 1
  nil

# The initializers of a class, or of the nearest ancestor that has one.
-> kept_block_constructors(mod, class_name)
  found = []
  owner = class_name
  guard = 0
  while owner != nil && found.size() == 0 && guard < 64
    node = mod[:class_method_asts][owner + ".new"]
    found.push(node) if node != nil
    i = 0
    while node != nil && i < 9
      other = mod[:class_method_asts][owner + ".new/" + i.to_s()]
      found.push(other) if other != nil && other != node
      i += 1
    owner = mod[:class_super_names][owner]
    guard += 1
  found

# What a definition does with each of its parameters: `kept`, or `passed` on as
# an argument of these calls. A local that is given a parameter or a lambda is
# followed like a parameter, under its name; `held` has the locals through
# which a parameter can be reached. A parameter declared as a machine number
# never holds a block and has no facts.
-> kept_block_facts(mod, node)
  table = kept_block_state(mod)[:facts]
  facts = table[node]
  if facts != nil
    return facts
  facts = {slots: {}, kept: {}, passed: {}, held: {}}
  table[node] = facts
  params = node.params
  types = ast_get(node, :param_types)
  if types != nil && params != nil && types.size() != params.size()
    types = nil
  i = 0
  while params != nil && i < params.size()
    if ast_get(params[i], :ivar_assign) == true || ast_get(params[i], :splat) == true
      facts[:kept][i] = true
    elsif types == nil || !(types[i] in (:i64 :u64 :i32 :u32 :i16 :u16 :i8 :u8 :f64 :f32))
      facts[:slots][ast_get(params[i], :name)] = i
    i += 1
  if facts[:slots].size() == 0
    return facts
  known = 0
  while known != facts[:slots].size()
    # A loop can use a local above the line that assigns it.
    known = facts[:slots].size()
    facts[:passed] = {}
    kept_block_use_all(facts, ast_get(node, :body))
  # What happens to a local happens to all it holds.
  changed = facts[:held].size() > 0
  while changed
    changed = false
    facts[:held].keys().each -> (slot)
      facts[:held][slot].keys().each -> (local)
        if facts[:kept][local] == true && facts[:kept][slot] != true
          facts[:kept][slot] = true
          changed = true
        if facts[:held][local] != nil
          facts[:held][local].keys().each -> (inner)
            if facts[:held][slot][inner] != true
              facts[:held][slot][inner] = true
              changed = true
  facts[:held].keys().each -> (slot)
    facts[:held][slot].keys().each -> (local)
      if local != slot && facts[:passed][local] != nil
        facts[:passed][local].each -> (edge)
          kept_block_pass(facts, slot, edge[0], edge[1])
  facts

-> kept_block_use_all(facts, nodes)
  if nodes == nil
    return nil
  i = 0
  while i < nodes.size()
    if type(nodes[i]) == "Array"
      kept_block_use_all(facts, nodes[i])
    elsif is_ast_node?(nodes[i])
      kept_block_use(facts, nodes[i])
    i += 1
  nil

-> kept_block_use(facts, node)
  case ast_kind(node)
  when :var
    slot = facts[:slots][node.name]
    if slot != nil
      facts[:kept][slot] = true
  when :call
    kept_block_use_in_call(facts, node)
  when :block, :go
    # A lambda or goroutine can outlive the call with all it mentions.
    found = {}
    kept_block_mentions(facts, node, found)
    found.keys().each -> (slot)
      facts[:kept][slot] = true
  when :assign
    kept_block_use_in_assign(facts, node)
  when :not
    kept_block_test(facts, node.operand)
  when :if, :while
    condition = node.condition
    kept_block_test(facts, condition)
    kids = ast_children_nested(node)
    i = 0
    while i < kids.size()
      if kids[i] != condition
        kept_block_use(facts, kids[i])
      i += 1
  when :binary_op
    if node.op in (:EQ :NEQ)
      kept_block_test(facts, node.left)
      kept_block_test(facts, node.right)
    else
      kept_block_use_all(facts, ast_children_nested(node))
  else
    kept_block_use_all(facts, ast_children_nested(node))
  nil

-> kept_block_use_in_assign(facts, node)
  value = node.value
  kind = value != nil && is_ast_node?(value) ? ast_kind(value) : nil
  source = kind == :var ? facts[:slots][value.name] : nil
  if ast_kind(node.target) != :var || (kind != :block && source == nil)
    kept_block_use_all(facts, ast_children_nested(node))
    return nil
  local = facts[:slots][node.target.name]
  if local == nil
    local = node.target.name
    facts[:slots][local] = local
  found = {}
  if kind == :block
    kept_block_mentions(facts, value, found)
    kept_block_use_all(facts, ast_get(value, :body))
  else
    found[source] = true
  found.keys().each -> (slot)
    facts[:held][slot] = {} if facts[:held][slot] == nil
    facts[:held][slot][local] = true
  nil

# Where only truth or identity counts, the value goes nowhere.
-> kept_block_test(facts, node)
  if node == nil || !is_ast_node?(node) || ast_kind(node) == :var
    return nil
  if ast_kind(node) in (:and :or)
    kept_block_test(facts, node.left)
    kept_block_test(facts, node.right)
    return nil
  kept_block_use(facts, node)

-> kept_block_use_in_call(facts, node)
  recv = node.receiver
  if recv != nil
    slot = ast_kind(recv) == :var ? facts[:slots][recv.name] : nil
    if slot == nil
      kept_block_use(facts, recv)
    elsif node.name in ("itself" "dup" "clone" "freeze" "tap" "then" "try" "curry" "to_proc" ">>" "<<")
      facts[:kept][slot] = true
  args = node.args
  i = 0
  while args != nil && i < args.size()
    arg = args[i]
    if is_ast_node?(arg)
      slot = ast_kind(arg) == :var ? facts[:slots][arg.name] : nil
      if slot == nil
        kept_block_use(facts, arg)
      else
        kept_block_pass(facts, slot, node, i)
    i += 1
  block = node.block
  if block != nil && is_ast_node?(block)
    found = {}
    kept_block_mentions(facts, block, found)
    found.keys().each -> (slot)
      kept_block_pass(facts, slot, node, -1)
    kept_block_use_all(facts, ast_get(block, :body))
  nil

-> kept_block_pass(facts, slot, call, pos)
  if facts[:passed][slot] == nil
    facts[:passed][slot] = []
  facts[:passed][slot].push([call, pos])
  nil

-> kept_block_mentions(facts, node, found)
  kind = ast_kind(node)
  if kind == :var || (kind == :call && node.receiver == nil)
    slot = facts[:slots][node.name]
    if slot != nil
      found[slot] = true
  kids = ast_children_nested(node)
  i = 0
  while i < kids.size()
    kept_block_mentions(facts, kids[i], found)
    i += 1
  nil

# The facts that code outside Core and the main file can ask for, for the key of
# a cache with the functions of that code: those of the methods it calls, and of
# the methods these pass a block on to. The rest of the main file stays out, so
# that an edit there keeps the cache.
-> kept_block_rows(mod)
  rows = []
  names = kept_block_called_names(mod)
  known = {}
  names.each -> (name)
    known[name] = true
  i = 0
  while i < names.size()
    defs = kept_block_definitions(mod, names[i], false)
    j = 0
    while j < defs.size()
      if defs[j].params != nil && defs[j].params.size() > 0
        facts = kept_block_facts(mod, defs[j])
        k = 0
        while k < defs[j].params.size()
          row = names[i] + ":" + k.to_s()
          rows.push(row) if facts[:kept][k] == true
          passed = facts[:passed][k]
          m = 0
          while passed != nil && facts[:kept][k] != true && m < passed.size()
            call = passed[m][0]
            rows.push(row + ">" + kept_argument_key(call, passed[m][1]))
            if known[call.name] != true
              known[call.name] = true
              names.push(call.name)
            m += 1
          k += 1
      j += 1
    i += 1
  incremental_core_cache_sort_strings(rows)

# The names of all methods called outside Core and the main file, and of those
# that lowering itself gives a block.
-> kept_block_called_names(mod)
  names = {"each" => true, "reduce" => true}
  seen = {}
  work = []
  roots = mod[:kept_block_roots]
  lists = [roots == nil ? [] : roots, mod[:class_method_asts].values()]
  i = 0
  while i < lists.size()
    j = 0
    while j < lists[i].size()
      node = lists[i][j]
      if is_ast_node?(node) && !definition_from_core?(node) && ast_get(node, :source_path) != mod[:source_path]
        work.push(node)
      j += 1
    i += 1
  while work.size() > 0
    node = work.pop()
    if type(node) == "Array"
      i = 0
      while i < node.size()
        work.push(node[i])
        i += 1
    elsif is_ast_node?(node)
      kind = ast_kind(node)
      if kind in (:call :safe_nav)
        name = ast_get(node, :name)
        names[name] = true
        # `Point(1, 2)` is a constructor call.
        first = name.size() == 0 ? 0 : name.byte_at(0)
        names["new"] = true if first >= 65 && first <= 90
      if kind in (:method_def :fn_def)
        if seen[node] == true
          next
        seen[node] = true
      kids = ast_children_nested(node)
      i = 0
      while i < kids.size()
        work.push(kids[i])
        i += 1
  names.keys()
