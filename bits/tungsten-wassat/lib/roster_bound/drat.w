# Two weighted prefix counters connect the original order encodings to
# a calendar DP. Their gates are fresh RAT definitions. All remaining
# additions are RUP, including the exchange of adjacent summands.
use refuter
use ../projected_drat

+ WassatProjectedDRAT
  # Drop constants before formatting. In particular, the first literal
  # of each nontrivial definition must remain the fresh RAT pivot.
  -> roster_step(top, a, b, c = 0, d = 0)
    return if a == top || b == top || c == top || d == top
    n = 0
    if a != 0 && a != 0-top
      @clause[n] = a; n += 1
    if b != 0 && b != 0-top
      @clause[n] = b; n += 1
    if c != 0 && c != 0-top
      @clause[n] = c; n += 1
    if d != 0 && d != 0-top
      @clause[n] = d; n += 1
    emit(n)

  -> roster_row(top, xs, a = 0, b = 0)
    return if a == top || b == top
    n = 0; i = 0
    while i < xs.size
      x = xs[i]; i += 1
      return if x == top
      if x != 0 && x != 0-top
        @clause[n] = x; n += 1
    if a != 0 && a != 0-top
      @clause[n] = a; n += 1
    if b != 0 && b != 0-top
      @clause[n] = b; n += 1
    emit(n)

+ WassatRoster
  # A threshold k means hours >= k (in common units), or cost <= -k.
  # Work and maximum shift flags earn hours when true. A satisfied
  # preference avoids its penalty, so the second counter decreases.
  -> threshold(row, k)
    return @top if k <= 0 && @earning
    return 0-@top if k > 0 && !@earning
    row[k-@low]

  -> append_term(prev, x)
    weight = @amount[x]
    debit = @earning ? 0 : weight
    row = i64[@high-@low+1]
    k = @low
    while k <= @high
      a = threshold(prev, k+debit); b = threshold(prev, k+debit-weight)
      if a == b
        z = a
      else
        # z iff a OR (b AND x). Monotonicity of the incoming
        # thresholds gives z => b without deciding x.
        @fresh += 1; z = @fresh
        @out.roster_step(@top, -z, a, b)
        @out.roster_step(@top, -z, a, x)
        @out.roster_step(@top, z, -a)
        @out.roster_step(@top, z, -b, -x)
        @out.roster_step(@top, -z, b)
        if k > @low
          prev_z = row[k-@low-1]
          @out.roster_step(@top, -z, prev_z, x)
          @out.roster_step(@top, -z, prev_z)
      row[k-@low] = z; k += 1
    row

  # Prove the two forward transitions in the new order. With y fixed,
  # a bound on the new intermediate sum implies the corresponding bound
  # before both terms. The old transitions then reach the same output.
  -> exchange(order, i)
    x = order[i]; y = order[i+1]
    mid = append_term(@prefix[i], y); last = @prefix[i+2]
    weight = @amount[x]; debit = @earning ? 0 : weight
    k = @low
    while k <= @high
      z = threshold(last, k)
      a = threshold(mid, k+debit); b = threshold(mid, k+debit-weight)
      @out.roster_step(@top, z, -a, y)
      @out.roster_step(@top, z, -a)
      @out.roster_step(@top, z, -b, -x, y)
      @out.roster_step(@top, z, -b, -x)
      k += 1
    @prefix[i+1] = mid
    order[i] = y; order[i+1] = x

  -> arrange(order, target)
    return false if order.size != target.size
    zero = i64[@high-@low+1]; k = @low
    while k <= @high
      zero[k-@low] = k <= 0 ? @top : 0-@top; k += 1
    @prefix = [zero]
    order.each -> (x)
      @prefix.push(append_term(@prefix.last, x))
    # Preserve the original chronological boundaries for the DP.
    if @earning
      @hours = @prefix.dup
    else
      @cost = @prefix.dup
    i = 0
    while i < target.size
      return false if poll || @fresh-@top > 1000000
      j = i
      while j < order.size && order[j] != target[i]
        j += 1
      return false if j == order.size
      while j > i
        j -= 1; exchange(order, j)
      i += 1
    true

  # Store the term interval of each node, in input tree order.
  -> collect_terms(d)
    first = @target.size
    if @earning && @arity[d] == 0
      @target.push(@day_work[d])
      @target.push(1-@start[d]-@length[d])
    elsif !@earning && @drat_leaves[d] != nil
      @drat_leaves[d].each -> (v) @target.push(v)
    else
      return false if @arity[d] < 2 || @arity[d] > 3
      i = 0
      while i < @arity[d]
        return false unless collect_terms(@parents[3*d+i])
        i += 1
    @begin_at[d] = first; @end_at[d] = @target.size
    true

  # At a Boolean leaf enumerate the local flags. Under full assignment
  # the original clauses imply the score bound or the counter advances.
  -> flag_proof(row, i, last)
    if i < last
      x = @target[i]
      row.push(x)
      flag_proof(row, i+1, last)
      row.pop
      row.push(0-x)
      flag_proof(row, i+1, last)
      row.pop
    @out.roster_row(@top, row)

  # For an interval [first,last), prove
  #   P(first,u) AND score >= v-u  =>  P(last,v).
  # Split on intermediate thresholds in increasing order. The previous
  # clause supplies the lower bound, and falsifying the next literal
  # supplies the upper bound. Thus each child has an upper bound and the
  # parent cannot reach v-u. A ternary sum uses two nested splits.
  -> combine(row, a, b, count, u, v)
    lo = @earning ? u : v-1
    hi = @earning ? v-1 : u
    q = lo
    while q <= hi
      left = q < hi ? threshold(a, q+1) : 0
      if count == 2
        @out.roster_row(@top, row, left)
      else
        r = @earning ? q : v-1
        end_r = @earning ? v-1 : q
        while r <= end_r
          right = r < end_r ? threshold(b, r+1) : 0
          @out.roster_row(@top, row, left, right)
          r += 1
      q += 1

  -> prove_node(d)
    return false if poll
    first = @begin_at[d]; last = @end_at[d]
    leaf = @earning ? @arity[d] == 0 : @drat_leaves[d] != nil
    if !leaf
      j = 0
      while j < @arity[d]
        return false unless prove_node(@parents[3*d+j])
        j += 1
      a = @prefix[@end_at[@parents[3*d]]]
      b = @prefix[@end_at[@parents[3*d+1]]]
    len = @length[d]; vo = @value_offset[d]
    u = first == 0 ? 0 : @low
    while u <= @high
      v = @earning ? u+1 : @low
      if last == @target.size
        v = @earning ? @high : @low
      end_v = @earning ? @high : u
      end_v = @low if !@earning && last == @target.size
      while v <= end_v && (!@earning || v > u)
        # The first rank strictly above the excluded score.
        rank = len+v-u
        if @earning
          rank = 0
          while rank <= len && @values[vo+rank] <= @scale*(v-u-1)
            rank += 1
          break if rank > len
        before = threshold(@prefix[first], u)
        after = threshold(@prefix[last], v)
        bound = rank <= 0 ? 0-@top : @start[d]+rank-1
        if before != 0-@top && after != @top
          row = [0-before, after, bound]
          if !leaf
            combine(row, a, b, @arity[d], u, v)
          elsif @earning
            @out.roster_row(@top, row)
          else
            flag_proof(row, first, last)
        v += 1
      break if first == 0
      u += 1
    true

  -> prove_sum(root, order, earning)
    @earning = earning
    @low = earning ? 0 : 0-@budget
    @high = earning ? @needed : 0
    @target = []
    i = 0
    while i < 3
      return false unless collect_terms(@roots[5*root+i])
      i += 1
    return false unless arrange(order, @target)
    i = 0
    while i < 3
      return false unless prove_node(@roots[5*root+i])
      i += 1
    a = @prefix[@end_at[@roots[5*root]]]
    b = @prefix[@end_at[@roots[5*root+1]]]
    goal = earning ? @needed : 0-@budget
    combine([threshold(@prefix.last, goal)], a, b, 3, 0, goal)
    true

  # Append the complement of one day's state (off, short, maximum).
  -> exclude_day(row, i, state)
    return if i < 0
    w = @work[i]; d = @path[i]; short = @start[d]+@length[d]-1
    if state == 0
      row.push(w)
    elsif state == 1
      row.push(0-w); row.push(0-short)
    else
      row.push(short)

  # Each prefix bound is conditional on its last two days and budget.
  # Under each possible third-last state, the original penalty and window
  # clauses plus one earlier bound refute an overfull prefix by propagation.
  -> calendar
    width = @budget+1; prev = i64[9*width]
    j = width
    while j < prev.size
      prev[j] = -1; j += 1
    day = 0
    while day < @nleaf
      return false if poll
      next_dp = i64[9*width]
      cost_end = day == 0 ? 0 : 2*day-1
      b = 0
      while b < 3
        c = 0
        while c < 3
          money = 0
          while money <= @budget
            best = -1; a = 0
            while a < 3
              if !(b == 2 && c == 2) && !(a > 0 && b > 0 && c > 0)
                penalty = 0
                penalty = @meta[17] if b > 0 && c > 0
                penalty = @meta[18] if a > 0 && b == 0 && c > 0
                if penalty <= money
                  old = prev[(3*a+b)*width + money-penalty]
                  if old >= 0
                    score = old + (c == 0 ? 0 : (c == 1 ? @short : @maximum))
                    best = score if score > best
              a += 1
            next_dp[(3*b+c)*width+money] = best
            if best < @needed && (day > 0 || b == 0)
              row = [0-@cost[cost_end][@budget-money], 0-@hours[2*day+2][best+1]]
              exclude_day(row, day, c)
              exclude_day(row, day-1, b)
              if day >= 2
                a = 0
                while a < 3
                  case_row = row.dup
                  exclude_day(case_row, day-2, a)
                  @out.roster_row(@top, case_row)
                  a += 1
              @out.roster_row(@top, row)
            money += 1
          c += 1
        b += 1
      prev = next_dp; day += 1
    i = 0
    while i < 9
      return false if prev[i*width+@budget] >= @needed
      i += 1
    c = 0
    while c < 3
      row = []
      exclude_day(row, @nleaf-1, c)
      @out.roster_row(@top, row)
      c += 1
    @out.clause()
    true

  -> drat(writer)
    @drat_leaves = {}; @pair_flag = i64[256]; @gap_flag = i64[256]
    return false unless solve == -1
    @out = writer
    @top = @nv+1; @fresh = @top
    @budget = @meta[15]
    d = @path[0]; last = @value_offset[d]+@length[d]
    @maximum = @values[last]; @short = @values[last-1]
    @scale = @maximum; r = @short
    while r > 0
      rest = @scale % r; @scale = r; r = rest
    @maximum /= @scale; @short /= @scale
    @needed = (@meta[14]+@scale-1) / @scale
    return false if @needed < 1 || @needed > 256 || @budget > 32 || @nleaf < 3 || @nleaf > 96
    @day_work = {}; @amount = {}; @begin_at = {}; @end_at = {}
    hours = []; costs = []
    i = 0
    while i < @nleaf
      d = @path[i]; w = @work[i]; full = 1-@start[d]-@length[d]
      @day_work[d] = w
      @amount[w] = @short; @amount[full] = @maximum-@short
      hours.push(w); hours.push(full)
      if i > 0
        p = @pair_flag[i-1]; @amount[p] = @meta[17]; costs.push(p)
      if i > 1
        g = @gap_flag[i-2]; @amount[g] = @meta[18]; costs.push(g)
        @out.clause(0-w, 0-@work[i-1], 0-@work[i-2])
      i += 1
    @out.clause(@top)
    return false unless prove_sum(@preference_root, costs, false)
    return false unless prove_sum(@hour_root, hours, true)
    calendar
