# A capture-free block still has identity. Give it a descriptor in its
# caller's frame only if every use is an invocation, possibly through a
# local literal array. Never expose the address to another user function.
-> borrowed_block_literal?(inst)
  wire_kind(inst) == :closure_new && wire_get(inst, :capture_count) == 0

# Only a direct call to a pure, zero-argument constructor can move the
# creation into its caller. The original function still returns an owned
# closure at every other call site.
-> borrowed_block_factory(func)
  return nil if func[:blocks].size() != 1 || func[:is_memoized]
  ins = func[:blocks][0][:instructions]
  return nil if ins.size() != 3 || !borrowed_block_literal?(ins[1])
  return nil if wire_kind(ins[0]) != :null_ptr || wire_kind(ins[2]) != :ret_i64
  return nil if wire_get(ins[2], :value) != wire_get(ins[1], :temp)
  return nil if func[:params].size() != 0 || (func[:extra_params] != nil && func[:extra_params].size() != 0)
  ins[1]

# Do not accept a second use as an argument, even on the same instruction.
-> borrowed_block_invocation?(inst, value)
  op = wire_kind(inst)
  start = 0
  if op == :call_method_i64
    return false if wire_get(inst, :receiver) != value || wire_get(inst, :method_name_val) != inline_name_text("call")
    return false if wire_get(inst, :temp_args_val) == value
  elsif op == :call_direct_i64
    start = 1
  else
    return false
  args = wire_get(inst, :args)
  if start == 1
    return false if args == nil || wire_sequence_size(args) == 0 || wire_sequence_get(args, 0) != value
    argc = wire_sequence_size(args) - 1
    callee = wire_get(inst, :name)
    return false if callee != "w_closure_call_" + argc.to_s() && callee != "w_variable_call"
  while args != nil && start < wire_sequence_size(args)
    return false if wire_sequence_get(args, start) == value
    start += 1
  true

-> borrowed_block_table?(arr, defs, uses)
  alloc = defs[arr]
  return false if alloc == nil || wire_kind(alloc) != :call_direct_i64 || wire_get(alloc, :name) != "w_array_new_uninit_sized"
  readers = uses[arr]
  i = 0
  while i < readers.size()
    inst = readers[i]
    return false if wire_kind(inst) != :call_direct_i64
    args = wire_get(inst, :args)
    return false if wire_sequence_get(args, 0) != arr
    name = wire_get(inst, :name)
    result = wire_get(inst, :temp)
    if name == "__w_array_lit_store"
      # A store can itself return its operand. No self-referential table.
      return false if uses[result] != nil || wire_sequence_get(args, 2) == arr
    elsif name == "__w_array_get_i64_fast" || name == "w_array_get" || name == "w_array_get_i64"
      calls = uses[result]
      j = 0
      while calls != nil && j < calls.size()
        return false if !borrowed_block_invocation?(calls[j], result)
        j += 1
    elsif name != "w_array_size"
      return false
    i += 1
  true

-> borrowed_block_local?(value, defs, uses)
  readers = uses[value]
  return false if readers == nil
  i = 0
  while i < readers.size()
    inst = readers[i]
    if wire_kind(inst) == :call_direct_i64 && wire_get(inst, :name) == "__w_array_lit_store"
      args = wire_get(inst, :args)
      return false if wire_sequence_get(args, 2) != value || wire_sequence_get(args, 1) == value
      return false if !borrowed_block_table?(wire_sequence_get(args, 0), defs, uses)
    elsif !borrowed_block_invocation?(inst, value)
      return false
    i += 1
  true

-> borrow_local_blocks(func, factories)
  # Only entry definitions. Bound the extra frame space and do not reuse
  # storage for a descriptor potentially live across a loop back edge.
  blocks = func[:blocks]
  entry = blocks[0][:instructions]
  candidates = {}
  i = 0
  while i < entry.size() && candidates.size() < 8
    inst = entry[i]
    literal = nil
    if borrowed_block_literal?(inst)
      literal = inst
    elsif wire_kind(inst) == :call_direct_i64
      args = wire_get(inst, :args)
      if args == nil || wire_sequence_size(args) == 0
        literal = factories[wire_get(inst, :name)]
    candidates[i] = literal if literal != nil
    i += 1
  return if candidates.size() == 0

  defs = {}
  uses = {}
  bi = 0
  while bi < blocks.size()
    ins = blocks[bi][:instructions]
    i = 0
    while i < ins.size()
      inst = ins[i]
      refs = loop_release_operands(inst)
      return if refs == nil || wire_kind(inst) == :setjmp
      temp = wire_get(inst, :temp)
      defs[temp] = inst if temp != nil
      j = 0
      while j < refs.size()
        ref = refs[j]
        uses[ref] = [] if uses[ref] == nil
        uses[ref].push(inst)
        j += 1
      i += 1
    bi += 1

  out = nil
  i = 0
  while i < entry.size()
    inst = entry[i]
    literal = candidates[i]
    if literal != nil && borrowed_block_local?(wire_get(inst, :temp), defs, uses)
      if out == nil
        out = []
        j = 0
        while j < i
          out.push(entry[j])
          j += 1
      ptr = next_temp(func)
      addr = next_temp(func)
      code = next_temp(func)
      # A 32-byte WClosure plus room to align the tagged address to 16.
      out.push(wire_make_alloca_array(5, ptr))
      out.push(wire_make_ptr_to_i64(addr, ptr))
      out.push(wire_make_fn_addr_i64(wire_get(literal, :fn_name), code))
      arity = wire_get(literal, :block_arity)
      args = [addr, code, arity == nil ? "0" : arity.to_s()]
      out.push(wire_make_call_direct_i64(nil, args, nil, nil, "w_closure_borrow", nil, nil, wire_get(inst, :temp)))
    elsif out != nil
      out.push(inst)
    i += 1
  blocks[0][:instructions] = out if out != nil

-> wire_borrow_blocks(mod)
  funcs = mod[:functions]
  factories = {}
  i = 0
  while i < funcs.size()
    func = funcs[i]
    literal = borrowed_block_factory(func)
    factories[func[:name]] = literal if literal != nil
    i += 1
  i = 0
  while i < funcs.size()
    func = funcs[i]
    if func[:blocks].size() > 0 && func[:incremental_core_frozen] != true
      borrow_local_blocks(func, factories)
    i += 1
