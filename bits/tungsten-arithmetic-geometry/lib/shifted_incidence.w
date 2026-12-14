# Exact maximum of containment edges for any two consecutive levels,
# with ambient dimension and level free. Enumerate order ideals in Young's
# lattice on the smaller side. Exponential enumeration for small sides.
+ ShiftedIncidence
  ro :small
  ro :large
  ro :maximum
  ro :count
  ro :witness

  -> new(m,n)
    if !m.is_a?(Integer) || !n.is_a?(Integer) || m < 0 || n < 0
      raise "expected nonnegative dimensions"
    @small = m < n ? m : n
    @large = m < n ? n : m
    @maximum = 0
    @count = 0
    @witness = []
    if @small > 0
      prepare()
      search(0,0)

  # Generate each partition once, by extending its last positive part
  # or appending a one. All immediate predecessors have smaller weight.
  -> prepare()
    @shapes = [[]]
    @parents = [[]]
    @weights = [0]
    @chosen = [false]
    @gaps = [0]
    i = 0
    while i < @small
      @gaps.push(0)
      i += 1
    start = 0
    weight = 1
    while weight < @small
      limit = @shapes.size
      i = start
      while i < limit
        a = @shapes[i]
        size = a.size
        if size > 0 && (size == 1 || a[size-1] < a[size-2])
          b = []
          a.each -> (v)
            b.push(v)
          b[size-1] += 1
          @shapes.push(b)
        c = []
        a.each -> (v)
          c.push(v)
        c.push(1)
        @shapes.push(c)
        i += 1
      j = limit
      while j < @shapes.size
        earlier = []
        i = start
        while i < limit
          if contains(@shapes[j],@shapes[i])
            earlier.push(i)
          i += 1
        @parents.push(earlier)
        @weights.push(weight)
        @chosen.push(false)
        j += 1
      start = limit
      weight += 1

  -> contains(a,b)
    return false if a.size < b.size
    i = 0
    while i < b.size
      return false if b[i] > a[i]
      i += 1
    true

  -> allowed(i)
    j = 0
    while j < @parents[i].size
      return false if !@chosen[@parents[i][j]]
      j += 1
    true

  # Gap j counts columns whose (j+1)-st largest deletion is this row.
  -> change(i,sign)
    a = @shapes[i]
    j = 0
    while j < a.size
      next_size = j+1 < a.size ? a[j+1] : 0
      @gaps[j] += sign * (a[j]-next_size)
      j += 1

  -> search(start,size)
    if size == @small
      @count += 1
      total = @large ## int
      j = 0
      while j < @small
        total += @gaps[j] < @large ? @gaps[j] : @large
        j += 1
      if total > @maximum
        @maximum = total
        @witness = []
        j = 0
        while j < @chosen.size
          @witness.push(@shapes[j]) if @chosen[j]
          j += 1
      return
    i = start
    while i < @shapes.size && @weights[i] <= size
      if allowed(i)
        @chosen[i] = true
        change(i,1)
        search(i+1,size+1)
        change(i,-1)
        @chosen[i] = false
      i += 1
