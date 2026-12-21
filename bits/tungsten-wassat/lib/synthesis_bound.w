# Lower bounds for two-output Boolean circuit synthesis. Let an input
# inversion or an output inversion cost nothing. A binary function using
# both arguments is then either XOR or one of four signed conjunctions.
# Table bits are ordered by input assignment, lowest input bit first.
-> wassat_synth_normal(x, mask) (i64 i64) i64
  (x & 1) == 0 ? x : x^mask

# Search for a circuit of at most 'left' gates. A timeout must behave as
# a possible circuit. There is no need to add a constant, a projection,
# or the complement of an available signal to a shortest circuit.
-> wassat_synth_possible(wires, n, mask, first, second, left, work) (i64[] i64 i64 i64 i64 i64 i64[]) bool
  work[0] += 1
  if (work[0] & 4095) == 0 && clock_ms() >= work[1]
    work[2] = 1
    return true
  missing = (first == 0 ? 0 : 1) + (second == 0 ? 0 : 1) ## i64
  return true if missing == 0
  return false if missing > left
  i = 1 ## i64
  while i < n
    a = wires[i] ## i64
    j = 0 ## i64
    while j < i
      b = wires[j] ## i64
      j += 1
      op = 0 ## i64
      while op < 5
        x = a^b ## i64
        x = a&b if op == 1
        x = a & (b^mask) if op == 2
        x = (a^mask)&b if op == 3
        x = a|b if op == 4
        op += 1
        next if x == 0 || (missing == left && x != first && x != second)
        k = 0 ## i64
        while k < n && wires[k] != x
          k += 1
        next if k < n
        wires[n] = x
        u = first == x ? 0 : first ## i64
        v = second == x ? 0 : second ## i64
        return true if wassat_synth_possible(wires,n+1,mask,u,v,left-1,work)
    i += 1
  false

-> wassat_synth_pin(n, bit) (i64 i64) i64
  pin = 0 ## i64
  i = 0 ## i64
  while i < (1<<n)
    pin |= 1<<i if (i & (1<<bit)) != 0
    i += 1
  pin

# If two primary inputs feed only the first gate, the four joint
# assignments have at most two distinct pairs of residual functions.
# Test every possible first pair for this compression.
-> wassat_synth_separate(n, a, b) (i64 i64 i64) bool
  i = 1 ## i64
  while i < n
    j = 0 ## i64
    while j < i
      mask = (wassat_synth_pin(n,i)|wassat_synth_pin(n,j)) ^ ((1<<(1<<n))-1) ## i64
      count = 0 ## i64
      t = 0 ## i64
      while t < 4
        d = ((t&1)<<i)+((t>>1)<<j) ## i64
        k = 0 ## i64
        while k < t
          e = ((k&1)<<i)+((k>>1)<<j) ## i64
          break if ((((a>>d)^(a>>e))|((b>>d)^(b>>e)))&mask) == 0
          k += 1
        count += 1 if k == t
        t += 1
      return false if count < 3
      j += 1
    i += 1
  true

# Neither target may be a primary input up to inversion. If no pair
# compresses, some primary input feeds at least two distinct gates.
# Fixing that input to zero removes both gates, since each becomes a
# constant or a possibly inverted wire. Refute every choice of input.
-> wassat_synth_lower(n, gates, a, b, work) (i64 i64 i64 i64 i64[]) bool
  return false if n < 3 || n > 5 || gates < 2 || gates > 7 || work.size < 3 || clock_ms() >= work[1]
  full = (1<<(1<<n))-1 ## i64
  a = wassat_synth_normal(a,full)
  b = wassat_synth_normal(b,full)
  return false if a == 0 || b == 0 || a == b || !wassat_synth_separate(n,a,b)
  wires = i64[n+gates]
  i = 0 ## i64
  while i < n
    p = wassat_synth_pin(n,i) ## i64
    return false if p == a || p == b
    wires[i] = wassat_synth_pin(n-1,i) if i < n-1
    i += 1
  rows = 1<<(n-1) ## i64
  mask = (1<<rows)-1 ## i64
  i = 0
  while i < n
    x = 0 ## i64
    y = 0 ## i64
    r = 0 ## i64
    while r < rows
      z = r+((r>>i)<<i) ## i64
      x |= ((a>>z)&1)<<r
      y |= ((b>>z)&1)<<r
      r += 1
    y = 0 if y == x
    j = 0 ## i64
    while j < n-1
      x = 0 if wires[j] == x
      y = 0 if wires[j] == y
      j += 1
    return false if wassat_synth_possible(wires,n-1,mask,x,y,gates-2,work)
    i += 1
  work[2] == 0 && clock_ms() < work[1]

# Selectors choose two earlier wires per gate. Each assignment row has
# its own wire variables, but the four function bits and the selectors
# must be shared by every row. Only clauses used by this relaxation
# need checking. Extra clauses cannot create a smaller circuit.
+ WassatSynthesis
  ro :n, :gates, :start, :names, :table

  # The compact proof routes exactly one source per port. The lower
  # bound itself can just pick any active source.
  -> exclusive
    group = 0
    while group < 2*@gates
      i = @start[group]
      while i < @start[group]+@len[group]
        j = @start[group]
        while j < i
          return false if @binary[i*@stride+j] != -1 && @binary[j*@stride+i] != -1
          j += 1
        i += 1
      group += 1
    true

  -> new(nv)
    @stride = nv+1
    @unit = i8[@stride]
    @binary = i8[@stride*@stride]
    @start = i32[16]; @len = i32[16]; @groups = 0
    @names = i32[12*32]; @table = i32[7*4]
    @seen = i32[7*12*12]

  # A positive consecutive disjunction is an at-least-one selector.
  # From a satisfying assignment one can pick any active value.
  -> index(ls, cs, cl, nc, nl) (i64[] i64[] i64[] i64 i64) bool
    return false if ls.size < nl || cs.size < nc || cl.size < nc
    c = 0; p = 0
    while c < nc
      return false if cs[c] != p || cl[c] < 1 || cl[c] > nl-p
      x = ls[p]
      consecutive = x > 0
      j = 0
      while j < cl[c]
        v = ls[p+j]
        return false if v == 0 || v.abs >= @stride
        consecutive = false if v != x+j
        j += 1
      if cl[c] == 1
        @unit[x.abs] = x > 0 ? 1 : -1
      elsif cl[c] == 2 && x < 0
        y = ls[p+1]
        @binary[-x*@stride+y.abs] = y > 0 ? 1 : -1
      elsif consecutive
        return false if @groups >= 16
        @start[@groups] = x
        @len[@groups] = cl[c]
        @groups += 1
      p += cl[c]
      c += 1
    return false if p != nl || @groups < 8 || (@groups & 1) != 0
    @n = @len[0]; @gates = (@groups-2)/2
    return false if @n < 3 || @n > 5 || @len[@groups-2] != @gates || @len[@groups-1] != @gates
    @rows = 1<<@n
    g = 0
    while g < @gates
      return false if @len[2*g] != @n+g || @len[2*g+1] != @n+g
      a = @start[2*g]; b = @start[2*g+1]
      return false if a+@n+g > b || b+@n+g > @start[2*g+2]
      i = 0
      while i < @n+g
        j = 0
        while j <= i
          return false if @binary[(b+j)*@stride+a+i] != -1
          j += 1
        i += 1
      g += 1
    true

  -> wire(pin, row, v) (i64 i64 i64) bool
    return false if v <= 0
    slot = 32*pin+row
    return @names[slot] == v if @names[slot] != 0
    @names[slot] = v
    if pin < @n
      expected = (row & (1<<pin)) == 0 ? -1 : 1
      return false if @unit[v] != expected
    true

  # Under the selected pair and operand values the remaining two
  # literals encode equality of the output and a shared table entry.
  -> row(ls, cs, cl, c, g, i, j) (i64[] i64[] i64[] i64 i64 i64 i64) bool
    key = 144*g+12*i+j
    r = @seen[key]
    return false if r >= @rows
    @seen[key] += 1
    p = cs[c]
    a = ls[p+2]; b = ls[p+3]; v = -ls[p+5]
    return false unless wire(i,r,a) && wire(j,r,b) && wire(@n+g,r,v)
    k = 0
    while k < 8
      return false if cl[c+k] != 6
      t = cs[c+k]
      return false if ls[t] != ls[p] || ls[t+1] != ls[p+1]
      return false if ls[t+2] != (k < 4 ? a : -a) || ls[t+3] != ((k & 2) == 0 ? b : -b)
      bit = 4*g+(k>>1)
      entry = (k & 1) == 0 ? ls[t+4] : -ls[t+4]
      return false if entry < 1 || ls[t+5] != ((k & 1) == 0 ? -v : v)
      @table[bit] = entry if @table[bit] == 0
      return false if @table[bit] != entry
      k += 1
    true

  -> definitions(ls, cs, cl, nc) (i64[] i64[] i64[] i64) bool
    c = 0
    count = 0
    while c < nc
      p = cs[c]
      if cl[c] == 6 && ls[p] < 0 && ls[p+1] < 0
        x = -ls[p]; y = -ls[p+1]
        g = 0
        while g < @gates && x >= @start[2*g+2]
          g += 1
        if g < @gates
          i = x-@start[2*g]; j = y-@start[2*g+1]
          if i >= 0 && i < j && j < @n+g
            return false if c+8 > nc || !row(ls,cs,cl,c,g,i,j)
            count += 1
            c += 8
            next
      c += 1
    g = 0
    while g < @gates
      count -= @rows*(@n+g)*(@n+g-1)/2
      g += 1
    count == 0

  -> target(group) (i64) i64
    result = 0
    r = 0
    while r < @rows
      g = 0
      while g < @gates
        v = @names[32*(@n+g)+r]
        sign = @binary[(@start[group]+g)*@stride+v]
        return -1 if sign == 0
        result |= 1<<r if g == 0 && sign > 0
        return -1 if ((result>>r) & 1) != (sign > 0 ? 1 : 0)
        g += 1
      r += 1
    result

  -> refute(f, work)
    ls = f["flat_lits"]; cs = f["flat_offs"]; cl = f["flat_lens"]
    nc = f["flat_ncl"]
    return false unless index(ls,cs,cl,nc,f["flat_nlits"]) && definitions(ls,cs,cl,nc)
    a = target(@groups-2); b = target(@groups-1)
    return false if a < 0 || b < 0
    work[3] = @n; work[4] = @gates
    wassat_synth_lower(@n,@gates,a,b,work)

-> wassat_synthesis_bound(f, deadline, work)
  return false if work.size < 5 || clock_ms() >= deadline || f["flat_lits_bits"] == 32
  nv = f["nvars"]; nc = f["flat_ncl"]
  return false if nv < 8 || nv > 1024 || nc < 64 || nc > 500000 || f["flat_nlits"] < nc
  work[0] = 0; work[1] = deadline; work[2] = 0
  WassatSynthesis.new(nv).refute(f,work)
