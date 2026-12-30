# Auto rule indexing, shape matching, and registered rule replay.

+ Prover
  -> auto_rule_conclusion(t)
    while true
      quant = dest_unop(t, "∀")
      if quant != nil && quant.tag == :lam
        t = quant.b
      else
        if binop_opcode(t) != OP_IMP
          break
        t = t.b
    t

  -> auto_rule_comparison(t)
    conclusion = auto_rule_conclusion(t)
    cmp_rel?(conclusion) ? conclusion : nil

  -> auto_rule_shape(t)
    c = auto_rule_comparison(t)
    if c == nil
      return nil
    [c.a.a.name, auto_operand_head(c.a.b), auto_operand_head(c.b), ty_show(type_of(c.a.b))]

  -> auto_logic_key(conclusion)
    head = spine_head(conclusion)
    head.tag == :const ? "logic|" + head.name : "*"

  # Prefer reflexivity or a matching pair of operand constructors for a
  # user-defined relation. The ordinary bucket still supplies every fallback.
  -> auto_relation_operand_key(term)
    if term.tag != :app
      return nil
    # The outer negation alone does not distinguish a negative lemma
    # about injectivity from one about surjectivity, for example.
    if term.a.op == OP_NOT
      head = spine_head(term.b)
      return head.tag == :const ? "negative|" + head.name : nil
    # Existential rules with different witness predicates share the ∃ head.
    # Prefer a rule with the same binder count and visible predicate.
    binder = dest_unop(term, "∃")
    if binder != nil
      count = 0
      while binder != nil && binder.tag == :lam
        count += 1
        term = binder.b
        binder = dest_unop(term, "∃")
      head = spine_head(term)
      if count > 0 && head.tag == :const
        key = "exists|" + count.to_s + "|" + head.name
        pair = dest_binop(term, "∧")
        if pair != nil
          property = strip_app(auto_rule_conclusion(pair[0]))[0]
          if property.tag == :const
            return key + "|" + property.name
        return key
      return nil
    spine = strip_app(term)
    head = spine[0]
    if head.tag != :const || head.op != OP_NONE
      return nil
    # Rules such as continuity under addition and multiplication have the
    # same predicate head. Prefer the rule for the body's outer operation.
    first = spine[1][0]
    if first.tag == :lam
      body = first.b
      key = "lambda|" + head.name + "|"
      if body.tag == :bnd
        return key + (body.idx == 0 ? "id" : "const")
      if body.mx == 0
        return key + "const"
      op = spine_head(body)
      if op.tag == :const
        return key + "op:" + op.name
    elsif first.tag == :app && type_of(first).fun?
      op = spine_head(first)
      if op.tag == :const
        return "lambda|" + head.name + "|op:" + op.name
    if term.a.tag != :app
      return nil
    a = term.a.b
    b = term.b
    if tm_eq(a, b)
      return "refl|" + head.name
    if a.tag != :app || b.tag != :app
      return nil
    left = spine_head(a)
    right = spine_head(b)
    if left.tag != :const || right.tag != :const
      return nil
    "relation|" + head.name + "|" + left.name + "|" + right.name

  # All registered rules are closed. Their projections and index keys depend
  # only on the library, so detached searches can share one session index.
  -> build_registered_index
    index = {}
    context = Goal.new([], [], @k.false_tm)
    @session.auto_rules.each -> (name, th)
      begin
        auto_relation_parts(th, [32]).each -> (part)
          auto_hint_rules(context, part).each -> (rule)
            conclusion = auto_rule_conclusion(rule.concl)
            shape = auto_rule_shape(conclusion)
            if shape == nil
              keys = [auto_logic_key(conclusion)]
              specific = auto_relation_operand_key(conclusion)
              if specific != nil
                keys.push(specific)
            else
              if ty_vars(type_of(conclusion.a.b)).size > 0
                shape[3] = "*"
              keys = ["math|" + shape.join("|")]
              [[shape[0], shape[1], "?rhs", shape[3]], [shape[0], "?lhs", shape[2], shape[3]]].each -> (parts)
                keys.push("math|" + parts.join("|"))
            entry = [name, th, rule]
            keys.each -> (key)
              if index[key] == nil
                index[key] = []
              index[key].push(entry)
      rescue e
        0
    index

  -> registered_index
    index = @session.auto_rule_index
    if index == nil
      index = build_registered_index
      @session.auto_rule_index = index
    index

  -> add_registered_bucket(index, key, out, limit)
    bucket = index[key]
    if bucket != nil
      bucket.each -> (entry)
        if out.size >= limit
          return
        # Shadowing a name does not transfer its old registration.
        if @session.theorems[entry[0]] == entry[1]
          auto_add_fact(out, entry[2])

  -> auto_registered_hints(goal)
    index = registered_index
    keys = ["*"]
    conclusion = auto_rule_conclusion(goal.concl)
    if cmp_rel?(conclusion)
      lefts = auto_operand_heads(conclusion.a.b) + ["*"]
      rights = auto_operand_heads(conclusion.b) + ["*"]
      [ty_show(type_of(conclusion.a.b)), "*"].each -> (ty)
        lefts.each -> (left)
          rights.each -> (right)
            keys.push("math|" + [conclusion.a.a.name, left, right, ty].join("|"))
    else
      specific = auto_relation_operand_key(conclusion)
      if specific != nil
        keys = [specific] + keys
      keys.push(auto_logic_key(conclusion))
    out = []
    keys.each -> (key) add_registered_bucket(index, key, out, 128)
    out

  # A one-sided lookup depends only on the operand heads and type. Probe
  # each bucket once in search order, without constructing synthetic goals.
  -> registered_endpoint_rules(terms)
    index = registered_index
    candidates = []
    visited = {}
    terms.each -> (term)
      if term.tag != :app || !numeric_type?(type_of(term))
        next
      heads = auto_operand_heads(term) + ["*"]
      types = [ty_show(type_of(term)), "*"]
      ["=", "≤", "<"].each -> (relation)
        [:left, :right].each -> (side)
          types.each -> (ty)
            heads.each -> (head)
              pair = side == :left ? head + "|?rhs" : "?lhs|" + head
              key = "math|" + relation + "|" + pair + "|" + ty
              if !visited.has_key?(key)
                visited[key] = true
                add_registered_bucket(index, key, candidates, 32)
                if candidates.size == 32
                  return candidates
    candidates

  # Compare open terms before specializing any theorem. The same binders and
  # guards must surround the requested conjunct on both sides.
  -> pointwise_conjunct_path(source, target, fuel)
    if fuel[0] <= 0
      return nil
    fuel[0] -= 1
    if tm_eq(source, target)
      return []
    pair = dest_binop(source, "∧")
    if pair != nil
      left = pointwise_conjunct_path(pair[0], target, fuel)
      if left != nil
        return [:left] + left
      right = pointwise_conjunct_path(pair[1], target, fuel)
      return right == nil ? nil : [:right] + right
    quant = dest_unop(source, "∀")
    if quant != nil && quant.tag == :lam
      want = dest_unop(target, "∀")
      if want != nil && want.tag == :lam && ty_eq(quant.ty, want.ty)
        tail = pointwise_conjunct_path(quant.b, want.b, fuel)
        return tail == nil ? nil : [:all] + tail
    guard = dest_binop(source, "⇒")
    if guard != nil
      want = dest_binop(target, "⇒")
      if want != nil && tm_eq(guard[0], want[0])
        tail = pointwise_conjunct_path(guard[1], want[1], fuel)
        return tail == nil ? nil : [:guard] + tail
    nil

  -> prove_pointwise_conjunct(th, path, i)
    if i == path.size
      return th
    case path[i]
    when :left
      return prove_pointwise_conjunct(@k.conj1(th), path, i + 1)
    when :right
      return prove_pointwise_conjunct(@k.conj2(th), path, i + 1)
    when :all
      v = dest_lam_fresh(dest_unop(th.concl, "∀"), [th.concl] + th.hyps)[0]
      return @k.gen(v, prove_pointwise_conjunct(@k.spec(v, th), path, i + 1))
    else
      p = dest_binop(th.concl, "⇒")[0]
      @k.disch(p, prove_pointwise_conjunct(@k.mp(th, @k.assume(p)), path, i + 1))

  # Use the same fresh coordinates on both sides of a quantified bound.
  # A one-premise linear certificate allows rearranged polynomial terms.
  -> auto_pointwise_comparison(goal, facts)
    if !auto_small_term?(goal.concl, [160])
      return nil
    target = goal.concl
    variables = []
    binder = dest_unop(target, "∀")
    while binder != nil && binder.tag == :lam && variables.size < 3
      v = auto_fresh(goal, facts, variables, binder.ty)
      variables.push(v)
      target = tm_instantiate(binder.b, v, 0)
      binder = dest_unop(target, "∀")
    if variables.empty?() || !comparison?(target)
      return nil
    attempts = 0
    facts.each -> (fact)
      if attempts >= 6
        return nil
      if !auto_small_term?(fact.concl, [160])
        next
      source = fact
      i = 0
      while i < variables.size
        quant = dest_unop(source.concl, "∀")
        if quant == nil || quant.tag != :lam || !ty_eq(quant.ty, variables[i].ty)
          break
        source = @k.spec(variables[i], source)
        i += 1
      if !comparison?(source.concl) || !ty_eq(type_of(source.concl.a.b), type_of(target.a.b))
        next
      attempts += 1
      begin
        if auto_binary_cost_ok?([target, source.concl])
          proof = linarith_proof(Goal.new([], [], target), [source])
          return regen(proof, variables)
      rescue e
        0
    nil

  # The direct pass requires every guard to be a known fact. Reject
  # impossible rules before spending the shared matching budget. The
  # recursive pass can prove new guards, so it must retain those rules.
  -> registered_guards_possible?(rule, context)
    t = rule.concl
    while true
      quant = dest_unop_op(t, OP_ALL)
      if quant != nil && quant.tag == :lam
        t = quant.b
      elsif binop_opcode(t) == OP_IMP
        guard = t.a.b
        if context.all?(-> (fact) distinct_proposition_heads?(guard, fact.concl))
          return false
        t = t.b
      else
        return true

  # Registered bounds can be intermediate facts rather than the entire goal.
  # Select by existing endpoints; matching still retains every rule guard.
  -> auto_registered_arithmetic(goal, hints, budget, seen = [], known_only = false)
    if budget[0] <= 0 || !comparison?(goal.concl) || goal.hyps.size > 12 || hints.size > 8 || !auto_small_term?(goal.concl, [256])
      return nil
    terms = []
    auto_collect_terms(goal.concl, terms)
    goal.hyps.each -> (h) auto_collect_terms(h[1], terms)
    candidates = registered_endpoint_rules(terms)
    if candidates.size == 0
      return nil
    budget[0] -= 1
    supplied = hints.empty?() ? hints : hints + auto_hint_instances(goal, hints, terms, false, true)
    context = (goal.hyps.map -> (h) @k.assume(h[1])) + supplied
    if known_only
      candidates = candidates.select -> (rule) registered_guards_possible?(rule, context)
    instances = auto_hint_instances(goal, candidates, terms, false, true)
    if instances.size == 0
      return nil
    if known_only
      bounds = []
      instances.each -> (instance)
        bound = instance
        imp = dest_binop(bound.concl, "⇒")
        while imp != nil
          premise = context.find(-> (th) tm_eq(th.concl, imp[0]))
          if premise == nil
            break
          bound = @k.mp(bound, premise)
          imp = dest_binop(bound.concl, "⇒")
        if imp == nil && comparison?(bound.concl)
          bounds.push(bound)
      return bounds.size == 0 ? nil : auto_arithmetic_proof(goal, context + bounds, budget)
    if !auto_arithmetic_counterexample(goal, context + instances)
      proof = auto_arithmetic_forward(goal, supplied + instances, budget)
      if proof != nil
        return proof
    # First check which suggested bound would actually close the arithmetic
    # goal. Only then spend premise-search fuel on its quantified guards.
    # The provisional assumption must be discharged by the proved bound.
    instances.each -> (instance)
      conclusion = auto_rule_comparison(instance.concl)
      if conclusion != nil && budget[0] > 0
        # The index looks under binders. Only a specialized comparison can
        # serve as a provisional arithmetic fact in this goal.
        if !tm_closed_bound?(conclusion)
          next
        bridge = auto_arithmetic_proof(goal, context + [@k.assume(conclusion)], budget)
        if bridge != nil
          bound = auto_hint_proof(goal.with_concl(conclusion), [instance], supplied, budget, seen + [goal.concl])
          if bound != nil
            return @d.prove_hyp(bound, bridge)
    nil

  # A quantified premise can determine a whole function whose value at the
  # goal differs syntactically, e.g. a bound on f(y) for all y > x at x.
  -> auto_quantified_bound(goal, hints, feedback = false)
    if !comparison?(goal.concl) || goal.hyps.size + hints.size > 12 || !auto_small_term?(goal.concl, [160])
      return nil
    rows = goal.hyps.select -> (h) dest_unop(h[1], "∀") != nil
    hints.each -> (th)
      if dest_unop(th.concl, "∀") != nil
        rows.push(["", th.concl])
    nodes = [384]
    if rows.empty?() || @session.auto_rules.empty?() || !rows.all?(-> (row) auto_small_term?(row[1], nodes))
      return nil
    candidates = auto_registered_hints(goal)
    # Use the quantified facts as matching patterns before spending any fuel
    # on subexpressions. The instantiated theorem still has every premise.
    instances = auto_hint_instances(Goal.new(goal.fixes, rows, goal.concl), candidates, [], false, true)
    worker = Prover.new(@session, application_conversions)
    worker.registered_search = true
    budget = [32, 4]
    attempts = 0
    instances.each -> (instance)
      if attempts >= 4 || budget[0] <= 0
        return nil
      if !auto_small_term?(instance.concl, [512])
        next
      attempts += 1
      begin
        instance = @d.beta_norm_thm(instance)
        bound = auto_rule_conclusion(instance.concl)
        if !comparison?(bound) || !tm_closed_bound?(bound) || !auto_small_term?(bound, [160])
          next
        bridge = @k.assume(bound)
        if !tm_eq(bound, goal.concl)
          if !auto_binary_cost_ok?([bound, goal.concl])
            next
          bridge = auto_arithmetic_proof(goal, [bridge], [1])
          if bridge == nil || !hyps_has?(bridge.hyps, bound)
            next
        sub = goal.with_concl(bound)
        if feedback
          applied = match_feedback_rule(sub, instance, hints, 256)
          if applied != nil
            conditional = @d.prove_hyp(applied[0], bridge)
            note = hint_premise_note(goal, [conditional, applied[1]], hints, [5], nil, 128, 4)
            if note != nil
              return note
        else
          proof = worker.auto_hint_proof(sub, [instance], hints, budget, [])
          if proof != nil
            return @d.prove_hyp(proof, bridge)
      rescue unsupported
        0
    nil

  -> auto_default_hints(goal, left_only = false)
    shape = auto_rule_shape(goal.concl)
    if shape == nil
      return []
    index = @session.auto_default_index
    if index == nil
      index = {}
      context = Goal.new([], [], @k.false_tm)
      analytic_order = ["exp_le_exp", "exp_lt_exp", "log_le_log", "log_lt_log",
        "exp_le_one_iff", "exp_lt_one", "one_le_exp_iff"]
      names = ["sum_below.congr", "sum_below.eq_of_recurrence", "sqrt_nonneg", "sqrt_pos", "sqrt_le_sqrt", "sqrt_lt_sqrt",
        "sequence.descent_on.nat", "sequence.descent_length.nat",
        "recurrence.geometric_sum.nat", "recurrence.geometric_sum_of_pos.nat",
        "sq_sqrt", "sqrt_sq", "sqrt_sq_eq_abs", "sqrt_eq_of_mul_self", "sqrt_mul",
        "sqrt_lt_iff", "lt_sqrt_iff", "exp_pos", "exp_nonneg", "one_lt_exp", "exp_ge_one_add",
        "log_nonneg", "log_pos", "log_neg", "log_le_sub_one",
        "sq_nonneg.int", "sq_nonneg.rat", "sq_nonneg.real", "two_mul_le_add_sq.nat",
        "square_gap.le_abs.int", "square_gap.le_abs.rat", "square_gap.le_abs.real",
        "one_add_lt_exp", "exp_tangent_le", "exp_tangent_lt", "exp_midpoint_le", "exp_midpoint_lt",
        "exp_weighted_jensen", "exp_weighted_jensen_lt", "sqrt_le_iff", "le_sqrt_iff",
        "one_div_sqrt_le_div_iff", "one_div_sqrt_lt_div_iff", "div_le_one_div_sqrt_iff", "div_lt_one_div_sqrt_iff",
        "sqrt_sub_sq_le_abs", "sqrt_sub_abs_le", "log_midpoint_le", "log_midpoint_lt",
        "log_weighted_jensen", "log_weighted_jensen_lt", "sub_one_le_mul_log", "neg_mul_log_le_scale",
        "sum_below.entropy_le_log.real",
        "list_sum.weighted_sqrt_mul_le.real", "list_sum.sqrt_mul_le.real",
        "sum_below.weighted_sqrt_mul_le.real", "sum_below.sqrt_mul_le.real",
        "sqrt_mul.weighted_add_le", "sqrt_mul.add_le", "abs_le_sqrt_mul", "norm2.add_le", "norm2.sub_le"] + analytic_order
      ["nat", "int", "rat", "real"].each -> (suffix)
        ["sequence.monotone_on", "sequence.antitone_on",
          "sum_nonneg", "sum_le", "sum_add", "sum_sub", "sum_const_mul", "sum_mul_const",
          "sum_below.split", "sum_below.const_le", "sum_below.le_const", "sum_below.mono",
          "sum_below.zero", "sum_below.eq_zero", "sum_below.swap", "sum_below.exchange",
          "sum_below.scale", "sum_below.add", "sum_below.sub", "sum_below.succ_front",
          "sum_below.single", "sum_below.single_out", "sum_below.single_eq",
          "sum_const", "sum_below.eq_const", "sum_below.eq_one", "sum_telescope"].each -> (prefix)
          names.push(prefix + "." + suffix)
      ["list_sum", "sum_below"].each -> (prefix)
        ["int", "rat", "real"].each -> (suffix)
          ["weighted_cauchy", "cauchy"].each -> (rule)
            names.push(prefix + "." + rule + "." + suffix)
        ["weighted_cauchy_sqrt", "cauchy_sqrt", "weighted_minkowski", "minkowski"].each -> (rule)
          names.push(prefix + "." + rule + ".real")
      ["int", "rat", "real"].each -> (suffix)
        ["recurrence.geometric_sum", "recurrence.geometric_forcing",
          "abs_nonneg", "abs_pos", "abs_of_nonneg", "abs_of_nonpos", "le_abs_self",
          "neg_le_abs", "neg_abs_le", "abs_le_of", "abs_lt_of", "abs_add", "abs_sub",
          "abs_sub_le", "abs_sub_abs_le_abs_sub", "abs_abs_sub_abs_le", "abs_mul",
          "abs_neg", "abs_sub_comm", "abs_abs", "abs_sq", "sq_abs", "sq_le_sq",
          "sq_lt_sq", "abs_le_of_sq_le_sq"].each -> (prefix)
          names.push(prefix + "." + suffix)
      ["nat", "int", "rat", "real"].each -> (suffix)
        ["div_eq_zero_of_den_eq_zero", "min_le_left", "min_le_right", "le_min", "lt_min", "min_eq_left",
          "min_eq_right", "min_comm", "min_self", "le_max_left", "le_max_right",
          "max_le", "max_lt", "max_eq_left", "max_eq_right", "max_comm", "max_self",
          "min_le_max", "min_add_max", "min_le_min", "max_le_max",
          "max_le_mul_max", "mul_min_le_min"].each -> (prefix)
          names.push(prefix + "." + suffix)
      power_identities = []
      ["nat", "int", "rat", "real"].each -> (suffix)
        ["pow_add", "pow_mul", "mul_pow"].each -> (prefix)
          name = prefix + "." + suffix
          power_identities.push(name)
          names.push(name)
        ["pow_nonneg", "pow_pos", "one_le_pow", "pow_le_one", "pow_le_pow_left",
          "pow_le_pow_right", "pow_le_pow_of_le_one", "pow_lt_pow_left",
          "pow_lt_pow_right"].each -> (prefix)
          names.push(prefix + "." + suffix)
      division_order = []
      ["nat", "int"].each -> (suffix)
        ["div_mul_le", "lt_mul_div_succ", "mod_lt", "mod_nonneg",
          "div_le_div_right", "add_mul_div", "div_self", "mul_div_cancel_left",
          "mul_div_cancel_right", "mul_mod_right", "mul_mod_left", "mod_mod", "mod_self", "add_div_right"].each -> (prefix)
          names.push(prefix + "." + suffix)
        ["div_le_iff_lt_succ_mul", "lt_div_iff_succ_mul_le", "div_eq_iff"].each -> (prefix)
          name = prefix + "." + suffix
          division_order.push(name)
          names.push(name)
      names = names + ["div_le_self.nat", "mod_le.nat", "mod_zero.nat", "mod_zero.int", "eq_sub_of_add_eq.nat"]
      ["rat", "real"].each -> (suffix)
        ["one_div_pos", "one_div_nonneg", "one_div_neg", "div_pos", "div_nonneg",
          "div_le_div_of_nonneg_right", "div_lt_div_of_pos_right",
          "div_le_div_of_nonneg_left", "one_div_le_one_div_of_le",
          "one_div_lt_one_div_of_lt", "div_self", "mul_div_cancel",
          "mul_div_cancel_right", "mul_div_cancel_left", "one_div_one_div"].each -> (prefix)
          names.push(prefix + "." + suffix)
        ["div_le_iff", "le_div_iff", "div_lt_iff", "lt_div_iff", "div_le_one",
          "div_le_div_iff", "div_lt_div_iff", "eq_div_iff", "div_eq_iff"].each -> (prefix)
          name = prefix + "." + suffix
          division_order.push(name)
          names.push(name)
      names.each -> (name)
        # Also watch absent names, so a later import can add a default.
        @session.auto_default_names[name] = true
        th = auto_loaded_rule(name)
        if th != nil
          rules = auto_hint_rules(context, th)
          # These unconditional identities are equally useful in either
          # direction. Kernel symmetry avoids an arithmetic detour.
          if power_identities.include?(name)
            rules.push(sym_rule(th))
          rules.each -> (rule)
            pattern = auto_rule_shape(rule.concl)
            # Order equivalences reduce an exp/log comparison to its inputs.
            # Their reverse directions would introduce exp/log into arbitrary
            # arithmetic goals; those remain available as explicit hints.
            oriented = !analytic_order.include?(name) || (pattern != nil && (["c:exp", "c:log"].include?(pattern[1]) || ["c:exp", "c:log"].include?(pattern[2])))
            # Clear a quotient goal only after proving its denominator guard.
            # Reverse directions remain explicit, avoiding division in ordinary
            # product comparisons and unconstrained denominator searches.
            if division_order.include?(name)
              oriented = pattern != nil && (pattern[1] == "c:/" || pattern[2] == "c:/")
            if pattern != nil && oriented
              # Generic defaults share a lookup bucket, but instantiate_to
              # still checks the full types and every premise before use.
              operand = auto_rule_conclusion(rule.concl).a.b
              if ty_vars(type_of(operand)).size > 0
                pattern[3] = "*"
              key = pattern.join("|")
              bucket = index[key]
              if bucket == nil
                bucket = []
                index[key] = bucket
              bucket.push(rule)
              if pattern[0] == "="
                key = ["=", pattern[1], "?rhs", pattern[3]].join("|")
                bucket = index[key]
                if bucket == nil
                  bucket = []
                  index[key] = bucket
                bucket.push(rule)
      @session.auto_default_index = index
    out = []
    keys = []
    relation = auto_rule_conclusion(goal.concl)
    lefts = auto_operand_heads(relation.a.b) + ["*"]
    rights = left_only ? ["?rhs"] : auto_operand_heads(relation.b) + ["*"]
    [shape[3], "*"].each -> (ty)
      lefts.each -> (left)
        rights.each -> (right)
          key = [shape[0], left, right, ty].join("|")
          if !keys.include?(key)
            keys.push(key)
            bucket = index[key]
            if bucket != nil
              out = out + bucket
    out

  # Instantiate equalities at existing numeric subexpressions, then let the
  # arithmetic search discharge their guards and combine their conclusions.
  # This final root fallback neither invents endpoints nor recursively expands
  # newly derived terms: at most64 terms,32 rules/matches and8 instances.
  -> auto_subterm_arithmetic(goal, hints)
    if !comparison?(goal.concl)
      return nil
    terms = []
    auto_collect_terms(goal.concl, terms)
    goal.hyps.each -> (h) auto_collect_terms(h[1], terms)
    candidates = []
    hints.each -> (hint)
      if candidates.size < 32
        auto_add_fact(candidates, hint)
    terms.each -> (term)
      if term.tag == :app && numeric_type?(type_of(term)) && candidates.size < 32
        probe = goal.with_concl(@k.eq_tm(term, term))
        auto_default_hints(probe, true).each -> (rule)
          if candidates.size < 32
            auto_add_fact(candidates, rule)
    instances = auto_hint_instances(goal, candidates, terms, true)
    if instances.size > 0
      proof = auto_arithmetic_forward(goal, hints + instances)
      if proof != nil
        return proof
    # A default bound can also contribute to arithmetic without matching the
    # whole goal, e.g. a square bound followed by an added positive margin.
    # Instantiate only at existing terms; the ordinary checker proves the
    # final comparison, including strictness and every rule premise.
    cmp = dest_cmp_rel(goal.concl)
    if !["≤", "<"].include?(cmp[0]) || goal.hyps.size > 12 || hints.size > 8 || !auto_small_term?(goal.concl, [256])
      return nil
    probe = goal
    if cmp[0] == "<"
      rel = @k.mk_const("≤", ty_funs([type_of(cmp[1]), type_of(cmp[1])], ty_bool))
      probe = goal.with_concl(mk_apps(rel, [cmp[1], cmp[2]]))
    rules = auto_default_hints(probe)
    instances = auto_hint_instances(goal, rules, terms)
    if instances.size == 0
      return nil
    auto_arithmetic_forward(goal, hints + instances)

  -> auto_arithmetic_shape?(term, leaves)
    conjunction = dest_binop(term, "∧")
    if conjunction != nil
      return auto_arithmetic_shape?(conjunction[0], leaves) && auto_arithmetic_shape?(conjunction[1], leaves)
    leaves[0] -= 1
    comparison = dest_cmp_rel(term)
    leaves[0] >= 0 && comparison != nil && numeric_type?(type_of(comparison[1]))

  # Expose small defined arithmetic expressions once, keeping recursive tails
  # folded. Every new hypothesis is derived from its original checked equation.
  -> auto_defined_arithmetic(goal, hints, budget, rewrite_hints = false)
    comparison = dest_cmp_rel(goal.concl)
    shape = rewrite_hints ? auto_arithmetic_shape?(goal.concl, [4]) : (comparison != nil && numeric_type?(type_of(comparison[1])))
    if budget[0] <= 0 || !shape || goal.hyps.size > 12 || hints.size > 8 || !auto_small_term?(goal.concl, [256])
      return nil
    begin
      definitions = auto_relation_definitions(goal.all_terms + (hints.map -> (hint) hint.concl))
      facts = []
      if rewrite_hints
        rules = []
        protected = []
        nodes = [4096]
        hints.each -> (hint)
          if auto_small_term?(hint.concl, [512])
            auto_relation_parts(hint, [8]).each -> (part)
              if rules.size >= 32
                fail("arithmetic rewrites: rule limit")
              rule = make_rule(@d, part, "arithmetic hint")
              rules.push(rule)
              auto_relation_heads(rule.lhs, protected, nodes)
        if rules.size == 0
          return nil
        # Keep the supplied formula's head intact until its rewrite can apply.
        definitions = rules + (definitions.select -> (rule) !protected.include?(rule.head_name))
        facts = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
      if definitions.size == 0
        return nil
      conversion = auto_relation_normalize(goal.concl, definitions, facts)
      conclusion = dest_binop(conversion.concl, "=")[1]
      if !auto_small_term?(conclusion, [1024])
        return nil
      changed = !tm_eq(conclusion, goal.concl)
      nodes = [4096]
      hyps = goal.hyps + []
      converted = []
      goal.hyps.each -> (h)
        step = auto_relation_normalize(h[1], definitions, facts)
        term = dest_binop(step.concl, "=")[1]
        if !auto_small_term?(term, nodes)
          fail("defined arithmetic: hypothesis limit")
        if !tm_eq(term, h[1])
          name = "defined_fact" + converted.size.to_s
          while hyps.any?(-> (old) old[0] == name)
            name += "_"
          hyps.push([name, term])
          converted.push(@k.eq_mp(step, @k.assume(h[1])))
          changed = true
      normalized_hints = hints.map -> (hint)
        step = auto_relation_normalize(hint.concl, definitions, facts)
        proof = @k.eq_mp(step, hint)
        if !auto_small_term?(proof.concl, nodes)
          fail("defined arithmetic: hint limit")
        if !tm_eq(proof.concl, hint.concl)
          changed = true
        proof
      if !changed
        return nil
      # A formula may simplify its own statement to True. Retain the supplied
      # facts as well: another arithmetic step can still need that statement.
      if rewrite_hints
        normalized_hints = hints + normalized_hints
      budget[0] -= 1
      worker = Prover.new(@session)
      worker.registered_search = @registered_search
      ref = GoalRef.new(Goal.new(goal.fixes, hyps, conclusion), nil, 0)
      worker.goals = [ref]
      worker.tac_auto(ref, 3, normalized_hints, budget, [goal.concl])
      if ref.thm == nil || worker.goals.size != 0
        return nil
      proof = @k.eq_mp(@k.sym(conversion), worker.fit(ref, ref.thm))
      converted.each -> (fact) proof = @d.prove_hyp(fact, proof)
      proof
    rescue e
      nil

