# A bounded second pass for goals that need more than one solver. The
# context stays fixed: all conversions, derived facts and discharged guards
# are kernel theorems. No speculative assumption is added to the context.
+ AutoComposition
  -> new(@prover, @goal, @hints)
    @k = @prover.k
    @d = @prover.d
    @session = @prover.session

  -> prepare
    if @goal.hyps.size + @hints.size > 32 || !@prover.auto_small_term?(@goal.concl, [192])
      return false
    @facts = (@goal.hyps.map -> (h) @k.assume(h[1])) + @hints
    @rules = []
    @equations = []
    @facts.each -> (th)
      if !@prover.auto_small_term?(th.concl, [256])
        next
      if binop_opcode(th.concl) == OP_EQ
        if !tm_eq(th.concl.a.b, th.concl.b)
          @equations.push(th)
          @equations.push(@k.sym(th))
      elsif binop_opcode(th.concl) == OP_IMP || dest_unop_op(th.concl, OP_ALL) != nil
        if binop_opcode(premise_conclusion(th.concl)) == OP_EQ
          @equations.push(th)
        @rules.push(th)
    @memo = {}
    @fuel = 48
    @linear = [4]
    @paths = 4
    true

  -> prove(pending)
    if !prepare
      return nil
    @pending = pending
    solve(@goal.concl, 4)

  # Hashes only locate a bucket. Match the entire term before reusing a
  # success or pruning a repeated search at equal or smaller depth.
  -> solve(t, depth)
    if depth < 0 || @fuel <= 0 || !@prover.auto_small_term?(t, [192])
      return nil
    if @memo[t.h] == nil
      @memo[t.h] = []
    row = @memo[t.h].find(-> (entry) tm_eq(entry[0], t))
    if row != nil
      if row[2] != nil || row[1] >= depth
        return row[2]
      row[1] = depth
    else
      row = [t, depth, nil]
      @memo[t.h].push(row)
    @fuel -= 1
    proof = search(@goal.with_concl(t), depth)
    row[2] = proof
    proof

  -> search(goal, depth)
    t = goal.concl
    if depth < 4
      known = @facts.find(-> (th) tm_eq(th.concl, t))
      if known != nil
        return known
      if binop_opcode(t) == OP_EQ && tm_eq(t.a.b, t.b)
        return @k.refl(t.b)
      if @paths > 0 && counted_request(t) != nil
        @paths -= 1
        path = RankingSearch.new(@prover).prove(goal, @hints, false)
        if path != nil
          return path
      if binop_opcode(t) == OP_EQ && @prover.numeric_type?(type_of(t.b))
        equal = @prover.ring_congruence(t.a.b, t.b, [64])
        if equal != nil
          return equal
      if @prover.comparison?(t)
        arith = @prover.auto_arithmetic_proof(goal, @facts, @linear)
        if arith != nil
          return arith
    if depth == 0
      return nil
    head = rule_head_const_name(t)
    # Prefer a directly applicable local rule to expanding its arguments.
    @rules.each -> (th)
      if rule_head_const_name(premise_conclusion(th.concl)) == head
        result = apply_rule(goal, th, depth)
        if result != nil
          return result
    @equations.each -> (eq)
      if @fuel <= 0
        return nil
      conv = conversion(goal, eq)
      if conv != nil && !tm_eq(conv.concl.b, t)
        proof = solve(conv.concl.b, depth - 1)
        if proof != nil
          return @k.eq_mp(@k.sym(conv), proof)
    if depth == 4
      # Only revisit rules that matched but left premises open. Reuse
      # their substitutions instead of repeating root retrieval.
      @pending.each -> (entry)
        if entry[1] != nil
          result = discharge(goal, entry[1], depth)
          if result != nil
            return result
    if head != nil && @fuel > 0
      # A typed shortlist may surface rules outside the original top eight.
      @session.selected_premises(goal, true).each -> (th)
        if depth == 4 && @pending.any?(-> (entry) entry[0] == th)
          next
        if @fuel <= 0
          return nil
        result = apply_rule(goal, th, depth)
        if result != nil
          return result
    nil

  -> numeric_result
    if !prepare
      return nil
    t = @goal.concl
    head = rule_head_const_name(t)
    # A registered rule may have a symbolic numeric result which only
    # simplifies after a premise fixes its parameters, e.g. c * 0 = 0.
    if head != nil
      @prover.auto_registered_hints(@goal).each -> (th)
        if @fuel <= 0
          return nil
        general = numeric_result_rule(th, head, t.b)
        if general != nil
          result = apply_rule(@goal, general, 4)
          if result != nil
            return result
    nil

  # From H → P x (f x) derive H → f x = y → P x y. Matching P x y
  # first lets the ordinary premise matcher infer the variables of f.
  -> numeric_result_rule(th, head, literal)
    target = premise_conclusion(th.concl)
    if target.tag != :app || target.b.tag != :app || rule_head_const_name(target) != head ||
        !ty_eq(type_of(target.b), type_of(literal)) || !@prover.auto_small_term?(th.concl, [192])
      return nil
    opened = @d.spec_all(th)
    vars = tm_frees(opened.concl)
    guards = []
    while binop_opcode(opened.concl) == OP_IMP
      guards.push(opened.concl.a.b)
      opened = @d.undisch(opened)
    if guards.empty?() || opened.concl.tag != :app || rule_head_const_name(opened.concl) != head
      return nil
    eq = @k.eq_tm(opened.concl.b, literal)
    conv = @k.mk_comb(@k.refl(opened.concl.a), @k.assume(eq))
    proof = @k.disch(eq, @k.eq_mp(conv, opened))
    guards.reverse.each -> (guard) proof = @k.disch(guard, proof)
    @d.gen_all(vars, proof)

  -> conversion(goal, eq)
    begin
      if binop_opcode(eq.concl) == OP_EQ
        lhs = eq.concl.a.b
        if tm_contains?(eq.concl.b, lhs) || !tm_contains?(goal.concl, lhs)
          return nil
        return @prover.replace_conv_opt(goal.concl, lhs, eq)
      @fuel -= 1
      rule = make_rule(@d, eq, "auto")
      @prover.rewrite_once(rule, goal.concl, goal)
    rescue mismatch
      nil

  -> apply_rule(goal, th, depth)
    begin
      if @fuel <= 0
        return nil
      @fuel -= 1
      applied = @prover.instantiate_to(goal, th, [], goal.concl, true, @hints, true)
      discharge(goal, applied, depth)
    rescue mismatch
      nil

  -> discharge(goal, applied, depth)
    begin
      result = applied[0]
      applied[1].each -> (premise)
        proof = solve(@d.beta_norm_term(premise), depth - 1)
        if proof == nil
          return nil
        result = @d.prove_hyp(@prover.fit_concl(proof, premise), result)
      @prover.fit_concl(result, goal.concl)
    rescue mismatch
      nil
