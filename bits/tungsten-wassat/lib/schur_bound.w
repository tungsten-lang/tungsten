# Extract ordered positive domains. Positions one and two are implicit
# singletons. The two choices at position four stand for colors one and
# three. An extra positive clause or a missing color can only restrict
# the coloring, so both can be ignored once all sums are justified.
# A nonempty selection from each row suffices. No mutex is assumed.
-> wassat_schur_domains(lits,offs,lens,nc,nv,domain,head,link,plan) (i64[] i64[] i64[] i64 i64 i32[] i32[] i32[] i64[]) bool
  domain[5] = -1; domain[11] = -1
  n = 2 ## i64
  start = 0 ## i64
  i = 0 ## i64
  while i < nc
    p = offs[i] ## i64
    m = lens[i] ## i64
    return false if m < 2 || m > 5
    pos = 0 ## i64
    j = 0 ## i64
    while j < m
      v = lits[p+j] ## i64
      return false if v.abs > nv || v == 0
      pos += 1 if v > 0
      j += 1
    if pos == m && m != 3
      n += 1
      return false if n > 170
      return false if (n == 4 && m != 2) || (n != 4 && m < 4)
      start = n if m == 5 && start == 0
      j = 0
      while j < m
        k = j ## i64
        k = 2 if n == 4 && j == 1
        domain[5*n+k] = lits[p+j]
        j += 1
    elsif pos == 0 && m <= 3
      # Index negative clauses by the first literal on disk.
      x = 0-lits[p] ## i64
      link[i] = head[x]
      head[x] = i+1
    i += 1
  return false if start < 5 || start > 45 || n-start >= 126
  plan[1] = start
  plan[2] = n
  true

# To forbid x+y=z in one color, a negative clause on any subset of
# the three choices is enough. This includes the x=x doubling case.
-> wassat_schur_forbid(lits,offs,lens,head,link,x,y,z) (i64[] i64[] i64[] i32[] i32[] i64 i64 i64) bool
  return true if x == 0 || y == 0 || z == 0
  k = 0 ## i64
  while k < 3
    v = x ## i64
    v = y if k == 1
    v = z if k == 2
    if v > 0
      ci = head[v]-1 ## i64
      while ci >= 0
        p = offs[ci] ## i64
        a = 0-lits[p+1] ## i64
        if a == x || a == y || a == z
          return true if lens[ci] == 2
          b = 0-lits[p+2] ## i64
          return true if b == x || b == y || b == z
        ci = link[ci]-1
    k += 1
  false

-> wassat_schur_projection(f,plan)
  nc = f["flat_ncl"]; nv = f["nvars"]
  return false if nv < 1 || nv > 1024 || nc > 100000 || f["flat_lits_bits"] == 32
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  domain = i32[855]; head = i32[nv+1]; link = i32[nc]
  return false unless wassat_schur_domains(lits,offs,lens,nc,nv,domain,head,link,plan)
  x = 1
  while 2*x <= plan[2]
    y = x
    while x+y <= plan[2]
      c = 0
      while c < 5
        return false unless wassat_schur_forbid(lits,offs,lens,head,link,domain[5*x+c],domain[5*y+c],domain[5*(x+y)+c])
        c += 1
      y += 1
    x += 1
  true

# A delayed fifth color in a Schur coloring. Enumerate the initial
# four-color patterns up to renaming. In the suffix each bit denotes
# one number. Use two 63-bit limbs so right shifts always zero-fill.
# Members of each class, and their reflection, give all newly forbidden
# sums and absolute differences in a constant number of shifts.
-> wassat_schur_cut(lo,hi,shift) (i64 i64 i64) i64
  return 0 if shift >= 126
  return hi >> (shift-63) if shift >= 63
  (lo >> shift) | (hi << (63-shift))

# Return true if every extension is ruled out. A timeout or an actual
# coloring must leave the original formula undecided.
-> wassat_schur_extend(s,edges,stats,a,b) (i64[] i64[] i64[] i64 i64) bool
  return false if (a | b) == 0
  stats[4] += 1
  return false if (stats[4] & 262143) == 0 && clock_ms() >= stats[0]
  # Count forbidden colors in parallel. Pick a minimum domain, giving
  # priority within a tie to positions where the last color is blocked.
  ab = s[0] & s[1] ## i64
  cd = s[2] & s[3] ## i64
  ef = s[5] & s[6] ## i64
  gh = s[7] & s[8] ## i64
  four = ab & cd ## i64
  four_b = ef & gh ## i64
  return true if ((four & s[4] & a) | (four_b & s[9] & b)) != 0
  u = s[0] | s[1] ## i64
  v = s[2] | s[3] ## i64
  w = s[5] | s[6] ## i64
  z = s[7] | s[8] ## i64
  three = (ab & v) | (cd & u) ## i64
  three_b = (ef & z) | (gh & w) ## i64
  low = a & (four | (three & s[4])) ## i64
  high = b & (four_b | (three_b & s[9])) ## i64
  if (low | high) == 0
    two = ab | cd | (u & v) ## i64
    two_b = ef | gh | (w & z) ## i64
    low = a & (three | (two & s[4]))
    high = b & (three_b | (two_b & s[9]))
    if (low | high) == 0
      low = a & (two | ((u | v) & s[4]))
      high = b & (two_b | ((w | z) & s[9]))
      if (low | high) == 0
        low = a; high = b
    if ((low & s[4]) | (high & s[9])) != 0
      low &= s[4]; high &= s[9]
  j = 0 ## i64
  half = 0 ## i64
  if low != 0
    j = ctz(low)
    a ^= 1 << j
  else
    j = ctz(high)
    b ^= 1 << j
    half = 5
  bit = 1 << j ## i64
  rev = 1 << (62-j) ## i64
  j += 63 if half != 0
  x = j+stats[1] ## i64
  c = 0 ## i64
  while c < 5
    if (s[half+c] & bit) == 0
      p = j*10+c ## i64
      l = s[c] ## i64
      h = s[c+5] ## i64
      y = s[c+10] ## i64
      t = s[c+15] ## i64
      # A prior member r excludes x+r and r-x. The reflected set
      # supplies x-r. The precomputed edges include 2x and x/2.
      f = l | edges[p] | wassat_schur_cut(y,t,x) ## i64
      g = h | edges[p+5] ## i64
      if x < 63
        f |= y << x
        g |= (y >> (63-x)) | (t << x) | (t >> x)
      elsif x < 126
        g |= y << (x-63)
      if j >= stats[1]
        shift = 125+stats[1]-j ## i64
        f |= wassat_schur_cut(s[c+20],s[c+25],shift)
        g |= s[c+25] >> shift if shift < 63
      s[c] = f & 0x7fffffffffffffff
      s[c+5] = g & 0x7fffffffffffffff
      s[c+10+half] |= bit
      s[c+25-half] |= rev
      return false unless wassat_schur_extend(s,edges,stats,a,b)
      s[c+25-half] ^= rev
      s[c+10+half] ^= bit
      s[c] = l; s[c+5] = h
    c += 1
  true

-> wassat_schur_link(edges,base,j) (i64[] i64 i64) i64
  if j < 63
    edges[base] |= 1 << j
  else
    edges[base+5] |= 1 << (j-63)
  0

-> wassat_schur_tail(prefix,s,edges,stats) (i64[] i64[] i64[] i64[]) bool
  start = stats[1] ## i64
  n = stats[2] ## i64
  c = 0 ## i64
  while c < 5
    s[c] = 0; s[c+5] = 0
    p = prefix[c] ## i64
    while p != 0
      x = ctz(p) ## i64
      p &= p-1
      q = prefix[c] ## i64
      while q != 0
        y = x+ctz(q) ## i64
        q &= q-1
        wassat_schur_link(s,c,y-start) if y >= start && y <= n
    x = start
    while x <= n
      j = x-start ## i64
      base = j*10+c ## i64
      edges[base] = 0; edges[base+5] = 0
      wassat_schur_link(edges,base,x+x-start) if x+x <= n
      wassat_schur_link(edges,base,x / 2-start) if (x & 1) == 0 && x / 2 >= start
      p = prefix[c]
      while p != 0
        y = ctz(p)
        p &= p-1
        wassat_schur_link(edges,base,j+y) if x+y <= n
        wassat_schur_link(edges,base,j-y) if j >= y
      x += 1
    c += 1
  a = 0x7fffffffffffffff ## i64
  b = 0 ## i64
  size = n+1-start ## i64
  a = (1 << size)-1 if size < 63
  b = (1 << (size-63))-1 if size > 63 && size < 126
  b = 0x7fffffffffffffff if size == 126
  wassat_schur_extend(s,edges,stats,a,b)

# Colors one through four are interchangeable in the relaxation.
# Open a new class only after every earlier class has appeared.
-> wassat_schur_prefix(prefix,s,edges,stats,x,k) (i64[] i64[] i64[] i64[] i64 i64) bool
  if x == stats[1]
    stats[3] += 1
    return false if clock_ms() >= stats[0]
    return wassat_schur_tail(prefix,s,edges,stats)
  bit = 1 << x ## i64
  c = 0 ## i64
  while c < 4 && c <= k
    if (prefix[c+5] & bit) == 0
      old = prefix[c+5] ## i64
      prefix[c] |= bit
      prefix[c+5] |= prefix[c] << x
      next_k = k ## i64
      next_k += 1 if c == k
      return false unless wassat_schur_prefix(prefix,s,edges,stats,x+1,next_k)
      prefix[c] ^= bit
      prefix[c+5] = old
    c += 1
  true

-> wassat_schur_bound(f,plan)
  return false unless wassat_schur_projection(f,plan)
  wassat_schur_prefix(i64[10],i64[30],i64[1260],plan,1,0) && clock_ms() < plan[0]
