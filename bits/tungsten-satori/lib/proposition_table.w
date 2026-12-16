# Bounded propositional search. Each bit represents one valuation of six
# atoms, with the low bit for all false. Arbitrary propositions can serve
# as atoms in a proof. Only free Prop variables can supply a countermodel.
PROP_FALSE_COLUMNS = [0x5555555555555555, 0x3333333333333333, 0x0f0f0f0f0f0f0f0f,
                      0x00ff00ff00ff00ff, 0x0000ffff0000ffff, 0x00000000ffffffff]

-> prop_connective?(t)
  if t.tag != :app
    return false
  op = binop_opcode(t)
  t.a.op == OP_NOT || op == OP_AND || op == OP_OR || op == OP_IMP || (op == OP_EQ && type_of(t.a.b) == TY_BOOL_SINGLETON)

-> use_prop_table?(goal, hints)
  t = goal.concl
  if t.tag == :var || prop_connective?(t)
    return true
  if t.tag == :const || (t.tag == :app && spine_head(t).tag == :var)
    return goal.hyps.any?(-> (h) prop_connective?(h[1])) || hints.any?(-> (th) prop_connective?(th.concl))
  false

+ PropFormula
  ro :term, :bits, :op, :left, :right

  -> new(@term, @bits, @op, @left = nil, @right = nil)

  -> mixed?(rows)
    active = @bits & rows
    active != 0 && active != rows

  # Descend only into a child which still varies in this branch.
  -> split_atom(rows)
    if @left == nil
      return self
    @left.mixed?(rows) ? @left.split_atom(rows) : @right.split_atom(rows)

+ PropositionTable
  ro :assignment

  -> new(@d)
    @k = @d.k
    @atoms = []
    @assignment = nil
    @nodes = 96

  -> build(t)
    @nodes -= 1
    if @nodes < 0
      return nil
    if t.op == OP_TRUE || t.op == OP_FALSE
      return PropFormula.new(t, t.op == OP_TRUE ? -1 : 0, t.op)
    if t.tag == :app && t.a.op == OP_NOT
      a = build(t.b)
      return a == nil ? nil : PropFormula.new(t, -1 - a.bits, OP_NOT, a)
    if prop_connective?(t)
      op = binop_opcode(t)
      a = build(t.a.b)
      if a == nil
        return nil
      b = build(t.b)
      if b == nil
        return nil
      case op
      when OP_AND
        bits = a.bits & b.bits
      when OP_OR
        bits = a.bits | b.bits
      when OP_IMP
        bits = (-1 - a.bits) | b.bits
      else
        bits = (a.bits & b.bits) | (-1 - (a.bits | b.bits))
      return PropFormula.new(t, bits, op, a, b)
    @atoms.each -> (a)
      if tm_eq(a.term, t)
        return a
    if @atoms.size >= PROP_FALSE_COLUMNS.size
      return nil
    atom = PropFormula.new(t, -1 - PROP_FALSE_COLUMNS[@atoms.size], OP_NONE)
    @atoms.push(atom)
    atom

  -> prove(goal, hints)
    if goal.hyps.size + hints.size > 16
      return nil
    root = build(goal.concl)
    if root == nil
      return nil
    # Test the goal alone first. Add premises only when they exclude
    # a remaining counterexample, preferring local facts to extra lemmas.
    used = []
    remaining = -1 - root.bits
    if remaining != 0
      facts = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
      facts.each -> (th)
        a = build(th.concl)
        if a == nil
          return nil
        reduced = remaining & a.bits
        if reduced != remaining
          used.push([a, th])
          remaining = reduced
          if remaining == 0
            break
    if remaining != 0
      if @atoms.all?(-> (a) a.term.tag == :var) && goal.fixes.all?(-> (entry) entry[1].ty == TY_BOOL_SINGLETON)
        @assignment = {}
        goal.fixes.each -> (entry) @assignment[entry[1].vkey] = @k.false_tm
        @atoms.each -> (a)
          no = remaining & (-1 - a.bits)
          @assignment[a.term.vkey] = no != 0 ? @k.false_tm : @k.truth_tm
          remaining = no != 0 ? no : (remaining & a.bits)
      return nil
    # Drop facts superseded by later ones. Discharge the corresponding
    # implications only with the actual supplied proofs, preserving tags.
    selected = []
    used.each_with_index -> (pair, i)
      needed = -1 - root.bits
      j = i + 1
      while j < used.size
        needed = needed & used[j][0].bits
        j += 1
      if needed != 0
        a = pair[0]
        root = PropFormula.new(@k.bin("⇒", a.term, root.term), (-1 - a.bits) | root.bits, OP_IMP, a, root)
        selected.push(pair[1])
    proof = replay(root, -1)
    while !selected.empty?()
      proof = @k.mp(proof, selected.pop)
    proof

  # The rows here describe a cube fixed by excluded-middle splits. The
  # formula has one value throughout it. Construct a proof of the formula
  # or its negation, stopping at a decisive child whenever possible.
  -> replay(node, rows)
    t = node.term
    yes = (node.bits & rows) != 0
    a = node.left
    b = node.right
    case node.op
    when OP_TRUE
      return @k.truth
    when OP_FALSE
      return @k.not_intro(t, @k.assume(t))
    when OP_NONE
      return @k.assume(yes ? t : @k.neg_tm(t))
    when OP_NOT
      child = replay(a, rows)
      return yes ? child : @k.not_intro(t, @k.not_elim(@k.assume(t), child))
    when OP_AND
      if yes
        return @k.conj(replay(a, rows), replay(b, rows))
      if (a.bits & rows) == 0
        return @k.not_intro(t, @k.not_elim(replay(a, rows), @k.conj1(@k.assume(t))))
      if (b.bits & rows) == 0
        return @k.not_intro(t, @k.not_elim(replay(b, rows), @k.conj2(@k.assume(t))))
    when OP_OR
      if !yes
        left = @k.not_elim(replay(a, rows), @k.assume(a.term))
        right = @k.not_elim(replay(b, rows), @k.assume(b.term))
        return @k.not_intro(t, @k.disj_cases(@k.assume(t), left, right))
      if (a.bits & rows) == rows
        return @k.disj1(replay(a, rows), b.term)
      if (b.bits & rows) == rows
        return @k.disj2(a.term, replay(b, rows))
    when OP_IMP
      if !yes
        absurd = @k.not_elim(replay(b, rows), @k.mp(@k.assume(t), replay(a, rows)))
        return @k.not_intro(t, absurd)
      if (b.bits & rows) == rows
        return @k.disch(a.term, replay(b, rows))
      if (a.bits & rows) == 0
        absurd = @k.not_elim(replay(a, rows), @k.assume(a.term))
        return @k.disch(a.term, @k.false_elim(absurd, b.term))
    when OP_EQ
      if !a.mixed?(rows)
        l = replay(a, rows)
        r = replay(b, rows)
        if yes
          if (a.bits & rows) == rows
            return @k.deduct_antisym(l, r)
          return @k.trans(@d.eqf_intro(l), @k.sym(@d.eqf_intro(r)))
        if (a.bits & rows) == rows
          return @k.not_intro(t, @k.not_elim(r, @k.eq_mp(@k.assume(t), l)))
        return @k.not_intro(t, @k.not_elim(l, @k.eq_mp(@k.sym(@k.assume(t)), r)))
    atom = a.split_atom(rows)
    positive = replay(node, rows & atom.bits)
    negative = replay(node, rows & (-1 - atom.bits))
    @k.disj_cases(@k.excluded_middle(atom.term), positive, negative)
