# Continuity, push_cast, and complex analyticity (canalytic) tactics.

+ Prover
  # ---- continuity tactic ----------------------------------------------------

  -> cont_congr(f_tm, g_tm, x, hf, y_var, eq_mid)
    congr_th = @session.theorem("continuous_at.congr")
    if congr_th == nil
      return nil
    bg = @d.beta_norm_conv(mk_app(g_tm, y_var))
    bf = @d.beta_norm_conv(mk_app(f_tm, y_var))
    eq_app = @k.trans(bg, @k.trans(eq_mid, @k.sym(bf)))
    agree = @k.gen(y_var, eq_app)
    @k.mp(@k.mp(@k.spec(x, @k.spec(g_tm, @k.spec(f_tm, congr_th))), hf), agree)

  -> cont_discharge_cond(goal, hints, extra_rules, cond, depth)
    if depth > 6
      return nil
    goal.hyps.each -> (h)
      if tm_eq(h[1], cond)
        return @k.assume(h[1])
    hints.each -> (th)
      if tm_eq(th.concl, cond)
        return th
    sp = strip_app(cond)
    if (sp[0].tag == :const && (sp[0].name == "continuous_at" || sp[0].name == "continuous_within_at")) || dest_binop(cond, "∧") != nil
      csub = cont_solve_goal(goal.with_concl(cond), hints, extra_rules, depth + 1)
      if csub != nil
        return csub
    extra = [] + hints
    pos_facts(cond, extra, {})
    saved_nl = @nl_mode
    @nl_mode = true
    res = nil
    begin
      res = arith_prove(goal.with_concl(cond), extra)
    rescue err_cd
      res = nil
    @nl_mode = saved_nl
    res

  -> cont_try_thm(goal, hints, extra_rules, th, v, body, x, depth)
    if th.concl.tv
      return nil
    avoid = goal.all_terms + [v, body, x, th.concl]
    steps = []
    qvars = []
    pvars = {}
    cur = th.concl
    while true
      q = dest_unop(cur, "∀")
      if q != nil && q.tag == :lam
        vp = dest_lam_fresh(q, avoid)
        avoid.push(vp[0])
        qvars.push(vp[0])
        pvars[vp[0].vkey] = true
        steps.push([:all, vp[0]])
        cur = vp[1]
      else
        imp = dest_binop(cur, "⇒")
        if imp != nil
          steps.push([:imp])
          cur = imp[1]
        else
          break
    leaves = []
    stk = [[[], cur]]
    while stk.size > 0
      it = stk.pop
      cj = dest_binop(it[1], "∧")
      if cj != nil
        stk.push([it[0] + [false], cj[1]])
        stk.push([it[0] + [true], cj[0]])
      else
        leaves.push(it)
    li = 0
    while li < leaves.size
      path = leaves[li][0]
      ltm = leaves[li][1]
      lsp = strip_app(ltm)
      if lsp[0].tag == :const && lsp[0].name == "continuous_at" && lsp[1].size == 2 && ty_eq(type_of(lsp[1][1]), ty_real)
        g_pat = lsp[1][0]
        pt_pat = lsp[1][1]
        app_pat = @d.beta_norm_term(mk_app(g_pat, v))
        mat = Matcher.new(pvars, {})
        if mat.m(pt_pat, x, 0, true) && mat.m(app_pat, body, 0, true)
          ok = true
          qi = 0
          while qi < qvars.size
            bval = mat.tm[qvars[qi].vkey]
            if bval == nil || tm_free_in?(v, bval)
              ok = false
              break
            qi += 1
          if ok
            inst_th = th
            si = 0
            while si < steps.size
              st = steps[si]
              if st[0] == :all
                inst_th = @k.spec(mat.tm[st[1].vkey], inst_th)
              else
                imp_now = dest_binop(@d.beta_norm_term(inst_th.concl), "⇒")
                if imp_now == nil
                  ok = false
                  break
                inst_th = @d.beta_norm_thm(inst_th)
                cprf = cont_discharge_cond(goal, hints, extra_rules, imp_now[0], depth + 1)
                if cprf == nil
                  ok = false
                  break
                inst_th = @k.mp(inst_th, cprf)
              si += 1
            if ok
              inst_th = @d.beta_norm_thm(inst_th)
              pi = 0
              while pi < path.size
                inst_th = path[pi] ? @k.conj1(inst_th) : @k.conj2(inst_th)
                pi += 1
              f_lam = mk_lam(v, body)
              g_inst = strip_app(inst_th.concl)[1][0]
              if tm_eq(g_inst, f_lam)
                return inst_th
              return cont_congr(g_inst, f_lam, x, inst_th, v, @k.refl(body))
      li += 1
    nil

  -> cont_from_hyps(goal, hints, extra_rules, v, body, x, depth)
    hi = 0
    while hi < hints.size
      r = cont_try_thm(goal, hints, extra_rules, hints[hi], v, body, x, depth)
      if r != nil
        return r
      hi += 1
    gi = goal.hyps.size - 1
    while gi >= 0
      hth = @k.assume(goal.hyps[gi][1])
      r = cont_try_thm(goal, hints, extra_rules, hth, v, body, x, depth)
      if r != nil
        return r
      gi -= 1
    nil

  -> cont_prove_fn(goal, hints, extra_rules, f_fn, pt, depth)
    v = mk_var(fresh_name("y", goal.all_terms + [f_fn, pt]), ty_real)
    body = @d.beta_norm_term(mk_app(f_fn, v))
    res_lam = cont_prove(goal, hints, extra_rules, v, body, pt, depth)
    if res_lam == nil
      return nil
    lam_v = mk_lam(v, body)
    if tm_eq(lam_v, f_fn)
      return res_lam
    if f_fn.tag != :lam
      eta_eq = @k.eta(mk_lam(v, mk_app(f_fn, v)))
      ca_c = @k.mk_const("continuous_at", ty_funs([ty_fun(ty_real, ty_real), ty_real], TY_BOOL_SINGLETON))
      if tm_eq(body, mk_app(f_fn, v))
        return @k.eq_mp(@d.ap_thm(@d.ap_term(ca_c, eta_eq), pt), res_lam)
    cont_congr(lam_v, f_fn, pt, res_lam, v, @k.refl(body))

  -> cont_prove(goal, hints, extra_rules, v, raw_body, x, depth)
    if depth > 24
      return nil
    bb = @d.beta_norm_conv(raw_body)
    body = dest_binop(bb.concl, "=")[1]
    res = cont_prove_norm(goal, hints, extra_rules, v, body, x, depth)
    if res == nil
      return nil
    if tm_eq(raw_body, body)
      return res
    cont_congr(mk_lam(v, body), mk_lam(v, raw_body), x, res, v, @k.refl(body))

  -> cont_prove_norm(goal, hints, extra_rules, v, body, x, depth)
    if !tm_free_in?(v, body)
      cth = @session.theorem("continuous_at.const")
      return cth == nil ? nil : @k.spec(x, @k.spec(body, cth))
    if tm_eq(body, v)
      ith = @session.theorem("continuous_at.id")
      return ith == nil ? nil : @k.spec(x, ith)
    from_h = cont_from_hyps(goal, hints, extra_rules, v, body, x, depth)
    if from_h != nil
      return from_h
    zero_r = mk_lit(Q_ZERO, ty_real)
    one_r = mk_lit(Q_ONE, ty_real)
    sub_c = @k.mk_const("-", ty_funs([ty_real, ty_real], ty_real))
    mul_c = @k.mk_const("*", ty_funs([ty_real, ty_real], ty_real))
    div_c = @k.mk_const("/", ty_funs([ty_real, ty_real], ty_real))
    if body.tag == :app && body.a.tag == :const && body.a.op == OP_NEG && ty_eq(type_of(body), ty_real)
      alt = mk_apps(sub_c, [zero_r, body.b])
      p_alt = cont_prove_norm(goal, hints, extra_rules, v, alt, x, depth + 1)
      if p_alt != nil
        return cont_congr(mk_lam(v, alt), mk_lam(v, body), x, p_alt, v, @k.ring_eq(body, alt))
    if body.tag == :app && body.a.tag == :app && body.a.a.tag == :const && ty_eq(type_of(body), ty_real)
      op = body.a.a.op
      a = body.a.b
      b = body.b
      if op == OP_ADD || op == OP_SUB || op == OP_MUL
        lem_nm = op == OP_ADD ? "continuous_at.add" : (op == OP_SUB ? "continuous_at.sub" : "continuous_at.mul")
        lem = @session.theorem(lem_nm)
        if lem != nil
          pa = cont_prove(goal, hints, extra_rules, v, a, x, depth + 1)
          if pa != nil
            pb = cont_prove(goal, hints, extra_rules, v, b, x, depth + 1)
            if pb != nil
              return @d.beta_norm_thm(@k.mp(@k.mp(@k.spec(x, @k.spec(mk_lam(v, b), @k.spec(mk_lam(v, a), lem))), pa), pb))
      elsif op == OP_DIV
        div_def = @session.theorem("div_def.real")
        if div_def != nil
          if !tm_free_in?(v, b)
            alt = mk_apps(mul_c, [a, mk_apps(div_c, [one_r, b])])
            p_alt = cont_prove(goal, hints, extra_rules, v, alt, x, depth + 1)
            if p_alt != nil
              return cont_congr(mk_lam(v, alt), mk_lam(v, body), x, p_alt, v, @k.spec(b, @k.spec(a, div_def)))
          else
            inv_pos_th = @session.theorem("continuous_at.inv_of_pos")
            if inv_pos_th != nil
              bx = tm_subst(b, {v.vkey => x})
              pos_b = field_prove_pos(goal, hints, bx, ty_real, ".real")
              if pos_b != nil
                pb = cont_prove(goal, hints, extra_rules, v, b, x, depth + 1)
                if pb != nil
                  inv_inst = @d.beta_norm_thm(@k.spec(x, @k.spec(mk_lam(v, b), inv_pos_th)))
                  inv_prf = @d.beta_norm_thm(@k.mp(@k.mp(inv_inst, pb), pos_b))
                  if tm_eq(a, one_r)
                    return inv_prf
                  mul_th = @session.theorem("continuous_at.mul")
                  pa = cont_prove(goal, hints, extra_rules, v, a, x, depth + 1)
                  if mul_th != nil && pa != nil
                    inv_b = mk_apps(div_c, [one_r, b])
                    alt = mk_apps(mul_c, [a, inv_b])
                    p_alt = @d.beta_norm_thm(@k.mp(@k.mp(@k.spec(x, @k.spec(mk_lam(v, inv_b), @k.spec(mk_lam(v, a), mul_th))), pa), inv_prf))
                    return cont_congr(mk_lam(v, alt), mk_lam(v, body), x, p_alt, v, @k.spec(b, @k.spec(a, div_def)))
      elsif op == OP_POW && !tm_free_in?(v, b) && ty_eq(type_of(b), TY_NAT_SINGLETON)
        pow_th = @session.theorem("continuous_at.pow")
        if pow_th != nil
          pa = cont_prove(goal, hints, extra_rules, v, a, x, depth + 1)
          if pa != nil
            return @d.beta_norm_thm(@k.mp(@k.spec(x, @k.spec(b, @k.spec(mk_lam(v, a), pow_th))), pa))
    sp = strip_app(body)
    if sp[0].tag == :const
      if sp[0].op == OP_ABS && sp[1].size == 1 && ty_eq(type_of(sp[1][0]), ty_real)
        abs_th = @session.theorem("continuous_at.abs")
        if abs_th != nil
          pa = cont_prove(goal, hints, extra_rules, v, sp[1][0], x, depth + 1)
          if pa != nil
            return @d.beta_norm_thm(@k.mp(@k.spec(x, @k.spec(mk_lam(v, sp[1][0]), abs_th)), pa))
      elsif (sp[0].name == "min" || sp[0].name == "max") && sp[1].size == 2 && ty_eq(type_of(body), ty_real)
        mm_th = @session.theorem("continuous_at." + sp[0].name)
        if mm_th != nil
          pa = cont_prove(goal, hints, extra_rules, v, sp[1][0], x, depth + 1)
          if pa != nil
            pb = cont_prove(goal, hints, extra_rules, v, sp[1][1], x, depth + 1)
            if pb != nil
              return @d.beta_norm_thm(@k.mp(@k.mp(@k.spec(x, @k.spec(mk_lam(v, sp[1][1]), @k.spec(mk_lam(v, sp[1][0]), mm_th))), pa), pb))
      elsif sp[0].name == "sum_below" && sp[1].size == 2 && !tm_free_in?(v, sp[1][0]) && sp[1][1].tag == :lam && ty_eq(type_of(body), ty_real)
        sb_th = @session.theorem("continuous_at.sum_below")
        if sb_th != nil
          n_tm = sp[1][0]
          i_lp = dest_lam_fresh(sp[1][1], goal.all_terms + [v, body, x, n_tm])
          i_var = i_lp[0]
          body_i = i_lp[1]
          lt_nat = @k.mk_const("<", ty_funs([TY_NAT_SINGLETON, TY_NAT_SINGLETON], TY_BOOL_SINGLETON))
          i_lt_n = mk_apps(lt_nat, [i_var, n_tm])
          sub_goal = goal.add_fix(i_var.name, i_var).add_hyp(fresh_hyp_name(goal), i_lt_n)
          pi_prf = cont_prove(sub_goal, hints, extra_rules, v, body_i, x, depth + 1)
          if pi_prf != nil
            f_2 = mk_lam(i_var, mk_lam(v, body_i))
            b_conv = @d.beta_norm_conv(mk_app(f_2, i_var))
            ca_c = @k.mk_const("continuous_at", ty_funs([ty_fun(ty_real, ty_real), ty_real], TY_BOOL_SINGLETON))
            pi_adj = @k.eq_mp(@k.sym(@d.ap_thm(@d.ap_term(ca_c, b_conv), x)), pi_prf)
            all_i = @k.gen(i_var, @k.disch(i_lt_n, pi_adj))
            raw_sb = @d.beta_norm_thm(@k.mp(@k.spec(x, @k.spec(n_tm, @k.spec(f_2, sb_th))), all_i))
            sb_fn = strip_app(raw_sb.concl)[1][0]
            if tm_eq(sb_fn, mk_lam(v, body))
              return raw_sb
            return cont_congr(sb_fn, mk_lam(v, body), x, raw_sb, v, @k.refl(body))
      elsif sp[0].name == "exp" && sp[1].size == 1
        exp_comp_th = @session.theorem("continuous_at.exp_comp")
        if exp_comp_th != nil
          pa = cont_prove(goal, hints, extra_rules, v, sp[1][0], x, depth + 1)
          if pa != nil
            return @d.beta_norm_thm(@k.mp(@k.spec(x, @k.spec(mk_lam(v, sp[1][0]), exp_comp_th)), pa))
      elsif (sp[0].name == "sin" || sp[0].name == "cos") && sp[1].size == 1
        comp_th = @session.theorem("continuous_at.comp")
        sc_th = @session.theorem("continuous_at." + sp[0].name)
        if comp_th != nil && sc_th != nil
          arg_x = tm_subst(sp[1][0], {v.vkey => x})
          pa = cont_prove(goal, hints, extra_rules, v, sp[1][0], x, depth + 1)
          if pa != nil
            comp_inst = @d.beta_norm_thm(@k.spec(x, @k.spec(mk_lam(v, sp[1][0]), @k.spec(sp[0], comp_th))))
            return @d.beta_norm_thm(@k.mp(@k.mp(comp_inst, @k.spec(arg_x, sc_th)), pa))
      elsif sp[0].name == "log" && sp[1].size == 1
        comp_th = @session.theorem("continuous_at.comp")
        log_th = @session.theorem("continuous_at.log")
        if comp_th != nil && log_th != nil
          arg_x = tm_subst(sp[1][0], {v.vkey => x})
          pos_arg = field_prove_pos(goal, hints, arg_x, ty_real, ".real")
          if pos_arg != nil
            pa = cont_prove(goal, hints, extra_rules, v, sp[1][0], x, depth + 1)
            if pa != nil
              comp_inst = @d.beta_norm_thm(@k.spec(x, @k.spec(mk_lam(v, sp[1][0]), @k.spec(sp[0], comp_th))))
              return @d.beta_norm_thm(@k.mp(@k.mp(comp_inst, @k.mp(@k.spec(arg_x, log_th), pos_arg)), pa))
      elsif (sp[0].name == "complex.re" || sp[0].name == "complex.im") && sp[1].size == 1
        isp = strip_app(sp[1][0])
        if isp[0].tag == :const && isp[0].name == "csum" && isp[1].size == 2 && !tm_free_in?(v, isp[1][0])
          cs_th = @session.theorem(sp[0].name == "complex.re" ? "csum.re_eq" : "csum.im_eq")
          if cs_th != nil
            eq_cs = @k.spec(isp[1][1], @k.spec(isp[1][0], cs_th))
            rhs_cs = @d.beta_norm_term(dest_binop(eq_cs.concl, "=")[1])
            ba_cs = @d.beta_norm_conv(dest_binop(eq_cs.concl, "=")[1])
            p_cs = cont_prove_norm(goal, hints, extra_rules, v, rhs_cs, x, depth + 1)
            if p_cs != nil
              return cont_congr(mk_lam(v, rhs_cs), mk_lam(v, body), x, p_cs, v, @k.trans(eq_cs, ba_cs))
        elsif isp[0].tag == :const && isp[0].name == "cpow_nat" && isp[1].size == 2 && !tm_free_in?(v, isp[1][1])
          cpn_th = @session.theorem("continuous_at.cpow_nat_re_im")
          if cpn_th != nil
            ty_c = ty_con("complex", [])
            re_c = @k.mk_const("complex.re", ty_fun(ty_c, ty_real))
            im_c = @k.mk_const("complex.im", ty_fun(ty_c, ty_real))
            g_arg = isp[1][0]
            k_exp = isp[1][1]
            p_re = cont_prove(goal, hints, extra_rules, v, mk_app(re_c, g_arg), x, depth + 1)
            if p_re != nil
              p_im = cont_prove(goal, hints, extra_rules, v, mk_app(im_c, g_arg), x, depth + 1)
              if p_im != nil
                g_fn = mk_lam(v, g_arg)
                inst0 = @d.beta_norm_thm(@k.spec(x, @k.spec(k_exp, @k.spec(g_fn, cpn_th))))
                inst = @d.beta_norm_thm(@k.mp(@k.mp(inst0, p_re), p_im))
                part = sp[0].name == "complex.re" ? @k.conj1(inst) : @k.conj2(inst)
                part_fn = strip_app(part.concl)[1][0]
                return tm_eq(part_fn, mk_lam(v, body)) ? part : cont_congr(part_fn, mk_lam(v, body), x, part, v, @k.refl(body))
    if body.tag == :app && ty_eq(type_of(body.b), ty_real) && !tm_free_in?(v, body.a) && tm_free_in?(v, body.b)
      comp_th = @session.theorem("continuous_at.comp")
      if comp_th != nil
        arg_x = tm_subst(body.b, {v.vkey => x})
        prf_f = cont_prove_fn(goal, hints, extra_rules, body.a, arg_x, depth + 1)
        if prf_f != nil
          prf_arg = cont_prove(goal, hints, extra_rules, v, body.b, x, depth + 1)
          if prf_arg != nil
            comp_inst = @d.beta_norm_thm(@k.spec(x, @k.spec(mk_lam(v, body.b), @k.spec(body.a, comp_th))))
            return @d.beta_norm_thm(@k.mp(@k.mp(comp_inst, prf_f), prf_arg))
    # Fallback 1: simplify body with @session [simp] + explicit extra_rules
    s1 = Simp.new(@d, extra_rules, @session.simp_by_head, @session.simp_general)
    s1.hyp_rules = hyp_thms(goal)
    prover = self
    s1.discharger = ->(c) prover.try_arith_discharge(goal, c)
    s1_eq = s1.simp_conv(body, 0)
    s1_rhs = @d.beta_norm_term(dest_binop(s1_eq.concl, "=")[1])
    if !tm_eq(body, s1_rhs)
      ba = @d.beta_norm_conv(dest_binop(s1_eq.concl, "=")[1])
      p_s1 = cont_prove_norm(goal, hints, extra_rules, v, s1_rhs, x, depth + 1)
      if p_s1 != nil
        return cont_congr(mk_lam(v, s1_rhs), mk_lam(v, body), x, p_s1, v, @k.trans(s1_eq, ba))
    # Fallback 2: unfold local `set` bindings (variables not protected by a continuous_at hypothesis)
    protected_vars = {}
    goal.hyps.each -> (h)
      if tm_contains_const_name?(h[1], "continuous_at") || tm_contains_const_name?(h[1], "continuous_within_at")
        tm_frees(h[1]).each -> (fv)
          protected_vars[fv.vkey] = true
    set_rules = [] + extra_rules
    goal.hyps.each -> (h)
      eq_sides = dest_binop(h[1], "=")
      if eq_sides != nil && eq_sides[0].tag == :var && !protected_vars.has_key?(eq_sides[0].vkey) && !tm_free_in?(eq_sides[0], eq_sides[1])
        set_rules.push(make_rule(@d, @k.assume(h[1]), h[0]))
    if set_rules.size > extra_rules.size
      s2 = Simp.new(@d, set_rules, @session.simp_by_head, @session.simp_general)
      s2.hyp_rules = hyp_thms(goal)
      s2.discharger = ->(c) prover.try_arith_discharge(goal, c)
      s2_eq = s2.simp_conv(body, 0)
      s2_rhs = @d.beta_norm_term(dest_binop(s2_eq.concl, "=")[1])
      if !tm_eq(body, s2_rhs)
        ba2 = @d.beta_norm_conv(dest_binop(s2_eq.concl, "=")[1])
        p_s2 = cont_prove_norm(goal, hints, extra_rules, v, s2_rhs, x, depth + 1)
        if p_s2 != nil
          return cont_congr(mk_lam(v, s2_rhs), mk_lam(v, body), x, p_s2, v, @k.trans(s2_eq, ba2))
    # Fallback 3: unfold head non-primitive definition once (e.g. rpow, or inner complex def under complex.re/im)
    cand_hd = sp[0]
    if sp[0].tag == :const && (sp[0].name == "complex.re" || sp[0].name == "complex.im") && sp[1].size == 1
      isp = strip_app(sp[1][0])
      if isp[0].tag == :const && @session.k.defs.has_key?(isp[0].name)
        cand_hd = isp[0]
    if cand_hd.tag == :const && @session.k.defs.has_key?(cand_hd.name)
      hd_nm = cand_hd.name
      def_rules = [make_rule(@d, @session.k.defs[hd_nm], hd_nm, false)] + extra_rules
      @session.eqns_of(hd_nm).each -> (eqth)
        def_rules.push(named_equation(eqth, hd_nm))
      s3 = Simp.new(@d, def_rules, @session.simp_by_head, @session.simp_general)
      s3.hyp_rules = hyp_thms(goal)
      s3.discharger = ->(c) prover.try_arith_discharge(goal, c)
      s3_eq = s3.simp_conv(body, 0)
      s3_rhs = @d.beta_norm_term(dest_binop(s3_eq.concl, "=")[1])
      if !tm_eq(body, s3_rhs)
        ba3 = @d.beta_norm_conv(dest_binop(s3_eq.concl, "=")[1])
        p_s3 = cont_prove_norm(goal, hints, extra_rules, v, s3_rhs, x, depth + 1)
        if p_s3 != nil
          return cont_congr(mk_lam(v, s3_rhs), mk_lam(v, body), x, p_s3, v, @k.trans(s3_eq, ba3))
    nil

  -> tm_contains_const_name?(t, nm)
    if t.tag == :const
      return t.name == nm
    if t.tag == :app
      return tm_contains_const_name?(t.a, nm) || tm_contains_const_name?(t.b, nm)
    t.tag == :lam && tm_contains_const_name?(t.b, nm)

  -> cont_solve_goal(goal, hints, extra_rules, depth)
    if depth > 16
      return nil
    bc = @d.beta_norm_conv(goal.concl)
    ct = dest_binop(bc.concl, "=")[1]
    q = dest_unop(ct, "∀")
    if q != nil && q.tag == :lam
      vp = dest_lam_fresh(q, goal.all_terms + [ct])
      sub = cont_solve_goal(goal.add_fix(vp[0].name, vp[0]).with_concl(vp[1]), hints, extra_rules, depth + 1)
      return sub == nil ? nil : @k.eq_mp(@k.sym(bc), @k.gen(vp[0], sub))
    imp = dest_binop(ct, "⇒")
    if imp != nil
      sub = cont_solve_goal(goal.add_hyp(fresh_hyp_name(goal), imp[0]).with_concl(imp[1]), hints, extra_rules, depth + 1)
      return sub == nil ? nil : @k.eq_mp(@k.sym(bc), @k.disch(imp[0], sub))
    cj = dest_binop(ct, "∧")
    if cj != nil
      p1 = cont_solve_goal(goal.with_concl(cj[0]), hints, extra_rules, depth + 1)
      if p1 == nil
        return nil
      p2 = cont_solve_goal(goal.with_concl(cj[1]), hints, extra_rules, depth + 1)
      if p2 == nil
        return nil
      return @k.eq_mp(@k.sym(bc), @k.conj(p1, p2))
    sp = strip_app(ct)
    if sp[0].tag == :const && sp[0].name == "continuous_within_at" && sp[1].size == 3
      within_th = @session.theorem("continuous_at.within")
      if within_th == nil
        return nil
      ca_c = @k.mk_const("continuous_at", ty_funs([ty_fun(ty_real, ty_real), ty_real], TY_BOOL_SINGLETON))
      ca_prf = cont_solve_goal(goal.with_concl(mk_apps(ca_c, [sp[1][0], sp[1][2]])), hints, extra_rules, depth + 1)
      if ca_prf == nil
        return nil
      return @k.eq_mp(@k.sym(bc), @k.mp(@k.spec(sp[1][2], @k.spec(sp[1][1], @k.spec(sp[1][0], within_th))), ca_prf))
    if sp[0].tag == :const && sp[0].name == "continuous_at" && sp[1].size == 2 && ty_eq(type_of(sp[1][1]), ty_real)
      res = cont_prove_fn(goal, hints, extra_rules, sp[1][0], sp[1][1], 0)
      return res == nil ? nil : @k.eq_mp(@k.sym(bc), res)
    nil

  -> tac_continuity(g, args)
    hints = []
    extra_rules = []
    if args.size > 0
      if args.size < 2 || args[0].text != "\[" || args[args.size - 1].text != "]"
        fail("continuity: expected optional \[h1, h2, ...] hints")
      inner = arr_sub(args, 1, args.size - 2)
      if inner.size > 0
        split_top(inner, ",").each -> (item)
          res_nm = item.size == 1 ? @session.elab.resolve_const_name(item[0].text) : ""
          if item.size == 1 && @session.k.defs.has_key?(res_nm)
            nm = res_nm
            extra_rules.push(make_rule(@d, @session.k.defs[nm], nm))
            @session.eqns_of(nm).each -> (eqth)
              extra_rules.push(named_equation(eqth, nm))
            if @session.theorem(nm) != nil
              hints.push(@session.theorem(nm))
          else
            th = proof_expr(g.goal, item)
            hints.push(th)
            if dest_binop(th.concl, "=") != nil
              extra_rules.push(make_rule(@d, th, "hint"))
    prf = cont_solve_goal(g.goal, hints, extra_rules, 0)
    if prf == nil
      fail("continuity failed")
    close(g, fit_concl(prf, g.goal.concl))

  # ---- push_cast tactic -----------------------------------------------------

  -> push_cast_rules
    names = [
      "cast_zero.int", "cast_one.int", "cast_add.int", "cast_mul.int", "cast_succ.int", "cast_pow.int", "cast_sum.int", "cast_mod.int", "cast_div.int",
      "cast_zero.rat", "cast_one.rat", "cast_add.rat", "cast_mul.rat", "cast_succ.rat", "cast_pow.rat", "cast_sum.rat",
      "cast_zero.real", "cast_one.real", "cast_add.real", "cast_mul.real", "cast_succ.real", "cast_pow.real", "cast_sum.real",
      "int_of_nat_add", "int_of_nat_mul", "rat_of_int_add", "rat_of_int_mul", "real_of_rat_add", "real_of_rat_mul"
    ]
    rules = []
    names.each -> (nm)
      th = @session.theorem(nm)
      if th != nil
        rules.push(make_rule(@d, th, nm))
    rules

  -> tac_push_cast(g, args)
    at = find_top(args, "at", 0)
    if at >= 0 && args.size - at - 1 == 1 && args[at + 1].text == "⊢"
      return tac_push_cast(g, arr_sub(args, 0, at))
    target_h = nil
    pre_args = args
    if at >= 0
      if args.size - at - 1 > 1
        cur = g
        k = at + 1
        while k < args.size
          if args[k].text == "⊢"
            cur = tac_push_cast(cur, arr_sub(args, 0, at))[0]
          else
            cur = tac_push_cast(cur, arr_sub(args, 0, at + 1) + [args[k]])[0]
          k += 1
        return [cur]
      target_h = args[at + 1].text
      pre_args = arr_sub(args, 0, at)
    rules = push_cast_rules
    if pre_args.size > 0
      if pre_args.size < 2 || pre_args[0].text != "\[" || pre_args[pre_args.size - 1].text != "]"
        fail("push_cast: expected optional \[r1, ...] rules")
      inner = arr_sub(pre_args, 1, pre_args.size - 2)
      if inner.size > 0
        split_top(inner, ",").each -> (item)
          th = proof_expr(g.goal, item)
          rules.push(make_rule(@d, th, "hint"))
    s = Simp.new(@d, rules, {}, [])
    prover = self
    goal = g.goal
    s.discharger = ->(c) prover.try_arith_discharge(goal, c)
    if target_h != nil
      old = hyp_or_fail(goal, target_h)
      eqth = s.simp_conv(old, 0)
      newp = dest_binop(eqth.concl, "=")[1]
      ng = goal.without_hyp(target_h).add_hyp(target_h, newp)
      return refine(g, [ng], ->(ts) @d.prove_hyp(@k.eq_mp(eqth, @k.assume(old)), ts[0]))
    eqth = s.simp_conv(goal.concl, 0)
    rhs = dest_binop(eqth.concl, "=")[1]
    if is_const?(rhs, "⊤")
      return close(g, @d.eqt_elim(eqth))
    refine(g, [goal.with_concl(rhs)], ->(ts) @k.eq_mp(@k.sym(eqth), ts[0]))

  # ---- canalytic tactic -----------------------------------------------------

  -> cana_ring_eq(goal, lhs, rhs)
    if tm_eq(lhs, rhs)
      return @k.refl(lhs)
    ty = type_of(lhs)
    if !ty_eq(ty, type_of(rhs))
      return nil
    eq_tm = mk_apps(@k.mk_const("=", ty_funs([ty, ty], TY_BOOL_SINGLETON)), [lhs, rhs])
    begin
      sub = Prover.new(@session, application_conversions)
      root = GoalRef.new(goal.with_concl(eq_tm), nil, 0)
      sub.goals = [root]
      sub.tac_ring(root)
      return root.thm
    rescue err_cr
      return nil

  -> cana_congr(f_tm, g_tm, z0, hf, v, eq_body_to_alt)
    # hf : is_canalytic_at f_tm z0, eq_body_to_alt : g_body = f_body (where g_tm = fun v => g_body, f_tm = fun v => f_body)
    congr_th = @session.theorem("is_canalytic_at.congr")
    if congr_th == nil
      return nil
    ty_c = ty_con("complex", [])
    one_r = mk_lit(Q_ONE, ty_real)
    zero_r = mk_lit(Q_ZERO, ty_real)
    lt_r = @k.mk_const("<", ty_funs([ty_real, ty_real], TY_BOOL_SINGLETON))
    hr = @d.eqt_elim(@k.compute(mk_apps(lt_r, [zero_r, one_r])))
    bf = @d.beta_norm_conv(mk_app(f_tm, v))
    bg = @d.beta_norm_conv(mk_app(g_tm, v))
    eq_fg = @k.trans(bf, @k.trans(@k.sym(eq_body_to_alt), @k.sym(bg)))
    cabs_c = @k.mk_const("complex.abs", ty_fun(ty_c, ty_real))
    csub_c = @k.mk_const("complex.sub", ty_funs([ty_c, ty_c], ty_c))
    cond_lt = mk_apps(lt_r, [mk_app(cabs_c, mk_apps(csub_c, [v, z0])), one_r])
    heq = @k.gen(v, @k.disch(cond_lt, eq_fg))
    inst = @k.spec(one_r, @k.spec(z0, @k.spec(g_tm, @k.spec(f_tm, congr_th))))
    @k.mp(@k.mp(@k.mp(inst, hr), hf), heq)

  -> cana_simp_real_cond(goal, tm)
    rules = []
    if @session.k.defs.has_key?("complex.of_real")
      rules.push(make_rule(@d, @session.k.defs["complex.of_real"], "complex.of_real"))
    prover = self
    s = Simp.new(@d, rules, @session.simp_by_head, @session.simp_general)
    s.hyp_rules = hyp_thms(goal)
    s.discharger = ->(c) prover.try_arith_discharge(goal, c)
    s.simp_conv(tm, 0)

  -> cana_prove_ne_zero(goal, hints, extra_rules, z, depth)
    if depth > 32
      return nil
    ty_c = ty_con("complex", [])
    not_c = @k.mk_const("¬", ty_fun(TY_BOOL_SINGLETON, TY_BOOL_SINGLETON))
    czero = @k.mk_const("complex.zero", ty_c)
    eq_c = @k.mk_const("=", ty_funs([ty_c, ty_c], TY_BOOL_SINGLETON))
    z_eq_0 = mk_apps(eq_c, [z, czero])
    ne_tm = mk_app(not_c, z_eq_0)
    goal.hyps.each -> (h)
      if tm_eq(h[1], ne_tm)
        return @k.assume(h[1])
    hints.each -> (th)
      if tm_eq(th.concl, ne_tm)
        return th
    zsp = strip_app(z)
    if zsp[0].tag == :const && zsp[0].name == "complex.sub" && zsp[1].size == 2
      u = zsp[1][0]
      w = zsp[1][1]
      ne_uw = mk_app(not_c, mk_apps(eq_c, [u, w]))
      ne_wu = mk_app(not_c, mk_apps(eq_c, [w, u]))
      huw = nil
      goal.hyps.each -> (h)
        if tm_eq(h[1], ne_uw)
          huw = [@k.assume(h[1]), false]
        elsif tm_eq(h[1], ne_wu)
          huw = [@k.assume(h[1]), true]
      if huw != nil
        cadd_c = @k.mk_const("complex.add", ty_funs([ty_c, ty_c], ty_c))
        r1 = cana_ring_eq(goal, u, mk_apps(cadd_c, [z, w]))
        r2 = cana_ring_eq(goal, mk_apps(cadd_c, [czero, w]), w)
        if r1 != nil && r2 != nil
          ass = @k.assume(z_eq_0)
          step_mid = @d.ap_thm(@d.ap_term(cadd_c, ass), w)
          u_eq_w = @k.trans(r1, @k.trans(step_mid, r2))
          eq_oriented = huw[1] ? @k.sym(u_eq_w) : u_eq_w
          return @k.not_intro(z_eq_0, @k.not_elim(huw[0], eq_oriented))
    if zsp[0].tag == :const && zsp[0].name == "complex.mul" && zsp[1].size == 2
      mul_nz = @session.theorem("complex.mul_ne_zero")
      if mul_nz != nil
        p1 = cana_prove_ne_zero(goal, hints, extra_rules, zsp[1][0], depth + 1)
        if p1 != nil
          p2 = cana_prove_ne_zero(goal, hints, extra_rules, zsp[1][1], depth + 1)
          if p2 != nil
            return @k.mp(@k.mp(@k.spec(zsp[1][1], @k.spec(zsp[1][0], mul_nz)), p1), p2)
    if zsp[0].tag == :const && zsp[0].name == "classical_gamma" && zsp[1].size == 2
      cg_nz = @session.theorem("classical_gamma.ne_zero_re_pos")
      if cg_nz != nil
        re_c = @k.mk_const("complex.re", ty_fun(ty_c, ty_real))
        lt_r = @k.mk_const("<", ty_funs([ty_real, ty_real], ty_bool))
        zero_r = mk_lit(Q_ZERO, ty_real)
        pre = cana_discharge_cond(goal, hints, extra_rules, mk_apps(lt_r, [zero_r, mk_app(re_c, zsp[1][1])]), depth + 1)
        if pre != nil
          return @k.mp(@k.spec(zsp[1][1], @k.spec(zsp[1][0], cg_nz)), pre)
    if zsp[0].tag == :const && zsp[0].name == "gamma" && zsp[1].size == 1
      g_nz = @session.theorem("gamma.ne_zero_of_re_pos")
      if g_nz != nil
        re_c = @k.mk_const("complex.re", ty_fun(ty_c, ty_real))
        lt_r = @k.mk_const("<", ty_funs([ty_real, ty_real], ty_bool))
        zero_r = mk_lit(Q_ZERO, ty_real)
        pre = cana_discharge_cond(goal, hints, extra_rules, mk_apps(lt_r, [zero_r, mk_app(re_c, zsp[1][0])]), depth + 1)
        if pre != nil
          return @k.mp(@k.spec(zsp[1][0], g_nz), pre)
    # Try projecting complex.re z = complex.re complex.zero and complex.im z = complex.im complex.zero -> contradiction by linarith
    re_c = @k.mk_const("complex.re", ty_fun(ty_c, ty_real))
    im_c = @k.mk_const("complex.im", ty_fun(ty_c, ty_real))
    ass0 = @k.assume(z_eq_0)
    re_raw = @d.ap_term(re_c, ass0)
    im_raw = @d.ap_term(im_c, ass0)
    re_s = cana_simp_real_cond(goal, re_raw.concl)
    im_s = cana_simp_real_cond(goal, im_raw.concl)
    re_th = @k.eq_mp(re_s, re_raw)
    im_th = @k.eq_mp(im_s, im_raw)
    extra = [re_th, im_th] + hints
    goal.hyps.each -> (h)
      hs_eq = cana_simp_real_cond(goal, h[1])
      if !tm_eq(h[1], dest_binop(hs_eq.concl, "=")[1])
        extra.push(@k.eq_mp(hs_eq, @k.assume(h[1])))
    saved_nl = @nl_mode
    @nl_mode = true
    bot_prf = nil
    begin
      bot_prf = arith_prove(goal.with_concl(@k.false_tm), extra)
    rescue err_nz
      bot_prf = nil
    @nl_mode = saved_nl
    bot_prf == nil ? nil : @k.not_intro(z_eq_0, bot_prf)

  -> cana_discharge_cond(goal, hints, extra_rules, cond, depth)
    if depth > 32
      return nil
    goal.hyps.each -> (h)
      if tm_eq(h[1], cond)
        return @k.assume(h[1])
    hints.each -> (th)
      if tm_eq(th.concl, cond)
        return th
    sp = strip_app(cond)
    if sp[0].tag == :const && sp[0].name == "is_canalytic_at" && sp[1].size == 2
      return cana_solve_goal(goal.with_concl(cond), hints, extra_rules, depth + 1)
    if sp[0].tag == :const && sp[0].name == "dchar.valid" && sp[1].size == 1
      arg = sp[1][0]
      if arg.tag == :const && arg.name == "dchar.trivial_one"
        t1 = @session.theorem("dchar.trivial_one_valid")
        if t1 != nil
          return t1
      asp = strip_app(arg)
      if asp[0].tag == :const && asp[0].name == "dchar.inv" && asp[1].size == 1
        iv_th = @session.theorem("dchar.inv_valid")
        if iv_th != nil
          sub_v = cana_discharge_cond(goal, hints, extra_rules, mk_app(sp[0], asp[1][0]), depth + 1)
          if sub_v != nil
            return @k.mp(@k.spec(asp[1][0], iv_th), sub_v)
      if asp[0].tag == :const && asp[0].name == "dchar.prim" && asp[1].size == 1
        ps_th = @session.theorem("dchar.prim_spec")
        if ps_th != nil && @session.k.defs.has_key?("dchar.is_primitive")
          sub_v = cana_discharge_cond(goal, hints, extra_rules, mk_app(sp[0], asp[1][0]), depth + 1)
          if sub_v != nil
            prim_th = @k.conj1(@k.mp(@k.spec(asp[1][0], ps_th), sub_v))
            u_eq = Simp.new(@d, [make_rule(@d, @session.k.defs["dchar.is_primitive"], "dchar.is_primitive")]).simp_conv(prim_th.concl, 0)
            u_rhs = dest_binop(u_eq.concl, "=")[1]
            if dest_binop(u_rhs, "∧") != nil
              return @k.conj1(@k.eq_mp(u_eq, prim_th))
    neg_inner = dest_unop(cond, "¬")
    if neg_inner != nil
      eqp = dest_binop(neg_inner, "=")
      if eqp != nil && ty_eq(type_of(eqp[0]), ty_con("complex", [])) && is_const?(eqp[1], "complex.zero")
        nz = cana_prove_ne_zero(goal, hints, extra_rules, eqp[0], depth + 1)
        if nz != nil
          return nz
    cond_s = cana_simp_real_cond(goal, cond)
    cond_rhs = dest_binop(cond_s.concl, "=")[1]
    extra = [] + hints
    pos_facts(cond_rhs, extra, {})
    goal.hyps.each -> (h)
      hs_eq = cana_simp_real_cond(goal, h[1])
      if !tm_eq(h[1], dest_binop(hs_eq.concl, "=")[1])
        extra.push(@k.eq_mp(hs_eq, @k.assume(h[1])))
    saved_nl = @nl_mode
    @nl_mode = true
    res = nil
    begin
      res = arith_prove(goal.with_concl(cond_rhs), extra)
    rescue err_ca
      res = nil
    @nl_mode = saved_nl
    res == nil ? nil : @k.eq_mp(@k.sym(cond_s), res)

  -> cana_try_thm(goal, hints, extra_rules, th, v, body, z0, depth)
    if th == nil || th.concl.tv
      return nil
    ty_c = ty_con("complex", [])
    avoid = goal.all_terms + [v, body, z0, th.concl]
    steps = []
    qvars = []
    pvars = {}
    cur = th.concl
    while true
      q = dest_unop(cur, "∀")
      if q != nil && q.tag == :lam
        vp = dest_lam_fresh(q, avoid)
        avoid.push(vp[0])
        qvars.push(vp[0])
        pvars[vp[0].vkey] = true
        steps.push([:all, vp[0]])
        cur = vp[1]
      else
        imp = dest_binop(cur, "⇒")
        if imp != nil
          steps.push([:imp])
          cur = imp[1]
        else
          break
    leaves = []
    stk = [[[], cur]]
    while stk.size > 0
      it = stk.pop
      cj = dest_binop(it[1], "∧")
      if cj != nil
        stk.push([it[0] + [false], cj[1]])
        stk.push([it[0] + [true], cj[0]])
      else
        leaves.push(it)
    li = 0
    while li < leaves.size
      path = leaves[li][0]
      ltm = leaves[li][1]
      lsp = strip_app(ltm)
      if lsp[0].tag == :const && lsp[0].name == "is_canalytic_at" && lsp[1].size == 2 && ty_eq(type_of(lsp[1][1]), ty_c)
        g_pat = lsp[1][0]
        pt_pat = lsp[1][1]
        app_pat = @d.beta_norm_term(mk_app(g_pat, v))
        mat = Matcher.new(pvars, {})
        if mat.m(pt_pat, z0, 0, true) && mat.m(app_pat, body, 0, true)
          ok = true
          qi = 0
          while qi < qvars.size
            bval = mat.tm[qvars[qi].vkey]
            if bval == nil || tm_free_in?(v, bval)
              ok = false
              break
            qi += 1
          if ok
            inst_th = th
            si = 0
            while si < steps.size
              st = steps[si]
              if st[0] == :all
                inst_th = @k.spec(mat.tm[st[1].vkey], inst_th)
              else
                imp_now = dest_binop(@d.beta_norm_term(inst_th.concl), "⇒")
                if imp_now == nil
                  ok = false
                  break
                inst_th = @d.beta_norm_thm(inst_th)
                cprf = cana_discharge_cond(goal, hints, extra_rules, imp_now[0], depth + 1)
                if cprf == nil
                  ok = false
                  break
                inst_th = @k.mp(inst_th, cprf)
              si += 1
            if ok
              inst_th = @d.beta_norm_thm(inst_th)
              pi = 0
              while pi < path.size
                inst_th = path[pi] ? @k.conj1(inst_th) : @k.conj2(inst_th)
                pi += 1
              f_lam = mk_lam(v, body)
              g_inst = strip_app(inst_th.concl)[1][0]
              if tm_eq(g_inst, f_lam)
                return inst_th
              return cana_congr(g_inst, f_lam, z0, inst_th, v, @k.refl(body))
      li += 1
    nil

  -> cana_from_hyps_and_lib(goal, hints, extra_rules, v, body, z0, depth)
    hi = 0
    while hi < hints.size
      r = cana_try_thm(goal, hints, extra_rules, hints[hi], v, body, z0, depth)
      if r != nil
        return r
      hi += 1
    gi = goal.hyps.size - 1
    while gi >= 0
      hth = @k.assume(goal.hyps[gi][1])
      r = cana_try_thm(goal, hints, extra_rules, hth, v, body, z0, depth)
      if r != nil
        return r
      gi -= 1
    lib_names = [
      "Z_reg.is_canalytic_at_re_pos",
      "classical_L_reg.is_canalytic_at_re_pos",
      "classical_gamma.is_canalytic_at_re_pos",
      "gamma.is_canalytic_at_re_pos",
      "riemann_theta_tail_int.is_canalytic_at",
      "classical_Lambda_triv_reg.is_canalytic_at_re_pos",
      "nt_mellin_int.is_canalytic_at",
      "classical_Lambda_nt.is_canalytic_at",
      "induced_euler_ratio.is_canalytic_at",
      "D_chi.is_canalytic_at_re_pos",
      "N_base.is_canalytic_at_re_pos",
      "finite_G_mellin.is_canalytic_at",
      "cpow_real.is_canalytic_at_linear"
    ]
    li = 0
    while li < lib_names.size
      lth = @session.theorem(lib_names[li])
      if lth != nil
        r = cana_try_thm(goal, hints, extra_rules, lth, v, body, z0, depth)
        if r != nil
          return r
      li += 1
    nil

  -> cana_prove_fn(goal, hints, extra_rules, f_tm, z0, depth)
    ty_c = ty_con("complex", [])
    if f_tm.tag == :lam
      vp = dest_lam_fresh(f_tm, goal.all_terms + [f_tm, z0])
      return cana_prove(goal, hints, extra_rules, vp[0], vp[1], z0, depth)
    v = mk_var(fresh_name("s", goal.all_terms + [f_tm, z0]), ty_c)
    body = mk_app(f_tm, v)
    pf = cana_prove(goal, hints, extra_rules, v, body, z0, depth)
    if pf == nil
      return nil
    cana_congr(mk_lam(v, body), f_tm, z0, pf, v, @k.refl(body))

  -> cana_prove(goal, hints, extra_rules, v, body, z0, depth)
    if depth > 24
      return nil
    bc = @d.beta_norm_conv(body)
    rhs = dest_binop(bc.concl, "=")[1]
    pf = cana_prove_norm(goal, hints, extra_rules, v, rhs, z0, depth)
    if pf == nil
      return nil
    if tm_eq(body, rhs)
      return pf
    cana_congr(mk_lam(v, rhs), mk_lam(v, body), z0, pf, v, bc)

  -> cana_prove_norm(goal, hints, extra_rules, v, body, z0, depth)
    if depth > 24
      return nil
    ty_c = ty_con("complex", [])
    if !tm_free_in?(v, body)
      cth = @session.theorem("is_canalytic_at.const")
      return cth == nil ? nil : @k.spec(z0, @k.spec(body, cth))
    if tm_eq(body, v)
      ith = @session.theorem("is_canalytic_at.id")
      return ith == nil ? nil : @k.spec(z0, ith)
    from_h = cana_from_hyps_and_lib(goal, hints, extra_rules, v, body, z0, depth)
    if from_h != nil
      return from_h
    sp = strip_app(body)
    if sp[0].tag == :const
      nm = sp[0].name
      if nm == "complex.neg" && sp[1].size == 1
        nth = @session.theorem("is_canalytic_at.neg")
        if nth != nil
          pa = cana_prove(goal, hints, extra_rules, v, sp[1][0], z0, depth + 1)
          if pa != nil
            return @d.beta_norm_thm(@k.mp(@k.spec(z0, @k.spec(mk_lam(v, sp[1][0]), nth)), pa))
      elsif (nm == "complex.add" || nm == "complex.sub" || nm == "complex.mul") && sp[1].size == 2
        a = sp[1][0]
        b = sp[1][1]
        if nm == "complex.mul" && !tm_free_in?(v, a) && @session.theorem("is_canalytic_at.const_mul") != nil
          cmth = @session.theorem("is_canalytic_at.const_mul")
          pb = cana_prove(goal, hints, extra_rules, v, b, z0, depth + 1)
          if pb != nil
            return @d.beta_norm_thm(@k.mp(@k.spec(z0, @k.spec(mk_lam(v, b), @k.spec(a, cmth))), pb))
        lem_nm = nm == "complex.add" ? "is_canalytic_at.add" : (nm == "complex.sub" ? "is_canalytic_at.sub" : "is_canalytic_at.mul")
        lem = @session.theorem(lem_nm)
        if lem != nil
          pa = cana_prove(goal, hints, extra_rules, v, a, z0, depth + 1)
          if pa != nil
            pb = cana_prove(goal, hints, extra_rules, v, b, z0, depth + 1)
            if pb != nil
              return @d.beta_norm_thm(@k.mp(@k.mp(@k.spec(z0, @k.spec(mk_lam(v, b), @k.spec(mk_lam(v, a), lem))), pa), pb))
      elsif nm == "complex.smul" && sp[1].size == 2 && !tm_free_in?(v, sp[1][0])
        of_r = @k.mk_const("complex.of_real", ty_fun(ty_real, ty_c))
        cmul_c = @k.mk_const("complex.mul", ty_funs([ty_c, ty_c], ty_c))
        alt = mk_apps(cmul_c, [mk_app(of_r, sp[1][0]), sp[1][1]])
        req = cana_ring_eq(goal, body, alt)
        if req != nil
          p_alt = cana_prove_norm(goal, hints, extra_rules, v, alt, z0, depth + 1)
          if p_alt != nil
            return cana_congr(mk_lam(v, alt), mk_lam(v, body), z0, p_alt, v, req)
      elsif nm == "complex.inv" && sp[1].size == 1
        inv_th = @session.theorem("is_canalytic_at.inv")
        if inv_th != nil
          a = sp[1][0]
          az0 = @d.beta_norm_term(tm_subst(a, {v.vkey => z0}))
          hne = cana_prove_ne_zero(goal, hints, extra_rules, az0, 0)
          if hne != nil
            pa = cana_prove(goal, hints, extra_rules, v, a, z0, depth + 1)
            if pa != nil
              inst_inv = @d.beta_norm_thm(@k.spec(z0, @k.spec(mk_lam(v, a), inv_th)))
              return @k.mp(@k.mp(inst_inv, pa), hne)
      elsif nm == "cderiv_at" && sp[1].size == 2 && tm_eq(sp[1][1], v) && !tm_free_in?(v, sp[1][0])
        cd_th = @session.theorem("is_canalytic_at.cderiv_at")
        if cd_th != nil
          pf_inner = cana_prove_fn(goal, hints, extra_rules, sp[1][0], z0, depth + 1)
          if pf_inner != nil
            cd_res = @k.conj2(@k.mp(@k.spec(z0, @k.spec(sp[1][0], cd_th)), pf_inner))
            return cana_congr(mk_app(@k.mk_const("cderiv_at", ty_funs([ty_fun(ty_c, ty_c), ty_c], ty_c)), sp[1][0]), mk_lam(v, body), z0, cd_res, v, @k.refl(body))
      elsif nm == "cpow_real" && sp[1].size == 2 && !tm_free_in?(v, sp[1][0])
        cp_th = @session.theorem("cpow_real.is_canalytic_at_linear")
        if cp_th != nil
          c_base = sp[1][0]
          w_exp = sp[1][1]
          aff_pair = cana_extract_real_affine(v, w_exp)
          if aff_pair != nil
            csmul_c = @k.mk_const("complex.smul", ty_funs([ty_real, ty_c], ty_c))
            cadd_c = @k.mk_const("complex.add", ty_funs([ty_c, ty_c], ty_c))
            aff = mk_apps(cadd_c, [mk_apps(csmul_c, [aff_pair[0], v]), aff_pair[1]])
            weq = cana_ring_eq(goal, w_exp, aff)
            if weq != nil
              alt = mk_apps(sp[0], [c_base, aff])
              beq = @d.ap_term(mk_app(sp[0], c_base), weq)
              p_alt = cana_from_hyps_and_lib(goal, hints, extra_rules, v, alt, z0, depth + 1)
              if p_alt != nil
                return cana_congr(mk_lam(v, alt), mk_lam(v, body), z0, p_alt, v, beq)
    # Real-affine pullback: f(a_sc • v + b_off), including f(1 - v), f(-v), f((v + b)/2), etc.
    if body.tag == :app && !tm_free_in?(v, body.a) && tm_free_in?(v, body.b) && !tm_eq(body.b, v)
      aff_pair = cana_extract_real_affine(v, body.b)
      if aff_pair != nil
        a_sc = aff_pair[0]
        b_off = aff_pair[1]
        csmul_c = @k.mk_const("complex.smul", ty_funs([ty_real, ty_c], ty_c))
        cadd_c = @k.mk_const("complex.add", ty_funs([ty_c, ty_c], ty_c))
        aff = mk_apps(cadd_c, [mk_apps(csmul_c, [a_sc, v]), b_off])
        weq = cana_ring_eq(goal, body.b, aff)
        if weq != nil
          gen_aff_th = @session.theorem("is_canalytic_at.comp_affine")
          pos_aff_th = @session.theorem("is_canalytic_at.comp_pos_affine")
          pt_img = mk_apps(cadd_c, [mk_apps(csmul_c, [a_sc, z0]), b_off])
          if gen_aff_th != nil
            pa_nz = cana_discharge_cond(goal, hints, extra_rules, @k.neg_tm(@k.eq_tm(a_sc, mk_lit(Q_ZERO, ty_real))), depth + 1)
            if pa_nz != nil
              pf_out = cana_prove_fn(goal, hints, extra_rules, body.a, pt_img, depth + 1)
              if pf_out != nil
                inst_aff = @d.beta_norm_thm(@k.spec(z0, @k.spec(b_off, @k.spec(a_sc, @k.spec(body.a, gen_aff_th)))))
                p_aff = @k.mp(@k.mp(inst_aff, pa_nz), pf_out)
                aff_fn = strip_app(p_aff.concl)[1][0]
                return tm_eq(aff, body.b) && tm_eq(aff_fn, mk_lam(v, body)) ? p_aff : cana_congr(aff_fn, mk_lam(v, body), z0, p_aff, v, @d.ap_term(body.a, weq))
          if pos_aff_th != nil
            lt_r = @k.mk_const("<", ty_funs([ty_real, ty_real], ty_bool))
            pa_pos = cana_discharge_cond(goal, hints, extra_rules, mk_apps(lt_r, [mk_lit(Q_ZERO, ty_real), a_sc]), depth + 1)
            if pa_pos != nil
              pf_out = cana_prove_fn(goal, hints, extra_rules, body.a, pt_img, depth + 1)
              if pf_out != nil
                inst_aff = @d.beta_norm_thm(@k.spec(z0, @k.spec(b_off, @k.spec(a_sc, @k.spec(body.a, pos_aff_th)))))
                p_aff = @k.mp(@k.mp(inst_aff, pa_pos), pf_out)
                aff_fn = strip_app(p_aff.concl)[1][0]
                return tm_eq(aff, body.b) && tm_eq(aff_fn, mk_lam(v, body)) ? p_aff : cana_congr(aff_fn, mk_lam(v, body), z0, p_aff, v, @d.ap_term(body.a, weq))
    # Fallback: simplify via extra_rules + local set equations + if_pos/if_neg
    set_rules = [] + extra_rules
    if @session.theorem("if_pos") != nil
      set_rules.push(make_rule(@d, @session.theorem("if_pos"), "if_pos"))
    if @session.theorem("if_neg") != nil
      set_rules.push(make_rule(@d, @session.theorem("if_neg"), "if_neg"))
    goal.hyps.each -> (h)
      eq = dest_binop(h[1], "=")
      if eq != nil && (eq[0].tag == :var || (eq[0].tag == :const && @session.k.defs.has_key?(eq[0].name))) && !tm_free_in?(v, eq[0])
        set_rules.push(automatic_simp_rule(@k.assume(h[1]), "local_eq", false))
    prover = self
    s_fb = Simp.new(@d, set_rules, @session.simp_by_head, @session.simp_general)
    s_fb.hyp_rules = hyp_thms(goal)
    s_fb.discharger = ->(c) prover.try_arith_discharge(goal, c)
    fb_eq = s_fb.simp_conv(body, 0)
    fb_rhs = @d.beta_norm_term(dest_binop(fb_eq.concl, "=")[1])
    if !tm_eq(body, fb_rhs)
      ba_fb = @d.beta_norm_conv(dest_binop(fb_eq.concl, "=")[1])
      p_fb = cana_prove_norm(goal, hints, extra_rules, v, fb_rhs, z0, depth + 1)
      if p_fb != nil
        return cana_congr(mk_lam(v, fb_rhs), mk_lam(v, body), z0, p_fb, v, @k.trans(fb_eq, ba_fb))
    nil

  -> cana_solve_goal(goal, hints, extra_rules, depth)
    if depth > 16
      return nil
    bc = @d.beta_norm_conv(goal.concl)
    ct = dest_binop(bc.concl, "=")[1]
    q = dest_unop(ct, "∀")
    if q != nil && q.tag == :lam
      vp = dest_lam_fresh(q, goal.all_terms + [ct])
      sub = cana_solve_goal(goal.add_fix(vp[0].name, vp[0]).with_concl(vp[1]), hints, extra_rules, depth + 1)
      return sub == nil ? nil : @k.eq_mp(@k.sym(bc), @k.gen(vp[0], sub))
    imp = dest_binop(ct, "⇒")
    if imp != nil
      sub = cana_solve_goal(goal.add_hyp(fresh_hyp_name(goal), imp[0]).with_concl(imp[1]), hints, extra_rules, depth + 1)
      return sub == nil ? nil : @k.eq_mp(@k.sym(bc), @k.disch(imp[0], sub))
    cj = dest_binop(ct, "∧")
    if cj != nil
      p1 = cana_solve_goal(goal.with_concl(cj[0]), hints, extra_rules, depth + 1)
      if p1 == nil
        return nil
      p2 = cana_solve_goal(goal.with_concl(cj[1]), hints, extra_rules, depth + 1)
      if p2 == nil
        return nil
      return @k.eq_mp(@k.sym(bc), @k.conj(p1, p2))
    sp = strip_app(ct)
    if sp[0].tag == :const && sp[0].name == "is_canalytic_at" && sp[1].size == 2 && ty_eq(type_of(sp[1][1]), ty_con("complex", []))
      res = cana_prove_fn(goal, hints, extra_rules, sp[1][0], sp[1][1], 0)
      return res == nil ? nil : @k.eq_mp(@k.sym(bc), res)
    nil

  -> cana_extract_real_affine(v, w)
    ty_c = ty_con("complex", [])
    czero = @k.mk_const("complex.zero", ty_c)
    if !tm_free_in?(v, w)
      return [mk_lit(Q_ZERO, ty_real), w]
    if tm_eq(w, v)
      return [mk_lit(Q_ONE, ty_real), czero]
    add_r = @k.mk_const("+", ty_funs([ty_real, ty_real], ty_real))
    sub_r = @k.mk_const("-", ty_funs([ty_real, ty_real], ty_real))
    mul_r = @k.mk_const("*", ty_funs([ty_real, ty_real], ty_real))
    neg_r = @k.mk_const("neg", ty_fun(ty_real, ty_real))
    cadd_c = @k.mk_const("complex.add", ty_funs([ty_c, ty_c], ty_c))
    csub_c = @k.mk_const("complex.sub", ty_funs([ty_c, ty_c], ty_c))
    cneg_c = @k.mk_const("complex.neg", ty_fun(ty_c, ty_c))
    csmul_c = @k.mk_const("complex.smul", ty_funs([ty_real, ty_c], ty_c))
    sp = strip_app(w)
    if sp[0].tag == :const
      nm = sp[0].name
      if nm == "complex.neg" && sp[1].size == 1
        ru = cana_extract_real_affine(v, sp[1][0])
        return ru == nil ? nil : [mk_app(neg_r, ru[0]), mk_app(cneg_c, ru[1])]
      if (nm == "complex.add" || nm == "complex.sub") && sp[1].size == 2
        r1 = cana_extract_real_affine(v, sp[1][0])
        if r1 == nil
          return nil
        r2 = cana_extract_real_affine(v, sp[1][1])
        if r2 == nil
          return nil
        if nm == "complex.add"
          return [mk_apps(add_r, [r1[0], r2[0]]), mk_apps(cadd_c, [r1[1], r2[1]])]
        return [mk_apps(sub_r, [r1[0], r2[0]]), mk_apps(csub_c, [r1[1], r2[1]])]
      if nm == "complex.smul" && sp[1].size == 2 && !tm_free_in?(v, sp[1][0])
        ru = cana_extract_real_affine(v, sp[1][1])
        return ru == nil ? nil : [mk_apps(mul_r, [sp[1][0], ru[0]]), mk_apps(csmul_c, [sp[1][0], ru[1]])]
    nil

  -> tac_canalytic(g, args)
    hints = []
    extra_rules = []
    if args.size > 0
      if args.size < 2 || args[0].text != "\[" || args[args.size - 1].text != "]"
        fail("canalytic: expected optional \[h1, h2, ...] hints")
      inner = arr_sub(args, 1, args.size - 2)
      if inner.size > 0
        split_top(inner, ",").each -> (item)
          res_nm = item.size == 1 ? @session.elab.resolve_const_name(item[0].text) : ""
          if item.size == 1 && @session.k.defs.has_key?(res_nm)
            nm = res_nm
            extra_rules.push(make_rule(@d, @session.k.defs[nm], nm))
            @session.eqns_of(nm).each -> (eqth)
              extra_rules.push(named_equation(eqth, nm))
            if @session.theorem(nm) != nil
              hints.push(@session.theorem(nm))
          else
            th = proof_expr(g.goal, item)
            hints.push(th)
            if dest_binop(th.concl, "=") != nil
              extra_rules.push(make_rule(@d, th, "hint"))
    prf = cana_solve_goal(g.goal, hints, extra_rules, 0)
    if prf == nil
      fail("canalytic failed")
    close(g, fit_concl(prf, g.goal.concl))

