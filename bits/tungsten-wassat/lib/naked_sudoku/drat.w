# Convert an order-encoded naked-single derivation to ASCII DRAT.
# Every digit is named by its position around the first placement.
# The names are fresh Boolean variables. No input symmetry is assumed.
use ../naked_sudoku
use ../projection

+ WassatNakedSudoku
  -> fresh
    @last += 1
    @last

  -> slot(t, c, d)
    (t*@cells+c)*@n+d

  -> filled(t, c)
    0-@x0end-1-@n*((t-1)*@cells+c)

  -> actual(t, c, d)
    @raw[slot(@clues[c] == 0 ? t : 0, c, d)]

  # x=d is the conjunction of adjacent order thresholds. At boundaries
  # a single existing literal suffices. Add coverage by unit propagation.
  -> order(t, c)
    start = t == 0 ? @clues[c]-1 : 0-filled(t,c)
    row = []; d = 0
    row.push(start) if t > 0
    while d < @n
      lo = 0-start-d; hi = start+d+1
      if d == 0 && t == 0
        x = hi
      elsif d == @n-1
        x = lo
      else
        x = fresh
        @out.clause(-x, lo); @out.clause(-x, hi)
        @out.clause(x, -lo, -hi)
      @raw[slot(t,c,d)] = x
      if t > 0 && (t > 1 || @clues[c] != 0)
        old = @raw[slot(t-1,c,d)]
        @out.clause(-old, x)
        @out.clause(-x, old) if @clues[c] != 0
      row.push(x); d += 1
    @out.row(row)
    @out.clause(0-filled(t-1,c),filled(t,c)) if t > 1 && @clues[c] == 0

  # A reason for eliminating a digit must contain a peer with that
  # digit. Resolve each disjunct of the covering input clause separately
  # since a negated two-threshold conjunction need not propagate.
  -> peer_reason(t, c, d, k, z)
    begin_query
    row = [0-z]
    @neighbors[c].each -> (v)
      if (t > 0 || @clues[v] != 0) && rule_member(c,v,k)
        value_term(t,v,d+1)
        row.push(actual(t,v,d))
    @kernel_state[10] = @nt
    p = @ofirst[li(0-z)]-1
    while p >= 0
      ci = @oci[p]; o = @offs[ci]; j = 0; ok = true
      while ok && j < @lens[ci]
        x = @lits[o+j]; j += 1
        if x != 0-z
          ok = wassat_naked_k_covers(@kernel_state, @meta, @stop, @lits, @offs, @lens, @domain, @ofirst, @onext, @bfirst, @bnext, @oci, @ta, @tb, @ts, x)
      if ok
        j = 0
        while j < @lens[ci]
          x = @lits[o+j]; j += 1
          @out.row(row, 0-x) if x != 0-z
        @out.row(row)
        return true
      p = @onext[p]-1
    false

  -> raw_cell(t, c)
    given = @clues[c] != 0
    d = 0
    while d < @n
      yy = y(t,c,d)
      if t > 0 || given
        x = actual(t,c,d)
        @out.clause(-x, yy)
      if !given
        k = 1
        while k < 4
          return false unless peer_reason(t,c,d,k,@rules[4*(yy-@ystart)+k])
          k += 1
        row = [yy]
        row.push(filled(t,c)) if t > 0
        @neighbors[c].each -> (v)
          if t > 0 || @clues[v] != 0
            x = actual(t,v,d)
            @out.clause(-yy,-x)
            row.push(x)
        if t > 0
          @out.clause(0-@rules[4*(yy-@ystart)],filled(t,c))
          @out.row(row,0-y(t-1,c,d))
        @out.row(row)
      d += 1
    if t > 0 && !given
      p = filled(t,c); d = 0
      while d < @n
        x = actual(t,c,d); j = 0
        while j < @n
          @out.clause(-x, 0-y(t-1,c,j)) if d != j
          j += 1
        @out.clause(-p, 0-y(t-1,c,d), x)
        d += 1
    true

  -> too_few(matrix, guard)
    @last = @out.pigeonhole(matrix,guard,@last)

  -> start_cells
    @anchors = []; first = -1
    @empty_cells.each -> (c)
      return false if poll
      given = []
      @neighbors[c].each -> (v)
        given.push(v) if @clues[v] != 0
      holes = given + [c]
      return false if holes.size > @n
      guard = 0-filled(1,c); q = []; d = 0
      while d < @n
        row = holes.map -> (v) actual(1,v,d)
        @out.row(row,guard)
        q.push(row) if d <= holes.size
        d += 1
      if holes.size == @n
        return false if first >= 0
        first = c; @anchors = holes
      else
        too_few(q,[guard])
    # At least one non-clue was filled. Otherwise all candidates at
    # the first transition would have been unchanged.
    return true if first < 0
    @out.clause(filled(1,first))
    d = 0
    while d < @n
      @out.row(@anchors.map -> (v) actual(1,v,d))
      d += 1
    # If two columns shared a digit, the n-1 remaining digits would
    # have to fit in just n-2 columns. The remaining matrix uses only
    # variables already in the first-step coverage proof.
    i = 0
    while i < @n
      j = 0
      while j < i
        d = 0
        while d < @n
          a = @anchors[i]; b = @anchors[j]
          guard = [0-actual(1,a,d), 0-actual(1,b,d)]
          if @neighbors[a].include?(b)
            @out.row(guard)
          else
            q = []; e = 0
            while e < @n
              if e != d
                row = []
                @anchors.each -> (v)
                  row.push(actual(1,v,e)) if v != a && v != b
                q.push(row)
              e += 1
            too_few(q, guard)
          d += 1
        j += 1
      i += 1
    true
  -> anchor(i, d)
    actual(1,@anchors[i],d)

  # A real placement cannot vanish or change its value. Use one
  # representative at the end of the prefix for each cell and digit.
  -> endpoint(c, i)
    @named[c*@n+i]

  -> final_board
    c = 0
    while c < @cells
      row = []; i = 0
      while i < @n
        x = fresh; @named[c*@n+i] = x; row.push(x)
        d = 0
        while d < @n
          a = anchor(i,d); b = actual(@horizon,c,d)
          if a != b
            @out.clause(-x,-a,b); @out.clause(x,-a,-b)
          else
            @out.clause(x,-a)
          d += 1
        @project.add([x]) if @anchors[i] == c
        j = 0
        while j < i
          by_digit(i, [-x,0-endpoint(c,j)])
          j += 1
        @neighbors[c].each -> (v)
          by_digit(i, [-x,0-endpoint(v,i)]) if v < c
        i += 1
      if @clues[c] != 0
        d = 0
        while d < @n
          @out.row(row,0-actual(@horizon,c,d))
          d += 1
        @project.add(row)
      c += 1

  -> by_digit(i, row)
    d = 0
    while d < @n
      @out.row(row,0-anchor(i,d))
      d += 1
    @project.add(row)

  -> disjunction(row)
    z = fresh
    @out.row(row,0-z)
    row.each -> (x) @out.clause(z,0-x)
    z

  # At a progress step either the board is full or a new cell is filled.
  # If nothing is new, every elimination at this stage was already
  # justified before the step. Both orientations of a difference fail.
  -> progress(t)
    w = @progress[t]; o = @offs[w]; count = @lens[w]-1
    g = 0-@lits[o+count]; h = @lits[@offs[w-1]+1]
    moves = []
    @empty_cells.each -> (c)
      p = filled(t,c)
      if t == 1
        z = p
      else
        prev = filled(t-1,c); z = fresh
        @out.clause(-z,p); @out.clause(-z,-prev); @out.clause(z,-p,prev)
      moves.push(z); @moves[t*@cells+c] = z
    any = disjunction(moves)
    if t > 1
      @empty_cells.each -> (c)
        d = 0
        while d < @n
          x = actual(t,c,d); prev = actual(t-1,c,d)
          # A placed value in this step is the old value or new.
          j = 0
          while j < @n
            @out.clause(-x,0-actual(t-1,c,j)) if d != j
            j += 1
          @out.clause(any,-x,prev)
          d += 1
    j = 0
    while j < count
      diff = @lits[o+j]; pos = w+1+5*j
      b = @lits[@offs[pos]+1]
      old = @lits[@offs[pos+1]]; cur = old+@cells*@n
      @out.clause(-g,-diff,-b)
      @out.clause(-g,-diff,old); @out.clause(-g,-diff,-cur)
      if t > 1
        c = (old-@ystart)%@cells; d = ((old-@ystart)/@cells)%@n
        # If previously filled, the candidate must be the old digit.
        self_rule = @rules[4*(cur-@ystart)]
        @out.row([any,0-old,0-self_rule,0-filled(t-1,c)])
        @out.clause(any,0-old,0-self_rule)
      @out.clause(-g,-diff,any)
      j += 1
    @out.clause(-g,any)
    @out.row(moves,h)
    @out.clause(any) if t == 1
    true

  # If c is the first placement outside the set, c and its peers in
  # the set must cover all digits. Cache this condition by its exact
  # neighborhood. The sets are search proposals, never axioms.
  -> coverage(c, inside)
    sites = [c]
    @neighbors[c].each -> (v)
      sites.push(v) if inside[v] != 0
    key = sites.join(",")
    return @cache[key] if @cache.has_key?(key)
    covers = []; matrix = []; d = 0
    while d < @n
      digits = sites.map -> (v) actual(@horizon,v,d)
      covers.push(disjunction(digits))
      matrix.push(digits) if d <= sites.size
      d += 1
    guard = covers.map -> (e) 0-e
    guard.push(0-filled(@horizon,c))
    hit = 0-disjunction(guard)
    if sites.size < @n
      too_few(matrix,[0-hit])
    else
      possible = [0-hit]; i = 0
      while i < @n
        row = [0-hit]
        sites.each -> (v) row.push(endpoint(v,i))
        by_digit(i,row)
        possible.push(endpoint(c,i)); i += 1
      d = 0
      while d < @n
        @out.row(possible,0-actual(@horizon,c,d))
        d += 1
      @project.add(possible)
    entry = [hit,covers,sites.size >= @n]
    @cache[key] = entry
    entry

  # A set of k non-clues cannot accommodate k+1 distinct moves. Induct
  # over the prefix until a first exit, then discharge the alternative
  # of no exit with a guarded pigeonhole proof.
  -> cut(inside, k)
    candidates = []; outside = []; data = []
    @empty_cells.each -> (c)
      if inside[c] == 0
        e = coverage(c,inside)
        outside.push(c); data.push(e)
        candidates.push(e[0]) if e[2]
    return false if outside.empty?
    exit_gate = disjunction(candidates)
    escaped = 0; t = 1
    while t <= k+1
      return false if poll
      row = []; j = 0
      while j < outside.size
        c = outside[j]; p = filled(t,c); e = data[j]
        row.push(p); d = 0
        while d < @n
          @out.clause(e[1][d],-p,escaped)
          d += 1
        @out.clause(e[0],-p,escaped)
        j += 1
      next_gate = disjunction(row)
      @out.clause(exit_gate,-next_gate)
      escaped = next_gate; t += 1
    matrix = []; t = 1
    while t <= k+1
      row = []
      @empty_cells.each -> (c)
        if inside[c] != 0
          x = @moves[t*@cells+c]
          row.push(x)
          matrix.each -> (prior) @out.clause(-x,0-prior[row.size-1])
      @out.row(row,escaped)
      matrix.push(row); t += 1
    too_few(matrix,[escaped])
    @project.add(candidates)
    @closed = candidates.empty?
    true

  # Obtain the next violated cut from a tentative final board. Greedily
  # close under every placement supported by its earlier neighbors.
  -> separate
    v = 0; inside = i8[@cells]; color = i64[@cells]
    while v < @cells
      inside[v] = 1 if @clues[v] != 0
      i = 0
      while i < @n
        color[v] = 1 << i if @project.positive(endpoint(v,i))
        i += 1
      v += 1
    k = 0; changed = true
    while changed
      changed = false
      @empty_cells.each -> (c)
        if inside[c] == 0 && color[c] != 0
          mask = color[c]
          @neighbors[c].each -> (u)
            mask |= color[u] if inside[u] != 0
          if mask == (1 << @n)-1
            inside[c] = 1; k += 1; changed = true
            return false if k >= @horizon
    return false if k == 0
    cut(inside,k)

  -> drat(writer)
    return false unless check
    @out = writer; @last = @nv; @raw = i64[@ny]; @closed = false
    @neighbors = []; @empty_cells = []; @progress = i64[@steps+1]
    @moves = i64[(@steps+1)*@cells]
    # A closure cut needs one more transition than the number of
    # reachable non-clues. A second round covers longer chains.
    @horizon = @steps < 2*@n ? @steps : 2*@n
    w = 0
    while w < @steps
      ci = @wide[w]
      old = @lits[@offs[ci+2]]
      @progress[1+(old-@ystart)/(@n*@cells)] = ci
      w += 1
    c = 0
    while c < @cells
      peers = []; v = 0
      while v < @cells
        peers.push(v) if rule_member(c,v,1) || rule_member(c,v,2) || rule_member(c,v,3)
        v += 1
      @empty_cells.push(c) if @clues[c] == 0
      @neighbors.push(peers); c += 1
    t = 0
    while t <= @horizon
      c = 0
      while c < @cells
        order(t,c) if t > 0 || @clues[c] != 0
        c += 1
      c = 0
      while c < @cells
        return false if poll || !raw_cell(t,c)
        c += 1
      progress(t) if t > 0
      t += 1
    return false unless start_cells
    if @anchors.empty?
      @out.clause()
      return true
    @project = WassatProjection.new(@out,@last+2000000)
    @named = i64[@cells*@n]; @cache = {}
    final_board
    i = 0
    while i < 64 && !poll
      status = @project.probe
      return @project.solve(@deadline,50000) if status == -1
      return false if status != 1 || !separate
      return true if @closed
      i += 1
    false
