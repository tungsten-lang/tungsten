# CVC-style words have many aliases and guarded assignments. The only
# definitions admitted to a multiplier cut are total LUTs, complete ANDs
# (possibly negated) and exact binary equivalences. The remaining clauses
# supply layout hints and are retained verbatim in the local SAT checks.
use float_circuit

-> wassat_fg_find(parent,x) (i32[] i64) i64
  y = x ## i64
  while parent[y.abs] != y.abs
    y = y < 0 ? 0-parent[0-y] : parent[y]
  parent[x.abs] = x < 0 ? 0-y : y
  y

-> wassat_fg_merge(parent,x,y) (i32[] i64 i64) bool
  a = wassat_fg_find(parent,x)
  b = wassat_fg_find(parent,y)
  return false if a == 0-b
  if a.abs < b.abs
    parent[b.abs] = b < 0 ? 0-a : a
  else
    parent[a.abs] = a < 0 ? 0-b : b
  true

# Check a block ending in the same output variable. Wide ANDs use one
# binary per input followed by the reverse implication. Match both sets
# exactly. The argument order here is also useful for proposing words.
-> wassat_fg_gate(ls,cs,cl,i,stop,v,a,p) (i64[] i64[] i64[] i64 i64 i64 i32[] i64) i64
  out = ls[cs[i]+cl[i]-1] ## i64
  k = i ## i64
  while k < stop && cl[k] == 2 && ls[cs[k]+1] == out
    x = ls[cs[k]] ## i64
    return 0 if x.abs == v
    j = k-i ## i64
    while j > 0 && a[p+1+j].abs > x.abs
      a[p+2+j] = a[p+1+j]
      j -= 1
    a[p+2+j] = x
    k += 1
  if k > i && k < stop && cl[k] == k-i+1 && ls[cs[k]+k-i] == 0-out
    t = i ## i64
    while t < k
      x = a[p+2+t-i] ## i64
      break if t > i && a[p+1+t-i].abs == x.abs
      j = 0 ## i64
      while j < k-i && ls[cs[k]+j] != 0-x
        j += 1
      break if j == k-i
      t += 1
    if t == k
      a[p] = k-i
      a[p+1] = out < 0 ? 65536 : 65537
      return k+1
  # For each fanin tuple keep both possible outputs until a clause
  # forbids one. A total single-valued table suffices even if other
  # clauses on this output follow.
  hi = 65535 ## i64
  lo = 65535 ## i64
  count = 0 ## i64
  k = i
  while k < stop && k < i+9
    sat = 0 ## i64
    j = 0 ## i64
    while j < cl[k]-1
      x = ls[cs[k]+j] ## i64
      return 0 if x.abs == v
      q = 0 ## i64
      while q < count && a[p+2+q] != x.abs
        q += 1
      if q == count
        return 0 if count == 4
        a[p+2+q] = x.abs
        count += 1
      m = wassat_fp_mask(q)
      sat |= x < 0 ? 65535-m : m
      j += 1
    if ls[cs[k]+j] > 0
      lo &= sat
    else
      hi &= sat
    if (hi ^ lo) == 65535
      a[p] = count
      a[p+1] = hi
      return k+1
    k += 1
  0

-> wassat_fg_decode(ls,cs,cl,nc,a,defn,parent,rest) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i32[]) i64
  v = 1 ## i64
  while v < parent.size
    parent[v] = v
    v += 1
  i = 0 ## i64
  count = 0 ## i64
  p = 1 ## i64
  while i < nc
    return 0 if cl[i] < 2 || cl[i] > 65
    v = ls[cs[i]+cl[i]-1].abs
    stop = i+1 ## i64
    while stop < nc && cl[stop] >= 2 && ls[cs[stop]+cl[stop]-1].abs == v
      stop += 1
      return 0 if stop-i > 96
    k = 0 ## i64
    if stop > i+1 && defn[v] == 0
      return 0 if p+100 >= a.size
      k = wassat_fg_gate(ls,cs,cl,i,stop,v,a,p)
    if k == 0
      return 0 if count == rest.size
      rest[count] = i
      count += 1
      i += 1
    else
      defn[v] = p
      if a[p] == 1
        f = a[p+1] ## i64
        return 0 unless f == 43690 || f == 21845 || f >= 65536
        x = a[p+2] ## i64
        return 0 unless wassat_fg_merge(parent,v,(f == 21845 || f == 65537) ? 0-x : x)
        defn[v] = -1
      p += 2+a[p]
      i = k
  i = 0
  out = 0 ## i64
  while i < count
    x = rest[i] ## i64
    if i+1 < count && cl[x] == 2 && cl[rest[i+1]] == 2
      y = rest[i+1] ## i64
      if ls[cs[x]] == 0-ls[cs[y]] && ls[cs[x]+1] == 0-ls[cs[y]+1]
        return 0 unless wassat_fg_merge(parent,ls[cs[x]],0-ls[cs[x]+1])
        i += 2
        next
    rest[out] = x
    out += 1
    i += 1
  out

# For each alias class, name the one nontrivial definition and its
# orientation. Keep g independent of the word proposal.
-> wassat_fg_index(parent,defn,index) (i32[] i32[] i32[]) bool
  v = 1 ## i64
  while v < parent.size
    index[v] = 0
    v += 1
  v = 1
  while v < parent.size
    x = wassat_fg_find(parent,v)
    if defn[v] > 0
      return false if index[x.abs] != 0
      index[x.abs] = x < 0 ? 0-v : v
    v += 1
  true

+ WassatGuardedFloat
  ro :width, :n, :base, :g, :order, :input, :start
  -> new(f)
    @sz = f["nvars"]
    @nc = f["flat_ncl"]
    @ls = f["flat_lits"]
    @cs = f["flat_offs"]
    @cl = f["flat_lens"]
    @a = i32[f["flat_nlits"]+128]
    @defn = i32[@sz+1]
    @parent = i32[@sz+1]
    @index = i32[@sz+1]
    @rest = i32[65536]
    @parts = []
    @ports = []
    @args = []
    @sums = []
    @assertions = []
    @valid = true

  -> initial_sign
    1

  -> product(r,j)
    1+17*r*@width+4*j

  -> adder(r,j)
    1+(17*r+4)*@width+13*j

  -> lit(i,k)
    return 0 if i < 0 || i >= @count
    ci = @rest[i]
    return 0 if k >= @cl[ci]
    x = @ls[@cs[ci]+k]
    x < 0 ? 0-@parent[0-x] : @parent[x]

  -> gate(x)
    v = @index[x.abs]
    v == 0 ? 0 : @defn[v.abs]

  -> arity(i,k)
    @a[self.gate(self.lit(i,k))]

  -> fanins(x)
    p = self.gate(x)
    result = []
    j = 0
    while j < @a[p]
      y = @a[p+2+j]
      result.push(y < 0 ? 0-@parent[0-y] : @parent[y])
      j += 1
    result

  -> factors(x)
    p = self.gate(x)
    (x > 0 && @a[p+1] == 65536) ? self.fanins(x) : [x]

  -> candidates(x)
    p = self.gate(x)
    return [x.abs] if p == 0
    result = []
    if @a[p+1] == 26214 || @a[p+1] == 39321
      self.fanins(x).each -> (y)
        result.push(y.abs) if self.gate(y) == 0
    result

  # A guarded definition has two arms. Intersect the primary bits in
  # their equality cones. Variable numbering suggests an order, except
  # that constant padding can precede the low bits of a shift amount.
  -> field(i,len,reverse = false,invert = false)
    a = self.factors(self.lit(i+(reverse ? 1 : 0),1))
    b = self.factors(self.lit(i+(reverse ? 0 : 1),1))
    used = {}
    b.each -> (x)
      self.candidates(x).each -> (v)
        used[v] = true
    bits = []
    pad = 0
    a.each -> (x)
      best = 0
      self.candidates(x).each -> (v)
        best = v if used.has_key?(v) && (best == 0 || v < best)
      bits.push(best) if best != 0
      pad += 1 if reverse && pad == bits.size-1 && self.gate(x) == 0
    if bits.size != len
      @valid = false
      return false
    j = 0
    while j < len
      v = bits[(j+pad)%len]
      @ports.push(invert && j == len-1 ? 0-v : v)
      j += 1
    true

  -> row(i,prod)
    j = 0
    while j < @width
      p = prod+6*j
      self.field(p+4,10)
      self.field(p+2,48,true)
      self.field(p,48,true)
      @ports.push(0)
      j += 1
    while j > 0
      j -= 1
      t = i+24*j-(j == @width-1 ? 1 : 0)
      self.field(t+22,8)
      self.field(t+20,8)
      self.field(t+18,24)
      self.field(t+16,24,j == @width-1)
      self.field(t+14,24,true)
      self.field(t+12,29,false,true)
      self.field(t+10,29)
      self.field(t+8,1,false,true)
      self.field(t+6,9)
      self.field(t+4,29,true)
      self.field(t+2,29)
      @ports.push(0)
      @ports.push(0)
    @valid

  -> comparisons
    i = 0
    while i < @count
      w = self.arity(i,0)
      break if (w == 33 || w == 35) && self.arity(i+1,0) == 8 && self.arity(i+1,1) == 23
      i += 1
    @end = i
    while (self.arity(i,0) == 33 || self.arity(i,0) == 35) && self.arity(i+1,0) == 8 && self.arity(i+1,1) == 23
      @assertions.push(i)
      i += 2
    @bounds = i
    while self.arity(i,0) == 32 && self.arity(i+1,0) == 8 && self.arity(i+1,1) == 23
      word = self.fanins(self.lit(i,0))
      k = 0
      while k < 32
        @args.push(word[k == 31 ? 31 : (k+8)%31].abs)
        k += 1
      i += 3
    @tail = i
    @width = @args.size/32
    @width >= 1 && @width <= 7 && @assertions.size > @width && @assertions.size <= 32

  -> layout
    @count = wassat_fg_decode(@ls,@cs,@cl,@nc,@a,@defn,@parent,@rest)
    return false if @count == 0 || !wassat_fg_index(@parent,@defn,@index)
    return false unless self.comparisons
    # Scan complete adders and products. A row with shared or folded
    # products can be omitted as long as enough full rows remain.
    i = 0
    r = 0
    while i < @end && r < @assertions.size
      first = i
      while i < @end && self.arity(i+1,1) != 48
        i += self.lit(i+8,1) < 0 ? 23 : 24
      prod = i
      while i < @end && self.arity(i,0) == 2 && self.arity(i+1,1) == 48
        i += 6
      if prod-first == 24*@width-1 && i-prod == 6*@width && @parts.size < 16
        return false unless self.row(first,prod)
        @parts.push([first,i,@assertions[r]])
        @sums.push(self.fanins(self.lit(@assertions[r],0)))
      return false if i == first || i > @end
      i += 4 if i < @end && self.arity(i,0) == 5 && self.arity(i,1) == 48
      r += 1
    return false if i != @end || @parts.size <= @width || r != @assertions.size
    # Delayed definitions can use either orientation of the binary
    # clauses. Only merge after checking both implications.
    i = @tail
    while i+1 < @count
      return false if @cl[@rest[i]] != 2 || @cl[@rest[i+1]] != 2
      x = wassat_fg_find(@parent,@ls[@cs[@rest[i]]])
      y = wassat_fg_find(@parent,@ls[@cs[@rest[i]]+1])
      u = wassat_fg_find(@parent,@ls[@cs[@rest[i+1]]])
      v = wassat_fg_find(@parent,@ls[@cs[@rest[i+1]]+1])
      return false unless (x == 0-u && y == 0-v) || (x == 0-v && y == 0-u)
      return false unless wassat_fg_merge(@parent,x,0-y)
      i += 2
    return false unless wassat_fg_index(@parent,@defn,@index)
    @height = @parts.size
    @base = 2*@sz+3
    @input = @base
    @n = @base+@args.size+@ports.size
    @start = i32[1+17*@width*@height]
    i = 1
    off = @base+@args.size
    r = 0
    while r < @height
      j = 0
      while j < 2*@width
        sizes = j < @width ? [10,48,48,1] : [8,8,24,24,24,29,29,1,9,29,29,1,1]
        sizes.each -> (size)
          @start[i] = off
          off += size
          i += 1
        j += 1
      r += 1
    off == @n

  # Propagation with comparison clauses relaxed is only a source of
  # guesses. No value from these probes enters a local solver as a fact.
  -> probe(scale,bias)
    ls = @ls ## i64[]
    cs = @cs ## i64[]
    cl = @cl ## i64[]
    head = i32[@sz+1]
    ci = i32[ls.size+1]
    link = i32[ls.size+1]
    skip = i8[@nc]
    @assertions.each -> (i)
      skip[@rest[i]] = 1
    i = 0 ## i64
    while i < @nc
      if skip[i] == 0
        j = cs[i] ## i64
        while j < cs[i]+cl[i]
          v = ls[j].abs ## i64
          ci[j+1] = i
          link[j+1] = head[v]
          head[v] = j+1
          j += 1
      i += 1
    val = i32[@sz+1]
    queue = i32[@sz+1]
    end_at = 0 ## i64
    while end_at < @args.size
      v = @args[end_at] ## i64
      return nil if val[v] != 0
      x = (bias-scale*(end_at/32)) << 23
      val[v] = (x >> (end_at%32) & 1) == 1 ? 1 : -1
      queue[end_at] = v
      end_at += 1
    i = 0
    while i < end_at
      t = head[queue[i]] ## i64
      while t != 0
        c = ci[t] ## i64
        free = 0 ## i64
        j = cs[c] ## i64
        while j < cs[c]+cl[c]
          x = ls[j] ## i64
          z = val[x.abs] ## i64
          break if (x > 0 ? z : 0-z) == 1
          if z == 0
            break if free != 0
            free = x
          j += 1
        if j == cs[c]+cl[c]
          return nil if free == 0
          val[free.abs] = free > 0 ? 1 : -1
          queue[end_at] = free.abs
          end_at += 1
        t = link[t]
      i += 1
    val

  -> word(val,id)
    p = @start[id]
    stop = @start[id+1]
    x = 0
    i = p
    while i < stop
      v = @ports[i-@base-@args.size]
      z = v < 0 ? 0-val[0-v] : val[v]
      @valid = false if z == 0
      x |= 1 << (i-p) if z == 1
      i += 1
    x

  -> recover(deadline)
    one = self.probe(0,127)
    scale = self.probe(1,127)
    tiny = self.probe(0,107)
    return nil if one == nil || scale == nil || tiny == nil || clock_ms() >= deadline
    rows = []
    r = 0
    while r < @height
      terms = []
      sign = 0
      j = 0
      while j < @width
        p = self.product(r,j)
        e = self.word(one,p)
        col = e-self.word(scale,p)
        m = self.word(one,p+2) >> 24
        # Infer subtraction from the aligned sum and the polarity
        # before normalization. A zero low operand is ambiguous.
        t = self.adder(r,j)
        big = self.word(one,t+2) << 3
        low = self.word(one,t+3) << 3
        sh = self.word(one,t+4)
        return nil if sh > 26
        low = (low >> sh) | ((low & ((1 << sh)-1)) == 0 ? 0 : 1)
        total = self.word(one,t+5)
        pol = self.word(one,t+7)
        neg = j == 0 ? pol : (total == big+low ? sign : 1-sign)
        sign = pol ^ (total >> 28)
        terms.push([col,m,e-1023,neg])
        j += 1
      equal = @sums[r]
      positive = equal.size == 35
      bound = positive ? 0 : 2147483648
      j = 0
      while j < 31
        bound |= 1 << j if equal[(positive ? 2 : 1)+j] > 0
        j += 1
      ci = @rest[@parts[r][2]]
      sat = false
      j = 0
      while j < @cl[ci]
        x = @ls[@cs[ci]+j]
        sat = true if (x > 0 ? tiny[x] : 0-tiny[0-x]) == 1
        j += 1
      # A slightly weaker threshold also tolerates low bits simplified
      # away by the encoder. The entire inequality must still be proved.
      rows.push([terms,bound+(sat ? 64 : -64),sat == positive])
      r += 1
    @valid ? rows : nil

  # Restrict the multiplier verifier to gates downstream of the input
  # bits. Every fanin must have appeared earlier. Cycles and unknown
  # sources simply stay outside the cut. SAT id 1 is reserved, so gate
  # v+1 represents original variable v, including for an alias class.
  -> circuit
    parent = @parent ## i32[]
    index = @index ## i32[]
    a = @a ## i32[]
    defn = @defn ## i32[]
    @g = i32[6*(@n+1)]
    g = @g ## i32[]
    order = i32[@n+1]
    known = i8[@sz+1]
    size = @args.size ## i64
    j = 0 ## i64
    while j < size
      x = parent[@args[j]] ## i64
      return false if known[x.abs] != 0
      known[x.abs] = 1
      v = x.abs+1 ## i64
      g[6*v] = x > 0 ? 43690 : 21845
      g[6*v+1] = 1
      g[6*v+2] = @input+j
      order[j] = @input+j
      order[size+j] = v
      j += 1
    size *= 2
    fresh = @sz+2 ## i64
    pass = 0 ## i64
    while pass < 32
      old = size ## i64
      v = 1
      while v <= @sz
        out = index[v] ## i64
        if known[v] != 0 || out == 0
          v += 1
          next
        p = defn[out.abs] ## i64
        len = a[p] ## i64
        j = 0
        while j < len && known[parent[a[p+2+j].abs].abs] != 0
          j += 1
        if j == len
          target = v+1 ## i64
          f = a[p+1] ## i64
          if f < 65536
            j = 0
            while j < len
              x = parent[a[p+2+j]] ## i64
              if x < 0
                mask = wassat_fp_mask(j)
                f = ((f & mask) >> (1 << j)) | ((f & (65535-mask)) << (1 << j))
              g[6*target+2+j] = x.abs+1
              j += 1
            g[6*target] = out > 0 ? f : 65535-f
            g[6*target+1] = len
          else
            # Split a wide AND into LUTs of at most four inputs.
            prev = 0 ## i64
            j = 0
            while j < len
              k = prev == 0 ? 0 : 1
              u = target ## i64
              if len-j > 4-k
                return false if fresh >= @base
                u = fresh
                fresh += 1
              table = 65535 ## i64
              if prev != 0
                g[6*u+2] = prev
                table = 43690
              while k < 4 && j < len
                arg = a[p+2+j] ## i64
                x = arg > 0 ? parent[arg] : 0-parent[0-arg]
                g[6*u+2+k] = x.abs+1
                m = wassat_fp_mask(k)
                table &= x > 0 ? m : 65535-m
                k += 1
                j += 1
              if u != target
                order[size] = u
                size += 1
              elsif (out < 0) != (f == 65537)
                table = 65535-table
              g[6*u] = table
              g[6*u+1] = k
              prev = u
          known[v] = 1
          order[size] = target
          size += 1
        v += 1
      break if size == old
      pass += 1
    @order = i32[size]
    j = 0
    while j < size
      @order[j] = order[j]
      j += 1
    true

  -> mark(first,stop,mask)
    parent = @parent ## i32[]
    scope = @scope ## i32[]
    queue = @queue ## i32[]
    index = @index ## i32[]
    a = @a ## i32[]
    end_at = 0 ## i64
    i = first ## i64
    while i < stop
      ci = @rest[i]
      j = 0
      while j < @cl[ci]
        v = parent[@ls[@cs[ci]+j].abs].abs
        if (scope[v] & mask) == 0
          scope[v] |= mask
          queue[end_at] = v
          end_at += 1
        j += 1
      i += 1
    i = 0
    while i < end_at
      x = index[queue[i]] ## i64
      if x != 0
        p = @defn[x.abs] ## i64
        j = 0
        while j < a[p]
          v = parent[a[p+j+2].abs].abs
          if (scope[v] & mask) == 0
            scope[v] |= mask
            queue[end_at] = v
            end_at += 1
          j += 1
      i += 1
    true

  -> project
    @scope = i32[@sz+1]
    @queue = i32[@sz+1]
    self.mark(@bounds,@tail,65536)
    r = 0
    while r < @height
      part = @parts[r]
      self.mark(part[0],part[1],1 << r)
      self.mark(part[2],part[2]+2,1 << r)
      r += 1
    true

  # Project by dropping entire clauses only. Each retained variable
  # has a distinct local id, even when two variables are equivalent.
  -> local(mask,ids,rows,owner)
    scope = @scope ## i32[]
    parent = @parent ## i32[]
    ls = @ls ## i64[]
    cs = @cs ## i64[]
    cl = @cl ## i64[]
    live = ids ## i32[]
    v = 1 ## i64
    size = 1 ## i64
    rows.push([1])
    while v <= @sz
      if (scope[parent[v].abs] & (mask | 65536)) != 0
        size += 1
        live[v+1] = size
      v += 1
    ci = 0 ## i64
    while ci < @nc
      off = cs[ci] ## i64
      j = 0 ## i64
      while j < cl[ci] && live[ls[off+j].abs+1] != 0
        j += 1
      if j == cl[ci]
        row = []
        j = 0
        while j < cl[ci]
          x = ls[off+j] ## i64
          u = live[x.abs+1] ## i64
          row.push(x < 0 ? 0-u : u)
          j += 1
        wassat_query_keep(owner,row,row.size*8)
        rows.push(row)
      ci += 1
    j = 0
    while j < @args.size
      live[@input+j] = live[@args[j]+1]
      j += 1
    j = 0
    while j < @ports.size
      x = @ports[j]
      live[@input+@args.size+j] = x == 0 ? -1 : (x < 0 ? 0-live[1-x] : live[1+x])
      j += 1
    size

  # Optional hints for independent replay. A scope is a list of
  # boundaries, alternating between retained and omitted variables.
  -> witness(rows,subset,weights)
    << "c float inputs [@args]"
    k = -1
    while k < subset.size
      mask = 65536
      if k >= 0
        r = subset[k]
        mask |= 1 << r
        row = rows[r]
        << "c float row [weights[k]] [row[1]] [row[2] ? 1 : 0]"
        row[0].each -> (term)
          << "c float product [term[0]] [term[1]] [term[2]] [term[3]] [term[4]]"
        p = @start[self.product(r,0)]-@base-@args.size
        stop = @start[self.adder(r,@width-1)+12]-@base-@args.size+1
        fields = []
        while p < stop
          fields.push(@ports[p])
          p += 1
        << "c float ports [fields]"
      scope = []
      prev = false
      v = 1
      while v <= @sz
        take = (@scope[@parent[v].abs] & mask) != 0
        scope.push(v) if take != prev
        prev = take
        v += 1
      scope.push(v) if prev
      << "c float scope [scope]"
      k += 1
    true
