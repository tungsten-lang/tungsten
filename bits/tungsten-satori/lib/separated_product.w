# Recover products of linear forms on disjoint variables. Each monomial
# picks one variable per factor. Relative to any seed monomial, the only
# seed variable that never co-occurs with x belongs to x's own factor.
+ SeparatedProduct
  -> propose(ex)
    functions = []
    body = nil
    while ex != nil && ex.tag == :lam && functions.size < 5
      opened = dest_lam_fresh(ex, functions)
      functions.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    if functions.size < 2 || !functions[0].ty.fun?()
      return []
    if binop_opcode(body) == OP_AND
      body = body.a.b
    axes = []
    while axes.size < 10
      binder = dest_unop_op(body, OP_ALL)
      if binder == nil || binder.tag != :lam
        break
      opened = dest_lam_fresh(binder, functions + axes)
      axes.push(opened[0])
      body = opened[1]
    if binop_opcode(body) != OP_EQ || axes.size < functions.size
      return []
    ty = axes[0].ty
    if !["real", "rat"].include?(ty.name) || !axes.all?(-> (v) ty_eq(v.ty, ty))
      return []
    expected = ty_funs(axes.map(-> (_) ty), ty)
    if !functions.all?(-> (v) ty_eq(v.ty, expected))
      return []
    product = body.a.b
    i = functions.size-1
    while i > 0
      if binop_opcode(product) != OP_MUL || !tm_eq(product.b, mk_apps(functions[i], axes))
        return []
      product = product.a.b
      i -= 1
    if !tm_eq(product, mk_apps(functions[0], axes))
      return []
    ctx = RingCtx.new(ty.name)
    axes.each -> (v) ctx.atom(v)
    recurrence_ring_cost(body.b, ty.name, [1024], 5, 96)
    poly = ring_norm(body.b, ty.name, ctx)
    if poly.empty?() || poly.size > 96
      return []
    count = functions.size
    neighbors = {}
    poly.each -> (id, _)
      m = ctx.monos[id]
      if m.size != 2*count
        return []
      mask = 0
      i = 0
      while i < m.size
        if m[i+1] != 1 || m[i] > axes.size
          return []
        mask = mask | (1 << m[i])
        i += 2
      i = 0
      while i < m.size
        j = m[i]
        neighbors[j] = (neighbors[j] || 0) | (mask - (1 << j))
        i += 2
    first = poly.keys[0]
    seed = ctx.monos[first]
    groups = []
    count.times -> (_) groups.push([])
    neighbors.each -> (axis, mask)
      group = nil
      count.times -> (k)
        if (mask & (1 << seed[2*k])) == 0
          if group != nil
            return []
          group = k
      if group == nil
        return []
      groups[group].push(axis)
    size = 1
    groups.each -> (group) size *= group.size
    if size != poly.size
      return []
    # Fix all but one scale by normalizing the seed coefficients to 1.
    # A single-coordinate substitution then determines each coefficient.
    names = axes.map -> (v) tm_show(v)
    forms = []
    groups.each_with_index -> (group, k)
      terms = []
      group.each -> (axis)
        mono = 0
        count.times -> (j)
          index = j == k ? axis : seed[2*j]
          mono = ctx.mono_mul(mono, ctx.intern_mono([index, 1]))
        q = poly[mono]
        if q == nil
          return []
        if k > 0
          q = q_div(q, poly[first])
        coeff = q == Q_ONE ? "" : "(" + show_lit(mk_lit(q, ty)) + ")*"
        terms.push(coeff + names[axis-1])
      forms.push("fun " + names.join(" ") + " => " + terms.join(" + "))
    # Cyclic permutations give competing routes for labeled factors.
    # The kernel checks all mixed terms and any additional constraints.
    routes = []
    count.times -> (k)
      routes.push("use " + (forms[k...count] + forms[0...k]).join(", "))
    routes
