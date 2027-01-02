# A local implication can hide a parameter in its premises. Infer terms
# for these parameters by joining *possible* premise instances, including
# compositions never mentioned in the statement. This is an index of
# proposals only. No proposition from the index is added to a proof goal.
+ BridgeRule
  ro :name, :vars, :keys, :guards, :sides

  -> new(@name, @vars, @guards, result)
    @keys = {}
    @vars.each -> (v) @keys[v.vkey] = true
    @sides = binop_opcode(result) == OP_AND ? [result.a.b, result.b] : [result]

  -> application(m, i, explicit)
    if !explicit && @sides.size == 1
      return "apply " + @name
    call = @name
    @vars.each -> (v) call += " (" + tm_show(m.tm[v.vkey]) + ")"
    if @sides.size > 1
      call = "(" + call + ")." + (i+1).to_s
    "apply " + call

+ DiscoveryBridges
  -> new(@goal, @probe, @objects)
    @rules = []
    @index = {}
    @count = 0
    @expanded = false
    @goal.hyps.each -> (h) add_rule(h[0], h[1], 3)

  -> add_rule(name, body, limit)
    vars = []
    while vars.size < limit
      binder = dest_unop_op(body, OP_ALL)
      if binder == nil || binder.tag != :lam
        break
      opened = dest_lam_fresh(binder, @goal.all_terms + vars)
      vars.push(opened[0])
      body = opened[1]
    if vars.empty?()
      remember(body)
    guards = []
    while binop_opcode(body) == OP_IMP && guards.size < 8
      guards.push(body.a.b)
      body = body.b
    if !guards.empty?() && @rules.size < 32 && dest_unop_op(body, OP_ALL) == nil && binop_opcode(body) != OP_IMP
      rule = BridgeRule.new(name, vars, guards, body)
      @rules.push(rule)
      return rule
    nil

  # Work backwards from a named predicate, including checked library
  # rules whose parameters occur only in hypotheses. Use a private
  # index so a proposal cannot leak across goals or local binders.
  -> discharge(session, names)
    pending = [[@goal.concl, names]]
    seen = {}
    cursor = 0
    while cursor < pending.size && cursor < 8 && @rules.size < 32
      target, choices = pending[cursor]
      cursor += 1
      head = spine_head(target)
      if head.tag != :const || head.op != OP_NONE || seen.has_key?(head.name)
        next
      seen[head.name] = true
      if choices == nil
        choices = session.selected_premises(@goal.with_concl(target), false, 12, true)
      choices.each -> (name)
        th = session.theorems[name]
        if th == nil || auto_registration_error(th.tags) != nil || !tm_eq(spine_head(premise_conclusion(th.concl)), head)
          next
        rule = add_rule(name, th.concl, 8)
        if rule == nil
          next
        # Only harvest constructors for premises that could bind a
        # missing variable. Ordinary premises become search children.
        rule.guards.each -> (guard)
          if pending.size < 32 && rule.vars.any?(-> (v) !tm_free_in?(v, rule.sides[0]) && tm_free_in?(v, guard))
            pending.push([guard, nil])
    routes(@goal.concl)

  -> remember(term)
    if @count >= 64 || !@probe.auto_small_term?(term, [256])
      return
    key = spine_head(term).h
    bucket = @index[key]
    if bucket == nil
      bucket = []
      @index[key] = bucket
    if !bucket.any?(-> (t) tm_eq(t, term))
      bucket.push(term)
      @count += 1

  # A guard can itself be an inverse problem. Seed the index with a
  # fitted constructor's observable and leave its equality to replay.
  -> seed()
    attempts = 0
    @rules.each -> (rule)
      if rule.vars.size != 1
        next
      x = rule.vars[0]
      best = []
      rule.guards.each -> (premise)
        if attempts >= 4
          break
        if binop_opcode(premise) != OP_EQ || !tm_free_in?(x, premise)
          next
        attempts += 1
        begin
          proposals = []
          @objects.propose(@goal, mk_lam(x, premise)).each -> (step)
            arg = @probe.elab_term(@goal, lex_source(step[4...step.size])[0].toks, x.ty)
            proposals.push(tm_subst(premise, {x.vkey => arg}))
          # Prefer the most selective observable. Otherwise a weak
          # invariant can spend the whole frontier on sign variants.
          if !proposals.empty?() && (best.empty?() || proposals.size < best.size)
            best = proposals
        rescue unsupported
          next
      best.each -> (term) remember(term)

  # Share bindings across guards, so a binary relation can connect
  # two independent chains. Once all arguments are known every remaining
  # guard is an ordinary DETOUR child, even if absent from the index.
  -> join_guards(rule, m, start, matches)
    if @fuel <= 0 || matches.size >= 16
      return
    if m.tm.size == rule.vars.size
      matches.push(m)
      return
    i = start
    while i < rule.guards.size
      guard = rule.guards[i]
      i += 1
      if !rule.vars.any?(-> (v) m.tm[v.vkey] == nil && tm_free_in?(v, guard))
        next
      bucket = @index[spine_head(guard).h]
      if bucket == nil
        next
      bucket.each -> (fact)
        if @fuel <= 0 || matches.size >= 16
          return
        @fuel -= 1
        trial = m.clone
        if trial.m(guard, fact, 0, true)
          join_guards(rule, trial, i, matches)

  -> expand()
    if @expanded
      return
    @expanded = true
    seed()
    @fuel = 4096
    rounds = 6
    while rounds > 0 && @count < 64 && @fuel > 0
      rounds -= 1
      before = @count
      pending = []
      @rules.each -> (rule)
        matches = []
        join_guards(rule, Matcher.new(rule.keys, {}), 0, matches)
        matches.each -> (m)
          rule.sides.each -> (side)
            pending.push(tm_subst(side, m.tm))
      pending.each -> (term) remember(term)
      if @count == before
        return

  -> witnesses(ex)
    opened = dest_lam_fresh(ex, @goal.all_terms)
    x = opened[0]
    body = opened[1]
    if binop_opcode(body) == OP_AND
      body = body.a.b
    if !x.ty.fun?()
      return outputs(body, x, [])

    # Open a proposed map pointwise in a private index. Its guards
    # become inputs to term generation only within this abstraction.
    args = []
    scope = @goal
    while args.size < 3
      binder = dest_unop_op(body, OP_ALL)
      if binder == nil || binder.tag != :lam
        break
      opened = dest_lam_fresh(binder, scope.all_terms + [x])
      arg = opened[0]
      args.push(arg)
      scope = scope.add_fix(arg.name, arg)
      body = opened[1]
    if args.empty?()
      return []
    while binop_opcode(body) == OP_IMP
      if tm_free_in?(x, body.a.b)
        return []
      scope = scope.add_hyp(@probe.fresh_hyp_name(scope), body.a.b)
      body = body.b
    if body.tag != :app || spine_head(body).tag != :var || tm_free_in?(x, body.a)
      return []
    call = strip_app(body.b)
    if !tm_eq(call[0], x) || call[1].size != args.size
      return []
    args.each_with_index -> (arg, i)
      if !tm_eq(arg, call[1][i])
        return []
    value = mk_var(fresh_name("§out", scope.all_terms), type_of(body.b))
    index = DiscoveryBridges.new(scope, @probe, @objects)
    index.outputs(mk_app(body.a, value), value, args)

  -> outputs(body, x, args)
    head = spine_head(body)
    if head.tag != :var || !tm_free_in?(x, body)
      return []
    expand()
    steps = []
    bucket = @index[head.h]
    if bucket != nil
      bucket.each -> (fact)
        m = Matcher.new({x.vkey => true}, {})
        if m.m(body, fact, 0, true) && m.tm[x.vkey] != nil
          steps.push("use " + tm_show(mk_lams(args, m.tm[x.vkey])))
          if steps.size >= 8
            break
    steps.uniq

  # When the goal already fixes all arguments, backward application
  # needs no expansion. Otherwise use the matched conclusion to anchor
  # the join and print the missing arguments explicitly.
  -> routes(c)
    steps = []
    @rules.each -> (rule)
      rule.sides.each_with_index -> (side, i)
        m = Matcher.new(rule.keys, {})
        if !m.m(side, c, 0, true)
          next
        if m.tm.size == rule.vars.size
          steps.push(rule.application(m, i, false))
          next
        expand()
        matches = []
        @fuel = 256
        join_guards(rule, m, 0, matches)
        matches.each -> (match)
          steps.push(rule.application(match, i, true))
    steps.uniq[0...16]
