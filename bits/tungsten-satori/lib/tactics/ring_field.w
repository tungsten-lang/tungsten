# Ring equality, complex ring projection, and field_simp normalization.

+ Prover
  -> ring_equality_proof(c)
    e = dest_binop(c, "=")
    if e == nil
      fail("ring: goal is not an equation")
    if type_of(e[0]).fun?
      if tm_eq(e[0], e[1])
        return @k.refl(e[0])
      v = mk_var(fresh_name("x", e), type_of(e[0]).dom)
      at_v = @d.beta_eta_term(@k.eq_tm(mk_app(e[0], v), mk_app(e[1], v)))
      return funext_proof(e[0], e[1], v, ring_equality_proof(at_v))
    lhs_ty = type_of(e[0])
    if lhs_ty.tag == :c && lhs_ty.name == "complex"
      if tm_eq(e[0], e[1])
        return @k.refl(e[0])
      ext_th = @session.theorem("complex.ext")
      if ext_th != nil
        return complex_ring_equality_proof(e[0], e[1], lhs_ty, ext_th)
    begin
      return @k.ring_eq(e[0], e[1])
    rescue original
      congruent = ring_congruence(e[0], e[1], [192], false)
      if congruent != nil
        return congruent
      # Try checked defining equations only after ordinary ring normalization.
      # Normalize the two sides separately so the final polynomial check and
      # its trust tag remain the same as an explicit unfold followed by ring.
      begin
        rules = auto_relation_definitions([c])
        simplifier = Simp.new(@d, rules)
        simplifier.step_limit = 4096
        left = simplifier.simp_definition_conv(e[0])
        right = simplifier.simp_definition_conv(e[1])
        lhs = dest_binop(left.concl, "=")[1]
        rhs = dest_binop(right.concl, "=")[1]
        if (!tm_eq(lhs, e[0]) || !tm_eq(rhs, e[1])) && auto_small_term?(lhs, [8192]) && auto_small_term?(rhs, [8192])
          begin
            middle = @k.ring_eq(lhs, rhs)
          rescue not_polynomial
            middle = ring_congruence(lhs, rhs, [192], false)
          if middle != nil
            return @k.trans(left, @k.trans(middle, @k.sym(right)))
      rescue e2
        0
      fail(original.to_s)

  -> complex_ring_proj_proof(proj_fn, lhs, rhs)
    pl = mk_app(proj_fn, lhs)
    pr = mk_app(proj_fn, rhs)
    extra = []
    @session.eqns_of("cpow_nat").each -> (eqth)
      extra.push(named_equation(eqth, "cpow_nat"))
    s = Simp.new(@d, extra, @session.simp_by_head, @session.simp_general)
    s.step_limit = 4096
    leq = s.simp_conv(pl, 0)
    req = s.simp_conv(pr, 0)
    l1 = dest_binop(leq.concl, "=")[1]
    r1 = dest_binop(req.concl, "=")[1]
    mid = nil
    begin
      mid = @k.ring_eq(l1, r1)
    rescue err1
      mid = ring_congruence(l1, r1, [192], false)
    if mid == nil
      defs = auto_relation_definitions([lhs, rhs, l1, r1])
      s2 = Simp.new(@d, defs, @session.simp_by_head, @session.simp_general)
      s2.step_limit = 4096
      leq2 = s2.simp_conv(l1, 0)
      req2 = s2.simp_conv(r1, 0)
      l2 = dest_binop(leq2.concl, "=")[1]
      r2 = dest_binop(req2.concl, "=")[1]
      leq = @k.trans(leq, leq2)
      req = @k.trans(req, req2)
      mid = ring_equality_proof(@k.eq_tm(l2, r2))
    @k.trans(leq, @k.trans(mid, @k.sym(req)))

  -> complex_ring_equality_proof(lhs, rhs, cx_ty, ext_th)
    re_fn = @k.mk_const("complex.re", ty_fun(cx_ty, ty_real))
    im_fn = @k.mk_const("complex.im", ty_fun(cx_ty, ty_real))
    re_prf = complex_ring_proj_proof(re_fn, lhs, rhs)
    im_prf = complex_ring_proj_proof(im_fn, lhs, rhs)
    @k.mp(@k.mp(@k.spec(rhs, @k.spec(lhs, ext_th)), re_prf), im_prf)

  -> field_has_div?(tm, ty)
    if tm.tag != :app
      return false
    if !ty_eq(type_of(tm), ty)
      return false
    if tm.a.tag == :const && tm.a.op == OP_NEG
      return field_has_div?(tm.b, ty)
    if tm.a.tag == :app && tm.a.a.tag == :const
      op = tm.a.a.op
      if op == OP_DIV
        return true
      if op == OP_ADD || op == OP_SUB || op == OP_MUL
        return field_has_div?(tm.a.b, ty) || field_has_div?(tm.b, ty)
      if op == OP_POW && ty_eq(type_of(tm.b), TY_NAT_SINGLETON)
        return field_has_div?(tm.a.b, ty)
    false

  -> field_extract_nat_cast(tm)
    t = tm
    if t.tag == :app && t.a.tag == :const && t.a.name == "real_of_rat"
      t = t.b
    if t.tag == :app && t.a.tag == :const && t.a.name == "rat_of_int"
      t = t.b
    if t.tag == :app && t.a.tag == :const && t.a.name == "int_of_nat"
      return t.b
    nil

  -> field_prove_pos(goal, hints, tm, ty, sfx, depth = 0)
    if depth > 8
      return nil
    zero = mk_lit(Q_ZERO, ty)
    lt_c = @k.mk_const("<", ty_funs([ty, ty], TY_BOOL_SINGLETON))
    want = mk_apps(lt_c, [zero, tm])
    if tm.tag == :app && tm.a.tag == :app && tm.a.a.tag == :const
      op = tm.a.a.op
      if op == OP_MUL
        pa = field_prove_pos(goal, hints, tm.a.b, ty, sfx, depth + 1)
        if pa != nil
          pb = field_prove_pos(goal, hints, tm.b, ty, sfx, depth + 1)
          if pb != nil
            mp_lem = @session.theorem("mul_pos" + sfx)
            if mp_lem != nil
              return @k.mp(@k.mp(@k.spec(tm.b, @k.spec(tm.a.b, mp_lem)), pa), pb)
      elsif op == OP_DIV
        pa = field_prove_pos(goal, hints, tm.a.b, ty, sfx, depth + 1)
        if pa != nil
          pb = field_prove_pos(goal, hints, tm.b, ty, sfx, depth + 1)
          if pb != nil
            dp_lem = @session.theorem("div_pos" + sfx)
            if dp_lem != nil
              return @k.mp(@k.mp(@k.spec(tm.b, @k.spec(tm.a.b, dp_lem)), pa), pb)
      elsif op == OP_POW && ty_eq(type_of(tm.b), TY_NAT_SINGLETON)
        pa = field_prove_pos(goal, hints, tm.a.b, ty, sfx, depth + 1)
        if pa != nil
          pp_lem = @session.theorem("pow_pos" + sfx)
          if pp_lem != nil
            return @k.mp(@k.spec(tm.b, @k.spec(tm.a.b, pp_lem)), pa)
    if ty_eq(ty, ty_real)
      sp = strip_app(tm)
      if sp[0].tag == :const
        if sp[0].name == "exp" && sp[1].size == 1 && @session.theorem("exp_pos") != nil
          return @k.spec(sp[1][0], @session.theorem("exp_pos"))
        if sp[0].name == "rpow" && sp[1].size == 2 && @session.theorem("rpow.pos") != nil
          return @k.spec(sp[1][1], @k.spec(sp[1][0], @session.theorem("rpow.pos")))
    nat_arg = field_extract_nat_cast(tm)
    if nat_arg != nil
      nsp = strip_app(nat_arg)
      if ty_eq(ty, ty_real) && nsp[0].tag == :const && nsp[0].name == "fact" && nsp[1].size == 1 && @session.theorem("fact_cast_pos") != nil
        return @k.spec(nsp[1][0], @session.theorem("fact_cast_pos"))
      cp_lem = @session.theorem("cast_pos" + sfx)
      if cp_lem != nil
        lt_nat = @k.mk_const("<", ty_funs([TY_NAT_SINGLETON, TY_NAT_SINGLETON], TY_BOOL_SINGLETON))
        saved_om = @omega_mode
        @omega_mode = true
        pnat = nil
        begin
          pnat = arith_prove(goal.with_concl(mk_apps(lt_nat, [mk_lit(0, TY_NAT_SINGLETON), nat_arg])), hints)
        rescue err_om
          pnat = nil
        @omega_mode = saved_om
        if pnat != nil
          return @k.eq_mp(@k.sym(@k.spec(nat_arg, cp_lem)), pnat)
    extra = [] + hints
    pos_facts(tm, extra, {})
    saved_nl = @nl_mode
    @nl_mode = true
    res = nil
    begin
      res = arith_prove(goal.with_concl(want), extra)
    rescue err_pos
      res = nil
    @nl_mode = saved_nl
    res

  -> field_prove_nonzero(goal, hints, tm, ty, sfx, depth = 0)
    if depth > 8
      fail("field_simp: could not prove denominator nonzero: " + tm_show(tm))
    zero = mk_lit(Q_ZERO, ty)
    if tm.tag == :app && tm.a.tag == :app && tm.a.a.tag == :const
      op = tm.a.a.op
      if op == OP_MUL
        mnz = @session.theorem("mul_ne_zero" + sfx)
        if mnz != nil
          begin
            na = field_prove_nonzero(goal, hints, tm.a.b, ty, sfx, depth + 1)
            nb = field_prove_nonzero(goal, hints, tm.b, ty, sfx, depth + 1)
            return @k.mp(@k.mp(@k.spec(tm.b, @k.spec(tm.a.b, mnz)), na), nb)
          rescue err_m
            0
      elsif op == OP_DIV
        dei = @session.theorem("div_eq_iff" + sfx)
        if dei != nil
          begin
            na = field_prove_nonzero(goal, hints, tm.a.b, ty, sfx, depth + 1)
            nb = field_prove_nonzero(goal, hints, tm.b, ty, sfx, depth + 1)
            mul_c = @k.mk_const("*", ty_funs([ty, ty], ty))
            h0 = @k.eq_tm(tm, zero)
            iff0 = @k.mp(@k.spec(tm.b, @k.spec(zero, @k.spec(tm.a.b, dei))), nb)
            a_eq = @k.trans(@k.eq_mp(iff0, @k.assume(h0)), @k.ring_eq(mk_apps(mul_c, [zero, tm.b]), zero))
            return @k.not_intro(h0, @k.not_elim(na, a_eq))
          rescue err_d
            0
      elsif op == OP_POW && ty_eq(type_of(tm.b), TY_NAT_SINGLETON)
        pez = @session.theorem("pow_eq_zero" + sfx)
        if pez != nil
          begin
            na = field_prove_nonzero(goal, hints, tm.a.b, ty, sfx, depth + 1)
            h0 = @k.eq_tm(tm, zero)
            a0 = @k.mp(@k.spec(tm.b, @k.spec(tm.a.b, pez)), @k.assume(h0))
            return @k.not_intro(h0, @k.not_elim(na, a0))
          rescue err_p
            0
    p = field_prove_pos(goal, hints, tm, ty, sfx, depth)
    if p != nil
      return arith_prove(Goal.new([], [], @k.neg_tm(@k.eq_tm(tm, zero))), [p])
    extra = [] + hints
    pos_facts(tm, extra, {})
    saved_nl = @nl_mode
    @nl_mode = true
    res = nil
    begin
      res = arith_prove(goal.with_concl(@k.neg_tm(@k.eq_tm(tm, zero))), extra)
    rescue err_nz
      @nl_mode = saved_nl
      fail("field_simp: could not prove denominator nonzero: " + tm_show(tm))
    @nl_mode = saved_nl
    res

  # Prove (a / b) * c = (a * c) / b using div_def and ring_eq.
  -> field_shift_div_mul(a, b, c, ty, div_def)
    mul_c = @k.mk_const("*", ty_funs([ty, ty], ty))
    ac = mk_apps(mul_c, [a, c])
    e1 = @k.spec(b, @k.spec(a, div_def))
    e2 = @k.spec(b, @k.spec(ac, div_def))
    lhs_step = combination_binop("*", ty, e1, @k.refl(c))
    mid = @k.ring_eq(dest_binop(lhs_step.concl, "=")[1], dest_binop(e2.concl, "=")[1])
    @k.trans(lhs_step, @k.trans(mid, @k.sym(e2)))

  # Build prop equality: ⊢ (n_l / d_l = n_r / d_r) = (n_l * d_r = n_r * d_l)
  -> field_frac_eq_iff(n_l, d_l, ne_l, n_r, d_r, ne_r, ty, div_def, div_eq_iff, eq_div_iff)
    div_c = @k.mk_const("/", ty_funs([ty, ty], ty))
    mul_c = @k.mk_const("*", ty_funs([ty, ty], ty))
    eq_c = @k.mk_const("=", ty_funs([ty, ty], TY_BOOL_SINGLETON))
    rhs_frac = mk_apps(div_c, [n_r, d_r])
    iff1 = @k.mp(@k.spec(d_l, @k.spec(rhs_frac, @k.spec(n_l, div_eq_iff))), ne_l)
    sh = field_shift_div_mul(n_r, d_r, d_l, ty, div_def)
    iff2 = @d.ap_term(mk_app(eq_c, n_l), sh)
    iff3 = @k.mp(@k.spec(d_r, @k.spec(mk_apps(mul_c, [n_r, d_l]), @k.spec(n_l, eq_div_iff))), ne_r)
    @k.trans(iff1, @k.trans(iff2, iff3))

  # Normalize tm into [num, den, eq_thm (⊢ tm = num / den), ne_thm (⊢ den ≠ 0)].
  -> field_norm(goal, hints, tm, ty, sfx)
    one = mk_lit(Q_ONE, ty)
    zero = mk_lit(Q_ZERO, ty)
    add_c = @k.mk_const("+", ty_funs([ty, ty], ty))
    sub_c = @k.mk_const("-", ty_funs([ty, ty], ty))
    mul_c = @k.mk_const("*", ty_funs([ty, ty], ty))
    div_c = @k.mk_const("/", ty_funs([ty, ty], ty))
    neg_c = @k.mk_const("neg", ty_fun(ty, ty))
    eq_div_iff = @session.theorem("eq_div_iff" + sfx)
    div_eq_iff = @session.theorem("div_eq_iff" + sfx)
    div_def = @session.theorem("div_def" + sfx)
    mul_ne_zero = @session.theorem("mul_ne_zero" + sfx)
    ne1 = arith_prove(Goal.new([], [], @k.neg_tm(@k.eq_tm(one, zero))), [])
    if !field_has_div?(tm, ty)
      iff = @k.mp(@k.spec(one, @k.spec(tm, @k.spec(tm, eq_div_iff))), ne1)
      eq_th = @k.eq_mp(@k.sym(iff), @k.ring_eq(mk_apps(mul_c, [tm, one]), tm))
      return [tm, one, eq_th, ne1]
    if tm.a.tag == :const && tm.a.op == OP_NEG
      r1 = field_norm(goal, hints, tm.b, ty, sfx)
      n1 = r1[0]
      d1 = r1[1]
      nn1 = mk_app(neg_c, n1)
      step1 = @d.ap_term(neg_c, r1[2])
      e_in = @d.ap_term(neg_c, @k.spec(d1, @k.spec(n1, div_def)))
      e_out = @k.spec(d1, @k.spec(nn1, div_def))
      mid = @k.ring_eq(dest_binop(e_in.concl, "=")[1], dest_binop(e_out.concl, "=")[1])
      return [nn1, d1, @k.trans(step1, @k.trans(e_in, @k.trans(mid, @k.sym(e_out)))), r1[3]]
    op = tm.a.a.op
    a = tm.a.b
    b = tm.b
    if op == OP_ADD || op == OP_SUB
      r1 = field_norm(goal, hints, a, ty, sfx)
      r2 = field_norm(goal, hints, b, ty, sfx)
      n1 = r1[0]
      d1 = r1[1]
      n2 = r2[0]
      d2 = r2[1]
      op_str = op == OP_ADD ? "+" : "-"
      comb = combination_binop(op_str, ty, r1[2], r2[2])
      if tm_eq(d1, d2)
        num = mk_apps(op == OP_ADD ? add_c : sub_c, [n1, n2])
        lem = @session.theorem((op == OP_ADD ? "add_div" : "sub_div") + sfx)
        return [num, d1, @k.trans(comb, @k.sym(@k.spec(d1, @k.spec(n2, @k.spec(n1, lem))))), r1[3]]
      num = mk_apps(op == OP_ADD ? add_c : sub_c, [mk_apps(mul_c, [n1, d2]), mk_apps(mul_c, [d1, n2])])
      den = mk_apps(mul_c, [d1, d2])
      ne12 = @k.mp(@k.mp(@k.spec(d2, @k.spec(d1, mul_ne_zero)), r1[3]), r2[3])
      if op == OP_ADD
        dad = @session.theorem("div_add_div" + sfx)
        step = @k.mp(@k.mp(@k.spec(d2, @k.spec(n2, @k.spec(d1, @k.spec(n1, dad)))), r1[3]), r2[3])
        return [num, den, @k.trans(comb, step), ne12]
      # For subtraction: prove n1 / d1 - n2 / d2 = (n1 * d2 - d1 * n2) / (d1 * d2) via eq_div_iff + div_add_div on -n2
      nn2 = mk_app(neg_c, n2)
      dad = @session.theorem("div_add_div" + sfx)
      e_sub = combination_binop("-", ty, @k.spec(d1, @k.spec(n1, div_def)), @k.spec(d2, @k.spec(n2, div_def)))
      e_add = combination_binop("+", ty, @k.spec(d1, @k.spec(n1, div_def)), @k.spec(d2, @k.spec(nn2, div_def)))
      to_add = @k.trans(e_sub, @k.trans(@k.ring_eq(dest_binop(e_sub.concl, "=")[1], dest_binop(e_add.concl, "=")[1]), @k.sym(e_add)))
      dad_th = @k.mp(@k.mp(@k.spec(d2, @k.spec(nn2, @k.spec(d1, @k.spec(n1, dad)))), r1[3]), r2[3])
      num_eq = @k.ring_eq(mk_apps(add_c, [mk_apps(mul_c, [n1, d2]), mk_apps(mul_c, [d1, nn2])]), num)
      tail = @k.trans(to_add, @k.trans(dad_th, @d.ap_thm(@d.ap_term(div_c, num_eq), den)))
      return [num, den, @k.trans(comb, tail), ne12]
    if op == OP_MUL
      if !field_has_div?(a, ty)
        r2 = field_norm(goal, hints, b, ty, sfx)
        mda = @session.theorem("mul_div_assoc" + sfx)
        step1 = combination_binop("*", ty, @k.refl(a), r2[2])
        return [mk_apps(mul_c, [a, r2[0]]), r2[1], @k.trans(step1, @k.sym(@k.spec(r2[1], @k.spec(r2[0], @k.spec(a, mda))))), r2[3]]
      if !field_has_div?(b, ty)
        r1 = field_norm(goal, hints, a, ty, sfx)
        step1 = combination_binop("*", ty, r1[2], @k.refl(b))
        sh = field_shift_div_mul(r1[0], r1[1], b, ty, div_def)
        return [mk_apps(mul_c, [r1[0], b]), r1[1], @k.trans(step1, sh), r1[3]]
      r1 = field_norm(goal, hints, a, ty, sfx)
      r2 = field_norm(goal, hints, b, ty, sfx)
      dmd = @session.theorem("div_mul_div" + sfx)
      comb = combination_binop("*", ty, r1[2], r2[2])
      ne12 = @k.mp(@k.mp(@k.spec(r2[1], @k.spec(r1[1], mul_ne_zero)), r1[3]), r2[3])
      return [mk_apps(mul_c, [r1[0], r2[0]]), mk_apps(mul_c, [r1[1], r2[1]]), @k.trans(comb, @k.spec(r2[1], @k.spec(r2[0], @k.spec(r1[1], @k.spec(r1[0], dmd))))), ne12]
    if op == OP_POW && ty_eq(type_of(b), TY_NAT_SINGLETON)
      dp = @session.theorem("div_pow" + sfx)
      pez = @session.theorem("pow_eq_zero" + sfx)
      if dp == nil || pez == nil
        iff = @k.mp(@k.spec(one, @k.spec(tm, @k.spec(tm, eq_div_iff))), ne1)
        eq_th = @k.eq_mp(@k.sym(iff), @k.ring_eq(mk_apps(mul_c, [tm, one]), tm))
        return [tm, one, eq_th, ne1]
      r1 = field_norm(goal, hints, a, ty, sfx)
      pow_c = tm.a.a
      num = mk_apps(pow_c, [r1[0], b])
      den = mk_apps(pow_c, [r1[1], b])
      d_zero = @k.eq_tm(den, zero)
      ne_den = @k.not_intro(d_zero, @k.not_elim(r1[3], @k.mp(@k.spec(b, @k.spec(r1[1], pez)), @k.assume(d_zero))))
      step1 = @d.ap_thm(@d.ap_term(pow_c, r1[2]), b)
      step2 = @k.spec(b, @k.spec(r1[1], @k.spec(r1[0], dp)))
      return [num, den, @k.trans(step1, step2), ne_den]
    # op == OP_DIV
    if !field_has_div?(b, ty)
      hb_ne = field_prove_nonzero(goal, hints, b, ty, sfx)
      if !field_has_div?(a, ty)
        return [a, b, @k.refl(tm), hb_ne]
      r1 = field_norm(goal, hints, a, ty, sfx)
      dd = @session.theorem("div_div" + sfx)
      step1 = @d.ap_thm(@d.ap_term(div_c, r1[2]), b)
      ne_db = @k.mp(@k.mp(@k.spec(b, @k.spec(r1[1], mul_ne_zero)), r1[3]), hb_ne)
      return [r1[0], mk_apps(mul_c, [r1[1], b]), @k.trans(step1, @k.spec(b, @k.spec(r1[1], @k.spec(r1[0], dd)))), ne_db]
    r1 = field_norm(goal, hints, a, ty, sfx)
    r2 = field_norm(goal, hints, b, ty, sfx)
    n1 = r1[0]
    d1 = r1[1]
    n2 = r2[0]
    d2 = r2[1]
    eq_c = @k.mk_const("=", ty_funs([ty, ty], TY_BOOL_SINGLETON))
    frac2 = mk_apps(div_c, [n2, d2])
    f2_zero = @k.eq_tm(frac2, zero)
    # A sum of fractions may have a provably nonzero numerator only
    # after clearing the inner denominators. Keep hypotheses on b usable.
    h_f2_ne = nil
    begin
      h_f2_ne = field_prove_nonzero(goal, hints, frac2, ty, sfx)
    rescue err_frac
      hb_ne = field_prove_nonzero(goal, hints, b, ty, sfx)
      f2_to_b = @d.ap_thm(@d.ap_term(eq_c, @k.sym(r2[2])), zero)
      h_f2_ne = @k.not_intro(f2_zero, @k.not_elim(hb_ne, @k.eq_mp(f2_to_b, @k.assume(f2_zero))))
    n2_zero = @k.eq_tm(n2, zero)
    z_div = @k.trans(@d.ap_thm(@d.ap_term(div_c, @k.assume(n2_zero)), d2), @k.trans(@k.spec(d2, @k.spec(zero, div_def)), @k.ring_eq(mk_apps(mul_c, [zero, mk_apps(div_c, [one, d2])]), zero)))
    hn2_ne = @k.not_intro(n2_zero, @k.not_elim(h_f2_ne, z_div))
    den = mk_apps(mul_c, [d1, n2])
    num = mk_apps(mul_c, [n1, d2])
    ne_den = @k.mp(@k.mp(@k.spec(n2, @k.spec(d1, mul_ne_zero)), r1[3]), hn2_ne)
    comb = @k.mk_comb(@d.ap_term(div_c, r1[2]), r2[2])
    iff_outer = @k.mp(@k.spec(frac2, @k.spec(mk_apps(div_c, [num, den]), @k.spec(mk_apps(div_c, [n1, d1]), div_eq_iff))), h_f2_ne)
    dmd = @session.theorem("div_mul_div" + sfx)
    mul_rhs = @k.spec(d2, @k.spec(n2, @k.spec(den, @k.spec(num, dmd))))
    ne_big = @k.mp(@k.mp(@k.spec(d2, @k.spec(den, mul_ne_zero)), ne_den), r2[3])
    iff_inner = field_frac_eq_iff(n1, d1, r1[3], mk_apps(mul_c, [num, n2]), mk_apps(mul_c, [den, d2]), ne_big, ty, div_def, div_eq_iff, eq_div_iff)
    ring_ok = @k.ring_eq(mk_apps(mul_c, [n1, mk_apps(mul_c, [den, d2])]), mk_apps(mul_c, [mk_apps(mul_c, [num, n2]), d1]))
    inner_eq = @k.eq_mp(@k.sym(iff_inner), ring_ok)
    outer_eq = @k.eq_mp(@k.sym(iff_outer), @k.trans(inner_eq, @k.sym(mul_rhs)))
    [num, den, @k.trans(comb, outer_eq), ne_den]

  -> tac_field_simp(g, args)
    hints = []
    if args.size > 0
      if args.size < 2 || args[0].text != "\[" || args[args.size - 1].text != "]"
        fail("field_simp: expected optional \[h1, h2, ...] hints")
      inner = arr_sub(args, 1, args.size - 2)
      if inner.size > 0
        split_top(inner, ",").each -> (item)
          hints.push(proof_expr(g.goal, item))
    c = @d.beta_eta_term(g.goal.concl)
    rel = nil
    sides = dest_binop(c, "=")
    if sides != nil
      rel = "="
    else
      sides = dest_binop(c, "≤")
      if sides != nil
        rel = "≤"
      else
        sides = dest_binop(c, "<")
        if sides != nil
          rel = "<"
    if rel == nil
      fail("field_simp: goal must be =, ≤, or < over ℝ or ℚ")
    ty = type_of(sides[0])
    if !ty_eq(ty, ty_real) && !ty_eq(ty, ty_rat)
      fail("field_simp: expected ℝ or ℚ terms, got " + ty_show(ty))
    sfx = ty_eq(ty, ty_real) ? ".real" : ".rat"
    if @session.theorem("eq_div_iff" + sfx) == nil
      fail("field_simp: requires 'import arith'")
    one = mk_lit(Q_ONE, ty)
    mul_c = @k.mk_const("*", ty_funs([ty, ty], ty))
    div_c = @k.mk_const("/", ty_funs([ty, ty], ty))
    rel_c = @k.mk_const(rel, ty_funs([ty, ty], TY_BOOL_SINGLETON))
    div_def = @session.theorem("div_def" + sfx)
    r_l = field_norm(g.goal, hints, sides[0], ty, sfx)
    r_r = field_norm(g.goal, hints, sides[1], ty, sfx)
    n_l = r_l[0]
    d_l = r_l[1]
    n_r = r_r[0]
    d_r = r_r[1]
    lhs_has = field_has_div?(sides[0], ty)
    rhs_has = field_has_div?(sides[1], ty)
    if !lhs_has && !rhs_has
      if rel == "="
        return tac_ring(g)
      fail("field_simp: no field divisions found in goal")
    if rel == "="
      div_eq_iff = @session.theorem("div_eq_iff" + sfx)
      eq_div_iff = @session.theorem("eq_div_iff" + sfx)
      prop_step = nil
      new_lhs = nil
      new_rhs = nil
      if lhs_has && !rhs_has
        to_frac = @d.ap_thm(@d.ap_term(rel_c, r_l[2]), sides[1])
        iff1 = @k.mp(@k.spec(d_l, @k.spec(sides[1], @k.spec(n_l, div_eq_iff))), r_l[3])
        prop_step = @k.trans(to_frac, iff1)
        new_lhs = n_l
        new_rhs = mk_apps(mul_c, [sides[1], d_l])
      elsif !lhs_has && rhs_has
        to_frac = @k.mk_comb(@d.ap_term(rel_c, @k.refl(sides[0])), r_r[2])
        iff1 = @k.mp(@k.spec(d_r, @k.spec(n_r, @k.spec(sides[0], eq_div_iff))), r_r[3])
        prop_step = @k.trans(to_frac, iff1)
        new_lhs = mk_apps(mul_c, [sides[0], d_r])
        new_rhs = n_r
      else
        to_frac = @k.mk_comb(@d.ap_term(rel_c, r_l[2]), r_r[2])
        iff_both = field_frac_eq_iff(n_l, d_l, r_l[3], n_r, d_r, r_r[3], ty, div_def, div_eq_iff, eq_div_iff)
        prop_step = @k.trans(to_frac, iff_both)
        new_lhs = mk_apps(mul_c, [n_l, d_r])
        new_rhs = mk_apps(mul_c, [n_r, d_l])
      new_concl = @k.eq_tm(new_lhs, new_rhs)
      ring_prf = nil
      begin
        ring_prf = ring_equality_proof(new_concl)
      rescue err_r
        ring_prf = nil
      if ring_prf == nil && new_concl.has_widening_cast?
        cast_rules = []
        ["int_of_nat", "rat_of_int", "real_of_rat"].each -> (cast)
          bucket = @session.simp_by_head[cast]
          if bucket != nil
            bucket.each -> (rule)
              if (rule.name == cast + "_add" || rule.name == cast + "_mul") && rule.th.tags.size == 0
                cast_rules.push(rule)
        if cast_rules.size > 0
          cfold = Simp.new(@d, cast_rules)
          cl_eq = cfold.simp_conv(new_lhs, 0)
          cr_eq = cfold.simp_conv(new_rhs, 0)
          cl_rhs = dest_binop(cl_eq.concl, "=")[1]
          cr_rhs = dest_binop(cr_eq.concl, "=")[1]
          begin
            cmid = ring_equality_proof(@k.eq_tm(cl_rhs, cr_rhs))
            ring_prf = @k.trans(cl_eq, @k.trans(cmid, @k.sym(cr_eq)))
          rescue err_cr
            ring_prf = nil
      if ring_prf != nil
        return close(g, fit_concl(@k.eq_mp(@k.sym(prop_step), ring_prf), g.goal.concl))
      return refine(g, [g.goal.with_concl(new_concl)], ->(ts) fit_concl(@k.eq_mp(@k.sym(prop_step), ts[0]), g.goal.concl))
    # Inequality clearing (≤ or <): requires strictly positive denominators
    div_rel_iff = @session.theorem((rel == "≤" ? "div_le_iff" : "div_lt_iff") + sfx)
    rel_div_iff = @session.theorem((rel == "≤" ? "le_div_iff" : "lt_div_iff") + sfx)
    if lhs_has && !rhs_has
      pos_l = field_prove_pos(g.goal, hints, d_l, ty, sfx)
      if pos_l == nil
        fail("field_simp: could not prove denominator > 0 for inequality: " + tm_show(d_l))
      to_frac = @d.ap_thm(@d.ap_term(rel_c, r_l[2]), sides[1])
      iff1 = @k.mp(@k.spec(d_l, @k.spec(sides[1], @k.spec(n_l, div_rel_iff))), pos_l)
      prop_step = @k.trans(to_frac, iff1)
      new_concl = mk_apps(rel_c, [n_l, mk_apps(mul_c, [sides[1], d_l])])
      return refine(g, [g.goal.with_concl(new_concl)], ->(ts) fit_concl(@k.eq_mp(@k.sym(prop_step), ts[0]), g.goal.concl))
    if !lhs_has && rhs_has
      pos_r = field_prove_pos(g.goal, hints, d_r, ty, sfx)
      if pos_r == nil
        fail("field_simp: could not prove denominator > 0 for inequality: " + tm_show(d_r))
      to_frac = @k.mk_comb(@d.ap_term(rel_c, @k.refl(sides[0])), r_r[2])
      iff1 = @k.mp(@k.spec(d_r, @k.spec(n_r, @k.spec(sides[0], rel_div_iff))), pos_r)
      prop_step = @k.trans(to_frac, iff1)
      new_concl = mk_apps(rel_c, [mk_apps(mul_c, [sides[0], d_r]), n_r])
      return refine(g, [g.goal.with_concl(new_concl)], ->(ts) fit_concl(@k.eq_mp(@k.sym(prop_step), ts[0]), g.goal.concl))
    pos_l = field_prove_pos(g.goal, hints, d_l, ty, sfx)
    if pos_l == nil
      fail("field_simp: could not prove denominator > 0 for inequality: " + tm_show(d_l))
    pos_r = field_prove_pos(g.goal, hints, d_r, ty, sfx)
    if pos_r == nil
      fail("field_simp: could not prove denominator > 0 for inequality: " + tm_show(d_r))
    to_frac = @k.mk_comb(@d.ap_term(rel_c, r_l[2]), r_r[2])
    rhs_frac = mk_apps(div_c, [n_r, d_r])
    iff1 = @k.mp(@k.spec(d_l, @k.spec(rhs_frac, @k.spec(n_l, div_rel_iff))), pos_l)
    sh = field_shift_div_mul(n_r, d_r, d_l, ty, div_def)
    iff2 = @d.ap_term(mk_app(rel_c, n_l), sh)
    iff3 = @k.mp(@k.spec(d_r, @k.spec(mk_apps(mul_c, [n_r, d_l]), @k.spec(n_l, rel_div_iff))), pos_r)
    prop_step = @k.trans(to_frac, @k.trans(iff1, @k.trans(iff2, iff3)))
    new_concl = mk_apps(rel_c, [mk_apps(mul_c, [n_l, d_r]), mk_apps(mul_c, [n_r, d_l])])
    refine(g, [g.goal.with_concl(new_concl)], ->(ts) fit_concl(@k.eq_mp(@k.sym(prop_step), ts[0]), g.goal.concl))

