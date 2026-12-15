# A necessary CNF for completing a set of comparator outputs. A satisfying
# assignment here need not extend to the original input. Only a refutation
# of every member of the cover can settle it.
use solver
use preprocess
use sorting_cover

+ WassatSortingSuffix
  -> new(@n, @depth)
    @edge = i32[@n*@n*@depth]
    @flags = i32[@n*@depth*(1<<@n)]
    @row = i64[@n*@n*@depth+2]; @terms = i64[@n+1]
    @data = i64[2097152]; @offs = i64[524289]; @lens = i64[524288]
    @nv = 1; @nc = 1; @nl = 1
    @data[0] = 1; @lens[0] = 1
    @full = false

  # Literal 1 denotes true, -1 false (including absent comparators).
  -> emit(row, count) (i64[] i64) i64
    return 0 if @full
    if @nc >= @lens.size || @nl+count > @data.size
      @full = true
      return 0
    j = 0; p = @nl
    while j < count
      v = row[j]
      return 0 if v == 1
      if v != -1
        @data[p] = v; p += 1
      j += 1
    @offs[@nc] = @nl; @lens[@nc] = p-@nl
    @nl = p; @nc += 1
    0

  -> clause(a, b, c, d) (i64 i64 i64 i64) i64
    @terms[0] = a; @terms[1] = b; @terms[2] = c; @terms[3] = d
    self.emit(@terms,4)

  -> edge(t, i, j) (i64 i64 i64) i64
    @edge[(t*@n+i)*@n+j]

  # The OR of incident selectors over an interval. Many tests have
  # identical boundaries, so share each equivalence across tests.
  -> flag(t, i, lo, hi) (i64 i64 i64 i64) i64
    k = 0; mask = 0; j = lo
    while j < hi
      v = self.edge(t,i,j)
      if v > 0
        mask |= 1<<j; k += 1; @terms[k] = v
      j += 1
    return -1 if k == 0
    return @terms[1] if k == 1
    id = ((t*@n+i)<<@n)+mask
    return @flags[id] if @flags[id] != 0
    @nv += 1; @flags[id] = @nv; @terms[0] = -@nv
    self.emit(@terms,k+1)
    # clause uses the same temporary array, so visit the edges again.
    j = lo
    while j < hi
      v = self.edge(t,i,j)
      self.clause(@nv,-v,-1,-1) if v > 0
      j += 1
    @nv

  -> inverted(words, i, j) (i8[] i64 i64) bool
    x = 0
    while x < words.size
      return true if words[x] != 0 && (x & (1<<i)) != 0 && (x & (1<<j)) == 0
      x += 1
    false

  -> selectors(words) (i8[]) i64
    t = 0
    while t < @depth
      i = 0
      while i < @n
        @edge[(t*@n+i)*@n+i] = -1
        j = i+1
        while j < @n
          possible = (t != @depth-1 || j == i+1) && (t != @depth-2 || j-i <= 3)
          v = -1
          if possible && (t > 0 || self.inverted(words,i,j))
            @nv += 1; v = @nv
          @edge[(t*@n+i)*@n+j] = v; @edge[(t*@n+j)*@n+i] = v
          j += 1
        i += 1
      i = 0
      while i < @n
        j = 0
        while j < @n
          a = self.edge(t,i,j)
          if a > 0
            k = j+1
            while k < @n
              b = self.edge(t,i,k)
              self.clause(-a,-b,-1,-1) if b > 0
              k += 1
          j += 1
        i += 1
      t += 1
    0

  # If no later edge crosses either cut a or cut b (a < b), the final
  # prefix through a and suffix after b conserve their numbers of ones.
  # For a+1..b+1 zeros they must be uniformly zero and one respectively,
  # so an edge spanning both cuts must output (0,1). Its input orientation
  # cannot change along a one-bit inclusion step by monotonicity. Every
  # adjacent-rank graph is connected and contains the sorted words, so
  # that orientation is (0,1). An inversion at another rank would persist
  # on a path toward this range (the uniform side still forces the other
  # endpoint). Thus an edge spanning both cuts would be redundant.
  -> cuts(t, i, j, v) (i64 i64 i64 i64) i64
    @row[0] = -v
    a = i
    while a < j
      b = a+1
      while b < j
        k = 1; h = t+1
        while h < @depth
          p = 0
          while p < @n
            q = p+1
            while q < @n
              e = self.edge(h,p,q)
              if e > 0 && ((p <= a && a < q) || (p <= b && b < q))
                @row[k] = e; k += 1
              q += 1
            p += 1
          h += 1
        self.emit(@row,k)
        b += 1
      a += 1
    0

  -> normal_form(words) (i8[]) i64
    # Delete redundant edges. A non-adjacent last edge would span two
    # uncovered cuts. In the penultimate layer all but one cut must have
    # an adjacent last edge, giving the distance-three restriction.
    last = @depth-1
    i = 0
    while i+1 < @n
      x = words.size-(1<<(i+2))+(1<<i)
      if words[x] != 0
        t = 0
        while t < @depth
          @row[t] = self.edge(t,i,i+1); t += 1
        self.emit(@row,@depth)
      # Complete the last layer on adjacent idle wires. Extra comparisons
      # fix sorted outputs and can only cover more cuts.
      self.clause(i > 0 ? self.edge(last,i-1,i) : -1,self.edge(last,i,i+1),
                  i+2 < @n ? self.edge(last,i+1,i+2) : -1,-1)
      i += 1
    t = 0
    while t < last
      i = 0
      while i < @n
        j = i+1
        while j < @n
          v = self.edge(t,i,j)
          if v > 0 && t == last-1
            if j == i+2
              self.clause(-v,self.edge(last,i,i+1),self.edge(last,i+1,j),-1)
            elsif j == i+3
              self.clause(-v,self.edge(last,i,i+1),-1,-1)
              self.clause(-v,self.edge(last,j-1,j),-1,-1)
          elsif v > 0
            if j > i+1
              # With both endpoints idle thereafter we could slide this
              # edge to the last layer, where its span makes it redundant.
              @row[0] = -v; k = 1; h = t+1
              while h < @depth
                @row[k] = self.flag(h,i,0,@n); k += 1
                @row[k] = self.flag(h,j,0,@n); k += 1
                h += 1
              self.emit(@row,k)
            # Move early edges left over idle wires until none can
            # move. Consecutive identical edges would be redundant.
            if t > 0
              a = self.flag(t-1,i,0,@n); b = self.flag(t-1,j,0,@n)
              self.clause(-v,a,b,-1)
              self.clause(-v,-self.edge(t-1,i,j),-1,-1)
            self.cuts(t,i,j,v) if j > i+2
          j += 1
        i += 1
      t += 1
    0

  -> pattern(x, old, result) (i64 i64[] i64[]) i64
    lo = @n; hi = 0; zeros = @n; i = 0
    while i < @n
      old[i] = (x & (1<<i)) != 0 ? 1 : -1
      if old[i] == 1
        zeros -= 1; lo = i if i < lo
      else
        hi = i+1
      i += 1
    return 0 if lo >= hi
    t = 0
    while t < @depth
      i = lo
      while i < hi
        if t == @depth-1
          result[i] = i < zeros ? -1 : 1
        else
          @nv += 1; result[i] = @nv
        # Rising requires a partner on the left, falling one on the
        # right. With no internal comparison the value is unchanged.
        left = self.flag(t,i,lo,i); right = self.flag(t,i,i+1,hi)
        self.clause(-old[i],result[i],right,-1)
        self.clause(old[i],-result[i],left,-1)
        i += 1
      i = lo
      while i < hi
        j = i+1
        while j < hi
          c = self.edge(t,i,j)
          if c > 0
            # The opposite directions follow from the carry constraints
            # and the at-most-one matching clauses.
            self.clause(-c,-result[i],old[j],-1)
            self.clause(-c,-old[i],-old[j],result[i])
            self.clause(-c,result[j],-old[i],-1)
            self.clause(-c,old[i],old[j],-result[j])
          j += 1
        i += 1
      i = lo
      while i < hi
        old[i] = result[i]; i += 1
      t += 1
    0

  -> encode(words, deadline)
    return nil if @n < 3 || @n > WASSAT_SORTING_COVER_WIDTH || @depth < 2 || @depth > 9
    return nil unless wassat_sorting_connected(words,@n)
    self.selectors(words)
    self.normal_form(words)
    old = i64[@n]; result = i64[@n]; x = 0
    while x < words.size
      return nil if @full || ((x & 31) == 0 && clock_ms() >= deadline)
      self.pattern(x,old,result) if words[x] != 0
      x += 1
    return nil if @full
    @offs[@nc] = @nl
    wassat_rewritten_cnf(@nv,@data,@offs,@lens,@nc,@nl)
