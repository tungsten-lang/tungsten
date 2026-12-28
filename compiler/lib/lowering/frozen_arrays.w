# Lowering / frozen_arrays — stores into typed arrays that may be frozen.
#
# `a.freeze` sets a bit in the array's header, and every store has to raise
# FrozenError when it finds it. The runtime's stores and the inline store of a
# boxed array test the header anyway. The inline store of a typed array does
# not, and a test for each element would be felt in a tight loop, so it is
# compiled in only where it can matter: in a program that freezes something.
#
# program_freezes? looks for that in the whole program, including the parts of
# core it uses: a call named `freeze` without arguments, the name passed on as
# a symbol, or w_freeze called directly. Freezing a hash or an object counts,
# because it also freezes the arrays inside. Nothing else freezes one, and a
# compiled program cannot call a method by a name it computes. Without a
# freeze the stores are the same instructions as ever.
#
# With one, a frozen array is looked for once, before the code that is worth it:
#
#   - A function whose body cannot freeze anything, and which stores to its
#     typed array parameters in a loop, is compiled a second time as
#     `name__writable`, without tests. The function itself tests the parameters
#     and passes the call on, or runs its own body, which tests at each store.
#   - Any other loop that cannot freeze anything is lowered twice behind one
#     test: with a test at each store if an array is frozen, else without.
#   - Any other store tests its array on the spot: one load and one branch.
#
# So the error comes from the store that hits the frozen array, after everything
# that precedes it, and never from a store that is not reached.

-> program_freezes?(expressions)
  found = [false]
  freeze_walk(expressions, found)
  found[0]

-> freeze_walk(value, found)
  if value == nil || found[0]
    return nil
  if type(value) == "Array"
    i = 0
    while i < value.size()
      freeze_walk(value[i], found)
      i += 1
    return nil
  if !is_ast_node?(value)
    return nil
  kind = ast_kind(value)
  if kind in (:int :float :string :char :bool :nil_lit :self_ref :var :ivar :cvar :gvar :param)
    return nil
  if kind == :symbol
    found[0] = true if value.value == "freeze"
    return nil
  # A method named freeze (Array's, Hash's) runs only where one is called.
  if kind == :method_def && value.name == "freeze"
    return nil
  if kind == :call
    if value.name == "freeze" && (value.args == nil || value.args.size() == 0)
      found[0] = true
      return nil
    if value.receiver == nil && value.name in ("ccall" "ccall_nobox" "ccall_rawargs") && value.args != nil && value.args.size() > 0
      target = value.args[0]
      if is_ast_node?(target) && ast_kind(target) == :string && target.value == "w_freeze"
        found[0] = true
        return nil
  # Mode blocks are plain hashes, outside the node schema.
  if kind in (:fastmath_block :strictmath_block :overflow_block)
    return freeze_walk(value[:body], found)
  freeze_walk(ast_children_nested(value), found)

# The typed arrays the loop stores to, as {name: receiver}, or nil if there is
# nothing to gain: no such store, or something in the loop could freeze one.
-> frozen_loop_arrays(ctx, node)
  if ctx[:mod][:freezes] != true || ctx[:frozen_tests_placed] == true
    return nil
  st = frozen_scan(ctx[:mod], ctx[:var_types], [node.condition, node.body])
  if st == nil || st[:unknown].size() > 0
    return nil
  st[:written].size() == 0 ? nil : st[:written]

# The typed arrays a method stores to, if it is worth a `__writable` twin.
-> frozen_twin_arrays(mod, node, types)
  if mod[:freezes] != true || node.param_types == nil || node.body == nil
    return nil
  st = frozen_scan(mod, types, node.body)
  if st == nil || !st[:loops] || st[:unknown].size() > 0
    return nil
  names = st[:written].keys()
  params = 0
  i = 0
  while i < names.size()
    if frozen_param?(node, names[i])
      params += 1
    elsif st[:fresh][names[i]] != true
      return nil
    i += 1
  params == 0 ? nil : st[:written]

-> frozen_param?(node, name)
  i = 0
  while i < node.params.size()
    if node.params[i].name == name
      return true
    i += 1
  false

# What the code does to typed arrays, or nil if it could freeze one.
#   written  {name: receiver} of the arrays it stores to
#   fresh    variables that are given a new `T[n]`, which nothing has frozen
#   unknown  arrays it stores to in a variable that is given some other array
#   loops    whether there is a loop
-> frozen_scan(mod, var_types, code)
  types = {}
  names = var_types.keys()
  i = 0
  while i < names.size()
    types[names[i]] = var_types[names[i]]
    i += 1
  st = {types: types, fn_types: mod[:fn_return_types], written: {}, fresh: {}, assigned: {}, unknown: [], loops: false}
  if !cannot_freeze?(code, st)
    return nil
  names = st[:written].keys()
  i = 0
  while i < names.size()
    st[:unknown].push(names[i]) if st[:assigned][names[i]] == true
    i += 1
  st

# Does `n` consist of arithmetic on machine numbers, element accesses of typed
# arrays, local assignments and branches only? Everything else may call code
# that freezes an array. Collects the typed arrays stored to and the variables
# assigned.
-> cannot_freeze?(n, st)
  if n == nil
    return true
  if type(n) == "Array"
    i = 0
    while i < n.size()
      if !cannot_freeze?(n[i], st)
        return false
      i += 1
    return true
  if !is_ast_node?(n)
    return true
  case ast_kind(n)
  when :int, :float, :bool, :nil_lit, :char, :ivar, :break, :next
    return true
  when :var
    # A name without a type may be a call.
    return st[:types][n.name] != nil
  when :while
    st[:loops] = true
    return cannot_freeze?(ast_children_nested(n), st)
  when :typed_array
    return cannot_freeze?(n.size, st) && plain_number?(n.size, st)
  when :and, :or, :not, :if, :return
    return cannot_freeze?(ast_children_nested(n), st)
  when :binary_op
    return cannot_freeze?(n.left, st) && cannot_freeze?(n.right, st) && plain_number?(n.left, st) && plain_number?(n.right, st)
  when :unary_op
    return cannot_freeze?(n.operand, st) && plain_number?(n.operand, st)
  when :assign
    if !cannot_freeze?(n.value, st)
      return false
    if ast_kind(n.target) == :var
      name = n.target.name
      if ast_kind(n.value) == :typed_array
        st[:fresh][name] = true
      else
        st[:assigned][name] = true
      t = n.type_hint == nil ? infer_type(n.value, st[:types], st[:fn_types]) : n.type_hint.to_sym()
      st[:types][name] = t if t != nil && st[:types][name] == nil
      return true
    # An instance variable that holds an array may get another one.
    return ast_kind(n.target) == :ivar && plain_number?(n.value, st)
  when :compound_assign
    if !cannot_freeze?(n.value, st) || !plain_number?(n.value, st) || !plain_number?(n.target, st)
      return false
    if ast_kind(n.target) == :call
      return typed_element_access?(n.target, 1, true, st)
    return ast_kind(n.target) in (:var :ivar)
  when :call
    if n.receiver == nil && n.name in ("array_load_u64" "array_store_u64")
      return typed_array_word_access?(n, st)
    if n.name == "\[]"
      return typed_element_access?(n, 1, false, st)
    if n.name == "\[]="
      return typed_element_access?(n, 2, true, st)
    if n.block != nil || n.receiver == nil || (n.args != nil && n.args.size() > 0)
      return false
    if n.name == "size"
      return ast_kind(n.receiver) in (:var :ivar) && is_typed_array_type?(infer_type(n.receiver, st[:types], st[:fn_types]))
    return n.name in ("sqrt" "abs" "to_f" "to_i") && cannot_freeze?(n.receiver, st) && plain_number?(n.receiver, st)
  false

# A value of a built-in number type, whose operators call no method of the
# program.
-> plain_number?(n, st)
  t = infer_type(n, st[:types], st[:fn_types])
  t in (:int :float :bool :i1) || is_machine_int_type(t) || is_machine_float_type(t)

# `a[i]` or `a[i] = v` with a typed array in a variable.
-> typed_element_access?(n, argc, writing, st)
  recv = n.receiver
  if recv == nil || !(ast_kind(recv) in (:var :ivar)) || n.args == nil || n.args.size() != argc || !cannot_freeze?(n.args, st)
    return false
  t = infer_type(recv, st[:types], st[:fn_types])
  if t == :typed_array_w64 || !plain_number?(n.args[0], st)
    return false
  # A SmallArray has no flags and cannot be frozen.
  if is_small_array_type?(t)
    return true
  if !is_typed_array_type?(t)
    return false
  st[:written][recv.name] = recv if writing
  true

# array_load_u64(a, offset) or array_store_u64(a, offset, word).
-> typed_array_word_access?(n, st)
  recv = n.args == nil || n.args.size() == 0 ? nil : n.args[0]
  if !is_ast_node?(recv) || !(ast_kind(recv) in (:var :ivar)) || !cannot_freeze?(n.args, st)
    return false
  if !is_typed_array_type?(infer_type(recv, st[:types], st[:fn_types]))
    return false
  i = 1
  while i < n.args.size()
    if !plain_number?(n.args[i], st)
      return false
    i += 1
  st[:written][recv.name] = recv if n.name == "array_store_u64"
  true

# Both arms lower the same loop again, which finds the flags set here.
-> lower_while_writable(ctx, node, arrays)
  wfn = ctx[:func]
  names = arrays.keys()
  regs = []
  i = 0
  while i < names.size()
    # An array the loop itself creates has no value yet.
    if ast_kind(arrays[names[i]]) == :ivar || ctx[:bindings][names[i]] != nil || wfn[:var_slots][names[i]] != nil || wfn[:params].include?(names[i])
      regs.push(ensure_i64_value(wfn, lower_expression(ctx, arrays[names[i]])))
    i += 1
  frozen_label = next_label(wfn, "loop.frozen")
  writable_label = next_label(wfn, "loop.writable")
  done_label = next_label(wfn, "loop.done")
  emit_frozen_branch(wfn, regs, frozen_label, writable_label)
  bindings = lanes_bindings_copy(ctx[:bindings])
  ctx[:frozen_tests_placed] = true
  start_block(wfn, writable_label)
  ctx[:writable_arrays] = arrays
  lower_while(ctx, node)
  ctx[:writable_arrays] = nil
  if !block_terminated(wfn)
    emit_wire_br(wfn, done_label, nil, nil)
  # Registers of the first arm do not dominate the second.
  ctx[:bindings] = lanes_bindings_copy(bindings)
  start_block(wfn, frozen_label)
  lower_while(ctx, node)
  if !block_terminated(wfn)
    emit_wire_br(wfn, done_label, nil, nil)
  ctx[:frozen_tests_placed] = nil
  start_block(wfn, done_label)
  nil

-> emit_frozen_branch(wfn, regs, frozen_label, writable_label)
  frozen = "0"
  i = 0
  while i < regs.size()
    flag = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [regs[i]], nil, nil, "__w_ta_frozen_or_nil", nil, nil, flag)
    either = next_temp(wfn)
    emit_wire_or_i64(wfn, frozen, flag, either)
    frozen = either
    i += 1
  some = next_temp(wfn)
  emit_wire_icmp_i64(wfn, frozen, "ne", "0", some)
  emit_wire_cond_br(wfn, some, writable_label, :unlikely, frozen_label)
  nil

# Compile the twin of a method for writable arrays. Answers its function.
-> lower_writable_twin(ctx, node, arrays)
  twin = ast_deep_clone(node)
  twin.name = "" + node.name + "__writable"
  twin_ctx = {
    mod: ctx[:mod],
    class_name: nil,
    source_path: ctx[:source_path],
    is_class_method: false,
    verbose: ctx[:verbose],
    writable_arrays: arrays
  }
  index = ctx[:mod][:functions].size()
  lower_statement(twin_ctx, twin)
  wfn = ctx[:mod][:functions][index]
  # Cinder gives registers to a whole function at a time: inlined, the twin
  # would share them with the code for frozen arrays.
  wfn[:noinline] = true
  wfn

# At the entry of the method: hand over to the twin unless a parameter is
# frozen. Both were compiled from the same definition, so they take the same
# arguments and return the same kind of value.
-> emit_writable_entry(wfn, twin, arrays)
  args = []
  regs = []
  i = 0
  while i < wfn[:params].size()
    args.push(llvm_param_reg(wfn[:params][i]))
    regs.push(args[i]) if arrays[wfn[:params][i]] != nil
    i += 1
  frozen_label = next_label(wfn, "entry.frozen")
  writable_label = next_label(wfn, "entry.writable")
  emit_frozen_branch(wfn, regs, frozen_label, writable_label)
  start_block(wfn, writable_label)
  result = next_temp(wfn)
  emit_machine_call_return(wfn, wfn[:raw_return_type], wfn[:llvm_param_types], args, twin[:name], result)
  emit_wire_ret_i64(wfn, nil, result)
  if wfn[:return_type] in ("double" "float")
    wire_set(last_emitted_instruction(wfn), :ret_llvm_type, wfn[:return_type])
  start_block(wfn, frozen_label)
  nil

-> same_signature?(a, b)
  a[:return_type] == b[:return_type] && a[:raw_return_type] == b[:raw_return_type] && a[:raw_i64_signature] == b[:raw_i64_signature] && (a[:llvm_param_types] == nil) == (b[:llvm_param_types] == nil)

# Raise FrozenError at `node` if the array `recv`, in `arr_reg`, is frozen.
-> emit_frozen_check(ctx, arr_reg, recv, node)
  if ctx[:mod][:freezes] != true
    return nil
  known = ctx[:writable_arrays]
  if known != nil && recv != nil && ast_kind(recv) in (:var :ivar) && known[recv.name] != nil
    return nil
  wfn = ctx[:func]
  frozen = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [arr_reg], nil, nil, "__w_ta_frozen", nil, nil, frozen)
  raises = next_temp(wfn)
  emit_wire_icmp_i64(wfn, frozen, "ne", "0", raises)
  raise_label = next_label(wfn, "frozen")
  ok_label = next_label(wfn, "writable")
  emit_wire_cond_br(wfn, raises, ok_label, :unlikely, raise_label)
  start_block(wfn, raise_label)
  emit_error_place(ctx, node)
  emit_wire_call_direct_void(wfn, [], "w_frozen_array_error")
  emit_wire_unreachable(wfn)
  start_block(wfn, ok_label)
  nil
