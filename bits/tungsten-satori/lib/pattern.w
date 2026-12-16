# Compiles pattern-matching definitions with structural recursion on one
# argument into recursor applications, then proves each equation by
# evaluation (both sides reduce to the same normal form).
#
#   def len : list α → ℕ
#     | [] => 0
#     | x :: xs => 1 + len xs
#
# Supported patterns: constructors applied to variables (`[]`, `x :: xs`,
# `node l v r`, `0`, `n + 1`, `succ n`), or a variable/`_` catch-all, in any
# position. Recursion is structural on the first position holding a
# constructor pattern; constructor patterns elsewhere become nested case
# splits (first matching equation wins).

+ PatternDef
  -> new(@s, @c)
    @k = @s.k
    @e = @s.elab
    @parameter_patterns = []
    @decreasing_step = nil

  -> fail(msg)
    raise "def " + @c.name + ": " + msg

  -> compile
    c = @c
    @e.reset
    if c.ty == nil
      fail("pattern definitions need a type")
    fty = @e.elab_type(c.ty)
    # Parameters before the colon become ordinary (variable) pattern arguments,
    # so recursive calls may change them (e.g. accumulators). Keep their binding
    # identity: an explicit parameter shadows even a global constructor name.
    if c.binders.size > 0
      ptys = []
      c.binders.each -> (b)
        ptys.push(@e.elab_type(b.ty))
      fty = ty_funs(ptys, fty)
      neweqs = []
      c.eqns.each -> (eq)
        pats = []
        c.binders.each -> (b)
          p = ast(:id, b.name, [])
          pats.push(p)
          @parameter_patterns.push(p)
        eq[0].each -> (q)
          pats.push(q)
        neweqs.push([pats, eq[1]])
      c.eqns = neweqs
      c.binders = []
    params = []
    nargs = c.eqns[0][0].size
    arg_tys = []
    t = fty
    i = 0
    while i < nargs
      if !t.fun?
        fail("too many patterns for the declared type")
      arg_tys.push(t.dom)
      t = t.cod
      i += 1
    res_ty = t
    c.eqns.each -> (eq)
      if eq[0].size != nargs
        fail("all equations need the same number of patterns")
    # recursion position
    r = -1
    i = 0
    while i < nargs && r < 0
      c.eqns.each -> (eq)
        if r < 0 && !var_pattern?(eq[0][i])
          r = i
      i += 1
    full_ty = fty
    i = params.size - 1
    while i >= 0
      full_ty = ty_fun(params[i].ty, full_ty)
      i -= 1
    if r < 0
      # no recursion: a single equation of variables is an ordinary definition
      if c.eqns.size != 1
        fail("overlapping variable patterns")
      return compile_simple(params, arg_tys, res_ty, full_ty)
    rty = arg_tys[r]
    others = u32[0]
    i = 0
    while i < nargs
      if i != r
        others.push(i)
      i += 1
    other_tys = []
    others.each -> (oi)
      other_tys.push(arg_tys[oi])
    motive = ty_funs(other_tys, res_ty)
    ctors = ctor_table(rty)
    # placeholder for recursive calls: params → args → result
    fvar = mk_var("§rec§" + c.name, full_ty)
    cases = []
    ctors.each -> (ct)
      cases.push(build_case(ct, r, others, other_tys, motive, fvar, params, arg_tys, rty))
    if @decreasing_step != nil
      return compile_decreasing(fvar, cases[0], res_ty)
    rec_c = recursor(rty, motive, cases.size)
    # name := λ params, λ args, rec cases a_r a_others
    avs = []
    i = 0
    while i < nargs
      avs.push(mk_var("a" + i.to_s, arg_tys[i]))
      i += 1
    body = mk_app(mk_apps(rec_c, cases), avs[r])
    others.each -> (oi)
      body = mk_app(body, avs[oi])
    lam = mk_lams(params + avs, body)
    lam = @e.fix_lits(lam)
    @e.check(lam)
    @s.define_const(c.name, lam)
    prove_equations(params, arg_tys, nargs)

  -> compile_simple(params, arg_tys, res_ty, full_ty)
    eq = @c.eqns[0]
    @e.reset
    vs = []
    i = 0
    while i < eq[0].size
      nm = eq[0][i].s
      if eq[0][i].kind == :hole
        nm = "_" + i.to_s
      v = mk_var(nm, arg_tys[i])
      vs.push(v)
      i += 1
    params.each -> (p)
      @e.push_local(p.name, p)
    vs.each -> (v)
      @e.push_local(v.name, v)
    body = @e.elab(eq[1])
    @e.unify(@e.tyof(body), res_ty)
    body = @e.finalize(body, false)
    lam = mk_lams(params + vs, body)
    @e.check(lam)
    @s.define_const(@c.name, lam)
    prove_equations(params, arg_tys, eq[0].size)

  -> var_pattern?(p)
    @parameter_patterns.include?(p) || p.kind == :hole || (p.kind == :id && !@k.has_const?(p.s) && !@k.ctor_of.has_key?(p.s))

  # [ctor-name, arg types (instantiated)] for the recursion type
  -> ctor_table(ty)
    if ty.tag == :c && ty.name == "nat"
      return [["zero", []], ["succ", [ty_nat]]]
    info = @k.inductive_of_type(ty)
    if info == nil
      fail("cannot recurse on type " + ty_show(ty))
    m = {}
    i = 0
    while i < info.params.size
      m[info.params[i]] = ty.args[i]
      i += 1
    out = []
    info.ctors.each -> (c)
      args = []
      c[1].each -> (a)
        args.push(ty_subst(a, m))
      out.push([c[0], args])
    out

  -> recursor(ty, motive, ncases)
    if ty.tag == :c && ty.name == "nat"
      return mk_const_raw("nat_rec", ty_funs([motive, ty_funs([ty_nat, motive], motive), ty_nat], motive))
    info = @k.inductive_of_type(ty)
    g = @k.const_type(info.rec_name)
    m = {}
    i = 0
    while i < info.params.size
      m[info.params[i]] = ty.args[i]
      i += 1
    # result type variable of the recursor is the last codomain
    rt = g
    while rt.fun?
      rt = rt.cod
    m[rt.name] = motive
    mk_const_raw(info.rec_name, ty_subst(g, m))

  # Which ctor does pattern p (at the recursion position) denote? Returns
  # [ctor_name, [var names]] or nil for a variable pattern.
  -> classify(p, rty)
    if @parameter_patterns.include?(p) || p.kind == :hole || (p.kind == :id && !@k.ctor_of.has_key?(p.s) && !(p.s == "zero" && rty.name == "nat"))
      return nil
    if rty.name == "nat"
      if p.kind == :num && p.s == "0"
        return ["zero", []]
      if p.kind == :binop && p.s == "+" && p.kids[1].kind == :num && p.kids[1].s == "1" && p.kids[0].kind == :id
        return ["succ", [p.kids[0].s]]
      if p.kind == :app && p.kids[0].kind == :id && p.kids[0].s == "succ" && p.kids[1].kind == :id
        return ["succ", [p.kids[1].s]]
      if p.kind == :id && p.s == "zero"
        return ["zero", []]
      fail("unsupported ℕ pattern (use 0, n + 1 or succ n)")
    if p.kind == :list && p.kids.size == 0
      return ["nil", []]
    if p.kind == :binop && p.s == "::"
      return ["cons", [pat_var(p.kids[0]), pat_var(p.kids[1])]]
    if p.kind == :id
      return [p.s, []]
    if p.kind == :app
      sp = @e.ast_spine(p)
      names = []
      sp[1].each -> (a)
        names.push(pat_var(a))
      return [sp[0].s, names]
    fail("unsupported pattern")

  -> pat_var(a)
    if a.kind == :hole
      return "_"
    if a.kind != :id
      fail("nested patterns are not supported; use a variable")
    a.s

  # The case for constructor `ct` at the recursion position r. Equations compatible
  # with ct (constructor ct or a variable at r) are kept in order. The remaining
  # positions and the constructor's own arguments form a pattern matrix that
  # match_tree compiles to nested (non-recursive) recursor applications; patterns may
  # nest (x :: y :: ys, (a, b), succ (succ n), [a, b]); the first matching equation wins.
  -> build_case(ct, r, others, other_tys, motive, fvar, params, arg_tys, rty)
    cname = ct[0]
    cargs = ct[1]
    eqs = []
    @c.eqns.each -> (eq)
      cl = classify_args(eq[0][r], rty)
      if cl == nil || cl[0] == cname
        eqs.push(eq)
    if eqs.size == 0
      fail("missing case for constructor " + cname)
    first_cl = classify_args(eqs[0][0][r], rty)
    ys = []
    i = 0
    while i < cargs.size
      nm = "y" + i.to_s
      if first_cl != nil && i < first_cl[1].size && first_cl[1][i].kind == :id && var_pattern?(first_cl[1][i])
        nm = first_cl[1][i].s
      ys.push(mk_var(nm, cargs[i]))
      i += 1
    ihs = []
    rec_idx = u32[0]
    i = 0
    while i < cargs.size
      if ty_eq(cargs[i], rty)
        ihs.push(mk_var("§ih" + i.to_s, motive))
        rec_idx.push(i)
      i += 1
    ovs = []
    j = 0
    while j < others.size
      nm = "§o" + j.to_s
      pat = eqs[0][0][others[j]]
      if eqs.size == 1 && pat.kind == :id
        nm = pat.s
      ovs.push(mk_var(nm, arg_tys[others[j]]))
      j += 1
    whole = mk_apps(mk_const_raw(cname_const(cname), ty_funs(cargs, rty)), ys)
    if cname == "zero"
      whole = mk_nat(0)
    # columns: the other argument positions, then the constructor's arguments
    cols = []
    ctys = []
    ovs.each -> (o)
      cols.push(o)
      ctys.push(o.ty)
    ys.each -> (y)
      cols.push(y)
      ctys.push(y.ty)
    rows = []
    envs = []
    eqs.each -> (eq)
      row = []
      others.each -> (oi)
        row.push(eq[0][oi])
      env = []
      cl = classify_args(eq[0][r], rty)
      if cl == nil
        pr = eq[0][r]
        if pr.kind == :id
          env.push([pr.s, whole])
        k = 0
        while k < ys.size
          row.push(ast(:hole, "_", []))
          k += 1
      else
        k = 0
        while k < ys.size
          if k < cl[1].size
            row.push(cl[1][k])
          else
            row.push(ast(:hole, "_", []))
          k += 1
      rows.push(row)
      envs.push(env)
    split = bool[cols.size]
    body = match_tree(eqs, rows, envs, cols, ctys, split, fvar, params, motive, other_tys, 0)
    # replace recursive calls  F params.. args..  with  ih_j others..
    original = body
    body = replace_rec(body, fvar, params, r, others, ys, rec_idx, ihs)
    if tm_free_in?(fvar, body)
      if rty == ty_nat && cname == "succ" && others.empty?() && params.empty?() && @c.eqns.size == 2
        @decreasing_step = [ys[0], original]
        return nil
      fail("recursive call is not structural: recurse on a direct constructor argument (a call on a nested sub-pattern such as rest in x :: y :: rest needs a helper function)")
    inner = mk_lams(ovs, body)
    mk_lams(ys + ihs, inner)

  # A unary natural equation can read several earlier values. Compile it
  # through the proved history table, retaining the normal structural path
  # for direct predecessor calls. Validate all decreases before publication.
  -> compile_decreasing(fvar, base, result)
    n = @decreasing_step[0]
    body = @s.d.beta_norm_term(@decreasing_step[1])
    step = mk_lams([n, fvar], body)
    ty = ty_funs([result, type_of(step)], fvar.ty)
    fold = mk_apps(@k.mk_const("wf.fold", ty), [base, step])
    @e.check(fold)
    rules = ["wf.next", "wf.previous"].map -> (name)
      th = @s.theorems[name]
      subst = {}
      subst[tm_tyvars(th.concl)[0]] = result
      @k.spec(step, @k.spec(base, @k.inst_type(th, subst)))
    next_value = @s.d.beta_norm_thm(@k.spec(n, rules[0]))
    calls = {}
    check_decreases(body, fvar, n, rules[1], calls)
    definition = @s.define_const(@c.name, fold)
    replace = earlier_values(body, fvar, calls, definition)
    successor = @k.spec(n, @s.lemma_at("succ_eq_add_one", ty_nat))
    name = definition.concl.a.b
    start = @s.d.ap_thm(definition, successor.concl.a.b)
    equation = @k.trans(@k.trans(start, next_value), replace)
    pat = @c.eqns[1][0][0]
    if pat.kind == :binop
      equation = @k.trans(@k.sym(@s.d.ap_term(name, successor)), equation)
    zero = @s.eq_by_compute(mk_app(name, mk_nat(0)), base)
    eqns = [zero, @k.gen(n, equation)]
    eqns.each_with_index -> (th, i)
      @s.add_theorem(@c.name + ".eq_" + (i + 1).to_s, th)
      @s.add_simp_thm(@c.name, th)
    @s.set_eqns(@c.name, eqns)

  -> check_decreases(t, fvar, n, previous, calls)
    if !tm_free_in?(fvar, t)
      return
    if t.tag != :app
      fail("recursive call must supply a decreasing natural argument")
    if tm_eq(t.a, fvar)
      j = t.b
      if tm_free_in?(fvar, j)
        fail("recursive call in a decrease obligation")
      rule = @k.spec(n, @k.spec(j, previous))
      bound = rule.concl.a.b
      begin
        proof = Prover.new(@s).omega_proof(Goal.new([[n.name, n]], [], bound), [])
      rescue _miss
        fail("recursive call is not structural and cannot prove " + tm_show(bound))
      calls[tm_key(t)] = @k.mp(rule, proof)
      return
    check_decreases(t.a, fvar, n, previous, calls)
    check_decreases(t.b, fvar, n, previous, calls)

  -> earlier_values(t, fvar, calls, definition)
    if !tm_free_in?(fvar, t)
      return @k.refl(t)
    if tm_eq(t.a, fvar)
      return @k.trans(calls[tm_key(t)], @s.d.ap_thm(@k.sym(definition), t.b))
    @k.mk_comb(earlier_values(t.a, fvar, calls, definition), earlier_values(t.b, fvar, calls, definition))

  # Compile the pattern matrix: rows[k][c] is equation k's pattern for column c (term
  # cols[c] of type ctys[c]); split[c] marks columns already decomposed.
  -> match_tree(eqs, rows, envs, cols, ctys, split, fvar, params, motive, other_tys, depth)
    if eqs.size == 0
      fail("missing case in a nested pattern")
    res_ty = arg_tys_res(motive, other_tys)
    row = rows[0]
    col = -1
    c = 0
    while c < cols.size && col < 0
      if !split[c] && classify_args(row[c], ctys[c]) != nil
        col = c
      c += 1
    if col < 0
      return match_leaf(eqs[0], row, envs[0], cols, split, fvar, params, res_ty)
    cty = ctys[col]
    cases = []
    ctor_table(cty).each -> (ct)
      zs = []
      zihs = []
      i = 0
      while i < ct[1].size
        zs.push(mk_var("§z" + depth.to_s + "_" + i.to_s, ct[1][i]))
        if ty_eq(ct[1][i], cty)
          zihs.push(mk_var("§zih" + depth.to_s + "_" + i.to_s, res_ty))
        i += 1
      whole = mk_apps(mk_const_raw(cname_const(ct[0]), ty_funs(ct[1], cty)), zs)
      if ct[0] == "zero"
        whole = mk_nat(0)
      eqs2 = []
      rows2 = []
      envs2 = []
      k = 0
      while k < eqs.size
        p = rows[k][col]
        cl = classify_args(p, cty)
        if cl == nil || cl[0] == ct[0]
          env = []
          envs[k].each -> (bb)
            env.push(bb)
          nrow = []
          rows[k].each -> (q)
            nrow.push(q)
          if cl == nil
            if p.kind == :id
              env.push([p.s, whole])
            i = 0
            while i < zs.size
              nrow.push(ast(:hole, "_", []))
              i += 1
          else
            i = 0
            while i < zs.size
              if i < cl[1].size
                nrow.push(cl[1][i])
              else
                nrow.push(ast(:hole, "_", []))
              i += 1
          eqs2.push(eqs[k])
          rows2.push(nrow)
          envs2.push(env)
        k += 1
      cols2 = []
      ctys2 = []
      split2 = bool[cols.size + zs.size]
      j = 0
      while j < cols.size
        cols2.push(cols[j])
        ctys2.push(ctys[j])
        split2[j] = split[j] || j == col
        j += 1
      i = 0
      while i < zs.size
        cols2.push(zs[i])
        ctys2.push(ct[1][i])
        i += 1
      sub = match_tree(eqs2, rows2, envs2, cols2, ctys2, split2, fvar, params, motive, other_tys, depth + 1)
      cases.push(mk_lams(zs + zihs, sub))
    rec2 = recursor(cty, res_ty, cases.size)
    mk_app(mk_apps(rec2, cases), cols[col])

  -> match_leaf(eq, row, env, cols, split, fvar, params, res_ty)
    @e.reset
    params.each -> (p)
      @e.push_local(p.name, p)
    @e.push_local(@c.name, fvar)
    env.each -> (b)
      @e.push_local(b[0], b[1])
    j = 0
    while j < cols.size
      if !split[j]
        p = row[j]
        if p.kind == :id
          @e.push_local(p.s, cols[j])
      j += 1
    body = @e.elab(eq[1])
    @e.unify(@e.tyof(body), res_ty)
    @e.finalize(body, false)

  # Like classify, but returns the argument patterns themselves (which may nest):
  # nil for a variable or `_`, else [constructor name, [argument patterns]].
  -> classify_args(p, rty)
    if @parameter_patterns.include?(p) || p.kind == :hole || (p.kind == :id && !@k.ctor_of.has_key?(p.s) && !(p.s == "zero" && rty.tag == :c && rty.name == "nat"))
      return nil
    if rty.tag == :c && rty.name == "nat"
      if p.kind == :num
        v = p.s.to_i
        if v == 0
          return ["zero", []]
        return ["succ", [ast(:num, (v - 1).to_s, [])]]
      if p.kind == :binop && p.s == "+" && p.kids[1].kind == :num
        v = p.kids[1].s.to_i
        if v == 1
          return ["succ", [p.kids[0]]]
        if v > 1
          return ["succ", [ast(:binop, "+", [p.kids[0], ast(:num, (v - 1).to_s, [])])]]
      if p.kind == :app && p.kids[0].kind == :id && p.kids[0].s == "succ"
        return ["succ", [p.kids[1]]]
      if p.kind == :id && p.s == "zero"
        return ["zero", []]
      fail("unsupported ℕ pattern (use 0, n + 1, succ n or a literal)")
    if p.kind == :list
      if p.kids.size == 0
        return ["nil", []]
      return ["cons", [p.kids[0], ast(:list, "", arr_sub(p.kids, 1, p.kids.size - 1))]]
    if p.kind == :binop && p.s == "::"
      return ["cons", [p.kids[0], p.kids[1]]]
    if p.kind == :tuple && p.kids.size == 2
      return ["pair", [p.kids[0], p.kids[1]]]
    if p.kind == :id
      return [p.s, []]
    if p.kind == :app
      sp = @e.ast_spine(p)
      return [sp[0].s, sp[1]]
    fail("unsupported pattern")

  -> cname_const(n)
    n

  -> arg_tys_res(motive, other_tys)
    t = motive
    other_tys.each -> (x)
      t = t.cod
    t

  -> replace_rec(t, fvar, params, r, others, ys, rec_idx, ihs)
    sp = strip_app(t)
    h = sp[0]
    if h.tag == :var && h.name == fvar.name
      args = sp[1]
      np = params.size
      if args.size >= np + 1 + others.size || args.size >= np + r + 1
        target = args[np + r]
        k = 0
        while k < rec_idx.size
          if tm_eq(target, ys[rec_idx[k]])
            res = ihs[k]
            others.each -> (oi)
              if np + oi < args.size
                res = mk_app_raw(res, replace_rec(args[np + oi], fvar, params, r, others, ys, rec_idx, ihs))
            extra = np + others.size + 1
            while extra < args.size
              res = mk_app_raw(res, replace_rec(args[extra], fvar, params, r, others, ys, rec_idx, ihs))
              extra += 1
            return res
          k += 1
      return t
    case t.tag
    when :app
      mk_app_raw(replace_rec(t.a, fvar, params, r, others, ys, rec_idx, ihs), replace_rec(t.b, fvar, params, r, others, ys, rec_idx, ihs))
    when :lam
      mk_lam_raw(t.name, t.ty, replace_rec(t.b, fvar, params, r, others, ys, rec_idx, ihs))
    else
      t

  # Each equation  ∀ vars, name params pats = rhs  holds by evaluation.
  -> prove_equations(params, arg_tys, nargs)
    name = @c.name
    const = mk_const_raw(name, @k.const_type(name))
    out = []
    idx = 0
    @c.eqns.each -> (eq)
      @e.reset
      @e.allow_auto = true
      # Keep the definition's declared type variables rigid. Freshening this
      # constant would let numeric literals specialize its equations to ℕ.
      @e.push_local(name, const)
      params.each -> (p)
        @e.push_local(p.name, p)
      eq[0].each_with_index -> (p, i)
        if @parameter_patterns.include?(p)
          @e.push_local(p.s, mk_var(p.s, arg_tys[i]))
      pnames = []
      eq[0].each -> (p)
        pat_names(p, pnames)
      @e.set_auto_names(pnames)
      lhs_ast = ast(:id, name, [])
      params.each -> (p)
        lhs_ast = ast(:app, "", [lhs_ast, ast(:id, p.name, [])])
      eq[0].each -> (p)
        lhs_ast = ast(:app, "", [lhs_ast, pat_to_expr(p)])
      lhs = @e.elab(lhs_ast)
      rhs = @e.elab(eq[1])
      @e.unify(@e.tyof(lhs), @e.tyof(rhs))
      @e.allow_auto = false
      @e.clear_auto_names
      eqn = @e.app2("=", lhs, rhs)
      eqn = @e.finalize(eqn, true)
      @e.check(eqn)
      e2 = dest_binop(eqn, "=")
      th = nil
      begin
        th = @s.eq_by_compute(e2[0], e2[1])
      rescue err
        # a catch-all equation after more specific ones (| xs => …) holds only on the
        # inputs the earlier equations miss, so it is not an unconditional lemma: skip it
        if idx == 0 || !has_var_column?(eq)
          raise err
        th = nil
      idx += 1
      if th != nil
        vars = params + tm_frees(eqn).select ->(v) !params_has?(params, v)
        thg = @s.d.gen_all(vars, th)
        @s.add_theorem(name + ".eq_" + idx.to_s, thg)
        out.push(thg)
    @s.set_eqns(name, out)
    out.each -> (t)
      @s.add_simp_thm(name, t)
    out

  # does some argument of this equation use a variable or `_` pattern?
  -> has_var_column?(eq)
    eq[0].each -> (p)
      if p.kind == :hole || (p.kind == :id && var_pattern?(p))
        return true
    false

  # variable names bound by a pattern (identifiers that are not constructors or constants)
  -> pat_names(p, out)
    if p.kind == :id
      if var_pattern?(p)
        out.push(p.s)
      return out
    if p.kids != nil
      p.kids.each -> (q)
        pat_names(q, out)
    out

  -> pat_to_expr(p)
    if p.kind == :hole
      @hc = (@hc || 0) + 1
      return ast(:id, "hole" + @hc.to_s, [])
    p

-> params_has?(params, v)
  params.each -> (p)
    if p.name == v.name && ty_eq(p.ty, v.ty)
      return true
  false

# Compiles structural mutual recursion blocks (`mutual ...`) on ℕ, `list α`, or
# any inductive type by desugaring K definitions into a single tuple-returning
# recursor application plus projection wrappers, then proving every original
# defining equation by kernel evaluation (zero kernel change).
+ MutualDef
  -> new(@s, @c)
    @k = @s.k
    @e = @s.elab

  -> fail(msg)
    raise "mutual: " + msg

  -> tuple_ty(tys)
    acc = tys[tys.size - 1]
    i = tys.size - 2
    while i >= 0
      acc = ty_con("prod", [tys[i], acc])
      i -= 1
    acc

  -> mk_tuple(tms)
    acc = tms[tms.size - 1]
    i = tms.size - 2
    while i >= 0
      ta = type_of(tms[i])
      tb = type_of(acc)
      pc = mk_const_raw("pair", ty_funs([ta, tb], ty_con("prod", [ta, tb])))
      acc = mk_app_raw(mk_app_raw(pc, tms[i]), acc)
      i -= 1
    acc

  -> proj_tuple(tm, idx, k, tys)
    cur = tm
    cur_ty = tuple_ty(tys)
    i = 0
    while i < idx
      b = cur_ty.args[1]
      sc = mk_const_raw("snd", ty_fun(cur_ty, b))
      cur = mk_app_raw(sc, cur)
      cur_ty = b
      i += 1
    if idx < k - 1
      a = cur_ty.args[0]
      fc = mk_const_raw("fst", ty_fun(cur_ty, a))
      cur = mk_app_raw(fc, cur)
    cur

  -> var_pat?(p, param_pats)
    param_pats.include?(p) || p.kind == :hole || (p.kind == :id && !@k.has_const?(p.s) && !@k.ctor_of.has_key?(p.s))

  -> ctor_table(ty)
    if ty.tag == :c && ty.name == "nat"
      return [["zero", []], ["succ", [ty_nat]]]
    info = @k.inductive_of_type(ty)
    if info == nil
      fail("cannot recurse on type " + ty_show(ty))
    m = {}
    i = 0
    while i < info.params.size
      m[info.params[i]] = ty.args[i]
      i += 1
    out = []
    info.ctors.each -> (c)
      args = []
      c[1].each -> (a)
        args.push(ty_subst(a, m))
      out.push([c[0], args])
    out

  -> recursor(ty, motive)
    if ty.tag == :c && ty.name == "nat"
      return mk_const_raw("nat_rec", ty_funs([motive, ty_funs([ty_nat, motive], motive), ty_nat], motive))
    info = @k.inductive_of_type(ty)
    g = @k.const_type(info.rec_name)
    m = {}
    i = 0
    while i < info.params.size
      m[info.params[i]] = ty.args[i]
      i += 1
    rt = g
    while rt.fun?
      rt = rt.cod
    m[rt.name] = motive
    mk_const_raw(info.rec_name, ty_subst(g, m))

  -> classify_args(p, rty, param_pats)
    if param_pats.include?(p) || p.kind == :hole || (p.kind == :id && !@k.ctor_of.has_key?(p.s) && !(p.s == "zero" && rty.tag == :c && rty.name == "nat"))
      return nil
    if rty.tag == :c && rty.name == "nat"
      if p.kind == :num
        v = p.s.to_i
        if v == 0
          return ["zero", []]
        return ["succ", [ast(:num, (v - 1).to_s, [])]]
      if p.kind == :binop && p.s == "+" && p.kids[1].kind == :num
        v = p.kids[1].s.to_i
        if v == 1
          return ["succ", [p.kids[0]]]
        if v > 1
          return ["succ", [ast(:binop, "+", [p.kids[0], ast(:num, (v - 1).to_s, [])])]]
      if p.kind == :app && p.kids[0].kind == :id && p.kids[0].s == "succ"
        return ["succ", [p.kids[1]]]
      if p.kind == :id && p.s == "zero"
        return ["zero", []]
      fail("unsupported ℕ pattern (use 0, n + 1, succ n or a literal)")
    if p.kind == :list
      if p.kids.size == 0
        return ["nil", []]
      return ["cons", [p.kids[0], ast(:list, "", arr_sub(p.kids, 1, p.kids.size - 1))]]
    if p.kind == :binop && p.s == "::"
      return ["cons", [p.kids[0], p.kids[1]]]
    if p.kind == :tuple && p.kids.size == 2
      return ["pair", [p.kids[0], p.kids[1]]]
    if p.kind == :id
      return [p.s, []]
    if p.kind == :app
      sp = @e.ast_spine(p)
      return [sp[0].s, sp[1]]
    fail("unsupported pattern")

  -> arg_tys_res(motive, other_tys)
    t = motive
    other_tys.each -> (_)
      t = t.cod
    t

  -> compile
    defs = @c.sub_cmds
    if defs == nil || defs.size == 0
      fail("empty mutual block")
    if defs.size == 1
      dc = defs[0]
      if @c.is_private
        dc.is_private = true
      return @s.exec(dc)
    k = defs.size
    raw_names = []
    full_names = []
    ftys = []
    arg_tys_list = []
    res_tys = []
    nargs_list = []
    param_pats_list = []
    rs = []
    others_list = []
    other_tys_list = []
    motives = []
    rty = nil
    fi = 0
    while fi < k
      dc = defs[fi]
      if dc.kind != :def || dc.eqns.size == 0 || dc.ty == nil
        fail("every entry in a mutual block must be a typed pattern definition")
      raw_nm = dc.name
      full_nm = @s.resolve_decl_name(raw_nm, dc.is_private || @c.is_private)
      dc.name = full_nm
      raw_names.push(raw_nm)
      full_names.push(full_nm)
      @e.reset
      fty = @e.elab_type(dc.ty)
      ppats = []
      if dc.binders.size > 0
        ptys = []
        dc.binders.each -> (b)
          ptys.push(@e.elab_type(b.ty))
        fty = ty_funs(ptys, fty)
        neweqs = []
        dc.eqns.each -> (eq)
          pats = []
          dc.binders.each -> (b)
            p = ast(:id, b.name, [])
            pats.push(p)
            ppats.push(p)
          eq[0].each -> (q)
            pats.push(q)
          neweqs.push([pats, eq[1]])
        dc.eqns = neweqs
        dc.binders = []
      nargs = dc.eqns[0][0].size
      arg_tys = []
      t = fty
      i = 0
      while i < nargs
        if !t.fun?
          fail(full_nm + ": too many patterns for declared type")
        arg_tys.push(t.dom)
        t = t.cod
        i += 1
      res_ty = t
      dc.eqns.each -> (eq)
        if eq[0].size != nargs
          fail(full_nm + ": all equations need the same number of patterns")
      r = -1
      i = 0
      while i < nargs && r < 0
        dc.eqns.each -> (eq)
          if r < 0 && !var_pat?(eq[0][i], ppats)
            r = i
        i += 1
      if r < 0
        fail(full_nm + ": needs a structural recursion pattern (e.g. 0 / n + 1 or [] / x :: xs)")
      rty_i = arg_tys[r]
      if rty == nil
        rty = rty_i
      elsif !ty_eq(rty, rty_i)
        fail("all mutually recursive functions must recurse on the same type (" + ty_show(rty) + " vs " + ty_show(rty_i) + ")")
      others = u32[0]
      other_tys = []
      i = 0
      while i < nargs
        if i != r
          others.push(i)
          other_tys.push(arg_tys[i])
        i += 1
      ftys.push(fty)
      arg_tys_list.push(arg_tys)
      res_tys.push(res_ty)
      nargs_list.push(nargs)
      param_pats_list.push(ppats)
      rs.push(r)
      others_list.push(others)
      other_tys_list.push(other_tys)
      motives.push(ty_funs(other_tys, res_ty))
      fi += 1
    comb_motive = tuple_ty(motives)
    fvars = []
    fi = 0
    while fi < k
      fvars.push(mk_var("§mrec§" + fi.to_s + "§" + full_names[fi], ftys[fi]))
      fi += 1
    ctors = ctor_table(rty)
    cases = []
    ctors.each -> (ct)
      cname = ct[0]
      cargs = ct[1]
      ys = []
      i = 0
      while i < cargs.size
        ys.push(mk_var("§my" + i.to_s, cargs[i]))
        i += 1
      ihs = []
      rec_idx = u32[0]
      i = 0
      while i < cargs.size
        if ty_eq(cargs[i], rty)
          ihs.push(mk_var("§mih" + i.to_s, comb_motive))
          rec_idx.push(i)
        i += 1
      whole = cname == "zero" ? mk_nat(0) : mk_apps(mk_const_raw(cname, ty_funs(cargs, rty)), ys)
      comps = []
      fi = 0
      while fi < k
        dc = defs[fi]
        r = rs[fi]
        others = others_list[fi]
        other_tys = other_tys_list[fi]
        arg_tys = arg_tys_list[fi]
        ppats = param_pats_list[fi]
        eqs = []
        dc.eqns.each -> (eq)
          cl = classify_args(eq[0][r], rty, ppats)
          if cl == nil || cl[0] == cname
            eqs.push(eq)
        if eqs.size == 0
          fail("missing case for constructor " + cname + " in " + full_names[fi])
        ovs = []
        j = 0
        while j < others.size
          nm = "§mo" + fi.to_s + "_" + j.to_s
          pat = eqs[0][0][others[j]]
          if eqs.size == 1 && pat.kind == :id
            nm = pat.s
          ovs.push(mk_var(nm, arg_tys[others[j]]))
          j += 1
        cols = []
        ctys = []
        ovs.each -> (o)
          cols.push(o)
          ctys.push(o.ty)
        ys.each -> (y)
          cols.push(y)
          ctys.push(y.ty)
        rows = []
        envs = []
        eqs.each -> (eq)
          row = []
          others.each -> (oi)
            row.push(eq[0][oi])
          env = []
          cl = classify_args(eq[0][r], rty, ppats)
          if cl == nil
            pr = eq[0][r]
            if pr.kind == :id
              env.push([pr.s, whole])
            ci = 0
            while ci < ys.size
              row.push(ast(:hole, "_", []))
              ci += 1
          else
            ci = 0
            while ci < ys.size
              if ci < cl[1].size
                row.push(cl[1][ci])
              else
                row.push(ast(:hole, "_", []))
              ci += 1
          rows.push(row)
          envs.push(env)
        split = bool[cols.size]
        body = mutual_match_tree(eqs, rows, envs, cols, ctys, split, ppats, raw_names, full_names, fvars, motives[fi], other_tys, 0)
        body = replace_mutual_rec(body, fvars, rs, others_list, motives, ys, rec_idx, ihs)
        mj = 0
        while mj < k
          if tm_free_in?(fvars[mj], body)
            fail(full_names[fi] + ": mutual recursive call to " + raw_names[mj] + " is not structural (recurse on a direct constructor argument)")
          mj += 1
        comps.push(mk_lams(ovs, body))
        fi += 1
      cases.push(mk_lams(ys + ihs, mk_tuple(comps)))
    comb_name = "__mutual." + full_names[0]
    rec_c = recursor(rty, comb_motive)
    rv = mk_var("§mr", rty)
    comb_lam = @e.fix_lits(mk_lam(rv, mk_app(mk_apps(rec_c, cases), rv)))
    @e.check(comb_lam)
    @s.define_const(comb_name, comb_lam)
    comb_c = mk_const_raw(comb_name, ty_fun(rty, comb_motive))
    fi = 0
    while fi < k
      arg_tys = arg_tys_list[fi]
      r = rs[fi]
      others = others_list[fi]
      avs = []
      i = 0
      while i < nargs_list[fi]
        avs.push(mk_var("a" + i.to_s, arg_tys[i]))
        i += 1
      proj = proj_tuple(mk_app(comb_c, avs[r]), fi, k, motives)
      wbody = proj
      others.each -> (oi)
        wbody = mk_app(wbody, avs[oi])
      wlam = @e.fix_lits(mk_lams(avs, wbody))
      @e.check(wlam)
      @s.define_const(full_names[fi], wlam)
      fi += 1
    # Prove and register every original defining equation for each mutual function
    consts = []
    fi = 0
    while fi < k
      consts.push(mk_const_raw(full_names[fi], @k.const_type(full_names[fi])))
      fi += 1
    fi = 0
    while fi < k
      prove_mutual_eqns(defs[fi], full_names[fi], arg_tys_list[fi], param_pats_list[fi], raw_names, full_names, consts)
      fi += 1
    full_names

  -> mutual_match_tree(eqs, rows, envs, cols, ctys, split, ppats, raw_names, full_names, fvars, motive, other_tys, depth)
    if eqs.size == 0
      fail("missing case in a nested pattern")
    res_ty = arg_tys_res(motive, other_tys)
    row = rows[0]
    col = -1
    c = 0
    while c < cols.size && col < 0
      if !split[c] && classify_args(row[c], ctys[c], ppats) != nil
        col = c
      c += 1
    if col < 0
      return mutual_match_leaf(eqs[0], row, envs[0], cols, split, raw_names, full_names, fvars, res_ty)
    cty = ctys[col]
    cases = []
    ctor_table(cty).each -> (ct)
      zs = []
      zihs = []
      i = 0
      while i < ct[1].size
        zs.push(mk_var("§mz" + depth.to_s + "_" + i.to_s, ct[1][i]))
        if ty_eq(ct[1][i], cty)
          zihs.push(mk_var("§mzih" + depth.to_s + "_" + i.to_s, res_ty))
        i += 1
      whole = ct[0] == "zero" ? mk_nat(0) : mk_apps(mk_const_raw(ct[0], ty_funs(ct[1], cty)), zs)
      eqs2 = []
      rows2 = []
      envs2 = []
      k = 0
      while k < eqs.size
        p = rows[k][col]
        cl = classify_args(p, cty, ppats)
        if cl == nil || cl[0] == ct[0]
          env = envs[k] + []
          nrow = rows[k] + []
          if cl == nil
            if p.kind == :id
              env.push([p.s, whole])
            i = 0
            while i < zs.size
              nrow.push(ast(:hole, "_", []))
              i += 1
          else
            i = 0
            while i < zs.size
              if i < cl[1].size
                nrow.push(cl[1][i])
              else
                nrow.push(ast(:hole, "_", []))
              i += 1
          eqs2.push(eqs[k])
          rows2.push(nrow)
          envs2.push(env)
        k += 1
      cols2 = cols + zs
      ctys2 = ctys + ct[1]
      split2 = bool[cols.size + zs.size]
      j = 0
      while j < cols.size
        split2[j] = split[j] || j == col
        j += 1
      sub = mutual_match_tree(eqs2, rows2, envs2, cols2, ctys2, split2, ppats, raw_names, full_names, fvars, motive, other_tys, depth + 1)
      cases.push(mk_lams(zs + zihs, sub))
    rec2 = recursor(cty, res_ty)
    mk_app(mk_apps(rec2, cases), cols[col])

  -> mutual_match_leaf(eq, row, env, cols, split, raw_names, full_names, fvars, res_ty)
    @e.reset
    mj = 0
    while mj < fvars.size
      @e.push_local(raw_names[mj], fvars[mj])
      if full_names[mj] != raw_names[mj]
        @e.push_local(full_names[mj], fvars[mj])
      mj += 1
    env.each -> (b)
      @e.push_local(b[0], b[1])
    j = 0
    while j < cols.size
      if !split[j]
        p = row[j]
        if p.kind == :id
          @e.push_local(p.s, cols[j])
      j += 1
    body = @e.elab(eq[1])
    @e.unify(@e.tyof(body), res_ty)
    @e.finalize(body, false)

  -> replace_mutual_rec(t, fvars, rs, others_list, motives, ys, rec_idx, ihs)
    sp = strip_app(t)
    h = sp[0]
    if h.tag == :var
      mj = 0
      while mj < fvars.size
        if h.name == fvars[mj].name
          args = sp[1]
          r = rs[mj]
          others = others_list[mj]
          if args.size >= r + 1
            target = args[r]
            k = 0
            while k < rec_idx.size
              if tm_eq(target, ys[rec_idx[k]])
                res = proj_tuple(ihs[k], mj, fvars.size, motives)
                others.each -> (oi)
                  if oi < args.size
                    res = mk_app_raw(res, replace_mutual_rec(args[oi], fvars, rs, others_list, motives, ys, rec_idx, ihs))
                extra = others.size + 1
                while extra < args.size
                  res = mk_app_raw(res, replace_mutual_rec(args[extra], fvars, rs, others_list, motives, ys, rec_idx, ihs))
                  extra += 1
                return res
              k += 1
          return t
        mj += 1
    case t.tag
    when :app
      mk_app_raw(replace_mutual_rec(t.a, fvars, rs, others_list, motives, ys, rec_idx, ihs), replace_mutual_rec(t.b, fvars, rs, others_list, motives, ys, rec_idx, ihs))
    when :lam
      mk_lam_raw(t.name, t.ty, replace_mutual_rec(t.b, fvars, rs, others_list, motives, ys, rec_idx, ihs))
    else
      t

  -> prove_mutual_eqns(dc, name, arg_tys, ppats, raw_names, full_names, consts)
    out = []
    idx = 0
    dc.eqns.each -> (eq)
      @e.reset
      @e.allow_auto = true
      mj = 0
      while mj < consts.size
        @e.push_local(raw_names[mj], consts[mj])
        if full_names[mj] != raw_names[mj]
          @e.push_local(full_names[mj], consts[mj])
        mj += 1
      eq[0].each_with_index -> (p, i)
        if ppats.include?(p)
          @e.push_local(p.s, mk_var(p.s, arg_tys[i]))
      pnames = []
      eq[0].each -> (p)
        m_pat_names(p, ppats, pnames)
      @e.set_auto_names(pnames)
      lhs_ast = ast(:id, name, [])
      eq[0].each -> (p)
        lhs_ast = ast(:app, "", [lhs_ast, m_pat_to_expr(p)])
      lhs = @e.elab(lhs_ast)
      rhs = @e.elab(eq[1])
      @e.unify(@e.tyof(lhs), @e.tyof(rhs))
      @e.allow_auto = false
      @e.clear_auto_names
      eqn = @e.app2("=", lhs, rhs)
      eqn = @e.finalize(eqn, true)
      @e.check(eqn)
      e2 = dest_binop(eqn, "=")
      th = nil
      begin
        th = @s.eq_by_compute(e2[0], e2[1])
      rescue err
        if idx == 0 || !m_has_var_col?(eq, ppats)
          raise err
        th = nil
      idx += 1
      if th != nil
        vars = tm_frees(eqn)
        thg = @s.d.gen_all(vars, th)
        @s.add_theorem(name + ".eq_" + idx.to_s, thg)
        out.push(thg)
    @s.set_eqns(name, out)
    out.each -> (t)
      @s.add_simp_thm(name, t)
    out

  -> m_has_var_col?(eq, ppats)
    eq[0].each -> (p)
      if p.kind == :hole || (p.kind == :id && var_pat?(p, ppats))
        return true
    false

  -> m_pat_names(p, ppats, out)
    if p.kind == :id
      if var_pat?(p, ppats)
        out.push(p.s)
      return out
    if p.kids != nil
      p.kids.each -> (q)
        m_pat_names(q, ppats, out)
    out

  -> m_pat_to_expr(p)
    if p.kind == :hole
      @hc = (@hc || 0) + 1
      return ast(:id, "hole" + @hc.to_s, [])
    p
