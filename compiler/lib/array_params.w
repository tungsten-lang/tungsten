# The arrays a function takes are separate arrays.
#
#     -> smooth(out, src, n) (f64[] f64[] i64) i64
#       i = 1
#       while i < n - 1
#         out[i] = (src[i - 1] + src[i + 1]) / ~2.0
#         i += 1
#       0
#
# A top-level function with a declared signature that stores into the elements
# of an array parameter may assume that its other array parameters lie
# elsewhere in memory: here, that no store to out changes src, so several turns
# can run at once (alias_scope_slots in lowering/definitions.w).
# `smooth(a, a, n)` breaks that, and so does a slice next to its original, since
# the two share memory. Nothing is assumed about the parameters of methods.
#
# This file finds the pairs of parameters the rule is about. Development
# builds check them on entry to the function (w_array_params_check in
# core/runtime/arrays.w) and so does the interpreter; --release builds do not
# look. Arrays that are only read may be the same one: `dot(a, a, n)`.
use ast

# [[i, j], ...]: the parameters i < j that must not share memory, or nil.
-> array_param_conflicts(params, param_types, body)
  if params == nil || param_types == nil || body == nil
    return nil
  names = []
  places = []
  i = 0
  while i < params.size() && i < param_types.size()
    t = param_types[i].to_s()
    if t.size() >= 3 && t.slice(t.size() - 2, 2) == "\[]"
      names.push(ast_get(params[i], :name))
      places.push(i)
    i += 1
  if names.size() < 2
    return nil
  st = {read: {}, stored: {}, rebound: {}}
  array_params_scan(body, st)
  pairs = []
  i = 0
  while i < names.size()
    j = i + 1
    while j < names.size()
      if array_params_conflict?(names[i], names[j], st)
        pairs.push([places[i], places[j]])
      j += 1
    i += 1
  pairs.size() == 0 ? nil : pairs

# One is stored into and the other is used. A parameter that is assigned may
# hold another array by then, so nothing is assumed about it.
-> array_params_conflict?(a, b, st)
  if st[:rebound][a] == true || st[:rebound][b] == true
    return false
  if st[:stored][a] == true
    return st[:stored][b] == true || st[:read][b] == true
  st[:stored][b] == true && st[:read][a] == true

-> array_params_scan(nodes, st)
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if is_ast_node?(n)
      k = ast_kind(n)
      if !(k in (:method_def :fn_def))
        if k == :call
          array_params_note_call(n, st)
        elsif k in (:assign :compound_assign)
          array_params_note_target(n.target, st)
        elsif k == :multi_assign
          j = 0
          while j < n.targets.size()
            array_params_note_target(n.targets[j], st)
            j += 1
        array_params_scan(ast_children_nested(n), st)
    i += 1
  nil

-> array_params_note_target(target, st)
  if !is_ast_node?(target)
    return nil
  if ast_kind(target) == :var
    st[:rebound][target.name] = true
  elsif ast_kind(target) == :call && target.name == "\[]" && is_ast_node?(target.receiver) && ast_kind(target.receiver) == :var
    st[:stored][target.receiver.name] = true
  nil

-> array_params_note_call(n, st)
  if n.receiver == nil
    if n.name in ("array_load_u64" "array_store_u64") && n.args.size() > 0 && is_ast_node?(n.args[0]) && ast_kind(n.args[0]) == :var
      kind = n.name == "array_store_u64" ? :stored : :read
      st[kind][n.args[0].name] = true
    return nil
  if !is_ast_node?(n.receiver) || ast_kind(n.receiver) != :var
    return nil
  if n.name == "\[]="
    st[:stored][n.receiver.name] = true
  elsif !(n.name in ("size" "length" "empty?" "class"))
    # a.each and the like read the elements in place.
    st[:read][n.receiver.name] = true
  nil
