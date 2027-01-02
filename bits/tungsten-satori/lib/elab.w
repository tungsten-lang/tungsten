# Satori elaborator: surface ASTs -> kernel terms.
#
# Hindley-Milner inference over kernel types. Type metavariables are type
# variables whose names start with "?". Numerals get numeric metas that default
# to ℕ (or ℚ for decimals). Unknown lowercase identifiers in theorem statements
# become universally quantified variables ("auto-bound").

+ Elab
  ro :k, :autobound, :laws, :classes, :instances, :prop_fields
  rw :allow_auto

  -> new(@k)
    @counter = 0
    @subst = {}
    @numeric = {}
    @fractional = {}
    @locals = []
    @autobound = []
    @allow_auto = false
    @type_params = []
    @aliases = {"True" => "⊤", "False" => "⊥"}
    @fields = {}
    @prop_fields = {}
    @laws = {}
    @ctor_names = {}
    @classes = {}
    @instances = {}
    @ns_stack = []
    @open_ns = []
    @file_aliases = {}
    @file_import_aliases = {}
    @file_bare_mods = {}
    @file_alias_mods = {}
    @file_opened_mods = {}
    @file_local_decls = {}
    @mod_exports = {}
    @mod_deps = {}
    @op_classes = {"+" => ["Add", "Add.add"], "-" => ["Sub", "Sub.sub"], "*" => ["Mul", "Mul.mul"], "/" => ["Div", "Div.div"]}
    # dimension-carrying types (shape.w): elaborator-side only, erased before the kernel
    @shape_types = {}
    @shape_sigs = {}
    @shape_ops = {}
    @shape_thms = {}
    @lshapes = []
    @dim_auto = {}
    @decl_shapes = {}
    @decl_top = {}
    @unop_classes = {"neg" => ["Neg", "Neg.neg"]}

  -> register_prop_fields(pname, fields)
    @prop_fields[pname] = fields

  -> prop_fields_of(pname)
    @prop_fields.has_key?(pname) ? @prop_fields[pname] : []

  -> push_ns(nm)
    @ns_stack.push(nm)

  -> pop_ns
    if @ns_stack.size > 0
      @ns_stack.pop

  -> current_ns_prefix
    @ns_stack.size > 0 ? (@ns_stack.join(".") + ".") : ""

  -> add_open_ns(nm)
    if @file_import_aliases.has_key?(nm)
      @file_opened_mods[@file_import_aliases[nm]] = true
      return
    if !@open_ns.include?(nm)
      @open_ns.push(nm)

  -> add_file_alias(short_nm, full_nm)
    @file_aliases[short_nm] = full_nm

  -> add_import_alias(alias_nm, mod_nm)
    @file_import_aliases[alias_nm] = mod_nm
    @file_alias_mods[mod_nm] = true

  -> add_file_local_decl(nm)
    @file_local_decls[nm] = true

  -> register_mod_dep(mod_nm, dep_nm)
    if mod_nm == nil || mod_nm == "" || mod_nm == "_main"
      return
    arr = @mod_deps[mod_nm]
    if arr == nil
      arr = []
      @mod_deps[mod_nm] = arr
    if !arr.include?(dep_nm)
      arr.push(dep_nm)

  -> mark_bare_import(mod_nm)
    if @file_bare_mods.has_key?(mod_nm)
      return
    @file_bare_mods[mod_nm] = true
    deps = @mod_deps[mod_nm]
    if deps != nil
      deps.each -> (d)
        mark_bare_import(d)

  -> register_mod_export(mod_nm, decl_nm)
    if mod_nm == nil || mod_nm == ""
      return
    h = @mod_exports[mod_nm]
    if h == nil
      h = {}
      @mod_exports[mod_nm] = h
    h[decl_nm] = true

  -> get_scope
    [@ns_stack, @open_ns, @file_aliases, @file_import_aliases, @file_bare_mods, @file_alias_mods, @file_opened_mods, @file_local_decls]

  -> set_scope(sc)
    @ns_stack = sc[0]
    @open_ns = sc[1]
    @file_aliases = sc[2]
    @file_import_aliases = sc[3]
    @file_bare_mods = sc[4]
    @file_alias_mods = sc[5]
    @file_opened_mods = sc[6]
    @file_local_decls = sc[7]

  -> reset_file_scope
    @ns_stack = []
    @open_ns = []
    @file_aliases = {}
    @file_import_aliases = {}
    @file_bare_mods = {}
    @file_alias_mods = {}
    @file_opened_mods = {}
    @file_local_decls = {}

  -> hidden_bare?(n)
    if @file_alias_mods.size == 0 || @file_local_decls.has_key?(n)
      return false
    in_alias = false
    @file_alias_mods.each -> (m, _)
      exps = @mod_exports[m]
      if exps != nil && exps.has_key?(n)
        in_alias = true
    if !in_alias
      return false
    @file_bare_mods.each -> (m, _)
      exps = @mod_exports[m]
      if exps != nil && exps.has_key?(n)
        return false
    @file_opened_mods.each -> (m, _)
      exps = @mod_exports[m]
      if exps != nil && exps.has_key?(n)
        return false
    true

  # Resolves a surface declaration name using file-private aliases, aliased imports
  # (`import mod as M`), active namespaces, and `open` namespaces.
  -> resolve_candidates(n)
    out = []
    if @file_aliases.has_key?(n)
      out.push(@file_aliases[n])
    # Aliased import lookup: `M.foo` when `import some.mod as M`
    if @file_import_aliases.size > 0 && n.include?(".")
      dot_i = n.index(".")
      if dot_i != nil && dot_i > 0
        al = n.slice(0, dot_i)
        rest = n.slice(dot_i + 1, n.size - dot_i - 1)
        if @file_import_aliases.has_key?(al)
          mod_nm = @file_import_aliases[al]
          exps = @mod_exports[mod_nm]
          if exps != nil
            if exps.has_key?(rest)
              out.push(rest)
            mod_parts = mod_nm.split(".")
            last_seg = mod_parts[mod_parts.size - 1]
            cand = last_seg + "." + rest
            if exps.has_key?(cand)
              out.push(cand)
          else
            out.push(rest)
    # Active namespace stack (innermost first)
    k = @ns_stack.size
    while k > 0
      pref = arr_sub(@ns_stack, 0, k).join(".") + "." + n
      if @file_aliases.has_key?(pref)
        out.push(@file_aliases[pref])
      out.push(pref)
      k -= 1
    # Open namespaces (most recent first)
    oi = @open_ns.size - 1
    while oi >= 0
      out.push(@open_ns[oi] + "." + n)
      oi -= 1
    if !hidden_bare?(n)
      out.push(n)
    out

  -> resolve_const_name(n)
    if @aliases.has_key?(n)
      return @aliases[n]
    cands = resolve_candidates(n)
    ci = 0
    while ci < cands.size
      if @k.has_const?(cands[ci])
        return cands[ci]
      ci += 1
    nil

  -> register_laws(sname, law_names)
    @laws[sname] = law_names

  -> has_laws?(sname)
    @laws.has_key?(sname) && @laws[sname].size > 0

  -> laws_of(sname)
    @laws.has_key?(sname) ? @laws[sname] : []

  -> set_type_params(params)
    @type_params = params + []

  -> dispatch_ty?(t)
    (t.tag == :c && !["nat", "int", "rat", "real"].include?(t.name)) || (t.tag == :v && !meta?(t))

  -> register_class(name, params, fields)
    @classes[name] = [params, fields]

  -> is_class_ty?(ty)
    r = resolve(ty)
    r.tag == :c && @classes.has_key?(r.name)

  -> register_instance(inst_name, class_name, target_ty, dep_tys)
    if !@instances.has_key?(class_name)
      @instances[class_name] = []
    @instances[class_name].push([inst_name, target_ty, dep_tys])

  # One table per request. A later binder can shadow a global dictionary.
  # Only successes survive backtracking, since a cycle can close through
  # an alternative instance after the current candidate has been abandoned.
  -> synth_instance(goal_ty, fixes = nil)
    fuel = [256]
    result = solve_instance(goal_ty, {}, {}, fuel, fixes)
    if result == nil && fuel[0] <= 0
      raise "instance search exhausted for " + ty_show(goal_ty)
    result

  -> solve_instance(goal_ty, active, solved, fuel, fixes)
    gt = fixes == nil ? resolve(goal_ty) : goal_ty
    if gt.tag != :c || !@classes.has_key?(gt.name)
      return nil
    if solved[gt.id] != nil
      return solved[gt.id]
    if active[gt.id] || fuel[0] <= 0
      return nil
    fuel[0] -= 1
    active[gt.id] = true
    result = find_instance(gt, active, solved, fuel, fixes)
    active[gt.id] = false
    if result != nil
      solved[gt.id] = result
    result

  -> find_instance(gt, active, solved, fuel, fixes)
    # 1. Local instance hypotheses in scope (innermost first)
    locals = fixes == nil ? @locals : fixes
    i = locals.size - 1
    while i >= 0
      lv = locals[i][1]
      if ty_eq(fixes == nil ? resolve(lv.ty) : lv.ty, gt)
        return lv
      i -= 1
    # 2. Registered global instances (most recently declared first)
    list = @instances[gt.name]
    if list == nil
      return nil
    j = list.size - 1
    while j >= 0
      entry = list[j]
      inst_name = entry[0]
      target_ty = entry[1]
      dep_tys = entry[2]
      m = {}
      if ty_match(target_ty, gt, m)
        ok = true
        dep_terms = []
        dep_tys.each -> (dt)
          if !ok
            next
          d_inst = solve_instance(ty_subst(dt, m), active, solved, fuel, fixes)
          if d_inst == nil
            ok = false
          else
            dep_terms.push(d_inst)
        if ok
          if fixes != nil
            return mk_apps(mk_const_raw(inst_name, ty_subst(@k.const_type(inst_name), m)), dep_terms)
          res = const_inst(inst_name)
          dep_terms.each -> (dt_tm)
            res = app(res, dt_tm)
          unify(tyof(res), gt)
          return res
      j -= 1
    nil

  -> reset
    @subst = {}
    @numeric = {}
    @fractional = {}
    @locals = []
    @lshapes = []
    @dim_auto = {}
    @autobound = []
    @type_params = []

  -> register_fields(tyname, ctor, fields)
    @fields[tyname] = [ctor, fields.map -> (name) tyname + "." + name]

  -> record_layout(ty)
    if ty.tag != :c
      return nil
    record = @fields[ty.name]
    if record == nil && ty.name == "prod" && @k.defs.has_key?("fst") && @k.defs.has_key?("snd")
      info = @k.inductives[ty.name]
      if info != nil && info.ctors.size == 1 && info.ctors[0][0] == "pair" && info.ctors[0][1].size == 2
        return ["pair", ["fst", "snd"]]
    record

  -> fresh_meta
    @counter += 1
    ty_var("?" + @counter.to_s)

  -> reset_counter
    @counter = 0

  -> meta?(t)
    t.tag == :v && t.name.size > 0 && t.name.byte_at(0) == 63

  # ---- types -------------------------------------------------------------------

  -> resolve(t)
    if !t.has_var || @subst.size == 0
      return t
    if t.tag == :v
      sv = @subst[t.name]
      if sv != nil
        r = resolve(sv)
        @subst[t.name] = r
        return r
      return t
    na = t.args.size
    if na == 2 && t.name == "fun"
      a0 = resolve(t.args[0])
      a1 = resolve(t.args[1])
      if a0 == t.args[0] && a1 == t.args[1]
        return t
      return ty_fun(a0, a1)
    changed = false
    args = Array.new(na)
    i = 0
    while i < na
      a = t.args[i]
      b = resolve(a)
      if b != a
        changed = true
      args[i] = b
      i += 1
    if !changed
      return t
    ty_con(t.name, args)

  -> unify(a, b)
    a = resolve(a)
    b = resolve(b)
    if ty_eq(a, b)
      return true
    if meta?(a)
      bind_meta(a, b)
      return true
    if meta?(b)
      bind_meta(b, a)
      return true
    if a.tag == :v || b.tag == :v
      raise "type mismatch: " + ty_show(a) + " vs " + ty_show(b)
    if a.name != b.name || a.args.size != b.args.size
      raise "type mismatch: " + ty_show(a) + " vs " + ty_show(b)
    i = 0
    while i < a.args.size
      unify(a.args[i], b.args[i])
      i += 1
    true

  -> bind_meta(m, t)
    if ty_occurs(m.name, t)
      raise "type error: infinite type"
    if @numeric.has_key?(m.name)
      if meta?(t)
        @numeric[t.name] = true
        if @fractional.has_key?(m.name)
          @fractional[t.name] = true
      elsif t.tag == :c && !["nat", "int", "rat", "real"].include?(t.name)
        if !@k.inductives.has_key?(t.name)
          raise "type error: expected a number type, got " + ty_show(t)
    @subst[m.name] = t

  -> mark_numeric(t, fractional = false)
    t = resolve(t)
    if meta?(t)
      @numeric[t.name] = true
      if fractional
        @fractional[t.name] = true

  -> elab_type(a)
    sh = shape_of_type(a)
    if sh != nil
      return shape_erased(sh)
    case a.kind
    when :either
      return elab_type_expr(a.kids[0])
    when :tid
      return named_type(a.s, [])
    when :tapp
      args = []
      a.kids.each -> (x)
        args.push(elab_type(x))
      return named_type(a.s, args)
    when :tarrow
      return ty_fun(elab_type(a.kids[0]), elab_type(a.kids[1]))
    when :tprod
      return ty_con("prod", [elab_type(a.kids[0]), elab_type(a.kids[1])])
    else
      elab_type_expr(a)

  # Interprets an expression AST as a type.
  -> elab_type_expr(e)
    sh = shape_of_type_expr(e)
    if sh != nil
      return shape_erased(sh)
    case e.kind
    when :id
      named_type(e.s, [])
    when :app
      sp = ast_spine(e)
      if sp[0].kind != :id
        raise "not a type"
      args = []
      sp[1].each -> (x)
        args.push(elab_type_expr(x))
      named_type(sp[0].s, args)
    when :binop
      if e.s == "→"
        ty_fun(elab_type_expr(e.kids[0]), elab_type_expr(e.kids[1]))
      else
        raise "not a type"
    when :tid, :tapp, :tarrow, :tprod, :either
      elab_type(e)
    else
      raise "not a type"

  -> type_expr?(e)
    begin
      elab_type_expr(e)
      return true
    rescue err
      return false

  -> named_type(n, args)
    case n
    when "ℕ", "nat", "Nat"
      return ty_nat
    when "ℤ", "int", "Int"
      return ty_int
    when "ℚ", "rat", "Rat"
      return ty_rat
    when "ℝ", "real", "Real"
      return ty_real
    when "ℂ", "Complex"
      if @pending != nil && @pending == "complex"
        return ty_con("complex", [])
      if !@k.types.has_key?("complex")
        raise "unknown type " + n + " (add `import complex`)"
      return ty_con("complex", [])
    when "Prop", "bool", "Bool"
      return ty_bool
    when "set", "Set"
      if args.size != 1
        raise "set takes one type argument"
      return ty_fun(args[0], ty_bool)
    if type_var_name?(n)
      return ty_var(n)
    if @pending != nil && n == @pending
      return ty_con(n, args)
    if !@k.types.has_key?(n)
      cands = resolve_candidates(n)
      found_ty = nil
      ci = 0
      while ci < cands.size
        if @k.types.has_key?(cands[ci])
          found_ty = cands[ci]
          break
        ci += 1
      if found_ty != nil
        n = found_ty
      else
        raise "unknown type " + n
    if @k.types[n] != args.size
      raise "type " + n + " expects " + @k.types[n].to_s + " arguments"
    ty_con(n, args)

  -> type_var_name?(n)
    if @type_params.include?(n)
      return true
    cs = n.chars
    if cs.size == 1
      o = cs[0].ord
      return o >= 945 && o <= 969 && n != "λ"
    n.starts_with?("'")

  # ---- terms -------------------------------------------------------------------

  -> ast_spine(e)
    e.spine

  -> lookup_local(n)
    i = @locals.size - 1
    while i >= 0
      if @locals[i][0] == n
        return @locals[i][1]
      i -= 1
    nil

  -> push_local(n, v, sh = nil)
    @locals.push([n, v])
    @lshapes.push(sh)

  -> pop_local
    @lshapes.pop
    @locals.pop

  # Binds a declared binder, recording the dimensions its type annotation carries.
  -> push_binder(b, v, top = false)
    sh = b.ty == nil ? nil : shape_of_type(b.ty)
    note_decl_shape(b.name, sh, top)
    if sh != nil
      # a dimension named in an annotation may be auto-bound whatever its case: `Mat N d`
      ids = []
      sh[1].each -> (d)
        shape_ids_into(d, ids)
      ids.each -> (n)
        @dim_auto[n] = true
    push_local(b.name, v, sh)

  -> const_inst(name)
    g = @k.const_type(name)
    m = {}
    ty_vars(g).each -> (v)
      m[v] = fresh_meta
    mk_const_raw(name, ty_subst(g, m))

  -> tyof(t)
    resolve(type_of_meta(t))

  -> type_of_meta(t)
    case t.tag
    when :lam
      ty_fun(t.ty, type_of_meta(t.b))
    when :app
      ft = resolve(type_of_meta(t.a))
      if ft.fun?
        ft.cod
      else
        r = fresh_meta
        unify(ft, ty_fun(type_of_meta(t.b), r))
        r
    else
      t.ty

  -> app(f, x)
    ft = resolve(type_of_meta(f))
    xt = type_of_meta(x)
    if ft.fun?
      unify(ft.dom, xt)
    else
      r = fresh_meta
      unify(ft, ty_fun(xt, r))
    mk_app_raw(f, x)

  -> app2(name, a, b)
    app(app(const_inst(name), a), b)

  -> mk_not(p)
    app(const_inst("¬"), p)

  -> elab(e)
    case e.kind
    when :num
      t = mk_lit(e.s.to_i, fresh_meta)
      mark_numeric(t.ty)
      t
    when :dec
      parts = e.s.split(".")
      den = int_pow_fast(10, parts[1].size)
      t = mk_lit(q_make(zadd(zmul(parts[0].to_i, den), parts[1].to_i), den), fresh_meta)
      mark_numeric(t.ty, true)
      t
    when :rat
      parts = e.s.split("/")
      t = mk_lit(q_make(parts[0].to_i, parts[1].to_i), fresh_meta)
      mark_numeric(t.ty, true)
      t
    when :id
      elab_id(e.s)
    when :app
      sp = ast_spine(e)
      # Overload `|x|` via `Normed` class for dispatch types (e.g. `ℂ`).
      if sp[0].kind == :id && sp[0].s == "abs" && sp[1].size == 1 && @classes.has_key?("Normed")
        av = elab(sp[1][0])
        at = resolve(type_of_meta(av))
        if dispatch_ty?(at)
          dict = synth_instance(ty_con("Normed", [at]))
          if dict != nil
            return app(app(const_inst("Normed.norm"), dict), av)
        return app(const_inst("abs"), av)
      sargs = sp[1]
      if sp[0].kind == :id && shaped_const?(sp[0].s)
        sargs = shape_apply(sp[0].s, sargs, false)[0]
      f = elab(sp[0])
      sargs.each -> (x)
        ft = resolve(type_of_meta(f))
        xv = nil
        if x.kind == :lam && ft.fun? && !is_class_ty?(ft.dom)
          xv = elab_lam_expected(x.binders, x.kids[0], 0, ft.dom)
          f = app(f, xv)
        elsif x.kind == :num && (x.s == "0" || x.s == "1") && ft.fun? && !is_class_ty?(ft.dom) && dispatch_ty?(resolve(ft.dom))
          rdom = resolve(ft.dom)
          cname = x.s == "0" ? "Zero" : "One"
          pname = x.s == "0" ? "Zero.zero" : "One.one"
          dict = @classes.has_key?(cname) ? synth_instance(ty_con(cname, [rdom])) : nil
          if dict != nil
            f = app(f, app(const_inst(pname), dict))
          else
            f = app(f, elab(x))
        else
          xv = elab(x)
          xt = resolve(type_of_meta(xv))
          # Auto-synthesize leading typeclass dictionary arguments when caller omits them
          if ft.fun? && is_class_ty?(ft.dom) && !(xt.tag == :c && xt.name == ft.dom.name)
            # Peek past leading class params to unify the first value param with xt first,
            # so polymorphic class goals like `Add ?1` become concrete `Add complex`.
            peek_ty = ft
            cls_doms = []
            while peek_ty.fun? && is_class_ty?(peek_ty.dom)
              cls_doms.push(peek_ty.dom)
              peek_ty = resolve(peek_ty.cod)
            if peek_ty.fun?
              unify(peek_ty.dom, xt)
            cls_doms.each -> (cd)
              dict = synth_instance(resolve(cd))
              if dict == nil
                raise "could not synthesize typeclass instance for " + ty_show(resolve(cd))
              f = app(f, dict)
          f = app(f, xv)
      f
    when :binop
      elab_binop(e.s, e.kids[0], e.kids[1])
    when :unop
      elab_unop(e.s, e.kids[0])
    when :lam
      elab_lam(e.binders, e.kids[0], 0)
    when :quant
      elab_quant(e.s, e.binders, e.kids[0], 0)
    when :ite
      c = elab(e.kids[0])
      unify(tyof(c), ty_bool)
      a = elab(e.kids[1])
      b = elab(e.kids[2])
      ite = const_inst("ite")
      app(app(app(ite, c), a), b)
    when :ascribe
      if e.kids[0].kind == :num
        lit = shape_literal(e.kids[0].s, shape_of_type(e.ty))
        if lit != nil
          return elab(lit)
      elab_ascribe(e.kids[0], elab_type(e.ty))
    when :tuple
      t = elab(e.kids[e.kids.size - 1])
      i = e.kids.size - 2
      while i >= 0
        t = app2("pair", elab(e.kids[i]), t)
        i -= 1
      t
    when :list
      elab_list(e.kids)
    when :setof
      v = bound_var(e.ty == nil ? fresh_meta : elab_type(e.ty))
      push_local(e.s, v)
      body = elab(e.kids[0])
      pop_local
      unify(tyof(body), ty_bool)
      bind_lambda(e.s, v, body)
    when :setlit
      v = bound_var(fresh_meta)
      body = nil
      e.kids.each -> (x)
        eq = app2("=", v, elab(x))
        if body == nil
          body = eq
        else
          body = app2("∨", body, eq)
      if body == nil
        body = const_inst("⊥")
      bind_lambda("x", v, body)
    when :let
      v = elab(e.kids[0])
      if e.ty != nil
        unify(tyof(v), elab_type(e.ty))
      push_local(e.s, v, e.ty != nil ? shape_of_type(e.ty) : shape_of(e.kids[0]))
      b = elab(e.kids[1])
      pop_local
      b
    when :proj
      project(elab(e.kids[0]), e.s)
    when :anon
      raise "anonymous constructor ⟨...⟩ needs a known structure type; use an ascription"
    when :hole
      raise "unexpected placeholder _"
    else
      raise "cannot elaborate " + e.kind.to_s

  -> elab_list(items)
    t = const_inst("nil")
    i = items.size - 1
    while i >= 0
      t = app2("cons", elab(items[i]), t)
      i -= 1
    t

  -> named_const(n)
    rn = resolve_const_name(n)
    if rn != nil
      return const_inst(rn)
    nil

  # Only read positions get this fallback. An existing name, a pattern
  # binder or a qualified reference must never be split. Resolve in the
  # current scope, so a binder introduced later can shadow the product.
  -> product_factor?(n)
    if lookup_local(n) != nil
      return true
    if @allow_auto
      @autobound.each -> (p)
        if p[0] == n
          return true
    resolve_const_name(n) != nil

  -> adjacent_product(n, power = nil)
    if n.size < 2 || n.include?(".") || (@auto_names != nil && @auto_names.has_key?(n))
      return nil
    letters = n.chars
    if letters.size < 2
      return nil
    if power != nil && (lookup_local(n) != nil || resolve_const_name(n) != nil)
      return nil
    if @allow_auto
      @autobound.each -> (p)
        if p[0] == n
          return nil
    prod = nil
    i = 0
    while i < letters.size
      name = letters[i]
      if !ident_start_cp?(name.ord) || !product_factor?(name)
        return nil
      term = ast(:id, name, [])
      i += 1
      if i == letters.size && power != nil
        term = ast(:binop, "^", [term, power])
      prod = prod == nil ? term : ast(:binop, "*", [prod, term])
    prod

  -> elab_id(n)
    v = lookup_local(n)
    if v != nil
      return v
    c = named_const(n)
    if c != nil
      return c
    if n.include?(".")
      parts = n.split(".")
      i = 1
      base = lookup_local(parts[0])
      if base == nil
        # A global record can itself have a qualified name. An exact declared
        # name above takes precedence over interpreting its suffix as fields.
        i = parts.size - 1
        while i > 0
          base = named_const(parts[0...i].join("."))
          if base != nil
            break
          i -= 1
      if base != nil
        while i < parts.size
          base = project(base, parts[i])
          i += 1
        return base
    prod = adjacent_product(n)
    if prod != nil
      return elab(prod)
    if @allow_auto && auto_name?(n)
      @autobound.each -> (p)
        if p[0] == n
          return p[1]
      v = mk_var(n, fresh_meta)
      @autobound.push([n, v])
      return v
    raise "unknown identifier '" + n + "'"

  -> auto_name?(n)
    if @auto_names != nil && @auto_names.has_key?(n)
      return true
    if @dim_auto.has_key?(n)
      return true
    c = n.chars[0]
    o = c.ord
    (o >= 97 && o <= 122) || (o >= 945 && o <= 969)

  # pattern-variable names that may be auto-bound whatever their case
  -> set_auto_names(names)
    @auto_names = {}
    names.each -> (n)
      @auto_names[n] = true

  -> clear_auto_names
    @auto_names = nil

  -> project(t, field)
    ty = tyof(t)
    if (field == "1" || field == "2") && ty.tag == :c && ty.name == "prod"
      if field == "1"
        return app(const_inst("fst"), t)
      return app(const_inst("snd"), t)
    if ty.tag == :c && @fields.has_key?(ty.name)
      fname = ty.name + "." + field
      if @k.has_const?(fname)
        return app(const_inst(fname), t)
    if @k.has_const?(field)
      return app(const_inst(field), t)
    raise "no field " + field + " for type " + ty_show(ty)

  -> elab_ascribe(e, ty)
    rty = resolve(ty)
    if e.kind == :num && (e.s == "0" || e.s == "1") && dispatch_ty?(rty)
      cname = e.s == "0" ? "Zero" : "One"
      pname = e.s == "0" ? "Zero.zero" : "One.one"
      if @classes.has_key?(cname)
        dict = synth_instance(ty_con(cname, [rty]))
        if dict != nil
          return app(const_inst(pname), dict)
    t = elab(e)
    tt = resolve(tyof(t))
    if meta?(tt) && rty.tag == :c && !["nat", "int", "rat", "real"].include?(rty.name) && @numeric.has_key?(tt.name)
      base_ty = @fractional.has_key?(tt.name) ? ty_rat : ty_nat
      unify(tt, base_ty)
      tt = base_ty
    if meta?(tt) || ty_eq(tt, ty)
      unify(tt, ty)
      return t
    c = coercion(tt, ty)
    if c != nil
      return app(const_inst(c[0]), t) if c.size == 1
      r = t
      c.each -> (nm)
        r = app(const_inst(nm), r)
      return r
    unify(tt, ty)
    t

  -> coercion(from, to)
    if from.tag != :c || to.tag != :c
      return nil
    f = from.name
    g = to.name
    if f == "nat" && g == "int"
      return ["int_of_nat"]
    if f == "int" && g == "rat"
      return ["rat_of_int"]
    if f == "rat" && g == "real"
      return ["real_of_rat"]
    if f == "nat" && g == "rat"
      return ["int_of_nat", "rat_of_int"]
    if f == "int" && g == "real"
      return ["rat_of_int", "real_of_rat"]
    if f == "nat" && g == "real"
      return ["int_of_nat", "rat_of_int", "real_of_rat"]
    if g == "complex" && @k.has_const?("complex.of_real")
      if f == "real"
        return ["complex.of_real"]
      if f == "rat"
        return ["real_of_rat", "complex.of_real"]
      if f == "int"
        return ["rat_of_int", "real_of_rat", "complex.of_real"]
      if f == "nat"
        return ["int_of_nat", "rat_of_int", "real_of_rat", "complex.of_real"]
    nil

  -> elab_unop(op, x)
    if @shape_ops.has_key?(op)
      su = shape_operator(op, [x])
      if su != nil
        return elab(su[0])
    case op
    when "¬"
      p = elab(x)
      unify(tyof(p), ty_bool)
      mk_not(p)
    when "neg"
      t = elab(x)
      tt = resolve(tyof(t))
      if dispatch_ty?(tt)
        uop = @unop_classes["neg"]
        if uop != nil && @classes.has_key?(uop[0])
          dict = synth_instance(ty_con(uop[0], [tt]))
          if dict != nil
            return app(app(const_inst(uop[1]), dict), t)
      if t.tag == :lit
        mark_numeric(t.ty)
      app(const_inst("neg"), t)
    when "inv"
      t = elab(x)
      one = mk_lit(1, fresh_meta)
      mark_numeric(one.ty, true)
      app2("/", one, t)
    when "adj"
      raise "† needs an operand with a shaped type such as Mat m n"
    else
      raise "unknown prefix operator " + op

  -> arith(name, l, r)
    a = elab(l)
    b = elab(r)
    ta = resolve(tyof(a))
    tb = resolve(tyof(b))
    t_op = dispatch_ty?(ta) ? ta : tb
    if dispatch_ty?(t_op)
      bop = @op_classes[name]
      if bop != nil && @classes.has_key?(bop[0])
        dict = synth_instance(ty_con(bop[0], [t_op]))
        if dict != nil
          return app(app(app(const_inst(bop[1]), dict), a), b)
    t = app2(name, a, b)
    mark_numeric(tyof(a))
    t

  -> synth_hpow(ta, tb)
    if !@classes.has_key?("HPow")
      return nil
    list = @instances["HPow"]
    if list == nil
      return nil
    j = list.size - 1
    while j >= 0
      entry = list[j]
      inst_name = entry[0]
      target_ty = entry[1]
      dep_tys = entry[2]
      if target_ty.tag == :c && target_ty.args.size == 3
        m = {}
        tb_match = ty_match(target_ty.args[1], tb, m)
        tb_num_coerce = false
        if !tb_match && meta?(tb) && @numeric.has_key?(tb.name) && target_ty.args[1].tag == :c && ["nat", "int", "rat", "real"].include?(target_ty.args[1].name) && (!@fractional.has_key?(tb.name) || target_ty.args[1].name == "rat" || target_ty.args[1].name == "real")
          tb_match = true
          tb_num_coerce = true
        if ty_match(target_ty.args[0], ta, m) && tb_match
          ok = true
          dep_terms = []
          dep_tys.each -> (dt)
            d_inst = synth_instance(ty_subst(dt, m))
            if d_inst == nil
              ok = false
            else
              dep_terms.push(d_inst)
          if ok
            if tb_num_coerce
              unify(tb, target_ty.args[1])
              tb = target_ty.args[1]
            res = const_inst(inst_name)
            dep_terms.each -> (dt_tm)
              res = app(res, dt_tm)
            out_ty = ty_subst(target_ty.args[2], m)
            unify(tyof(res), ty_con("HPow", [ta, tb, out_ty]))
            return res
      j -= 1
    nil

  -> elab_binop(op, l, r)
    if op == "^" && l.kind == :id && !l.grouped
      prod = adjacent_product(l.s, r)
      if prod != nil
        return elab(prod)
    if @shape_ops.has_key?(op)
      sb = shape_operator(op, [l, r])
      if sb != nil
        return elab(sb[0])
    case op
    when "+", "-", "*", "/", "%"
      arith(op, l, r)
    when "^"
      a = elab(l)
      b = elab(r)
      ta = resolve(tyof(a))
      tb = resolve(tyof(b))
      if dispatch_ty?(ta) || dispatch_ty?(tb)
        hdict = synth_hpow(ta, tb)
        if hdict != nil
          return app(app(app(const_inst("HPow.hPow"), hdict), a), b)
        if @classes.has_key?("Pow")
          unify(tyof(b), ty_nat)
          dict = synth_instance(ty_con("Pow", [ta]))
          if dict != nil
            return app(app(app(const_inst("Pow.pow"), dict), a), b)
        if ta.tag == :c && ta.name == "complex" && @k.has_const?("cpow_nat")
          unify(tyof(b), ty_nat)
          return app2("cpow_nat", a, b)
      unify(tyof(b), ty_nat)
      app2("^", a, b)
    when "<", "≤"
      arith(op, l, r)
    when ">"
      arith("<", r, l)
    when "≥"
      arith("≤", r, l)
    when "="
      app2("=", elab(l), elab(r))
    when "≠"
      mk_not(app2("=", elab(l), elab(r)))
    when "∧", "∨"
      app2(op, elab(l), elab(r))
    when "→"
      app2("⇒", elab(l), elab(r))
    when "↔"
      a = elab(l)
      unify(tyof(a), ty_bool)
      app2("=", a, elab(r))
    when "::"
      app2("cons", elab(l), elab(r))
    when "++"
      app2("append", elab(l), elab(r))
    when "∈"
      elab_mem(l, r)
    when "∉"
      mk_not(elab_mem(l, r))
    when "⊆"
      app2("subset", elab(l), elab(r))
    when "∣"
      app2("dvd", elab(l), elab(r))
    when "∪"
      app2(@k.has_const?("union") ? "union" : "set.union", elab(l), elab(r))
    when "∩"
      app2(@k.has_const?("inter") ? "inter" : "set.inter", elab(l), elab(r))
    when "∘"
      app2(@k.has_const?("comp") ? "comp" : "function.comp", elab(l), elab(r))
    else
      raise "unknown operator " + op

  -> elab_mem(l, r)
    s = elab(r)
    x = elab(l)
    st = tyof(s)
    if st.tag == :c && st.name == "list"
      return app2("mem", x, s)
    if st.tag == :c && st.name == "finset"
      return app2("fmem", x, s)
    if st.tag == :c && st.name == "fun"
      return app(s, x)
    if meta?(st)
      unify(st, ty_fun(tyof(x), ty_bool))
      return app(s, x)
    raise "∈: right side is not a set or list: " + ty_show(st)

  -> binder_type(b)
    b.ty == nil ? fresh_meta : elab_type(b.ty)

  # Fin is a bounded binder. As with an explicit ∀ i < n, its range is a
  # proposition in the kernel, including at n = 0 where it is uninhabited.
  -> index_guard(b, v)
    sh = shape_of_type(b.ty)
    if sh == nil || sh[0] != "Fin" || sh[1].size != 1 || v.ty != ty_nat
      return nil
    elab_guard(b.name, v, "<", sh[1][0])

  # Term lets can carry free variables under later binders. Abstract a fresh
  # internal variable, retaining the source spelling only as a printing hint.
  -> bound_var(ty)
    @counter += 1
    mk_var("§binder" + @counter.to_s, ty)

  -> bind_lambda(name, v, body)
    mk_lam_raw(name, v.ty, tm_abstract(body, v, 0))

  -> elab_lam(bs, body, i)
    if i >= bs.size
      return elab(body)
    v = bound_var(binder_type(bs[i]))
    push_binder(bs[i], v)
    b = elab_lam(bs, body, i + 1)
    pop_local
    bind_lambda(bs[i].name, v, b)

  -> quant_of(q, v, body, name = nil)
    lam = bind_lambda(name == nil ? v.name : name, v, body)
    c = const_inst(q)
    app(c, lam)

  -> elab_quant(q, bs, body, i)
    if i >= bs.size
      p = elab(body)
      unify(tyof(p), ty_bool)
      return p
    b = bs[i]
    v = bound_var(binder_type(b))
    guard = index_guard(b, v)
    if b.rel != nil
      if guard != nil
        raise "Fin already supplies an index bound"
      guard = elab_guard(b.name, v, b.rel, b.bound)
      # ∀ a < 5, …  with a literal bound: the binder defaults to ℕ (as decide expects), so a
      # later ascription (a : ℤ) inserts a coercion instead of retyping the binder
      if b.ty == nil && (b.rel == "<" || b.rel == "≤") && meta?(v.ty)
        unify(v.ty, ty_nat)
    push_binder(b, v)
    inner = elab_quant(q, bs, body, i + 1)
    pop_local
    if guard == nil
      vt = resolve(v.ty)
      if vt.tag == :c && has_laws?(vt.name)
        guard = app(const_inst(vt.name + ".Valid"), v)
    if q == "∃!"
      # ∃ x, P x ∧ ∀ y, P y → y = x
      px = inner
      if guard != nil
        px = app2("∧", guard, inner)
      y = bound_var(v.ty)
      py = tm_instantiate(tm_abstract(px, v, 0), y, 0)
      uniq = quant_of("∀", y, app2("⇒", py, app2("=", y, v)), b.name + "'")
      return quant_of("∃", v, app2("∧", px, uniq), b.name)
    if guard != nil
      if q == "∀"
        inner = app2("⇒", guard, inner)
      else
        inner = app2("∧", guard, inner)
    quant_of(q, v, inner, b.name)

  -> elab_guard(name, v, rel, bound_ast)
    push_local(name, v)
    bt = elab(bound_ast)
    pop_local
    case rel
    when "∈"
      st = tyof(bt)
      if st.tag == :c && st.name == "list"
        return app2("mem", v, bt)
      if st.tag == :c && st.name == "finset"
        return app2("fmem", v, bt)
      unify(st, ty_fun(v.ty, ty_bool))
      return app(bt, v)
    when "∉"
      return mk_not(app(bt, v))
    when "<"
      mark_numeric(v.ty)
      return app2("<", v, bt)
    when "≤"
      mark_numeric(v.ty)
      return app2("≤", v, bt)
    when ">"
      return app2("<", bt, v)
    when "≥"
      return app2("≤", bt, v)
    when "⊆"
      return app2("subset", v, bt)
    raise "unsupported bounded quantifier " + rel

  # ---- finalization ----------------------------------------------------------------

  # Applies the substitution, defaults numeric metas, and generalizes (or rejects)
  # remaining metas. Returns the closed-type term.
  -> finalize(t, generalize = true, defer_ambiguous = false)
    @numeric.keys.each -> (m)
      r = resolve(ty_var(m))
      if meta?(r)
        if @fractional.has_key?(m) || @fractional.has_key?(r.name)
          @subst[r.name] = ty_rat
        else
          @subst[r.name] = ty_nat
    m = {}
    tm_tyvars(t).each -> (x)
      m[x] = resolve(ty_var(x))
    t2 = tm_inst_types(t, m)
    rest = {}
    gi = 0
    tm_tyvars(t2).each -> (x)
      if x.starts_with?("?")
        if defer_ambiguous
          return nil
        if !generalize
          raise "could not infer a type (ambiguous)"
        nm = "t" + gi.to_s
        while @type_params.include?(nm)
          gi += 1
          nm = "t" + gi.to_s
        rest[x] = ty_var(nm)
        gi += 1
    if rest.size > 0
      t2 = tm_inst_types(t2, rest)
    fix_lits(t2)

  -> final_type(ty)
    r = resolve(ty)
    m = {}
    ty_vars(r).each -> (x)
      if x.starts_with?("?")
        if @numeric.has_key?(x)
          m[x] = ty_nat
    ty_subst(r, m)

  -> fix_lits(t)
    case t.tag
    when :lit
      if (t.ty == TY_RAT_SINGLETON || t.ty == TY_REAL_SINGLETON) && type(t.val) != "Array"
        return mk_lit([t.val, 1], t.ty)
      if (t.ty == TY_NAT_SINGLETON || t.ty == TY_INT_SINGLETON) && type(t.val) == "Array"
        raise "fractional literal used at an integer type"
      t
    when :app
      a = fix_lits(t.a)
      b = fix_lits(t.b)
      if a == t.a && b == t.b
        return t
      mk_app_raw(a, b)
    when :lam
      b = fix_lits(t.b)
      if b == t.b
        return t
      mk_lam_raw(t.name, t.ty, b)
    else
      t

  # Fully type-checks a finalized term (raises on error).
  -> check(t)
    case t.tag
    when :app
      check(t.a)
      check(t.b)
      ft = type_of(t.a)
      if !ft.fun?
        raise "mk_app: not a function: " + tm_show(t.a) + " : " + ty_show(ft)
      if !ty_eq(ft.dom, type_of(t.b))
        raise "mk_app: type mismatch applying " + tm_show(t.a) + " : " + ty_show(ft) + " to " + tm_show(t.b) + " : " + ty_show(type_of(t.b))
    when :lam
      check(t.b)
    when :const
      @k.mk_const(t.name, t.ty)
    t

  # ---- top-level helpers ------------------------------------------------------------

  # Elaborates a proposition; with auto-binding, unknown names become ∀-variables.
  -> elab_prop(e, binders, auto)
    reset
    @allow_auto = auto
    vars = []
    hyps = []
    index_bounds = []
    binders.each -> (b)
      if b.ty != nil && b.ty.kind == :either && !shape_head?(b.ty.kids[0]) && !type_expr?(b.ty.kids[0])
        hyps.push(b)
      else
        v = mk_var(b.name, binder_type(b))
        bound = index_guard(b, v)
        if bound != nil
          index_bounds.push([b.name + "_bound", bound])
        push_binder(b, v, true)
        vars.push([b.name, v, :var])
    hyp_terms = []
    hyps.each -> (b)
      p = elab(b.ty.kids[0])
      unify(tyof(p), ty_bool)
      hyp_terms.push([b.name, p])
    body = elab(e)
    unify(tyof(body), ty_bool)
    @allow_auto = false
    valid_terms = []
    vars.each -> (p)
      vt = resolve(p[1].ty)
      if vt.tag == :c && has_laws?(vt.name)
        valid_terms.push([p[0] + "_valid", app(const_inst(vt.name + ".Valid"), p[1])])
    hyp_terms = valid_terms + index_bounds + hyp_terms
    # statement = ∀ autobound, ∀ vars, hyps → body
    stmt = body
    i = hyp_terms.size - 1
    while i >= 0
      stmt = app2("⇒", hyp_terms[i][1], stmt)
      i -= 1
    i = vars.size - 1
    while i >= 0
      stmt = quant_of("∀", vars[i][1], stmt)
      i -= 1
    i = @autobound.size - 1
    while i >= 0
      stmt = quant_of("∀", @autobound[i][1], stmt)
      i -= 1
    intro_names = []
    @autobound.each -> (p)
      intro_names.push(p[0])
    vars.each -> (p)
      intro_names.push(p[0])
    hyp_terms.each -> (p)
      intro_names.push(p[0])
    final = finalize(stmt, true)
    check(final)
    [final, intro_names, hyp_terms.size]

  -> elab_term(e, expected = nil)
    reset
    t = elab(e)
    if expected != nil
      unify(tyof(t), expected)
    f = finalize(t, true)
    check(f)
    f

  # Elaborates an expression inside a proof, with fixed local variables in scope.
  -> elab_in(e, locals, expected = nil, defer_ambiguous = false)
    reset
    locals.each -> (p)
      push_local(p[0], p[1], decl_shape(p[0]))
    t = nil
    if expected != nil && e.kind == :num && (e.s == "0" || e.s == "1") && dispatch_ty?(resolve(expected))
      rty = resolve(expected)
      cname = e.s == "0" ? "Zero" : "One"
      pname = e.s == "0" ? "Zero.zero" : "One.one"
      dict = @classes.has_key?(cname) ? synth_instance(ty_con(cname, [rty])) : nil
      if dict != nil
        t = app(const_inst(pname), dict)
    if t == nil
      t = (expected != nil && expected.fun? && e.kind == :lam) ? elab_lam_expected(e.binders, e.kids[0], 0, expected) : elab(e)
    if expected != nil
      unify(tyof(t), expected)
    f = finalize(t, false, defer_ambiguous)
    if f != nil
      check(f)
    f

+ Elab
  # λ with binder types taken from the expected function type when not given.
  -> elab_lam_expected(bs, body, i, exp)
    if i >= bs.size
      return elab(body)
    e = resolve(exp)
    v = nil
    if bs[i].ty == nil && e.fun?
      v = bound_var(e.dom)
    else
      v = bound_var(binder_type(bs[i]))
    push_binder(bs[i], v)
    nexp = fresh_meta
    if e.fun?
      nexp = e.cod
    b = elab_lam_expected(bs, body, i + 1, nexp)
    pop_local
    bind_lambda(bs[i].name, v, b)
