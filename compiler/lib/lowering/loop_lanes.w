# Outer-loop lanes: run W iterations of an outer loop together.
#
# A reduction such as `sum += a[i, j] * v[j]` may not be reordered, so its
# inner loop waits for one addition at a time and no backend can vectorize
# it. Different iterations of the *outer* loop do not wait for each other.
# lower_while asks loop_lanes_spec whether a loop has this shape:
#
#     while x < n
#       PREFIX        assignments to raw i64/f64 locals
#       while COND    one inner loop whose body is again only such assignments
#         BODY
#       SUFFIX        what is done with the results
#       x += 1
#
# and lower_while_lanes then lowers it as
#
#     while x < n and n - x >= W
#       kernel        PREFIX for W values of x, then the inner loop for all of
#                     them in step while every lane's COND holds
#       for each lane, in order
#         the lane's locals; the original inner loop; SUFFIX; x += 1
#     the original loop, for the rest
#
# The kernel only reads memory and only writes its own stack frame. All
# visible effects stay in SUFFIX, which runs once per iteration in source
# order, and a lane that needs more turns than its neighbours finishes them
# in the original inner loop. lane_kernel.w describes the kernel.
#
# The loop is left alone unless all of this holds:
#   - the backend is clang, or Cinder on ARM64, the build has no per-access
#     bounds checks (--release), no overflow mode (Math.promote / trap / wrap) and no
#     fast-math is active, and the code is the body of a method, not a block
#     or the top level;
#   - x is a raw i64 stepped by exactly one, once, as the last statement, and
#     n is an integer literal or a raw i64 the loop does not assign;
#   - PREFIX, COND and BODY use only raw i64/f64 locals, reads of f64[]/i64[]
#     and arithmetic that cannot raise: no calls, no branches, no integer
#     division, no stores;
#   - every local those parts read is either set earlier in the same outer
#     iteration or not assigned in the loop at all, so no iteration depends
#     on the one before it;
#   - when BODY or COND reads memory, COND bounds a counter that BODY steps
#     upward, so the inner loop ends and no lane reads what the source would
#     never have reached;
#   - SUFFIX has no call, no loop, no early exit, no integer division, and
#     works only on locals of known scalar type and on array elements;
#   - an array SUFFIX writes is not read by the kernel, and for two different
#     array variables a check at run time finds the ranges disjoint;
#   - no block in the method mentions a local or array of the loop.
# TUNGSTEN_LOOP_LANES=0 turns the transformation off.

loop_lanes_off_kinds = {block: true, lambda: true, go: true, method_def: true, fn_def: true}

-> loop_lanes_spec(ctx, node)
  mod = ctx[:mod]
  if mod[:bounds_checks] != false || ctx[:loop_lanes_off] == true || ctx[:overflow_mode] != nil
    return nil
  body = node.body
  if body == nil || body.size() < 3 || ctx[:is_block] != false || ctx[:fn_body] == nil || ctx[:func][:name] == "main"
    return nil
  inner = nil
  at = 0
  i = 0
  while i < body.size() - 1
    if !is_ast_node?(body[i])
      return nil
    if ast_kind(body[i]) == :while
      if inner != nil
        return nil
      inner = body[i]
      at = i
    i += 1
  if inner == nil || inner.body == nil || inner.body.size() == 0
    return nil
  mode = ctx[:math_mode_override] == nil ? mod[:math_mode] : ctx[:math_mode_override]
  if mode == :fast || env("TUNGSTEN_LOOP_LANES") == "0" || !lanes_backend?()
    return nil

  # while x < n … x += 1
  var_types = ctx[:var_types]
  cond = node.condition
  if !is_ast_node?(cond) || ast_kind(cond) != :binary_op || cond.op != :LT || ast_kind(cond.left) != :var
    return nil
  x = cond.left.name
  if var_types[x] != :i64 || !lanes_step_of?(body[body.size() - 1], x)
    return nil
  bound = cond.right
  if ast_kind(bound) == :var
    if var_types[bound.name] != :i64 || bound.name == x
      return nil
  elsif ast_kind(bound) != :int
    return nil

  prefix = lane_sublist(body, 0, at)
  suffix = lane_sublist(body, at + 1, body.size() - at - 1)
  # Cheap rejections first: the walks below visit the whole method.
  if !lanes_straight_line?(prefix) || !lanes_straight_line?(inner.body)
    return nil
  assigned = {}
  lanes_count_targets(prefix, assigned)
  lanes_count_targets(inner.body, assigned)
  kernel_assigned = assigned.keys()
  inner_counts = {}
  lanes_count_targets(inner.body, inner_counts)
  lanes_count_targets(suffix, assigned)
  if assigned[x] != 1 || (ast_kind(bound) == :var && assigned[bound.name] != nil)
    return nil

  local_types = {}
  st = {ok: true, types: local_types, var_types: var_types, written: {}}
  lanes_declare(prefix, st)
  lanes_declare(inner.body, st)
  lanes_check_suffix(lane_sublist(suffix, 0, suffix.size() - 1), st)
  if !st[:ok]
    return nil

  # Which locals does somebody still want after the kernel? The rest of the
  # inner loop, SUFFIX, or code outside the loop.
  in_loop = {}
  lanes_count_names([node], in_loop)
  in_method = {}
  blocked = {}
  lanes_count_names(ctx[:fn_body], in_method, blocked)
  in_suffix = {}
  lanes_count_names(suffix, in_suffix)
  read_first = {}
  lanes_read_before_set(inner, read_first)
  needed = {}
  i = 0
  while i < kernel_assigned.size()
    name = kernel_assigned[i]
    if in_suffix[name] != nil || read_first[name] == true || in_method[name] != in_loop[name]
      needed[name] = true
    i += 1
  names = in_loop.keys()
  i = 0
  while i < names.size()
    if blocked[names[i]] == true
      return nil
    i += 1

  conditions = []
  lanes_flatten_and(inner.condition, conditions)
  spec = {
    node: node,
    inner: inner.body,
    inner_loop: inner,
    conditions: conditions,
    prefix: prefix,
    suffix: suffix,
    x: x,
    bound: bound,
    assigned: assigned,
    kernel_assigned: kernel_assigned,
    inner_assigned: inner_counts.keys(),
    needed: needed
  }
  if !lanes_short_inner_loop?(inner)
    kernel = lanes_choose_kernel(spec, var_types, mode == :precise)
    if kernel != nil && lanes_memory_ok?(spec, kernel, st)
      spec[:kernel] = kernel
      spec[:written] = st[:written].keys()
      return spec
  nil

# Kernels need a backend that keeps <2 x double> in a register: clang, or
# Cinder on ARM64. Cinder on x86-64 splits a vector into scalars.
-> lanes_backend?
  env("TUNGSTEN_BACKEND") == "clang" || detect_target()[:arch] == "arm64"

# `x += 1` or `x = x + 1`.
-> lanes_step_of?(node, x)
  lanes_step_amount(node, x) == 1

# The positive literal by which a statement steps `x`, or nil.
-> lanes_step_amount(node, x)
  if !is_ast_node?(node)
    return nil
  k = ast_kind(node)
  if !(k in (:assign :compound_assign)) || ast_kind(node.target) != :var || node.target.name != x
    return nil
  v = node.value
  if k == :compound_assign
    if node.op != :PLUS
      return nil
  else
    if ast_kind(v) != :binary_op || v.op != :PLUS || ast_kind(v.left) != :var || v.left.name != x
      return nil
    v = v.right
  if !is_ast_node?(v) || ast_kind(v) != :int || v.value < 1
    return nil
  v.value

-> lanes_straight_line?(nodes)
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if !is_ast_node?(n) || !(ast_kind(n) in (:assign :compound_assign)) || ast_kind(n.target) != :var
      return false
    i += 1
  true

-> lanes_flatten_and(node, out)
  if is_ast_node?(node) && ast_kind(node) == :and
    lanes_flatten_and(node.left, out)
    lanes_flatten_and(node.right, out)
  else
    out.push(node)
  nil

# How often each local is assigned, anywhere below `nodes`.
-> lanes_count_targets(nodes, counts)
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if is_ast_node?(n)
      if ast_kind(n) in (:assign :compound_assign) && ast_kind(n.target) == :var
        name = n.target.name
        counts[name] = counts[name] == nil ? 1 : counts[name] + 1
      lanes_count_targets(ast_children_nested(n), counts)
    i += 1
  nil

# How often each local is mentioned below `nodes`. Names mentioned inside a
# block or nested definition also go into `blocked`.
-> lanes_count_names(nodes, counts, blocked = nil, in_block = false)
  i = 0
  while i < nodes.size()
    n = nodes[i]
    if is_ast_node?(n)
      k = ast_kind(n)
      if k == :var
        counts[n.name] = counts[n.name] == nil ? 1 : counts[n.name] + 1
        if in_block
          blocked[n.name] = true
      else
        lanes_count_names(ast_children_nested(n), counts, blocked, in_block || (blocked != nil && loop_lanes_off_kinds[k] == true))
    i += 1
  nil

# Locals the inner loop reads before it sets them, its condition included.
-> lanes_read_before_set(inner, out)
  reads = {}
  lanes_count_names([inner.condition], reads)
  set = {}
  names = reads.keys()
  i = 0
  while i < names.size()
    out[names[i]] = true
    i += 1
  i = 0
  while i < inner.body.size()
    n = inner.body[i]
    reads = {}
    lanes_count_names([n.value], reads)
    if ast_kind(n) == :compound_assign
      reads[n.target.name] = 1
    names = reads.keys()
    j = 0
    while j < names.size()
      if set[names[j]] != true
        out[names[j]] = true
      j += 1
    set[n.target.name] = true
    i += 1
  nil

# Record the declared types of the locals a straight-line part introduces.
-> lanes_declare(nodes, st)
  i = 0
  while i < nodes.size()
    lanes_declare_target(nodes[i], st)
    i += 1
  nil

-> lanes_declare_target(n, st)
  name = n.target.name
  hint = ast_kind(n) == :assign && n.type_hint != nil ? n.type_hint.to_s() : nil
  known = st[:var_types][name]
  if known == nil
    known = st[:types][name]
  if known == nil && hint != nil
    if lanes_scalar_type?(normalize_type_symbol(hint))
      st[:types][name] = normalize_type_symbol(hint)
  nil

-> lanes_scalar_type?(t)
  is_machine_int_type(t) || t in (:raw_int :raw_i64 :raw_u64 :f64 :f32 :bool)

-> lanes_name_scalar?(name, st)
  t = st[:var_types][name]
  if t == nil
    t = st[:types][name]
  lanes_scalar_type?(t)

# SUFFIX may do anything that touches only scalar locals and array elements
# and always runs to its end.
-> lanes_check_suffix(nodes, st)
  if nodes == nil
    return nil
  i = 0
  while i < nodes.size() && st[:ok]
    lanes_check_suffix_node(nodes[i], st)
    i += 1
  nil

-> lanes_check_suffix_node(n, st)
  if !is_ast_node?(n)
    st[:ok] = false
    return nil
  k = ast_kind(n)
  if k in (:assign :compound_assign)
    target = n.target
    if ast_kind(target) == :var
      lanes_check_scalar_expr(n.value, st)
      if k == :assign
        lanes_declare_target(n, st)
      if !lanes_name_scalar?(target.name, st)
        st[:ok] = false
      if k == :compound_assign && n.op in (:SLASH :PERCENT) && !lanes_nonzero_divisor?(n.value)
        st[:ok] = false
    elsif k == :compound_assign && ast_kind(target) == :call && target.name == "\[]"
      lanes_check_element(target, target.args, st, true)
      lanes_check_scalar_expr(n.value, st)
      if n.op in (:SLASH :PERCENT) && !lanes_nonzero_divisor?(n.value)
        st[:ok] = false
    else
      st[:ok] = false
    return nil
  if k == :if
    lanes_check_scalar_expr(n.condition, st)
    lanes_check_suffix(n.then_body, st)
    lanes_check_suffix(n.else_body, st)
    clauses = n.elsif_clauses
    if clauses != nil
      i = 0
      while i < clauses.size()
        lanes_check_scalar_expr(clauses[i][0], st)
        lanes_check_suffix(clauses[i][1], st)
        i += 1
    return nil
  if k == :call && n.name == "\[]="
    lanes_check_element(n, n.args, st, true)
    return nil
  st[:ok] = false
  nil

-> lanes_nonzero_divisor?(n)
  is_ast_node?(n) && ast_kind(n) == :int && n.value > 0

# `array[…]`, read or written, on a local typed array.
-> lanes_check_element(n, args, st, writing)
  if n.block != nil || n.receiver == nil || !is_ast_node?(n.receiver) || ast_kind(n.receiver) != :var
    st[:ok] = false
    return nil
  t = st[:var_types][n.receiver.name]
  if t == nil || (!is_typed_array_type?(t) && !is_small_array_type?(t))
    st[:ok] = false
    return nil
  # These hold boxed values, whose accesses may call the runtime.
  if t in (:typed_array_w64 :typed_array_bool)
    st[:ok] = false
    return nil
  if writing
    st[:written][n.receiver.name] = true
  i = 0
  while i < args.size()
    lanes_check_scalar_expr(args[i], st)
    i += 1
  nil

-> lanes_check_scalar_expr(n, st)
  if !st[:ok]
    return nil
  if !is_ast_node?(n)
    st[:ok] = false
    return nil
  k = ast_kind(n)
  if k == :var
    if !lanes_name_scalar?(n.name, st)
      st[:ok] = false
    return nil
  if k in (:int :float :bool)
    return nil
  if k == :binary_op
    if n.op == :POW || (n.op in (:SLASH :PERCENT) && !lanes_nonzero_divisor?(n.right) && !lanes_float_expr?(n.right, st))
      st[:ok] = false
    lanes_check_scalar_expr(n.left, st)
    lanes_check_scalar_expr(n.right, st)
    return nil
  if k in (:and :or)
    lanes_check_scalar_expr(n.left, st)
    lanes_check_scalar_expr(n.right, st)
    return nil
  if k in (:not :unary_op)
    lanes_check_scalar_expr(n.operand, st)
    return nil
  if k == :type_ascription
    lanes_check_scalar_expr(n.expression, st)
    return nil
  if k == :call
    nargs = n.args == nil ? 0 : n.args.size()
    if n.name == "\[]" && nargs == 1
      lanes_check_element(n, n.args, st, false)
      return nil
    if n.name in ("sqrt" "abs") && nargs == 0 && n.block == nil && n.receiver != nil && lanes_float_expr?(n.receiver, st)
      lanes_check_scalar_expr(n.receiver, st)
      return nil
  st[:ok] = false
  nil

# A float literal, an f64 local, or arithmetic with one: never an integer
# division.
-> lanes_float_expr?(n, st)
  if !is_ast_node?(n)
    return false
  k = ast_kind(n)
  if k == :float
    return true
  if k == :var
    t = st[:var_types][n.name]
    if t == nil
      t = st[:types][n.name]
    return t in (:f64 :f32)
  if k == :binary_op && n.op in (:PLUS :MINUS :STAR :SLASH)
    return lanes_float_expr?(n.left, st) || lanes_float_expr?(n.right, st)
  false

# A loop of a handful of turns does not pay for the call.
-> lanes_short_inner_loop?(inner)
  cond = inner.condition
  is_ast_node?(cond) && ast_kind(cond) == :binary_op && ast_kind(cond.right) == :int && cond.right.value <= 8

# Eight lanes, as long as the state fits the 32 vector registers; sixteen for
# a loop that carries a single sum and only multiplies and adds contiguous
# data, which would otherwise wait for the additions; four when eight spill.
-> lanes_choose_kernel(spec, var_types, contract)
  g = lane_kernel(spec, 8, var_types, contract)
  if g == nil || g[:vec_float_ops] == 0
    return nil
  if g[:vector_registers] > 26
    g = lane_kernel(spec, 4, var_types, contract)
    if g == nil || g[:vector_registers] > 26
      return nil
    return g
  if g[:state_vectors] <= 4 && g[:slow_ops] == 0 && g[:gathers] == 0
    wide = lane_kernel(spec, 16, var_types, contract)
    if wide != nil && wide[:vector_registers] <= 26
      return wide
  g

# The memory conditions: nothing the kernel reads is an array SUFFIX writes
# under the same name, both sides have eight-byte elements so the run-time
# range check covers them, and an inner loop that reads memory must end.
-> lanes_memory_ok?(spec, kernel, st)
  reads = kernel[:arrays].keys()
  if reads.size() == 0
    return true
  if !lanes_counted_inner_loop?(spec)
    return false
  written = st[:written].keys()
  i = 0
  while i < written.size()
    if kernel[:arrays][written[i]] == true
      return false
    t = st[:var_types][written[i]]
    if !is_small_array_type?(t) && typed_array_element_bits(t) != 64
      return false
    i += 1
  true

# Some conjunct is `j < bound` or `j <= bound`, BODY steps j up by a literal
# exactly once and does not assign what the bound mentions.
-> lanes_counted_inner_loop?(spec)
  counts = {}
  lanes_count_targets(spec[:inner], counts)
  i = 0
  while i < spec[:conditions].size()
    c = spec[:conditions][i]
    if is_ast_node?(c) && ast_kind(c) == :binary_op && c.op in (:LT :LTE) && ast_kind(c.left) == :var && counts[c.left.name] == 1
      fixed = true
      mentioned = {}
      lanes_count_names([c.right], mentioned)
      names = mentioned.keys()
      j = 0
      while j < names.size()
        if counts[names[j]] != nil
          fixed = false
        j += 1
      j = 0
      while fixed && j < spec[:inner].size()
        if lanes_step_amount(spec[:inner][j], c.left.name) != nil
          return true
        j += 1
    i += 1
  false

# -- Lowering --

-> lower_while_lanes(ctx, node, spec)
  wfn = ctx[:func]
  kernel = spec[:kernel]
  lanes = kernel[:lanes]
  head_label = next_label(wfn, "lanes.head")
  fits_label = next_label(wfn, "lanes.fits")
  group_label = next_label(wfn, "lanes.group")
  lane_label = next_label(wfn, "lanes.lane")
  rest_label = next_label(wfn, "lanes.rest")
  done_label = next_label(wfn, "lanes.done")
  frame = next_temp(wfn)
  wfn[:blocks][0][:instructions].unshift(wire_make_alloca_array(kernel[:frame_slots], frame))
  kernel_name = lanes_add_kernel(ctx, node, kernel)

  lanes_check_disjoint(ctx, spec, rest_label)
  lanes_store_inputs(ctx, spec, frame, false)
  # Locals the loop introduces live in raw slots of their declared type.
  outputs = kernel[:outputs]
  i = 0
  while i < outputs.size()
    out = outputs[i]
    if ctx[:var_types][out[:name]] == nil
      ctx[:var_types][out[:name]] = out[:t]
    ensure_var_slot(wfn, out[:name], out[:t] == :f64 ? "double" : "i64")
    i += 1
  saved_bindings = lanes_bindings_copy(ctx[:bindings])
  lane_slot = ensure_var_slot(wfn, "__lane." + lane_label, "i64")
  emit_wire_br(wfn, head_label, nil, nil)

  start_block(wfn, head_label)
  x_raw = lanes_raw_local(ctx, spec[:x], :i64)
  n_raw = ast_kind(spec[:bound]) == :int ? spec[:bound].value.to_s() : lanes_raw_local(ctx, spec[:bound].name, :i64)
  more = next_temp(wfn)
  emit_wire_icmp_i64(wfn, x_raw, "slt", n_raw, more)
  emit_wire_cond_br(wfn, more, rest_label, nil, fits_label)
  start_block(wfn, fits_label)
  left = next_temp(wfn)
  emit_wire_sub_i64(wfn, n_raw, x_raw, left)
  fits = next_temp(wfn)
  emit_wire_icmp_i64(wfn, left, "uge", lanes.to_s(), fits)
  emit_wire_cond_br(wfn, fits, rest_label, nil, group_label)

  start_block(wfn, group_label)
  lanes_store_inputs(ctx, spec, frame, true)
  ignored = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, ["ptr"], [frame], nil, nil, kernel_name, nil, nil, ignored)
  emit_wire_store_i64(wfn, lane_slot, "0")
  emit_wire_br(wfn, lane_label, nil, nil)

  start_block(wfn, lane_label)
  lane = next_temp(wfn)
  emit_wire_load_i64(wfn, lane_slot, lane)
  i = 0
  while i < outputs.size()
    lanes_load_output(ctx, frame, outputs[i], lane)
    i += 1
  saved_off = ctx[:loop_lanes_off]
  ctx[:loop_lanes_off] = true
  lower_statement(ctx, spec[:inner_loop])
  lower_program(ctx, spec[:suffix])
  lane_now = next_temp(wfn)
  emit_wire_load_i64(wfn, lane_slot, lane_now)
  lane_next = next_temp(wfn)
  emit_wire_add_i64(wfn, lane_now, "1", lane_next)
  emit_wire_store_i64(wfn, lane_slot, lane_next)
  again = next_temp(wfn)
  emit_wire_icmp_i64(wfn, lane_next, "ult", lanes.to_s(), again)
  emit_wire_cond_br(wfn, again, head_label, nil, lane_label)

  # Registers defined in the lanes do not dominate the rest.
  ctx[:bindings] = lanes_bindings_copy(saved_bindings)
  start_block(wfn, rest_label)
  lower_statement(ctx, node)
  ctx[:loop_lanes_off] = saved_off
  emit_wire_br(wfn, done_label, nil, nil)
  start_block(wfn, done_label)
  nil

-> lanes_bindings_copy(b)
  out = {}
  if b != nil
    keys = b.keys()
    i = 0
    while i < keys.size()
      out[keys[i]] = b[keys[i]]
      i += 1
  out

# The kernel becomes a function of its own, called with the frame's address.
-> lanes_add_kernel(ctx, node, kernel)
  mod = ctx[:mod]
  n = mod[:next_lane_kernel] == nil ? 0 : mod[:next_lane_kernel]
  mod[:next_lane_kernel] = n + 1
  name = "__w_lanes_" + n.to_s()
  fn = build_function(name, ["frame"], "i64", false, [])
  fn[:source_kind] = :method_def
  fn[:source_method] = ctx[:method_name]
  fn[:source_class] = ctx[:class_name]
  fn[:source_path] = ctx[:source_path]
  fn[:source_line] = node.line
  fn[:embedded_ll] = kernel[:text]
  fn[:llvm_param_types] = ["ptr"]
  mod[:functions].push(fn)
  name

-> lanes_raw_local(ctx, name, kind)
  tv = lower_expression(ctx, Tungsten:AST:Var.new(name))
  kind == :f64 ? ensure_raw_f64(ctx[:func], tv) : ensure_raw_i64(ctx[:func], tv)

# Invariant inputs go into the frame once, the outer counter for each group.
-> lanes_store_inputs(ctx, spec, frame, per_group)
  wfn = ctx[:func]
  kernel = spec[:kernel]
  i = 0
  while i < kernel[:inputs].size()
    input = kernel[:inputs][i]
    if (input[:name] == spec[:x]) == per_group
      slot = next_temp(wfn)
      emit_wire_gep_array(wfn, frame, kernel[:frame_slots], i.to_s(), slot)
      if input[:kind] == :array
        handle = ensure_i64_value(wfn, lower_expression(ctx, Tungsten:AST:Var.new(input[:name])))
        address = next_temp(wfn)
        emit_wire_ta_data_addr(wfn, address, handle)
        emit_wire_store_i64(wfn, slot, address)
      elsif input[:kind] == :f64
        emit_wire_store_double(wfn, slot, lanes_raw_local(ctx, input[:name], :f64))
      else
        emit_wire_store_i64(wfn, slot, lanes_raw_local(ctx, input[:name], :i64))
    i += 1
  nil

-> lanes_load_output(ctx, frame, out, lane)
  wfn = ctx[:func]
  index = out[:slot].to_s()
  if !out[:uniform]
    index = next_temp(wfn)
    emit_wire_add_i64(wfn, lane, out[:slot].to_s(), index)
  bits = next_temp(wfn)
  emit_wire_load_i64_at(wfn, index, frame, bits)
  var_slot = ensure_var_slot(wfn, out[:name], out[:t] == :f64 ? "double" : "i64")
  if out[:t] == :f64
    value = next_temp(wfn)
    emit_wire_bitcast_i64_f64(wfn, value, bits)
    emit_wire_store_double(wfn, var_slot, value)
  else
    emit_wire_store_i64(wfn, var_slot, bits)
  nil

# Branch to `rest_label` unless every array the kernel reads is disjoint from
# every array SUFFIX writes. A headerless stack array cannot overlap.
-> lanes_check_disjoint(ctx, spec, rest_label)
  reads = spec[:kernel][:arrays].keys()
  i = 0
  while i < spec[:written].size()
    w = spec[:written][i]
    if !is_small_array_type?(ctx[:var_types][w])
      j = 0
      while j < reads.size()
        lanes_check_disjoint_pair(ctx, lanes_array_range(ctx, reads[j]), lanes_array_range(ctx, w), rest_label)
        j += 1
    i += 1
  nil

-> lanes_array_range(ctx, name)
  wfn = ctx[:func]
  handle = ensure_i64_value(wfn, lower_expression(ctx, Tungsten:AST:Var.new(name)))
  start = next_temp(wfn)
  emit_wire_ta_data_addr(wfn, start, handle)
  size = next_temp(wfn)
  emit_wire_ta_size_raw(wfn, size, handle)
  bytes = next_temp(wfn)
  emit_wire_shl_i64(wfn, size, "3", bytes)
  stop = next_temp(wfn)
  emit_wire_add_i64(wfn, start, bytes, stop)
  [start, stop]

-> lanes_check_disjoint_pair(ctx, a, b, rest_label)
  wfn = ctx[:func]
  other_label = next_label(wfn, "lanes.other")
  ok_label = next_label(wfn, "lanes.apart")
  before = next_temp(wfn)
  emit_wire_icmp_i64(wfn, a[1], "ule", b[0], before)
  emit_wire_cond_br(wfn, before, other_label, nil, ok_label)
  start_block(wfn, other_label)
  after = next_temp(wfn)
  emit_wire_icmp_i64(wfn, b[1], "ule", a[0], after)
  emit_wire_cond_br(wfn, after, rest_label, nil, ok_label)
  start_block(wfn, ok_label)
  nil
