# A cut is either x < k | k ≤ x or x ≤ k | k < x. In sorted order
# a value lies to the right of a prefix and to the left of the rest.
+ OmegaCut
  ro :key, :strict, :split, :left, :right
  rw :index, :implies

  -> new(@key, @strict, @split, @left, @right)
    @index = nil
    @implies = nil

# Equations for a guard in each part of the line. Equality uses both
# cuts at the same key, so the interval between them is the point itself.
+ OmegaInterval
  -> new(@lo, @hi, @below, @point, @above)

  -> equations(i)
    if i <= @lo.index
      return @below
    i <= @hi.index ? @point : @above

+ OmegaPartition
  ro :cuts

  -> new(@prover, @x, @cases)
    @k = @prover.session.k
    @d = @prover.d
    @ty = @x.ty
    @lt = @k.mk_const("<", ty_funs([@ty, @ty], ty_bool))
    @le = @k.mk_const("≤", ty_funs([@ty, @ty], ty_bool))
    @rules = {}
    @fixed = []
    @strict = {}
    @weak = {}
    @tests = []

  -> available?
    names = ["not_lt", "not_le", "lt_iff_le_not_le", "lt_irrefl", "le_antisymm", "le_of_lt", "lt_trans", "lt_of_le_of_lt"]
    names.each -> (name)
      @rules[name] = @prover.auto_loaded_rule(name + "." + @ty.name)
      if @rules[name] == nil
        return false
    true

  -> at(name, a, b)
    @k.spec(b, @k.spec(a, @rules[name]))

  -> cut(key, strict)
    table = strict ? @strict : @weak
    cached = table[key.val]
    if cached != nil
      return cached
    p = mk_apps(strict ? @lt : @le, [@x, key])
    q = mk_apps(strict ? @le : @lt, [key, @x])
    left = @k.assume(p)
    right = @k.assume(q)
    other = @k.mp(at(strict ? "not_lt" : "not_le", @x, key), @k.assume(@k.neg_tm(p)))
    split = @k.disj_cases(@k.excluded_middle(p), @k.disj1(left, q), @k.disj2(p, other))
    entry = OmegaCut.new(key, strict, split, left, right)
    table[key.val] = entry
    entry

  # Convert a proof of the opposite comparison to the guard's negation.
  -> excludes(p, opposite)
    if binop_opcode(p) == OP_LE
      return @k.conj2(@k.eq_mp(at("lt_iff_le_not_le", p.b, p.a.b), opposite))
    parts = @k.eq_mp(at("lt_iff_le_not_le", p.a.b, p.b), @k.assume(p))
    @k.not_intro(p, @k.not_elim(@k.conj2(parts), opposite))

  -> distinct(p, lt)
    # Rewrite one operand of the strict inequality using the assumed
    # equality, then contradict irreflexivity.
    t = lt.concl
    eq = tm_eq(p.a.b, t.b) ? @k.assume(p) : @k.sym(@k.assume(p))
    same = @k.eq_mp(@d.ap_term(t.a, eq), lt)
    @k.not_intro(p, @k.not_elim(@k.spec(t.a.b, @rules["lt_irrefl"]), same))

  -> under(fact, equations)
    equations.map(-> (th) @d.prove_hyp(fact, th))

  -> add(p, terms)
    @cases.collect(terms)
    if @cases.left.empty?()
      return false
    if @cases.disjunction == nil
      @fixed = @fixed + @cases.left
      return true
    if !tm_eq(@cases.disjunction.concl.a.b, p)
      return false
    forward = tm_eq(p.a.b, @x)
    key = forward ? p.b : p.a.b
    pos = @cases.left
    neg = @cases.right
    # Negative numerals are applications. Fold small closed endpoints
    # and transport both branch proofs through the computed equality.
    if key.tag != :lit
      if !@prover.small_model_term?(key, [16, 1, false])
        return false
      value = @k.compute(key)
      key = value.concl.b
      if key.tag != :lit
        return false
      conv = forward ? @d.ap_term(p.a, value) : @d.ap_thm(@d.ap_term(p.a.a, value), p.b)
      q = conv.concl.b
      pos = under(@k.eq_mp(@k.sym(conv), @k.assume(q)), pos)
      absurd = @k.not_elim(@k.assume(@k.neg_tm(q)), @k.eq_mp(conv, @k.assume(p)))
      neg = under(@k.not_intro(p, absurd), neg)
      p = q
    op = binop_opcode(p)
    if op == OP_EQ
      lo = cut(key, true)
      hi = cut(key, false)
      eq = @k.mp(@k.mp(at("le_antisymm", @x, key), hi.left), lo.right)
      point = under(forward ? eq : @k.sym(eq), pos)
      below = under(distinct(p, lo.left), neg)
      above = under(distinct(p, hi.right), neg)
      @tests.push(OmegaInterval.new(lo, hi, below, point, above))
    else
      edge = cut(key, (op == OP_LT) == forward)
      yes = forward ? pos : under(excludes(p, edge.left), neg)
      no = forward ? under(excludes(p, edge.right), neg) : pos
      @tests.push(OmegaInterval.new(edge, edge, yes, nil, no))
    true

  # Prove adjacent implications once. Even the order of the literal
  # keys is checked in the kernel, independently of the sort.
  -> implication(a, b)
    if tm_eq(a.key, b.key)
      return @k.mp(at("le_of_lt", @x, a.key), a.left)
    name = a.strict ? "lt_trans" : "lt_of_le_of_lt"
    step = @k.spec(b.key, at(name, @x, a.key))
    less = @d.eqt_elim(@k.compute(mk_apps(@lt, [a.key, b.key])))
    th = @k.mp(@k.mp(step, a.left), less)
    b.strict ? th : @k.mp(at("le_of_lt", @x, b.key), th)

  -> prepare
    @cuts = (@strict.values + @weak.values).sort_by(-> (c) zadd(zmul(c.key.val, 2), c.strict ? 0 : 1))
    i = 0
    while i < @cuts.size
      @cuts[i].index = i
      if i > 0
        @cuts[i].implies = implication(@cuts[i - 1], @cuts[i])
      i += 1

  -> reduction(i)
    equations = @fixed.dup
    @tests.each -> (test)
      test.equations(i).each -> (eq) equations.push(eq)
    OmegaReduction.new(@k, equations)

  -> path(i)
    bounds = []
    if i > 0
      bounds.push(@cuts[i - 1].right.concl)
    if i < @cuts.size
      bounds.push(@cuts[i].left.concl)
    bounds

  # Leaf i assumes the right side of cuts 0..i-1 and the left side
  # of cuts i..n-1. Replace the latter by the single tightest bound
  # before combining with the already proved suffix.
  -> join(i, leaf, suffix)
    j = @cuts.size - 1
    while j > i
      leaf = @d.prove_hyp(@cuts[j].implies, leaf)
      j -= 1
    suffix == nil ? leaf : @k.disj_cases(@cuts[i].split, leaf, suffix)
