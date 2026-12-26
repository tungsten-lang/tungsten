# Calendar repair for double round robins. Choose balanced home/away
# patterns first, then move fixtures among their compatible dates.
# A mirrored return leg reverses both the dates and the venues.
# All inferred bounds are search hints. Only residual_model can
# accept a schedule, after checking the entire original formula.
use residual_model
use xorshift
use block_csp

-> wassat_robin_match(home, away, round, teams) (i64 i64 i64 i64) i64
  rank = home*(teams-1)+away ## i64
  rank -= 1 if away > home
  rank*2*(teams-1)+round+1

-> wassat_calendar_root(parent, x) (i32[] i64) i64
  while parent[x] != x
    parent[x] = parent[parent[x]]
    x = parent[x]
  x

use robin_flex

+ WassatCalendar
  -> new(@n)
    @m = @n-1
    @width = 2*@m
    @slots = @n*@m
    @games = @slots*@width
    @venues = @games+@n*@width
    @primary = @venues+2*@n*(@width-1)
    @first = i32[8193]
    @low = i32[8192]
    @high = i32[8192]
    @kind = i8[8192]
    @inputs = i32[262144]
    @length = 0
    @groups = @slots
    @weighted = false
    @patterns = i64[@n]
    @rng = i64[1]
    @rng[0] = 849

  -> draw(k) (i64) i64
    (wassat_xorshift32(@rng)*k) >> 32

  # Clause components are connected through auxiliary variables only.
  # For a negative totalizer, unused positive outputs below the forbidden
  # threshold estimate its capacity. A product AMO has no such outputs.
  -> read(lits, offs, lens, nc, nv) (i64[] i64[] i64[] i64 i64) bool
    return false if nv <= @primary || @slots >= @low.size
    parent = i32[nv+1]
    signs = i8[nv+1]
    heads = i32[nv+1]
    link = i32[nc]
    aux = i32[nc]
    unused = i32[nv+1]
    i = @primary+1
    while i <= nv
      parent[i] = i
      i += 1
    i = 0
    while i < nc
      pos = offs[i]; last = pos+lens[i]
      x = 0
      while pos < last
        lit = lits[pos]
        v = lit.abs
        pos += 1
        next if v <= @primary
        signs[v] |= lit > 0 ? 1 : 2
        if x == 0
          x = v
        else
          parent[wassat_calendar_root(parent,v)] = wassat_calendar_root(parent,x)
      aux[i] = x
      i += 1
    i = @primary+1
    while i <= nv
      if signs[i] == 1
        unused[wassat_calendar_root(parent,i)] += 1
      i += 1
    stamp = i32[@primary+1]
    i = nc
    while i > 0
      i -= 1
      if aux[i] > 0
        x = wassat_calendar_root(parent,aux[i])
        link[i] = heads[x]
        heads[x] = i+1
    i = 0
    while i < nc
      v = aux[i]
      x = v == 0 ? 0 : wassat_calendar_root(parent,v)
      if x == 0 || heads[x] == i+1
        return false unless component(lits,offs,lens,link,stamp,i,unused[x])
      i += 1
    @groups > @slots

  -> component(lits, offs, lens, link, stamp, head, cap) (i64[] i64[] i64[] i32[] i32[] i64 i64) bool
    i = head
    start = @length
    positive = false
    negative = false
    unit = false
    breaks = false
    venues = false
    while i >= 0
      pos = offs[i]; last = pos+lens[i]
      unit = true if lens[i] == 1
      while pos < last
        lit = lits[pos]; x = lit.abs
        pos += 1
        next if x > @primary
        venues = true if x > @games && x <= @venues
        breaks = true if x > @venues
        positive = true if lit > 0
        negative = true if lit < 0
        if stamp[x] != head+1
          return false if @length >= @inputs.size
          stamp[x] = head+1
          @inputs[@length] = x
          @length += 1
      i = link[i]-1
    count = @length-start
    @length = start
    return true if count == 0 || positive == negative
    return false if @groups >= @low.size
    kind = 0
    if venues
      # Mixed links define home and break flags. Pure venue rows
      # constrain the home patterns themselves, including fixed dates.
      kind = 3
      j = start
      while j < start+count
        return true if @inputs[j] <= @games || @inputs[j] > @venues
        j += 1
    elsif breaks
      kind = 1
      j = start
      while j < start+count
        return true if @inputs[j] <= @venues
        j += 1
    elsif negative && count == 2
      # Some AMO encodings also contain thousands of explicit pairs.
      # The fixture representation already excludes two dates of one
      # game and two games sharing a team on one date.
      x = @inputs[start]-1; y = @inputs[start+1]-1
      a = x / @width; b = y / @width
      if a == b
        @weighted = true
        return true
      if x%@width == y%@width
        u = a / @m; v = a%@m
        t = b / @m; w = b%@m
        v += 1 if v >= u
        w += 1 if w >= t
        return true if u == t || u == w || v == t || v == w
    elsif count == @width
      # Exclude ordinary exact-one rows. A joint home restriction
      # contains all home games of two teams on the same date.
      return true if positive
      a = @inputs[start]-1; b = -1
      j = start
      while j < start+count
        y = @inputs[j]-1
        return true if y%@width != a%@width
        if y / (@m*@width) != a / (@m*@width)
          b = y if b == -1
          return true if y / (@m*@width) != b / (@m*@width)
        j += 1
      return true if b < 0
      @inputs[start] = a+1
      @inputs[start+1] = b+1
      count = 2
      kind = 2
    elsif count == 3*@m && cap == 2
      # Three consecutive dates are scored directly on the patterns.
      return true
    @weighted = true if kind == 3
    @kind[@groups] = kind
    if positive
      @low[@groups] = unit && count > 1 ? 2 : 1
      @high[@groups] = count
    else
      @high[@groups] = count == 1 ? 0 : (cap > 0 ? cap : 1)
    @length = start+count
    @groups += 1
    @first[@groups] = @length
    true

  -> home(t, r) (i64 i64) i64
    if r < @m
      return (@patterns[t] >> r) & 1
    1-((@patterns[t] >> (@width-1-r)) & 1)

  -> penalty(k, count) (i64 i64) i64
    return @low[k]-count if count < @low[k]
    return count-@high[k] if count > @high[k]
    0

  # Each pair needs at least one date with opposite venues. Reward
  # extra choices so the later fixture search can move the game.
  -> score
    cost = 0
    t = 0
    while t < @n
      bits = @patterns[t]
      same = ((1 << (@m-1))-1) & (-1 ^ bits ^ (bits >> 1))
      cost += 8*wassat_block_pop64(same & (same >> 1))
      extra = (2*wassat_block_pop64(bits)-@m).abs-5
      cost += extra if extra > 0
      u = 0
      while u < t
        diff = wassat_block_pop64(bits ^ @patterns[u])
        cost += 3-diff if diff < 3
        u += 1
      t += 1
    k = @slots
    while k < @groups
      if @kind[k] != 0 || @low[k] != 0
        count = 0
        j = @first[k]
        while j < @first[k+1]
          x = @inputs[j]-1
          if @kind[k] == 3
            count += home((x-@games) / @width,x%@width)
          elsif @kind[k] == 1
            b = x-@venues
            team = b / (2*(@width-1))
            r = (b / 2)%(@width-1)+1
            count += 1 if home(team,r) == (b & 1) && home(team,r-1) == (b & 1)
          else
            team = x / (@m*@width)
            r = x%@width
            if home(team,r) == 1
              away = x / @width % @m
              away += 1 if away >= team
              count += 1 if @kind[k] == 2 || home(away,r) == 0
          j += 1
        d = penalty(k,count)
        cost += (@kind[k] == 1 && @first[k+1]-@first[k] > @width ? 2 : 3)*d
      k += 1
    cost

  # Swapping a contiguous interval between teams preserves the number
  # of home games on each date. Reheat periodically to escape plateaus.
  -> pattern(deadline) (i64) bool
    t = 0
    while t < @n
      @patterns[t] = (t < @n / 2 ? 0x55555555 : 0x2aaaaaaa) & ((1 << @m)-1)
      t += 1
    old = score
    i = 0
    while i < 250000
      return true if old == 0
      return false if (i & 511) == 0 && clock_ms() >= deadline
      a = draw(@n); b = draw(@n-1)
      b += 1 if b >= a
      len = draw(4) == 0 ? @m : 1+draw(6)
      r = draw(@m-len+1)
      mask = (((1 << len)-1) << r) & (@patterns[a] ^ @patterns[b])
      if mask != 0
        @patterns[a] ^= mask
        @patterns[b] ^= mask
        cur = score
        take = cur <= old
        unless take
          temp = ~2.0*(~1.0-(i%50000) / ~50000.0) ## f64
          take = wassat_xorshift32(@rng) < Math.exp((old-cur) / temp)*~4294967296.0
        if take
          old = cur
        else
          @patterns[a] ^= mask
          @patterns[b] ^= mask
      i += 1
    false

  # The first groups enforce at most one game per team per round.
  # Filling all pairs then gives exactly one. Index each directed game
  # by its extra restrictions to score a date change incrementally.
  -> prepare
    @rules = i32[@games+1]
    @rule_id = i32[@length+1]
    @next = i32[@length+1]
    k = 0
    while k < @slots
      @high[k] = 1
      k += 1
    while k < @groups
      if @kind[k] == 0
        j = @first[k]
        while j < @first[k+1]
          x = @inputs[j]
          @rule_id[j+1] = k
          @next[j+1] = @rules[x]
          @rules[x] = j+1
          j += 1
      k += 1
    @weight = i32[@groups]
    @counts = i32[@groups]
    @bad = i32[@groups+1]
    @index = i32[@groups]
    @marks = i32[@groups]
    @heads = i32[@groups]
    @epoch = 0
    pairs = @n*@n
    size = pairs*@m
    @chosen = i32[pairs]
    @options = i32[pairs]
    @alt = i32[size]
    @moved = i32[size]
    @ties = i32[size]
    @begin = i32[size+1]
    # A date touches two slots and the rules for both legs. Every
    # directed game appears in at most one such option per pattern.
    edges = 1+2*size+@length
    @group = i32[edges]
    @owner = i32[edges]
    @link = i32[edges]
    0

  -> touch(k, delta) (i64 i64) i64
    c = @counts[k]
    @counts[k] = c+delta
    if c+delta > @high[k] || c+delta < @low[k]
      if @index[k] == 0
        @nb += 1
        @bad[@nb] = k
        @index[k] = @nb
    elsif @index[k] != 0
      i = @index[k]
      @bad[i] = @bad[@nb]
      @index[@bad[i]] = i
      @index[k] = 0
      @nb -= 1
    0

  -> change(j, delta) (i64 i64) i64
    p = @begin[j]
    while p < @begin[j+1]
      touch(@group[p],delta)
      p += 1
    0

  -> price(j) (i64) i64
    d = 0
    p = @begin[j]
    while p < @begin[j+1]
      k = @group[p]
      if @counts[k] >= @high[k]
        d += @weight[k]
      elsif @counts[k] < @low[k]
        d -= @weight[k]
      p += 1
    d

  -> option(j, a, b, r) (i64 i64 i64 i64) bool
    @epoch += 1
    start = @tail
    @group[start] = a*@m+r
    @group[start+1] = b*@m+r
    end_pos = start+2
    leg = 0
    while leg < 2
      x = leg == 0 ? wassat_robin_match(a,b,r,@n) : wassat_robin_match(b,a,@width-1-r,@n)
      i = @rules[x]
      while i > 0
        k = @rule_id[i]
        # Conservatively skip dates spending two units of one limit.
        return false if @high[k] == 0 || @marks[k] == @epoch
        @marks[k] = @epoch
        @group[end_pos] = k
        end_pos += 1
        i = @next[i]
      leg += 1
    @begin[j] = start
    @begin[j+1] = end_pos
    @moved[j] = -10
    while @tail < end_pos
      k = @group[@tail]
      @owner[@tail] = j
      @link[@tail] = @heads[k]
      @heads[k] = @tail
      @tail += 1
    true

  -> initialize_games
    @tail = 1
    @nb = 0
    k = 0
    while k < @groups
      @heads[k] = 0
      @index[k] = 0
      @counts[k] = 0
      @weight[k] = @low[k] > 0 ? 3 : 1
      @weight[k] *= 8 if @weighted
      touch(k,0) if @kind[k] == 0
      k += 1
    t = 1
    while t < @n
      u = 0
      while u < t
        pair = t*@n+u
        base = pair*@m
        n = 0
        r = 0
        while r < @m
          if home(t,r) != home(u,r)
            a = home(t,r) == 1 ? t : u
            if option(base+r,a,t+u-a,r)
              @alt[base+n] = base+r
              n += 1
          r += 1
        return false if n == 0
        @options[pair] = n
        j = @alt[base+draw(n)]
        @chosen[pair] = j
        change(j,1)
        u += 1
      t += 1
    true

  # Move a fixture out of an overfull group or into a deficient one.
  # Temporarily removing the old date accounts for shared restrictions.
  -> move(step) (i64) bool
    k = @bad[1+draw(@nb)]
    p = @heads[k]
    return false if p == 0
    # Tight calendars can spend most moves trading the same conflicts.
    # Increase the cost of a stuck rule and periodically decay it toward
    # the baseline. Retain faster restarts for ordinary fixture rows.
    if @weighted && step > 0 && step%12000 == 0
      i = 0
      while i < @groups
        @weight[i] = (@weight[i]+(@low[i] > 0 ? 24 : 8)) >> 1
        i += 1
    noisy = draw(1000) < (@weighted ? 12 : 130)
    best = 1000000
    count = 0
    while p != 0
      j = @owner[p]
      p = @link[p]
      pair = j / @m
      x = @chosen[pair]
      if @counts[k] < @low[k]
        next if x == j
      else
        next if x != j
      change(x,-1)
      prev = price(x)
      i = pair*@m
      last = i+@options[pair]
      while i < last
        y = @alt[i]
        i += 1
        next if y == x || (x != j && y != j)
        d = noisy ? 0 : price(y)-prev
        d += (@weighted ? 30 : 4) if !noisy && @moved[y]+7 >= step
        if d < best
          best = d
          count = 0
        if d == best
          @ties[count] = y
          count += 1
      change(x,1)
    if @weighted && best >= 0 && !noisy && count > 0
      @weight[k] += 1
    return true if count == 0
    y = @ties[draw(count)]
    pair = y / @m
    x = @chosen[pair]
    @moved[x] = step
    change(x,-1)
    change(y,1)
    @chosen[pair] = y
    true

  -> fixtures(values) (i8[]) i64
    t = 1
    while t < @n
      u = 0
      while u < t
        r = @chosen[t*@n+u]%@m
        a = home(t,r) == 1 ? t : u
        b = t+u-a
        values[wassat_robin_match(a,b,r,@n)] = 1
        values[wassat_robin_match(b,a,@width-1-r,@n)] = 1
        u += 1
      t += 1
    0

  -> search(f, deadline)
    return nil unless read(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],f["nvars"])
    if @weighted
      flex = WassatFlexCalendar.new(@n)
      if flex.setup(@groups,@first,@inputs,@kind,@low,@high)
        result = flex.search(f,deadline)
        return result if result != nil
    prepare
    i = 0
    while i < 500 && clock_ms() < deadline
      i += 1
      next unless pattern(deadline) && initialize_games
      step = 0
      best = @nb
      limit = @weighted ? 3200000 : 500000
      while step < limit && @nb > 0
        return nil if (step & 4095) == 0 && clock_ms() >= deadline
        break unless move(step)
        step += 1
        best = @nb if @nb < best
      if env("WASSAT_PROFILE") == "1"
        wassat_prof_note("robin_calendar attempt=[i] groups=[@groups] steps=[step] remaining=[@nb] best=[best]")
      if @nb == 0
        values = i8[f["nvars"]+1]
        x = 1
        while x <= @games
          values[x] = -1
          x += 1
        fixtures(values)
        result = wassat_residual_model(f,values,deadline,131072)
        return result if result != nil
    nil
