# Bounded DPLL for clauses that do not fit in the binary implication
# graph. The search operates on signed atom IDs. Only a conflict needs
# a proof, reconstructed from the original theorems and the trail.
+ PropositionClauses
  ro :assignment

  -> new(@prover, @graph)
    @k = @prover.k
    @assignment = nil
    @splits = 256
    @work = 131072

  -> refute(clauses, fixes)
    @clauses = clauses
    @fixes = fixes
    n = clauses.size
    @start = i64[n + 1]
    @lits = i64[2048]
    @seen = i64[512]
    @used = 0
    i = 1
    while i < n
      @start[i] = @used
      @tautology = false
      if !flatten(clauses[i].concl, false, i)
        return nil
      if @tautology
        @used = @start[i]
      i += 1
    @start[n] = @used

    # Positive reasons name a clause, -1 marks a decision and zero
    # means unassigned. Only one polarity of an atom can be on the trail.
    count = @graph.atoms.size
    @rank = i64[count]
    i = 0
    while i < @used
      @rank[@lits[i] >> 1] += 1
      i += 1
    @reason = i64[2 * count]
    @trail = i64[count]
    @size = 0
    @head = i64[2 * count]
    @next = i64[2 * n]
    i = 1
    while i < n
      pos = @start[i]
      if @start[i + 1] - pos > 1
        watch(2 * i, @lits[pos])
        watch(2 * i + 1, @lits[pos + 1])
      i += 1
    # The graph collected local facts last. Visit them first when
    # seeding the trail so a duplicate hint adds no axiom dependency.
    while i > 1
      i -= 1
      pos = @start[i]
      if @start[i + 1] - pos == 1
        u = @lits[pos]
        if @reason[u ^ 1] != 0
          return explain(i, 0)
        if @reason[u] == 0
          push(u, i)
    search(0)

  # Flatten disjunctions, implications and denied conjunctions without
  # distributing over conjunctions. Keep the original proof for replay.
  -> flatten(t, denied, id)
    while t.tag == :app && t.a.op == OP_NOT
      denied = !denied
      t = t.b
    op = binop_opcode(t)
    if (denied && op == OP_AND) || (!denied && (op == OP_OR || op == OP_IMP))
      return flatten(t.a.b, op != OP_OR, id) && flatten(t.b, denied, id)
    v = @graph.literal(t)
    if v == nil
      return false
    u = denied ? v ^ 1 : v
    if @seen[u ^ 1] == id
      @tautology = true
    elsif @seen[u] != id
      if @used >= @lits.size
        return false
      @seen[u] = id
      @lits[@used] = u
      @used += 1
    true

  -> push(u, reason)
    @trail[@size] = u
    @size += 1
    @reason[u] = reason

  # A clause watches its first two literals. When one becomes false,
  # swap in a non-false literal or force the other watch. Backtracking
  # only unassigns literals, so moved watches need no undo log.
  -> watch(edge, u)
    @next[edge] = @head[u]
    @head[u] = edge

  -> propagate(front)
    while front < @size
      lost = @trail[front] ^ 1
      front += 1
      prev = 0
      edge = @head[lost]
      while edge != 0
        after = @next[edge]
        id = edge >> 1
        pos = @start[id]
        arm = edge & 1
        other = @lits[pos + (1 - arm)]
        if @reason[other] == 0
          end_pos = @start[id + 1]
          @work -= end_pos - pos
          if @work < 0
            return -1
          j = pos + 2
          while j < end_pos && @reason[@lits[j] ^ 1] != 0
            j += 1
          if j < end_pos
            if prev == 0
              @head[lost] = after
            else
              @next[prev] = after
            watch(edge, @lits[j])
            @lits[pos + arm] = @lits[j]
            @lits[j] = lost
            edge = after
            next
          if @reason[other ^ 1] != 0
            return id
          push(other, id)
        prev = edge
        edge = after
    0

  # For Horn clauses the least model is already available at the unit
  # fixed point. Otherwise prefer frequent atoms. Break ties in favour
  # of the shortest clause that still needs a positive choice.
  -> choose
    best = -1
    width = @used + 2
    all_false = true
    i = 1
    while i < @clauses.size
      j = @start[i]
      stop = @start[i + 1]
      i += 1
      open = 0
      candidate = -1
      negative = false
      while j < stop
        u = @lits[j]
        if @reason[u] != 0
          break
        if @reason[u ^ 1] == 0
          open += 1
          negative = negative || (u & 1) != 0
          v = u >> 1
          if candidate < 0 || @rank[v] > @rank[candidate]
            candidate = v
        j += 1
      if j == stop && open > 0
        if !negative
          all_false = false
        cost = negative ? @used + 1 : open
        if best < 0 || @rank[candidate] > @rank[best] || (@rank[candidate] == @rank[best] && cost < width)
          best = candidate
          width = cost
    all_false ? -1 : best

  -> branch(u)
    base = @size
    push(u, -1)
    proof = search(base)
    while @size > base
      @size -= 1
      @reason[@trail[@size]] = 0
    proof

  -> search(base)
    conflict = propagate(base)
    if conflict < 0
      return nil
    if conflict > 0
      return explain(conflict, base)
    @work -= @used
    if @work < 0
      return nil
    v = choose()
    if v < 0
      if @fixes.all?(-> (entry) entry[1].ty == TY_BOOL_SINGLETON)
        @assignment = {}
        @fixes.each -> (entry) @assignment[entry[1].vkey] = @k.false_tm
        @graph.atoms.each_with_index -> (atom, i)
          if atom.tag == :var && @reason[2 * i] != 0
            @assignment[atom.vkey] = @k.truth_tm
      return nil
    if @splits == 0
      return nil
    @splits -= 1
    p = @graph.atoms[v]
    left = branch(2 * v)
    if left == nil
      return nil
    proof = left
    if hyps_has?(left.hyps, p)
      right = branch(2 * v + 1)
      if right == nil
        return nil
      proof = hyps_has?(right.hyps, @k.neg_tm(p)) ? @k.disj_cases(@k.excluded_middle(p), left, right) : right
    discharge(proof, base)

  # Replay the conflicting clause, then replace only the forced literals
  # used by that contradiction. A decision is discharged by the caller.
  -> explain(id, base)
    discharge(replay(@clauses[id], nil), base)

  -> discharge(proof, base)
    i = @size
    while i > base
      i -= 1
      u = @trail[i]
      id = @reason[u]
      if id > 0
        atom = @graph.atoms[u >> 1]
        lit = (u & 1) == 0 ? atom : @k.neg_tm(atom)
        if hyps_has?(proof.hyps, lit)
          reason = replay(@clauses[id], lit)
          proof = @k.mp(@k.disch(lit, proof), reason)
    proof

  # Prove the one forced literal (or False in a conflict). Each other
  # arm contradicts an earlier assignment. Keep the growing contradiction
  # out of these case splits and discharge the pivot just once above.
  -> replay(th, pivot)
    th = @graph.normalize(th)
    t = th.concl
    neg = t.tag == :app && t.a.op == OP_NOT
    if neg && binop_opcode(t.b) == OP_AND
      th = @prover.d.proposition_rules.expand(th, t.b, OP_AND, true)
    elsif binop_opcode(t) == OP_IMP
      th = @prover.d.proposition_rules.expand(th, t, OP_IMP, false)
    elsif binop_opcode(t) != OP_OR
      if pivot != nil && tm_eq(t, pivot)
        return th
      absurd = neg ? @k.not_elim(th, @k.assume(t.b)) : @k.not_elim(@k.assume(@k.neg_tm(t)), th)
      return pivot == nil ? absurd : @k.false_elim(absurd, pivot)
    a = replay(@k.assume(th.concl.a.b), pivot)
    b = replay(@k.assume(th.concl.b), pivot)
    @k.disj_cases(th, a, b)
