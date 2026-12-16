# A binary clause a ∨ b gives two implications, ¬a → b and ¬b → a.
# In a large sequent, finding two paths between opposite literals avoids
# splitting on unrelated choices or repeatedly scanning the whole sequent.
-> prop_implication_candidate?(goal, hints)
  n = goal.hyps.size + hints.size
  if n >= 6
    return true
  t = goal.concl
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

  -> prove(goal, hints)
    if goal.hyps.size + hints.size > 256
      return nil
    nodes = [4096]
    if !@prover.auto_small_term?(goal.concl, nodes)
      return nil
    pending = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    if !premises_fit?(pending, nodes[0])
      return nil
    pending.push(@k.assume(@k.neg_tm(goal.concl)))
    pending.push(@k.truth)
    pending.push(@k.not_intro(@k.false_tm, @k.assume(@k.false_tm)))
    @atoms = []
    @ids = {}
    @clauses = [nil]
    while !pending.empty?()
      th = prop_reduce(@prover, pending.pop, pending)
      if th == nil
        next
      if @clauses.size > 512
        return nil
      @clauses.push(th)
    # Two entries per clause. IDs 0 and 1 are reserved for the sentinel.
    @first = i64[512]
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
    if i >= 256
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

  -> advance(e, fact)
    clause = @clauses[e >> 1]
    t = clause.concl
    keep_left = (e & 1) == 0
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
        fact = advance(@stack[hi], fact)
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
