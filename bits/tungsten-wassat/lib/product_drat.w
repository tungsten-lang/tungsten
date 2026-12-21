# Recover a pair of adder schedules from a multiplier miter. Simulation
# only suggests the order and the corresponding wires. The schedules
# are new circuits for the same unsigned product. Prove their
# output bits equal by counting, then prove the miter with CDCL.
use adder_drat

WASSAT_PRODUCT_SAMPLES = 16

+ WassatProductNullOut
  -> clause(a = 0, b = 0, c = 0, d = 0)
    0
  -> row(xs, extra = 0)
    0
  -> exclude_all(split, idx, row)
    0
  -> start_case(id)
    0
  -> segment
    nil
  -> flush
    0
  -> path
    nil
  -> lift(ids, n)
    0
  -> closed
    true

+ WassatProductDRAT
  -> new(@out,@deadline)
    @fast = @out == nil
    @out = WassatProductNullOut.new if @fast

  -> sample(x,k) (i64 i64) i64
    p = x.abs*WASSAT_PRODUCT_SAMPLES+k
    x > 0 ? @values[p] : -1 ^ @values[p]

  -> read(f)
    @nv = f["nvars"]; nc = f["flat_ncl"]
    return false if @nv < 8 || @nv > 16384 || nc < 3 || nc > 100000 || f["flat_lits_bits"] == 32
    @rows = []; @gates = []
    ls = f["flat_lits"]; cs = f["flat_offs"]; cl = f["flat_lens"]
    return false if cl[0] == 0
    n = ls[0].abs-1
    return false if n < 4 || n > 48 || (n & 1) != 0
    @width = n / 2
    @one = @nv+1; @zero = 0-@one
    @values = i64[(@nv+32768)*WASSAT_PRODUCT_SAMPLES]
    seed = 12345 ## i64
    v = 0
    while v <= n
      @gates.push([])
      k = 0
      while k < WASSAT_PRODUCT_SAMPLES
        seed = seed*6364136223846793005+1442695040888963407
        @values[v*WASSAT_PRODUCT_SAMPLES+k] = seed ^ (seed >> 29)
        # Include dense operands and walking zeroes so a rare carry
        # is less likely to look constant on random samples.
        if k == 0
          @values[v*WASSAT_PRODUCT_SAMPLES] = -1 ^ (1 << v)
        k += 1
      v += 1
    j = 0
    while v <= @nv
      block = []
      while j < nc && cl[j] > 0 && ls[cs[j]].abs == v
        return false if cl[j] > 5
        p = cs[j]; row = [ls[p]]; i = 1
        while i < cl[j]
          return false if ls[p+i].abs >= v
          row.push(ls[p+i]); i += 1
        @rows.push(row); block.push(row)
        j += 1
      return false if block.empty?
      @gates.push(block)
      k = 0
      while k < WASSAT_PRODUCT_SAMPLES
        value = 0
        block.each -> (row)
          if row[0] > 0
            mask = -1; i = 1
            while i < row.size
              mask &= sample(0-row[i],k); i += 1
            value |= mask
        @values[v*WASSAT_PRODUCT_SAMPLES+k] = value
        k += 1
      v += 1
    return false if j != nc || @gates[@nv][0].size != 3
    # A word miter may join many single-bit comparisons with a
    # tree of one-directional gates.
    @roots = [[],[]]; stack = [@nv]; seen = i8[@nv+1]
    while !stack.empty?
      v = stack.pop
      if seen[v] == 0
        seen[v] = 1
        block = @gates[v]
        return false if block.empty? || block[0].size != 3
        a = block[0][1].abs; b = block[0][2].abs
        if block.size == 1 || (v == @nv && block.size == 2 && block[1].size == 1)
          stack.push(a); stack.push(b)
        else
          @roots[0].push(a.min(b)); @roots[1].push(a.max(b))
    return false if @roots[0].empty? || @roots[0].size > 2*@width
    @counter = WassatAdderDRAT.new(@out,@nv,@deadline)
    @out.clause(@one)
    @products = {}
    @rows.push([@one]); @hints = []; @columns = []
    k = 0
    while k < WASSAT_PRODUCT_SAMPLES
      @values[@one*WASSAT_PRODUCT_SAMPLES+k] = -1
      k += 1
    true

  -> index(roots)
    live = i8[@nv+1]; reps = {}
    roots.each -> (root) live[root] = 1
    v = @nv
    while v > 0
      if live[v] != 0
        @gates[v].each -> (row)
          i = 1
          while i < row.size
            live[row[i].abs] = 1; i += 1
        [v,0-v].each -> (x)
          h = signature(x)
          reps[h] = x
      v -= 1
    reps

  -> signature(x) (i64) i64
    h = 0 ## i64
    k = 0 ## i64
    while k < WASSAT_PRODUCT_SAMPLES
      h = h*1000003 + sample(x,k)
      k += 1
    h & 1152921504606846975

  -> evaluate(s,c,x,y,z) (i64 i64 i64 i64 i64)
    i = 0 ## i64
    while i < WASSAT_PRODUCT_SAMPLES
      a = sample(x,i); b = sample(y,i); d = sample(z,i)
      @values[s*WASSAT_PRODUCT_SAMPLES+i] = a ^ b ^ d
      @values[c*WASSAT_PRODUCT_SAMPLES+i] = (a & b) | ((a ^ b) & d)
      i += 1

  -> clause(row)
    @out.row(row)
    @rows.push(row)

  -> product(x,y)
    return @zero if x == @zero || y == @zero
    return x if y == @one || x == y
    return y if x == @one
    return @zero if x == 0-y
    z = @counter.fresh
    clause([z,0-x,0-y]); clause([0-z,x]); clause([0-z,y])
    evaluate(0,z,x,y,@zero)
    z

  # A truth table over at most three inputs. Emit all clauses for a
  # fresh pivot together so each resolvent on that pivot is tautological.
  -> output(xs,carry)
    v = @counter.fresh
    a = 0
    while a < (1 << xs.size)
      count = a.popcount
      yes = carry ? count >= 2 : (count & 1) == 1
      row = [yes ? v : 0-v]
      j = 0
      while j < xs.size
        row.push((a & (1 << j)) == 0 ? xs[j] : 0-xs[j])
        j += 1
      clause(row); a += 1
    v

  -> hint(x,names)
    h = signature(x)
    @hints.push([x,names[h]]) if names.has_key?(h)

  # A synthesis pass may fold x + 1 into ~x with x carried to
  # the next column. Look for a full adder which becomes visible
  # after just that change of polarity.
  -> invert(xs,names)
    n = xs.size; t = 0
    while t < n && xs[t] != @one
      t += 1
    return nil if t == n
    i = 0; s = @scratch; c = s+1
    while i < n
      if i != t
        j = 0
        while j < n-1
          if j != t && j != i
            k = j+1
            while k < n
              if k != t && k != i
                evaluate(s,c,xs[i],xs[j],xs[k])
                if names.has_key?(signature(s)) && !names.has_key?(signature(c))
                  evaluate(s,c,0-xs[i],xs[j],xs[k])
                  h = signature(c)
                  if names.has_key?(h) && h != signature(0-xs[i]) && h != signature(xs[j]) && h != signature(xs[k])
                    return [i,t]
              k += 1
          j += 1
      i += 1
    nil

  # Prefer a full adder whose sum and carry both occur in the cone.
  # Missing carries are common at the final carry-propagate adder.
  -> choose(xs,names)
    flip = invert(xs,names)
    return flip unless flip == nil
    n = xs.size
    best = n <= 3 ? 15 : 4
    choice = n == 2 ? [0,1] : [0,1,2]
    i = 0
    while i < n-1
      j = i+1
      while j < n
        k = j+1
        while k <= n
          z = k == n ? @zero : xs[k]
          s = @scratch; c = s+1
          evaluate(s,c,xs[i],xs[j],z)
          score = k == n ? 2 : 3
          # A half adder may only implement the first two inputs
          # of a full adder. Prefer a matching three-input carry.
          hs = signature(s); hc = signature(c)
          score += 10 if names.has_key?(hs)
          score += 10 if names.has_key?(hc)
          if @booth && n > 3
            score += 10 if k < n
            score -= 2 if names.has_key?(hs) && !names.has_key?(hc)
          # In ordinary arrays, take a later match on a tie. Those
          # inputs include the carries from the preceding column.
          if score > best || (!@booth && score == best)
            ok = hc != hs && hc != signature(0-s) && hc != signature(@zero)
            [xs[i],xs[j],z].each -> (v)
              ok = false if hc == signature(v) || hs == signature(v) || hs == signature(0-v)
            if ok
              best = score; choice = k == n ? [i,j] : [i,j,k]
          k += 1
        j += 1
      i += 1
    choice

  -> schedule(bits,names)
    sums = bits+[]; next_bits = []; ops = []
    bits.each -> (x) hint(x,names)
    while sums.size > 1
      choice = choose(sums,names)
      xs = []; rest = []; i = 0
      while i < sums.size
        if choice.include?(i)
          xs.push(sums[i])
        else
          rest.push(sums[i])
        i += 1
      s = output(xs,false); c = output(xs,true)
      evaluate(s,c,xs[0],xs[1],xs.size == 2 ? @zero : xs[2])
      hint(s,names); hint(c,names)
      ops.push([xs,s,c])
      rest.push(s); next_bits.push(c); sums = rest
    [ops,next_bits,sums.empty? ? @zero : sums[0]]

  -> input(j)
    (j < 0 || j >= 2*@width) ? @zero : j+1

  -> partial(i,j)
    return @zero if i < 0 || i >= @width || j < 0 || j >= @width
    key = i*@width+j
    unless @products.has_key?(key)
      @products[key] = product(input(i),input(j+@width))
    @products[key]

  -> coverage(names)
    hits = 0; i = 0
    while i < @width
      j = 0
      while j < @width
        hits += 1 if names.has_key?(signature(partial(i,j)))
        j += 1
      i += 1
    hits

  -> parity(x,y)
    return x if y == @zero
    return y if x == @zero
    z = output([x,y],false)
    evaluate(z,0,x,y,@zero)
    z

  -> push(row,x)
    row.push(x) if x != @zero

  # For the radix-four digit r + p - 2q, keep the positive
  # and negative parts of the correction entering bit i.
  -> correction(j,i,r,p,q)
    return [@zero,@zero] if i <= 0 || i > cutoff(j)
    x = i > @width ? @zero : input(i-1)
    pos = product(product(r,p),product(0-q,x))
    neg = product(q,0-product(x,0-product(0-r,0-p)))
    [pos,neg]

  -> cutoff(j)
    j == 0 ? @width+3 : @width+1

  # A bundle records equal increments to the two counters, plus a
  # small set of primary inputs sufficient to witness that equality.
  -> digit(k,j,state)
    i = k-j
    return if i > cutoff(j)
    r = j == 0 ? @zero : input(@width+j-1)
    p = input(@width+j); q = input(@width+j+1)
    x = i < @width ? input(i) : @zero
    y = i <= @width ? input(i-1) : @zero
    sign = @zero
    if i == cutoff(j)
      if q != @zero
        state["high"].push(q); state["high"].push(0-q)
        state["cancel"].push(q)
        state["bits"].push(0-q)
      return
    if i > @width
      bit = q
    else
      single = parity(r,p)
      twice = product(0-single,parity(p,q))
      bit = parity(q,parity(product(single,x),product(twice,y)))
    sign = q if i == 0
    push(state["bits"],bit); push(state["bits"],sign)
    before = @corrections[j]
    after = correction(j,i+1,r,p,q)
    @corrections[j] = after
    even = partial(i,j); odd = partial(i-1,j+1); prev = partial(i,j-1)
    # (bit + sign) + neg + 2*pos' + odd = even + prev + pos + 2*neg'.
    # Add odd to both sides. The two right-hand copies are
    # next column's prev contribution in the following digit.
    left = []; right = []; split = []
    [even,odd,prev,before[0],after[1],after[1]].each -> (v) push(left,v)
    [bit,sign,before[1],after[0],after[0],odd,odd].each -> (v) push(right,v)
    drop = []
    [prev,before[0],before[1]].each -> (v) push(drop,v)
    push(state["lhs"],after[1])
    push(state["rhs"],after[0]); push(state["rhs"],odd)
    [x,y,r,p,q].each -> (v) push(split,v)
    state["groups"].push([left,right,split,drop])

  -> recode(k)
    state = {"bits": [], "groups": [], "cancel": [], "lhs": [], "rhs": [], "high": []}
    j = 0
    while j <= @width && j <= k
      digit(k,j,state)
      j += 2
    # Replace the infinite high copies of each sign by its complement
    # and a constant carry. The first two sign rows end together.
    if k >= @width+3
      high = state["high"]
      if k > @width+3
        state["cancel"].push(@one); high.push(@one)
        if (k & 1) == 0
          state["bits"].push(@one); high.push(@one)
      state["lhs"].push(@one)
      state["groups"].push([[@one,@one],high,high,state["cancel"]])
    state

  -> plan
    @scratch = @nv+32760
    names = [index(@roots[0]),index(@roots[1])]
    a = coverage(names[0]); b = coverage(names[1])
    if a < b
      names = [names[1],names[0]]
      @roots = [@roots[1],@roots[0]]
    @booth = a.min(b)*2 < @width*@width
    @both = a.max(b)*2 < @width*@width
    return false if @booth && (@width & 1) != 0
    @corrections = {}
    j = 0
    while j <= @width
      @corrections[j] = [@zero,@zero]
      j += 2
    carries = [[],[]]; k = 0
    while k < 2*@width
      return false if clock_ms() >= @deadline
      terms = []; j = 0
      while j < @width
        if k >= j && k-j < @width
          terms.push(partial(k-j,j))
        j += 1
      state = @booth ? recode(k) : nil
      terms = state["bits"] if @both
      col = [terms]
      2.times -> (side)
        inputs = side == 1 && @booth ? state["bits"] : terms
        # A column with m inputs needs at most m-1 adders. Bound
        # both the cubic match search and the simulation storage.
        bits = inputs+carries[side]
        return false if bits.size > 64 || @counter.last+2*bits.size >= @scratch
        row = schedule(bits,names[side])
        carries[side] = row[1]
        col.push(row)
      col.push(state)
      @columns.push(col)
      result = col[1][2]
      h = signature(@roots[0][0])
      if @roots[0].size == 1 && (signature(result) == h || signature(0-result) == h)
        wassat_prof_note("product column=[k] matches=[@hints.size]")
        return true
      k += 1
    @roots[0].size > 1

  -> move(row,x,pos)
    bits = row[0]; rows = row[1]
    j = bits.size-1
    while j >= 0 && bits[j] != x
      j -= 1
    return false if j < 0
    while j > pos
      j -= 1; @counter.swap(bits,rows,j)
    while j < pos
      @counter.swap(bits,rows,j); j += 1
    true

  -> total(row)
    row[1][row[0].size]

  # Eliminate one common addend at a time. Resolve on the shared
  # bit to obtain equality of the two shorter prefix counts.
  -> balance(a,b,state)
    state["groups"].each -> (g)
      g[0].each -> (x) @counter.append(a,x)
      g[1].each -> (x) @counter.append(b,x)
      @counter.same(total(a),total(b),g[2])
      g[3].each -> (x)
        [a,b].each -> (row)
          return false unless move(row,x,row[0].size-1)
          row[0].pop; row[1].pop
        @counter.same(total(a),total(b),[x])
    true

  -> pairs(row,extra)
    j = 0
    extra.each -> (x)
      return false unless move(row,x,j) && move(row,x,j+1)
      j += 2
    true

  # At column entry the ordinary carry count plus outstanding
  # negative corrections equals the recoded carry count plus
  # positive corrections and products inherited from odd rows.
  # Cancel these after adding the local identities. Leave the next
  # corrections paired, so halving transfers one copy of each.
  -> conservation
    a = [[],[[]]]; b = [[],[[]]]
    @columns.each -> (col)
      u = 0; v = 0
      if @booth && !@both
        state = col[3]
        return false unless balance(a,b,state)
        return false unless pairs(a,state["lhs"]) && pairs(b,state["rhs"])
        u = 2*state["lhs"].size; v = 2*state["rhs"].size
      else
        col[0].each -> (x)
          @counter.same(@counter.append(a,x),@counter.append(b,x),[x])
      a = @counter.reduce(a,col[1][0],u); b = @counter.reduce(b,col[2][0],v)
      return false if a == nil || b == nil
      @counter.same(a[1][a[0].size],b[1][b[0].size])
      return false unless a[2] == col[1][2] && b[2] == col[2][2]
      @counter.equal(a[2],b[2])
    true

  # The proved equivalences form a cut through the final carry
  # network. Remove the multiplier below that cut so decisions on
  # the primary inputs cannot distract from the remaining logic.
  -> tail(pairs,depth,goal = nil)
    stop = i8[@solver_vars+1]; live = i32[@solver_vars+1]
    pairs.each -> (pair)
      stop[pair[0].abs] = 1; stop[pair[1].abs] = 1
    rows = [[@one]]
    if goal == nil
      j = @roots[0].size > 1 ? 0 : @columns.size-1
      while j < @columns.size
        col = @columns[j]; j += 1
        x = col[1][2]; y = col[2][2]
        if x != y
          rows.push([0-x,y]); rows.push([x,0-y])
          live[x.abs] = depth+1; live[y.abs] = depth+1
      live[@nv] = depth+1
    else
      x = goal[0]; y = goal[1]
      live[x.abs] = depth+1; live[y.abs] = depth+1
    j = @definitions
    while j > 0
      j -= 1
      row = @rows[j]; v = row[0].abs
      left = live[v]-stop[v]
      if left > 0
        rows.push(row)
        i = 1
        while i < row.size
          u = row[i].abs
          live[u] = left if live[u] < left
          i += 1
    pairs.each -> (pair)
      a = pair[0]; b = pair[1]
      if live[a.abs] > 0 || live[b.abs] > 0
        rows.push([a,0-b]); rows.push([0-a,b])
    solver = Wassat.new(@solver_vars,rows,@fast ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT)
    solver.disable_walk; solver.disable_inprocess
    solver.stream_proofs(nil,@out.segment) unless @fast
    begin
      if goal != nil
        r = solver.solve_assuming_budget([x,0-y],2500)
        return false if r["status"] != -1
        r = solver.solve_assuming_budget([0-x,y],2500)
        return r["status"] == -1
      r = solver.solve_assuming_budget([],30000)
      wassat_prof_note("product cut=[depth] clauses=[rows.size] result=[r["status"]] conflicts=[r["conflicts"]]")
      return r["status"] == -1
    ensure
      unless @fast
        solver.flush_proof_sinks
        solver.close_proof_sinks
      z = solver.release_arenas

  # A missed or spurious simulation match only changes search order.
  # No candidate equality is installed as a premise. A failed query
  # logs its own blocking clause, and a final unguarded refutation is
  # mandatory before we can publish a proof.
  -> close
    solver = Wassat.new(@solver_vars,@rows,@fast ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT)
    solver.disable_walk; solver.disable_inprocess
    unless @fast
      @out.start_case(0)
      solver.stream_proofs(nil,@out.segment)
    closed = false; pairs = []; missed = []; seen = i8[@solver_vars+1]
    begin
      hits = 0; tried = 0
      @hints.each -> (pair)
        return false if clock_ms() >= @deadline
        if pair[0] != pair[1] && seen[pair[0].abs] == 0
          seen[pair[0].abs] = 1
          tried += 1
          r = solver.solve_assuming_budget([pair[0],0-pair[1]],512)
          if r["status"] == -1
            r = solver.solve_assuming_budget([0-pair[0],pair[1]],512)
            if r["status"] == -1
              hits += 1; pairs.push(pair)
          missed.push(pair) if r["status"] != -1
      wassat_prof_note("product matches=[hits]/[tried]")
      solver.flush_proof_sinks unless @fast
      # Prove missing carries on just the logic between earlier
      # matches. Expand the cone if the initial cut was too strong.
      missed.each -> (goal)
        [0,1,2,3].each -> (depth)
          return false if clock_ms() >= @deadline
          if tail(pairs,depth,goal)
            pairs.push(goal)
            break
      wassat_prof_note("product recovered=[pairs.size-hits]/[missed.size]")
      [0,1,2,4,8].each -> (depth)
        return false if clock_ms() >= @deadline
        if tail(pairs,depth)
          closed = true
          break
      unless closed
        r = solver.solve_assuming_budget([],120000)
        closed = r["status"] == -1
    ensure
      unless @fast
        solver.flush_proof_sinks
        solver.close_proof_sinks
      z = solver.release_arenas
    return false unless closed && conservation
    return true if @fast
    ids = i32[@solver_vars+1]; i = 1
    while i < ids.size
      ids[i] = i; i += 1
    # The search segment only uses gate variables. A forward checker
    # can now stop propagating into the auxiliary count thresholds.
    @out.flush
    raise "cannot mark product proof" unless wassat_append_text(@out.path,"c wassat separate [@solver_vars]\n")
    @out.lift(ids,ids.size-1)
    @out.clause unless @out.closed
    true

  -> prove(f)
    return false unless read(f) && plan
    @solver_vars = @counter.last
    @definitions = @rows.size
    # Search with the promised column equalities first. The segment
    # stays private until conservation proves every one of them.
    @columns.each -> (col)
      x = col[1][2]; y = col[2][2]
      if x != y
        @rows.push([0-x,y]); @rows.push([x,0-y])
    close

-> wassat_product_miter_unsat?(f, deadline)
  return false if f == nil || !f.has_key?("flat_ncl") || f["flat_lits_bits"] == 32
  WassatProductDRAT.new(nil, deadline).prove(f)
