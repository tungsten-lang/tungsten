# Prove all-different filtering by counting the possible hits on a
# closed alternating component. Reuse unconditional counting lemmas
# across branches and keep the guarded steps in depth-first order.
use slot_matching
use hall_drat

+ WassatSlotDRAT
  -> new(formula, @out, @deadline)
    @one = formula["nvars"]+1
    @last = @one
    @tree = nil

  -> prove(@lits,@offs,@lens,@head,@links,@sign,@trail,@st,@n,@starts,@order,first,link,yes,no)
    @owner = i32[@n]; @seen = i32[@n]; @reach = i64[2*@n]
    @guard = []
    @covers = {}
    @sets = []
    @tests = []
    @code = nil
    @cells = nil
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
    if @tree != nil
      return false unless prove_selected_rows
      @tree.flush
      @out.flush
      raise "cannot mark slot tree" unless wassat_append_text(@out.path,"c wassat tree\n")
      raise "cannot append slot tree" unless ccall("__w_append_file_to",@out.path,@out.segment)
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

  # Each cell represents the remaining hits of one row and slot.
  # Every two live hits in a column force opposite values on a
  # shared pin. Resolve each disjunction against those exclusions.
  -> choices(rows, slots)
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
    matrix

  # Give each distinct row set a code. At a leaf use the rows
  # of the failed augment. At an internal node select the first
  # tight set violated by an outside hit, then the chosen child.
  -> label(rows)
    key = rows.sort.join(",")
    return @covers[key] if @covers.has_key?(key)
    k = @sets.size; bits = []; i = 0
    while i < 12
      bits.push((k & (1 << i)) != 0 ? @one : 0-@one)
      i += 1
    @sets.push(rows)
    @covers[key] = bits
    bits

  # A child that closes by ordinary propagation needs no counter.
  # Otherwise a fresh mux for each differing bit selects its label.
  -> pick(x,a,b)
    return a if b == nil
    return b if a == nil
    bits = []; i = 0
    while i < a.size
      y = a[i]; n = b[i]; i += 1
      if y == n
        bits.push(y)
      elsif y.abs == @one && n.abs == @one
        bits.push(y == @one ? x : 0-x)
      else
        @last += 1; z = @last
        @out.clause(z,0-x,0-y) if y != 0-@one
        @out.clause(z,x,0-n) if n != 0-@one
        @out.clause(0-z,0-x,y) if y != @one
        @out.clause(0-z,x,n) if n != @one
        bits.push(z)
    bits

  -> prove_selected_rows
    return true if @code == nil
    members = []; i = 0
    while i < @n
      members.push([]); i += 1
    k = 0
    @sets.each -> (rows)
      wrong = []; i = 0
      @code.each -> (x)
        wrong.push((k & (1 << i)) != 0 ? 0-x : x)
        i += 1
      flag = 0-cell(wrong)
      rows.each -> (r) members[r].push(flag)
      k += 1
    # An unselected row takes its private dummy column. A selected
    # row must take a real slot, and the original exclusions still
    # prevent two selected rows from occupying the same slot.
    used = []; r = 0
    while r < @n
      used.push(r) unless members[r].empty?
      r += 1
    matrix = []; selected = i32[@n]
    used.each -> (a)
      active = cell(members[a]); line = []
      selected[a] = active
      @cells[a].each -> (x)
        line.push(x == 0-@one ? x : 0-cell([0-x,0-active]))
      used.each -> (j) line.push(j == a ? 0-active : 0-@one)
      matrix.push(line)
    counter = WassatHallDRAT.new(@out,@last,@one,@deadline)
    occupied = counter.occupancy(matrix)
    return false if occupied == nil
    # A slot already taken by a selected row cannot admit any hit
    # of an unselected row. The original exclusions prove this even
    # before the branch determines which rows are selected.
    r = 0
    while r < @n
      s = 0; active = selected[r] == 0 ? 0-@one : selected[r]
      while s < @n
        x = @cells[r][s]
        @out.clause(0-x,active,0-occupied[s]) if x != 0-@one
        s += 1
      r += 1
    true

  -> count(rows, slots)
    return false if clock_ms() >= @deadline
    return true if slots.empty?
    if @cells != nil
      @code = label(rows)
      # The selector has twelve bits. The disjunction of membership
      # flags must also fit the writer's clause buffer on small inputs.
      return @sets.size <= 4096 && @sets.size <= @one
    matrix = choices(rows,slots)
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
    forbidden = []
    slots.each -> (col)
      a = 0
      while a < @n
        unless reachable(b,a)
          v = @starts[a]+col
          while v < @starts[a+1]
            if @sign[v] >= 0
              if @tree == nil
                @out.row(@guard,0-v)
              else
                forbidden.push(v)
              @sign[v] = -1 if prune && @sign[v] == 0
            v += @n
        a += 1
    if !forbidden.empty?
      # Under the first violated exclusion the selector picks exactly
      # these rows. The counter forces every one of their slots full,
      # contradicting the disjunction of possible outside hits.
      test = cell(forbidden)
      @tests.push([test,@code])
      @tree.row(@guard+[0-test])
    true

  -> search(depth)
    start = @tests.size
    @code = nil
    ok = node(depth)
    while @tests.size > start
      test = @tests.pop
      @code = pick(test[0],test[1],@code)
    ok

  -> node(depth)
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
    # Freeze the root domains only after unconditional filtering.
    # On small matrices it is cheaper to count just the live cells.
    if depth == 0 && @n >= 16
      ids = []; j = 0
      while j < @n
        ids.push(j); j += 1
      @cells = choices(ids,ids)
      # Write the proof of the selector and its counter before using
      # them to check branch implications in depth-first order.
      @tree = WassatProjectedDRAT.new(@out.segment,nil,@one)
    mark = @st[1]; total = @n; pivot = 0
    if depth > 0
      j = 0
      while j < @order.size && @sign[@order[j]] != 0
        j += 1
      return false if j == @order.size
      pivot = @order[j]; total = 2
    branches = []
    i = 0
    while i < total
      p = depth == 0 ? i+1 : (i == 0 ? pivot : 0-pivot)
      if depth > 0 || @sign[p] >= 0
        rc = 0
        if depth > 0 || @sign[p] == 0
          rc = wassat_slot_set(@lits,@offs,@lens,@head,@links,@sign,@trail,@st,p)
        @code = nil
        @guard.push(0-p)
        return false unless rc == -1 || (rc == 0 && search(depth+1))
        if @tree == nil
          @out.row(@guard)
        else
          branches.push([p,@code])
          @tree.row(@guard)
        @guard.pop
        wassat_slot_undo(@sign,@trail,@st,mark)
      i += 1
    @code = nil
    while !branches.empty?
      pair = branches.pop
      @code = pick(pair[0],pair[1],@code)
    true
