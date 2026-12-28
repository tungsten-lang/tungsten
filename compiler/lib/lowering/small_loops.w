# Small constant loops, written out.
#
#     i = 0 ## i64
#     while i < 3
#       a[i] = b[i + 1]
#       i += 1
#
# becomes a[0] = b[1]; a[1] = b[2]; a[2] = b[3]; i = 3. The loops inside such
# a loop are written out too, also when they start at a value that depends on
# the outer counter (`j = i + 1`), so a triangular nest over a few elements
# ends up as straight-line code. Nothing is reordered: the turns follow each
# other as the source runs them.
#
# lower_method_def runs this on the body of every method before it lowers it.
# There is no loop test and no address arithmetic left, and a backend can keep
# the elements of a small local array in registers. clang does this to many
# such loops by itself; Cinder does not.
#
# A loop is written out only when all of this holds:
#   - the build has no per-access bounds checks (--release);
#   - the counter is a local integer, not a parameter, that no block mentions.
#     An earlier statement that certainly runs just before sets it to a
#     constant, the condition compares it with < or <= to a literal, and only
#     the last statement of the body changes it, by adding a positive literal.
#     So the number of turns is known; it may be at most `unroll_most_turns`.
#     All these values are below 128, so no integer type wraps or promotes;
#   - the body has no break or next, no block, no begin/rescue and no nested
#     definition, and every loop in it can be written out as well;
#   - at least one index becomes a constant, and the result is no larger than
#     `unroll_most_nodes` syntax nodes;
#   - a statement follows the loop, so its value is not used.
# The counter keeps its value in every turn in which something other than an
# index reads it, and after the loop.
# TUNGSTEN_UNROLL_LOOPS=0 turns the transformation off.

unroll_most_turns = 8
unroll_most_nodes = 2400

# What a loop that is written out may contain. A loop with `break` or `next`
# stays, but the loops inside it are looked at.
-> unroll_kind?(k)
  if k in (:assign :compound_assign :call :if :while :puts :print :return)
    return true
  if k in (:binary_op :unary_op :and :or :not :in_test :array :string_interp :typed_array)
    return true
  if k in (:var :ivar :gvar :cvar :self_ref :class_ref)
    return true
  k in (:int :float :decimal :char :string :symbol :bool :nil_lit)

-> unroll_small_loops(mod, body, param_names)
  if mod[:bounds_checks] != false || body == nil || !unroll_candidate?(body)
    return body
  if env("TUNGSTEN_UNROLL_LOOPS") == "0"
    return body
  counts = {}
  blocked = {}
  lanes_count_names(body, counts, blocked)
  i = 0
  while i < param_names.size()
    blocked[param_names[i]] = true
    i += 1
  unroll_block_other_types(body, blocked)
  st = {blocked: blocked, known: {}, hints: {}, folded: 0, fired: 0, failed: false, depth: 0}
  out = unroll_list(ast_deep_clone(body), st, false)
  st[:fired] > 0 ? out : body

# A local that is ever declared as anything but a plain integer is no counter.
-> unroll_block_other_types(nodes, blocked)
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if is_ast_node?(n)
      if ast_kind(n) == :assign && ast_kind(n.target) == :var && n.type_hint != nil
        if !(normalize_type_symbol(n.type_hint) in (:i64 :u64 :i32 :u32))
          blocked[n.target.name] = true
      unroll_block_other_types(ast_children_nested(n), blocked)
    i += 1
  nil

# A quick look for a loop `while v < literal`.
-> unroll_candidate?(nodes)
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if is_ast_node?(n)
      if ast_kind(n) == :while && unroll_bound(n.condition) != nil
        return true
      if unroll_candidate?(ast_children_nested(n))
        return true
    i += 1
  false

# The largest counter value for which the condition holds, or nil.
-> unroll_bound(cond)
  if !is_ast_node?(cond) || ast_kind(cond) != :binary_op || !(cond.op in (:LT :LTE))
    return nil
  if !is_ast_node?(cond.left) || ast_kind(cond.left) != :var || !is_ast_node?(cond.right) || ast_kind(cond.right) != :int
    return nil
  bound = cond.right.value
  if bound < 0 || bound > 127
    return nil
  cond.op == :LT ? bound - 1 : bound

# The number of syntax nodes, or -1 when some node may not be repeated.
-> unroll_size(nodes)
  total = 0
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if is_ast_node?(n)
      k = ast_kind(n)
      if !unroll_kind?(k) || (k == :call && n.block != nil)
        return -1
      inner = unroll_size(ast_children_nested(n))
      if inner < 0
        return -1
      total += inner + 1
    i += 1
  total

# The value of an integer expression of known counters and literals, or nil.
# Only small non-negative values: then no integer type wraps or promotes.
-> unroll_const(n, known)
  if !is_ast_node?(n)
    return nil
  k = ast_kind(n)
  value = nil
  if k == :int
    value = n.value
  elsif k == :var
    value = known[n.name]
  elsif k == :binary_op && n.op in (:PLUS :MINUS :STAR)
    a = unroll_const(n.left, known)
    b = unroll_const(n.right, known)
    if a != nil && b != nil
      if n.op == :PLUS
        value = a + b
      elsif n.op == :MINUS
        value = a - b
      else
        value = a * b
  if value == nil || value < 0 || value > 127
    return nil
  value

-> unroll_forget(node, st)
  counts = {}
  lanes_count_targets([node], counts)
  names = counts.keys()
  i = 0
  while i < names.size()
    st[:known][names[i]] = nil
    i += 1
  nil

# Rewrite a statement list. In the body of a loop being written out
# (`inside`) a nested loop that cannot be written out makes st fail.
-> unroll_list(stmts, st, inside)
  out = []
  i = 0
  while i < stmts.size() && !st[:failed]
    s = stmts[i]
    turns = nil
    if is_ast_node?(s) && ast_kind(s) == :while && (inside || i + 1 < stmts.size())
      turns = unroll_loop(s, st)
      if turns == nil && inside
        st[:failed] = true
    if turns != nil
      j = 0
      while j < turns.size()
        out.push(turns[j])
        j += 1
    else
      unroll_statement(s, st, inside)
      out.push(s)
    i += 1
  out

# The statements that replace a loop, or nil.
-> unroll_loop(node, st)
  last = unroll_bound(node.condition)
  if last == nil || node.body == nil || node.body.size() < 2
    return nil
  counter = node.condition.left.name
  start = st[:known][counter]
  if start == nil
    return nil
  body = node.body
  step = lanes_step_amount(body[body.size() - 1], counter)
  if step == nil || start + unroll_most_turns * step <= last
    return nil
  counts = {}
  lanes_count_targets(body, counts)
  if counts[counter] != 1
    return nil
  size = unroll_size(body)
  if size < 0 || size > unroll_most_nodes
    return nil

  before = st[:known]
  folded = st[:folded]
  st[:known] = lanes_bindings_copy(before)
  st[:depth] = st[:depth] + 1
  out = []
  value = start
  while value <= last && !st[:failed]
    st[:known][counter] = value
    turn = []
    i = 0
    while i < body.size() - 1
      turn.push(ast_deep_clone(body[i]))
      i += 1
    turn = unroll_list(turn, st, true)
    mentions = {}
    lanes_count_names(turn, mentions)
    if mentions[counter] != nil
      out.push(unroll_set(node, counter, value, st))
    i = 0
    while i < turn.size()
      out.push(turn[i])
      i += 1
    value += step
  st[:depth] = st[:depth] - 1
  out.push(unroll_set(node, counter, value, st))
  # An empty loop inside another one is dropped; on its own it is left alone.
  worth_it = st[:depth] > 0 || st[:folded] > folded
  if st[:failed] || !worth_it || unroll_size(out) > unroll_most_nodes
    st[:known] = before
    if st[:depth] == 0
      st[:failed] = false
    return nil
  st[:known][counter] = value
  if st[:depth] == 0
    st[:fired] = st[:fired] + 1
  out

# `counter = value`, declared as the source declares it.
-> unroll_set(node, counter, value, st)
  set = Tungsten:AST:Assign.new(Tungsten:AST:Var.new(counter), Tungsten:AST:Int.new(value))
  if st[:hints][counter] != nil
    ast_set(set, :type_hint, st[:hints][counter])
  loc = ast_get(node, :loc)
  set.loc = loc if loc != nil && loc != 0
  set

# Use what is known about the counters in one statement, then update it.
-> unroll_statement(s, st, inside)
  if !is_ast_node?(s)
    return nil
  k = ast_kind(s)
  if k == :assign && ast_kind(s.target) == :var
    name = s.target.name
    value = unroll_const(s.value, st[:known])
    hint = s.type_hint
    if unroll_size([s.value]) < 0
      st[:known] = {}
      return nil
    unroll_forget(s, st)
    unroll_indices(s.value, st)
    if value != nil && st[:blocked][name] != true
      if inside && hint != nil && ast_kind(s.value) != :int
        ast_set(s, :value, Tungsten:AST:Int.new(value))
      st[:known][name] = value
      st[:hints][name] = hint
    return nil
  if unroll_size([s]) < 0
    # Somewhere in it is a block, a rescue, a break or an assignment this file
    # does not know.
    st[:known] = {}
    if inside
      st[:failed] = true
  else
    unroll_forget(s, st)
  if k == :while
    unroll_indices(s.condition, st)
    ast_set(s, :body, unroll_branch(s.body, st, inside))
  elsif k == :if
    unroll_indices(s.condition, st)
    ast_set(s, :then_body, unroll_branch(s.then_body, st, inside))
    clauses = s.elsif_clauses
    if clauses != nil && clauses.size() > 0
      rebuilt = []
      i = 0
      while i < clauses.size()
        clause = clauses[i]
        unroll_indices(clause[0], st)
        rebuilt.push([clause[0], unroll_branch(clause[1], st, inside)])
        i += 1
      ast_set(s, :elsif_clauses, rebuilt)
    ast_set(s, :else_body, unroll_branch(s.else_body, st, inside))
  else
    unroll_indices(s, st)
  nil

# A list that may or may not run: what it learns stays inside.
-> unroll_branch(stmts, st, inside)
  if stmts == nil
    return nil
  before = st[:known]
  st[:known] = lanes_bindings_copy(before)
  out = unroll_list(stmts, st, inside)
  st[:known] = before
  out

# Replace the index of every element access whose value is known.
-> unroll_indices(node, st)
  if !is_ast_node?(node)
    return nil
  if ast_kind(node) == :call && node.receiver != nil && node.name in ("\[]" "\[]=") && node.args != nil && node.args.size() > 0
    index = node.args[0]
    if is_ast_node?(index) && ast_kind(index) != :int
      value = unroll_const(index, st[:known])
      if value != nil
        args = [Tungsten:AST:Int.new(value)]
        i = 1
        while i < node.args.size()
          args.push(node.args[i])
          i += 1
        ast_set(node, :args, args)
        st[:folded] = st[:folded] + 1
  children = ast_children_nested(node)
  i = 0
  while i < children.size()
    unroll_indices(children[i], st)
    i += 1
  nil
