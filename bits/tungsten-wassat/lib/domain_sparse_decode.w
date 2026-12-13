# Disjoint positive domains with negative binary exclusions. Selecting one
# value per domain preserves every positive row, including optional AMO-free
# encodings. Unsupported clauses or contradictory units simply decline.
use atomic_stop

-> wassat_sparse_domain_poll(m, stop, deadline) (i64[] i64[] i64) i64
  m[12] += 1
  if wassat_stop_load(stop) != 0
    m[2] = 1
  elsif deadline > 0 && clock_ms() >= deadline
    m[2] = 2
  m[2] != 0 ? 1 : 0

# One choice in b rules out at most max_v |N(v) intersect c| values of
# each other domain c. Subtract that maximum from c's available choices.
# Positive slack guarantees an extension whatever its neighbours choose.
# Remove such domains and return their contributions, queuing each once.
# Parallel edges only overestimate the number of blocked values.
-> wassat_sparse_domain_peel(owner,values,first,allowed,heads,edges,slack,order,
                             peeled,m,stop,nb,deadline) (i32[] i32[] i32[] i8[] i32[] i32[] i32[] i32[] i8[] i64[] i64[] i64 i64) i64
  hits = i32[nb]; last = i32[nb]; touched = i32[nb]; worst = i32[nb]
  size = 0; phase = 0
  while phase < 2
    i = 0
    while i < (phase == 0 ? nb : size)
      return 0 if wassat_sparse_domain_poll(m,stop,deadline) != 0
      b = phase == 0 ? i : order[i]
      nt = 0; at = first[b]
      while at < first[b+1]
        u = values[at]; at += 1
        if allowed[u] != 0
          p = heads[u]
          while p < heads[u+1]
            return 0 if (p & 16383) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
            v = edges[p]; p += 1
            if allowed[v] != 0
              # Count how many choices of c this one value u of b
              # blocks. Reversing the edge gives a different bound.
              c = owner[v]-1
              if last[c] != u
                if last[c] == 0
                  touched[nt] = c; nt += 1
                last[c] = u; hits[c] = 0
              hits[c] += 1
              worst[c] = hits[c] if hits[c] > worst[c]
      while nt > 0
        nt -= 1; c = touched[nt]; last[c] = 0
        if phase == 0
          slack[c] -= worst[c]
        else
          slack[c] += worst[c]
          if peeled[c] == 0 && slack[c] > 0
            order[size] = c; size += 1; peeled[c] = 1
        worst[c] = 0
      i += 1
    if phase == 0
      b = 0
      while b < nb
        if slack[b] > 0
          order[size] = b; size += 1; peeled[b] = 1
        b += 1
    phase += 1
  m[26] = size
  1

-> wassat_sparse_domain_partition(f,m,stop,deadline)
  nv = f["nvars"]; nc = f["flat_ncl"]
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  return nil if nv < 1 || nv > 100000 || nc < 1 || nc > 4000000
  owner = i32[nv+1]; stamp = i32[nv+1]; values = i32[nv]; first = i32[nv+1]
  return nil if offs.size < nc || lens.size < nc
  nb = 0; at = 0; ci = 0
  while ci < nc
    return nil if (ci & 1023) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
    width = lens[ci]; off = offs[ci]; j = 0; positive = true
    return nil if width < 1 || width > 32 || off < 0 || off > lits.size || width > lits.size-off
    while j < width
      lit = lits[off+j]
      return nil if lit == 0 || lit > nv || lit < -nv
      positive = false if lit < 0
      j += 1
    if positive && width >= 2
      previous = owner[lits[off]]; j = 0
      while j < width
        v = lits[off+j]
        return nil if stamp[v] == ci+1 || owner[v] != previous
        stamp[v] = ci+1; j += 1
      if previous != 0
        return nil if first[previous]-first[previous-1] != width
      else
        first[nb] = at; j = 0
        while j < width
          v = lits[off+j]; owner[v] = nb+1; values[at] = v; at += 1; j += 1
        nb += 1; first[nb] = at
    elsif !positive && !(width == 1 || (width == 2 && lits[off] < 0 && lits[off+1] < 0))
      return nil
    m[4] += 1; m[5] += width; ci += 1
  ci = 0
  while ci < nc
    return nil if (ci & 1023) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
    if lens[ci] == 1 && lits[offs[ci]] > 0
      v = lits[offs[ci]]
      if owner[v] == 0
        first[nb] = at; owner[v] = nb+1; values[at] = v; at += 1; nb += 1; first[nb] = at
    ci += 1
  return nil if at != nv || nb < 2
  { "owner": owner, "values": values, "first": first, "nb": nb }

# Do not let the quadratic at-most-one encodings within disjoint domains
# inflate the density used to schedule bounded variable addition. Count
# the interference pairs that remain after choosing one value per domain.
-> wassat_sparse_domain_below_density?(f,density)
  limit = density*f["nvars"]
  deadline = clock_ms()+200
  d = wassat_sparse_domain_partition(f,i64[32],i64[4],deadline)
  return false if d == nil
  owner = d["owner"] ## i32[]
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  ci = 0; nc = f["flat_ncl"]; pairs = 0
  while ci < nc
    return false if (ci & 4095) == 0 && clock_ms() >= deadline
    if lens[ci] == 2
      off = offs[ci]
      if lits[off] < 0 && owner[-lits[off]] != owner[-lits[off+1]]
        pairs += 1
        return false if pairs >= limit
    ci += 1
  true

-> wassat_sparse_domain_prepare(f,m,stop,deadline)
  d = wassat_sparse_domain_partition(f,m,stop,deadline)
  return nil if d == nil
  nv = f["nvars"]; nc = f["flat_ncl"]; nb = d["nb"]
  owner = d["owner"]; values = d["values"]; first = d["first"]
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  allowed = i8[nv+1]; forced = i32[nb]; heads = i32[nv+2]; ne = 0
  v = 1
  while v <= nv
    allowed[v] = 1; v += 1
  ci = 0
  while ci < nc
    return nil if (ci & 1023) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
    off = offs[ci]
    if lens[ci] == 1
      lit = lits[off]; v = lit < 0 ? -lit : lit
      if lit < 0
        allowed[v] = 0
      else
        b = owner[v]-1
        return nil if forced[b] != 0 && forced[b] != v
        forced[b] = v
    elsif lens[ci] == 2 && lits[off] < 0
      u = -lits[off]; v = -lits[off+1]
      if u == v
        allowed[u] = 0
      elsif owner[u] != owner[v]
        heads[u+1] += 1; heads[v+1] += 1; ne += 1
    ci += 1
  b = 0
  while b < nb
    at = first[b]
    while at < first[b+1]
      v = values[at]
      allowed[v] = 0 if forced[b] != 0 && forced[b] != v
      at += 1
    b += 1
  v = 1
  while v <= nv+1
    heads[v] += heads[v-1]; v += 1
  edges = i32[2*ne]; ids = i32[2*ne]; cursor = i32[nv+1]
  v = 1
  while v <= nv
    cursor[v] = heads[v]; v += 1
  ci = 0; e = 0
  while ci < nc
    return nil if (ci & 1023) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
    off = offs[ci]
    if lens[ci] == 2 && lits[off] < 0
      u = -lits[off]; v = -lits[off+1]
      if owner[u] != owner[v]
        p = cursor[u]; edges[p] = v; ids[p] = e; cursor[u] += 1
        p = cursor[v]; edges[p] = u; ids[p] = e; cursor[v] += 1; e += 1
    ci += 1
  remaining = i32[nb]; queue = i32[nb]; qn = 0; qi = 0; b = 0
  while b < nb
    at = first[b]
    while at < first[b+1]
      remaining[b] += allowed[values[at]]; at += 1
    return nil if remaining[b] == 0
    if remaining[b] == 1
      queue[qn] = b; qn += 1
    b += 1
  while qi < qn
    return nil if wassat_sparse_domain_poll(m,stop,deadline) != 0
    b = queue[qi]; qi += 1; at = first[b]
    while allowed[values[at]] == 0
      at += 1
    u = values[at]; p = heads[u]
    while p < heads[u+1]
      return nil if (p & 16383) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
      v = edges[p]; c = owner[v]-1
      if allowed[v] != 0
        allowed[v] = 0; remaining[c] -= 1; m[24] += 1
        return nil if remaining[c] == 0
        if remaining[c] == 1
          queue[qn] = c; qn += 1
      p += 1
  m[1] = 1; m[3] = nb; m[25] = ne
  # Reuse the singleton propagation queue and domain sizes.
  peeled = i8[nb]
  return nil if wassat_sparse_domain_peel(owner,values,first,allowed,heads,edges,
    remaining,queue,peeled,m,stop,nb,deadline) == 0
  { "owner": owner, "values": values, "first": first, "allowed": allowed,
    "peeled": peeled, "order": queue,
    "heads": heads, "edges": edges, "ids": ids, "nv": nv, "nb": nb, "ne": ne }
