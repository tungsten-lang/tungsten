# Reversing loops: swap from both ends of a range of one typed array.
#
# lower_while asks reverse_loop_spec whether a loop does nothing but
#
#     t = a[P]
#     a[P] = a[Q]
#     a[Q] = t
#     step the counters by one
#
# where each turn moves P and Q one element towards each other (one goes up
# by one, the other goes down by one). That is how an array, a prefix or the
# digits of a number get reversed, usually as `while lo < hi` or as
# `while i < n / 2` with the mirrored index n - 1 - i.
#
# When such a loop runs until the two meet, turn k swaps lo + k with hi - k
# for the first (hi - lo + 1) / 2 values of k. Those pairs have no element in
# common, so their order does not matter, and lower_while_reverse writes
#
#     if at least 24 elements
#       eight swaps a turn while more than 16 elements are left:
#       eight loads from each end, then the sixteen stores
#     the source loop, for the rest
#
# A loop with a mirrored index has a costly setup, so below 24 elements it
# becomes
#
#     the first swap; then `while lo < hi` one swap a turn
#
# Backends do not see that the two ends never meet, so they neither reorder
# the source's loads and stores nor vectorize it. With blocks they do
# not have to know: a turn loads all its elements before it stores any.
#
# At compile time the loop is left alone unless all of this holds:
#   - the backend is clang, the build has no per-access bounds checks
#     (--release) and no overflow mode is active, and the code is the body of
#     a method, not a block or the top level;
#   - `a` is a local typed array with 8- to 64-bit elements, and `t` holds an
#     element without loss: a hint narrower than the element would change what
#     the source writes back;
#   - the counters are raw i64 locals stepped by exactly one, once per turn;
#     P, Q and the condition are +, - and invariant products of the counters,
#     raw i64 locals the loop does not assign, literals and array sizes;
#   - the condition compares two such expressions with <, <=, > or >=;
#   - no block in the method mentions a local of the loop.
# At run time the new form runs only when all of this holds, and the source
# loop runs otherwise:
#   - the condition is true, 0 <= lo < hi < a.size;
#   - the number of turns the condition allows is exactly the number of pairs.
#     One turn more is fine if it swaps the middle element with itself.
#     Fewer turns leave the middle alone, more turns undo swaps.
# So every element is written that the source writes, with the same value, and
# no other element is written.
# TUNGSTEN_REVERSE_LOOPS=0 turns the transformation off.

# Elements per end and turn, and the smallest hi - lo that uses blocks, which
# start to pay at about 24 elements.
reverse_block = 8
reverse_long = 23

-> reverse_loop_spec(ctx, node)
  mod = ctx[:mod]
  if mod[:bounds_checks] != false || ctx[:reverse_loops_off] == true || ctx[:overflow_mode] != nil
    return nil
  body = node.body
  if body == nil || body.size() < 4 || body.size() > 5
    return nil
  if ctx[:is_block] != false || ctx[:fn_body] == nil || ctx[:func][:name] == "main"
    return nil

  # t = a[P]; a[P] = a[Q]; a[Q] = t
  first = body[0]
  if !is_ast_node?(first) || ast_kind(first) != :assign || ast_kind(first.target) != :var
    return nil
  t = first.target.name
  p = reverse_element_index(first.value, nil)
  if p == nil
    return nil
  a = first.value.receiver.name
  store = reverse_store_args(body[1], a)
  if store == nil || !reverse_same_expr?(store[0], p)
    return nil
  q = reverse_element_index(store[1], a)
  if q == nil
    return nil
  store = reverse_store_args(body[2], a)
  if store == nil || !reverse_same_expr?(store[0], q)
    return nil
  if !is_ast_node?(store[1]) || ast_kind(store[1]) != :var || store[1].name != t
    return nil

  # The counters and their steps.
  var_types = ctx[:var_types]
  counters = {}
  i = 3
  while i < body.size()
    step = reverse_step_of(body[i])
    if step == nil || counters[step[0]] != nil || var_types[step[0]] != :i64
      return nil
    counters[step[0]] = step[1]
    i += 1
  if a == t || counters[a] != nil || counters[t] != nil
    return nil
  hint = reverse_element_hint(var_types[a])
  if hint == nil || !reverse_lossless?(first, var_types, var_types[a], hint)
    return nil

  # P and Q approach each other, and the condition counts the turns.
  slope_p = reverse_slope(p, counters, var_types)
  slope_q = reverse_slope(q, counters, var_types)
  if slope_p == 1 && slope_q == -1
    lo = p
    hi = q
  elsif slope_p == -1 && slope_q == 1
    lo = q
    hi = p
  else
    return nil
  cond = node.condition
  if !is_ast_node?(cond) || ast_kind(cond) != :binary_op || !(cond.op in (:LT :LTE :GT :GTE))
    return nil
  below = cond.op in (:LT :LTE) ? cond.left : cond.right
  above = cond.op in (:LT :LTE) ? cond.right : cond.left
  slope_below = reverse_slope(below, counters, var_types)
  slope_above = reverse_slope(above, counters, var_types)
  if slope_below == nil || slope_above == nil
    return nil
  closes_by = slope_below - slope_above
  if !(closes_by in (1 2))
    return nil

  if env("TUNGSTEN_REVERSE_LOOPS") == "0" || env("TUNGSTEN_BACKEND") != "clang"
    return nil
  in_loop = {}
  lanes_count_names([node], in_loop)
  in_method = {}
  blocked = {}
  lanes_count_names(ctx[:fn_body], in_method, blocked)
  names = in_loop.keys()
  i = 0
  while i < names.size()
    if blocked[names[i]] == true
      return nil
    i += 1
  {
    array: a,
    load: first,
    temp_used_later: in_method[t] != in_loop[t],
    hint: hint,
    counters: counters,
    lo: lo,
    hi: hi,
    below: below,
    above: above,
    inclusive: cond.op in (:LTE :GTE),
    closes_by: closes_by
  }

# The index of `a[index]` on a local array, or nil. With `name` it has to be
# that array.
-> reverse_element_index(n, name)
  if !is_ast_node?(n) || ast_kind(n) != :call || n.name != "\[]" || n.block != nil
    return nil
  if n.receiver == nil || !is_ast_node?(n.receiver) || ast_kind(n.receiver) != :var
    return nil
  if name != nil && n.receiver.name != name
    return nil
  n.args != nil && n.args.size() == 1 ? n.args[0] : nil

# The index and value of `name[index] = value`, or nil.
-> reverse_store_args(n, name)
  if !is_ast_node?(n) || ast_kind(n) != :call || n.name != "\[]=" || n.block != nil
    return nil
  if n.receiver == nil || !is_ast_node?(n.receiver) || ast_kind(n.receiver) != :var || n.receiver.name != name
    return nil
  n.args != nil && n.args.size() == 2 ? n.args : nil

# [name, 1] for `x += 1` and `x = x + 1`, [name, -1] for the minus forms.
-> reverse_step_of(n)
  if !is_ast_node?(n) || !(ast_kind(n) in (:assign :compound_assign)) || ast_kind(n.target) != :var
    return nil
  name = n.target.name
  op = nil
  amount = n.value
  if ast_kind(n) == :compound_assign
    op = n.op
  elsif is_ast_node?(amount) && ast_kind(amount) == :binary_op && is_ast_node?(amount.left)
    if ast_kind(amount.left) == :var && amount.left.name == name
      op = amount.op
      amount = amount.right
  if !(op in (:PLUS :MINUS)) || !is_ast_node?(amount) || ast_kind(amount) != :int || amount.value != 1
    return nil
  [name, op == :PLUS ? 1 : -1]

# By how much one turn changes an index expression, or nil when it holds
# something else than counters, raw i64 locals, literals and array sizes.
-> reverse_slope(n, counters, var_types)
  if !is_ast_node?(n)
    return nil
  k = ast_kind(n)
  if k == :int
    return 0
  if k == :var
    if var_types[n.name] != :i64
      return nil
    return counters[n.name] == nil ? 0 : counters[n.name]
  if k == :call
    sized = n.name == "size" && (n.args == nil || n.args.size() == 0) && n.block == nil
    if sized && n.receiver != nil && is_ast_node?(n.receiver) && ast_kind(n.receiver) == :var
      return reverse_element_hint(var_types[n.receiver.name]) == nil ? nil : 0
    return nil
  if k != :binary_op
    return nil
  left = reverse_slope(n.left, counters, var_types)
  right = reverse_slope(n.right, counters, var_types)
  if left == nil || right == nil
    return nil
  if n.op == :PLUS
    return left + right
  if n.op == :MINUS
    return left - right
  if left != 0 || right != 0
    return nil
  if n.op in (:STAR :LSHIFT :RSHIFT)
    return 0
  # A literal divisor cannot raise.
  if n.op == :SLASH && ast_kind(n.right) == :int && n.right.value > 0
    return 0
  nil

-> reverse_same_expr?(a, b)
  if !is_ast_node?(a) || !is_ast_node?(b)
    return false
  if ast_kind(a) == :binary_op && ast_kind(b) == :binary_op
    return a.op == b.op && reverse_same_expr?(a.left, b.left) && reverse_same_expr?(a.right, b.right)
  licm_expr_equiv?(a, b)

# The hint a local needs to hold an element of this array type unchanged, or
# nil for element types the rewrite does not cover.
-> reverse_element_hint(type)
  if type in (:typed_array_u8 :typed_array_i8 :typed_array_u16 :typed_array_i16 :typed_array_u32 :typed_array_i32 :typed_array_i64)
    return "i64"
  if type == :typed_array_f64
    return "f64"
  if type == :typed_array_f32
    return "f32"
  nil

# Does the source's own temporary give back what it was given?
-> reverse_lossless?(load, var_types, array_type, hint)
  type = load.type_hint == nil ? var_types[load.target.name] : normalize_type_symbol(load.type_hint.to_s())
  if type == nil
    return hint == "i64"
  type == normalize_type_symbol(hint) || "typed_array_" + type.to_s() == array_type.to_s()

# -- Lowering --

-> lower_while_reverse(ctx, node, spec)
  # The label only marks the place in the IR, for readers and for
  # scripts/test-reverse-loops.sh.
  tag = next_label(ctx[:func], "reverse")
  emit_wire_br(ctx[:func], tag, nil, nil)
  start_block(ctx[:func], tag)
  lo = "__lo." + tag
  hi = "__hi." + tag
  turns = "__turns." + tag
  lower_statement(ctx, reverse_let(lo, spec[:lo], "i64"))
  lower_statement(ctx, reverse_let(hi, spec[:hi], "i64"))
  saved_off = ctx[:reverse_loops_off]
  ctx[:reverse_loops_off] = true
  distance = reverse_op(reverse_var(hi), :MINUS, reverse_var(lo))

  # How many turns the condition allows, while it is true.
  left = reverse_op(spec[:above], :MINUS, spec[:below])
  if spec[:inclusive]
    left = reverse_op(left, :PLUS, reverse_int(1))
  if spec[:closes_by] == 2
    left = reverse_op(reverse_op(left, :PLUS, reverse_int(1)), :RSHIFT, reverse_int(1))
  lower_statement(ctx, reverse_let(turns, left, "i64"))

  # Blocks from both ends, then the source loop. They stop with more than one
  # element left, so the source loop's last turn sets its temporary.
  from = "__from." + tag
  blocks = [reverse_let(from, reverse_var(lo), "i64")]
  more = reverse_op(distance, :GT, reverse_int(2 * reverse_block))
  blocks.push(Tungsten:AST:While.new(more, reverse_swaps(spec, tag, lo, hi, reverse_block)))
  done = reverse_op(reverse_var(lo), :MINUS, reverse_var(from))
  reverse_advance(spec, done, blocks)
  long = Tungsten:AST:And.new(reverse_op(distance, :GTE, reverse_int(reverse_long)), reverse_guard(node, spec, lo, hi, turns))
  rest = [Tungsten:AST:If.new(long, blocks, [], nil), node]

  if spec[:closes_by] == 2
    lower_program(ctx, rest)
  else
    last = "__last." + tag
    short = reverse_swaps(spec, tag, lo, hi, 1)
    unmet = reverse_op(reverse_var(lo), :LT, reverse_var(hi))
    if spec[:temp_used_later]
      # The last turn loads what is by now at the other end of its pair.
      reach = reverse_op(reverse_var(turns), :MINUS, reverse_int(1))
      first_end = reverse_same_expr?(spec[:lo], spec[:load].value.args[0]) ? reverse_op(reverse_var(hi), :MINUS, reach) : reverse_op(reverse_var(lo), :PLUS, reach)
      short.unshift(reverse_let(last, first_end, "i64"))
    short.push(Tungsten:AST:While.new(unmet, reverse_swaps(spec, tag, lo, hi, 1)))
    reverse_advance(spec, reverse_var(turns), short)
    if spec[:temp_used_later]
      load = Tungsten:AST:Assign.new(reverse_var(spec[:load].target.name), reverse_element(spec, reverse_var(last)))
      ast_set(load, :type_hint, spec[:load].type_hint)
      short.push(load)
    fits = Tungsten:AST:And.new(reverse_guard(node, spec, lo, hi, turns), reverse_op(distance, :LT, reverse_int(reverse_long)))
    lower_statement(ctx, Tungsten:AST:If.new(fits, short, [], rest))
  ctx[:reverse_loops_off] = saved_off
  nil

# The run-time conditions of the header comment.
-> reverse_guard(node, spec, lo, hi, turns)
  guard = Tungsten:AST:And.new(node.condition, reverse_op(reverse_var(lo), :GTE, reverse_int(0)))
  guard = Tungsten:AST:And.new(guard, reverse_op(reverse_var(lo), :LT, reverse_var(hi)))
  size = Tungsten:AST:Call.new(reverse_var(spec[:array]), "size", [])
  guard = Tungsten:AST:And.new(guard, reverse_op(reverse_var(hi), :LT, size))
  distance = reverse_op(reverse_var(hi), :MINUS, reverse_var(lo))
  pairs = reverse_op(reverse_op(distance, :PLUS, reverse_int(1)), :RSHIFT, reverse_int(1))
  with_middle = reverse_op(reverse_op(distance, :RSHIFT, reverse_int(1)), :PLUS, reverse_int(1))
  meets = Tungsten:AST:Or.new(reverse_op(reverse_var(turns), :EQ, pairs), reverse_op(reverse_var(turns), :EQ, with_middle))
  Tungsten:AST:And.new(guard, meets)

# `count` swaps from each end: every load, then every store, then lo and hi.
-> reverse_swaps(spec, tag, lo, hi, count)
  out = []
  k = 0
  while k < count
    out.push(reverse_let("__up" + k.to_s() + "." + tag, reverse_element(spec, reverse_offset(lo, :PLUS, k)), spec[:hint]))
    k += 1
  k = 0
  while k < count
    out.push(reverse_let("__down" + k.to_s() + "." + tag, reverse_element(spec, reverse_offset(hi, :MINUS, k)), spec[:hint]))
    k += 1
  k = 0
  while k < count
    value = reverse_var("__down" + k.to_s() + "." + tag)
    out.push(Tungsten:AST:Call.new(reverse_var(spec[:array]), "\[]=", [reverse_offset(lo, :PLUS, k), value]))
    k += 1
  k = 0
  while k < count
    value = reverse_var("__up" + k.to_s() + "." + tag)
    out.push(Tungsten:AST:Call.new(reverse_var(spec[:array]), "\[]=", [reverse_offset(hi, :MINUS, k), value]))
    k += 1
  out.push(Tungsten:AST:CompoundAssign.new(reverse_var(lo), :PLUS, reverse_int(count)))
  out.push(Tungsten:AST:CompoundAssign.new(reverse_var(hi), :MINUS, reverse_int(count)))
  out

# The source's counters after `turns` turns.
-> reverse_advance(spec, turns, out)
  names = spec[:counters].keys()
  i = 0
  while i < names.size()
    op = spec[:counters][names[i]] == 1 ? :PLUS : :MINUS
    out.push(Tungsten:AST:CompoundAssign.new(reverse_var(names[i]), op, turns))
    i += 1
  nil

-> reverse_var(name)
  Tungsten:AST:Var.new(name)

-> reverse_int(value)
  Tungsten:AST:Int.new(value)

-> reverse_op(left, op, right)
  Tungsten:AST:BinaryOp.new(left, op, right)

-> reverse_offset(name, op, k)
  k == 0 ? reverse_var(name) : reverse_op(reverse_var(name), op, reverse_int(k))

-> reverse_element(spec, index)
  Tungsten:AST:Call.new(reverse_var(spec[:array]), "\[]", [index])

-> reverse_let(name, value, hint)
  let = Tungsten:AST:Assign.new(reverse_var(name), value)
  ast_set(let, :type_hint, hint)
  let
