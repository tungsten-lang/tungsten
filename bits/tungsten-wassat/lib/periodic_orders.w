# Order-encoded cyclic scheduling. A chain of d-1 signed bits linked
# by implications has d possible values (the number of false bits).
# Each binary implication is read from the original formula. A greedy
# path cover is sufficient, including after renumbering and sign flips.
-> wassat_periodic_chains(lits,offs,lens,nv,nc,d,pos) (i64[] i64[] i64[] i64 i64 i64 i32[]) bool
  before = i32[nv+1]
  after = i32[nv+1]
  sign = i32[nv+1]
  i = 0
  while i < nc
    i += 1
    next if lens[i-1] != 2
    p = offs[i-1]
    x = 0-lits[p]; y = lits[p+1]
    a = x.abs; b = y.abs
    next if a == b || after[a] != 0 || before[b] != 0
    next if (sign[a] != 0 && sign[a] != x) || (sign[b] != 0 && sign[b] != y)
    left = a; right = b
    count = 2
    while before[left] != 0
      left = before[left]
      count += 1
    while after[right] != 0
      right = after[right]
      count += 1
    # Closing a path back to its own head would lose its first bit.
    next if count >= d || left == b
    sign[a] = x; sign[b] = y
    after[a] = b; before[b] = a
  total = 0
  i = 1
  while i <= nv
    if before[i] == 0
      v = i
      len = 0
      while v != 0
        total += 1
        len += 1
        pos[v] = sign[v] < 0 ? 0-total : total
        v = after[v]
      return false if len != d-1
    i += 1
  total == nv

# A clause on two chains forbids a rectangle of value pairs. Empty
# rectangles and clauses outside this projection can be ignored.
-> wassat_periodic_rows(lits,offs,lens,nc,d,n,pos,rows,edges) (i64[] i64[] i64[] i64 i64 i64 i32[] i32[] i8[]) i64
  count = 0
  i = 0
  while i < nc
    i += 1
    next if lens[i-1] < 2 || lens[i-1] > 4
    a = -1; b = -1
    lo = 0; hi = d-1
    low = 0; high = d-1
    j = 0
    while j < lens[i-1]
      x = lits[offs[i-1]+j]
      lit = x < 0 ? 0-pos[0-x] : pos[x]
      v = lit.abs-1
      u = v / (d-1)
      t = v % (d-1)
      if a < 0 || a == u
        a = u
        lo = t+1 if lit > 0 && lo <= t
        hi = t if lit < 0 && hi > t
      elsif b < 0 || b == u
        b = u
        low = t+1 if lit > 0 && low <= t
        high = t if lit < 0 && high > t
      else
        break
      j += 1
    next if b < 0 || j < lens[i-1] || lo > hi || low > high
    edges[a*n+b] = 1; edges[b*n+a] = 1
    rows[count] = a; rows[count+1] = b
    rows[count+2] = lo; rows[count+3] = hi
    rows[count+4] = low; rows[count+5] = high
    count += 6
  count

# Restrict attention to a dense subproblem. For every pair, retain
# a relative displacement if ANY absolute placement of that displacement
# survives the rectangles. The relaxed problem is translation invariant
# even if the original problem is not. Fixing one origin is then sound.
-> wassat_periodic_project(rows,used,labels,m,d,allow,deadline) (i32[] i64 i32[] i64 i64 i64[] i64) i64
  blocked = i8[m*m*d*d]
  i = 0
  while i < used
    a = labels[rows[i]]-1
    b = labels[rows[i+1]]-1
    if a >= 0 && b >= 0
      return -1 if clock_ms() >= deadline
      x = rows[i+2]
      while x <= rows[i+3]
        y = rows[i+4]
        while y <= rows[i+5]
          if a < b
            blocked[((a*m+b)*d+x)*d+y] = 1
          else
            blocked[((b*m+a)*d+y)*d+x] = 1
          y += 1
        x += 1
    i += 6
  pressure = i32[m]
  a = 0
  while a < m
    b = a+1
    while b < m
      t = 0
      while t < d
        x = 0
        while x < d && blocked[((a*m+b)*d+x)*d+(x+t)%d] != 0
          x += 1
        if x < d
          x = 0
          while x < d
            y = (x+t)%d
            allow[2*((a*m+b)*d+x)+y/60] |= 1 << (y%60)
            allow[2*((b*m+a)*d+y)+x/60] |= 1 << (x%60)
            x += 1
        else
          pressure[a] += 1; pressure[b] += 1
        t += 1
      b += 1
    a += 1
  best = 0
  i = 1
  while i < m
    best = i if pressure[i] > pressure[best]
    i += 1
  best

-> wassat_periodic_dfs(allow,stack,m,d,depth,left,work) (i64[] i64[] i64 i64 i64 i64 i64[]) i64
  return 1 if left == 0
  work[1] += 1
  return 0 if (work[1] & 8191) == 0 && clock_ms() >= work[0]
  base = depth*2*m
  best = d+1
  u = -1
  scan = left
  while scan != 0
    i = ctz(scan)
    scan &= scan-1
    size = popcount(stack[base+2*i])+popcount(stack[base+2*i+1])
    if size < best
      best = size
      u = i
  rest = left ^ (1 << u)
  part = 0
  while part < 2
    choices = stack[base+2*u+part]
    while choices != 0
      x = 60*part+ctz(choices)
      choices &= choices-1
      scan = rest
      ok = true
      while scan != 0
        j = ctz(scan)
        scan &= scan-1
        p = 2*((u*m+j)*d+x)
        off = base+2*j
        l = stack[off] & allow[p]
        h = stack[off+1] & allow[p+1]
        if (l | h) == 0
          ok = false
          break
        stack[off+2*m] = l
        stack[off+2*m+1] = h
      if ok
        result = wassat_periodic_dfs(allow,stack,m,d,depth+1,rest,work)
        return result if result != -1
    part += 1
  -1

-> wassat_periodic_orders(f,work)
  nv = f["nvars"]; nc = f["flat_ncl"]
  return false if nv < 1000 || nv > 24000 || nc < nv || nc > 300000
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  pos = i32[nv+1]
  d = 120
  while d >= 12
    if nv % (d-1) == 0 && nv / (d-1) <= 200 && wassat_periodic_chains(lits,offs,lens,nv,nc,d,pos)
      break
    d -= 1
  return false if d < 12
  n = nv / (d-1)
  edges = i8[n*n]
  rows = i32[6*nc]
  used = wassat_periodic_rows(lits,offs,lens,nc,d,n,pos,rows,edges)
  # Grow a clique through each seed, preferring common neighbors.
  seed = 0
  tried = i8[n]
  while seed < n
    seed += 1
    next if tried[seed-1] != 0
    labels = i32[n]
    active = i8[n]
    u = seed-1
    m = 0
    while u >= 0 && m < 16
      m += 1
      labels[u] = m
      i = 0
      while i < n
        active[i] = m if active[i] == m-1 && edges[u*n+i] != 0
        i += 1
      u = -1
      best = -1
      i = 0
      while i < n
        if active[i] == m
          score = 0
          j = 0
          while j < n
            score += edges[i*n+j] if active[j] == m
            j += 1
          if score > best
            best = score; u = i
        i += 1
    next if m < 6
    allow = i64[2*m*m*d]
    anchor = wassat_periodic_project(rows,used,labels,m,d,allow,work[0])
    return false if anchor < 0
    stack = i64[2*m*m]
    i = 0
    while i < n
      if labels[i] > 0
        tried[i] = 1
        j = 2*(labels[i]-1)
        stack[j] = d >= 60 ? (1 << 60)-1 : (1 << d)-1
        stack[j+1] = d > 60 ? (1 << (d-60))-1 : 0
      i += 1
    stack[2*anchor] = 1; stack[2*anchor+1] = 0
    work[2] = m; work[3] = d
    status = wassat_periodic_dfs(allow,stack,m,d,0,(1 << m)-1,work)
    return status == -1 if status != 1
  false
