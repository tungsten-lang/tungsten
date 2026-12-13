# SAT-only search for idempotent quasigroups with (y*x)*(x*y) = x.
# Restrict the table to automorphisms rotating equal-sized blocks of
# symbols simultaneously. A miss only rules out a particular proposal.
use model_proposal

-> wassat_quasi_shift(x, k, period) (i64 i64 i64) i64
  x - x%period + (x+k)%period

# Each rotation uses a different row and column, so checking the first
# cell suffices against the rotation-invariant partial table. Values in
# the table are one-based, reserving zero for unfilled cells.
-> wassat_quasi_orbit(n, period, table, rows, cols, x, y, z, add) (i64 i64 i64[] i64[] i64[] i64 i64 i64 bool) bool
  if add && (table[x*n+y] != 0 || ((rows[x] | cols[y]) & (1<<z)) != 0)
    return false
  k = 0 ## i64
  while k < period
    a = wassat_quasi_shift(x,k,period) ## i64
    b = wassat_quasi_shift(y,k,period) ## i64
    c = wassat_quasi_shift(z,k,period) ## i64
    table[a*n+b] = add ? c+1 : 0
    rows[a] ^= 1<<c
    cols[b] ^= 1<<c
    k += 1
  true

# If x*y=z and y*x=w, the law forces w*z=x and z*w=y. The four
# symbols are distinct by idempotence and row/column uniqueness.
-> wassat_quasi_fill(n, period, table, rows, cols, pos, meta, deadline) (i64 i64 i64[] i64[] i64[] i64 i64[] i64) bool
  while pos < n*n && table[pos] != 0
    pos += 1
  return true if pos == n*n
  meta[2] += 1
  return false if meta[2] > 20000 || clock_ms() >= deadline
  x = pos / n ## i64
  y = pos%n ## i64
  z = 0 ## i64
  while z < n
    if wassat_quasi_orbit(n,period,table,rows,cols,x,y,z,true)
      w = 0 ## i64
      while w < n
        if w != z && wassat_quasi_orbit(n,period,table,rows,cols,y,x,w,true)
          if wassat_quasi_orbit(n,period,table,rows,cols,w,z,x,true)
            if wassat_quasi_orbit(n,period,table,rows,cols,z,w,y,true)
              return true if wassat_quasi_fill(n,period,table,rows,cols,pos+1,meta,deadline)
              wassat_quasi_orbit(n,period,table,rows,cols,z,w,y,false)
            wassat_quasi_orbit(n,period,table,rows,cols,w,z,x,false)
          wassat_quasi_orbit(n,period,table,rows,cols,y,x,w,false)
        w += 1
      wassat_quasi_orbit(n,period,table,rows,cols,x,y,z,false)
    z += 1
  false

-> wassat_quasi_table(n, table, meta, deadline) (i64 i64[] i64[] i64) bool
  return false if n < 4 || n > 16 || n*(n-1)%4 != 0
  rows = i64[n]
  cols = i64[n]
  i = 0 ## i64
  while i < n
    table[i*n+i] = i+1
    rows[i] = 1<<i
    cols[i] = 1<<i
    i += 1
  meta[0] = n
  period = 3 ## i64
  while period <= n
    if n%period == 0
      meta[1] = period
      if wassat_quasi_fill(n,period,table,rows,cols,0,meta,deadline)
        return true
    period += 2
  false

# An array lookup has one clause for each addressed data bit. Exactly
# one of its address bits is tied to a bit of the source cell by binary
# clauses. Group lookups by that bit and read the signed target codes.
# Unit exclusions imply the data bits of forbidden symbols. Collect
# those implications too, independent of clause and literal order.
-> wassat_quasi_lookups(lits, offs, lens, nc, nv, cells, bits, data, tied, codes, excluded) (i64[] i64[] i64[] i64 i64 i64 i64 i64[] i64[] i8[] i64[]) bool
  occ = i64[nv+1]
  units = i64[nv+1]
  count = 0 ## i64
  ci = 0 ## i64
  width = 2*bits+1 ## i64
  size = cells*bits ## i64
  while ci < nc
    off = offs[ci] ## i64
    if lens[ci] == width
      count += 1
      j = off ## i64
      while j < off+width
        x = lits[j] ## i64
        occ[x < 0 ? -x : x] += 1
        j += 1
    elsif lens[ci] == 1
      x = lits[off]
      units[x < 0 ? -x : x] = x < 0 ? -1 : 1
    ci += 1
  return false if count != cells*size
  v = 1 ## i64
  d = 0 ## i64
  u = 0 ## i64
  while v <= nv
    if occ[v] == cells
      d += 1
      data[v] = d
    if units[v] != 0
      u += 1
      units[v] *= u
    v += 1
  return false if d != size || u != 2*cells

  source = i64[nv+1]
  lengths = i64[u]
  h = 0 ## i64
  ci = 0
  while ci < nc
    if lens[ci] == 2
      j = 0
      while j < 2
        x = lits[offs[ci]+j]
        y = lits[offs[ci]+1-j] ## i64
        v = x < 0 ? -x : x
        d = data[y < 0 ? -y : y]
        if d > 0
          if occ[v] == size
            if tied[d] == 0
              h += 1
              tied[d] = h
            return false if source[v] != 0 && source[v] != tied[d]
            source[v] = tied[d]
          if x*units[v] > 0
            k = (x < 0 ? -units[v] : units[v])-1 ## i64
            return false if lengths[k] >= bits
            excluded[k*bits+lengths[k]] = y < 0 ? -d : d
            lengths[k] += 1
        j += 1
    ci += 1
  return false if h != cells
  ci = 0
  while ci < nc
    if lens[ci] == width
      h = 0
      d = 0
      j = offs[ci]
      while j < offs[ci]+width
        x = lits[j]
        v = x < 0 ? -x : x
        if source[v] != 0
          return false if h != 0
          h = source[v]
        if data[v] != 0
          return false if d != 0
          d = x < 0 ? -data[v] : data[v]
        j += 1
      return false if d == 0 || h == 0
      k = (h-1)*size+(d < 0 ? -d : d)-1
      return false if codes[k] != 0
      codes[k] = d < 0 ? -1 : 1
    ci += 1
  true

# The signed vector over all data bits identifies the symbol demanded
# by a lookup. Equal vectors name the same row. Exactly two symbols
# are forbidden in each off-diagonal cell, its row and its column.
-> wassat_quasi_decode(n, bits, tied, codes, excluded, owner, reps, coord) (i64 i64 i64[] i8[] i64[] i64[] i64[] i64[]) bool
  cells = n*(n-1) ## i64
  size = cells*bits ## i64
  rows = i64[cells+1]
  count = 0 ## i64
  h = 1 ## i64
  while h <= cells
    i = 0 ## i64
    while i < count
      j = 0 ## i64
      while j < size && codes[reps[i]+j] == codes[(h-1)*size+j]
        j += 1
      break if j == size
      i += 1
    if i == count
      return false if count == n
      reps[i] = (h-1)*size
      count += 1
    rows[h] = i
    h += 1
  return false if count != n
  forbid = i64[cells+1]
  k = 0 ## i64
  while k < excluded.size
    h = 0
    possible = (1<<n)-1 ## i64
    j = 0
    while j < bits
      x = excluded[k+j] ## i64
      d = x < 0 ? -x : x ## i64
      return false if d == 0
      if tied[d] != 0
        return false if h != 0
        h = tied[d]
      i = 0
      while i < n
        possible &= (1<<i) ^ -1 if codes[reps[i]+d-1]*x < 0
        i += 1
      j += 1
    return false if h == 0 || popcount(possible) != 1
    forbid[h] |= possible
    j = 0
    while j < bits
      x = excluded[k+j]
      d = x < 0 ? -x : x
      return false if owner[d] != 0 && owner[d] != h
      owner[d] = h
      j += 1
    k += bits
  seen = i8[n*n]
  h = 1
  while h <= cells
    other = forbid[h] ^ (1<<rows[h]) ## i64
    return false if popcount(forbid[h]) != 2 || popcount(other) != 1
    pos = rows[h]*n+cttz(other) ## i64
    return false if seen[pos] != 0
    seen[pos] = 1
    coord[h] = pos
    h += 1
  true

-> wassat_quasi_model(formula, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 1 || nv > 32768 || nc < 1 || nc > 300000 || clock_ms() >= deadline
  return nil if formula["flat_lits_bits"] == 32
  lens = formula["flat_lens"]
  units = 0
  ci = 0
  while ci < nc
    units += 1 if lens[ci] == 1
    ci += 1
  n = 4
  while n <= 16 && 2*n*(n-1) < units
    n += 1
  cells = n*(n-1)
  return nil if n > 16 || units != 2*cells || cells%4 != 0
  bits = 1
  while (1<<bits) < n
    bits += 1
  size = cells*bits
  return nil if nc < cells*size || nv < size+2*cells
  data = i64[nv+1]
  tied = i64[size+1]
  codes = i8[cells*size]
  excluded = i64[2*size]
  return nil unless wassat_quasi_lookups(formula["flat_lits"],formula["flat_offs"],lens,nc,nv,cells,bits,data,tied,codes,excluded)
  owner = i64[size+1]
  reps = i64[n]
  coord = i64[cells+1]
  return nil unless wassat_quasi_decode(n,bits,tied,codes,excluded,owner,reps,coord)
  table = i64[n*n]
  meta = i64[3]
  return nil unless wassat_quasi_table(n,table,meta,deadline)
  values = i8[nv+1]
  v = 1
  while v <= nv
    d = data[v]
    if d > 0
      return nil if owner[d] == 0
      symbol = table[coord[owner[d]]]-1
      values[v] = codes[reps[symbol]+d-1]
    v += 1
  model = wassat_proposal_complete(formula,values,deadline)
  return nil if model == nil
  {"lane": "quasigroup", "model": model, "meta": meta}
