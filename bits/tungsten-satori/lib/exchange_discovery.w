# Discovery from E(r,p,q), given three equal blocks of scalar coordinates.
# All calculations here are proposals. The caller replays the actual input,
# recovered operation, polynomial laws and induction in the ordinary prover.
+ ExchangeModel
  ro :n, :bracket, :scale, :ctx, :symmetry, :jacobi, :merge, :coefficient

  -> new(@ty, @n)
    @order = PolynomialReduction.new(@ty)
    @ctx = @order.ctx

  -> block(offset)
    out = []
    @n.times -> (i) out.push({@ctx.intern_mono([offset*@n+i+1, 1]) => Q_ONE})
    out

  -> combine(left, right, a = Q_ONE, b = Q_ONE)
    out = []
    @n.times -> (i) out.push(poly_add(poly_scale(left[i], a), poly_scale(right[i], b)))
    out

  -> product(a, b)
    poly_mul(a, b, @ctx)

  -> difference(a, b)
    poly_add(a, poly_scale(b, Q_NEG_ONE))

  # Column reduction with an exact dependency vector. In particular the
  # permutation signs in a relation among nested brackets are outputs.
  -> dependency(columns)
    pivots = {}
    columns.each_with_index -> (column, i)
      p = column.dup()
      weights = {i => Q_ONE}
      while !p.empty?()
        id = @order.leading(p)
        pivot = pivots[id]
        if pivot == nil
          pivots[id] = [p, weights]
          break
        q = q_neg(q_div(p[id], pivot[0][id]))
        poly_add_scaled!(p, pivot[0], q)
        poly_add_scaled!(weights, pivot[1], q)
      if p.empty?()
        v = []
        columns.size.times -> (j) v.push(weights[j] || Q_ZERO)
        return v
    nil

  # Identify r with p. A legitimate exchange restricts to a scaled
  # square. Keep p,q in the first two blocks for printing the witness.
  -> diagonal(poly)
    out = {}
    poly.each -> (id, q)
      m = @ctx.monos[id]
      term = 0
      i = 0
      while i < m.size
        axis = m[i] > @n ? m[i]-@n : m[i]
        term = @ctx.mono_mul(term, @ctx.intern_mono([axis, m[i+1]]))
        i += 2
      poly_add_scaled!(out, {term => q}, Q_ONE)
    out

  -> pair?(m)
    m != nil && m.size == 4 && m[0] <= @n && m[1] == 1 &&
      m[2] > @n && m[2] <= 2*@n && m[3] == 1

  # Normalize the leading coefficient of B to +1. The input fixes only
  # scale * B^2. In particular B and -B are indistinguishable.
  -> root(square)
    head = @order.leading(square)
    m = @ctx.monos[head]
    if m.size != 4 || m[1] != 2 || m[3] != 2
      return nil
    first = [m[0], 1, m[2], 1]
    if !pair?(first)
      return nil
    @scale = square[head]
    rest = poly_scale(square, q_div(Q_ONE, @scale))
    rest.delete(head)
    result = {@ctx.intern_mono(first) => Q_ONE}
    while !rest.empty?()
      id = @order.leading(rest)
      mono = @order.quotient(@ctx.monos[id], first)
      if !pair?(mono) || result.size >= @n*@n
        return nil
      key = @ctx.intern_mono(mono)
      if result.has_key?(key)
        return nil
      term = {key => q_mul(rest[id], [1, 2])}
      poly_add_scaled!(rest, product(result, term), [-2, 1])
      poly_add_scaled!(rest, product(term, term), Q_NEG_ONE)
      result[key] = term[key]
    result

  -> form(poly, a, b)
    out = {}
    poly.each -> (id, q)
      m = @ctx.monos[id]
      poly_add_scaled!(out, product(a[m[0]-1], b[m[2]-@n-1]), q)
    out

  -> read(body, axes)
    if @n < 2 || @n > 4 || axes.size != 3*@n || !ty_eq(type_of(body), @ty)
      return false
    axes.each -> (axis) @ctx.atom(axis)
    # A dense 4D form has 12 ordered nonzero entries. Its exchange
    # has at most 2*12*12 monomials, each with four scalar factors
    # plus a possible rational coefficient in expanded input.
    recurrence_ring_cost(body, @ty.name, [4096], 4, 1024)
    @input = ring_norm(body, @ty.name, @ctx)
    if @input.empty?() || @input.size > 288
      return false
    @input.each -> (id, _)
      m = @ctx.monos[id]
      degrees = [0, 0, 0]
      i = 0
      while i < m.size
        if m[i] > 3*@n
          return false
        degrees[(m[i]-1)/@n] += m[i+1]
        i += 2
      if degrees[0] != 1 || degrees[1]+degrees[2] != 3 || degrees[1] == 0 || degrees[2] == 0
        return false
    @bracket = root(diagonal(@input))
    if @bracket == nil
      return false
    r = block(0)
    p = block(1)
    q = block(2)
    if !form(@bracket, r, r).empty?()
      return false
    # Test every coefficient, including terms invisible on the diagonal.
    a = form(@bracket, r, p)
    b = form(@bracket, r, q)
    @forward = product(a, form(@bracket, combine(r, p, Q_ONE, @scale), q))
    @reverse = product(b, form(@bracket, combine(r, q, Q_ONE, @scale), p))
    poly_eq?(@input, difference(@forward, @reverse))

  # Search for transvections x -> x + t L(x,u) u. Solve for every
  # entry of L, including its diagonal, simultaneously
  # from the first variation of B, then replay for arbitrary t and u.
  -> shear(x, y, u)
    basis = []
    columns = []
    uy = form(@bracket, u, y)
    xu = form(@bracket, x, u)
    @n.times -> (i)
      j = 0
      while j < @n
        e = product(x[i], y[j])
        basis.push(e)
        columns.push(poly_add(product(form(e, x, u), uy), product(xu, form(e, y, u))))
        j += 1
    weights = dependency(columns)
    if weights == nil
      return nil
    l = {}
    basis.each_with_index -> (e, i) poly_add_scaled!(l, e, weights[i])
    if l.empty?()
      return nil
    poly_scale(l, q_div(Q_ONE, l[@order.leading(l)]))

  -> nested(x, y, z)
    product(form(@coefficient, x, y), form(@coefficient, combine(x, y, @merge[0], @merge[1]), z))

  # Fit the merged momentum from equality of outgoing states alone.
  # Solve on one symbolic component, then require all components of both
  # paths to agree. The terminal function is completely unrestricted.
  -> merge_terms(r, p, q)
    direct = combine(combine(r, p, Q_ONE, @scale), q, Q_ONE, @scale)
    reversed = combine(combine(r, q, Q_ONE, @scale), p, Q_ONE, @scale)
    relation = dependency([poly_scale(p[0], @scale), poly_scale(q[0], @scale), difference(direct[0], r[0])])
    if relation == nil || q_zero?(relation[2])
      return nil
    @merge = [q_div(q_neg(relation[0]), relation[2]), q_div(q_neg(relation[1]), relation[2])]
    merged = combine(p, q, @merge[0], @merge[1])
    after = combine(r, merged, Q_ONE, @scale)
    @n.times -> (i)
      if !poly_eq?(after[i], direct[i]) || !poly_eq?(after[i], reversed[i])
        return nil
    merged

  # Solve for the entire relation among the two paths and a one-step
  # word. Allow an independent coefficient on every p_i*q_j, with no
  # occurrence of the running state. Those are precisely the coefficients
  # a common prefix can leave outside the induction hypothesis.
  -> invariant(r, p, q, merged)
    single = form(@bracket, r, merged)
    terms = []
    columns = [@forward, @reverse]
    @n.times -> (i)
      @n.times -> (j)
        terms.push(product(r[i], p[j]))
        columns.push(product(product(p[i], q[j]), single))
    weights = dependency(columns)
    if weights == nil || q_zero?(weights[0]) || weights[1] != q_neg(weights[0])
      return nil
    k = {}
    terms.each_with_index -> (term, i)
      poly_add_scaled!(k, term, q_div(q_neg(weights[i+2]), weights[0]))
    k.empty?() ? nil : k

  -> infer()
    r = block(0)
    p = block(1)
    q = block(2)
    merged = merge_terms(r, p, q)
    if merged == nil
      return false
    @coefficient = invariant(r, p, q, merged)
    if @coefficient == nil
      return false
    @symmetry = shear(r, p, q)
    @jacobi = dependency([nested(r, p, q), nested(r, q, p), nested(p, q, r)])
    @symmetry != nil && @jacobi != nil && @jacobi.all?(-> (v) !q_zero?(v))

# The existential route shares reconstruction with the polynomial-only
# command. Try both orientations. DETOUR must check any extra conditions.
+ ExchangeWitness
  -> propose(ex)
    opened = dest_lam_fresh(ex, [])
    f = opened[0]
    body = opened[1]
    if binop_opcode(body) == OP_AND
      body = body.a.b
    ty = f.ty.dom
    if !["real", "rat"].include?(ty.name)
      return []
    axes = []
    while axes.size < 12
      binder = dest_unop_op(body, OP_ALL)
      if binder == nil || binder.tag != :lam || !ty_eq(binder.ty, ty)
        break
      opened = dest_lam_fresh(binder, axes + [f])
      axes.push(opened[0])
      body = opened[1]
    n = axes.size / 3
    if n < 2 || axes.size != 3*n || binop_opcode(body) != OP_EQ ||
        !ty_eq(f.ty, ty_funs(Array.new(2*n, ty), ty))
      return []
    left = tm_free_in?(f, body.a.b)
    if left == tm_free_in?(f, body.b)
      return []
    model = ExchangeModel.new(ty, n)
    if !model.read(left ? body.b : body.a.b, axes)
      return []
    scales = [Q_ONE, model.scale]
    if model.scale[0] > 0
      s = q_make(model.scale[0].isqrt, model.scale[1].isqrt)
      if q_mul(s, s) == model.scale
        scales.push(s)
    steps = []
    scales.uniq.each -> (a)
      [a, q_neg(a)].each -> (q)
        steps.push("use " + discovery_function(poly_scale(model.bracket, q), model.ctx, ty, 2*n))
    steps

# Emit ordinary Satori declarations using just the list library. The
# generated proof has no access to pre-established exchange lemmas.
+ ExchangeCertificate
  -> new(@name, @model, @constants)
    @vec = @name + ".Point"
    @fields = ["x", "y", "z", "w"][0...@model.n]

  # In pattern definitions an existing constant denotes a pattern,
  # not a fresh variable. Avoid all input names, including other models.
  -> local_name(base)
    name = base
    while @constants.has_key?(name)
      name += "0"
    name

  -> coords(v)
    @fields.map -> (field) "(" + @vec + "." + field + " " + v + ")"

  -> scalar(q, text)
    q == Q_ONE ? text : "(" + show_lit(mk_lit(q, ty_real)) + ")*" + text

  -> form(poly)
    left = coords("p")
    right = coords("q")
    parts = []
    poly.each -> (id, c)
      m = @model.ctx.monos[id]
      parts.push(scalar(c, left[m[0]-1] + "*" + right[m[2]-@model.n-1]))
    parts.join(" + ")

  -> vector(a, b, x, y)
    terms = []
    left = coords(x)
    right = coords(y)
    @model.n.times -> (i)
      terms.push("(" + scalar(a, left[i]) + " + " + scalar(b, right[i]) + ")")
    @vec + ".mk " + terms.join(" ")

  -> cyclic(a, b, c)
    h = @name
    "[h].k [a] [b] * [h].k ([h].merge [a] [b]) [c]"

  -> emit()
    h = @name
    v = @vec
    fields = @fields.map -> (field) "(" + field + " : ℝ)"
    r = local_name("r")
    p = local_name("p")
    q = local_name("q")
    args = (coords(r) + coords(p) + coords(q)).join(" ")
    move = vector(Q_ONE, @model.scale, "r", "p")
    merge = vector(@model.merge[0], @model.merge[1], "p", "q")
    coeff = form(@model.coefficient)
    parts = []
    @fields.each -> (field)
      parts.push("([v].[field] p + t * [h].axis p u * [v].[field] u)")
    jac = @model.jacobi
    terms = [cyclic("p", "q", "s"), cyclic("p", "s", "q"), cyclic("q", "s", "p")]
    law = []
    terms.each_with_index -> (t, i) law.push(scalar(jac[i], t))
    formulas = "[h].br, [h].move, [h].merge, [h].k"
    src = [
      "structure [v] := " + fields.join(" "),
      "-> [h].br (p q : [v]) : ℝ := " + form(@model.bracket),
      "-> [h].k (p q : [v]) : ℝ := " + coeff,
      "-> [h].move (r p : [v]) : [v] := " + move,
      "-> [h].merge (p q : [v]) : [v] := " + merge,
      "",
      "+ [h].reconstruct ([r] [p] [q] : [v]) :",
      "    [h] [args] = [h].br [r] [p] * [h].br ([h].move [r] [p]) [q] - [h].br [r] [q] * [h].br ([h].move [r] [q]) [p]",
      "  simp \[[h], [formulas]] <;> ring",
      "+ [h].factor ([r] [p] [q] : [v]) :",
      "    [h] [args] = [h].k [p] [q] * [h].br [r] ([h].merge [p] [q])",
      "  simp \[[h], [formulas]] <;> ring",
      "+ [h].skew (p q : [v]) : [h].br p q + [h].br q p = 0",
      "  unfold [h].br; ring",
      "+ [h].linear (p q s : [v]) : [h].br ([h].merge p q) s = [h].br p s + [h].br q s",
      "  simp \[[h].merge, [h].br] <;> ring",
      "+ [h].scale (p q : [v]) : [h].k p q = " + scalar(@model.scale, h + ".br p q"),
      "  simp \[[h].br, [h].k] <;> ring",
      "+ [h].jacobi (p q s : [v]) :",
      "    " + law.join(" +\n    ") + " = 0",
      "  simp \[[formulas]] <;> ring",
      "",
      "-> [h].axis (p q : [v]) : ℝ := " + form(@model.symmetry),
      "-> [h].act (p u : [v]) (t : ℝ) : [v] := [v].mk " + parts.join(" "),
      "+ [h].symmetry (p q u : [v]) (t : ℝ) :",
      "    [h].br ([h].act p u t) ([h].act q u t) = [h].br p q",
      "  simp \[[h].br, [h].act, [h].axis] <;> ring",
      "+ [h].fixed (p u : [v]) (t : ℝ) : [h].axis ([h].act p u t) u = [h].axis p u",
      "  simp \[[h].act, [h].axis] <;> ring",
      "+ [h].inverse (p u : [v]) (t : ℝ) : [h].act ([h].act p u t) u (0-t) = p",
      "  induction p",
      "  rw \[[h].act.def, [h].fixed]",
      "  simp \[[h].act]",
      "  congr 1 <;> ring"
    ]
    (src + reduction() + invariant(r, p, q, args)).join("\n")

  # Close the loop on the original input without expanding the quartic
  # at transformed coordinates. Transport each of the two paths instead.
  -> invariant(r, p, q, args)
    h = @name
    v = @vec
    u = local_name("u")
    t = local_name("t")
    a = "([h].act [r] [u] [t])"
    b = "([h].act [p] [u] [t])"
    c = "([h].act [q] [u] [t])"
    [
      "+ [h].invariant ([r] [p] [q] [u] : [v]) ([t] : ℝ) :",
      "    [h] " + coords(a).join(" "),
      "      " + coords(b).join(" "),
      "      " + coords(c).join(" ") + " =",
      "    [h] [args]",
      "  rw \[[h].reconstruct [a] [b] [c], [h].reconstruct [r] [p] [q]]",
      "  simp only \[[h].transport, [h].symmetry]"
    ]

  -> reduction()
    p = local_name("p")
    ps = local_name("ps")
    r = local_name("r")
    h = @name
    v = @vec
    [
      "",
      "-> [h].word (f : [v] → ℝ) : list [v] → [v] → ℝ",
      "  | \[], [r] => f [r]",
      "  | [p] :: [ps], [r] => [h].br [r] [p] * [h].word f [ps] ([h].move [r] [p])",
      "",
      "+ [h].advance (r p q : [v]) : [h].move ([h].move r p) q = [h].move r ([h].merge p q)",
      "  simp \[[h].move, [h].merge]",
      "  congr 1 <;> ring",
      "+ [h].comm (p q : [v]) : [h].merge p q = [h].merge q p",
      "  unfold [h].merge",
      "  congr 1 <;> ring",
      "+ [h].tail (r p q : [v]) (z : ℝ) :",
      "    [h].br r p * ([h].br ([h].move r p) q * z) - [h].br r q * ([h].br ([h].move r q) p * z) =",
      "    [h].k p q * ([h].br r ([h].merge p q) * z)",
      "  simp \[[h].br, [h].move, [h].merge, [h].k] <;> ring",
      "+ [h].transport (r p u : [v]) (t : ℝ) :",
      "    [h].move ([h].act r u t) ([h].act p u t) = [h].act ([h].move r p) u t",
      "  simp \[[h].move, [h].act, [h].axis]",
      "  congr 1 <;> ring",
      "+ [h].covariance (f : [v] → ℝ) (u : [v]) (t : ℝ) (xs : list [v]) :",
      "    ∀ r : [v], [h].word f (map (fun a => [h].act a u t) xs) ([h].act r u t) =",
      "      [h].word (fun a => f ([h].act a u t)) xs r",
      "  induction xs with r a xs ih r",
      "  · simp only \[map, [h].word]",
      "  · simp only \[map, [h].word]",
      "    rw \[[h].symmetry r a u t, [h].transport r a u t, ih]"
    ]

  # Try the pointwise statement first. When prepending a letter changes
  # the recursive state the fixed-state hypothesis won't match. Generalize
  # it and let rewriting infer the required state from the recursive call.
  -> lift(session)
    h = @name
    v = @vec
    [false, true].each -> (general)
      binder = general ? " : ∀ r : [v]," : " (r : [v]) :"
      names = general ? "r a xs ih r" : "a xs ih"
      script = [
        "+ [h].swap (f : [v] → ℝ) (p q : [v]) (xs ys : list [v])" + binder,
        "    [h].word f (xs ++ (p :: q :: ys)) r - [h].word f (xs ++ (q :: p :: ys)) r =",
        "      [h].k p q * [h].word f (xs ++ ([h].merge p q :: ys)) r",
        "  induction xs with " + names,
        "  · simp only \[append, [h].word]",
        "    rw \[[h].advance r p q, [h].advance r q p, [h].comm q p]",
        "    exact [h].tail r p q ([h].word f ys ([h].move r ([h].merge p q)))",
        "  · simp only \[append, [h].word]",
        "    have factor : ∀ d e g : ℝ, d * (e - g) = d * e - d * g := by intro d e g; ring",
        "    rw \[← factor, ih]",
        "    ring"
      ].join("\n")
      cmd = parse_program(script)[0]
      session.elab.reset_counter
      session.elab.begin_decl_shapes
      goal = session.elab.elab_prop(cmd.ty, cmd.binders, true)
      begin
        session.prove_with_tactics(goal[0], goal[1], cmd.tactics)
        return script
      rescue failed
        if general
          raise failed
    raise "no inductive exchange invariant"

+ ExchangeDiscovery
  -> new(@session)
    nil

  -> recover(body)
    axes = []
    while body.tag == :lam && axes.size < 12 && ty_eq(body.ty, ty_real)
      opened = dest_lam_fresh(body, axes)
      body = opened[1]
      axes.push(opened[0])
    model = ExchangeModel.new(ty_real, axes.size / 3)
    if !model.read(body, axes) || !model.infer()
      return nil
    model

  -> check(text)
    parse_program(text).each -> (cmd)
      @session.elab.reset_counter
      @session.exec(cmd)
      if cmd.kind == :theorem
        proof = @session.theorems[cmd.name]
        if proof == nil || !proof.hyps.empty?() || !proof.concl.cl || auto_registration_error(proof.tags) != nil
          raise "failed to certify " + cmd.name
    text

  -> complete(src)
    commands = parse_program(src)
    if commands.empty?() || commands.size > 16
      raise "expected one to sixteen exchange polynomials"
    @session.run_import("list")
    out = ["import list", src.strip]
    failed = []
    commands.each -> (c)
      if c.kind != :def || !c.eqns.empty?()
        raise "expected only polynomial definitions"
      @session.elab.reset_counter
      @session.exec(c)
    commands.each -> (c)
      model = recover(@session.k.defs[c.name].concl.b)
      if model == nil
        failed.push(c.name)
        next
      certificate = ExchangeCertificate.new(c.name, model, @session.k.consts)
      out.push(check(certificate.emit()))
      out.push(check(certificate.lift(@session)))
    if !failed.empty?()
      raise "unsupported exchange: " + failed.join(", ")
    if @session.failures != 0
      raise "failed to check exchange laws"
    out.join("\n\n")

-> satori_discover_exchange(root, args)
  if args.size != 2
    << "usage: satori discover-exchange FILE.sat"
    return 1
  begin
    s = Session.new(root)
    s.quiet = true
    s.suppress_stdout = true
    s.load_prelude
    << ExchangeDiscovery.new(s).complete(File.read(args[1]))
    0
  rescue err
    << "-- discover-exchange: " + err.to_s
    1
