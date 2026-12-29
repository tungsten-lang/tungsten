# Lowering / receiver_iteration — iterators and ranges lowered as loops.
#
# Part of lower_method_call (method_call.w), which tries these families in a
# fixed order. Each returns the lowered value, or :not_lowered when the call is
# not one of its own. nil is a value here. The order matters: a guard may rely
# on an earlier one having refused.
#
# The flat namespace of the workers resolves the calls back to lower_method_call
# (see calls.w). This file deliberately has no `use` directives — see
# pass_registry.w.

# May `body` change the size of the arrays named in `names`? Conservative:
# any resizing method on any receiver, any assignment to one of the names,
# or a mention of one other than as the receiver of `[]`, `[]=`, size or
# length (an argument could reach a resizing callee, a closure could
# capture it).
-> iteration_body_may_resize?(node, names)
  if node == nil
    return false
  if !is_ast_node?(node)
    if type(node) == "Array"
      i = 0
      while i < node.size()
        if iteration_body_may_resize?(node[i], names)
          return true
        i += 1
    return false
  k = ast_kind(node)
  if k == :call
    if node.name in ("push" "pop" "shift" "unshift" "clear" "insert" "concat" "delete" "delete_at" "delete_if" "<<" "<</1" "resize" "truncate" "replace" "slice!" "compact!" "reject!" "select!" "keep_if" "uniq!" "append" "prepend")
      return true
    recv = node.receiver
    if recv != nil && is_ast_node?(recv) && ast_kind(recv) == :var && names[recv.name] == true
      if !(node.name in ("\[]" "[]" "\[]=" "[]=" "size" "length"))
        return true
      return iteration_body_may_resize?(node.args, names) || iteration_body_may_resize?(node.block, names)
  if k == :var && names[node.name] == true
    return true
  if (k == :assign || k == :compound_assign) && node.target != nil && is_ast_node?(node.target) && ast_kind(node.target) == :var && names[node.target.name] == true
    return true
  kid = kind_id_table[k]
  if kid == nil
    return true
  keys = slab_keys_table[kid]
  if keys == nil
    return true
  j = 0
  while j < keys.size()
    if iteration_body_may_resize?(ast_get(node, keys[j]), names)
      return true
    j += 1
  false

# Lower `(0...recv.size).each -> (idx) body` with idx proven in range for
# every array in `arrays` (a list of var names) when the body cannot resize
# them. Returns the lowered range-each value.
-> lower_typed_index_loop(ctx, recv_node, idx_name, body, arrays)
  names = {}
  ai = 0
  while ai < arrays.size()
    names[arrays[ai]] = true
    ai += 1
  new_block = Tungsten:AST:Block.new([idx_name], body)
  size_call = Tungsten:AST:Call.new(recv_node, "size", [], nil)
  range_node = Tungsten:AST:Range.new(Tungsten:AST:Int.new(0), size_call, true)
  range_each = Tungsten:AST:Call.new(range_node, "each", [], new_block)
  proven = ctx[:proven_indices]
  if !iteration_body_may_resize?(body, names) && !body_assigns_name?(body, idx_name)
    if proven == nil
      proven = {}
      ctx[:proven_indices] = proven
    proven[idx_name] = names
  result = lower_method_call(ctx, range_each)
  if proven != nil
    proven[idx_name] = nil
  result

-> body_assigns_name?(node, name)
  if node == nil
    return false
  if !is_ast_node?(node)
    if type(node) == "Array"
      i = 0
      while i < node.size()
        if body_assigns_name?(node[i], name)
          return true
        i += 1
    return false
  k = ast_kind(node)
  if (k == :assign || k == :compound_assign) && node.target != nil && is_ast_node?(node.target) && ast_kind(node.target) == :var && node.target.name == name
    return true
  kid = kind_id_table[k]
  if kid == nil
    return true
  keys = slab_keys_table[kid]
  if keys == nil
    return true
  j = 0
  while j < keys.size()
    if body_assigns_name?(ast_get(node, keys[j]), name)
      return true
    j += 1
  false

-> fresh_iteration_name(ctx, stem)
  stem + lowering_next_block_id(ctx, 1).to_s()

# The block's explicit parameter names, or nil when the shape is unsupported
# (implicit params, `&` params, a count other than `want`).
-> simple_block_param_names(block, want)
  if block == nil
    return nil
  bparams = block.params
  if bparams == nil || bparams.size() != want
    return nil
  out = []
  i = 0
  while i < bparams.size()
    p = bparams[i]
    pn = nil
    if is_ast_node?(p) && p.name != nil
      pn = p.name
    elsif type(p) == "String"
      pn = p
    if pn == nil || pn.starts_with?("&") || pn.starts_with?("*")
      return nil
    out.push(pn)
    i += 1
  out

-> typed_element_assign(recv_node, recv_type, name, idx_name)
  subscript_call = Tungsten:AST:Call.new(recv_node, "[]", [Tungsten:AST:Var.new(idx_name)], nil)
  elem_value_type = typed_array_element_value_type(recv_type)
  hint = elem_value_type == nil ? nil : elem_value_type.to_s()
  Tungsten:AST:Assign.new(Tungsten:AST:Var.new(name), subscript_call, hint)

# Typed-array iterators with a literal block lower to raw index loops: no
# closure, no boxing, bounds-safe by construction (see lower_typed_index_loop).
# Supported: each_with_index -> (v, i), each_index -> (i), map -> (v) (a plain
# Array result, as Enumerable#map builds), map! -> (v), reduce(init) ->
# (acc, v), and a.zip(b).each -> (x, y) over two typed arrays of equal size.
-> lower_typed_array_iterator(ctx, node, recv_node, recv_type, method_name)
  block = node.block
  blk_body = block.body
  if method_name == "each_with_index"
    pn = simple_block_param_names(block, 2)
    if pn == nil || node.args.size() != 0 || pn.include?(recv_node.name)
      return nil
    body = [typed_element_assign(recv_node, recv_type, pn[0], pn[1])]
    bi = 0
    while bi < blk_body.size()
      body.push(blk_body[bi])
      bi += 1
    own = shadow_block_params(ctx, [pn[0]])
    lower_typed_index_loop(ctx, recv_node, pn[1], body, [recv_node.name])
    restore_block_params(ctx, own)
    return lower_expression(ctx, recv_node)
  if method_name == "each_index"
    pn = simple_block_param_names(block, 1)
    if pn == nil || node.args.size() != 0 || pn.include?(recv_node.name)
      return nil
    lower_typed_index_loop(ctx, recv_node, pn[0], blk_body, [recv_node.name])
    return lower_expression(ctx, recv_node)
  # These loops use the last expression of the block, which `next` skips.
  if each_body_break?(blk_body, :next)
    return nil
  if method_name == "map!" || method_name == "map"
    pn = simple_block_param_names(block, 1)
    if pn == nil || node.args.size() != 0 || blk_body.size() == 0 || pn.include?(recv_node.name)
      return nil
    idx_name = fresh_iteration_name(ctx, "__map_idx_")
    dest_node = recv_node
    if method_name == "map"
      dest_name = fresh_iteration_name(ctx, "__map_out_")
      lower_statement(ctx, Tungsten:AST:Assign.new(Tungsten:AST:Var.new(dest_name), Tungsten:AST:Call.new(Tungsten:AST:ClassRef.new("Array"), "new", [Tungsten:AST:Call.new(recv_node, "size", [], nil)], nil), nil))
      dest_node = Tungsten:AST:Var.new(dest_name)
    body = [typed_element_assign(recv_node, recv_type, pn[0], idx_name)]
    bi = 0
    while bi < blk_body.size() - 1
      body.push(blk_body[bi])
      bi += 1
    store = Tungsten:AST:Call.new(dest_node, "[]=", [Tungsten:AST:Var.new(idx_name), blk_body[blk_body.size() - 1]], nil)
    body.push(store)
    arrays = [recv_node.name]
    if method_name == "map"
      arrays.push(dest_node.name)
    own = shadow_block_params(ctx, pn)
    lower_typed_index_loop(ctx, recv_node, idx_name, body, arrays)
    restore_block_params(ctx, own)
    return lower_expression(ctx, dest_node)
  if method_name == "reduce"
    pn = simple_block_param_names(block, 2)
    if pn == nil || node.args.size() != 1 || blk_body.size() == 0 || pn.include?(recv_node.name)
      return nil
    acc_name = fresh_iteration_name(ctx, "__reduce_acc_")
    idx_name = fresh_iteration_name(ctx, "__reduce_idx_")
    # `reduce(0 ## i64)` (or another machine type) keeps the accumulator raw
    # at that width; a bare literal keeps Enumerable#reduce's promoting sum.
    init = node.args[0]
    acc_hint = nil
    if is_ast_node?(init) && ast_kind(init) == :type_ascription && (is_machine_int_type(normalize_type_symbol(init.type_hint)) || is_machine_float_type(normalize_type_symbol(init.type_hint)))
      acc_hint = init.type_hint
    lower_statement(ctx, Tungsten:AST:Assign.new(Tungsten:AST:Var.new(acc_name), init, acc_hint))
    body = [Tungsten:AST:Assign.new(Tungsten:AST:Var.new(pn[0]), Tungsten:AST:Var.new(acc_name), acc_hint), typed_element_assign(recv_node, recv_type, pn[1], idx_name)]
    bi = 0
    while bi < blk_body.size() - 1
      body.push(blk_body[bi])
      bi += 1
    body.push(Tungsten:AST:Assign.new(Tungsten:AST:Var.new(acc_name), blk_body[blk_body.size() - 1], acc_hint))
    own = shadow_block_params(ctx, pn)
    lower_typed_index_loop(ctx, recv_node, idx_name, body, [recv_node.name])
    restore_block_params(ctx, own)
    return lower_expression(ctx, Tungsten:AST:Var.new(acc_name))
  nil

# Inlined iteration: counting to an integer, typed arrays, zip, and ranges with a body that needs
# no closure. The caller has already turned a `$field` receiver of `each` into a :view_field.
-> lower_iterator_call(ctx, node, recv_node, recv_type)
  wfn = ctx[:func]
  method_name = node.name
  if recv_node != nil && method_name == "each" && node.block != nil
    if ast_kind(recv_node) in (:int :view_field) || is_integer_like_type(recv_type)
      range_node = Tungsten:AST:Range.new(Tungsten:AST:Int.new(0), recv_node, true)
      range_each = Tungsten:AST:Call.new(range_node, "each", [], node.block)
      return lower_method_call(ctx, range_each)

    # typed-array.each (with explicit single block param) →
    # range with-loop over indices, with `param = recv[i]` synthesized
    # as the first body statement. Existing range.each path lowers as
    # a with-loop (no closure allocation, body inlined). Inside the
    # loop, `recv[i]` lowers to typed_array_get_inline (raw int) so
    # nothing is boxed in the inner loop. Eliminates the per-element
    # w_closure_call_1 function-call overhead.
    #
    # Only fires when:
    #   - receiver is a simple :var or `self` (avoids re-evaluating
    #     expressions with side effects like `make_arr().each(...)`)
    #   - block has exactly one explicit parameter (positional-ref
    #     blocks need different rewriting and aren't covered yet)
    if ast_kind(recv_node) in (:var :self_ref) && is_array_type?(recv_type) && call_has_ast_block?(node) && !block_spawns_escaping_closure?(ctx, node.block)
      block = node.block
      bparams = block.params
      # Implicit-free-var shape (`arr.each -> << v`) parses as block with
      # empty params and a body that references `v` as a free var.
      # Mirror the range.each path: collect free vars and use the first
      # as the iteration param name.
      if bparams == nil || bparams.size() == 0
        bparams = lower_block_free_vars(block, ctx)
      if bparams != nil && bparams.size() == 1
        param = bparams[0]
        param_name = nil
        if is_ast_node?(param) && param.name != nil
          param_name = param.name
        elsif type(param) == "String"
          param_name = param
        if param_name != nil && !param_name.starts_with?("&") && param_name != recv_node.name
          # Allocate a unique iteration index variable
          idx_id = lowering_next_block_id(ctx, 1)
          idx_name = "__each_idx_" + idx_id.to_s()
          # v = recv[idx_name]
          subscript_call = Tungsten:AST:Call.new(recv_node, "[]", [Tungsten:AST:Var.new(idx_name)], nil)
          elem_value_type = typed_array_element_value_type(recv_type)
          type_hint_val = nil
          if elem_value_type != nil
            type_hint_val = elem_value_type.to_s()
          v_assign = Tungsten:AST:Assign.new(Tungsten:AST:Var.new(param_name), subscript_call, type_hint_val)
          new_body = [v_assign]
          blk_body = block.body
          n_blk_body = blk_body.size()
          bi = 0
          while bi < n_blk_body
            new_body.push(blk_body[bi])
            bi += 1
          own = shadow_block_params(ctx, [param_name])
          # Use a bare string for the param (not a :param hash) — matches
          # the AST shape the parser produces for explicit block params,
          # which is what range.each / lower_with expect at params[0].
          # (0...recv.size).each -> (idx) ..., the subscript proven in range
          lower_typed_index_loop(ctx, recv_node, idx_name, new_body, [recv_node.name])
          restore_block_params(ctx, own)
          return typed_value(:i64, w_nil.to_s())

  if recv_node != nil && ast_kind(recv_node) == :var && method_name in ("each_with_index" "each_index" "map" "map!" "reduce") && call_has_ast_block?(node) && !block_spawns_escaping_closure?(ctx, node.block)
    it_type = receiver_static_type(ctx, recv_node)
    if is_typed_array_type?(it_type)
      lowered = lower_typed_array_iterator(ctx, node, recv_node, it_type, method_name)
      if lowered != nil
        return lowered

  # `a.zip(b).each -> (x, y)` over typed arrays of equal size: an index loop
  # reading both, no pair arrays. Unequal sizes keep the generic zip.
  if recv_node != nil && method_name == "each" && ctx[:in_generic_zip] != true && call_has_ast_block?(node) && ast_kind(recv_node) == :call && recv_node.name == "zip" && recv_node.receiver != nil && recv_node.args != nil && recv_node.args.size() == 1 && recv_node.block == nil && !block_spawns_escaping_closure?(ctx, node.block)
    za = recv_node.receiver
    zb = recv_node.args[0]
    zpn = simple_block_param_names(node.block, 2)
    if zpn != nil && is_ast_node?(za) && is_ast_node?(zb) && ast_kind(za) == :var && ast_kind(zb) == :var && za.name != zb.name && !zpn.include?(za.name) && !zpn.include?(zb.name)
      za_t = receiver_static_type(ctx, za)
      zb_t = receiver_static_type(ctx, zb)
      if is_typed_array_type?(za_t) && is_typed_array_type?(zb_t)
        zidx = fresh_iteration_name(ctx, "__zip_idx_")
        zbody = [typed_element_assign(za, za_t, zpn[0], zidx), typed_element_assign(zb, zb_t, zpn[1], zidx)]
        zbi = 0
        while zbi < node.block.body.size()
          zbody.push(node.block.body[zbi])
          zbi += 1
        loop_call = Tungsten:AST:Call.new(Tungsten:AST:Range.new(Tungsten:AST:Int.new(0), Tungsten:AST:Call.new(za, "size", [], nil), true), "each", [], Tungsten:AST:Block.new([zidx], zbody))
        same = Tungsten:AST:BinaryOp.new(Tungsten:AST:Call.new(za, "size", [], nil), :EQ, Tungsten:AST:Call.new(zb, "size", [], nil))
        generic = Tungsten:AST:Call.new(recv_node, "each", [], node.block)
        materialize_bindings(ctx)
        zthen = next_label(wfn, "zip.same")
        zelse = next_label(wfn, "zip.generic")
        zend = next_label(wfn, "zip.end")
        zc = lower_expression(ctx, same)
        if zc[:type] == :i1
          zcb = zc[:value]
        else
          zcb = next_temp(wfn)
          emit_wire_truthy_inline(wfn, zcb, ensure_i64_value(wfn, zc))
        emit_wire_cond_br(wfn, zcb, zelse, nil, zthen)
        start_block(wfn, zthen)
        zproven = ctx[:proven_indices]
        znames = {}
        znames[za.name] = true
        znames[zb.name] = true
        if !iteration_body_may_resize?(zbody, znames)
          if zproven == nil
            zproven = {}
            ctx[:proven_indices] = zproven
          zproven[zidx] = znames
        own = shadow_block_params(ctx, zpn)
        lower_method_call(ctx, loop_call)
        restore_block_params(ctx, own)
        if zproven != nil
          zproven[zidx] = nil
        materialize_bindings(ctx)
        emit_wire_br(wfn, zend, nil, nil)
        start_block(wfn, zelse)
        ctx[:in_generic_zip] = true
        lower_method_call(ctx, generic)
        ctx[:in_generic_zip] = nil
        materialize_bindings(ctx)
        emit_wire_br(wfn, zend, nil, nil)
        start_block(wfn, zend)
        return typed_value(:i64, w_nil.to_s())

  # Range.each with block → lower as with-loop (scope-stack, no closure allocation).
  # Skipped when the body creates an escaping closure (go / bare lambda /
  # Thread.new): the with-loop collapses the per-iteration param into one
  # enclosing-frame slot, so every closure would alias the last value.
  if recv_node != nil && ast_kind(recv_node) == :range && method_name == "each" && node.block != nil && !block_spawns_escaping_closure?(ctx, node.block)
    block = node.block
    params = block.params
    if params == nil || params.size() == 0
      params = lower_block_free_vars(block, ctx)
    param_name = "_"
    if params.size() > 0
      param_name = params[0]
    with_node = Tungsten:AST:With.new([[Tungsten:AST:Var.new(param_name), recv_node]], block.body)
    lower_with(ctx, with_node, false, true)
    # `.each` is a statement in Ruby — it doesn't produce a meaningful value.
    # But the method-body lowering treats any :call as value-producing and
    # passes the result into ensure_i64_value. Return a nil WValue so that
    # boundary doesn't receive nil (which crashes ensure_i64_value).
    return typed_value(:i64, w_nil.to_s())

  :not_lowered

# Ranges as receiver or index: each, views, step, to_a.
-> lower_range_call(ctx, node, recv_node)
  wfn = ctx[:func]
  method_name = node.name
  # range.each(block) → inline for-loop (no array allocation).
  # Skipped when the body creates an escaping closure (go / bare lambda /
  # Thread.new): inlining would collapse the per-iteration param into one
  # shared slot and every closure would alias the last value. The generic
  # dispatch below keeps a fresh block frame per iteration instead.
  if recv_node != nil && ast_kind(recv_node) == :range && method_name == "each" && node.block != nil && !block_spawns_escaping_closure?(ctx, node.block)
    range_node = recv_node
    block = node.block

    # Lower bounds
    from_tv = lower_expression(ctx, range_node.from)
    from_reg = ensure_i64_value(wfn, from_tv)
    to_tv = lower_expression(ctx, range_node.to)
    to_reg = ensure_i64_value(wfn, to_tv)

    # nanunbox_int_emit is raw bit extraction with no type check — correct
    # only when the bound is genuinely an inline-boxed int. A bound that's
    # statically known non-int (e.g. a Decimal literal like `1e10`, common
    # scientific-notation shorthand for a big integer) would otherwise
    # silently reinterpret its sig/scale bits as a small garbage int
    # (`(1..1e10)` iterating ~130 times instead of ten billion). Route
    # those through w_range_bound_i64 (real type check + coercion,
    # catchable TypeError on a non-whole bound) instead; leave the fast
    # nanunbox path untouched for the common case (known int, or a
    # non-statically-typed expression that's an int at runtime).
    from_static_type = infer_type(range_node.from, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    to_static_type = infer_type(range_node.to, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    if from_static_type != nil && !is_integer_like_type(from_static_type)
      from_raw = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [from_reg], nil, nil, "w_range_bound_i64", nil, nil, from_raw)
    else
      from_raw = nanunbox_int_emit(wfn, from_reg)
    if to_static_type != nil && !is_integer_like_type(to_static_type)
      to_raw = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [to_reg], nil, nil, "w_range_bound_i64", nil, nil, to_raw)
    else
      to_raw = nanunbox_int_emit(wfn, to_reg)

    # Materialize bindings before the loop (for capture correctness)
    materialize_bindings(ctx)

    pre_label = next_label(wfn, "each.pre")
    header_label = next_label(wfn, "each.hdr")
    body_label = next_label(wfn, "each.body")
    exit_label = next_label(wfn, "each.exit")

    emit_wire_br(wfn, pre_label, nil, nil)
    start_block(wfn, pre_label)
    emit_wire_br(wfn, header_label, nil, nil)

    start_block(wfn, header_label)
    phi_reg = next_temp(wfn)
    inc_reg = next_temp(wfn)
    emit_wire_phi_i64(wfn, pre_label, from_raw, body_label, inc_reg, phi_reg)

    cmp_op = "sle"
    if range_node.exclusive == true
      cmp_op = "slt"
    cmp_reg = next_temp(wfn)
    emit_wire_icmp_i64(wfn, phi_reg, cmp_op, to_raw, cmp_reg)
    emit_wire_cond_br(wfn, cmp_reg, exit_label, nil, body_label)

    # Body: box counter, bind block param, execute body inline
    start_block(wfn, body_label)
    boxed_i = next_temp(wfn)
    emit_wire_nanbox_int(wfn, phi_reg, boxed_i, boxed_i + ".m")

    # Bind the iteration variable (named param or first free var)
    block_params = block.params
    if block_params.size() == 0
      block_params = lower_block_free_vars(block, ctx)
    range_param_name = nil
    range_var_types = ctx[:var_types]
    range_absent_type = :__range_each_absent_type
    range_saved_param_type = range_absent_type
    range_outer_unboxed = ctx[:unboxed_vars]
    if block_params.size() > 0
      range_param_name = block_params[0]
      if range_var_types.has_key?(range_param_name)
        range_saved_param_type = range_var_types[range_param_name]
      if range_outer_unboxed != nil && range_outer_unboxed[range_param_name] != nil
        range_unboxed = {}
        rkeys = range_outer_unboxed.keys()
        ri = 0
        while ri < rkeys.size()
          if rkeys[ri] != range_param_name
            range_unboxed[rkeys[ri]] = range_outer_unboxed[rkeys[ri]]
          ri += 1
        ctx[:unboxed_vars] = range_unboxed
      ptr = ensure_var_slot(wfn, range_param_name)
      emit_wire_store_i64(wfn, ptr, boxed_i)
      ctx[:bindings][range_param_name] = nil
      ctx[:var_types][range_param_name] = :int

    # Lower block body inline
    blk_body = block.body
    if blk_body != nil
      n_blk_body = blk_body.size()
      bi = 0
      while bi < n_blk_body
        if block_terminated(wfn)
          break
        lower_statement(ctx, blk_body[bi])
        bi += 1

    if !block_terminated(wfn)
      # Find the actual back-edge label: if any instruction in the body created
      # inline blocks (checked arithmetic → ovf.merge.N), the phi must reference
      # the last merge block, not the original body label.
      back_label = body_label
      body_blk = current_block(wfn)
      body_instrs = body_blk[:instructions]
      n_body_instrs = body_instrs.size()
      bi2 = 0
      while bi2 < n_body_instrs
        inst2 = body_instrs[bi2]
        if wire_kind(inst2) in (:add_i48_checked :sub_i48_checked :mul_i48_checked)
          back_label = "ovf.merge." + inst2[:block_id].to_s()
        bi2 += 1

      emit_wire_add_i64(wfn, phi_reg, "1", inc_reg)
      emit_wire_br(wfn, header_label, nil, nil)

      # Patch the phi's back-edge label
      hdr_block = nil
      wfn_blocks = wfn[:blocks]
      n_wfn_blocks = wfn_blocks.size()
      bi = 0
      while bi < n_wfn_blocks
        cand_blk = wfn_blocks[bi]
        if cand_blk[:label] == header_label
          hdr_block = cand_blk
          break
        bi += 1
      if hdr_block != nil
        hdr_instrs = hdr_block[:instructions]
        n_hdr_instrs = hdr_instrs.size()
        pi = 0
        while pi < n_hdr_instrs
          inst = hdr_instrs[pi]
          if wire_kind(inst) == :phi_i64 && wire_get(inst, :b_label) == body_label
            wire_set(inst, :b_label, back_label)
          pi += 1

    start_block(wfn, exit_label)
    if range_param_name != nil
      if range_saved_param_type == range_absent_type
        range_var_types.delete(range_param_name)
      else
        range_var_types[range_param_name] = range_saved_param_type
    ctx[:unboxed_vars] = range_outer_unboxed
    return typed_value(:i64, w_nil.to_s())

  # `arr[r]` with a range in `r`. The index can turn out to be a number, and
  # the receiver a hash, so this is the call for a receiver of unknown type.
  if method_name == "\[]" && node.args.size() == 1 && ast_kind(node.args[0]) == :type_ascription && range_index?(node.args[0])
    call = Tungsten:AST:Call.new(recv_node, "\[]", [node.args[0].expression], nil)
    call.loc = node.loc
    return lower_dynamic_method_call(ctx, call, recv_node, nil)

  # arr[from..to] or arr[from...to] → zero-copy view via
  # w_array_view_range. Formerly a copy through w_array_copy_range;
  # now view semantics by default (Rust-style explicit
  # aliasing — mutations to the slice affect the parent). Callers that
  # want the legacy copy can explicitly call `arr.copy(from, len)`.
  if method_name == "\[]" && node.args.size() == 1 && ast_kind(node.args[0]) == :range
    receiver_val = lower_expression(ctx, recv_node)
    receiver_reg = ensure_i64_value(wfn, receiver_val)
    range_node = node.args[0]
    from_val = lower_expression(ctx, range_node.from)
    from_reg = ensure_i64_value(wfn, from_val)
    # Right-unbounded range (`arr[n..]`): range.to is nil. Pass w_nil as the
    # sentinel so w_array_view_range slices through the end — lowering nil would
    # yield 0, giving `arr[n..0]` (empty, or a 1-element slice for n==0).
    to_reg = w_nil.to_s()
    if range_node.to != nil
      to_val = lower_expression(ctx, range_node.to)
      to_reg = ensure_i64_value(wfn, to_val)
    excl_reg = w_false.to_s()
    if range_node.exclusive in (true 2)
      excl_reg = w_true.to_s()
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [receiver_reg, from_reg, to_reg, excl_reg], nil, nil, "w_array_view_range", nil, nil, temp)
    return typed_value(:i64, temp)

  # Range#step(n): same desugar as `range / n` (lower_range_step in ops.w) —
  # exposed as a method too since `range / n` needs a space before the `/`
  # to avoid lexing as the `/name` pipeline-map operator.
  if method_name == "step" && node.args != nil && node.args.size() == 1 && recv_node != nil && ast_kind(recv_node) == :range
    return lower_range_step(ctx, recv_node, node.args[0], node.block)

  # Range#to_a optimization: (0..255).to_a → pre-sized array
  if method_name == "to_a" && node.args.size() == 0 && recv_node != nil && ast_kind(recv_node) == :range
    from_node = recv_node.from
    to_node = recv_node.to
    if from_node != nil && ast_kind(from_node) == :int && to_node != nil && ast_kind(to_node) == :int
      from_v = from_node.value
      to_v = to_node.value
      size = to_v - from_v
      if recv_node.exclusive != true
        size = size + 1
      # Emit: create array, push each value in a loop
      arr_temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [], nil, nil, "w_array_new_empty", nil, nil, arr_temp)
      # Use a compile-time unrolled fill if small enough, otherwise emit a loop
      if size <= 256
        i = 0
        while i < size
          val_temp = next_temp(wfn)
          emit_wire_nanbox_int(wfn, (from_v + i).to_s(), val_temp, next_temp(wfn))
          push_temp = next_temp(wfn)
          emit_wire_call_direct_i64(wfn, nil, [arr_temp, val_temp], nil, nil, "w_array_push", nil, nil, push_temp)
          i += 1
        return typed_value(:i64, arr_temp)

  :not_lowered
