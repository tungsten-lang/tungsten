PROP_GRAPH_ATOMS = 256
PROP_GRAPH_FACTS = 256

# A binary clause a ∨ b gives two implications, ¬a → b and ¬b → a.
# In a large sequent, finding two paths between opposite literals avoids
# splitting on unrelated choices or repeatedly scanning the whole sequent.
-> prop_implication_candidate?(goal, hints)
  n = goal.hyps.size + hints.size
  if n >= 6
    return true
  t = goal.concl
  if prop_iff?(prop_parity_operand(t))
    return true
  if t.tag == :app && t.a.op == OP_NOT && binop_opcode(t.b) == OP_AND
    return true
  # Against even one premise, denying a disjunction can rule out
  # many alternatives. Keep the tableau for standalone disjunctions.
  op = binop_opcode(t)
  op == OP_IMP || (op == OP_OR && n > 0) || goal.hyps.any?(-> (h) binop_opcode(h[1]) == OP_AND) ||
    hints.any?(-> (th) binop_opcode(th.concl) == OP_AND)

+ PropositionImplications
  ro :assignment, :atoms

  -> new(@prover)
    @k = @prover.k
    @assignment = nil

  -> reset_atoms
    @atoms = []
    @ids = {}

  -> prove(goal, hints)
    if goal.hyps.size + hints.size > PROP_GRAPH_FACTS
      return nil
    nodes = [4096]
    if !@prover.auto_small_term?(goal.concl, nodes)
      return nil
    pending = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    if !premises_fit?(pending, nodes[0])
      return nil
    # Keep introduced facts local to these attempts. The general solver
    # needs the original goal and premises if matching fails.
    introduced = []
    t = goal.concl
    while binop_opcode(t) == OP_IMP
      introduced.push(@k.assume(t.a.b))
      t = t.b
    facts = introduced.empty?() ? pending : introduced + pending
    proof = circuit(t, facts, hints.size)
    if proof == nil && prop_iff?(prop_parity_operand(t))
      proof = equivalence(goal, facts, t)
      if proof == nil
        return nil
    elsif proof == nil
      op = binop_opcode(t)
      if op == OP_AND || op == OP_OR
        proof = PropositionReorder.new(@k).from_fact(facts, t)
      if proof == nil
        return solve(goal, pending)
    while !introduced.empty?()
      proof = @k.disch(introduced.pop.concl, proof)
    proof

  # Try equations before projecting them into clauses. The circuit uses
  # the graph's collision-checked atom IDs. Solve starts with a fresh index.
  -> circuit(target, facts, hint_count)
    if !facts.any?(-> (th) circuit_fact?(th.concl))
      return nil
    reset_atoms
    PropositionCircuit.new(@prover, self).prove(target, facts, hint_count)

  -> circuit_fact?(t)
    if binop_opcode(t) == OP_AND
      return circuit_fact?(t.a.b) || circuit_fact?(t.b)
    prop_iff?(prop_parity_operand(t))

  # Refuting a whole equivalence leaves two mutually exclusive cases
  # mixed together. In each direction the assumed side and the denied
  # side expose their own units before any clause search.
  -> equivalence(goal, facts, t)
    negations = 0
    while t.tag == :app && t.a.op == OP_NOT
      negations += 1
      t = t.b
    opposite = (negations & 1) != 0
    a = opposite ? @k.neg_tm(t.a.b) : t.a.b
    b = t.b
    proof = nil
    op = binop_opcode(a)
    if (op == OP_AND || op == OP_OR) && op == binop_opcode(b)
      proof = PropositionReorder.new(@k).prove(a, b)
    if proof == nil
      forward = solve(goal.with_concl(b), [@k.assume(a)] + facts)
      if forward == nil
        return nil
      backward = solve(goal.with_concl(a), [@k.assume(b)] + facts)
      if backward == nil
        return nil
      proof = @k.deduct_antisym(backward, forward)
    if opposite
      # (¬p ↔ q) is equivalent to (False ↔ (p ↔ q)).
      rule = @prover.d.proposition_rules.parity(:negate, b, t.a.b)
      proof = @prover.d.eqf_elim(@k.sym(@k.eq_mp(rule, proof)))
    while negations >= 2
      neg = @k.neg_tm(proof.concl)
      proof = @k.not_intro(neg, @k.not_elim(@k.assume(neg), proof))
      negations -= 2
    proof

  -> solve(goal, pending)
    pending.push(@k.assume(@k.neg_tm(goal.concl)))
    pending.push(@k.truth)
    pending.push(@k.not_intro(@k.false_tm, @k.assume(@k.false_tm)))
    reset_atoms
    @clauses = [nil]
    while !pending.empty?()
      th = prop_reduce(@prover, pending.pop, pending)
      if th == nil
        next
      if @clauses.size > 512
        return nil
      @clauses.push(th)
    # Two entries per clause. IDs 0 and 1 are reserved for the sentinel.
    @first = i64[2 * PROP_GRAPH_ATOMS]
    @next = i64[2 * @clauses.size]
    @dest = i64[2 * @clauses.size]
    i = 1
    while i < @clauses.size
      th = @clauses[i]
      t = th.concl
      if binop_opcode(t) == OP_OR
        a = literal(t.a.b)
        b = literal(t.b)
      else
        a = literal(t)
        b = a
      if a == nil || b == nil
        # The graph needs exactly two arms per edge pair. A longer
        # clause can still use the same atom IDs and premise proofs.
        search = PropositionClauses.new(@prover, self)
        absurd = search.refute(@clauses, goal.fixes)
        @assignment = search.assignment
        return absurd == nil ? nil : @prover.classical_by_contra(goal.concl, absurd)
      # Consecutive edge IDs encode the clause and which arm survives.
      edge = i * 2
      link(edge, b ^ 1, a)
      link(edge + 1, a ^ 1, b)
      i += 1
    components()
    i = 0
    while i < @atoms.size
      v = 2 * i
      if @component[v] == @component[v + 1]
        p = @atoms[i]
        yes = refute(v, @k.assume(p))
        absurd = yes
        if hyps_has?(yes.hyps, p)
          neg = @k.neg_tm(p)
          no = refute(v + 1, @k.assume(neg))
          absurd = hyps_has?(no.hyps, neg) ? @k.disj_cases(@k.excluded_middle(p), yes, no) : no
        return @prover.classical_by_contra(goal.concl, absurd)
      i += 1
    propose_assignment(goal)
    nil

  # Repeated subformulas now share a single expansion. Keep the cheap
  # tree count for small sequents. Only retry larger premise lists, and
  # cap the total input before comparing structurally equal subterms.
  -> premises_fit?(pending, remaining)
    nodes = [remaining]
    if pending.all?(-> (th) @prover.auto_small_term?(th.concl, nodes))
      return true
    raw = 16384
    pending.each -> (th)
      size = [4096]
      if !@prover.auto_small_term?(th.concl, size)
        return false
      raw -= 4096 - size[0]
      if raw < 0
        return false
    seen = {}
    nodes[0] = remaining
    pending.all?(-> (th) shared_term_fits?(th.concl, nodes, seen))

  -> shared_term_fits?(t, nodes, seen)
    if t.tag != :app
      return @prover.auto_small_term?(t, nodes)
    nodes[0] -= 1
    if nodes[0] < 0
      return false
    old = seen[t.h]
    if old != nil && tm_eq(old, t)
      return true
    seen[t.h] = t
    shared_term_fits?(t.a, nodes, seen) && shared_term_fits?(t.b, nodes, seen)

  -> propose_assignment(goal)
    if !goal.fixes.all?(-> (entry) entry[1].ty == TY_BOOL_SINGLETON)
      return
    @assignment = {}
    goal.fixes.each -> (entry) @assignment[entry[1].vkey] = @k.false_tm
    values = @stack
    i = 0
    while i < values.size
      values[i] = @component[i] > @component[i ^ 1] ? 1 : 0
      i += 1
    # Prefer False for irrelevant variables, like the tableau. Flipping
    # p can only break clauses containing p. Their other arms are exactly
    # the successors of ¬p, including the unit edge ¬p → p.
    @atoms.each_with_index -> (atom, j)
      if atom.tag != :var
        next
      v = 2 * j
      if values[v] != 0
        values[v] = 0
        values[v + 1] = 1
        e = @first[v + 1]
        while e != 0
          if values[@dest[e]] == 0
            values[v] = 1
            values[v + 1] = 0
            break
          e = @next[e]
      @assignment[atom.vkey] = values[v] == 0 ? @k.false_tm : @k.truth_tm

  # Literal 2i denotes atom i and 2i+1 its negation. Keep colliding terms
  # separate and let the caller handle compound arms.
  -> literal(t)
    sign = 0
    while t.tag == :app && t.a.op == OP_NOT
      sign = sign ^ 1
      t = t.b
    if prop_connective?(t)
      return nil
    intern(t, sign)

  # Longer clauses can also name a compound subformula. Reuse its
  # kernel term so no fresh proposition can escape into a proof.
  -> intern(t, sign)
    bucket = @ids[t.h]
    if bucket == nil
      bucket = []
      @ids[t.h] = bucket
    bucket.each -> (i)
      if tm_eq(@atoms[i], t)
        return 2 * i + sign
    i = @atoms.size
    if i >= PROP_GRAPH_ATOMS
      return nil
    bucket.push(i)
    @atoms.push(t)
    2 * i + sign

  -> link(e, from, to)
    @next[e] = @first[from]
    @first[from] = e
    @dest[e] = to

  # Iterative Kosaraju traversal. The reverse graph needs no storage:
  # every u → v comes with ¬v → ¬u. Number components from sources
  # to sinks, so the later of a complementary pair can be set true.
  -> components
    n = 2 * @atoms.size
    @stack = i64[n]
    @component = i64[n]
    @parent = i64[n]
    order = i64[n]
    done = 0
    i = 0
    while i < n
      if @component[i] == 0
        @stack[0] = i
        @component[i] = -1
        @parent[i] = @first[i]
        top = 1
        while top > 0
          u = @stack[top - 1]
          e = @parent[u]
          if e == 0
            order[done] = u
            done += 1
            top -= 1
          else
            @parent[u] = @next[e]
            v = @dest[e]
            if @component[v] == 0
              @component[v] = -1
              @parent[v] = @first[v]
              @stack[top] = v
              top += 1
      i += 1
    group = 0
    while done > 0
      done -= 1
      root = order[done]
      if @component[root] != -1
        next
      group += 1
      @component[root] = group
      @stack[0] = root
      top = 1
      while top > 0
        top -= 1
        e = @first[@stack[top] ^ 1]
        while e != 0
          v = @dest[e] ^ 1
          if @component[v] == -1
            @component[v] = group
            @stack[top] = v
            top += 1
          e = @next[e]

  # Cancel double negations in the proof as in the literal index.
  -> normalize(th)
    while th.concl.tag == :app && th.concl.a.op == OP_NOT
      t = th.concl.b
      if t.tag != :app || t.a.op != OP_NOT
        break
      th = @prover.classical_by_contra(t.b, @k.not_elim(th, @k.assume(t)))
    th

  # The graph and the circuit prover can both eliminate one side of a
  # disjunction using a proof of its opposite, including signed literals.
  -> eliminate_arm(clause, keep_left, fact)
    t = clause.concl
    deny = normalize(@k.assume(keep_left ? t.b : t.a.b))
    keep = @k.assume(keep_left ? t.a.b : t.b)
    if deny.concl.tag == :app && deny.concl.a.op == OP_NOT
      absurd = @k.not_elim(deny, fact)
    else
      absurd = @k.not_elim(fact, deny)
    other = @k.false_elim(absurd, keep.concl)
    result = keep_left ? @k.disj_cases(clause, keep, other) : @k.disj_cases(clause, other, keep)
    normalize(result)

  # Compose long paths in balanced pieces so every edge need not copy
  # the entire growing hypothesis set. The path is stored backwards.
  -> replay(fact, lo, hi)
    if hi - lo <= 4
      while hi > lo
        hi -= 1
        e = @stack[hi]
        fact = eliminate_arm(@clauses[e >> 1], (e & 1) == 0, fact)
      return fact
    mid = (hi + lo) >> 1
    left = replay(fact, mid, hi)
    right = replay(@k.assume(left.concl), lo, mid)
    @prover.d.prove_hyp(left, right)

  # Replay a shortest path to the opposite literal. The first traversal
  # left every cursor at zero, ready to hold BFS parent edges.
  -> refute(start, assumption)
    stop = start ^ 1
    @stack[0] = start
    @parent[start] = -1
    front = 0
    back = 1
    while @parent[stop] == 0
      e = @first[@stack[front]]
      front += 1
      while e != 0
        v = @dest[e]
        if @parent[v] == 0 && @component[v] == @component[start]
          @parent[v] = e
          @stack[back] = v
          back += 1
        e = @next[e]
    # Reuse the queue for the path. A unit fact already proves the
    # destination of its edge, independently of the earlier path.
    length = 0
    fact = assumption
    v = stop
    while v != start
      e = @parent[v]
      clause = @clauses[e >> 1]
      if binop_opcode(clause.concl) != OP_OR
        fact = clause
        break
      @stack[length] = e
      length += 1
      v = @dest[e ^ 1] ^ 1
    i = 0
    while i < @parent.size
      @parent[i] = 0
      i += 1
    fact = replay(fact, 0, length)
    (start & 1) == 0 ? @k.not_elim(fact, assumption) : @k.not_elim(assumption, fact)

# For a rearrangement, match the children of each conjunction or
# disjunction as a set. Labels guide proof construction only. Both
# directions use introduction and elimination on the original trees.
+ PropositionReorder
  -> new(@k)
    @terms = {}
    @paths = {}
    @next = 2

  -> prove(a, b)
    if label(a) != label(b)
      return nil
    @k.deduct_antisym(convert(@k.assume(b), a), convert(@k.assume(a), b))

  -> from_fact(facts, target)
    op = binop_opcode(target)
    facts.each -> (th)
      if binop_opcode(th.concl) == op && label(th.concl) == label(target)
        return convert(th, target)
    nil

  -> label(t)
    bucket = @terms[t.h]
    if bucket == nil
      bucket = []
      @terms[t.h] = bucket
    bucket.each -> (entry)
      if tm_eq(entry[0], t)
        return entry[1]
    op = binop_opcode(t)
    if op == OP_AND || op == OP_OR
      children = {}
      collect(t, op, children)
      # Intern the sorted distinct labels as a path. The roots 0 and 1
      # distinguish the two operators. Even before sharing, input bounds
      # leave room for each prefix and child label in 16 bits.
      id = op == OP_AND ? 0 : 1
      children.keys.sort.each -> (child)
        edge = (id << 16) | child
        id = @paths[edge]
        if id == nil
          id = @next
          @next += 1
          @paths[edge] = id
    else
      id = @next
      @next += 1
    bucket.push([t, id])
    id

  -> collect(t, op, children)
    if binop_opcode(t) == op
      collect(t.a.b, op, children)
      collect(t.b, op, children)
    else
      children[label(t)] = true

  -> convert(th, target)
    if tm_eq(th.concl, target)
      return th
    index = {}
    if binop_opcode(target) == OP_AND
      project(th, index)
      return assemble(target, index)
    inject(target, @k.assume(target), index)
    cases(th, index)

  # Project each available conjunct once, then rebuild the target.
  -> project(th, index)
    if binop_opcode(th.concl) == OP_AND
      project(@k.conj1(th), index)
      project(@k.conj2(th), index)
    else
      index[label(th.concl)] = th

  -> assemble(t, index)
    if binop_opcode(t) == OP_AND
      return @k.conj(assemble(t.a.b, index), assemble(t.b, index))
    convert(index[label(t)], t)

  # Share the proof of each path to the root. Each leaf gets one
  # implication from that alternative to the entire target disjunction.
  -> inject(t, th, index)
    rule = @k.disch(t, th)
    if binop_opcode(t) != OP_OR
      index[label(t)] = rule
      return
    a = t.a.b
    b = t.b
    inject(a, @k.mp(rule, @k.disj1(@k.assume(a), b)), index)
    inject(b, @k.mp(rule, @k.disj2(a, @k.assume(b))), index)

  -> cases(th, index)
    t = th.concl
    if binop_opcode(t) != OP_OR
      rule = index[label(t)]
      return @k.mp(rule, convert(th, rule.concl.a.b))
    a = cases(@k.assume(t.a.b), index)
    b = cases(@k.assume(t.b), index)
    @k.disj_cases(th, a, b)

# Evaluate Boolean equations without turning each one into clauses.
# A value proves t equal to a truth constant or a shared subterm.
# Keep the proofs local to this attempt, including any hint dependencies.
+ PropositionCircuit
  -> new(@prover, @graph)
    @k = @prover.k
    @d = @prover.d
    @definitions = Array.new(PROP_GRAPH_ATOMS)
    @inputs = Array.new(PROP_GRAPH_ATOMS)
    @pinned = nil
    @pin_count = 0
    @active = u8[PROP_GRAPH_ATOMS]
    @closed = {}
    @budget = 4096
    @has_equation = false
    @first_gate = nil
    @conditions = []

  -> prove(target, facts, hint_count)
    # Try local facts before introducing any tagged hints.
    i = 0
    while i < facts.size && @budget > 0
      record(facts[i])
      i += 1
      if @has_equation && (i == facts.size - hint_count || i == facts.size)
        # A hint may define an input left symbolic in the local attempt.
        proof = compare(target)
        if proof != nil
          return proof
    nil

  # Keep the fast one-gate comparison first. The direct and conditional
  # attempts use different representatives, so either may merit a retry.
  # A match needs at least two distinct parents and one child gate.
  -> compare(target)
    @regroup = false
    proof = direct(target)
    if proof != nil || @first_gate == nil
      return proof
    retry_direct = @table != nil && @forms.size >= 3
    if !@conditions.empty?()
      proof = propagate_inputs(target)
      if proof != nil
        return proof
    proof = by_outputs(target)
    if proof != nil || @budget <= 0
      return proof
    retry_outputs = @visible != nil && @table != nil && @forms.size >= 3
    @regroup = true
    if retry_direct
      proof = direct(target)
      if proof != nil
        return proof
    retry_outputs ? by_outputs(target) : nil

  -> direct(target)
    start_values(nil)
    proof = value(target)
    proof != nil && proof.concl.b.op == OP_TRUE ? @d.eqt_elim(proof) : nil

  -> start_values(visible)
    @visible = visible
    @known = @inputs.dup
    @gates = {}
    @table = nil

  -> record(th)
    @budget -= 1
    if @budget < 0
      return
    th = @graph.normalize(th)
    t = th.concl
    if binop_opcode(t) == OP_AND
      record(@k.conj1(th))
      record(@k.conj2(th))
      return
    denied = t.tag == :app && t.a.op == OP_NOT
    if denied
      t = t.b
    if prop_iff?(t)
      if denied
        # ¬(p ↔ q) gives ¬p ↔ q by the existing parity rule.
        rule = @d.proposition_rules.parity(:negate, t.b, t.a.b)
        th = @k.eq_mp(@k.sym(rule), @k.sym(@d.eqf_intro(th)))
      left = @graph.literal(th.concl.a.b)
      right = @graph.literal(th.concl.b)
      index_side(left, th, false)
      index_side(right, th, true)
      # A gate has exactly one literal side. Other equations express
      # conditions, including aliases between two named outputs.
      if (left == nil) == (right == nil)
        @conditions.push(th)
      else
        record_gate(left == nil ? right : left, th)
      return
    @conditions.push(th)
    if !prop_connective?(t)
      id = @graph.intern(t, 0)
      if id != nil && @inputs[id >> 1] == nil
        pin(id >> 1, th, denied)

  # Queue each newly proven value once, including in an alias cycle.
  -> pin(i, th, denied)
    if @pinned == nil
      @pinned = i64[PROP_GRAPH_ATOMS]
    @inputs[i] = denied ? @d.eqf_intro(th) : @d.eqt_intro(th)
    @pinned[@pin_count] = i
    @pin_count += 1

  -> index_side(id, th, reverse)
    if id == nil
      return
    @has_equation = true
    i = id >> 1
    if @definitions[i] == nil
      @definitions[i] = []
    @definitions[i].push(reverse ? @k.sym(th) : th)

  # Choosing one representative for a wire must not lose the constraint
  # that all its definitions agree. Keep the first gate only when another
  # appears. The atom ID ignores the sign, but each theorem retains it.
  -> record_gate(id, th)
    if @first_gate == nil
      @first_gate = Array.new(PROP_GRAPH_ATOMS)
    i = id >> 1
    first = @first_gate[i]
    if first == nil
      @first_gate[i] = th
      return
    if first != :shared
      @conditions.push(first)
      @first_gate[i] = :shared
    @conditions.push(th)

  # A true conjunction or a false disjunction or implication forces both
  # inputs. Follow these consequences through the named gates before
  # treating their bodies as opaque columns. Only proven constants go into
  # @inputs, so subsequent comparisons can reuse them with their proofs.
  -> propagate_inputs(target)
    pending = []
    waiting = {}
    # A premise can constrain a gate in just one direction. Give it the
    # same treatment as a proven gate body. Equations are already indexed.
    @conditions.each -> (th)
      atom = prop_parity_operand(th.concl)
      if prop_connective?(atom) && !prop_iff?(atom)
        pending.push(th)
    count = @pin_count
    # Hints can add definitions for a wire known in the local attempt.
    cursor = 0
    while @budget > 0 && (cursor < @pin_count || !pending.empty?())
      if pending.empty?()
        i = @pinned[cursor]
        cursor += 1
        push_inputs(i, pending)
        # Only the literal made false can force its other alternative.
        blocked = 2 * i + (@inputs[i].concl.b.op == OP_TRUE ? 1 : 0)
        clauses = waiting[blocked]
        if clauses != nil
          clauses.each -> (clause) pending.push(clause)
        next
      @budget -= 1
      th = @graph.normalize(pending.pop)
      t = th.concl
      if tm_eq(t, target)
        return th
      if t.op == OP_FALSE
        return @k.false_elim(th, target)
      denied = t.tag == :app && t.a.op == OP_NOT
      atom = denied ? t.b : t
      if atom.op == OP_TRUE
        if denied
          return @k.false_elim(@k.not_elim(th, @k.truth), target)
        next
      if atom.op == OP_FALSE
        next
      if prop_connective?(atom)
        clause = prop_reduce(@prover, th, pending)
        if clause != nil
          resolve_choice(clause, pending, waiting)
        next
      id = @graph.intern(atom, 0)
      if id == nil
        next
      i = id >> 1
      known = @inputs[i]
      if known != nil
        if denied && known.concl.b.op == OP_TRUE
          return @k.false_elim(@k.not_elim(th, @d.eqt_elim(known)), target)
        if !denied && known.concl.b.op == OP_FALSE
          return @k.false_elim(@k.eq_mp(known, th), target)
        next
      pin(i, th, denied)
    @pin_count > count && @budget > 0 ? direct(target) : nil

  # A gate can require a choice, e.g. a true P ∨ Q. Revisit the clause
  # only when a literal becomes false. Each wire enters the queue once,
  # and any awakened clause has at least one known side.
  -> resolve_choice(clause, pending, waiting)
    a = @graph.literal(clause.concl.a.b)
    if try_arm(a, clause, false, pending)
      return
    b = @graph.literal(clause.concl.b)
    if try_arm(b, clause, true, pending)
      return
    watch(a, clause, waiting)
    if a != b
      watch(b, clause, waiting)

  -> watch(id, clause, waiting)
    if id == nil
      return
    clauses = waiting[id]
    if clauses == nil
      waiting[id] = [clause]
    else
      clauses.push(clause)

  # A known true arm satisfies the clause. Only a false arm needs a
  # proof step, and only that step adds dependencies to the other arm.
  -> try_arm(id, clause, keep_left, pending)
    if id == nil
      return false
    i = id >> 1
    eq = @inputs[i]
    if eq == nil
      t = @graph.atoms[i]
      if t.op != OP_TRUE && t.op != OP_FALSE
        return false
      eq = @k.refl(t)
    value = eq.concl.b.op == OP_TRUE
    negated = (id & 1) != 0
    if value == negated
      fact = value ? @d.eqt_elim(eq) : @d.eqf_elim(eq)
      pending.push(@graph.eliminate_arm(clause, keep_left, fact))
    true

  # From output = constant and output = body obtain body = constant.
  # Match the sign of the defining side before composing the equations.
  -> push_inputs(i, pending)
    if @definitions[i] == nil
      return
    @definitions[i].each -> (th)
      @budget -= 1
      if @budget < 0
        break
      side = th.concl.a.b
      eq = @inputs[i]
      while side.tag == :app && side.a.op == OP_NOT
        @budget -= 1
        if @budget < 0
          return
        eq = finish(@d.ap_term(side.a, eq))
        side = side.b
      body = @k.trans(@k.sym(th), eq)
      pending.push(body.concl.b.op == OP_TRUE ? @d.eqt_elim(body) : @d.eqf_elim(body))

  # A fact about an output can hide the definition that connects it to
  # another output. Keep the input values, but use facts about defined
  # outputs as premises over their representatives.
  -> by_outputs(target)
    if @conditions.empty?() || @budget <= 0
      return nil
    start_values({})
    # An inferred intermediate value would hide its gate on just one
    # side of a symbolic comparison. Keep constants only at the leaves.
    i = 0
    while i < @pin_count
      wire = @pinned[i]
      if @definitions[wire] != nil
        @known[wire] = nil
      i += 1
    pending = []
    @conditions.each -> (th)
      atom = prop_parity_operand(th.concl)
      if !prop_connective?(atom)
        id = @graph.intern(atom, 0)
        if id == nil || @definitions[id >> 1] == nil
          next
      if pending.size >= PROP_GRAPH_FACTS
        return nil
      pending.push(th)
    if pending.empty?()
      return nil
    goal = outputs(target)
    if goal == nil
      return nil
    facts = []
    pending.each -> (th)
      eq = outputs(th.concl)
      if eq != nil
        facts.push(@k.eq_mp(eq, th))
    proof = check_conditions(goal.concl.b, facts)
    proof == nil ? nil : @k.eq_mp(@k.sym(goal), proof)

  # For a larger condition, keep the same abstraction as the table.
  # A solver on the original terms would expand the gates again. This
  # private graph works on columns and cannot report a counterexample.
  -> check_conditions(target, facts)
    if facts.size <= PROP_TABLE_FACTS
      table = PropositionTable.new(@d)
      proof = table.check_outputs(target, facts, @visible)
      if !table.overflow
        return proof
    graph = PropositionImplications.new(@prover)
    graph.reset_atoms
    pairs = []
    conclusion = project(target, graph, pairs)
    if conclusion == nil
      return nil
    premises = []
    facts.each -> (th)
      term = project(th.concl, graph, pairs)
      if term == nil
        return nil
      premises.push(term)
    goal = Goal.new([], [], conclusion)
    proof = graph.solve(goal, premises.map -> (t) @k.assume(t))
    if proof == nil
      return nil
    # Discharge the selected abstract assumptions before substitution.
    # Only their concrete proofs should contribute dependencies.
    used = []
    premises.each_with_index -> (term, i)
      if hyps_has?(proof.hyps, term)
        proof = @k.disch(term, proof)
        used.push(facts[i])
    if !proof.hyps.empty?()
      return nil
    proof = @k.inst(proof, pairs)
    while !used.empty?()
      proof = @k.mp(proof, used.pop)
    proof

  -> project(t, graph, pairs)
    @budget -= 1
    if @budget < 0
      return nil
    if t.op == OP_TRUE || t.op == OP_FALSE
      return t
    op = prop_opcode(t)
    if op == OP_NOT
      child = project(t.b, graph, pairs)
      return child == nil ? nil : @k.neg_tm(child)
    if op != OP_NONE && @visible[t.h]
      a = project(t.a.b, graph, pairs)
      if a == nil
        return nil
      b = project(t.b, graph, pairs)
      return b == nil ? nil : mk_app_raw(mk_app_raw(t.a.a, a), b)
    id = graph.intern(t, 0)
    if id == nil
      return nil
    i = id >> 1
    if i == pairs.size
      pairs.push([mk_var("p" + i.to_s, ty_bool), t])
    pairs[i][0]

  # Preserve the outer logical connectives. Only replace their leaves,
  # so shared gate bodies can each occupy one table column.
  -> outputs(t)
    op = prop_opcode(t)
    if op == OP_NONE
      return value(t)
    @budget -= 1
    if @budget < 0
      return nil
    if op == OP_NOT
      child = outputs(t.b)
      return child == nil ? nil : @d.ap_term(t.a, child)
    a = outputs(t.a.b)
    if a == nil
      return nil
    b = outputs(t.b)
    if b == nil
      return nil
    step = @k.mk_comb(@d.ap_term(t.a.a, a), b)
    @visible[step.concl.b.h] = true
    step

  -> value(t)
    @budget -= 1
    if @budget < 0
      return nil
    if t.op == OP_FALSE || t.op == OP_TRUE
      return @k.refl(t)
    op = prop_opcode(t)
    if op == OP_NONE
      id = @graph.intern(t, 0)
      return id == nil ? nil : resolve(id >> 1)
    known = @gates[t.h]
    if known != nil && tm_eq(known.concl.a.b, t)
      return known
    proof = reduce(t, op)
    if proof != nil
      @gates[t.h] = proof
    proof

  # Skip a cyclic path, but keep trying other definitions of the atom.
  -> resolve(i)
    if @known[i] != nil || @active[i] != 0
      return @known[i]
    if @definitions[i] == nil
      @known[i] = @k.refl(@graph.atoms[i])
      return @known[i]
    @active[i] = 1
    candidate = nil
    @definitions[i].each -> (th)
      if @budget <= 0
        break
      # In the output table an alias is a condition on the two wires.
      if @visible != nil && !prop_connective?(prop_parity_operand(th.concl.b))
        next
      rhs = value(th.concl.b)
      if rhs == nil
        next
      proof = @k.trans(th, rhs)
      side = th.concl.a.b
      while side.tag == :app && side.a.op == OP_NOT
        if proof.concl.b.op == OP_TRUE
          proof = @d.eqf_intro(@d.eqt_elim(proof))
        elsif proof.concl.b.op == OP_FALSE
          absurd = @k.eq_mp(proof, @k.assume(side))
          proof = @d.eqt_intro(@prover.classical_by_contra(side.b, absurd))
        else
          proof = @k.trans(@k.sym(double_neg(side)), negate(@d.ap_term(side.a, proof)))
        side = side.b
      if @definitions[i].size == 1 || proof.concl.b.op == OP_TRUE || proof.concl.b.op == OP_FALSE
        candidate = proof
        break
      if candidate == nil
        candidate = proof
    @active[i] = 0
    if candidate == nil && @visible != nil && @budget > 0
      candidate = @k.refl(@graph.atoms[i])
    @known[i] = candidate
    candidate

  -> double_neg(neg)
    p = neg.b
    nn = @k.neg_tm(neg)
    back = @k.not_intro(neg, @k.not_elim(@k.assume(neg), @k.assume(p)))
    @k.deduct_antisym(back, @graph.normalize(@k.assume(nn)))

  -> negate(step)
    t = step.concl.b.b
    if t.op == OP_TRUE || t.op == OP_FALSE
      return finish(step)
    if t.tag == :app && t.a.op == OP_NOT
      return @k.trans(step, double_neg(t))
    step

  # A decisive input suffices even if the other side is unknown.
  -> reduce(t, op)
    if op == OP_NOT
      child = value(t.b)
      return child == nil ? nil : negate(@d.ap_term(t.a, child))
    a = t.a.b
    b = t.b
    left = value(a)
    if left != nil && decisive(op, left.concl.b.op, true)
      step = @d.ap_thm(@d.ap_term(t.a.a, left), b)
      return @k.trans(step, @d.bool_lemmas.simp(t.a.a.name, left.concl.b, b))
    right = value(b)
    if right != nil && decisive(op, right.concl.b.op, false)
      step = @d.ap_term(t.a, right)
      return @k.trans(step, @d.bool_lemmas.simp(t.a.a.name, a, right.concl.b))
    if left == nil || right == nil
      return nil
    step = @k.mk_comb(@d.ap_term(t.a.a, left), right)
    x = left.concl.b
    y = right.concl.b
    if (x.op == OP_TRUE || x.op == OP_FALSE) && (y.op == OP_TRUE || y.op == OP_FALSE)
      return finish(step)
    if op == OP_EQ && tm_eq(x, y)
      return @k.trans(step, @d.eqt_intro(@k.refl(x)))
    if @table == nil
      @table = PropositionTable.new(@d)
      @forms = {}
    @table.share_gate(step, @forms, @regroup)

  -> decisive(op, v, left)
    (op == OP_AND && v == OP_FALSE) || (op == OP_OR && v == OP_TRUE) ||
      (op == OP_IMP && v == (left ? OP_FALSE : OP_TRUE))

  # Congruence has reduced the gate to a connective on truth constants.
  # Only these closed computations can share a rule without assumptions.
  -> finish(step)
    term = step.concl.b
    rule = @closed[term.h]
    if rule == nil || !tm_eq(rule.concl.a.b, term)
      rule = @k.compute(term)
      @closed[term.h] = rule
    @k.trans(step, rule)
