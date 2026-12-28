# Declared float parameters in loops: convert once.
#
# `-> scale(a, n, k) (f64[] i64 f64)` receives k as a boxed value, because the
# caller may pass 2 or 1/3 as well as ~0.5, and every float operation that
# uses k converts it. In a loop that is the same conversion again and again,
# with a branch and a call that keep the backend from doing better. Here
#
#     while i < n
#       a[i] = a[i] * k
#       i += 1
#
# is lowered as `if i < n: convert k; the loop, using the converted value`.
#
# The conversion raises when the argument is not a number, and a loop of zero
# turns must not raise, nor may the error come after or before something the
# program can see. So the parameters converted ahead are those for which
#   - the first turn certainly converts them: they are an operand of float
#     arithmetic or of a comparison with a float, in the condition or in a
#     part of the body that always runs;
#   - nothing that runs before that has an effect outside the method's own
#     locals, can raise or can leave the loop;
#   - the condition only computes with numbers, so asking it twice is the same
#     as asking it once;
#   - the method has no rescue and no block that could see those locals.
# A loop up to a literal of 8 or less is left alone: it has too few turns.
# Uses that are not float arithmetic (k.class, << k, f(k)) still get the
# argument as it was passed. This holds for the parameters of a method, not of
# a block, that the method does not assign (those are converted on entry), and
# for builds without per-access bounds checks (--release), where reading an
# element cannot raise.
# TUNGSTEN_FLOAT_PARAMS=0 turns the transformation off.

# The parameters the loop may convert ahead, or nil.
-> loop_float_params(ctx, node)
  wfn = ctx[:func]
  if ctx[:mod][:bounds_checks] != false || ctx[:is_block] != false || ctx[:fn_body] == nil || wfn[:name] == "main"
    return nil
  if wfn[:llvm_param_types] != nil || node.body == nil || float_params_few_turns?(node.condition)
    return nil
  waiting = {}
  i = 0
  while i < wfn[:params].size()
    name = wfn[:params][i]
    if ctx[:var_types][name] in (:f64 :f32) && wfn[:var_slots][name] == nil && ctx[:bindings][name] == nil
      if wfn[:raw_floats] == nil || wfn[:raw_floats][llvm_param_reg(name)] == nil
        waiting[name] = true
    i += 1
  if waiting.size() == 0 || env("TUNGSTEN_FLOAT_PARAMS") == "0"
    return nil

  st = {ok: true, types: {}, var_types: float_params_types(ctx[:var_types]), written: {}}
  lanes_check_scalar_expr(node.condition, st)
  found = {}
  assigned = {}
  if st[:ok]
    float_params_used([node.condition], waiting, st, found)
  i = 0
  while st[:ok] && i < node.body.size()
    n = node.body[i]
    k = is_ast_node?(n) ? ast_kind(n) : nil
    if k == :if
      # Only the first condition certainly runs.
      lanes_check_scalar_expr(n.condition, st)
      if st[:ok]
        float_params_used([n.condition], waiting, st, found)
      st[:ok] = false
    elsif k in (:assign :compound_assign :call)
      local = k != :call && ast_kind(n.target) == :var
      if k == :assign && local
        float_params_infer(ctx, n, st)
      lanes_check_suffix_node(n, st)
      if st[:ok]
        float_params_used([n], waiting, st, found)
      if local
        assigned[n.target.name] = true
      else
        # An element was written: nothing after this may be moved ahead.
        st[:ok] = false
    else
      st[:ok] = false
    i += 1
  if found.size() == 0
    return nil

  mentions = {}
  blocked = {}
  lanes_count_names(ctx[:fn_body], mentions, blocked)
  names = assigned.keys()
  i = 0
  while i < names.size()
    if blocked[names[i]] == true
      return nil
    i += 1
  float_params_rescue?(ctx[:fn_body]) ? nil : found.keys()

# The checks below know a machine float as :f64, inference also as :float.
-> float_params_types(var_types)
  out = {}
  names = var_types.keys()
  i = 0
  while i < names.size()
    t = var_types[names[i]]
    out[names[i]] = t == :float ? :f64 : t
    i += 1
  out

# The type of a local that is set to a float without a declaration.
-> float_params_infer(ctx, n, st)
  name = n.target.name
  if n.type_hint != nil || st[:var_types][name] != nil || st[:types][name] != nil
    return nil
  types = lanes_bindings_copy(st[:var_types])
  known = st[:types].keys()
  i = 0
  while i < known.size()
    types[known[i]] = st[:types][known[i]]
    i += 1
  if infer_type(n.value, types, ctx[:mod][:fn_return_types], lowering_infer_maps) in (:f64 :float)
    st[:types][name] = :f64
  nil

# `i < 5`: the extra test costs more than the few conversions, and backends
# unroll such a loop only in its plain form.
-> float_params_few_turns?(cond)
  if !is_ast_node?(cond) || ast_kind(cond) != :binary_op || !(cond.op in (:LT :LTE))
    return false
  is_ast_node?(cond.right) && ast_kind(cond.right) == :int && cond.right.value <= 8

-> float_params_rescue?(nodes)
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if is_ast_node?(n)
      if ast_kind(n) in (:begin :rescue_expr) || float_params_rescue?(ast_children_nested(n))
        return true
    i += 1
  false

# Collect the waiting parameters that are certainly converted: direct operands
# of float arithmetic, outside the parts that `and` and `or` may skip.
-> float_params_used(nodes, waiting, st, found)
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if is_ast_node?(n)
      k = ast_kind(n)
      if k == :binary_op && n.op in (:PLUS :MINUS :STAR :SLASH :LT :LTE :GT :GTE)
        float_params_operand(n.left, n.right, waiting, st, found)
        float_params_operand(n.right, n.left, waiting, st, found)
      if k == :compound_assign && n.op in (:PLUS :MINUS :STAR :SLASH)
        float_params_operand(n.value, n.target, waiting, st, found)
      if k in (:and :or)
        float_params_used([n.left], waiting, st, found)
      else
        float_params_used(ast_children_nested(n), waiting, st, found)
    i += 1
  nil

-> float_params_operand(n, other, waiting, st, found)
  if is_ast_node?(n) && ast_kind(n) == :var && waiting[n.name] == true && float_params_float?(other, st)
    found[n.name] = true
  nil

# Certainly a machine float, whatever the arguments are.
-> float_params_float?(n, st)
  if !is_ast_node?(n)
    return false
  k = ast_kind(n)
  if k == :float
    return true
  if k == :var
    t = st[:var_types][n.name]
    if t == nil
      t = st[:types][n.name]
    return t in (:f64 :f32 :float)
  if k == :binary_op && n.op in (:PLUS :MINUS :STAR :SLASH)
    return float_params_float?(n.left, st) || float_params_float?(n.right, st)
  if k == :call && n.receiver != nil && ast_kind(n.receiver) == :var && n.name == "\[]"
    return st[:var_types][n.receiver.name] in (:typed_array_f64 :typed_array_f32)
  if k == :call && n.receiver != nil && n.name in ("sqrt" "abs")
    return float_params_float?(n.receiver, st)
  false

# `if condition: convert; the loop`. The `if` lowers the loop again, which
# then finds its parameters in ctx[:float_params_now].
-> lower_while_float_params(ctx, node, names)
  ctx[:float_params_now] = names
  lower_statement(ctx, Tungsten:AST:If.new(node.condition, [node], [], nil))
  nil

-> float_params_convert(ctx, names)
  wfn = ctx[:func]
  if wfn[:raw_floats] == nil
    wfn[:raw_floats] = {}
  i = 0
  while i < names.size()
    reg = llvm_param_reg(names[i])
    wfn[:raw_floats][reg] = ensure_raw_f64(wfn, typed_value(:i64, reg))
    i += 1
  nil

-> float_params_forget(ctx, names)
  i = 0
  while i < names.size()
    ctx[:func][:raw_floats][llvm_param_reg(names[i])] = nil
    i += 1
  nil
