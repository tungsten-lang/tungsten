# Bounded propositional search. Each bit represents one valuation of six
# atoms, with the low bit for all false. Arbitrary propositions can serve
# as atoms in a proof. Only free Prop variables can supply a countermodel.
PROP_FALSE_COLUMNS = [0x5555555555555555, 0x3333333333333333, 0x0f0f0f0f0f0f0f0f,
                      0x00ff00ff00ff00ff, 0x0000ffff0000ffff, 0x00000000ffffffff]
PROP_WITNESS_VARS = 128
PROP_WITNESS_FACTS = 128
PROP_TABLE_FACTS = 16

-> prop_opcode(t)
  if t.tag != :app
    return OP_NONE
  if t.a.op == OP_NOT
    return OP_NOT
  op = binop_opcode(t)
  if op == OP_AND || op == OP_OR || op == OP_IMP || (op == OP_EQ && type_of(t.a.b) == TY_BOOL_SINGLETON)
    return op
  OP_NONE

-> prop_connective?(t)
  prop_opcode(t) != OP_NONE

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
  ro :assignment, :overflow, :open_rows, :atoms

  -> new(@d)
    @k = @d.k
    @atoms = []
    @assignment = nil
    @overflow = false
    @open_rows = nil
    @nodes = 96
    @expand = nil

  -> build(t)
    @nodes -= 1
    if @nodes < 0
      @overflow = true
      return nil
    if t.op == OP_TRUE || t.op == OP_FALSE
      return PropFormula.new(t, t.op == OP_TRUE ? -1 : 0, t.op)
    op = prop_opcode(t)
    if op == OP_NOT
      a = build(t.b)
      return a == nil ? nil : PropFormula.new(t, -1 - a.bits, OP_NOT, a)
    if op != OP_NONE && (@expand == nil || @expand[t.h])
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
    i = 0
    while i < @atoms.size
      a = @atoms[i]
      if a.term == t || (a.term.h == t.h && tm_eq(a.term, t))
        return a
      i += 1
    if @atoms.size >= PROP_FALSE_COLUMNS.size
      @overflow = true
      return nil
    atom = PropFormula.new(t, -1 - PROP_FALSE_COLUMNS[@atoms.size], OP_NONE)
    @atoms.push(atom)
    atom

  -> prove(goal, hints)
    facts = goal.hyps.size + hints.size
    if facts > PROP_TABLE_FACTS
      # Only proof replay needs the small premise limit. The witness
      # search can work directly on the sequent within its own budget.
      @overflow = true
      if facts <= PROP_WITNESS_FACTS
        @assignment = PropositionWitness.new(@k).find(goal, hints)
      return nil
    proof = check(goal, hints)
    if !@overflow
      return proof

    # Try a second table over the outer connectives. In ¬(P ∨ Q) ↔
    # (¬Q ∧ ¬P), even very large P and Q now take just two columns.
    # An open row needs concrete values for the original variables.
    # Keep full search available unless a proof or checked witness wins.
    @open_rows = 0
    @expand = {}
    @nodes = 96
    mark(goal.concl, 3)
    goal.hyps.each -> (h) mark(h[1], 3)
    hints.each -> (th) mark(th.concl, 3)
    @atoms = []
    @nodes = 96
    proof = check(goal, hints)
    if proof != nil
      @overflow = false
    else
      @assignment = PropositionWitness.new(@k).find(goal, hints, @open_rows, @atoms)
    proof

  # Compare one gate at a time. Its two inputs may be arbitrary formulas.
  # Use a consistent column order even for swapped inputs, and identify
  # a truth table with its complement for lookup. The key only proposes
  # a rewrite. The ordinary table proof must establish the equation.
  -> share_gate(step, forms, regroup)
    @atoms.clear
    @nodes = 96
    @overflow = false
    t = step.concl.b
    a = prop_parity_operand(t.a.b)
    b = prop_parity_operand(t.b)
    @expand = {}
    if a.h > b.h
      build(b)
    @expand[t.h] = true
    gate = build(t)
    if gate == nil || @atoms.size > 2
      return nil
    previous = nil
    if gate.bits == 0 || gate.bits == -1
      rhs = gate.bits == 0 ? @k.false_tm : @k.truth_tm
    elsif @atoms.size == 1
      x = @atoms[0]
      rhs = gate.bits == x.bits ? x.term : @k.neg_tm(x.term)
    else
      mask = gate.bits < 0 ? -1 - gate.bits : gate.bits
      key = (@atoms[0].term.h * HASH_MOD + @atoms[1].term.h) ^ mask
      entry = forms[key]
      if entry == nil
        # Keep the original subterm as representative. Substituting its
        # inputs recursively here could expand a shared circuit exponentially.
        if regroup
          proof = regroup_gate(step)
          if proof != nil
            forms[key] = [@k.trans(@k.sym(proof), step), gate.bits]
            return proof
          @bodies[step.concl.a.b.h] = step
        forms[key] = [step, gate.bits]
        return @k.refl(step.concl.a.b)
      previous = entry[0]
      rhs = previous.concl.b
      if tm_eq(t, rhs)
        return @k.trans(step, @k.sym(previous))
      @expand[rhs.h] = true
      if entry[1] != gate.bits
        rhs = @k.neg_tm(rhs)
        previous = @d.ap_term(rhs.a, previous)
    gate_proof(step, rhs, previous)

  -> gate_proof(step, rhs, previous)
    t = step.concl.b
    equation = @k.eq_tm(t, rhs)
    @expand[equation.h] = true
    rule = check(Goal.new([], [], equation), [])
    if rule == nil
      return nil
    proof = @k.trans(step, rule)
    previous == nil ? proof : @k.trans(proof, @k.sym(previous))

  # A cut stops at the inputs of either child, or both. For example,
  # (a ∧ b) ∨ (a ∧ c) and a ∧ (b ∨ c) meet at the same three inputs.
  # Only open the saved gate bodies one level, never the entire circuit.
  -> regroup_gate(step)
    if @bodies == nil
      @bodies = {}
      @cuts = {}
    t = step.concl.b
    left = gate_body(t.a.b)
    right = gate_body(t.b)
    if left != nil
      proof = cut(step, left, nil)
      if proof != nil
        return proof
    if right != nil
      proof = cut(step, nil, right)
      if proof != nil
        return proof
    left != nil && right != nil ? cut(step, left, right) : nil

  -> gate_body(t)
    core = prop_parity_operand(t)
    th = @bodies[core.h]
    if th == nil || !tm_eq(core, th.concl.a.b)
      return nil
    while t.tag == :app && t.a.op == OP_NOT
      th = @d.ap_term(t.a, th)
      t = t.b
    th

  # Collect the leaves before assigning columns so their order does
  # not depend on how the gates are grouped. Keep negations in the term.
  -> cut_side(t, body, inputs)
    if body == nil
      inputs.push(prop_parity_operand(t))
      return t
    gate = prop_parity_operand(body.concl.b)
    @expand[gate.h] = true
    inputs.push(prop_parity_operand(gate.a.b))
    inputs.push(prop_parity_operand(gate.b))
    body.concl.b

  -> cut(step, left, right)
    t = step.concl.b
    inputs = []
    @expand = {}
    a = cut_side(t.a.b, left, inputs)
    b = cut_side(t.b, right, inputs)
    term = mk_app_raw(mk_app_raw(t.a.a, a), b)
    @expand[term.h] = true
    @atoms.clear
    @nodes = 96
    @overflow = false
    inputs.sort_by(-> (x) x.h).each -> (x) build(x)
    gate = build(term)
    if gate == nil || @atoms.size > 4
      return nil
    key = 0
    @atoms.each -> (atom) key = (key * 31 + atom.term.h) % HASH_MOD
    key = key ^ (gate.bits < 0 ? -1 - gate.bits : gate.bits)
    entry = @cuts[key]
    if entry == nil
      @cuts[key] = [step, left, right, gate.bits, @expand]
      return nil
    if tm_eq(entry[0].concl.a.b, step.concl.a.b)
      return nil
    # Only construct congruence proofs on a hit. The shared table must
    # still prove the entire equation, including in a hash collision.
    entry[4].keys.each -> (h) @expand[h] = true
    previous = open_cut(entry[0], entry[1], entry[2])
    rhs = previous.concl.b
    if entry[3] != gate.bits
      rhs = @k.neg_tm(rhs)
      previous = @d.ap_term(rhs.a, previous)
    gate_proof(open_cut(step, left, right), rhs, previous)

  -> open_cut(step, left, right)
    t = step.concl.b
    a = left == nil ? @k.refl(t.a.b) : left
    b = right == nil ? @k.refl(t.b) : right
    @k.trans(step, @k.mk_comb(@d.ap_term(t.a.a, a), b))

  # Look through negations and up to three binary levels. Expand only
  # unique compounds above that boundary. A hash collision can hide a
  # connective, but build still compares column terms with tm_eq.
  -> mark(t, depth)
    if @nodes <= 0 || t.tag != :app
      return
    @nodes -= 1
    if t.a.op == OP_NOT
      mark(t.b, depth)
    elsif prop_connective?(t)
      if depth == 0 || @expand.has_key?(t.h)
        @expand[t.h] = false
        return
      @expand[t.h] = true
      mark(t.a.b, depth - 1)
      mark(t.b, depth - 1)

  # Gate equations have already been proved. Only the surrounding
  # connectives are visible here. Abstract rows cannot be witnesses.
  -> check_outputs(target, facts, visible)
    @expand = visible
    check(Goal.new([], [], target), facts)

  -> check(goal, hints)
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
      @open_rows = remaining
      if @expand == nil && @atoms.all?(-> (a) a.term.tag == :var) && goal.fixes.all?(-> (entry) entry[1].ty == TY_BOOL_SINGLETON)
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
    proof = @expand == nil ? replay(root, -1) : @d.proposition_rules.table_proof(self, root, @atoms)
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

# Each bit is one attempted counterexample. Propagate required truth
# values down the original syntax, sharing each variable across the
# goal, premises and hints. Conflicting requirements remove a row.
+ PropositionWitness
  -> new(@k)

  -> find(goal, hints, rows = 0, atoms = nil)
    count = goal.fixes.size
    if count == 0 || count > PROP_WITNESS_VARS
      return nil
    @live = -1
    @branch = 0
    @choices = PROP_FALSE_COLUMNS.dup
    @nodes = 12 * PROP_WITNESS_VARS
    @lookahead = @nodes
    @ids = {}
    @yes = i64[count]
    @no = i64[count]
    goal.fixes.each_with_index -> (entry, i)
      if entry[1].ty != TY_BOOL_SINGLETON
        return nil
      @ids[entry[1].vkey] = i
    @pending = []
    @collecting = true
    @equations = nil
    @waiting = nil
    @ready = []
    @guards = []
    @has_value = false
    # An open table row fixes the required polarity of every column.
    # If even the outer formula overflowed, start from the full sequent.
    if rows != 0
      @live = rows
      atoms.each -> (a) demand(a.term, a.bits, -1 - a.bits)
    else
      demand(goal.concl, 0, -1)
      goal.hyps.each -> (h) demand(h[1], -1, 0)
      hints.each -> (th) demand(th.concl, -1, 0)
    # Drain literal consequences before inspecting compound conditions.
    # Stay in collection mode so lookahead cannot make a choice while
    # another input could still determine it.
    while @live != 0
      if !@ready.empty?()
        propagate(@ready.pop)
      elsif @has_value && !@guards.empty?() && @lookahead > 0
        propagate(@guards.pop)
      else
        break
    # A deferred choice can request another equation before its turn.
    # Still visit every queued constraint, including duplicate definitions.
    @collecting = false
    i = 0
    while i < @pending.size && @live != 0
      resume(i)
      i += 3
    if @live == 0
      return nil
    # Prefer False when any surviving row permits it. Restrict later
    # choices to those same rows so the result is a single assignment.
    result = {}
    goal.fixes.each_with_index -> (entry, i)
      low = @live & (-1 - @yes[i])
      if low != 0
        @live = low
      result[entry[1].vkey] = low == 0 ? @k.truth_tm : @k.false_tm
    result

  # Clear the entry before visiting its inputs. A cycle then falls
  # back to ordinary choices, and each node is charged only in demand.
  -> resume(i)
    t = @pending[i]
    if t == nil || @live == 0
      return
    @pending[i] = nil
    demand_binary(t, binop_opcode(t), @pending[i + 1] & @live, @pending[i + 2] & @live)

  # Lookahead prefers one definition, but a fixed value can constrain
  # every occurrence. Store the first waiting position directly and
  # link additional uses only for shared variables. Zero is unused and
  # a negative position denotes the right side of the constraint.
  -> watch(t, other, op, right)
    t = prop_parity_operand(t)
    pos = @pending.size + 1
    if t.tag != :var
      if prop_connective?(t)
        @guards.push(right ? -pos : pos)
      return
    id = @ids[t.vkey]
    if id == nil
      return
    if op == OP_EQ
      if @equations == nil
        @equations = i64[@yes.size]
      if @equations[id] == 0 || prop_parity_operand(other).tag != :var
        @equations[id] = pos
    if right
      pos = -pos
    if (@yes[id] | @no[id]) != 0
      @ready.push(pos)
    else
      wait_for(id, pos)

  # A compound side can change which input it is waiting for. Replace
  # its old link even when it becomes the only use of the new input.
  -> wait_for(id, pos)
    if @waiting == nil
      @waiting = i64[@yes.size]
      @links = nil
    if @waiting[id] != 0
      if @links == nil
        @links = {}
      @links[pos] = @waiting[id]
    elsif @links != nil
      @links[pos] = nil
    @waiting[id] = pos

  -> wake(id)
    pos = @waiting[id]
    @waiting[id] = 0
    while pos != nil
      @ready.push(pos)
      pos = @links == nil ? nil : @links[pos]

  # Both sides can be ready. Consume the constraint at most once, and
  # only when the selected side has a value on every required row.
  -> propagate(pos)
    right = pos < 0
    i = (right ? -pos : pos) - 1
    t = @pending[i]
    if t == nil
      return
    side = right ? t.b : t.a.b
    other = right ? t.a.b : t.b
    op = binop_opcode(t)
    # Treat p ⇒ q as ¬p ∨ q, including when q is the known side.
    flip = op == OP_IMP && !right
    while side.tag == :app && side.a.op == OP_NOT
      flip = !flip
      side = side.b
    yes = @pending[i + 1] & @live
    no = @pending[i + 2] & @live
    if side.tag == :var
      id = @ids[side.vkey]
      positive = @yes[id]
      negative = @no[id]
    else
      # Read only committed values. If a guard such as P ∧ Q is
      # undecided, retry when another of its inputs becomes known.
      @missing = nil
      fixed(side)
      positive = @forced_true
      negative = @forced_false
    if ((yes | no) & (-1 - (positive | negative))) != 0
      if side.tag != :var && @missing != nil && @lookahead > 0
        wait_for(@missing, pos)
      return
    if flip
      positive, negative = negative, positive
    @pending[i] = nil
    if op == OP_EQ
      demand(other, (yes & positive) | (no & negative), (no & positive) | (yes & negative))
      return
    # Reject impossible rows. A decisive literal needs no second arm.
    if op == OP_AND
      @live = @live & (-1 - (yes & negative))
      no = no & positive
    else
      @live = @live & (-1 - (no & positive))
      yes = yes & negative
      if op == OP_IMP && right
        yes, no = no, yes
    demand(other, yes, no)

  # On each live row a term is either forced true, forced false or
  # still open. Return both masks through scratch fields so recursion
  # allocates no pairs. Only committed variables and constants can
  # force a value. When the lookahead runs out both masks are empty.
  -> fixed(t, depth = 6)
    if t.tag == :var
      id = @ids[t.vkey]
      if id != nil
        if @collecting
          if @missing == nil && (@yes[id] | @no[id]) == 0
            @missing = id
        elsif @equations != nil && @equations[id] != 0
          index = @equations[id] - 1
          @equations[id] = 0
          resume(index)
        @forced_true = @yes[id]
        @forced_false = @no[id]
        return
    if t.op == OP_TRUE || t.op == OP_FALSE
      @forced_true = t.op == OP_TRUE ? -1 : 0
      @forced_false = -1 - @forced_true
      return
    op = depth == 0 || @lookahead <= 0 ? OP_NONE : prop_opcode(t)
    if op == OP_NONE
      @forced_true = 0
      @forced_false = 0
      return
    @lookahead -= 1
    if op == OP_NOT
      fixed(t.b, depth - 1)
      tmp = @forced_true
      @forced_true = @forced_false
      @forced_false = tmp
      return
    fixed(t.a.b, depth - 1)
    lt = @forced_true
    lf = @forced_false
    fixed(t.b, depth - 1)
    rt = @forced_true
    rf = @forced_false
    case op
    when OP_AND
      @forced_true = lt & rt
      @forced_false = lf | rf
    when OP_OR
      @forced_true = lt | rt
      @forced_false = lf & rf
    when OP_IMP
      @forced_true = lf | rt
      @forced_false = lt & rf
    when OP_EQ
      @forced_true = (lt & rt) | (lf & rf)
      @forced_false = (lt & rf) | (lf & rt)

  # yes and no are disjoint sets of rows. A false conjunction needs
  # one false child. A true disjunction needs one true child. For an
  # implication the left child has the opposite polarity.
  -> demand(t, yes, no)
    yes = yes & @live
    no = no & @live
    if (yes | no) == 0
      return
    @nodes -= 1
    if @nodes < 0
      @live = 0
      return
    if t.op == OP_TRUE || t.op == OP_FALSE
      @live = @live & (-1 - (t.op == OP_TRUE ? no : yes))
      return
    if t.tag == :var
      id = @ids[t.vkey]
      if id == nil
        @live = 0
        return
      @has_value = true
      @yes[id] = @yes[id] | yes
      @no[id] = @no[id] | no
      @live = @live & (-1 - (@yes[id] & @no[id]))
      if @collecting && @waiting != nil && @waiting[id] != 0
        wake(id)
      return
    op = prop_opcode(t)
    if op == OP_NONE
      @live = 0
      return
    if op == OP_NOT
      demand(t.b, no, yes)
      return
    # A true conjunction and a false disjunction or implication force
    # both children. Save choices as flat triples to avoid a list per node.
    if @collecting && (op == OP_EQ || (op == OP_AND ? no : yes) != 0)
      watch(t.a.b, t.b, op, false)
      watch(t.b, t.a.b, op, true)
      @pending.push(t)
      @pending.push(yes)
      @pending.push(no)
      return
    demand_binary(t, op, yes, no)

  -> demand_binary(t, op, yes, no)
    if op == OP_EQ
      demand_equivalence(t, yes, no)
      return

    # Some rows require both children. The others need just one arm.
    # Skip satisfied choices and split only where either arm can work.
    both = op == OP_AND ? yes : no
    rows = op == OP_AND ? no : yes
    left = 0
    if rows != 0
      fixed(t.a.b)
      satisfied = op == OP_OR ? @forced_true : @forced_false
      blocked = op == OP_OR ? @forced_false : @forced_true
      fixed(t.b)
      satisfied = satisfied | (op == OP_AND ? @forced_false : @forced_true)
      required = op == OP_AND ? @forced_true : @forced_false
      rows = rows & (-1 - satisfied)
      left = (rows & required) | choose(rows & (-1 - (blocked | required)))
    if op == OP_OR
      demand(t.a.b, left, both)
    else
      demand(t.a.b, both, left)
    if op == OP_AND
      demand(t.b, both, rows ^ left)
    else
      demand(t.b, rows ^ left, both)

  # A known right side determines the left, flipped on rows denying
  # equivalence. Only the still-open sides need new demands.
  -> demand_equivalence(t, yes, no)
    fixed(t.a.b)
    positive = @forced_true
    negative = @forced_false
    need_left = -1 - (positive | negative)
    fixed(t.b)
    need_right = -1 - (@forced_true | @forced_false)
    positive = positive | (yes & @forced_true) | (no & @forced_false)
    negative = negative | (yes & @forced_false) | (no & @forced_true)
    @live = @live & (-1 - (positive & negative))
    rows = yes | no
    left = (positive & rows) | choose(rows & need_left & need_right)
    demand(t.a.b, left & need_left, (rows ^ left) & need_left)
    demand(t.b, (left ^ no) & need_right, (left ^ yes) & need_right)

  # The first six splits cover every combination. Mix each mask with
  # its successor so deeper splits do not repeat those same decisions.
  # Losing every row only means this bounded attempt was inconclusive.
  -> choose(rows)
    if rows == 0
      return 0
    mask = @choices[@branch]
    next_index = (@branch + 1) % @choices.size
    @choices[@branch] = mask ^ @choices[next_index]
    @branch = next_index
    rows & mask

# A small truth table proves each connective rule once per session.
# Only the generic theorem is shared. Instantiation and modus ponens
# bring in the actual subformulas and dependencies of each application.
+ PropositionRules
  -> new(@d)
    @k = @d.k
    @p = mk_var("p", ty_bool)
    @q = mk_var("q", ty_bool)
    @r = mk_var("r", ty_bool)
    @rules = {}
    @templates = {}
    @columns = {}

  # Cache assumption-free proofs over the six column variables. Replacing
  # the columns and applying the selected premises are separate steps,
  # so the cache never holds a user's terms, assumptions or hint tags.
  -> table_proof(table, root, atoms)
    pairs = []
    atoms.each_with_index -> (a, i)
      column = @columns[a.bits]
      if column == nil
        column = PropFormula.new(mk_var("p" + i.to_s, ty_bool), a.bits, OP_NONE)
        @columns[a.bits] = column
      pairs.push([column.term, a.term])
    form = template(root)
    rule = @templates[form.term.h]
    if rule == nil || !tm_eq(rule.concl, form.term)
      rule = table.replay(form, -1)
      if @templates.size < 64
        @templates[form.term.h] = rule
    @k.inst(rule, pairs)

  -> template(node)
    if node.op == OP_NONE
      return @columns[node.bits]
    if node.left == nil
      return node
    a = template(node.left)
    if node.op == OP_NOT
      return PropFormula.new(@k.neg_tm(a.term), node.bits, OP_NOT, a)
    b = template(node.right)
    t = mk_app_raw(mk_app_raw(node.term.a.a, a.term), b.term)
    PropFormula.new(t, node.bits, node.op, a, b)

  # Equivalence is addition modulo two when True represents zero.
  # These equations rearrange and cancel terms in a parity proof.
  -> parity(key, tail, x = nil, y = nil)
    rule = @rules[key]
    if rule == nil
      p = @p
      q = @q
      r = @r
      case key
      when :assoc
        lhs = @k.eq_tm(@k.eq_tm(p, q), r)
        rhs = @k.eq_tm(p, @k.eq_tm(q, r))
      when :exchange
        lhs = @k.eq_tm(p, @k.eq_tm(q, r))
        rhs = @k.eq_tm(q, @k.eq_tm(p, r))
      when :cancel
        lhs = @k.eq_tm(p, @k.eq_tm(p, r))
        rhs = r
      when :negate
        lhs = @k.eq_tm(@k.neg_tm(p), r)
        rhs = @k.eq_tm(@k.false_tm, @k.eq_tm(p, r))
      when :unit
        lhs = @k.eq_tm(@k.truth_tm, r)
        rhs = r
      rule = PropositionTable.new(@d).prove(Goal.new([], [], @k.eq_tm(lhs, rhs)), [])
      @rules[key] = rule
    pairs = [[@r, tail]]
    if x != nil
      pairs.push([@p, x])
    if y != nil
      pairs.push([@q, y])
    @k.inst(rule, pairs)

  # A single connective step avoids distributing disjunctions over
  # conjunctions. Each result is a pair of facts or a choice of two facts.
  -> expand(th, t, op, denied)
    key = denied ? -op : op
    rule = @rules[key]
    if rule == nil
      p = @p
      q = @q
      np = @k.neg_tm(p)
      nq = @k.neg_tm(q)
      case op
      when OP_AND
        src = @k.bin("∧", p, q)
        dst = @k.bin("∨", np, nq)
      when OP_OR
        src = @k.bin("∨", p, q)
        dst = @k.bin("∧", np, nq)
      when OP_IMP
        src = @k.bin("⇒", p, q)
        dst = denied ? @k.bin("∧", p, nq) : @k.bin("∨", np, q)
      when OP_EQ
        src = @k.eq_tm(p, q)
        left = @k.bin("∨", np, denied ? nq : q)
        right = @k.bin("∨", p, denied ? q : nq)
        dst = @k.bin("∧", left, right)
      statement = @k.bin("⇒", denied ? @k.neg_tm(src) : src, dst)
      rule = PropositionTable.new(@d).prove(Goal.new([], [], statement), [])
      @rules[key] = rule
    @k.mp(@k.inst(rule, [[@p, t.a.b], [@q, t.b]]), th)

# Reduce one fact to a unit or a disjunction. Push any forced facts
# onto the caller's stack. The tableau and implication graph use the
# same kernel rules, including for a denied equivalence.
-> prop_reduce(prover, th, pending)
  c = th.concl
  denied = c.tag == :app && c.a.op == OP_NOT
  t = denied ? c.b : c
  if !prop_connective?(t)
    return th
  k = prover.k
  if t.a.op == OP_NOT
    pending.push(prover.classical_by_contra(t.b, k.not_elim(th, k.assume(t))))
    return nil
  op = binop_opcode(t)
  if denied || (op != OP_AND && op != OP_OR)
    th = prover.d.proposition_rules.expand(th, t, op, denied)
  if binop_opcode(th.concl) == OP_AND
    pending.push(k.conj2(th))
    pending.push(k.conj1(th))
    return nil
  th

# Beyond one truth table, refute the facts together with the denied goal.
# Work and case limits are shared across both sides of every split.
+ PropositionTableau
  ro :assignment

  -> new(@prover)
    @k = @prover.k
    @d = @prover.d
    @assignment = nil
    @steps = 4096
    @splits = 64

  -> prove(goal, hints)
    if goal.hyps.size + hints.size > 64
      return nil
    nodes = [1024]
    if !@prover.auto_small_term?(goal.concl, nodes)
      return nil
    # A stack processes the denial and local facts before supplied hints.
    pending = hints + (goal.hyps.map -> (h) @k.assume(h[1]))
    if !pending.all?(-> (th) @prover.auto_small_term?(th.concl, nodes))
      return nil
    pending.push(@k.assume(@k.neg_tm(goal.concl)))
    pending.push(@k.truth)
    pending.push(@k.not_intro(@k.false_tm, @k.assume(@k.false_tm)))
    @fixes = goal.fixes
    absurd = refute({}, pending, [])
    absurd == nil ? nil : @prover.classical_by_contra(goal.concl, absurd)

  -> lookup(known, t)
    bucket = known[t.h]
    if bucket != nil
      bucket.each -> (th)
        if tm_eq(th.concl, t)
          return th
    nil

  # Refute a literal from its opposite, including when the literal itself
  # is negative. The result has the literal as a local hypothesis.
  -> conflict(known, t)
    if t.tag == :app && t.a.op == OP_NOT
      pos = lookup(known, t.b)
      if pos != nil
        return @k.not_elim(@k.assume(t), pos)
    neg = lookup(known, @k.neg_tm(t))
    neg == nil ? nil : @k.not_elim(neg, @k.assume(t))

  -> refute(known, pending, choices)
    while true
      while !pending.empty?()
        @steps -= 1
        if @steps < 0
          return nil
        th = pending.pop
        c = th.concl
        if lookup(known, c) != nil
          next
        absurd = conflict(known, c)
        if absurd != nil
          return @d.prove_hyp(th, absurd)
        # Branches share buckets. Never append to a sibling's array.
        bucket = known[c.h]
        known[c.h] = bucket == nil ? [th] : bucket + [th]
        clause = prop_reduce(@prover, th, pending)
        if clause != nil && binop_opcode(clause.concl) == OP_OR
          choices.push(clause)

      # If one arm is impossible, derive the other without opening a
      # search branch. Revisit unresolved choices when new facts arrive.
      open = []
      choices.each -> (th)
        @steps -= 1
        if @steps < 0
          return nil
        a = th.concl.a.b
        b = th.concl.b
        if lookup(known, a) != nil || lookup(known, b) != nil
          next
        left = conflict(known, a)
        if left != nil
          pending.push(@k.disj_cases(th, @k.false_elim(left, b), @k.assume(b)))
          next
        right = conflict(known, b)
        if right != nil
          pending.push(@k.disj_cases(th, @k.assume(a), @k.false_elim(right, a)))
        else
          open.push(th)
      choices = open
      if pending.empty?()
        break
    if choices.empty?()
      # Only propose a valuation. The tactic must still check the original
      # goal, hypotheses and all hints with the kernel evaluator.
      if @fixes.all?(-> (entry) entry[1].ty == TY_BOOL_SINGLETON)
        @assignment = {}
        @fixes.each -> (entry)
          v = entry[1]
          @assignment[v.vkey] = lookup(known, v) == nil ? @k.false_tm : @k.truth_tm
      return nil
    if @splits <= 0
      return nil
    @splits -= 1
    choice = choices.pop
    a = choice.concl.a.b
    b = choice.concl.b
    left = refute(known.dup, [@k.assume(a)], choices + [])
    if left == nil || !hyps_has?(left.hyps, a)
      return left
    right = refute(known, [@k.assume(b)], choices)
    if right == nil || !hyps_has?(right.hyps, b)
      return right
    @k.disj_cases(choice, left, right)
