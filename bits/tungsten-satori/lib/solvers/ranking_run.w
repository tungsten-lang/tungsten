# Search for an infinite execution that repeats the same updates.
# Every block has an exact count and a vector of signed increments.
# A whole round may increase counters. Check the original transition
# for every step of every round before returning a diagnostic.
+ RankingRun
  -> new(@x, @y, @law)
    @vars = []
    @index = {}

  -> variable(v)
    if !@index.has_key?(v.vkey)
      @index[v.vkey] = @vars.size
      @vars.push(v)
    @index[v.vkey]

  # A nonnegative combination of translations with nonnegative net
  # change can run forever. Normalize its coefficients to sum to 1,
  # then clear denominators so even very long runs stay compact.
  -> translations(terms, branches, deltas)
    terms.each -> (t)
      if t.tag != :app || t.a.tag != :var || !tm_eq(t.b, @x)
        return nil
      variable(t.a)
    n = terms.size
    m = branches.size
    if n != @vars.size || m == 0
      return nil
    rows = []
    rhs = []
    j = 0
    while j < n
      row = Array.new(m + n, Q_ZERO)
      branches.each_with_index -> (b, i) row[i] = q_pair(deltas[b * n + j], 1)
      row[m + j] = Q_NEG_ONE
      rows.push(row)
      rhs.push(Q_ZERO)
      j += 1
    rows.push(Array.new(m, Q_ONE) + Array.new(n, Q_ZERO))
    rhs.push(Q_ONE)
    counts = solve(rows, rhs, m + n)
    if counts == nil
      return nil
    start = Array.new(n, 0)
    total = Array.new(n, 0)
    blocks = []
    branches.each_with_index -> (b, i)
      if counts[i] == 0
        next
      changes = []
      j = 0
      while j < n
        delta = deltas[b * n + j]
        changes.push(delta)
        total[j] = zadd(total[j], zmul(counts[i], delta))
        if zadd(start[j], total[j]) < 0
          start[j] = zsub(0, total[j])
        j += 1
      blocks.push([counts[i], changes])
    report(start, blocks)

  -> solve(rows, rhs, width)
    result = simplex_min(rows, rhs, Array.new(width, Q_ZERO), width)
    if result == nil
      return nil
    den = 1
    result[0].each -> (q) den = zmul(den / int_gcd(den, q[1]), q[1])
    result[0].map(-> (q) zmul(q[0], den / q[1]))

  # Each comparison is a signed affine form, with the low index bit
  # denoting a successor. A scalar parameter is fixed for the run.
  -> add_term(t, scale, row)
    if t.tag == :lit
      row[0] = zadd(row[0], zmul(scale, t.val))
      return true
    op = binop_opcode(t)
    if op == OP_ADD
      return add_term(t.a.b, scale, row) && add_term(t.b, scale, row)
    if op == OP_MUL
      if t.a.b.tag == :lit
        return add_term(t.b, zmul(scale, t.a.b.val), row)
      if t.b.tag == :lit
        return add_term(t.a.b, zmul(scale, t.b.val), row)
      return false
    if t.tag == :var && !tm_eq(t, @x) && !tm_eq(t, @y)
      j = 2 * variable(t)
    elsif t.tag == :app && t.a.tag == :var && (tm_eq(t.b, @x) || tm_eq(t.b, @y))
      j = 2 * variable(t.a) + (tm_eq(t.b, @y) ? 1 : 0)
    else
      return false
    row[1][j] = zadd(row[1][j] || 0, scale)
    true

  -> comparison(t)
    op = binop_opcode(t)
    if (op != OP_EQ && op != OP_LT && op != OP_LE) || type_of(t.b) != TY_NAT_SINGLETON
      return nil
    row = [op == OP_LT ? 1 : 0, {}, op == OP_EQ]
    if !add_term(t.a.b, 1, row) || !add_term(t.b, -1, row)
      return nil
    row

  # Try one step per branch. Variables are the values at each point
  # and a common increment per round. The final successor is the
  # starting point plus this increment. Comparisons must hold at the
  # initial values and must not get worse in subsequent rounds.
  -> affine(leaves, branches)
    m = branches.size
    if m == 0 || m > 4
      return nil
    steps = []
    count = 0
    branches.each -> (b)
      step = []
      leaves[b].each -> (th)
        row = comparison(th.concl)
        if row == nil
          return nil
        step.push(row)
        count += 1
      steps.push(step)
    n = @vars.size
    if n == 0 || n > 8 || count > 16
      return nil
    slack = (m + 1) * n
    width = slack + 2 * count
    rows = []
    rhs = []
    steps.each_with_index -> (step, i)
      step.each -> (row)
        base = Array.new(width, Q_ZERO)
        slope = Array.new(width, Q_ZERO)
        row[1].each -> (key, value)
          j = key >> 1
          pos = i + (key & 1)
          c = q_pair(value, 1)
          if @vars[j].ty == TY_NAT_SINGLETON
            base[j] = q_add(base[j], c)
          else
            col = (pos % m) * n + j
            base[col] = q_add(base[col], c)
            if pos == m
              base[m * n + j] = q_add(base[m * n + j], c)
            slope[m * n + j] = q_add(slope[m * n + j], c)
        if !row[2]
          base[slack] = Q_ONE
          slack += 1
        # simplex_min requires nonnegative right sides.
        rows.push(row[0] > 0 ? base.map(-> (c) q_neg(c)) : base)
        rhs.push(q_pair(row[0] > 0 ? row[0] : zsub(0, row[0]), 1))
        if slope.any?(-> (c) c[0] != 0)
          if !row[2]
            slope[slack] = Q_ONE
            slack += 1
          rows.push(slope)
          rhs.push(Q_ZERO)
    values = solve(rows, rhs, width)
    if values == nil
      return nil
    blocks = []
    i = 0
    while i < m
      changes = []
      @vars.each_with_index -> (v, j)
        if v.ty == TY_NAT_SINGLETON
          changes.push(0)
        else
          next_value = i + 1 == m ? zadd(values[j], values[m * n + j]) : values[(i + 1) * n + j]
          changes.push(zsub(next_value, values[i * n + j]))
      blocks.push([1, changes])
      i += 1
    report(arr_sub(values, 0, n), blocks)

  # A linear comparison throughout a block is determined by its two
  # endpoints and the slope per round. Check the unmodified law, so
  # ignored guards or a rescaled rational solution cannot invent a run.
  -> holds?(t, point, block, growth)
    op = binop_opcode(t)
    if op == OP_OR
      return holds?(t.a.b, point, block, growth) || holds?(t.b, point, block, growth)
    if op == OP_AND
      return holds?(t.a.b, point, block, growth) && holds?(t.b, point, block, growth)
    row = comparison(t)
    if row == nil || @vars.size != point.size
      return false
    first = row[0]
    change = 0
    slope = 0
    row[1].each -> (key, c)
      j = key >> 1
      delta = block[1][j]
      value = (key & 1) == 0 ? point[j] : zadd(point[j], delta)
      first = zadd(first, zmul(c, value))
      change = zadd(change, zmul(c, delta))
      slope = zadd(slope, zmul(c, growth[j]))
    last = zadd(first, zmul(zsub(block[0], 1), change))
    if row[2]
      return first == 0 && last == 0 && slope == 0
    first <= 0 && last <= 0 && slope <= 0

  -> vector(values)
    "(" + values.map(-> (v) v.to_s).join(", ") + ")"

  -> report(start, blocks)
    if blocks.empty?() || start.any?(-> (v) v < 0)
      return nil
    growth = Array.new(start.size, 0)
    blocks.each -> (block)
      if block[0] <= 0
        return nil
      block[1].each_with_index -> (d, j)
        if @vars[j].ty == TY_NAT_SINGLETON && d != 0
          return nil
        growth[j] = zadd(growth[j], zmul(block[0], d))
    if growth.any?(-> (v) v < 0)
      return nil
    point = start.dup
    blocks.each -> (block)
      if !holds?(@law, point, block, growth)
        return nil
      block[1].each_with_index -> (d, j)
        point[j] = zadd(point[j], zmul(block[0], d))
        if point[j] < 0
          return nil
    steps = blocks.map(-> (block) block[0].to_s + " × " + vector(block[1]))
    "repeat " + vector(@vars.map(-> (v) v.name)) + " from " + vector(start) +
      " by " + steps.join(" then ") + ", net " + vector(growth)

  # One state A has edges to every B(n), and B(n+1) steps to B(n).
  # Every path ends, yet a natural rank at A would have to exceed
  # every n. Try a small family of interpretations of the free counters.
  # The two masks in each term select counters at the two endpoints.
  -> height_counter(t)
    if t.tag != :app || t.a.tag != :var || type_of(t) != TY_NAT_SINGLETON ||
        (!tm_eq(t.b, @x) && !tm_eq(t.b, @y))
      return nil
    i = variable(t.a)
    if i >= 6
      return nil
    tm_eq(t.b, @x) ? [1 << i, 0, 0] : [0, 1 << i, 0]

  # Interpret every free numerical function as max (or max + 1
  # for jumps). Accept only flat applications to state counters.
  -> height_term(t, bump)
    atom = height_counter(t)
    if atom != nil
      return atom
    if t.tag != :app || type_of(t) != TY_NAT_SINGLETON
      return nil
    left = 0
    right = 0
    while t.tag == :app
      arg = height_counter(t.b)
      if arg == nil
        return nil
      left = left | arg[0]
      right = right | arg[1]
      t = t.a
    t.tag == :var ? [left, right, bump] : nil

  -> height_law(t, bump)
    op = binop_opcode(t)
    if op == OP_AND || op == OP_OR
      a = height_law(t.a.b, bump)
      b = height_law(t.b, bump)
    elsif op == OP_LE || op == OP_LT || op == OP_EQ
      a = height_term(t.a.b, bump)
      b = height_term(t.b, bump)
    else
      return nil
    a == nil || b == nil ? nil : [op, a, b]

  -> height_value(term, src, x, dst, y)
    a = (term[0] & src) == 0 ? 0 : x
    b = (term[1] & dst) == 0 ? 0 : y
    (a > b ? a : b) + term[2]

  -> height_holds?(test, src, x, dst, y)
    op = test[0]
    if op == OP_AND
      return height_holds?(test[1], src, x, dst, y) && height_holds?(test[2], src, x, dst, y)
    if op == OP_OR
      return height_holds?(test[1], src, x, dst, y) || height_holds?(test[2], src, x, dst, y)
    a = height_value(test[1], src, x, dst, y)
    b = height_value(test[2], src, x, dst, y)
    op == OP_EQ ? a == b : (op == OP_LT ? a < b : a <= b)

  -> height_model?(law, start, levels, stride, pointwise)
    if stride != nil
      # At B(n) the requested length is n+1, longer than any path.
      # From A every positive length can end at any B(n).
      if (stride[0] & levels) == 0 || !height_holds?(pointwise, start, 1, 0, 0)
        return false
    # All values lie in {0, 1, 2, n, n+1, n+2}. Their order is fixed
    # from n = 3 onwards, so these cases exhaust the natural numbers.
    n = 0
    while n <= 3
      if !height_holds?(law, start, 1, levels, n)
        return false
      if stride == nil
        if !height_holds?(law, levels, n + 1, levels, n)
          return false
      elsif !height_holds?(pointwise, levels, n, 0, 0)
        return false
      n += 1
    true

  -> unbounded_paths(stride = nil, pointwise = nil)
    if @x.ty.tag != :v
      return nil
    bump = stride == nil ? 0 : 1
    if stride != nil
      stride = height_term(stride, bump)
      if stride == nil || stride[1] != 0 || stride[2] != 1
        return nil
      pointwise = height_law(pointwise, bump)
      if pointwise == nil
        return nil
    law = height_law(@law, bump)
    if law == nil
      return nil
    stop = 1 << @vars.size
    start = 1
    while start < stop
      levels = 1
      while levels < stop
        if height_model?(law, start, levels, stride, pointwise)
          a = []
          b = []
          @vars.each_with_index -> (v, i)
            a.push((start & (1 << i)) == 0 ? "0" : "1")
            b.push((levels & (1 << i)) == 0 ? "0" : "n")
          return "A → B(n), B(n+1) → B(n) for all n, " + vector(@vars.map(-> (v) v.name)) +
            " at A = " + vector(a) + ", at B(n) = " + vector(b) +
            ", numerical functions = " + (bump == 0 ? "max" : "max + 1")
        levels += 1
      start = start << 1
    nil
