# Prove all-different filtering by counting the possible hits on a
# closed alternating component. Each implication is relative to the
# current branch. Only definitions and exclusions are shared globally.
use slot_matching
use hall_drat

+ WassatSlotDRAT
  -> new(formula, @out, @deadline)
    @one = formula["nvars"]+1
    @last = @one

  -> prove(@lits,@offs,@lens,@head,@links,@sign,@trail,@st,@n,@starts,@order,first,link,yes,no)
    @owner = i32[@n]; @seen = i32[@n]; @reach = i64[2*@n]
    @guard = []
    @out.clause(@one)
    # The root trail includes failed probes in discovery order.
    i = 0
    while i < @st[1]
      @out.clause(@trail[i])
      i += 1
    v = 1
    while v < first.size
      id = first[v]
      while id > 0
        hit = 1+(id-1)/60
        mask = 1 << ((id-1)%60)
        while hit < @starts[@n]
          if @sign[hit] >= 0
            @out.clause(0-hit,v) if (yes[hit] & mask) != 0
            @out.clause(0-hit,0-v) if (no[hit] & mask) != 0
          hit += @n
        id = link[id]
      v += 1
    return false unless search(0)
    @out.clause
    true

  -> reachable(a,b)
    (@reach[2*a+b/60] & (1 << (b%60))) != 0

  -> cell(xs)
    return 0-@one if xs.empty?
    return xs[0] if xs.size == 1
    @last += 1; z = @last
    @out.row(xs,0-z)
    xs.each -> (x) @out.clause(z,0-x)
    z

  # Every two live hits in a column force opposite values on a
  # shared pin. Resolve each disjunction against those exclusions.
  -> count(rows, slots)
    return false if clock_ms() >= @deadline
    return true if slots.empty?
    matrix = []
    rows.each -> (r)
      line = []; j = 0
      slots.each -> (s)
        xs = []; hit = @starts[r]+s
        while hit < @starts[r+1]
          xs.push(hit) if @sign[hit] >= 0
          hit += @n
        z = cell(xs)
        if !xs.empty?
          matrix.each -> (prev)
            y = prev[j]
            if y != 0-@one
              xs.each -> (x) @out.clause(0-x,0-y)
              @out.clause(0-z,0-y) if xs.size > 1
        line.push(z); j += 1
      matrix.push(line)
    counter = WassatHallDRAT.new(@out,@last,@one,@deadline,@guard)
    ok = rows.size > slots.size ? counter.count(matrix) : counter.saturate(matrix)
    @last = counter.last
    ok

  # An unsuccessful augment reached one more row than free choices.
  # Its stamp marks precisely the slots searched in the last call.
  -> deficit(matched)
    rows = [matched]; slots = []; s = 0
    while s < @n
      if @seen[s] == matched+1
        slots.push(s)
        rows.push(@owner[s]-1)
      s += 1
    count(rows,slots)

  # Re-expose all hits removed by this particular pass. Prove a tight
  # set for each affected slot, then forbid outsiders on all its slots.
  -> filtered(mark, ok)
    i = mark
    while i < @st[1]
      @sign[0-@trail[i]] = 0
      i += 1
    if !ok
      # A positive hit would consume a slot of a tight set from outside.
      a = 0
      while a < @n
        v = @starts[a]
        while v < @starts[a+1]
          b = @owner[(v-1)%@n]-1
          return tight(b,false) if @sign[v] > 0 && !reachable(b,a)
          v += 1
        a += 1
      return false
    i = mark
    while i < @st[1]
      v = 0-@trail[i]
      if @sign[v] == 0
        return false unless tight(@owner[(v-1)%@n]-1)
        return false if @sign[v] != -1
      i += 1
    true

  -> tight(b, prune = true)
    rows = []; slots = []; s = 0
    while s < @n
      r = @owner[s]-1
      if reachable(b,r)
        slots.push(s); rows.push(r)
      s += 1
    return false unless count(rows,slots)
    slots.each -> (col)
      a = 0
      while a < @n
        unless reachable(b,a)
          v = @starts[a]+col
          while v < @starts[a+1]
            if @sign[v] >= 0
              @out.row(@guard,0-v)
              @sign[v] = -1 if prune && @sign[v] == 0
            v += @n
        a += 1
    true

  -> search(depth)
    return false if depth > 128 || clock_ms() >= @deadline
    while true
      mark = @st[1]
      ok = wassat_slot_filter(@n,@starts,@sign,@trail,@st,@owner,@seen,@reach)
      if !ok
        matched = 0; j = 0
        while j < @n
          matched += 1 if @owner[j] != 0
          j += 1
        return deficit(matched) if matched < @n
      break if ok && mark == @st[1]
      return false unless filtered(mark,ok)
      return true unless ok
      rc = wassat_flat_lucky_prop(@lits,@offs,@lens,@head,@links,@sign,@trail,@st)
      return rc == -1 if rc != 0
    mark = @st[1]; total = @n; pivot = 0
    if depth > 0
      j = 0
      while j < @order.size && @sign[@order[j]] != 0
        j += 1
      return false if j == @order.size
      pivot = @order[j]; total = 2
    i = 0
    while i < total
      p = depth == 0 ? i+1 : (i == 0 ? pivot : 0-pivot)
      if depth > 0 || @sign[p] >= 0
        rc = 0
        if depth > 0 || @sign[p] == 0
          rc = wassat_slot_set(@lits,@offs,@lens,@head,@links,@sign,@trail,@st,p)
        @guard.push(0-p)
        return false unless rc == -1 || (rc == 0 && search(depth+1))
        @out.row(@guard)
        @guard.pop
        wassat_slot_undo(@sign,@trail,@st,mark)
      i += 1
    true
