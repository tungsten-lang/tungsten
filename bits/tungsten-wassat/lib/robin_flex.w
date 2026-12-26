# Choose both the date and the venue of each fixture, independently
# in each half of the season. This is useful when the return dates
# cannot be mirrored without exceeding the group limits.
use xorshift
use residual_model

+ WassatFlexCalendar
  -> new(@n)
    @days = 2*(@n-1)
    @pairs = @n*(@n-1)
    @games = @pairs*@days
    @venues = @games+@n*@days
    @directed = @n*@days
    @break = @directed+@pairs
    @after = @break+2*@n*(@days-1)
    @limit = -1
    @rng = i64[1]
    @rng[0] = 849

  # Edges in both directions. A proposed fixture contributes to a
  # short list of constraints. From a violated constraint we need to
  # visit just the fixtures capable of contributing to it.
  -> add(j,k) (i64 i64) i64
    @group[@tail] = k
    @next[@tail] = @head[j]
    @head[j] = @tail
    @tail += 1
    0

  # An unordered pair has two blocks of days options, one per half.
  # The low bit selects the home team. The direction counters forbid
  # choosing the same home team in both blocks.
  -> pairings
    j = 0
    i = 0
    while i < @n
      a = i+1
      while a < @n
        r = 0
        while r < @days
          h = 0
          while h < 2
            u = h == 0 ? a : i
            v = i+a-u
            x = wassat_robin_match(u,v,r,@n)
            @literal[j] = x
            @option[x] = j
            add(j,i*@days+r)
            add(j,a*@days+r)
            add(j,@directed+2*(j / (2*@days))+h)
            # Two consecutive games at the same venue incur a
            # break. Each fixture touches up to two such boundaries.
            t = r-1
            while t <= r
              if t >= 0 && t < @days-1
                add(j,@break+2*(u*(@days-1)+t)+1)
                add(j,@break+2*(v*(@days-1)+t))
              t += 1
            j += 1
            h += 1
          r += 1
        a += 1
      i += 1
    0

  -> venue(team,r,h,k) (i64 i64 i64 i64) i64
    i = 0
    while i < @n
      if i != team
        x = h == 1 ? wassat_robin_match(team,i,r,@n) : wassat_robin_match(i,team,r,@n)
        add(@option[x],k)
      i += 1
    0

  # Canonical order by capacity, then fixture list. The same rules can
  # arrive in different orders in the auxiliary encodings of a bound.
  -> before(a,b,first,sorted,high) (i64 i64 i32[] i32[] i32[]) bool
    return high[a] < high[b] if high[a] != high[b]
    x = first[a]; y = first[b]
    while x < first[a+1] && y < first[b+1]
      return sorted[x] < sorted[y] if sorted[x] != sorted[y]
      x += 1; y += 1
    y < first[b+1]

  -> setup(groups,first,inputs,kind,low,high) (i64 i32[] i32[] i8[] i32[] i32[]) bool
    k = @pairs
    while k < groups
      return false if low[k] != 0 || kind[k] == 3
      if kind[k] == 1 && first[k+1]-first[k] == @after-@break
        @limit = high[k]
      k += 1
    return false if @limit <= 0 || @limit >= @after-@break
    total = @after+groups
    @head = i32[@games]
    @literal = i32[@games]
    @option = i32[@games+1]
    @cap = i32[total]
    @budgets = i32[groups]
    @used = i32[groups]
    @budget = i32[first[groups]+1]
    @link = i32[first[groups]+1]
    @rules = i32[total]
    # Seven basic memberships per fixture. Each joint home constraint
    # or prohibited break expands into at most two rows of n-1 games.
    edges = 1+7*@games+first[groups]+groups*@days
    @group = i32[edges]
    @next = i32[edges]
    @tail = 1
    pairings
    k = 0
    while k < total
      @cap[k] = 1
      k += 1
    order = i32[groups]
    sorted = i32[first[groups]]
    count = 0
    k = @pairs
    while k < groups
      if kind[k] == 0 && first[k+1]-first[k] > 2
        # Sort small lists only. Large rows are better handled by
        # the ordinary calendar search.
        return false if first[k+1]-first[k] > 1024
        p = first[k]
        while p < first[k+1]
          q = p
          while q > first[k] && sorted[q-1] > inputs[p]
            sorted[q] = sorted[q-1]
            q -= 1
          sorted[q] = inputs[p]
          p += 1
        j = count
        while j > 0 && before(k,order[j-1],first,sorted,high)
          order[j] = order[j-1]
          j -= 1
        order[j] = k
        count += 1
      k += 1
    j = 0
    while j < count
      k = order[j]
      @cap[@after+k] = high[k]
      p = first[k]
      while p < first[k+1]
        add(@option[inputs[p]],@after+k)
        p += 1
      j += 1
    k = @pairs
    while k < groups
      if kind[k] == 2
        p = first[k]
        while p < first[k+1]
          x = inputs[p]-1
          venue(x / ((@n-1)*@days),x%@days,1,@after+k)
          p += 1
      k += 1
    k = @pairs
    while k < groups
      if kind[k] == 0 && first[k]+1 == first[k+1]
        @cap[@after+k] = 0
        add(@option[inputs[first[k]]],@after+k)
      k += 1
    k = @pairs
    while k < groups
      if kind[k] == 1 && first[k+1]-first[k] < @after-@break
        @budgets[k] = high[k]
        p = first[k]
        while p < first[k+1]
          x = inputs[p]-@venues-1
          if high[k] == 0
            t = x / 2 % (@days-1)
            u = x / (2*(@days-1))
            venue(u,t,x & 1,@after+k)
            venue(u,t+1,x & 1,@after+k)
          else
            @budget[p+1] = k
            @link[p+1] = @rules[@break+x]
            @rules[@break+x] = p+1
          p += 1
      k += 1
    # Compact both directions into contiguous slices.
    @offset = i32[@games+1]
    @keys = i32[@tail]
    @start = i32[total+1]
    @terms = i32[@tail]
    idx = 0
    j = 0
    while j < @games
      p = @head[j]
      while p != 0
        idx += 1
        p = @next[p]
      @offset[j+1] = idx
      q = idx
      p = @head[j]
      while p != 0
        q -= 1
        @keys[q] = @group[p]
        @start[@group[p]] += 1
        p = @next[p]
      j += 1
    k = 1
    while k <= total
      @start[k] += @start[k-1]
      k += 1
    j = @games
    while j > 0
      j -= 1
      p = @offset[j]
      while p < @offset[j+1]
        k = @keys[p]
        @start[k] -= 1
        @terms[@start[k]] = j
        p += 1
    @chosen = i32[@pairs]
    @saved = i32[@pairs]
    @moved = i32[@games]
    @weight = i32[total]
    @counts = i32[total]
    @bad = i32[total]
    @index = i32[total]
    @nb = 0
    @excess = 0
    @breaks = 0
    @light = 12
    k = 0
    while k < total
      @weight[k] = k >= @break && k < @after ? @light : 14
      k += 1
    true

  # A counter contributes its excess above capacity. For consecutive
  # games that excess contributes to the global break limit and to
  # any smaller limits mentioning that boundary. The scores are
  # heuristic until every team plays exactly once on every date.
  -> change(j,d) (i64 i64) i64
    p = @offset[j]
    while p < @offset[j+1]
      k = @keys[p]
      p += 1
      old = @counts[k]-@cap[k]
      @counts[k] += d
      if old > 0 || old+d > 0
        if k >= @break && k < @after
          @breaks += d
          q = @rules[k]
          while q > 0
            i = @budget[q]
            @used[i] += d
            @excess += d if @used[i] > @budgets[i] || @used[i]-d > @budgets[i]
            q = @link[q]
        else
          @excess += d
        if old <= 0
          @bad[@nb] = k
          @index[k] = @nb
          @nb += 1
        elsif old+d <= 0
          @nb -= 1
          @bad[@index[k]] = @bad[@nb]
          @index[@bad[@nb]] = @index[k]
    0

  -> penalty(k) (i64) i64
    q = @rules[k]
    w = 0
    while q > 0
      i = @budget[q]
      w += 14 if @used[i] >= @budgets[i]
      q = @link[q]
    w

  -> price(j) (i64) i64
    p = @offset[j]
    w = 0
    while p < @offset[j+1]
      k = @keys[p]
      w += @weight[k]+penalty(k) if @counts[k] >= @cap[k]
      p += 1
    w

  -> draw(n) (i64) i64
    wassat_xorshift32(@rng)%n

  -> move(step) (i64) i64
    # Favor hard violations while keeping an opportunity to move a
    # repeated venue once the other rules are satisfied.
    k = @bad[draw(@nb)]
    i = 0
    while i < 60 && k >= @break && k < @after && penalty(k) == 0
      k = @bad[draw(@nb)]
      i += 1
    best = 10000000
    count = 0
    choice = -1
    noisy = draw(1000) == 0
    p = @start[k]
    while p < @start[k+1]
      j = @terms[p]
      p += 1
      pair = j / @days
      next if @chosen[pair] != j
      change(j,-1)
      prev = price(j)
      z = pair*@days
      while z < (pair+1)*@days
        if z != j
          d = noisy ? 0 : price(z)-prev
          d += 28 if !noisy && @moved[z]+6 >= step
          if d < best
            best = d
            count = 0
          if d == best
            count += 1
            choice = z if draw(count) == 0
        z += 1
      change(j,1)
    return 0 if choice < 0
    @weight[k] += 1 if !noisy && best > 0 && (k < @break || k >= @after)
    pair = choice / @days
    x = @chosen[pair]
    @moved[x] = step
    change(x,-1)
    change(choice,1)
    @chosen[pair] = choice
    0

  -> search(f,deadline)
    i = 0
    while i < @pairs
      @chosen[i] = i*@days+draw(@days)
      change(@chosen[i],1)
      i += 1
    best = 10000000
    prev = 0
    step = 1
    while step <= 18000000
      return nil if (step & 4095) == 0 && clock_ms() >= deadline
      cost = 4*@excess
      cost += @breaks-@limit if @breaks > @limit
      if cost == 0
        values = i8[f["nvars"]+1]
        i = 1
        while i <= @games
          values[i] = -1
          i += 1
        i = 0
        while i < @pairs
          values[@literal[@chosen[i]]] = 1
          i += 1
        return wassat_residual_model(f,values,deadline,131072)
      if cost < best || (cost == best && draw(19) == 0)
        if cost < best && env("WASSAT_PROFILE") == "1"
          wassat_prof_note("robin_flex step=[step] cost=[cost] breaks=[@breaks]")
        best = cost
        i = 0
        while i < @pairs
          @saved[i] = @chosen[i]
          i += 1
        prev = step
      elsif step-prev > 24000 && best <= 25
        i = 0
        while i < @pairs
          if @chosen[i] != @saved[i]
            change(@chosen[i],-1)
            @chosen[i] = @saved[i]
            change(@chosen[i],1)
          i += 1
        prev = step
      # Balance the cost of excess breaks against fixture conflicts.
      # Keep learning weights on hard rules between restorations.
      if step%700 == 0
        @light += 1 if @breaks > @limit+8 && @light < 22
        @light -= 1 if @breaks < @limit-1 && @light > 8
        i = @break
        while i < @after
          @weight[i] = @light
          i += 1
      if step%16000 == 0
        i = 0
        while i < @cap.size
          @weight[i] = (@weight[i]+14) / 2 if i < @break || i >= @after
          i += 1
      move(step)
      step += 1
    nil
