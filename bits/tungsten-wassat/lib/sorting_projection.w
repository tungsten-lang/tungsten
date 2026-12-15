# Check a proposed comparator interpretation against the actual clauses.
# Selector exclusion is checked by sorting_decode. For every test and every
# bit on a wire, retain literals forced whenever the bit has that value.
# Consider all ways to drive the wire, propagate each set of hypotheses,
# discard contradictions and intersect the remaining consequences.
use sorting_decode

+ WassatSortingProjection
  -> new(f, m, @deadline, @work)
    @n = m[0]; @depth = m[1]; @controls = m[2]
    @nv = f["nvars"]; @nc = f["flat_ncl"]
    @head = i32[1<<@n]; @next = i32[@nc+1]; @seen = i32[@nv+1]
    @probe = 0; @trail = i32[@nv+1]; @val = i8[@nv+1]; @top = 0
    @first = i32[2*@nv+1]
    # Bound scratch space for a single test. An exhausted bound declines
    # the reduction, as does any feasible inversion at the output.
    @limit = 262144
    @link = i32[@limit]; @clause = i32[@limit]; @literal = i32[@limit]
    @count = i32[@limit]; @begin = i32[@limit]
    @length = i32[@limit]; @hits = i32[@limit]
    @used = 0; @size = 0; @touched = 0
    # Keeping fewer implications is safe. -1 denotes an impossible value,
    # while zero means that no shared consequence is known for that value.
    @stride = 512; @base = 0
    @known = i32[4*@n*@stride]; @len = i32[4*@n]

  -> index(ls, cs, cl, owners) (i64[] i64[] i64[] i32[]) bool
    c = @nc
    while c > 0
      c -= 1
      return false if (c & 8191) == 0 && clock_ms() >= @deadline
      p = cs[c]; end_at = p+cl[c]
      label = 0
      while p < end_at
        label = owners[wassat_sorting_abs(ls[p])]
        break if label != 0
        p += 1
      @next[c+1] = @head[label]; @head[label] = c+1
    true

  # Each test gets its signal clauses and the shared clauses over its
  # vocabulary and the selectors. No propagation assumes a gate definition.
  -> load(ls, cs, cl, x) (i64[] i64[] i64[] i64) bool
    while @used > 0
      @first[@literal[@used]+@nv] = 0
      @used -= 1
    @size = 0; @probe += 1
    group = x
    while true
      c = @head[group]
      while c > 0
        id = c-1; c = @next[c]
        length = cl[id]
        return false if length < 2 || length >= @limit
        start = cs[id]; end_at = start+length
        p = start
        while p < end_at
          v = wassat_sorting_abs(ls[p])
          break if group == 0 && v > @controls && @seen[v] != @probe
          @seen[v] = @probe
          p += 1
        next if p < end_at
        return false if @used+length >= @limit
        @begin[@size] = @used+1; @length[@size] = length
        p = start
        while p < end_at
          @used += 1; key = @nv+ls[p]
          @link[@used] = @first[key]; @first[key] = @used
          @literal[@used] = ls[p]; @clause[@used] = @size
          p += 1
        @size += 1
      break if group == 0
      group = 0
    true

  -> put(lit) (i64) bool
    v = wassat_sorting_abs(lit); sign = lit < 0 ? -1 : 1
    return @val[v] == sign if @val[v] != 0
    @val[v] = sign; @trail[@top] = lit; @top += 1
    true

  -> propagate
    @work[2] += 1
    t = 0
    while t < @top
      p = @first[@nv-@trail[t]]; t += 1
      while p > 0
        c = @clause[p]; p = @link[p]
        if @count[c] == 0
          @hits[@touched] = c; @touched += 1
        @count[c] += 1
        next if @count[c]+1 < @length[c]
        # All but at most one literal have already been falsified.
        j = @begin[c]; stop_at = j+@length[c]
        while j < stop_at
          x = @literal[j]; sign = x < 0 ? -1 : 1
          break if @val[wassat_sorting_abs(x)] != -sign
          j += 1
        return false if j == stop_at || !self.put(@literal[j])
    true

  -> undo
    while @touched > 0
      @touched -= 1; @count[@hits[@touched]] = 0
    while @top > 0
      @top -= 1; @val[wassat_sorting_abs(@trail[@top])] = 0
    0

  -> assume_bit(i, b) (i64 i64) bool
    id = @base+2*i+b
    return false if @len[id] < 0
    j = 0
    while j < @len[id]
      return false unless self.put(@known[id*@stride+j])
      j += 1
    true

  -> merge(i, b) (i64 i64) i64
    id = 2*@n-@base+2*i+b; p = id*@stride
    used = 0
    if @len[id] < 0
      while used < @top && used < @stride
        @known[p+used] = @trail[used]; used += 1
    else
      j = 0
      while j < @len[id]
        x = @known[p+j]; sign = x < 0 ? -1 : 1
        if @val[wassat_sorting_abs(x)] == sign
          @known[p+used] = x; used += 1
        j += 1
    @len[id] = used
    0

  -> test(allowed, x) (i32[] i64) bool
    lo = 0; hi = @n
    while lo < @n && (x & (1<<lo)) == 0
      lo += 1
    while hi > lo && (x & (1<<(hi-1))) != 0
      hi -= 1
    return true if hi == lo
    @base = 0; zeros = @n; i = 0
    while i < @n
      a = (x>>i)&1; zeros -= a
      @len[2*i+a] = 0; @len[2*i+1-a] = -1; i += 1
    t = 0
    while t < @depth
      return false if clock_ms() >= @deadline
      j = 2*@n-@base
      while j < 4*@n-@base
        @len[j] = -1; j += 1
      i = lo
      while i < hi
        off = (t*@n+i)*@n
        a = 0
        while a < 2
          if @len[@base+2*i+a] >= 0
            idle = true; j = 0
            while j < @n
              s = allowed[off+j]
              idle = false if s > 0 && !self.put(-s)
              j += 1
            self.merge(i,a) if idle && self.assume_bit(i,a) && self.propagate
            self.undo
            j = 0
            while j < @n
              s = allowed[off+j]
              if s > 0
                if j < lo || j >= hi
                  # Leading zeros and trailing ones never move. Each
                  # outside comparison therefore acts as a carry here.
                  self.merge(i,a) if self.put(s) && self.assume_bit(i,a) && self.propagate
                  self.undo
                elsif j > i
                  b = 0
                  while b < 2
                    if self.put(s) && self.assume_bit(i,a) && self.assume_bit(j,b) && self.propagate
                      self.merge(i,a&b); self.merge(j,a|b)
                    self.undo
                    b += 1
              j += 1
          a += 1
        i += 1
      @base = 2*@n-@base; t += 1
    i = lo
    while i < hi
      wrong = i < zeros ? 1 : 0
      return false if @len[@base+2*i+wrong] >= 0
      i += 1
    true

  -> check(f, allowed, owners, inputs, offset, width)
    ls = f["flat_lits"] ## i64[]
    cs = f["flat_offs"] ## i64[]
    cl = f["flat_lens"] ## i64[]
    return false unless self.index(ls,cs,cl,owners)
    suffix = (1<<@n)-(1<<(offset+width))
    mask = 0
    while mask < (1<<width)
      if inputs[mask] != 0
        x = (mask<<offset)|suffix
        return false unless self.load(ls,cs,cl,x) && self.test(allowed,x)
        @work[1] += 1
      mask += 1
    true
