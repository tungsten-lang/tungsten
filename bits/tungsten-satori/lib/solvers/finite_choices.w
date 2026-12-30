# Finite integer relations for omega. A fact like
#   (x = 1 ∧ y = 2) ∨ (x = 3 ∧ y = 4) ∨ ...
# supplies cases, not independent ranges for x and y. Propagate equations
# between relations before splitting the next one. In particular a relation
# whose inputs are determined needs only one ground check.
+ FiniteChoices
  -> new(@d, @target)
    @target_vars = tm_frees(@target)
    @k = @d.k
    @relations = []
    @equations = []
    @fuel = 512
    @nodes = 4096

  # Restrict evaluation to first-order, affine integer expressions. A large
  # power or user definition must not turn a cheap probe into unbounded work.
  -> affine?(t)
    @nodes -= 1
    if @nodes < 0
      return false
    if t.tag == :var || t.tag == :lit
      return ty_eq(t.ty, ty_nat) || ty_eq(t.ty, ty_int)
    if t.tag != :app
      return false
    if t.a.op == OP_NEG
      return affine?(t.b)
    op = binop_opcode(t)
    if op == OP_ADD || op == OP_SUB || (op == OP_MUL && (t.a.b.tag == :lit || t.b.tag == :lit))
      return affine?(t.a.b) && affine?(t.b)
    false

  -> eligible?(p, choices)
    op = binop_opcode(p)
    if op == OP_AND || op == OP_OR
      return eligible?(p.a.b, choices) && eligible?(p.b, choices)
    if choices && (op != OP_EQ || p.a.b.tag != :var || !p.b.cl)
      return false
    if op == OP_EQ || op == OP_LT || op == OP_LE
      return affine?(p.a.b) && affine?(p.b)
    p.op == OP_FALSE && !choices

  -> prove(hyps, extra)
    if !eligible?(@target, false)
      return nil
    hyps.each -> (h) add(@k.assume(h[1]))
    extra.each -> (th) add(th)
    if @relations.empty?() || @nodes < 0
      return nil
    search({}, 0)

  -> add(th)
    p = th.concl
    op = binop_opcode(p)
    if op == OP_OR && eligible?(p, true)
      @relations.push([th, tm_frees(p), false])
    if op == OP_EQ && p.a.b.tag == :var && affine?(p.a.b) && affine?(p.b)
      @equations.push([th, tm_frees(p.b)])
    0

  # Each binding is itself a theorem v = numeral, including its hypotheses.
  # Transport it by congruence so no substitution changes an assumption.
  -> ground(t, env)
    if t.cl
      return @k.refl(t)
    if t.tag == :var
      return env[t.vkey]
    if t.a.cl
      return @d.ap_term(t.a, ground(t.b, env))
    if t.b.cl
      return @d.ap_thm(ground(t.a, env), t.b)
    @k.mk_comb(ground(t.a, env), ground(t.b, env))

  -> evaluate(t, env)
    eq = ground(t, env)
    @k.trans(eq, @k.compute(eq.concl.b))

  -> bind(th, env)
    p = th.concl
    if binop_opcode(p) == OP_AND
      return bind(@k.conj1(th), env) && bind(@k.conj2(th), env)
    key = p.a.b.vkey
    if env.has_key?(key)
      return false
    env[key] = @k.trans(th, evaluate(p.b, env))
    true

  -> search(env, depth)
    if depth > 64 || @fuel <= 0
      return nil
    @fuel -= 1
    changed = true
    while changed
      changed = false
      @equations.each -> (row)
        v = row[0].concl.a.b
        if !env.has_key?(v.vkey) && row[1].all?(-> (x) env.has_key?(x.vkey))
          changed = bind(row[0], env)
    if @target.op != OP_FALSE && @target_vars.all?(-> (x) env.has_key?(x.vkey))
      result = evaluate(@target, env)
      if result.concl.b.op == OP_TRUE
        return @d.eqt_elim(result)
    next_case = nil
    @relations.each -> (row)
      # Each chosen relation holds by its branch assumption.
      if row[2]
        next
      if row[1].all?(-> (x) env.has_key?(x.vkey))
        test = evaluate(row[0].concl, env)
        if test.concl.b.op == OP_FALSE
          return @k.false_elim(@k.eq_mp(test, row[0]), @target)
      elsif next_case == nil && row[1].all?(-> (x) !env.has_key?(x.vkey))
        next_case = row
    if next_case == nil
      return nil
    next_case[2] = true
    proof = split(next_case[0], env, depth)
    next_case[2] = false
    proof

  -> split(th, env, depth)
    if depth > 64 || @fuel <= 0
      return nil
    p = th.concl
    if binop_opcode(p) != OP_OR
      branch = env.dup
      if !bind(th, branch)
        return nil
      return search(branch, depth + 1)
    left = split(@k.assume(p.a.b), env, depth + 1)
    if left == nil
      return nil
    right = split(@k.assume(p.b), env, depth + 1)
    if right == nil
      return nil
    @k.disj_cases(th, left, right)
