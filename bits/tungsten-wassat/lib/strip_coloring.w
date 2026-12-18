# Recover a triangular lattice from a graph whose edges join sites
# approximately one unit apart. Nearby sites have many common neighbors.
# The embedding and the periodicity below are guesses for a model only.
# Neither an inconsistent embedding nor an impossible period refutes a CNF.
use solver
use preprocess

WASSAT_STRIP_DEGREE = 192

# The first color in each disjunction is enough to suggest a conflict
# graph. Collapse repeated edges, including those given in both directions.
-> wassat_strip_graph(lits, offs, lens, nc, n, colors, adj, degree) (i64[] i64[] i64[] i64 i64 i64 i32[] i32[]) i64
  ci = 0 ## i64
  while ci < n
    return 0 if lens[ci] != colors || lits[offs[ci]] != 1+ci*colors
    ci += 1
  maximum = 0 ## i64
  while ci < nc
    return 0 if lens[ci] != 2
    a = -1-lits[offs[ci]] ## i64
    b = -1-lits[offs[ci]+1] ## i64
    ci += 1
    next if a < 0 || b < 0 || a%colors != 0 || b%colors != 0
    u = a / colors ## i64
    v = b / colors ## i64
    return 0 if u == v
    j = 0 ## i64
    while j < degree[u] && adj[u*WASSAT_STRIP_DEGREE+j] != v
      j += 1
    next if j < degree[u]
    return 0 if degree[u] >= WASSAT_STRIP_DEGREE || degree[v] >= WASSAT_STRIP_DEGREE
    adj[u*WASSAT_STRIP_DEGREE+degree[u]] = v
    adj[v*WASSAT_STRIP_DEGREE+degree[v]] = u
    degree[u] += 1
    degree[v] += 1
    maximum = degree[u] if degree[u] > maximum
    maximum = degree[v] if degree[v] > maximum
  maximum

# Keep at most six strong overlaps per site. Boundaries can have fewer.
-> wassat_strip_neighbors(n, adj, degree, near, deadline) (i64 i32[] i32[] i32[] i64) bool
  hits = i32[n]
  seen = i32[n]
  u = 0 ## i64
  while u < n
    return false if degree[u] < 4 || ((u & 127) == 0 && clock_ms() >= deadline)
    count = 0 ## i64
    i = 0 ## i64
    while i < degree[u]
      v = adj[u*WASSAT_STRIP_DEGREE+i] ## i64
      j = 0 ## i64
      while j < degree[v]
        z = adj[v*WASSAT_STRIP_DEGREE+j] ## i64
        if hits[z] == 0
          seen[count] = z
          count += 1
        hits[z] += 1
        j += 1
      i += 1
    base = 6*u ## i64
    j = 0 ## i64
    while j < count
      z = seen[j] ## i64
      if z != u && (10*hits[z] >= 3*degree[u] || 10*hits[z] >= 3*degree[z])
        k = base ## i64
        while k < base+6 && near[k] > 0 && hits[near[k]-1] >= hits[z]
          k += 1
        if k < base+6
          t = base+5 ## i64
          while t > k
            near[t] = near[t-1]
            t -= 1
          near[k] = z+1
      j += 1
    j = 0
    while j < count
      hits[seen[j]] = 0
      j += 1
    u += 1
  i = 0 ## i64
  while i < n*6
    if near[i] > 0
      v = near[i]-1 ## i64
      k = 0 ## i64
      while k < 6 && near[6*v+k] != i / 6+1
        k += 1
      near[i] = 0 if k == 6
    i += 1
  true

# Two adjacent elementary triangles form a parallelogram. Start in
# the interior and reflect the opposite corner across each shared edge.
# Double the second coordinate so both coordinates are integral.
-> wassat_strip_embed(n, degree, maximum, near, xs, ys, placed) (i64 i32[] i64 i32[] i32[] i32[] i8[]) i64
  queue = i32[3*n]
  size = 0 ## i64
  i = 0 ## i64
  while i < 6*n && size == 0
    u = i / 6 ## i64
    v = near[i]-1 ## i64
    if v >= 0 && degree[u] == maximum && degree[v] == maximum
      j = 0 ## i64
      while j < 6 && size == 0
        z = near[6*u+j]-1 ## i64
        if z >= 0 && degree[z] == maximum
          k = 0 ## i64
          while k < 6 && near[6*v+k] != z+1
            k += 1
          if k < 6
            queue[0] = u
            queue[1] = v
            queue[2] = z
            placed[u] = 1
            placed[v] = 1
            placed[z] = 1
            ys[v] = 2
            xs[z] = 1
            ys[z] = 1
            size = 3
        j += 1
    i += 1
  return 0 if size == 0
  i = 0
  while i < size
    base = i-i%3 ## i64
    a = queue[i] ## i64
    b = queue[base+(i+1)%3] ## i64
    c = queue[base+(i+2)%3] ## i64
    i += 1
    other = -1 ## i64
    count = 0 ## i64
    j = 0 ## i64
    while j < 6
      z = near[6*a+j]-1 ## i64
      if z >= 0 && z != c
        k = 0 ## i64
        while k < 6 && near[6*b+k] != z+1
          k += 1
        if k < 6
          other = z
          count += 1
      j += 1
    if count == 1 && placed[other] == 0
      xs[other] = xs[a]+xs[b]-xs[c]
      ys[other] = ys[a]+ys[b]-ys[c]
      placed[other] = 1
      queue[size] = a
      queue[size+1] = b
      queue[size+2] = other
      size += 3
  size / 3+2

# Infer the set of edge displacements in the interior. Complete a
# missing boundary site only when all its placed neighbors agree on
# a unique position.
-> wassat_strip_extend(n, adj, degree, xs, ys, placed, count, deadline) (i64 i32[] i32[] i32[] i32[] i8[] i64 i64) bool
  allowed = i8[257*257]
  dx = i32[WASSAT_STRIP_DEGREE]
  dy = i32[WASSAT_STRIP_DEGREE]
  size = 0 ## i64
  u = 0 ## i64
  while u < n
    if placed[u] != 0
      j = 0 ## i64
      while j < degree[u]
        v = adj[u*WASSAT_STRIP_DEGREE+j] ## i64
        if placed[v] != 0
          a = xs[u]-xs[v] ## i64
          b = ys[u]-ys[v] ## i64
          return false if a.abs > 128 || b.abs > 128
          key = (128+a)*257+128+b ## i64
          if allowed[key] == 0
            return false if size == dx.size
            allowed[key] = 1
            dx[size] = a
            dy[size] = b
            size += 1
        j += 1
    u += 1
  while count < n
    before = count ## i64
    u = 0
    while u < n
      if placed[u] == 0
        return false if clock_ms() >= deadline
        base = u*WASSAT_STRIP_DEGREE ## i64
        first = 0 ## i64
        while first < degree[u] && placed[adj[base+first]] == 0
          first += 1
        if first < degree[u]
          anchor = adj[base+first] ## i64
          hits = 0 ## i64
          k = 0 ## i64
          while k < size && hits < 2
            x = xs[anchor]+dx[k] ## i64
            y = ys[anchor]+dy[k] ## i64
            j = first+1
            while j < degree[u]
              v = adj[base+j]
              if placed[v] != 0
                a = x-xs[v]
                b = y-ys[v]
                break if a.abs > 128 || b.abs > 128 || allowed[(128+a)*257+128+b] == 0
              j += 1
            if j == degree[u]
              xs[u] = x
              ys[u] = y
              hits += 1
            k += 1
          if hits == 1
            count += 1
            placed[u] = 1
      u += 1
    return false if before == count
  true

# Try the three lattice axes as the length of the strip.
-> wassat_strip_orient(n, xs, ys) (i64 i32[] i32[]) i64
  turn = 0 ## i64
  while turn < 3
    left = xs[0] ## i64
    right = left ## i64
    bottom = ys[0] ## i64
    top = bottom ## i64
    i = 1 ## i64
    while i < n
      left = xs[i] if xs[i] < left
      right = xs[i] if xs[i] > right
      bottom = ys[i] if ys[i] < bottom
      top = ys[i] if ys[i] > top
      i += 1
    height = top-bottom+1 ## i64
    if height%2 == 0 && height*(right-left+1) == 2*n
      seen = i8[n]
      i = 0
      while i < n
        xs[i] -= left
        ys[i] -= bottom
        cell = xs[i]*(height / 2)+ys[i] / 2 ## i64
        return 0 if seen[cell] != 0
        seen[cell] = 1
        i += 1
      return height
    i = 0
    while i < n
      x = xs[i] ## i64
      xs[i] = (x+ys[i]) / 2
      ys[i] = (ys[i]-3*x) / 2
      i += 1
    turn += 1
  0

# Fold consecutive strips onto a single period. Odd translations also
# reflect vertically to preserve the staggered rows. Rotate the palette
# by one color per translation. For each pair of sites record the
# forbidden differences of their local colors.
-> wassat_strip_fold(n, colors, height, period, adj, degree, xs, ys, sites, shift, diff) (i64 i64 i64 i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[]) i64
  cells = period*(height / 2) ## i64
  u = 0 ## i64
  while u < n
    step = xs[u] / period ## i64
    y = (step*period)%2 == 0 ? ys[u] : height-1-ys[u] ## i64
    sites[u] = (xs[u]%period)*(height / 2)+y / 2
    shift[u] = step%colors
    u += 1
  count = 0 ## i64
  u = 0
  while u < n
    j = 0 ## i64
    while j < degree[u]
      v = adj[u*WASSAT_STRIP_DEGREE+j] ## i64
      if sites[u] < sites[v]
        index = sites[u]*cells+sites[v] ## i64
        bit = 1 << ((shift[u]+colors-shift[v])%colors) ## i64
        if (diff[index] & bit) == 0
          diff[index] |= bit
          count += 1
      elsif sites[u] == sites[v] && shift[u] == shift[v]
        return 0
      j += 1
    u += 1
  count

-> wassat_strip_clauses(colors, cells, diff, lits, offs, lens) (i64 i64 i32[] i64[] i64[] i64[])
  # Break simultaneous rotation of all colors.
  lits[0] = 1
  lens[0] = 1
  at = 1 ## i64
  ci = 1 ## i64
  i = 0 ## i64
  while i < cells
    offs[ci] = at
    lens[ci] = colors
    ci += 1
    c = 0 ## i64
    while c < colors
      lits[at] = i*colors+c+1
      at += 1
      c += 1
    i += 1
  i = 0
  while i < diff.size
    mask = diff[i] ## i64
    while mask != 0
      d = ctz(mask) ## i64
      mask &= mask-1
      c = 0
      while c < colors
        offs[ci] = at
        lens[ci] = 2
        ci += 1
        lits[at] = -1-(i / cells)*colors-c
        lits[at+1] = -1-(i%cells)*colors-(c+d)%colors
        at += 2
        c += 1
    i += 1

-> wassat_strip_period(formula, n, colors, height, period, adj, degree, xs, ys)
  cells = period*(height / 2)
  return nil if cells > 2048
  sites = i32[n]
  shift = i32[n]
  diff = i32[cells*cells]
  count = wassat_strip_fold(n,colors,height,period,adj,degree,xs,ys,sites,shift,diff)
  return nil if count == 0 || count*colors > 1000000
  nv = cells*colors
  nc = 1+cells+count*colors
  lits = i64[1+nv+2*count*colors]
  offs = i64[nc]
  lens = i64[nc]
  wassat_strip_clauses(colors,cells,diff,lits,offs,lens)
  f = {"nvars": nv, "flat_ncl": nc, "flat_nlits": lits.size, "flat_lits": lits,
       "flat_offs": offs, "flat_lens": lens}
  solver = Wassat.from_flat(nv,wassat_raw_artifact(f,nv),0)
  solver.disable_walk
  result = solver.solve_assuming_budget([],25000)
  return nil unless result["status"] == 1
  local = result["model"]
  model = i64[n*colors]
  i = 0
  while i < model.size
    v = i / colors
    selected = local[sites[v]*colors+(i%colors+colors-shift[v])%colors] > 0
    model[i] = selected ? i+1 : -1-i
    i += 1
  return nil unless wassat_model_satisfies?(formula,model)
  model

-> wassat_strip_model(formula, colors, deadline, work)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if colors < 3 || colors > 8 || nv%colors != 0 || formula["flat_lits_bits"] == 32
  n = nv / colors
  return nil if n < 64 || n > 20000 || nc < 8*nv || nc > 16000000 || clock_ms() >= deadline
  adj = i32[n*WASSAT_STRIP_DEGREE]
  degree = i32[n]
  maximum = wassat_strip_graph(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],nc,n,colors,adj,degree)
  return nil if maximum < 16
  near = i32[n*6]
  return nil unless wassat_strip_neighbors(n,adj,degree,near,deadline)
  xs = i32[n]
  ys = i32[n]
  placed = i8[n]
  count = wassat_strip_embed(n,degree,maximum,near,xs,ys,placed)
  work[0] = count
  return nil if count*2 < n
  return nil unless wassat_strip_extend(n,adj,degree,xs,ys,placed,count,deadline)
  height = wassat_strip_orient(n,xs,ys)
  work[1] = height
  return nil if height == 0
  span = 0
  u = 0
  while u < n
    j = 0
    while j < degree[u]
      dx = xs[u]-xs[adj[u*WASSAT_STRIP_DEGREE+j]]
      span = dx if dx > span
      j += 1
    u += 1
  period = span / 2
  while period >= 2 && period <= span+2 && clock_ms() < deadline
    work[2] = period
    model = wassat_strip_period(formula,n,colors,height,period,adj,degree,xs,ys)
    return model if model != nil
    period += 1
  nil
