INTERPRETER_I64_MIN = -9223372036854775808
INTERPRETER_I64_MAX = 9223372036854775807

+ Interpreter

  # -- Assignment --

  -> eval_assign(node, env)
    value = evaluate(ast_get(node, :value), env)
    value = apply_type_hint(value, ast_get(node, :type_hint))
    target = ast_get(node, :target)

    if ast_kind(target) == :var
      name = ast_get(target, :name)
      hint = ast_get(node, :type_hint)
      if hint != nil
        env.set_hint(name, hint)
      elsif @machine_hints_seen
        # `x = v` into a `## i64` slot stores INTO that slot (compiled: a
        # sticky machine type), so the value takes the recorded width.
        slot_mt = machine_hint_type(env.slot_hint(name))
        if slot_mt != nil
          value = coerce_machine_int(value, slot_mt)
      env.set(name, value)
      return value
    assign_target_value(target, value, env)

  # Store `value` into an assignment target (everything an Assign or a
  # multiple assignment can write: locals, globals, ivars, cvars, view
  # fields, setters and `[]=`).
  -> assign_target_value(target, value, env)
    if ast_kind(target) == :var
      name = ast_get(target, :name)
      if @machine_hints_seen
        slot_mt = machine_hint_type(env.slot_hint(name))
        if slot_mt != nil
          value = coerce_machine_int(value, slot_mt)
      env.set(name, value)
      return value

    if ast_kind(target) == :gvar
      # A matching `$field` inside a runtime-backed class method is a native
      # data-view store, just as compiled lowering writes the declared field
      # at its static offset. Keep the tree-walker bridge deliberately narrow.
      name = ast_get(target, :name)
      current_method = @method_stack.last()
      if name.starts_with?("$") && current_method != nil && current_method[:w_class] != nil
        field = name.slice(1, name.size() - 1)
        s_obj = current_self()
        if type(s_obj) == "Hash" && s_obj[:rt] == :object && s_obj[:raw_ptr] != nil && interp_raw_view_info(s_obj[:w_class], field) != nil
          return interp_raw_view_write_field(s_obj[:w_class], s_obj[:raw_ptr], field, value)
        if native_data_field_declared?(current_method[:w_class], field)
          if native_data_field_writable?(current_method[:w_class], field)
            return ccall("w_native_data_field_set", s_obj, field, value)
          raise "native data field '[field]' is not writable in the interpreter"
      @globals[ast_get(target, :name)] = value
      return value

    if ast_kind(target) == :ivar
      obj = current_self()
      if obj == nil || type(obj) != "Hash" || !obj.has_key?(:rt) || obj[:rt] != :object
        raise "Instance variable assignment outside of object context"
      obj[:ivars][ast_get(target, :name)] = value
      return value

    if ast_kind(target) == :cvar
      set_cvar(ast_get(target, :name), value)
      return value

    if ast_kind(target) == :view_field_var
      return eval_view_field_var_set(target, value, env)

    if ast_kind(target) == :call
      eval_call_assign(target, value, env)
      return value

    raise "Invalid assignment target"

  # Multiple assignment: `a, b = b, a`, `a, b = f()`, `(a, b), c = v`,
  # `a, *rest = v`. The whole right side is evaluated before any target is
  # written; the value of the expression is the right side.
  -> eval_multi_assign(node, env)
    value = evaluate(ast_get(node, :value), env)
    destructure_into(node, value, env)
    value

  # Bind a value across a target list: an Array spreads over the targets
  # (missing values are nil), anything else is a one-element list. The
  # `:splat_index` target takes an Array of what the others leave; a nested
  # target list destructures its value again.
  -> destructure_into(pattern, value, env)
    targets = ast_get(pattern, :targets)
    items = type(value) == "Array" ? value : [value]
    n = targets.size()
    splat = ast_get(pattern, :splat_index)
    if splat == nil
      i = 0
      while i < n
        bind_destructure_target(targets[i], i < items.size() ? items[i] : nil, env)
        i += 1
      return nil
    after = n - splat - 1
    rest_end = items.size() - after
    if rest_end < splat
      rest_end = splat
    i = 0
    while i < splat
      bind_destructure_target(targets[i], i < items.size() ? items[i] : nil, env)
      i += 1
    rest = []
    k = splat
    while k < rest_end
      rest.push(items[k])
      k += 1
    bind_destructure_target(targets[splat], rest, env)
    j = 0
    while j < after
      idx = rest_end + j
      bind_destructure_target(targets[splat + 1 + j], idx < items.size() ? items[idx] : nil, env)
      j += 1
    nil

  -> bind_destructure_target(target, value, env)
    if ast_kind(target) == :multi_assign
      destructure_into(target, value, env)
    else
      assign_target_value(target, value, env)

  -> eval_call_assign(call_node, value, env)
    recv_node = ast_get(call_node, :receiver)
    # `$limbs[i] = v` / `result$limbs[i] = v` — indexed native array element
    # stores on a BigInt's u64[] tail (walker mirror of the compiled strided
    # store). Intercept before receiver evaluation: the `$limbs` gvar itself
    # has no interpreter value.
    if ast_get(call_node, :name) == "\[]=" && ast_kind(recv_node) == :gvar && ast_get(recv_node, :name).starts_with?("$")
      current_method = @method_stack.last()
      if current_method != nil && current_method[:w_class] != nil
        gfield = ast_get(recv_node, :name).slice(1, ast_get(recv_node, :name).size() - 1)
        s_obj = current_self()
        if type(s_obj) == "Hash" && s_obj[:rt] == :object && s_obj[:raw_ptr] != nil && interp_raw_view_elem_spec(s_obj[:w_class], gfield) != nil
          idx = evaluate(ast_get(call_node, :args)[0], env)
          rhs = evaluate(ast_get(call_node, :args)[1], env)
          return interp_raw_view_write_elem(s_obj[:w_class], s_obj[:raw_ptr], gfield, idx, rhs)
        if gfield == "limbs"
          idx = evaluate(ast_get(call_node, :args)[0], env)
          rhs = evaluate(ast_get(call_node, :args)[1], env)
          return ccall("w_native_data_elem_set", s_obj, "limbs", idx, rhs)
    if ast_get(call_node, :name) == "\[]=" && ast_kind(recv_node) == :view_field_var
      explicit_recv = evaluate(ast_get(recv_node, :receiver), env)
      vfield = ast_get(recv_node, :field)
      if type(explicit_recv) == "Hash" && explicit_recv[:rt] == :object && explicit_recv[:raw_ptr] != nil && interp_raw_view_elem_spec(explicit_recv[:w_class], vfield) != nil
        idx = evaluate(ast_get(call_node, :args)[0], env)
        rhs = evaluate(ast_get(call_node, :args)[1], env)
        return interp_raw_view_write_elem(explicit_recv[:w_class], explicit_recv[:raw_ptr], vfield, idx, rhs)
      if vfield == "limbs"
        idx = evaluate(ast_get(call_node, :args)[0], env)
        rhs = evaluate(ast_get(call_node, :args)[1], env)
        return ccall("w_native_data_elem_set", explicit_recv, "limbs", idx, rhs)
    recv = evaluate(recv_node, env)
    if ast_get(call_node, :name) == "\[]="
      index_val = evaluate(ast_get(call_node, :args)[0], env)
      rhs = evaluate(ast_get(call_node, :args)[1], env)
      recv[index_val] = rhs
    elsif ast_get(call_node, :name) == "\[]"
      # `h[k] ||= v` — the or-assign desugar targets the subscript READ
      # node; write through "[]=" with the index preserved (the compiled
      # engine's lower_assign_expr does the same).
      index_val = evaluate(ast_get(call_node, :args)[0], env)
      recv[index_val] = value
    else
      dispatch_method(recv, ast_get(call_node, :name) + "=", [value], nil, env)

  -> eval_compound_assign(node, env)
    target = ast_get(node, :target)
    op = ast_get(node, :op)
    new_val = evaluate(ast_get(node, :value), env)
    @at_node = node

    if ast_kind(target) == :var
      old = env.get(ast_get(target, :name))
      result = apply_binary_op(op, old, new_val)
      result = maybe_wrap_int_arith(op, result, old, new_val, target, ast_get(node, :value), env)
      # The result goes into the variable's own slot, as with `x = v`.
      if @machine_hints_seen && @overflow_mode != :promote && @overflow_mode != :trap
        slot_mt = machine_hint_type(env.slot_hint(ast_get(target, :name)))
        if slot_mt != nil
          result = coerce_machine_int(result, slot_mt)
      env.set(ast_get(target, :name), result)
      return result

    if ast_kind(target) == :gvar
      name = ast_get(target, :name)
      current_method = @method_stack.last()
      if name.starts_with?("$") && current_method != nil && current_method[:w_class] != nil
        field = name.slice(1, name.size() - 1)
        s_obj = current_self()
        if type(s_obj) == "Hash" && s_obj[:rt] == :object && s_obj[:raw_ptr] != nil && interp_raw_view_info(s_obj[:w_class], field) != nil
          old = interp_raw_view_read_field(s_obj[:w_class], s_obj[:raw_ptr], field)
          result = apply_binary_op(op, old, new_val)
          return interp_raw_view_write_field(s_obj[:w_class], s_obj[:raw_ptr], field, result)
      old = @globals[name]
      if old == nil
        old = 0
      result = apply_binary_op(op, old, new_val)
      # Globals and ivars are boxed slots: only an enclosing Math.* block
      # changes their arithmetic.
      if @overflow_mode != nil
        result = maybe_wrap_int_arith(op, result, old, new_val, nil, nil, env)
      @globals[name] = result
      return result

    if ast_kind(target) == :ivar
      obj = current_self()
      old = obj[:ivars][ast_get(target, :name)]
      if old == nil
        old = 0
      result = apply_binary_op(op, old, new_val)
      if @overflow_mode != nil
        result = maybe_wrap_int_arith(op, result, old, new_val, nil, nil, env)
      obj[:ivars][ast_get(target, :name)] = result
      return result

    if ast_kind(target) == :view_field_var
      old = eval_view_field_var(target, env)
      result = apply_binary_op(op, old, new_val)
      return eval_view_field_var_set(target, result, env)

    # `h[k] += v` / `a[i] -= v` — the parser hands the target over as an
    # index-read call (name "[]", one index arg). Read through the same
    # dispatch the standalone `h[k]` expression uses, apply the operator,
    # and write back through "[]=". No missing-key default: the compiled
    # engine lets `nil + v` raise, so the tree walker must too.
    if ast_kind(target) == :call && ast_get(target, :name) == "\[]"
      recv = evaluate(ast_get(target, :receiver), env)
      idx = evaluate(ast_get(target, :args)[0], env)
      @at_node = node
      old = dispatch_method(recv, "\[]", [idx], nil, env)
      @at_node = node
      result = apply_binary_op(op, old, new_val)
      dispatch_method(recv, "\[]=", [idx, result], nil, env)
      return result

    # `obj.attr += v` — a no-arg getter call with a receiver. Read through
    # the getter, apply the operator, write back through the `attr=` setter,
    # matching the compiled engine (which already lowered this form).
    if ast_kind(target) == :call && ast_get(target, :receiver) != nil
      target_args = ast_get(target, :args)
      if target_args == nil || target_args.size == 0
        recv = evaluate(ast_get(target, :receiver), env)
        @at_node = node
        old = dispatch_method(recv, ast_get(target, :name), [], nil, env)
        @at_node = node
        result = apply_binary_op(op, old, new_val)
        dispatch_method(recv, ast_get(target, :name) + "=", [result], nil, env)
        return result

    raise "Invalid compound assignment target"

  # -- Binary operations --

  # Conversion-pipe target for `| lb` / `| lb(2)` / `| J` / `| "metric cup"`:
  # a known-unit spelling that isn't shadowed by a local. Bare compound
  # spellings arrive as expression shapes and are rebuilt by
  # interp_pipe_unit_spelling: `km/h` is a `/`-map, `J·s` a DOT_PRODUCT,
  # `W/m²` a POW over a map, and a mixed-case name like `eV` or `mmHg` is a
  # juxtaposition call `e(V)`. The rebuilt spelling must name a registry unit
  # or the pipe evaluates as ordinary bitwise-or. Mirrors lowering/ops.w
  # pipe_unit_target.
  -> interp_pipe_unit_target(node, env)
    r = ast_get(node, :right)
    if !is_ast_node?(r)
      return nil
    uname = nil
    udigits = 0 - 1
    quoted = false
    k = ast_kind(r)
    if k == :string
      uname = ast_get(r, :value)
      quoted = true
    elsif k == :var || k == :class_ref
      uname = ast_get(r, :name)
    elsif k == :call && ast_get(r, :receiver) == nil
      cargs = ast_get(r, :args)
      if cargs != nil && cargs.size() == 1 && is_ast_node?(cargs[0]) && ast_kind(cargs[0]) == :int
        uname = ast_get(r, :name)
        udigits = ast_get(cargs[0], :value)
    if uname == nil && k == :call && ast_get(r, :receiver) == nil
      # `eV` / `mmHg` / `eV(3)`: mixed-case juxtaposition, digits riding the
      # innermost call.
      jt = interp_pipe_juxta_target(r)
      if jt != nil
        uname = jt[:name]
        udigits = jt[:digits]
    if uname == nil && k == :map
      # `km/h(2)`: a compound rate with rounding digits — the map's func call
      # carries the one-int-arg form.
      src = ast_get(r, :source)
      fnode = ast_get(r, :func)
      if is_ast_node?(src) && is_ast_node?(fnode) && ast_kind(fnode) == :call && ast_get(fnode, :receiver) == nil
        fargs = ast_get(fnode, :args)
        if fargs != nil && fargs.size() == 1 && is_ast_node?(fargs[0]) && ast_kind(fargs[0]) == :int
          l = interp_pipe_unit_spelling(src, env)
          fname = ast_get(fnode, :name)
          if l != nil && fname != nil
            fname = "" + fname.to_s()
            if !env.defined?(fname) && !@env.defined?(fname)
              uname = l + "/" + fname
              udigits = ast_get(fargs[0], :value)
    if uname == nil
      uname = interp_pipe_unit_spelling(r, env)
    if uname == nil
      return nil
    # Normalize the AST spelling to a String for the shared registry lookup.
    uname = "" + uname.to_s()
    if !known_unit_name?(uname)
      return nil
    if !quoted && (env.defined?(uname) || @env.defined?(uname))
      return nil
    {name: uname, digits: udigits}

  # Rebuild a bare unit spelling from the expression shape a compound or
  # mixed-case conversion target parses to. Leaves that name real locals stay
  # expressions; the caller validates the joined spelling against the unit
  # registry. Mirrors lowering/ops.w pipe_unit_spelling.
  -> interp_pipe_unit_spelling(r, env)
    if !is_ast_node?(r)
      return nil
    k = ast_kind(r)
    if k == :var || k == :class_ref
      nm = ast_get(r, :name)
      if nm == nil
        return nil
      nm = "" + nm.to_s()
      if env.defined?(nm) || @env.defined?(nm)
        return nil
      return nm
    if k == :binary_op
      bop = ccall("w_switch_canonical", ast_get(r, :op))
      if bop == :SLASH || bop == :DOT_PRODUCT
        lsp = interp_pipe_unit_spelling(ast_get(r, :left), env)
        if lsp == nil
          return nil
        rsp = interp_pipe_unit_spelling(ast_get(r, :right), env)
        if rsp == nil
          return nil
        if bop == :SLASH
          return lsp + "/" + rsp
        return lsp + "·" + rsp
      if bop == :POW
        ex = ast_get(r, :right)
        if is_ast_node?(ex) && ast_kind(ex) == :int
          lsp = interp_pipe_unit_spelling(ast_get(r, :left), env)
          if lsp == nil
            return nil
          sup = unit_superscript_for_power(ast_get(ex, :value))
          if sup == nil
            return nil
          return lsp + sup
      return nil
    if k == :map
      src = ast_get(r, :source)
      fnode = ast_get(r, :func)
      if !is_ast_node?(src) || !is_ast_node?(fnode)
        return nil
      fname = nil
      fk = ast_kind(fnode)
      if fk == :call && ast_get(fnode, :receiver) == nil
        fargs = ast_get(fnode, :args)
        if fargs == nil || fargs.size() == 0
          fname = ast_get(fnode, :name)
      elsif fk == :var || fk == :class_ref
        fname = ast_get(fnode, :name)
      if fname == nil
        return nil
      fname = "" + fname.to_s()
      if env.defined?(fname) || @env.defined?(fname)
        return nil
      lsp = interp_pipe_unit_spelling(src, env)
      if lsp == nil
        return nil
      return lsp + "/" + fname
    if k == :call
      jt = interp_pipe_juxta_target(r)
      if jt == nil
        return nil
      if jt[:digits] >= 0
        return nil
      return jt[:name]
    nil

  # `eV` lexes as ident + Constant and parses as the juxtaposition call
  # `e(V)`; `mmHg` and `kWh` nest the same way, and rounding digits ride the
  # innermost call — `eV(3)` is `e(V(3))`. Rejoin the pieces — the parts are
  # lexer artifacts, not identifiers, so only the joined spelling is
  # meaningful (and is registry-checked by the caller). Returns
  # {name, digits}; digits is -1 when absent.
  -> interp_pipe_juxta_target(r)
    if !is_ast_node?(r)
      return nil
    k = ast_kind(r)
    if k == :var || k == :class_ref
      nm = ast_get(r, :name)
      if nm == nil
        return nil
      return {name: "" + nm.to_s(), digits: 0 - 1}
    if k != :call
      return nil
    if ast_get(r, :receiver) != nil
      return nil
    nm = ast_get(r, :name)
    if nm == nil
      return nil
    cargs = ast_get(r, :args)
    if cargs == nil || cargs.size() != 1
      return nil
    if !is_ast_node?(cargs[0])
      return nil
    if ast_kind(cargs[0]) == :int
      return {name: "" + nm.to_s(), digits: ast_get(cargs[0], :value)}
    inner = interp_pipe_juxta_target(cargs[0])
    if inner == nil
      return nil
    {name: ("" + nm.to_s()) + inner[:name], digits: inner[:digits]}

  -> eval_binary_op(node, env)
    # Canonicalize the op symbol: slab-stored short symbols carry different
    # WValue bits than SSO literals, and mixed-mode == is slab-layout-
    # sensitive. w_switch_canonical repacks ≤5-byte content to SSO bits so
    # every comparison below is a deterministic bit match.
    node_op = ccall("w_switch_canonical", ast_get(node, :op))
    # `add/2` — a method reference (mirrors lowering/ops.w): a bare source
    # function name that is not a variable, over an integer literal, is
    # the closure `->(a, b) add(a, b)`. `x/2` on a variable stays division.
    if node_op == :SLASH
      mr_left = ast_get(node, :left)
      mr_right = ast_get(node, :right)
      if is_ast_node?(mr_left) && ast_kind(mr_left) == :var && is_ast_node?(mr_right) && ast_kind(mr_right) == :int
        mr_name = ast_get(mr_left, :name)
        if !env.defined?(mr_name) && callable?(mr_name)
          mr_arity = ast_get(mr_right, :value)
          mr_params = []
          mr_args = []
          mi = 0
          while mi < mr_arity
            mr_params.push("__mr" + (mi + 1).to_s())
            mr_args.push(Tungsten:AST:Var.new("__mr" + (mi + 1).to_s()))
            mi += 1
          mr_call = Tungsten:AST:Call.new(nil, mr_name, mr_args, nil)
          return evaluate(Tungsten:AST:Block.new(mr_params, [mr_call]), env)
    if node_op == :PIPE
      pu = interp_pipe_unit_target(node, env)
      if pu != nil
        left = evaluate(ast_get(node, :left), env)
        @at_node = node
        # Quantities convert; bare numbers attach; arrays (`%d[…] | m/s`)
        # map elementwise — all inside w_quantity_pipe, mirroring the
        # compiled path which routes every unit-target pipe through it.
        tn = w_type_name(left)
        if tn == "Quantity" || tn == "Array" || tn == "Decimal" || tn == "Int"
          return ccall("w_quantity_pipe", left, "" + pu[:name], pu[:digits])
    if node_op == :LSHIFT && ast_get(node, :left) != nil && ast_kind(ast_get(node, :left)) == :var
      left = evaluate(ast_get(node, :left), env)
      if type(left) == "String"
        right = evaluate(ast_get(node, :right), env)
        # Compiled String `<<` lowers to w_str_append. Calling the same helper
        # here is observably important after the static slab freezes: `+` may
        # return the already-interned right operand, while append must mint the
        # fresh heap representation required by source ports such as
        # Array#join.
        result = ccall("w_str_append", left, w_to_s(right))
        env.set(ast_get(ast_get(node, :left), :name), result)
        return result
    left = evaluate(ast_get(node, :left), env)
    right = evaluate(ast_get(node, :right), env)
    @at_node = node
    # Exactness-gated literal adaptation: ==/!= with an int or decimal
    # LITERAL operand routes through w_eq_lit — the literal adapts to a
    # Float operand iff exactly representable. Variables stay strict.
    if node_op == :EQ || node_op == :NEQ
      eq_ln = ast_get(node, :left)
      eq_rn = ast_get(node, :right)
      eq_lit = false
      if eq_ln != nil && is_ast_node?(eq_ln) && ast_kind(eq_ln) in (:int :decimal)
        eq_lit = true
      if eq_rn != nil && is_ast_node?(eq_rn) && ast_kind(eq_rn) in (:int :decimal)
        eq_lit = true
      # An object on the left answers through its own `==`.
      if eq_lit && !(type(left) == "Hash" && left.has_key?(:rt) && left[:rt] == :object)
        eq_r = ccall("w_eq_lit", left, right)
        if node_op == :NEQ
          return !eq_r
        return eq_r
    maybe_wrap_int_arith(node_op, apply_binary_op(node_op, left, right), left, right, ast_get(node, :left), ast_get(node, :right), env)

  -> order_method_name(op)
    case op
    when :LT then "<"
    when :LTE then "<="
    when :GT then ">"
    else ">="

  # What the object's own `<=>` returns, or nil without one.
  -> own_order(object, other)
    m = lookup_method(object[:w_class], "<=>", 1, false, [other])
    if m == nil || m[:body] == nil || m[:body].size() == 0
      return nil
    call_w_method(object, m, [other], nil, nil)

  -> apply_binary_op(op, left, right)
    # An object answers through its own `<`, or else through its polymorphic
    # `<=>`. Dispatching here before the primitive `<`/`>` arms keeps Comparable
    # classes out of the packed-number runtime path; a user object on the right
    # is compared in reverse so `1 < algebraic_root` works too. Without either
    # method the values have no order.
    if op in (:LT :LTE :GT :GTE)
      comparison = nil
      reversed = false
      if type(left) == "Hash" && left.has_key?(:rt) && left[:rt] == :object
        own = lookup_method(left[:w_class], order_method_name(op), 1, false, [right])
        if own != nil && own[:body] != nil && own[:body].size() > 0
          return call_w_method(left, own, [right], nil, nil)
        comparison = own_order(left, right)
        return false if comparison == nil
      elsif type(right) == "Hash" && right.has_key?(:rt) && right[:rt] == :object
        comparison = own_order(right, left)
        return false if comparison == nil
        reversed = true
      if comparison != nil
        comparison = 0 - comparison if reversed
        return comparison < 0 if op == :LT
        return comparison <= 0 if op == :LTE
        return comparison > 0 if op == :GT
        return comparison >= 0

    if op == :MATCH
      if type(left) == "Hash" && left.has_key?(:rt) && left[:rt] == :object
        return dispatch_method(left, "=~", [right], nil, nil)
      if type(right) == "Hash" && right.has_key?(:rt) && right[:rt] == :object
        return dispatch_method(right, "=~", [left], nil, nil)
      return dispatch_method(left, "=~", [right], nil, nil)

    if op == :NMATCH
      res = nil
      if type(left) == "Hash" && left.has_key?(:rt) && left[:rt] == :object
        res = dispatch_method(left, "=~", [right], nil, nil)
      elsif type(right) == "Hash" && right.has_key?(:rt) && right[:rt] == :object
        res = dispatch_method(right, "=~", [left], nil, nil)
      else
        res = dispatch_method(left, "=~", [right], nil, nil)
      return !truthy?(res)

    if op == :TRIPLE_EQ
      return dispatch_method(left, "===", [right], nil, nil)

    # Object operands dispatch their own operator method (a + b -> a.+(b)),
    # mirroring the compiled operator-overload path and the `·` arm below —
    # covers the hypercomplex tower, Vec/Mat, etc. Arithmetic/bitwise here and
    # `==`/`!=` just below; ordering comparisons were handled above.
    if type(left) == "Hash" && left.has_key?(:rt) && left[:rt] == :object
      opn = object_binop_method_name(op, left)
      if opn != nil
        return dispatch_method(left, opn, [right], nil, nil)
      # `==` dispatches to a BODIED user `==` override, mirroring runtime
      # w_eq's override-guarded dispatch (Object#==/1 is a bodyless native
      # declaration, so plain objects keep identity semantics). `!=` is
      # always the negation of `==`, exactly like compiled w_neq — a
      # user-defined `!=` method is not consulted by the operator.
      if op == :EQ || op == :NEQ
        # An object equals itself without asking, as in runtime w_eq.
        identical = wvalue_bits(left) == wvalue_bits(right)
        m = identical ? nil : lookup_method(left[:w_class], "==", 1, false, [right])
        if m != nil && m[:body] != nil && m[:body].size() > 0
          result = call_w_method(left, m, [right], nil, nil)
          if op == :EQ
            return result
          return result == true ? false : true
        # Plain source objects use identity equality. Their interpreter
        # representation is a metadata Hash, so falling through to Hash#==
        # would compare fields structurally and diverge from native w_eq.
        return identical if op == :EQ
        return !identical
    if internal_value?(right) || internal_value?(left)
      result = operator_on_internal(op, left, right)
      return result if result != nil
    # An array and a value: the operator goes to each element, and objects are
    # nothing the runtime could see in there. No lambda here: the variables it
    # captures would live in cells that every operation allocates and none frees.
    if type(left) == "Array" && type(right) != "Array" && op in (:PLUS :MINUS :STAR :SLASH :PERCENT)
      result = operator_on_objects(op, left, right)
      return result if result != nil
    if op == :PLUS
      # Strict string `+` — only text concatenates with text; a String
      # mixed with anything else is a TypeError, mirroring runtime w_add.
      if type(left) == "String"
        if type(right) == "String" || type(right) == "Char"
          return left + right
        raise "TypeError: no implicit conversion of [w_type_name(right)] into String"
      if type(left) == "Array"
        # array + array concatenates; array + scalar is elementwise
        # broadcast (proposal §3.5) — both go through runtime w_add, which
        # NEVER appends a scalar (mirrors the compiled path).
        return left + right
      if type(right) == "String" && type(left) != "Char" && type(left) != "StringBuffer"
        raise "TypeError: String can't be coerced into [w_type_name(left)]"
      return left + right
    if op == :MINUS
      return left - right
    if op == :STAR
      return left * right
    if op == :DOT_PRODUCT
      # `·` — multiplication on numerics/quantities; objects (Vec3 etc.)
      # dispatch their own `·` method, mirroring the compiled universal arm.
      if type(left) == "Hash"
        return dispatch_method(left, "·", [right], nil, nil)
      return left * right
    if op == :POW
      return left ** right
    if op == :SLASH
      return left / right
    if op == :PERCENT
      return left % right
    if op == :AMPERSAND
      return left & right
    if op == :PIPE
      return left | right
    if op == :CARET
      return left ^ right
    if op == :LSHIFT
      # StringBuffer append — mutates in place, mirrors the compiled
      # direct-builtin lowering of `buf << str`.
      if w_type_name(left) == "StringBuffer"
        ccall("w_strbuf_append", left, w_to_s(right))
        return left
      return left << right
    if op == :RSHIFT
      return left >> right
    if op == :EQ
      return left == right
    if op == :NEQ
      return left != right
    if op == :APPROX
      return ccall("w_approx_eq", left, right)
    if op == :LT
      return left < right
    if op == :LTE
      return left <= right
    if op == :GT
      return left > right
    if op == :GTE
      return left >= right
    # Dot-prefix elementwise operators (`a .* b`, `a .+ 2`, …) — route to the
    # same runtime kernels the compiled path uses (lowering/ops.w); they own
    # the int/float/w64 ebits split and scalar-rhs broadcast. Interpreter
    # arrays (typed and plain literals) are real runtime WValues, so the
    # passthrough is exact. Added because the compiled path grew these ops
    # without interpreter twins ("Unknown operator: DOT_STAR" under
    # `tungsten run`). One ccall per arm: the C VM stage-0 requires ccall's
    # first argument to be a string LITERAL, not a variable.
    if op == :DOT_PLUS
      return ccall("w_array_add_elem", left, right)
    if op == :DOT_MINUS
      return ccall("w_array_sub_elem", left, right)
    if op == :DOT_STAR
      return ccall("w_array_mul_elem", left, right)
    if op == :DOT_SLASH
      return ccall("w_array_div_elem", left, right)
    if op == :DOT_PIPE
      return ccall("w_array_bor_elem", left, right)
    if op == :DOT_AMP
      return ccall("w_array_band_elem", left, right)
    if op == :DOT_CARET
      return ccall("w_array_bxor_elem", left, right)
    if op == :DOT_LSHIFT
      return ccall("w_array_shl_elem", left, right)
    if op == :DOT_RSHIFT
      return ccall("w_array_shr_elem", left, right)
    raise "Unknown operator: [op]"

  # Operator symbol -> the method name an object overloads it with, so
  # apply_binary_op can dispatch `a <op> b` to `a.<method>(b)`. Returns nil
  # for ops not overloaded here (comparisons stay on the primitive arms).
  -> binop_method_name(op)
    if op == :PLUS
      return "+"
    if op == :MINUS
      return "-"
    if op == :STAR
      return "*"
    if op == :SLASH
      return "/"
    if op == :PERCENT
      return "%"
    if op == :POW
      return "**"
    if op == :AMPERSAND
      return "&"
    if op == :PIPE
      return "|"
    if op == :CARET
      return "^"
    # `obj << x` calls the class's own `<<` (FileHandle, Table, ...), like the
    # compiled w_bit_shl.
    if op == :LSHIFT
      return "<<"
    if op == :RSHIFT
      return ">>"
    if op == :HADAMARD
      return "⊙"
    nil

  # The operator method an object operand answers. A class without its own
  # `<<` keeps the `+` fallback, like the compiled w_bit_shl → w_add route,
  # and one without `>>` the `-` fallback.
  -> object_binop_method_name(op, obj)
    if op == :LSHIFT && lookup_method(obj[:w_class], "<<") == nil
      return "+"
    if op == :RSHIFT && lookup_method(obj[:w_class], ">>") == nil
      return "-"
    binop_method_name(op)

  # Ranges, classes and objects are Hashes here, closures Arrays that hold
  # their environment.
  -> internal_value?(value)
    t = type(value)
    (t == "Hash" && value.has_key?(:rt)) || (t == "Array" && closure?(value))

  # The runtime's operators must not see those: they would name the wrong type,
  # join a closure to an array, or print an object's fields without end. Nil
  # when `op` is no arithmetic operator.
  -> operator_on_internal(op, left, right)
    ln = w_type_name(left)
    rn = w_type_name(right)
    if op == :SLASH && ln == "Range" && rn == "Int"
      return eval_range_step(left, right)
    if op == :LSHIFT && !internal_value?(left)
      if ln == "String" || ln == "StringBuffer"
        return left << w_to_s(right)
      if ln == "Array"
        left.push(right)
        return left
    # A number and an object add either way round, as in runtime w_add.
    if op == :PLUS && ln != "String" && type(right) == "Hash" && right[:rt] == :object
      return dispatch_method(right, "+", [left], nil, nil)
    if op == :PLUS
      if ln == "String"
        raise "TypeError: no implicit conversion of [rn] into String"
      if rn == "String"
        raise "TypeError: String can't be coerced into [ln]"
      raise "TypeError: cannot add [ln] and [rn]"
    if op == :MINUS
      raise "TypeError: cannot subtract [rn] from [ln]"
    if op == :STAR
      if ln in ("Int" "BigInt" "Float" "Decimal") && type(right) == "Hash" && right[:rt] == :object
        method = lookup_method(right[:w_class], "left_multiply", 1, false, [left])
        if method != nil
          return call_w_method(right, method, [left], nil, nil)
      raise "TypeError: cannot multiply [ln] by [rn]"
    if op == :SLASH
      raise "TypeError: cannot divide [ln] by [rn]"
    if op == :PERCENT && ln != "String"
      raise "TypeError: cannot take the remainder of [ln] by [rn]"
    if op == :LSHIFT || op == :RSHIFT
      raise "TypeError: cannot shift [ln] by [rn]"
    nil

  # `op` on each element of an array that holds objects, else nil.
  -> operator_on_objects(op, elements, right)
    i = 0
    while i < elements.size() && !internal_value?(elements[i])
      i += 1
    return nil if i == elements.size()
    results = []
    i = 0
    while i < elements.size()
      results.push(apply_binary_op(op, elements[i], right))
      i += 1
    results

  # Range#/ (step): materialize `(a..b) / n` as [a, a+n, a+2n, ...] while
  # < b (or <= b for an inclusive range). Mirrors the compiled path's
  # lower_range_step, which desugars to the same array+while-loop shape.
  -> eval_range_step(range, step)
    raise_typed("RuntimeError", "range step must be positive") if step <= 0
    from = range[:from]
    to = range[:to]
    excl = range[:exclusive]
    limit = excl ? to : to + 1
    result = []
    i = from
    while i < limit
      result.push(i)
      i += step
    result

  -> eval_unary_op(node, env)
    operand = evaluate(ast_get(node, :operand), env)
    @at_node = node
    if ast_get(node, :op) == :MINUS
      # A user object negates through its own `-@` operator method (which the
      # numeric tower aliases to `negate`), mirroring the compiled path's
      # w_neg -> `-@` instance dispatch.
      if type(operand) == "Hash" && operand.has_key?(:rt) && operand[:rt] == :object
        return dispatch_method(operand, "-@", [], nil, nil)
      if internal_value?(operand)
        raise "TypeError: cannot negate [w_type_name(operand)]"
      # Packed numerics (Quantity, Decimal, Currency, Float, BigInt) and
      # inline Int all go through w_neg. `0 - x` is host subtraction: it
      # rejects Quantity ("expected int, got numeric"), copies BigInt
      # instead of the tag-sign view, and turns IEEE -0.0 into +0.0.
      result = ccall("w_neg", operand)
      return maybe_wrap_int_arith(:MINUS, result, 0, operand, nil, ast_get(node, :operand), env)
    raise "Unknown unary operator"

  -> apply_type_hint(value, hint)
    if hint == nil
      return value
    hint = resolve_interpreted_type_hint(hint)
    value_type = type(value)
    if value_type == "Array"
      open = hint.index("\[")
      if open != nil && hint.slice(hint.size() - 1, 1) == "\]"
        element_type = hint.slice(0, open)
        if element_type == "f64"
          return ccall("w_array_to_f64", value)
        if element_type == "f32"
          return ccall("w_array_to_f32", value)
    if hint == "f64" || hint == "f32"
      if value_type in ("Int" "BigInt" "Float" "Decimal" "Rational")
        return ccall("w_num_to_float", value)
      return value
    # A wide machine ascription arms the fixed-width arithmetic mirror (see
    # maybe_wrap_int_arith); untyped programs never pay for it.
    if hint in ("u64" "i64" "u128" "i128")
      @machine_hints_seen = true
    # Every machine-int hint truncates a Float toward zero, as compiled code
    # does; narrow widths are not wrapped here or in compiled code.
    if value_type == "Float" && hint in ("u64" "i64" "u128" "i128" "u32" "i32" "u16" "i16" "u8" "i8")
      return float_to_machine_int(value, hint)
    # A boolean converts to 1 / 0, as compiled code zero-extends a comparison.
    if value_type == "Boolean" && hint in ("u64" "i64" "u128" "i128" "u32" "i32" "u16" "i16" "u8" "i8")
      return value ? 1 : 0
    # A Decimal or a fraction converts exactly, then wraps like any integer.
    if value_type in ("Decimal" "Rational") && hint in ("u64" "i64" "u128" "i128" "u32" "i32" "u16" "i16" "u8" "i8")
      return apply_type_hint(ccall("w_fraction_to_int", value), hint)
    if !(value_type in ("Int" "BigInt"))
      return value
    if hint == "u64"
      return wrap_unsigned_bits(value, 64)
    if hint == "i64"
      return wrap_signed_bits(value, 64)
    if hint == "u128"
      return wrap_unsigned_bits(value, 128)
    if hint == "i128"
      return wrap_signed_bits(value, 128)
    value

  # Resolve a generic hint against the currently executing receiver. Generic
  # templates are shared by the tree walker, so actual type arguments live on
  # the scoped class send or on the object constructed by that send rather
  # than being written into the template AST. Handles both `## T` and array
  # forms such as `## T[4]`.
  -> resolve_interpreted_type_hint(hint)
    resolved = "" + hint.to_s()
    method = @method_stack.last()
    if method == nil || method[:w_class] == nil
      return resolved
    params = method[:w_class][:type_params]
    if params == nil || params.size() == 0
      return resolved
    receiver = current_self()
    if receiver == nil || type(receiver) != "Hash"
      return resolved
    actuals = nil
    if receiver[:rt] == :class
      actuals = receiver[:active_type_args]
    elsif receiver[:rt] == :object
      actuals = receiver[:type_args]
    if actuals == nil
      return resolved
    i = 0
    while i < params.size() && i < actuals.size()
      param = "" + params[i].to_s()
      actual = "" + actuals[i].to_s()
      if resolved == param
        return actual
      prefix = param + "\["
      if resolved.starts_with?(prefix)
        return actual + resolved.slice(param.size(), resolved.size() - param.size())
      i += 1
    resolved

  # A float past the limits of the type gives the limit, NaN gives 0: what
  # the machine's conversion instruction answers in compiled code.
  -> float_to_machine_int(value, hint)
    if value.nan?()
      return 0
    bits = hint in ("u128" "i128") ? 128 : 64
    low = 0
    high = pow2(bits) - 1
    if !(hint in ("u64" "u128"))
      high = pow2(bits) / 2 - 1
      low = 0 - high - 1
    if value.infinite?()
      return value > ~0.0 ? high : low
    n = value.to_i()
    return low if n < low
    return high if n > high
    n

  -> wrap_unsigned_bits(value, bits)
    if bits >= 48 && type(value) == "Int" && value >= 0
      return value
    if bits == 64
      return ccall("w_u64", ccall_nobox("w_to_u64", value))
    modulus = pow2(bits)
    wrapped = value % modulus
    if wrapped < 0
      return wrapped + modulus
    wrapped

  -> wrap_signed_bits(value, bits)
    if bits >= 48 && type(value) == "Int"
      return value
    if bits == 64
      return ccall("w_int", ccall_nobox("w_to_i64", value))
    modulus = pow2(bits)
    wrapped = wrap_unsigned_bits(value, bits)
    sign_bit = modulus / 2
    if wrapped >= sign_bit
      return wrapped - modulus
    wrapped

  -> pow2(bits)
    # These are the only widths apply_type_hint requests. Spelling their
    # moduli as BigInt literals prevents this compiler implementation's own
    # native i64 loop inference from wrapping 2^64 to zero (which made any
    # eval-mode `## i64` assignment die in `value % modulus`).
    if bits == 64
      return 18446744073709551616
    if bits == 128
      return 340282366920938463463374607431768211456
    result = 1
    i = 0
    while i < bits
      result = result * 2
      i += 1
    result

  -> integer_value?(value)
    t = type(value)
    t == "Int" || t == "BigInt"

  -> integer_fits_i64?(value)
    if type(value) == "Int"
      return true
    if type(value) != "BigInt"
      return false
    value >= INTERPRETER_I64_MIN && value <= INTERPRETER_I64_MAX

  -> promote_int_hint?(hint)
    if hint == nil
      return false
    h = "" + hint.to_s()
    h in ("int" "big" "bigint" "bignum" "Int" "BigInt" "Integer")

  -> explicit_i64_hint?(hint)
    if hint == nil
      return false
    h = "" + hint.to_s()
    h == "i64" || h == "u64" || h == "i32" || h == "u32" || h == "i16" || h == "u16" || h == "i8" || h == "u8"

  # Is this operand declared exact? `## int` and `## big` locals, `**`, `n!`,
  # `n#` and literals beyond i64 are, and so is +, -, *, / or % on one, as
  # compiled inference types the whole expression.
  -> operand_promotes?(node, env)
    if node == nil || !is_ast_node?(node)
      return false
    k = ast_kind(node)
    if k == :var
      return promote_int_hint?(env.get_hint(ast_get(node, :name)))
    if k == :int
      return interp_decimal_exceeds_i64?(ast_get(node, :raw))
    if k == :type_ascription
      return operand_promotes?(ast_get(node, :expression), env) || promote_int_hint?(ast_get(node, :type_hint))
    if k == :binary_op
      op = ast_get(node, :op)
      return true if op == :POW
      if op in (:PLUS :MINUS :STAR :SLASH :PERCENT)
        return operand_promotes?(ast_get(node, :left), env) || operand_promotes?(ast_get(node, :right), env)
      return false
    if k == :unary_op && ast_get(node, :op) == :MINUS
      return operand_promotes?(ast_get(node, :operand), env)
    # `n!` and `n#` are exact products, and so is arithmetic on them.
    k == :call && ast_get(node, :receiver) != nil && ast_get(node, :name) in ("factorial" "primorial")

  -> wrap_i64_operand?(node, env)
    if node == nil || !is_ast_node?(node) || ast_kind(node) != :var
      return false
    explicit_i64_hint?(env.get_hint(ast_get(node, :name)))

  # Match compiled integer policy (lowering/ops.w lower_binary_op), applied
  # to the exact result of every integer operator:
  #   * `Math.promote` / `Math.trap` govern +,-,* even for machine-typed
  #     operands (overflow_mode_guards_machine_int_arith?). Promote keeps the
  #     exact result. Trap aborts through w_int_overflow_trap — the llvm.trap
  #     the guarded add/sub/mul_i48 arm branches to: SIGTRAP, exit 133, not
  #     rescuable — once a result on two inline (i48) operands leaves the
  #     inline range; a BigInt operand promotes. Other operators keep their
  #     exact result inside either block.
  #   * A `## i64/u64/i128/u128` operand makes the operator wrap at that
  #     width (machine_operand_type), unless a promoting operand
  #     (operand_promotes?) keeps it on the boxed path.
  #   * Untyped +,-,* wrap at signed i64 when both operands lie within i64
  #     (literals default to i64); `## int` / block params keep BigInt
  #     unless `Math.wrap` is in force. Untyped << promotes unless the left
  #     side is explicitly machine-typed; `Math.wrap` governs +,-,* only.
  -> maybe_wrap_int_arith(op, result, left, right, left_node, right_node, env)
    if !integer_value?(result)
      return result
    arith = op == :PLUS || op == :MINUS || op == :STAR
    mode = @overflow_mode
    # Nothing to wrap: skip the walk over the operands' types.
    if arith && mode == nil && !@machine_hints_seen && integer_fits_i64?(result)
      return result
    if arith && mode == :promote
      return result
    if arith && mode == :trap
      if integer_value?(left) && integer_value?(right) && inline_int?(left) && inline_int?(right) && !inline_int?(result)
        ccall("w_int_overflow_trap")
      return result
    promotes = nil
    if @machine_hints_seen
      promotes = operand_promotes?(left_node, env) || operand_promotes?(right_node, env)
      if !promotes
        mt = machine_operand_type(op, left_node, right_node, env)
        if mt != nil && machine_operand?(left, left_node, mt, env) && machine_operand?(right, right_node, mt, env)
          return coerce_machine_int(result, mt)
    if mode == :promote || mode == :trap
      return result
    if op == :LSHIFT || op == :RSHIFT
      if wrap_i64_operand?(left_node, env)
        return wrap_signed_bits(result, 64)
      return result
    if arith
      if mode != :wrap
        if promotes == nil
          promotes = operand_promotes?(left_node, env) || operand_promotes?(right_node, env)
        if promotes
          return result
      if integer_value?(left) && integer_value?(right) && integer_fits_i64?(left) && integer_fits_i64?(right)
        return wrap_signed_bits(result, 64)
    result

  # Can this operand of a `mt`-wide machine op be a machine integer in
  # compiled code? One without a declared width only within i64: a larger
  # value is a BigInt there, and the operator then keeps its exact result.
  -> machine_operand?(value, node, mt, env)
    if machine_type_of(node, env) == nil
      return integer_fits_i64?(value)
    fits_machine_width?(value, mt)

  # Can `value` be an operand of a `mt`-wide machine op? A value outside the
  # width reached the operator through a promoting (boxed) path, whose static
  # type keeps compiled code off the machine arm — `big + i` with `big = 1 <<
  # 200` and `i ## i64` promotes.
  -> fits_machine_width?(value, mt)
    if integer_fits_i64?(value)
      return true
    if !integer_value?(value)
      return false
    bits = 64
    if mt == "i128" || mt == "u128"
      bits = 128
    if wrap_signed_bits(value, bits) == value
      return true
    value >= 0 && wrap_unsigned_bits(value, bits) == value

  # Inside the NaN-boxed inline integer range [-2^47, 2^47 - 1]?
  -> inline_int?(value)
    value >= -140737488355328 && value <= 140737488355327

  # The machine width an integer operator takes from its operands' static
  # types: the interpreter's mirror of infer_type for the four wide machine
  # widths. `LIT << x` is excluded like inference.w does: a bare literal base
  # shifts through the promoting path.
  -> machine_operand_type(op, left_node, right_node, env)
    if !(op in (:PLUS :MINUS :STAR :SLASH :PERCENT :AMPERSAND :PIPE :CARET :LSHIFT :RSHIFT))
      return nil
    if op == :LSHIFT && left_node != nil && is_ast_node?(left_node) && ast_kind(left_node) == :int
      return nil
    machine_result_type(machine_type_of(left_node, env), machine_type_of(right_node, env))

  # Static machine width of an operand expression, from the AST plus the
  # recorded `## T` hints. A literal is neutral (it adopts the other
  # operand's width); a `-x` or a call carries no width for an enclosing
  # operator (compiled infers those untyped).
  -> machine_type_of(node, env)
    if node == nil || !is_ast_node?(node)
      return nil
    k = ast_kind(node)
    if k == :var
      return machine_hint_type(env.get_hint(ast_get(node, :name)))
    if k == :type_ascription
      return machine_hint_type(ast_get(node, :type_hint))
    if k == :binary_op
      return machine_operand_type(ccall("w_switch_canonical", ast_get(node, :op)), ast_get(node, :left), ast_get(node, :right), env)
    nil

  # "i64" / "u64" / "i128" / "u128" for a recorded hint, else nil.
  -> machine_hint_type(hint)
    if hint == nil
      return nil
    h = resolve_interpreted_type_hint(hint)
    if h == "i64" || h == "u64" || h == "i128" || h == "u128"
      return h
    nil

  # Widest wins, unsigned over signed at equal width (machine_int_result_type).
  -> machine_result_type(l, r)
    if l == nil
      return r
    if r == nil
      return l
    if l == "u128" || r == "u128"
      return "u128"
    if l == "i128" || r == "i128"
      return "i128"
    if l == "u64" || r == "u64"
      return "u64"
    "i64"

  -> coerce_machine_int(value, mt)
    if !integer_value?(value)
      return value
    if mt == "i64"
      return wrap_signed_bits(value, 64)
    if mt == "u64"
      return wrap_unsigned_bits(value, 64)
    if mt == "i128"
      return wrap_signed_bits(value, 128)
    if mt == "u128"
      return wrap_unsigned_bits(value, 128)
    value

  -> eval_and(node, env)
    left = evaluate(ast_get(node, :left), env)
    if !truthy?(left)
      return left
    evaluate(ast_get(node, :right), env)

  -> eval_or(node, env)
    left = evaluate(ast_get(node, :left), env)
    if truthy?(left)
      return left
    evaluate(ast_get(node, :right), env)

  # -- Control flow --

  -> eval_if(node, env)
    if truthy?(evaluate(ast_get(node, :condition), env))
      return evaluate_body(ast_get(node, :then_body), env)

    # Elsif clauses
    clauses = ast_get(node, :elsif_clauses)
    i = 0
    while i < clauses.size()
      if truthy?(evaluate(clauses[i][0], env))
        return evaluate_body(clauses[i][1], env)
      i += 1

    if ast_get(node, :else_body) != nil
      return evaluate_body(ast_get(node, :else_body), env)
    nil

  -> eval_while(node, env)
    result = nil
    while truthy?(evaluate(ast_get(node, :condition), env))
      sandbox_tick() if @sandboxed
      begin
        result = evaluate_body(ast_get(node, :body), env)
      rescue err
        if err == "__SIGNAL__" && @signal[:type] == :break
          @signal[:type] = nil
          break
        elsif err == "__SIGNAL__" && @signal[:type] == :next
          @signal[:type] = nil
          next
        else
          raise err
    result

  # Subject-less cond-case. A bare `recase` in an arm re-tests the conditions:
  # the retry loop re-runs the (unchanged) dispatch. A value `recase` is
  # meaningless without a subject, so its value is ignored.
  -> eval_case(node, env)
    result = nil
    retry_case = true
    while retry_case
      retry_case = false
      begin
        result = eval_case_dispatch(node, env)
      rescue err
        if err == "__SIGNAL__" && @signal[:type] == :recase
          @signal[:type] = nil
          @signal[:has_value] = false
          retry_case = true
        else
          raise err
    result

  -> eval_case_dispatch(node, env)
    whens = ast_get(node, :whens)
    i = 0
    while i < whens.size()
      w = whens[i]
      # ast_get, not w[:conditions] subscript: slab when-nodes don't answer
      # symbol subscript (the hash-AST-era form returned nil → crash).
      conditions = ast_get(w, :conditions)
      j = 0
      while j < conditions.size()
        if truthy?(evaluate(conditions[j], env))
          return evaluate_body(ast_get(w, :body), env)
        j += 1
      i += 1
    if ast_get(node, :else_body) != nil
      return evaluate_body(ast_get(node, :else_body), env)
    nil

  -> eval_case_value(node, env)
    subject = evaluate(ast_get(node, :subject), env)
    result = nil
    retry_case = true
    while retry_case
      retry_case = false
      begin
        result = eval_case_value_dispatch(node, subject, env)
      rescue err
        if err == "__SIGNAL__" && @signal[:type] == :recase
          # `recase expr` sets a new subject; bare `recase` re-evaluates the
          # original subject expression (so `case next_token()` advances).
          if @signal[:has_value]
            subject = @signal[:value]
          else
            subject = evaluate(ast_get(node, :subject), env)
          @signal[:type] = nil
          @signal[:has_value] = false
          retry_case = true
        else
          raise err
    result

  -> eval_case_value_dispatch(node, subject, env)
    arms = ast_get(node, :arms)
    i = 0
    while i < arms.size()
      arm = arms[i]
      pat_node = ast_get(arm, :pattern)
      pattern = evaluate(pat_node, env)
      matched = false
      if type(pattern) == "Hash" && pattern.has_key?(:rt) && pattern[:rt] == :object && pattern[:w_class][:name] == "Regex"
        matched = truthy?(dispatch_method(pattern, "=~", [subject], nil, env))
      else
        matched = pattern == subject
      if !matched && type(pattern) == "Hash" && pattern.has_key?(:rt) && pattern[:rt] == :range
        # Compiled lowering rewrites `when 3..9` to bound checks, not `==`.
        from = pattern[:from]
        to = pattern[:to]
        if to == nil
          matched = subject >= from
        elsif pattern[:exclusive] == true
          matched = subject >= from && subject < to
        else
          matched = subject >= from && subject <= to
      if !matched && pat_node != nil && is_ast_node?(pat_node) && ast_kind(pat_node) in (:int :decimal)
        # when-literals get the same exactness-gated adaptation as ==:
        # `case ~x when 2` hits when x is exactly 2.0.
        matched = ccall("w_eq_lit", subject, pattern)
      if matched
        guard = ast_get(arm, :guard)
        if guard == nil || truthy?(evaluate(guard, env))
          return evaluate_body(ast_get(arm, :body), env)
      i += 1
    if ast_get(node, :else_body) != nil
      return evaluate_body(ast_get(node, :else_body), env)
    nil

  # -- Method calls --

  # `open_block` is the block of a call that eval_breakable_call runs.
  -> eval_call(node, env, open_block = nil)
    if interpreter_noinline_directive?(node)
      return nil
    if interpreter_slab_freeze_directive?(node)
      freeze_args = ast_get(node, :args)
      if (freeze_args != nil && freeze_args.size() != 0) || ast_get(node, :block) != nil
        raise "Tungsten." + ast_get(node, :name) + " takes no arguments or block"
      return ccall("w_slab_freeze_safe")
    contract = interpreter_contract_name(node)
    if contract != nil
      if ast_get(node, :validated_program_contract) != true
        raise "Tungsten." + contract + " must be a top-level entry-program declaration"
      if @entry_file != nil && @current_file != @entry_file
        raise "Tungsten." + contract + " may only be declared by the entry program"
      if contract == "PROTECT_THE_CORE!"
        @core_protected = true
      elsif contract == "STOP_THE_PRESS!"
        @type_tables_locked = true
      else
        @type_tables_locked = true
        @method_tables_locked = true
      return nil
    # `f(1, _)` — explicit partial application: a bare `_` argument that is
    # not a bound variable is a placeholder, and the call denotes the lambda
    # over the placeholders (mirrors lowering/calls.w placeholder_lambda_for_call).
    raw_args = ast_get(node, :args)
    if raw_args.size() > 0 && !env.defined?("_")
      ph_names = nil
      ph_args = nil
      pi = 0
      while pi < raw_args.size()
        pa = raw_args[pi]
        if is_ast_node?(pa) && ast_kind(pa) == :var && ast_get(pa, :name) == "_"
          if ph_names == nil
            ph_names = []
            ph_args = []
            j = 0
            while j < pi
              ph_args.push(raw_args[j])
              j += 1
          ph_name = "__pa" + (ph_names.size() + 1).to_s()
          ph_names.push(ph_name)
          ph_args.push(Tungsten:AST:Var.new(ph_name))
        elsif ph_args != nil
          ph_args.push(pa)
        pi += 1
      if ph_names != nil
        ph_call = Tungsten:AST:Call.new(ast_get(node, :receiver), ast_get(node, :name), ph_args, ast_get(node, :block))
        return evaluate(Tungsten:AST:Block.new(ph_names, [ph_call]), env)
    block = open_block
    if block == nil && ast_get(node, :block) != nil
      block = evaluate(ast_get(node, :block), env)
      if block_can_break?(block) && !starts_thread?(node)
        return eval_breakable_call(node, env, block)
    # Dispatch borrows the vector. Splat and keyword binders make their own
    # containers when arguments are exposed to the interpreted program.
    args = [] ## recycle
    ai = 0
    while ai < raw_args.size()
      args.push(evaluate(raw_args[ai], env))
      ai += 1
    method_name = ast_get(node, :name)
    passthrough = block != nil && interpreter_method_takes_no_block?(method_name)
    call_block = passthrough ? nil : block

    if ast_get(node, :receiver) != nil
      # `$bytes[i]` on WNetAddr/UUID is an inline fixed-array load in compiled
      # methods. Route the interpreted equivalent through the corresponding
      # narrow storage boundary without materializing a temporary byte array.
      recv_node = ast_get(node, :receiver)
      if method_name in ("\[]" "[]") && ast_kind(recv_node) == :gvar && ast_get(recv_node, :name).starts_with?("$")
        current_method = @method_stack.last()
        if current_method != nil && current_method[:w_class] != nil
          gfield = ast_get(recv_node, :name).slice(1, ast_get(recv_node, :name).size() - 1)
          s_obj = current_self()
          if type(s_obj) == "Hash" && s_obj[:rt] == :object && s_obj[:raw_ptr] != nil && interp_raw_view_elem_spec(s_obj[:w_class], gfield) != nil
            return interp_raw_view_read_elem(s_obj[:w_class], s_obj[:raw_ptr], gfield, args[0])
      if method_name in ("\[]=" "[]=") && ast_kind(recv_node) == :gvar && ast_get(recv_node, :name).starts_with?("$")
        current_method = @method_stack.last()
        if current_method != nil && current_method[:w_class] != nil
          gfield = ast_get(recv_node, :name).slice(1, ast_get(recv_node, :name).size() - 1)
          s_obj = current_self()
          if type(s_obj) == "Hash" && s_obj[:rt] == :object && s_obj[:raw_ptr] != nil && interp_raw_view_elem_spec(s_obj[:w_class], gfield) != nil
            return interp_raw_view_write_elem(s_obj[:w_class], s_obj[:raw_ptr], gfield, args[0], args[1])
      if method_name in ("\[]" "[]") && ast_kind(recv_node) == :view_field_var
        explicit_recv = evaluate(ast_get(recv_node, :receiver), env)
        vfield = ast_get(recv_node, :field)
        if type(explicit_recv) == "Hash" && explicit_recv[:rt] == :object && explicit_recv[:raw_ptr] != nil && interp_raw_view_elem_spec(explicit_recv[:w_class], vfield) != nil
          return interp_raw_view_read_elem(explicit_recv[:w_class], explicit_recv[:raw_ptr], vfield, args[0])
        if vfield == "bytes"
          if w_type_name(explicit_recv) == "UUID"
            return ccall("w_uuid_byte", explicit_recv, args[0])
          return ccall("w_netaddr_raw_byte", explicit_recv, args[0])
        if vfield == "limbs"
          return ccall("w_native_data_elem", explicit_recv, "limbs", args[0])
      if method_name in ("\[]=" "[]=") && ast_kind(recv_node) == :view_field_var
        explicit_recv = evaluate(ast_get(recv_node, :receiver), env)
        vfield = ast_get(recv_node, :field)
        if type(explicit_recv) == "Hash" && explicit_recv[:rt] == :object && explicit_recv[:raw_ptr] != nil && interp_raw_view_elem_spec(explicit_recv[:w_class], vfield) != nil
          return interp_raw_view_write_elem(explicit_recv[:w_class], explicit_recv[:raw_ptr], vfield, args[0], args[1])
        if vfield == "limbs"
          return ccall("w_native_data_elem_set", explicit_recv, "limbs", args[0], args[1])
      if method_name in ("\[]" "[]") && ast_kind(recv_node) == :gvar && ast_get(recv_node, :name) == "$bytes"
        current_method = @method_stack.last()
        if current_method != nil && current_method[:w_class] != nil && current_method[:w_class][:name] == "UUID"
          return ccall("w_uuid_byte", current_self(), args[0])
        return ccall("w_netaddr_raw_byte", current_self(), args[0])
      if ast_get(node, :name) in ("\[]" "[]") && ast_kind(recv_node) == :gvar && ast_get(recv_node, :name) == "$limbs"
        current_method = @method_stack.last()
        if current_method != nil && current_method[:w_class] != nil
          return ccall("w_native_data_elem", current_self(), "limbs", args[0])
      if ast_get(node, :name) in ("\[]=" "[]=") && ast_kind(recv_node) == :gvar && ast_get(recv_node, :name) == "$limbs"
        current_method = @method_stack.last()
        if current_method != nil && current_method[:w_class] != nil
          return ccall("w_native_data_elem_set", current_self(), "limbs", args[0], args[1])
      @at_node = node
      recv = evaluate(ast_get(node, :receiver), env)
      @at_node = node
      # Evaluating the receiver can autoload its class (`File` loads
      # core/file.w) and so register its block-taking methods: decide the
      # block route only now.
      passthrough = block != nil && interpreter_method_takes_no_block?(method_name)
      if passthrough && primitive_runtime_class(recv) != nil
        passthrough = interpreter_method_takes_no_block?(method_name)
      # A host object's method takes the trailing block as its last argument.
      if passthrough && @host_classes.size() > 0 && host_class?(type(recv))
        passthrough = false
      call_block = passthrough ? nil : block
      # The parser transfers `Mat2<f64>.identity`'s type arguments from the
      # class-ref receiver onto the call node. Keep them scoped to this class
      # send so `## T` inside the class method (and a nested `class.new`) can
      # resolve T without permanently specializing the shared class object.
      call_type_args = ast_get(node, :type_args)
      if call_type_args != nil && type(recv) == "Hash" && recv[:rt] == :class
        previous_type_args = recv[:active_type_args]
        recv[:active_type_args] = call_type_args
        begin
          result = dispatch_method(recv, method_name, args, call_block, env)
        ensure
          recv[:active_type_args] = previous_type_args
      elsif call_block != nil && method_name == "each" && args.empty?()
        result = dispatch_each(recv, call_block, env)
      else
        result = dispatch_method(recv, method_name, args, call_block, env)
      @at_node = node
      if ast_kind(ast_get(node, :receiver)) == :var && type(recv) == "String"
        if method_name in ("concat" "append" "prepend" "<<" "<</1")
          env.set(ast_get(ast_get(node, :receiver), :name), result)
      if passthrough
        return dispatch_each(result, block, env)
      return result

    # A native lambda bound as a global (a host-defined function) takes the
    # trailing block as its last argument too.
    if passthrough && native_global_callable?(method_name, env)
      passthrough = false
      call_block = block
    @at_node = node
    result = dispatch_bare_call(method_name, args, call_block, env)
    @at_node = node
    if passthrough
      return dispatch_each(result, block, env)
    result

  # `recv&.name(args)`: nil for a nil receiver, and the arguments are not
  # evaluated. Else the ordinary call on the value just found.
  -> eval_safe_nav(node, env)
    recv = evaluate(ast_get(node, :receiver), env)
    if recv == nil
      return nil
    call = ast_get(node, :_call)
    if call == nil
      @safe_calls += 1
      found = Tungsten:AST:Var.new("&." + @safe_calls.to_s())
      call = Tungsten:AST:Call.new(found, ast_get(node, :name), ast_get(node, :args), ast_get(node, :block))
      call.loc = node.loc
      ast_set(node, :_call, call)
    env.define(ast_get(ast_get(call, :receiver), :name), recv)
    eval_call(call, env)

  # A `break` in a block ends the call that the block belongs to, however
  # deep below that call the block runs. The call then gives nil, and `each`
  # its receiver, as in open_block_break (lowering/method_call.w).
  -> eval_breakable_call(node, env, block)
    ast_set(ast_get(node, :block), :_ends_call, true)
    @open_blocks.push(block)
    begin
      return eval_call(node, env, block)
    rescue err
      if left_by_break?(err, block)
        return nil
      raise err
    ensure
      @open_blocks.pop()

  -> dispatch_each(recv, block, env)
    if !block_can_break?(block)
      return dispatch_method(recv, "each", [], block, env)
    begin
      return dispatch_method(recv, "each", [], block, env)
    rescue err
      if left_by_break?(err, block)
        return type(recv) == "Hash" && recv[:rt] == :range ? nil : recv
      raise err

  -> left_by_break?(err, block)
    if err != "__SIGNAL__" || @signal[:type] != :break_call || wvalue_bits(@signal[:value]) != wvalue_bits(block)
      return false
    @signal[:type] = nil
    @signal[:value] = nil
    true

  # The block of `Thread.new` runs on its own.
  -> starts_thread?(node)
    recv = ast_get(node, :receiver)
    recv != nil && ast_get(node, :name) == "new" && ast_kind(recv) in (:var :call :class_ref) && ast_get(recv, :name) == "Thread"

  # A signal left the body of `block`. `next` ends the block. `break` goes on
  # to the call the block belongs to; in a lambda it ends the lambda.
  -> block_done?(err, block)
    if err != "__SIGNAL__" || !(@signal[:type] in (:next :break))
      return false
    if @signal[:type] == :break && ast_get(block[1], :_ends_call) == true
      i = @open_blocks.size() - 1
      while i >= 0
        if wvalue_bits(@open_blocks[i]) == wvalue_bits(block)
          @signal[:type] = :break_call
          @signal[:value] = block
          return false
        i -= 1
      raise_typed("RuntimeError", "cannot return from block after enclosing function has exited")
    @signal[:type] = nil
    true

  # Trailing block on a method that declares no block of its own iterates
  # the call's RESULT (implicit `.each`). Mirrors lowering's
  # method_takes_no_block?: a name some definition declares a block for
  # (note_block_method) receives the block, as do the iterator names.
  -> interpreter_method_takes_no_block?(mname)
    if mname == nil
      return false
    c0 = mname[0]
    if !((c0 >= "a" && c0 <= "z") || c0 == "_")
      return false
    if mname == "new"
      return false
    if @block_method_names[mname] == true
      return false
    if mname in ("each" "map" "select" "reject" "filter" "filter_map" "find" "find_index" "detect" "all?" "any?" "none?" "count" "reduce" "inject" "flat_map" "each_with_index" "map_with_index" "group_by" "partition" "each_slice" "each_cons" "each_with_object" "chunk_while" "take_while" "drop_while" "sort" "sort_by" "min_by" "max_by" "sum" "zip" "times" "upto" "downto" "step" "cycle" "tap" "then" "loop" "serve_http")
      return false
    true

  -> dispatch_bare_call(name, args, block, env)
    if name == "ccall" || name == "ccall_rawargs"
      return dispatch_interpreted_ccall(args)
    if name == "ccall_nobox"
      return dispatch_interpreted_ccall_nobox(args)
    # `block?` — true iff the innermost enclosing method call carries a
    # block (attached trailing block, or a closure bound to its `&` param).
    # Every call_w_method frame owns a __block__ slot (nil when no block), so
    # the nearest binding is authoritative and a caller's block cannot leak
    # through the environment chain. `block_given?` is the compatibility alias.
    if name in ("block?" "block_given?") && args.size() == 0
      if !env.defined?("__block__")
        return false
      return env.get("__block__") != nil
    # `flush` — the compiled no-raise builtin (lowering/no_raise.w) that
    # drains buffered stdout; the same runtime call, so output ordering
    # around a fatal stop matches across engines.
    if name == "flush" && args.size() == 0
      return ccall("w_flush")
    # `constant_alias "WC"` bit directive. The parser stamped the declaring
    # file's `in` namespace as a second argument (parser.w), so registration
    # needs no file context; the single-arg form (no active namespace at the
    # declaration site) is a no-op. Mirrors the compiled path: prepass
    # registration in lowering.w + expansion in eval_class_ref here.
    if name == "constant_alias"
      if args.size() == 2 && type(args[0]) == "String" && type(args[1]) == "String"
        @constant_aliases[args[0]] = args[1]
      return nil
    # Compiled packed values and their source-level raw representation are
    # both i64, so these lower to no instructions. The tree walker needs an
    # explicit bridge because its raw bits are represented as an Integer.
    if name == "wvalue_bits"
      if args.size() != 1
        raise "wvalue_bits expects one argument"
      return ccall("w_u64", args[0])

    # Tree-walker mirrors for the compiler's unsigned carry primitives. The
    # interpreter already has arbitrary-precision integers, so compute the
    # exact 64-bit result directly and keep the same 0..2^64-1 value domain as
    # native u64 lowering.
    if name in ("mulhi" "addcarry" "subborrow")
      if args.size() != 2
        raise "[name] expects two arguments"
      mask = 18446744073709551615
      a = args[0] & mask
      b = args[1] & mask
      if name == "mulhi"
        return (a * b) >> 64
      if name == "addcarry"
        return (a + b) >> 64
      return a < b ? 1 : 0
    if name == "wvalue_from_bits"
      if args.size() != 1
        raise "wvalue_from_bits expects one argument"
      bits = args[0]
      # String/Symbol#to_s clears the Symbol marker directly on the raw
      # WValue. Native lowering treats that word as already boxed; mirror the
      # exact rebox through a checked String-only bridge in the tree walker.
      if ((bits >> 48) & 0xFFFF) == 0xFFF9 && (bits & 1) == 0
        return ccall("w_string_from_bits", bits)
      # Immediate integers are the other source-defined user of this
      # intrinsic. Sign-extend their 48-bit NaN-box payload into the tree
      # walker's ordinary arbitrary-precision Integer representation.
      if ((bits >> 48) & 0xFFFF) == 0xFFFA
        payload = bits & 0xFFFFFFFFFFFF
        if payload >= 0x800000000000
          return payload - 0x1000000000000
        return payload
      # Float#abs emits a nonnegative biased Float word. Decode that exact
      # range through the existing IEEE-u64 bridge; the compiled intrinsic is
      # still an instruction-free identity on the already-boxed i64 word.
      # The upper bound is the runtime's canonical positive NaN.
      if bits >= 0x0001000000000000 && bits <= 0x7FF9000000000000
        return ccall("w_float_from_u64_bits", bits - 0x0001000000000000)
      # BigInt#abs flips the tag-sign overlay directly on the raw WValue.
      # Rebox through the checked BigInt-only bridge, mirroring the String
      # arm; native lowering is still an instruction-free identity.
      if ((bits >> 48) & 0xFFFF) == 0xFFFB
        return ccall("w_bigint_from_bits", bits)
      # Every payload of the Instant tag is a count of milliseconds.
      if ((bits >> 48) & 0xFFFF) == 0xFFF8
        return wvalue_from_bits(bits ## i64)
      # Decode packed Color (subtype 0, SDR mode 0) for Color.rgb / Color.rgba.
      if ((bits >> 48) & 0xFFFF) == 0xFFFE && ((bits >> 45) & 0x7) == 0 && (bits & 1) == 0
        return ccall_rawargs("w_color_raw",
                             ((bits >> 36) & 0xFF) ## i64,
                             ((bits >> 28) & 0xFF) ## i64,
                             ((bits >> 20) & 0xFF) ## i64,
                             ((bits >> 12) & 0xFF) ## i64)
      # Decode packed IPv4 through the existing interpreter ccall allowlist;
      # native code remains a zero-call i64 bit cast.
      if ((bits >> 48) & 0xFFFF) == 0xFFFE && ((bits >> 45) & 0x7) == 5
        address = (bits >> 12) & 0xFFFFFFFF
        prefix_bits = (bits >> 6) & 0x3F
        prefix = prefix_bits <= 32 ? prefix_bits : nil
        return ccall("w_ipv4_from_octets",
                     (address >> 24) & 0xFF,
                     (address >> 16) & 0xFF,
                     (address >> 8) & 0xFF,
                     address & 0xFF,
                     prefix)
      raise "wvalue_from_bits: unsupported packed WValue: " + bits.to_s()

    # Tree-walker mirrors of the compiler's inline raw systems intrinsics.
    if name in ("raw_load_u8" "raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_u32" "raw_load_i32" "raw_load_u64" "raw_load_f32" "raw_load_f64" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64") && (args.size() == 1 || args.size() == 2)
      ptr_wv = args[0]
      off_wv = args.size() == 2 ? args[1] : 0
      if name == "raw_load_u8"
        return interp_raw_scalar_read(ptr_wv, off_wv, "u8")
      if name == "raw_load_i8"
        return interp_raw_scalar_read(ptr_wv, off_wv, "i8")
      if name in ("raw_load_u16" "ptr_load_u16")
        return interp_raw_scalar_read(ptr_wv, off_wv, "u16")
      if name == "raw_load_i16"
        return interp_raw_scalar_read(ptr_wv, off_wv, "i16")
      if name in ("raw_load_u32" "ptr_load_u32")
        return interp_raw_scalar_read(ptr_wv, off_wv, "u32")
      if name == "raw_load_i32"
        return interp_raw_scalar_read(ptr_wv, off_wv, "i32")
      if name == "raw_load_f32"
        return interp_raw_scalar_read(ptr_wv, off_wv, "f32")
      if name == "raw_load_f64"
        return interp_raw_scalar_read(ptr_wv, off_wv, "f64")
      return interp_raw_scalar_read(ptr_wv, off_wv, "i64")
    if name in ("raw_store_u8" "raw_store_u16" "raw_store_u32" "raw_store_u64" "raw_store_f32" "raw_store_f64" "ptr_store_u16" "ptr_store_u32" "ptr_store_u64") && (args.size() == 2 || args.size() == 3)
      ptr_wv = args[0]
      off_wv = args.size() == 3 ? args[1] : 0
      val = args[args.size() - 1]
      if name == "raw_store_u8"
        ptr = ccall_nobox("w_to_u64", ptr_wv) ## i64
        off = ccall_nobox("w_to_u64", off_wv) ## i64
        # Machine types apply throughout the method. Keep this slot separate
        # from the boxed value used for closure lookup below.
        raw_byte = ccall_nobox("w_to_u64", val) ## i64
        return ccall("w_int", ccall_nobox("w_raw_store_u8", ptr, off, raw_byte))
      if name in ("raw_store_u16" "ptr_store_u16")
        interp_raw_store_bytes_u64(ptr_wv, off_wv, val, 2)
        return ccall("w_int", ccall_nobox("w_to_u64", val))
      if name in ("raw_store_u32" "ptr_store_u32")
        interp_raw_store_bytes_u64(ptr_wv, off_wv, val, 4)
        return ccall("w_int", ccall_nobox("w_to_u64", val))
      if name == "raw_store_f32"
        return interp_raw_scalar_write(ptr_wv, off_wv, "f32", val)
      if name == "raw_store_f64"
        return interp_raw_scalar_write(ptr_wv, off_wv, "f64", val)
      return interp_raw_scalar_write(ptr_wv, off_wv, "i64", val)
    if name == "raw_malloc" && args.size() == 1
      sz = ccall_nobox("w_to_u64", args[0]) ## i64
      return ccall("w_int", ccall_nobox("w_raw_malloc", sz))
    if name == "stack_alloc" && args.size() == 1
      sz = ccall_nobox("w_to_u64", args[0]) ## i64
      return ccall("w_int", ccall_nobox("calloc", 1, sz))
    if name == "raw_calloc" && args.size() == 2
      cnt = ccall_nobox("w_to_u64", args[0]) ## i64
      sz = ccall_nobox("w_to_u64", args[1]) ## i64
      return ccall("w_int", ccall_nobox("calloc", cnt, sz))
    if name == "raw_realloc" && args.size() == 2
      ptr = ccall_nobox("w_to_u64", args[0]) ## i64
      sz = ccall_nobox("w_to_u64", args[1]) ## i64
      return ccall("w_int", ccall_nobox("realloc", ptr, sz))
    if name == "raw_free" && args.size() == 1
      ptr = ccall_nobox("w_to_u64", args[0]) ## i64
      return ccall("w_int", ccall_nobox("w_raw_free", ptr))
    if name in ("raw_memcpy" "raw_memmove") && args.size() == 3
      dst = ccall_nobox("w_to_u64", args[0]) ## i64
      src = ccall_nobox("w_to_u64", args[1]) ## i64
      len = ccall_nobox("w_to_u64", args[2]) ## i64
      return ccall("w_int", ccall_nobox("w_raw_memmove", dst, src, len))
    if name == "raw_memset" && args.size() == 3
      dst = ccall_nobox("w_to_u64", args[0]) ## i64
      b = (ccall_nobox("w_to_u64", args[1]) & 255) ## i64
      len = ccall_nobox("w_to_u64", args[2]) ## i64
      i = 0 ## i64
      while i < len
        ccall_nobox("w_raw_store_u8", dst, i, b)
        i = (i + 1) ## i64
      return ccall("w_int", dst)
    if name == "raw_memcmp" && args.size() == 3
      ap = ccall_nobox("w_to_u64", args[0]) ## i64
      bp = ccall_nobox("w_to_u64", args[1]) ## i64
      len = ccall_nobox("w_to_u64", args[2]) ## i64
      i = 0 ## i64
      while i < len
        ab = ccall_nobox("w_raw_load_u8", ap, i) ## i64
        bb = ccall_nobox("w_raw_load_u8", bp, i) ## i64
        if ab != bb
          return ccall("w_int", ab - bb)
        i = (i + 1) ## i64
      return 0
    if name == "raw_atomic_load_u32" && args.size() == 1
      return interp_raw_scalar_read(args[0], 0, "u32")
    if name == "raw_atomic_store_u32" && args.size() == 2
      interp_raw_store_bytes_u64(args[0], 0, args[1], 4)
      return ccall("w_int", ccall_nobox("w_to_u64", args[1]))
    if name == "raw_atomic_load_u64" && args.size() == 1
      return interp_raw_scalar_read(args[0], 0, "i64")
    if name == "raw_atomic_store_u64" && args.size() == 2
      return interp_raw_scalar_write(args[0], 0, "i64", args[1])
    if name == "raw_atomic_cas_u64" && args.size() == 3
      exp = ccall_nobox("w_to_u64", args[1]) ## i64
      cur_wv = interp_raw_load_bytes_u64(args[0], 0, 8)
      cur = ccall_nobox("w_to_u64", cur_wv) ## i64
      if cur == exp
        interp_raw_store_bytes_u64(args[0], 0, args[2], 8)
        return 1
      return 0
    if name == "raw_atomic_fetch_add_u64" && args.size() == 2
      delta = ccall_nobox("w_to_u64", args[1]) ## i64
      old_wv = interp_raw_load_bytes_u64(args[0], 0, 8)
      old = ccall_nobox("w_to_u64", old_wv) ## i64
      nxt_wv = ccall("w_int", (old + delta) ## i64)
      interp_raw_store_bytes_u64(args[0], 0, nxt_wv, 8)
      return old_wv
    if name == "raw_f64_to_bits" && args.size() == 1
      return Float.to_u64_bits(args[0].to_f())
    if name == "raw_bits_to_f64" && args.size() == 1
      return Float.from_u64_bits(args[0])
    if name == "raw_f32_to_bits" && args.size() == 1
      return Float.to_u32_bits(args[0].to_f())
    if name == "raw_bits_to_f32" && args.size() == 1
      return Float.from_u32_bits(args[0])
    if name == "bswap16" && args.size() == 1
      w = (ccall_nobox("w_to_u64", args[0]) & 65535) ## i64
      sw = (((w & 255) << 8) | ((w >> 8) & 255)) ## i64
      return ccall("w_int", sw)
    if name == "bswap32" && args.size() == 1
      w = (ccall_nobox("w_to_u64", args[0]) & 4294967295) ## i64
      b0 = ((w & 255) << 24) ## i64
      b1 = (((w >> 8) & 255) << 16) ## i64
      b2 = (((w >> 16) & 255) << 8) ## i64
      b3 = ((w >> 24) & 255) ## i64
      return ccall("w_int", b0 | b1 | b2 | b3)
    if name == "bswap64" && args.size() == 1
      w = ccall_nobox("w_to_u64", args[0]) ## u64
      sw = 0 ## u64
      k = 0
      while k < 8
        sw = ((sw << 8) | ((w >> (8 * k)) & (255 ## u64))) ## u64
        k += 1
      return ccall("w_int", sw ## i64)

    # Bit-count intrinsics (compiled: llvm.ctpop / llvm.cttz). Plain integer
    # arithmetic keeps the tree-walker exact over the full u64 domain.
    if name in ("clz" "clz32" "ctz" "ctz32" "popcount32") && args.size() == 1
      width = name in ("clz32" "ctz32" "popcount32") ? 32 : 64
      w = args[0] & (width == 32 ? 4294967295 : 18446744073709551615)
      if name == "popcount32"
        c = 0
        while w != 0
          w = w & (w - 1)
          c += 1
        return c
      if w == 0
        return width
      c = 0
      if name in ("clz" "clz32")
        top = width - 1
        while ((w >> top) & 1) == 0
          w = w << 1
          c += 1
        return c
      while (w & 1) == 0
        w = w >> 1
        c += 1
      return c
    if name in ("popcount" "cttz") && args.size() == 1
      w = args[0] & 18446744073709551615
      if name == "popcount"
        c = 0
        while w != 0
          w = w & (w - 1)
          c += 1
        return c
      if w == 0
        return 64
      c = 0
      while (w & 1) == 0
        w = w >> 1
        c += 1
      return c
    # u8[] payload word access (compiled: one unaligned i64 load/store).
    # Little-endian, eight subscripts here; prefetch is a hint with no
    # interpreter effect.
    if name == "array_load_u64" && args.size() == 2
      arr = args[0]
      off = args[1]
      w = 0
      k = 7
      while k >= 0
        w = (w << 8) | (arr[off + k] & 255)
        k -= 1
      return w
    if name == "array_store_u64" && args.size() == 3
      arr = args[0]
      off = args[1]
      v = args[2] & 18446744073709551615
      k = 0
      while k < 8
        arr[off + k] = (v >> (8 * k)) & 255
        k += 1
      return args[2]
    if name == "prefetch" && args.size() == 2
      return 0

    # Explicit fused multiply-add. Route the tree-walker through libm so its
    # single-rounding result agrees with compiled llvm.fma.f64.
    if name == "fma" && args.size() == 3
      return ccall("w_math_fma", args[0], args[1], args[2])

    # Σ(f, a..b): sum f(x) over the integer range. ∫(f, a..b): numeric integral
    # of f over [a, b] (composite Simpson's rule, n = 256). Both receive the
    # lambda the parser's math_fn_rewrite built from polynomial notation
    # (Σ(2x⁷ + 3x²) → Block(x, 2*x**7 + 3*x**2)); a Block evaluates to the
    # [env, node] pair call_block takes. The pipeline form (1..10)/Σ(…) is
    # handled separately by eval_pipeline_calc.
    if name == "Σ" && args.size() == 2
      f = args[0]
      r = args[1]
      if type(r) != "Hash" || r[:rt] != :range
        raise "Σ(f, range): the second argument must be a range, e.g. Σ(2x² + x, 1..10)"
      lo = r[:from]
      hi = r[:to]
      if r[:exclusive]
        hi = hi - 1
      # Closed form first: when the lambda body is a plain integer polynomial
      # (the shape Σ's own rewrite produces), sum it exactly via the SAME
      # runtime primitive the compiled pipeline lowering uses —
      # w_range_pow_sum, Faulhaber in O(p²), BigInt-exact, range-length
      # independent. Falls back to the O(n) loop for anything else.
      cf = sigma_closed_form(f, lo, hi)
      if cf != nil
        return cf
      acc = 0
      x = lo
      while x <= hi
        acc = acc + call_block1(f, x)
        x += 1
      return acc
    if name == "Σ" && args.size() == 1
      raise "Σ needs bounds: Σ(2x² + x, 1..10) or (1..10)/Σ(2x² + x)"
    if name == "∫" && args.size() == 2
      f = args[0]
      r = args[1]
      if type(r) != "Hash" || r[:rt] != :range
        raise "∫(f, range): the second argument must be the bounds, e.g. ∫(x², 0..2)"
      # Float-clean throughout: `1.0`-style literals are Decimals, and mixed
      # decimal/float arithmetic has gaps in the tree-walker; .to_f keeps every
      # intermediate a plain float.
      a = r[:from].to_f
      b = r[:to].to_f
      # Backwards bounds use the sign convention (∫ₐᵇ = −∫ᵇₐ) instead of
      # erroring — scrubbing a bound through the other one stays live.
      flip = 1
      if a > b
        t = a
        a = b
        b = t
        flip = 0 - 1
      n = 256
      h = (b - a) / n
      acc = call_block1(f, a) + call_block1(f, b)
      i = 1
      while i < n
        w = 2
        if i % 2 == 1
          w = 4
        acc = acc + w * call_block1(f, a + h * i)
        i += 1
      return flip * acc * h / 3
    if name == "∫" && args.size() == 1
      raise "∫ needs bounds: ∫(x², 0..2)"

    # Built-in StringBuffer constructor — mirrors the compiled lowering
    # (calls.w): StringBuffer() / StringBuffer(N) → w_strbuf_new(N).
    if name == "StringBuffer"
      cap = 0
      if args.size() > 0
        cap = args[0]
      return ccall("w_strbuf_new", cap)

    method_key = @global_method_keys[name]
    if method_key == nil
      method_key = "__method__" + name
    # Lexically bound callables take priority over implicit method/builtin
    # lookup, matching compiled calls. This also lets compositions capture
    # parameters named first, last, etc. without invoking a builtin on nil.
    if env.defined?(name) || @env.defined?(name)
      v = nil
      if env.defined?(name)
        v = env.get(name)
      else
        v = @env.get(name)
      if type(v) == "Array" && v.size() == 2 && is_ast_node?(v[1]) && ast_kind(v[1]) == :block
        return call_block(v, args)
      # A native lambda the host defined or returned (interpreter/sandbox.w).
      if native_callable?(v) && (args.size() > 0 || block != nil)
        return call_closure(v, block == nil ? args : args + [host_callable(block)])
      # A local that holds no closure, reached through a zero-argument call:
      # the parser always reads a bare `ro` / `rw` as a call (so the accessor
      # marker after a constructor parses), and `x()` cannot be told from `x`.
      # Read the variable, as the compiled lowering does (lowering/calls.w),
      # unless a method, function or class of that name takes precedence.
      if args.size() == 0 && block == nil && implicit_self_method(current_self(), name, 0, false, args) == nil && !@env.defined?(method_key) && !@classes.has_key?(name)
        return v

    # Method on current self — checked before the generic builtin table so a
    # user's own method (or top-level function, below) wins over a same-named
    # builtin that expects a real receiver (e.g. a top-level `-> max(arr)`
    # must resolve before `is_builtin?("max")`, which would otherwise call
    # dispatch_builtin with a hardcoded nil receiver and crash).
    s = current_self()
    m = implicit_self_method(s, name, args.size(), block != nil, args)
    if m != nil
      return call_w_method(s, m, args, block, env)
    # `new(...)` in a class method.
    if name == "new" && type(s) == "Hash" && s[:rt] == :class
      return dispatch_method(s, "new", args, block, env)

    # Bare Base64 compatibility calls do not name the Base64 class, so trigger
    # the same core/base64.w autoload that the compiled loader performs before
    # consulting the global method table.
    if name in ("base64_encode" "base64_decode" "base64url_encode" "base64url_decode")
      if !@env.defined?(method_key)
        try_autoload_class("Base64")

    # Global method
    if @env.defined?(method_key)
      m = nil
      overloads = @function_overloads[name]
      if overloads != nil
        m = select_typed_overload(overloads, args.size(), block != nil, args)
      if m == nil
        m = @env.get(method_key)
      return call_w_method(current_self(), m, args, block, env)

    # Use the same scheduler context and sandbox gate as a direct __w_sleep.
    if name == "sleep"
      if args.size() > 1
        raise "sleep expects at most one duration"
      return dispatch_interpreted_ccall(["__w_sleep", args.size() == 0 ? nil : args[0]])

    # Builtins — dispatched on the current self (e.g. a bare `map(...)` inside
    # a method body means `self.map(...)`), which is nil at top level (same as
    # the previous hardcoded nil), so this only changes behavior when a real
    # self is active.
    if is_builtin?(name)
      return dispatch_builtin(self, name, current_self(), args, block)

    # Class constructor
    class_name = lexical_class_name(name, env)
    if @classes.has_key?(class_name)
      return instantiate(referenced_class(class_name), args, env, block)

    # A local that holds no closure, such as the block parameter of a method
    # that was given no block.
    if env.defined?(name)
      raise "no block given"
    if current_self() != nil
      raise_typed("NoMethodError", undefined_method_message(current_self(), name))
    if class_like_name?(name)
      raise_undefined_name(name, class_name_candidates(@classes))
    raise_unknown_function(name)

