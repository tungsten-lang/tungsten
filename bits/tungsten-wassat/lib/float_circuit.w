# Small lookup tables in a single-output definitional CNF. A gate owns
# every non-unit clause that starts with its variable. Its table must
# force exactly one polarity for every assignment of its fanins.
use solver

-> wassat_fp_mask(j) (i64) i64
  return 43690 if j == 0
  return 52428 if j == 1
  j == 2 ? 61680 : 65280

# g[6*v] holds the 16-bit table, followed by arity and four arguments.
# Variable 1 must be unused. Reserve it as true for local SAT queries.
-> wassat_fp_decode(ls,cs,cl,g,order,fixed,nc) (i64[] i64[] i64[] i32[] i32[] i32[] i64) i64
  n = fixed.size-1
  off = i32[n+1]
  root = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    w = cl[ci] ## i64
    return 0 if w < 1 || w > 5
    at = cs[ci] ## i64
    x = ls[at] ## i64
    v = x.abs ## i64
    return 0 if v < 2 || v > n
    if w == 1
      return 0 if x < 0
      if x != n
        return 0 if root != 0
        root = x
    else
      return 0 if v == n
      test = 65535 ## i64
      j = 1 ## i64
      while j < w
        y = ls[at+j] ## i64
        u = y.abs ## i64
        return 0 if u < 2 || u >= n || u == v
        k = 0 ## i64
        while k < g[6*v+1] && g[6*v+2+k] != u
          k += 1
        if k == g[6*v+1]
          return 0 if k == 4
          g[6*v+2+k] = u
          g[6*v+1] = k+1
        mask = wassat_fp_mask(k)
        test &= (y < 0 ? mask : 65535-mask)
        j += 1
      if x > 0
        g[6*v] |= test
      else
        off[v] |= test
    ci += 1
  return 0 if root == 0
  # A single contiguous band of primary bits follows all gate outputs.
  base = 2 ## i64
  while base < n && g[6*base+1] != 0
    return 0 unless (off[base] ^ g[6*base]) == 65535
    base += 1
  return 0 if root >= base || base == n
  i = base
  while i < n
    return 0 if g[6*i+1] != 0
    i += 1
  stack = i32[n+1]
  state = i32[n+1]
  stack[0] = root
  top = 0 ## i64
  count = 0 ## i64
  while top >= 0
    v = stack[top] ## i64
    k = state[v] ## i64
    if k < g[6*v+1]
      u = g[6*v+2+k] ## i64
      state[v] = k+1
      return 0 if state[u] > 0
      if state[u] == 0
        top += 1
        stack[top] = u
    else
      state[v] = -1
      order[count] = v
      count += 1
      top -= 1
  return 0 unless count == n-2
  # Propagate only bits common to every satisfying tuple of a required
  # gate. Consequently each fixed literal follows from the original.
  fixed[root] = 1
  while count > 0
    count -= 1
    v = order[count] ## i64
    if fixed[v] != 0 && v < base
      test = g[6*v] ## i64
      test = 65535-test if fixed[v] < 0
      return 0 if test == 0
      k = 0 ## i64
      while k < g[6*v+1]
        u = g[6*v+2+k] ## i64
        part = test & wassat_fp_mask(k)
        if part == 0 || part == test
          sign = part == 0 ? -1 : 1
          return 0 if fixed[u] == 0-sign
          fixed[u] = sign
        k += 1
  base

# The layout is a proposal. It describes 32 bits per argument, and
# 107 product plus 215 adder bits per term. Every proposed operation
# still needs a proof from the input. No auxiliary output word is used.
+ WassatFloatCircuit
  ro :g, :order, :fixed, :base, :n, :width, :height, :input, :start, :scope, :checks
  -> new(f)
    @n = f["nvars"]
    @nc = f["flat_ncl"]
    @ls = f["flat_lits"]
    @cs = f["flat_offs"]
    @cl = f["flat_lens"]
    @g = i32[6*(@n+1)]
    @order = i32[@n-2]
    @fixed = i32[@n+1]
    @scope = i32[@n+1]
    @checks = []
    @height = 0

  -> layout
    @base = wassat_fp_decode(@ls,@cs,@cl,@g,@order,@fixed,@nc)
    return false if @base == 0
    d = 1
    while d <= 7
      bits = @n-@base-32*d
      if bits > 0 && bits % (322*d) == 0
        r = bits / (322*d)
        if r > d && r <= 16
          return false if @height != 0
          @height = r
          @width = d
      d += 1
    return false if @height == 0
    @start = i32[1+17*@width*@height]
    @at = @base
    r = 0
    while r < @height
      j = 0
      while j < @width
        i = self.adder(r,j)
        self.port(i+1,8,r,true)
        self.port(i+4,24,r,true)
        self.port(i+5,29,r,true)
        self.port(i+6,29,r,true)
        j += 1
      r += 1
    @input = @at
    @at += 32*@width
    r = 0
    while r < @height
      j = 0
      while j < @width
        i = 1+17*@width*r+4*j
        self.port(i,10,r,false)
        self.port(i+1,48,r,false)
        self.port(i+2,48,r,false)
        self.port(i+3,1,r,false)
        j += 1
      j = 0
      while j < @width
        i = self.adder(r,j)
        if j == 0
          self.port(i,8,r,true)
          self.port(i+2,24,r,true)
          self.port(i+3,24,r,true)
          self.port(i+7,1,r,true)
          self.port(i+8,9,r,true)
        else
          self.port(i+8,9,r,true)
          self.port(i,8,r,true)
        self.port(i+9,29,r,true)
        self.port(i+10,29,r,true)
        self.port(i+11,1,r,true)
        j += 1
      r += 1
    while r > 0
      r -= 1
      j = 1
      while j < @width
        self.port(self.adder(r,j)+7,1,r,true)
        j += 1
      while j > 1
        j -= 1
        i = self.adder(r,j)
        self.port(i+2,24,r,true)
        self.port(i+3,24,r,true)
    return false unless @at == @n
    self.index_gates
    true

  -> initial_sign
    -1

  -> adder(r,j)
    1 + (17*r+4)*@width + 13*j

  -> product(r,j)
    1 + 17*r*@width + 4*(@width-1-j)

  -> port(id,len,r,adder)
    @start[id] = @at
    mask = (1 << r) | (adder ? 65536 : 0)
    j = 0
    while j < len
      @scope[@at] = mask
      @at += 1
      j += 1

  -> index_gates
    g = @g ## i32[]
    ids = @order ## i32[]
    scope = @scope ## i32[]
    t = 0 ## i64
    while t < ids.size
      v = ids[t] ## i64
      j = 0 ## i64
      while j < g[6*v+1]
        scope[v] |= scope[g[6*v+2+j]]
        j += 1
      t += 1
    # Residual clauses below forced gates are useful for probing
    # coefficients. They are never assumed to encode any particular word.
    ls = @ls ## i64[]
    cs = @cs ## i64[]
    cl = @cl ## i64[]
    fixed = @fixed ## i32[]
    ci = 0 ## i64
    while ci < @nc
      at = cs[ci] ## i64
      x = ls[at] ## i64
      if cl[ci] > 1 && fixed[x.abs] == (x > 0 ? -1 : 1)
        guard = []
        j = 1 ## i64
        while j < cl[ci]
          y = ls[at+j] ## i64
          if fixed[y.abs] != 0
            if fixed[y.abs] == (y > 0 ? 1 : -1)
              guard = []
              break
          else
            guard.push(y)
          j += 1
        @checks.push(guard) if guard.size > 0
      ci += 1
    0

  # Each solver owns a weaker formula. Discard arbitrary clauses, and
  # substitute only original consequences when projecting mixed rows.
  -> local(mask,ids,rows,owner)
    scope = @scope ## i32[]
    fixed = @fixed ## i32[]
    ls = @ls ## i64[]
    cs = @cs ## i64[]
    cl = @cl ## i64[]
    live = ids ## i32[]
    v = 2 ## i64
    size = 1 ## i64
    rows.push([1])
    while v < @n
      if (scope[v] & mask) == scope[v]
        size += 1
        live[v] = size
        if fixed[v] != 0
          row = [fixed[v]*size]
          wassat_query_keep(owner,row,8)
          rows.push(row)
      v += 1
    ci = 0 ## i64
    while ci < @nc
      off = cs[ci] ## i64
      take = true
      j = 0 ## i64
      while j < cl[ci]
        x = ls[off+j] ## i64
        if live[x.abs] == 0 && (fixed[x.abs] == 0 || fixed[x.abs] == (x > 0 ? 1 : -1))
          take = false
          break
        j += 1
      if take
        row = []
        j = 0
        while j < cl[ci]
          x = ls[off+j] ## i64
          u = live[x.abs] ## i64
          row.push(x < 0 ? 0-u : u) if u > 0
          j += 1
        wassat_query_keep(owner,row,row.size*8)
        rows.push(row)
      ci += 1
    size

  # Two local SAT completions at positive powers of two propose the
  # significand, scale and column of each coefficient. These assignments
  # are discarded. No search on the full formula uses them as assumptions.
  -> sample(scale,deadline,owner)
    ids = wassat_query_i32(owner,@n+1)
    rows = wassat_query_box(owner)
    size = self.local(65535,ids,rows,owner)
    j = 0
    while j < @width
      x = (127-j*scale) << 23
      k = 0
      while k < 32
        v = ids[@input+32*j+k]
        rows.push([(x >> k & 1) == 1 ? v : 0-v])
        k += 1
      j += 1
    solver = Wassat.new(size,rows,WASSAT_PROOF_DRAT,0,false,owner)
    wassat_query_keep(owner,solver,0)
    solver.disable_walk
    solver.disable_inprocess
    r = solver.solve_budget(10000)
    return nil if r["status"] != 1 || clock_ms() >= deadline
    model = i8[size+1]
    r["model"].each -> (lit)
      model[lit.abs] = 1 if lit > 0
    result = []
    r0 = 0
    while r0 < @height
      j = 0
      while j < @width
        i = self.product(r0,j)
        result.push([self.word(model,ids,i,10),self.word(model,ids,i+2,48)])
        j += 1
      r0 += 1
    result

  -> word(model,ids,i,len)
    v = 0
    j = 0
    while j < len
      v += model[ids[@start[i]+j]] << j
      j += 1
    v

  -> probe(scale,deadline)
    owner = wassat_query_storage()
    sample = nil
    begin
      sample = self.sample(scale,deadline,owner)
    ensure
      z = wassat_query_destroy(owner)
    sample

  -> evaluate(values)
    g = @g ## i32[]
    ord = @order ## i32[]
    a = values ## i32[]
    j = 0 ## i64
    while j < ord.size
      v = ord[j] ## i64
      if v < @base
        ix = 0 ## i64
        k = 0 ## i64
        while k < g[6*v+1]
          ix |= a[g[6*v+2+k]] << k
          k += 1
        a[v] = (g[6*v] >> ix) & 1
      j += 1
    0

  -> test(row,values)
    j = 0
    while j < row.size
      x = row[j]
      return true if (x > 0) == (values[x.abs] == 1)
      j += 1
    false

  -> support(row)
    g = @g ## i32[]
    mark = @mark ## i32[]
    todo = @todo ## i32[]
    @epoch += 1
    tag = @epoch ## i64
    n = 0 ## i64
    row.each -> (x)
      todo[n] = x.abs
      n += 1
      mark[x.abs] = tag
    hits = 0 ## i64
    while n > 0
      n -= 1
      v = todo[n] ## i64
      hits += 1 if v >= @base
      k = 0 ## i64
      while k < g[6*v+1]
        u = g[6*v+2+k] ## i64
        if mark[u] != tag
          todo[n] = u
          n += 1
          mark[u] = tag
        k += 1
    hits

  # Probe one guard with a nonzero positive term and zero prior sum.
  -> polarity(r,j)
    pivot = @start[self.adder(r,j)+7]
    high = @start[self.product(r,j)+2]+47
    @a[high] = 1
    @b[high] = 1
    @b[pivot] = 1
    self.evaluate(@a)
    self.evaluate(@b)
    sign = -1
    size = @n+1
    @checks.each -> (row)
      x = self.test(row,@a)
      y = self.test(row,@b)
      if x != y
        bits = self.support(row)
        if bits < size
          sign = y ? 1 : 0
          size = bits
    @b[pivot] = 0
    @a[high] = 0
    @b[high] = 0
    sign

  -> set_result(values,i,y)
    m = ((y & 8388607) | 8388608) << 5
    e = ((y >> 23) & 255)-127
    values[@start[i-5]] = y >> 31
    j = 0
    while j < 29
      values[@start[i-2]+j] = (m >> j) & 1
      values[@start[i-4]+j] = (e >> j) & 1 if j < 9
      j += 1
    self.evaluate(values)

  # Select a comparator that depends on both the mantissa and exponent
  # of the last sum. A proposed threshold can be rounded outwards since
  # the SAT query below has to prove the weakened inequality itself.
  -> threshold(r)
    i = (r+1)*17*@width
    g = @g ## i32[]
    ord = @order ## i32[]
    dep = i32[@n+1]
    h = 0
    while h < 29
      dep[@start[i-2]+h] = 1
      dep[@start[i-4]+h] = 2 if h < 9
      h += 1
    j = 0 ## i64
    while j < ord.size
      v = ord[j] ## i64
      k = 0 ## i64
      while k < g[6*v+1]
        dep[v] |= dep[g[6*v+2+k]]
        k += 1
      j += 1
    candidate = nil
    neg = 0
    while neg < 2 && candidate == nil
      low = (neg << 31) + 8388608
      high = (neg << 31) + 1073741824
      self.set_result(@a,i,low)
      self.set_result(@b,i,high)
      @checks.each -> (row)
        if candidate == nil
          mask = 0
          row.each -> (x)
            mask |= dep[x.abs]
          if mask == 3 && self.test(row,@a) != self.test(row,@b) && self.support(row) > 100
            candidate = row
      if candidate != nil
        passes = self.test(candidate,@a)
        while high-low > 1
          mid = (low+high)/2
          self.set_result(@a,i,mid)
          if self.test(candidate,@a) == passes
            low = mid
          else
            high = mid
        upper = passes != (neg == 1)
        word = passes ? low+4096 : high-4096
        e = (word >> 23) & 255
        return nil if e < 106 || e > 127 || (word >> 31) != neg
        return [word,upper]
      neg += 1
    nil

  -> initial_values
    a = i32[@n+1]
    k = 0
    while k < @width
      j = 23
      while j < 30
        a[@input+32*k+j] = 1
        j += 1
      k += 1
    a

  -> recover(deadline)
    one = self.probe(0,deadline)
    return nil if one == nil
    scaled = self.probe(1,deadline)
    return nil if scaled == nil
    @mark = i32[@n+1]
    @todo = i32[@n+4]
    @epoch = 0
    rows = []
    r = 0
    while r < @height
      @a = self.initial_values
      @b = self.initial_values
      terms = []
      cols = 0
      j = 0
      while j < @width
        k = r*@width+j
        m = one[k][1] >> 24
        power = one[k][0]-1023
        col = one[k][0]-scaled[k][0]
        return nil if m < 8388608 || power < -20 || power > 0 || col < 0 || col >= @width
        return nil if (cols & (1 << col)) != 0 || clock_ms() >= deadline
        cols |= 1 << col
        sign = self.polarity(r,j)
        return nil if sign == -1
        terms.push([col,m,power,sign])
        j += 1
      bound = self.threshold(r)
      return nil if bound == nil
      rows.push([terms,bound[0],bound[1]])
      r += 1
    rows
