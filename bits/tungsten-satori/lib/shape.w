# Satori dimension-carrying types.
#
# `shape Mat (m n : ℕ) := ℕ → ℕ → ℂ` declares a type whose parameters are
# dimensions: terms, not types. A dimension-carrying type is an annotation the
# elaborator checks and then erases; the kernel only ever sees the underlying
# type, so nothing here is trusted. What the annotation buys is that the
# dimension arguments of a constant can be left out and are read off its
# operands:
#
#   shape cmat.mul (n : ℕ) (A : Mat m n) (B : Mat n k) : Mat m k := A * B
#
# makes `A * B` and `cmat.mul A B` elaborate to `cmat.mul n A B` when
# `A : Mat m n` and `B : Mat n k`, and reject operands whose inner dimensions
# differ. A shape is `[type_name, dims]`; a dimension is an expression AST and
# `_` stands for a dimension that is not known.

-> shape_unparen(e)
  while e != nil && e.kind == :paren
    e = e.kids[0]
  e

-> shape_wild?(e)
  e.kind == :hole || (e.kind == :id && (e.s == "_" || e.s == "?_"))

-> shape_wild
  ast(:hole, "_", [])

-> shape_ast_eq(a, b)
  a = shape_unparen(a)
  b = shape_unparen(b)
  if a.kind != b.kind || a.s != b.s || a.kids.size != b.kids.size
    return false
  if a.binders.size > 0 || b.binders.size > 0
    return false
  i = 0
  while i < a.kids.size
    if !shape_ast_eq(a.kids[i], b.kids[i])
      return false
    i += 1
  true

# Prints a dimension so that it parses back to the same AST.
-> shape_ast_show(e)
  e = shape_unparen(e)
  if e.kind == :id || e.kind == :num
    return e.s
  if shape_wild?(e)
    return "_"
  if e.kind == :proj
    # A bare x.field lexes as one identifier. Parenthesize even a
    # simple receiver so the cache reader reconstructs a projection.
    return "((" + shape_ast_show(e.kids[0]) + ")." + e.s + ")"
  if e.kind == :app
    return "(" + shape_ast_show(e.kids[0]) + " " + shape_ast_show(e.kids[1]) + ")"
  if e.kind == :binop
    return "(" + shape_ast_show(e.kids[0]) + " " + e.s + " " + shape_ast_show(e.kids[1]) + ")"
  if e.kind == :unop && e.s == "neg"
    return "(-" + shape_ast_show(e.kids[0]) + ")"
  raise "unsupported dimension expression"

-> shape_dim_show(e)
  s = "?"
  begin
    s = shape_ast_show(e)
  rescue err
    s = "?"
  if s.size > 2 && s.starts_with?("(") && s.ends_with?(")") && e.kind == :binop
    return s.slice(1, s.size - 2)
  s

-> shape_show(sh)
  if sh == nil
    return "an operand without dimensions"
  s = sh[0]
  i = 0
  while i < sh[1].size
    s = s + " " + shape_ast_show(sh[1][i])
    i += 1
  s

-> shape_eq(a, b)
  if a[0] != b[0] || a[1].size != b[1].size
    return false
  i = 0
  while i < a[1].size
    if !shape_ast_eq(a[1][i], b[1][i])
      return false
    i += 1
  true

-> shape_ids_into(e, out)
  e = shape_unparen(e)
  if e.kind == :id
    if !shape_wild?(e) && !out.include?(e.s)
      out.push(e.s)
    return
  i = 0
  while i < e.kids.size
    shape_ids_into(e.kids[i], out)
    i += 1

-> shape_app_ast(cname, args)
  f = ast(:id, cname, [])
  i = 0
  while i < args.size
    f = ast(:app, "", [f, args[i]])
    i += 1
  f

# The dimensions of a constant: its parameters in kernel order, which of them
# are dimensions, the shape of its fully applied value, and the names that
# stand for dimensions in those shapes.
+ ShapeSig
  ro :params, :dim, :result, :vars, :accepts
  # accepts[i]: whether parameter i can be handed an operand that carries a
  # shape. False for a dimension, a scalar or a hypothesis.
  -> new(@params, @dim, @result, @vars, @accepts)

  -> first_dim
    i = 0
    while i < @dim.size
      if @dim[i]
        return i
      i += 1
    -1

+ Elab
  ro :shape_types, :shape_sigs, :shape_ops, :shape_thms

  # ---- declarations ------------------------------------------------------------

  -> declare_shape_type(name, params, ty)
    @shape_types[name] = [params, ty]

  -> shape_type?(name)
    @shape_types.has_key?(name)

  -> shape_erased(sh)
    @shape_types[sh[0]][1]

  -> shape_checked(name, dims)
    want = @shape_types[name][0].size
    if dims.size != want
      raise name + " takes " + want.to_s + " dimension" + (want == 1 ? "" : "s") + ", got " + dims.size.to_s
    [name, dims]

  # The shape a type AST names, or nil when it is an ordinary type.
  -> shape_of_type(a)
    if a == nil || @shape_types.size == 0
      return nil
    if a.kind == :either
      return shape_of_type_expr(a.kids[0])
    if a.kind == :tid && @shape_types.has_key?(a.s)
      return shape_checked(a.s, [])
    if a.kind == :tapp && @shape_types.has_key?(a.s)
      dims = []
      i = 0
      while i < a.kids.size
        x = a.kids[i]
        if x.kind == :tid
          dims.push(ast(:id, x.s, []))
        elsif x.kind == :texpr
          dims.push(x.kids[0])
        else
          raise "expected a dimension of " + a.s
        i += 1
      return shape_checked(a.s, dims)
    nil

  -> shape_of_type_expr(e)
    if e == nil || @shape_types.size == 0
      return nil
    e = shape_unparen(e)
    if e.kind == :id && @shape_types.has_key?(e.s)
      return shape_checked(e.s, [])
    if e.kind == :app
      sp = e.spine
      if sp[0].kind == :id && @shape_types.has_key?(sp[0].s)
        return shape_checked(sp[0].s, sp[1])
    nil

  # Builds a signature from `[name, shape-or-nil]` parameters. Every identifier
  # in a dimension position that is not a constant stands for a dimension; a
  # parameter is a dimension parameter when its name is one of them.
  -> make_shape_sig(params, result, accepts = nil, var_names = nil)
    vars = {}
    if var_names != nil
      var_names.each -> (n)
        vars[n] = true
    else
      ids = []
      params.each -> (p)
        if p[1] != nil
          p[1][1].each -> (d)
            shape_ids_into(d, ids)
      if result != nil
        result[1].each -> (d)
          shape_ids_into(d, ids)
      own = {}
      params.each -> (p)
        own[p[0]] = true
      ids.each -> (n)
        if own.has_key?(n) || named_const(n) == nil
          vars[n] = true
    dim = bool[params.size]
    acc = bool[params.size]
    i = 0
    while i < params.size
      p = params[i]
      d = p[1] == nil && vars.has_key?(p[0])
      dim[i] = d
      acc[i] = p[1] != nil || (!d && (accepts == nil || accepts[i]))
      i += 1
    ShapeSig.new(params, dim, result, vars, acc)

  # Whether a parameter of this kernel type could be given a shaped operand
  # when its own annotation carries no shape: only a function or an unknown type.
  -> shape_accepting_type?(ty)
    t = resolve(ty)
    t.fun? || meta?(t) || t.tag == :v

  -> register_shape_sig(cname, sig)
    @shape_sigs[cname] = sig

  # `:= A * B`, `:= A†`, `:= A⁻¹`, `:= -A` or `:= 1` after a signature: the
  # notation that elaborates to the constant, with every dimension inferred.
  -> register_shape_notation(cname, e)
    sig = @shape_sigs[cname]
    e = shape_unparen(e)
    key = nil
    names = []
    if e.kind == :binop && e.kids[0].kind == :id && e.kids[1].kind == :id
      key = e.s
      names = [e.kids[0].s, e.kids[1].s]
    elsif e.kind == :unop && e.kids[0].kind == :id
      key = e.s
      names = [e.kids[0].s]
    elsif e.kind == :num
      key = "lit:" + e.s
    else
      raise "shape " + cname + ": the notation must be an operator applied to its parameters, or a numeral"
    idxs = u32[0]
    names.each -> (n)
      found = -1
      i = 0
      while i < sig.params.size
        if sig.params[i][0] == n && !sig.dim[i]
          found = i
        i += 1
      if found < 0
        raise "shape " + cname + ": " + n + " is not one of its operands"
      idxs.push(found)
    add_shape_op(key, cname, idxs)
    [key, idxs]

  -> add_shape_op(key, cname, idxs)
    if !@shape_ops.has_key?(key)
      @shape_ops[key] = []
    kept = []
    @shape_ops[key].each -> (c)
      if c[0] != cname
        kept.push(c)
    kept.push([cname, idxs])
    @shape_ops[key] = kept

  # ---- the shapes in scope --------------------------------------------------------

  # Shapes of the names a declaration binds, kept for its proof: tactics see
  # the goal's variables by name. The declaration's own binders come first and
  # keep their shapes; a name bound only by inner quantifiers has a shape when
  # all its annotations agree.
  -> begin_decl_shapes
    @decl_shapes = {}
    @decl_top = {}

  -> note_decl_shape(n, sh, top = false)
    if top
      @decl_top[n] = true
      if sh != nil
        @decl_shapes[n] = sh
      else
        @decl_shapes[n] = false
      return
    if @decl_top.has_key?(n)
      return
    if @decl_shapes.has_key?(n)
      old = @decl_shapes[n]
      if old == false || sh == nil || !shape_eq(old, sh)
        @decl_shapes[n] = false
    elsif sh != nil
      @decl_shapes[n] = sh

  -> decl_shape(n)
    if !@decl_shapes.has_key?(n)
      return nil
    sh = @decl_shapes[n]
    sh == false ? nil : sh

  -> shaped_const?(n)
    @shape_sigs.has_key?(n) && lookup_local(n) == nil

  -> shape_head?(e)
    e = shape_unparen(e)
    if e.kind == :app
      e = e.spine[0]
    e.kind == :id && @shape_types.has_key?(e.s)

  # ---- theorems ------------------------------------------------------------------

  -> register_shape_thm(name, sig)
    @shape_thms[name] = sig

  # The arguments of a theorem application with its dimension arguments filled
  # in: `mul_assoc A B C` for a theorem stated over `(A : Mat m n) (B : Mat n k)
  # (C : Mat k l)`. Dimensions are taken as written when no shaped argument
  # stands where a dimension or a hypothesis belongs.
  -> shape_thm_args(name, fixes, args)
    if !@shape_thms.has_key?(name)
      return args
    sig = @shape_thms[name]
    if sig.first_dim < 0
      return args
    reset
    fixes.each -> (p)
      push_local(p[0], p[1], decl_shape(p[0]))
    if !shape_dims_omitted?(sig, args)
      return args
    shape_apply_sig(name, sig, args, true, true)[0]

  # The shape of an expression, read off its syntax; nil when it has none.
  -> shape_of(e)
    if e == nil
      return nil
    e = shape_unparen(e)
    if e.kind == :id
      i = @locals.size - 1
      while i >= 0
        if @locals[i][0] == e.s
          return @lshapes[i]
        i -= 1
      if @shape_sigs.has_key?(e.s)
        sig = @shape_sigs[e.s]
        if sig.params.size == 0 && sig.result != nil
          return shape_subst(sig.result, sig.vars, {})
      return nil
    if e.kind == :ascribe
      return shape_of_type(e.ty)
    if e.kind == :app
      sp = e.spine
      if sp[0].kind == :id && shaped_const?(sp[0].s)
        return shape_apply(sp[0].s, sp[1], false)[1]
      return nil
    if e.kind == :binop && @shape_ops.has_key?(e.s)
      r = shape_operator(e.s, e.kids)
      return r == nil ? nil : r[1]
    if e.kind == :unop && @shape_ops.has_key?(e.s)
      r = shape_operator(e.s, e.kids)
      return r == nil ? nil : r[1]
    nil

  # ---- matching dimensions -----------------------------------------------------------

  -> shape_dim_match(pat, arg, vars, bind)
    pat = shape_unparen(pat)
    arg = shape_unparen(arg)
    if shape_wild?(arg) || shape_wild?(pat)
      return true
    if pat.kind == :id && vars.has_key?(pat.s)
      if bind.has_key?(pat.s) && !shape_wild?(bind[pat.s])
        return shape_ast_eq(bind[pat.s], arg)
      bind[pat.s] = arg
      return true
    if pat.kind != arg.kind || pat.s != arg.s || pat.kids.size != arg.kids.size
      return false
    i = 0
    while i < pat.kids.size
      if !shape_dim_match(pat.kids[i], arg.kids[i], vars, bind)
        return false
      i += 1
    true

  -> shape_dim_subst(pat, vars, bind)
    pat = shape_unparen(pat)
    if pat.kind == :id && vars.has_key?(pat.s)
      return bind.has_key?(pat.s) ? bind[pat.s] : shape_wild
    if pat.kids.size == 0
      return pat
    ks = []
    i = 0
    while i < pat.kids.size
      ks.push(shape_dim_subst(pat.kids[i], vars, bind))
      i += 1
    n = ast(pat.kind, pat.s, ks)
    n.binders = pat.binders
    n.ty = pat.ty
    n

  -> shape_subst(sh, vars, bind)
    dims = []
    i = 0
    while i < sh[1].size
      dims.push(shape_dim_subst(sh[1][i], vars, bind))
      i += 1
    [sh[0], dims]

  # Matches an operand's shape against a parameter's. Returns nil on success
  # and a description of the disagreement otherwise.
  -> shape_match(cname, pname, psh, ash, vars, bind)
    if psh[0] != ash[0]
      return cname + ": " + pname + " is " + shape_show(ash) + " but " + shape_show(shape_subst(psh, vars, bind)) + " is expected"
    i = 0
    while i < psh[1].size
      if !shape_dim_match(psh[1][i], ash[1][i], vars, bind)
        return "dimension mismatch in " + cname + ": " + pname + " is " + shape_show(ash) + " but " + shape_show(shape_subst(psh, vars, bind)) + " is expected"
      i += 1
    nil

  # ---- applying a shaped constant ---------------------------------------------------

  # Returns `[args, shape]`: the arguments in kernel order with every omitted
  # dimension filled in, and the shape of the application (nil unless it is
  # applied to exactly its parameters).
  #
  # The dimensions are omitted when, read as the full argument list, some
  # operand that carries a shape would stand where a dimension, a scalar or a
  # hypothesis belongs: a matrix is never one of those, so `cmat.mul A B` and
  # `cmat.mul n A B` cannot be confused. Written matrix dimensions are taken as
  # given. Finite indices, vectors and words also check explicit widths.
  -> shape_apply(cname, args, force_omitted)
    shape_apply_sig(cname, @shape_sigs[cname], args, force_omitted, false)

  # Only a declared index or an in-range literal may occupy a Fin slot.
  # Proof applications are checked separately by their kernel premise.
  -> check_index(cname, arg, expected, actual)
    operand = shape_unparen(arg)
    limit = shape_unparen(expected[1][0])
    if operand.kind == :num && limit.kind == :num
      if operand.s.to_i >= limit.s.to_i
        raise cname + ": index " + operand.s + " is outside " + shape_show(expected)
      return
    if operand.kind != :id || actual == nil
      raise cname + ": expected a bounded index of type " + shape_show(expected)

  # With `lenient`, a dimension the operands do not determine is left as `_`
  # for unification to solve; this is how a theorem is applied.
  -> shape_apply_sig(cname, sig, args, force_omitted, lenient)
    np = sig.params.size
    omitted = force_omitted || shape_dims_omitted?(sig, args)
    bind = {}
    if !omitted
      has_holes = false
      i = 0
      while i < np && i < args.size
        if sig.dim[i]
          if shape_wild?(args[i])
            has_holes = true
          else
            bind[sig.params[i][0]] = args[i]
        i += 1
      i = 0
      while i < np && i < args.size
        psh = sig.params[i][1]
        if psh != nil
          ash = shape_of(args[i])
          if ash != nil
            err = shape_match(cname, sig.params[i][0], psh, ash, sig.vars, bind)
            if err != nil && !lenient && (psh[0] == "Fin" || psh[0] == "NatVec" || psh[0] == "BitVec")
              raise err
          if !lenient && psh[0] == "Fin"
            check_index(cname, args[i], shape_subst(psh, sig.vars, bind), ash)
        i += 1
      out = args
      if has_holes
        out = []
        i = 0
        while i < args.size
          a = args[i]
          if i < np && sig.dim[i] && shape_wild?(a) && bind.has_key?(sig.params[i][0]) && !shape_wild?(bind[sig.params[i][0]])
            a = bind[sig.params[i][0]]
          out.push(a)
          i += 1
      res = nil
      if args.size == np && sig.result != nil
        res = shape_subst(sig.result, sig.vars, bind)
      return [out, res]
    # dimensions omitted: the arguments are the remaining parameters, in order
    slots = []
    j = 0
    last = -1
    i = 0
    while i < np
      if sig.dim[i]
        slots.push(nil)
      elsif j < args.size
        slots.push(args[j])
        last = i
        j += 1
      else
        slots.push(nil)
      i += 1
    i = 0
    while i < np
      psh = sig.params[i][1]
      if slots[i] != nil && psh != nil
        ash = shape_of(slots[i])
        if ash != nil
          err = shape_match(cname, sig.params[i][0], psh, ash, sig.vars, bind)
          if err != nil && !lenient
            raise err
        if !lenient && psh[0] == "Fin"
          check_index(cname, slots[i], shape_subst(psh, sig.vars, bind), ash)
      i += 1
    out = []
    i = 0
    while i <= last
      if sig.dim[i]
        pn = sig.params[i][0]
        if !bind.has_key?(pn) || shape_wild?(bind[pn])
          if !lenient
            raise "cannot infer the dimension " + pn + " of " + cname + "; give it explicitly, or annotate an operand as in (X : " + shape_hint(sig) + ")"
          out.push(shape_wild)
        else
          out.push(bind[pn])
      else
        out.push(slots[i])
      i += 1
    while j < args.size
      out.push(args[j])
      j += 1
    res = nil
    if out.size == np && sig.result != nil
      res = shape_subst(sig.result, sig.vars, bind)
    [out, res]

  -> shape_dims_omitted?(sig, args)
    if sig.first_dim < 0
      return false
    i = 0
    while i < sig.params.size && i < args.size
      if !sig.accepts[i] && shape_of(args[i]) != nil
        return true
      i += 1
    false

  -> shape_hint(sig)
    i = 0
    while i < sig.params.size
      if sig.params[i][1] != nil
        return shape_show(sig.params[i][1])
      i += 1
    "Mat m n"

  # ---- operators and literals ----------------------------------------------------------

  # `l * r`, `x†`, `x⁻¹`, `-x` on operands that carry dimensions: the
  # application of the constant declared for the operator, as `[ast, shape]`.
  # nil when no operand has a shape, so ordinary arithmetic applies.
  -> shape_operator(key, operands)
    cands = @shape_ops[key]
    shapes = []
    any = false
    i = 0
    while i < operands.size
      sh = shape_of(operands[i])
      shapes.push(sh)
      if sh != nil
        any = true
      i += 1
    if !any
      return nil
    # first the candidates whose parameters are shaped exactly like the operands;
    # then those where an operand without a shape stands for a shaped parameter
    ci = 0
    while ci < 2 * cands.size
      strict = ci < cands.size
      cname = cands[ci % cands.size][0]
      idxs = cands[ci % cands.size][1]
      sig = @shape_sigs[cname]
      ok = idxs.size == operands.size && lookup_local(cname) == nil
      i = 0
      while ok && i < idxs.size
        psh = sig.params[idxs[i]][1]
        if psh == nil
          ok = shapes[i] == nil
        elsif shapes[i] == nil
          ok = !strict
        else
          ok = shapes[i][0] == psh[0]
        i += 1
      if ok
        # operands in the constant's own parameter order
        ordered = []
        pi = 0
        while pi < sig.params.size
          i = 0
          while i < idxs.size
            if idxs[i] == pi
              ordered.push(operands[i])
            i += 1
          pi += 1
        r = shape_apply(cname, ordered, true)
        return [shape_app_ast(cname, r[0]), r[1]]
      ci += 1
    desc = shape_show(shapes[0])
    if shapes.size > 1
      desc = desc + " and " + shape_show(shapes[1])
    raise "no " + shape_op_name(key) + " is declared for " + desc

  -> shape_op_name(key)
    if key == "adj"
      return "†"
    if key == "inv"
      return "⁻¹"
    if key == "neg"
      return "unary -"
    key

  # `(1 : Mat n n)`: the constant declared for the numeral at that shape.
  -> shape_literal(text, sh)
    if sh == nil || !@shape_ops.has_key?("lit:" + text)
      return nil
    cands = @shape_ops["lit:" + text]
    ci = 0
    while ci < cands.size
      cname = cands[ci][0]
      sig = @shape_sigs[cname]
      if sig.result != nil && sig.result[0] == sh[0] && lookup_local(cname) == nil
        bind = {}
        ok = true
        i = 0
        while i < sh[1].size
          if !shape_dim_match(sig.result[1][i], sh[1][i], sig.vars, bind)
            ok = false
          i += 1
        args = []
        i = 0
        while ok && i < sig.params.size
          pn = sig.params[i][0]
          if !sig.dim[i] || !bind.has_key?(pn) || shape_wild?(bind[pn])
            ok = false
          else
            args.push(bind[pn])
          i += 1
        if ok
          return shape_app_ast(cname, args)
      ci += 1
    raise "no numeral " + text + " is declared for " + shape_show(sh)
