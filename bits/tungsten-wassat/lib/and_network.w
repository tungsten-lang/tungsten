# Exhaust an AND/inverter network with shuffled variables and clauses.
# A gate is accepted only when the ternary and both binary implications
# agree. Topological order is recovered from dependencies. The stored
# word for a gate represents its signed output, so even a negated output
# costs no extra inversion at execution time.
-> wassat_network_pair(lits,offs,head,link,nv,x,y) (i64[] i64[] i32[] i32[] i64 i64 i64) bool
  edge = head[nv+x] ## i64
  while edge > 0
    k = edge-1 ## i64
    return true if lits[offs[k >> 1]+1-(k & 1)] == y
    edge = link[k]
  false

# One operand is a fixed input. The other unit asserts an output.
# Compile a straight-line sequence of offsets and complement masks.
-> wassat_network_program(lits,offs,lens,nv,nc,pins,code,stats) (i64[] i64[] i64[] i64 i64 i32[] i64[] i64[]) bool
  head = i32[2*nv+1]; link = i32[2*nc]
  c = 0 ## i64
  while c < nc
    if lens[c] == 2
      j = 0 ## i64
      while j < 2
        x = lits[offs[c]+j] ## i64
        link[2*c+j] = head[nv+x]
        head[nv+x] = 2*c+j+1
        j += 1
    c += 1
  sign = i8[nv+1]
  left = i32[nv+1]; right = i32[nv+1]
  c = 0
  while c < nc
    if lens[c] == 3
      p = offs[c] ## i64
      j = 0 ## i64
      while j < 3
        s = lits[p+j] ## i64
        a = -lits[p+(j+1)%3] ## i64
        b = -lits[p+(j+2)%3] ## i64
        if wassat_network_pair(lits,offs,head,link,nv,-s,a) && wassat_network_pair(lits,offs,head,link,nv,-s,b)
          v = s.abs ## i64
          return false if sign[v] != 0
          sign[v] = s < 0 ? -1 : 1
          left[v] = a; right[v] = b
          break
        j += 1
      return false if j == 3
    elsif lens[c] != 1 && lens[c] != 2
      return false
    c += 1
  fixed = 0 ## i64
  root = 0 ## i64
  c = 0
  while c < nc
    if lens[c] == 1
      x = lits[offs[c]] ## i64
      if sign[x.abs] == 0
        return false if fixed != 0
        fixed = x
      else
        return false if root != 0
        root = x
    c += 1
  return false if root == 0 || fixed == 0
  ready = i8[nv+1]
  count = 0 ## i64
  v = 1 ## i64
  while v <= nv
    if sign[v] == 0
      ready[v] = 1
      sign[v] = 1
      if v != fixed.abs
        return false if count >= 32
        pins[count] = v
        count += 1
    v += 1
  size = 0 ## i64
  while ready[root.abs] == 0
    old = size ## i64
    v = 1
    while v <= nv
      a = left[v] ## i64
      b = right[v] ## i64
      if ready[v] == 0 && ready[a.abs] != 0 && ready[b.abs] != 0
        code[size] = a.abs*64
        code[size+1] = b.abs*64
        code[size+2] = v*64
        code[size+3] = a*sign[a.abs] < 0 ? -1 : 0
        code[size+4] = b*sign[b.abs] < 0 ? -1 : 0
        size += 5
        ready[v] = 1
      v += 1
    return false if old == size
  stats[1] = count
  stats[2] = size
  stats[3] = fixed
  stats[4] = root*sign[root.abs]
  true

# Each tile covers 4096 assignments. Lower input bits cycle within
# the tile, upper bits are constant. Repeat valuations for small cones.
-> wassat_network_exhaust(pins,code,stats,data) (i32[] i64[] i64[] i64[]) bool
  count = stats[1] ## i64
  size = stats[2] ## i64
  fixed = stats[3] ## i64
  goal = stats[4] ## i64
  j = 0 ## i64
  while j < 64
    data[fixed.abs*64+j] = fixed > 0 ? -1 : 0
    j += 1
  i = 0 ## i64
  while i < count && i < 12
    a = 64*pins[i] ## i64
    k = 0 ## i64
    while k < 4096
      data[a+(k >> 6)] |= 1 << (k & 63) if ((k >> i) & 1) != 0
      k += 1
    i += 1
  base = 0 ## i64
  while base < (1 << count)
    return false if (base & 1048575) == 0 && clock_ms() >= stats[0]
    i = 12
    while i < count
      a = 64*pins[i]
      word = -((base >> i) & 1) ## i64
      j = 0
      while j < 64
        data[a+j] = word
        j += 1
      i += 1
    p = 0 ## i64
    while p < size
      a = code[p]
      b = code[p+1] ## i64
      c = code[p+2] ## i64
      x = code[p+3] ## i64
      y = code[p+4] ## i64
      j = 0
      while j < 64
        data[c+j] = (data[a+j] ^ x) & (data[b+j] ^ y)
        j += 1
      p += 5
    j = 0
    while j < 64
      return false if data[64*goal.abs+j] != (goal > 0 ? 0 : -1)
      j += 1
    base += 4096
  clock_ms() < stats[0]

-> wassat_and_network(f,stats)
  nv = f["nvars"]
  nc = f["flat_ncl"]
  return false if nv < 2 || nv > 16000 || nc > 3*nv || f["flat_lits_bits"] == 32
  pins = i32[32]; code = i64[5*nv]
  return false unless wassat_network_program(f["flat_lits"],f["flat_offs"],f["flat_lens"],nv,nc,pins,code,stats)
  wassat_network_exhaust(pins,code,stats,i64[64*(nv+1)])
