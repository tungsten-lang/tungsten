# Boolean equivalence forms a group with True as the identity. Map each
# atom to a column recording whether it is false. A fact asserts that its
# row has even parity, and negation flips the constant column.
PROP_PARITY_ONE = 1 << 32

-> prop_iff?(t)
  binop_opcode(t) == OP_EQ && type_of(t.a.b) == TY_BOOL_SINGLETON

-> prop_parity_operand(t)
  while t.tag == :app && t.a.op == OP_NOT
    t = t.b
  t

-> prop_parity_chain?(t)
  t = prop_parity_operand(t)
  prop_iff?(t) && (prop_iff?(prop_parity_operand(t.a.b)) || prop_iff?(prop_parity_operand(t.b)))

-> prop_parity_candidate?(goal, hints)
  t = goal.concl
  count = goal.hyps.size + hints.size
  if count > 32
    return false
  while binop_opcode(t) == OP_IMP
    count += 1
    if count > 32
      return false
    if prop_parity_chain?(t.a.b)
      return true
    t = t.b
  prop_parity_chain?(t) || goal.hyps.any?(-> (h) prop_parity_chain?(h[1])) ||
    hints.any?(-> (th) prop_parity_chain?(th.concl))

+ PropositionParity
  ro :assignment

  -> new(@d)
    @k = @d.k
    @atoms = []
    @nodes = 256
    @assignment = nil

  # Non-Boolean equations, predicates and other connectives are atoms.
  # Equal hashes alone never identify two propositions.
  -> encode(t)
    @nodes -= 1
    if @nodes < 0
      return nil
    if t.op == OP_TRUE
      return 0
    if t.op == OP_FALSE
      return PROP_PARITY_ONE
    if t.tag == :app && t.a.op == OP_NOT
      a = encode(t.b)
      return a == nil ? nil : a ^ PROP_PARITY_ONE
    if prop_iff?(t)
      a = encode(t.a.b)
      if a == nil
        return nil
      b = encode(t.b)
      return b == nil ? nil : a ^ b
    i = 0
    while i < @atoms.size
      if tm_eq(@atoms[i], t)
        return 1 << i
      i += 1
    if i == 32
      return nil
    @atoms.push(t)
    1 << i

  -> prove(goal, hints)
    count = goal.hyps.size + hints.size
    target = goal.concl
    introduced = []
    while binop_opcode(target) == OP_IMP
      count += 1
      if count > 32
        return nil
      introduced.push(target.a.b)
      target = target.b
    if count > 32
      return nil
    row = encode(target)
    if row == nil
      return nil
    if row == 0
      proof = replay(target, [])
    else
      local = (goal.hyps.map -> (h) h[1]) + introduced
      proof = eliminate(goal, target, row, local, hints)
      if proof == nil
        return nil
    while !introduced.empty?()
      proof = @k.disch(introduced.pop, proof)
    proof

  # Each pivot carries a mask of the original facts that produced it.
  # Reduce the target as we go so local facts take priority over hints.
  -> eliminate(goal, target, row, local, hints)
    basis = i64[32]
    origin = i64[32]
    sources = 0
    contradiction = false
    i = 0
    while i < local.size + hints.size
      x = encode(i < local.size ? local[i] : hints[i - local.size].concl)
      if x == nil
        return nil
      used = 1 << i
      i += 1
      while x != 0 && x != PROP_PARITY_ONE
        j = ctz(x)
        if basis[j] == 0
          basis[j] = x
          origin[j] = used
          break
        x = x ^ basis[j]
        used = used ^ origin[j]
      if x == PROP_PARITY_ONE
        sources = used
        contradiction = true
        break
      while row != 0 && row != PROP_PARITY_ONE
        j = ctz(row)
        if basis[j] == 0
          break
        row = row ^ basis[j]
        sources = sources ^ origin[j]
      if row == 0
        break
    if !contradiction && row != 0
      # The denied target either reduces to zero or has a free pivot.
      if row != PROP_PARITY_ONE
        basis[ctz(row)] = row ^ PROP_PARITY_ONE
      propose_assignment(goal, basis)
      return nil
    selected = []
    while sources != 0
      j = ctz(sources)
      selected.push(j < local.size ? @k.assume(local[j]) : hints[j - local.size])
      sources = sources & (sources - 1)
    if contradiction
      return @k.false_elim(replay(@k.false_tm, selected), target)
    replay(target, selected)

  -> replay(target, selected)
    # If the selected facts sum to the target, their equivalence with
    # the target reduces to True. Reapply the original proofs in reverse.
    selected.each -> (th) target = @k.eq_tm(th.concl, target)
    @rules = @d.proposition_rules
    # Inserting into the empty chain proves (target ↔ True) ↔ True.
    proof = @d.eqt_elim(@d.eqt_elim(insert(target, @k.truth_tm)))
    while !selected.empty?()
      proof = @k.eq_mp(proof, selected.pop)
    proof

  # Small tables already give deterministic witnesses. Larger assignments
  # are proposals only, rechecked against the original sequent by auto.
  -> propose_assignment(goal, basis)
    if @atoms.size <= 6 || !@atoms.all?(-> (t) t.tag == :var) || !goal.fixes.all?(-> (entry) entry[1].ty == TY_BOOL_SINGLETON)
      return
    @assignment = {}
    goal.fixes.each -> (entry) @assignment[entry[1].vkey] = @k.false_tm
    values = PROP_PARITY_ONE
    i = @atoms.size
    while i > 0
      i -= 1
      neg = (popcount(basis[i] & values) & 1) == 1
      if neg
        values = values | (1 << i)
      @assignment[@atoms[i].vkey] = neg ? @k.false_tm : @k.truth_tm

  # Prove (t ↔ tail) ↔ reduced. The tail is a right-associated chain
  # of distinct atoms ending in True. As in a conversion, nil means
  # the expression is unchanged and we can skip lifting reflexivity.
  -> insert(t, tail)
    if t.op == OP_TRUE
      return @rules.parity(:unit, tail)
    if prop_iff?(t)
      p = t.a.b
      q = t.b
      step = @rules.parity(:assoc, tail, p, q)
    elsif t.tag == :app && t.a.op == OP_NOT
      p = @k.false_tm
      q = t.b
      step = @rules.parity(:negate, tail, q)
    else
      return cancel(t, tail)
    right = insert(q, tail)
    if right != nil
      step = @k.trans(step, @d.ap_term(step.concl.b.a, right))
    left = insert(p, step.concl.b.b)
    left == nil ? step : @k.trans(step, left)

  -> cancel(t, tail)
    if tail.op == OP_TRUE
      return nil
    head = tail.a.b
    if tm_eq(t, head)
      return @rules.parity(:cancel, tail.b, t)
    rest = cancel(t, tail.b)
    if rest == nil
      return nil
    swap = @rules.parity(:exchange, tail.b, t, head)
    @k.trans(swap, @d.ap_term(tail.a, rest))
