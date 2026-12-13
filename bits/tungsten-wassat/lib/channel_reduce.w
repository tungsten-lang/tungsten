# Quotient an exact cover by equal choices, retaining the map back to
# the original variables. Zero denotes a choice that cannot be selected.
use domain_channels

-> wassat_channel_root(parent,x) (i32[] i64) i64
  while parent[x] != x
    x = parent[x]
  x

# The original domains are disjoint and all remaining clauses are
# exclusions. It is safe to require exactly one value from each domain.
# On merging choices take the union of their exclusions, including these
# within-domain ones. A choice excluding itself must be false.
-> wassat_channel_exclusions(count,raw,number,rank,parent,heads,edges,offset,ban,chain,mark,m,stop,deadline) (i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[] i64[] i64) i64
  x = 1
  while x <= count
    chain[x] = 0; mark[x] = 0
    r = parent[x]
    if r != 0 && r != x
      chain[x] = chain[r]; chain[r] = x
    x += 1
  at = 0; r = 1
  while r <= count
    return 0 if (r & 255) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
    offset[r] = at
    x = parent[r] == r ? r : 0
    while x > 0
      v = raw[x]; p = heads[v]
      while p < heads[v+1]
        u = parent[number[edges[p]]]; p += 1
        if u != 0 && mark[u] != r
          mark[u] = r; ban[at] = u; at += 1
      p = x
      while p > 1 && rank[p-1] == rank[x]
        p -= 1
      while p <= count && rank[p] == rank[x]
        u = parent[p]
        if p != x && u != 0 && mark[u] != r
          mark[u] = r; ban[at] = u; at += 1
        p += 1
      x = chain[x]
    r += 1
  offset[r] = at
  1

# Mark choices excluded by every member of some row. Reuse the same
# counters for the next row by clearing only the touched neighbourhood.
-> wassat_channel_prune(n,rows,offset,ban,hits,dead) (i64 i32[] i32[] i32[] i32[] i8[]) i64
  b = 0; removed = 0
  while b < n*WASSAT_CHANNEL_STRIDE
    j = 1
    while j <= rows[b]
      v = rows[b+j]; p = offset[v]
      while p < offset[v+1]
        u = ban[p]; p += 1; hits[u] += 1
        if (hits[u] == rows[b] || u == v) && dead[u] == 0
          dead[u] = 1; removed += 1
      j += 1
    j = 1
    while j <= rows[b]
      v = rows[b+j]; p = offset[v]
      while p < offset[v+1]
        hits[ban[p]] = 0; p += 1
      j += 1
    b += WASSAT_CHANNEL_STRIDE
  removed

# Two exact-one rows agreeing everywhere except for x and y imply x=y.
# Return -1 for a duplicate row and 1 for a new equivalence.
-> wassat_channel_match(rows,a,b,parent) (i32[] i64 i64 i32[]) i64
  size = rows[a]
  return 0 if rows[b] != size
  i = 1; j = 1; x = 0; y = 0
  while i <= size || j <= size
    if j > size || (i <= size && rows[a+i] < rows[b+j])
      return 0 if x != 0
      x = rows[a+i]; i += 1
    elsif i > size || rows[a+i] > rows[b+j]
      return 0 if y != 0
      y = rows[b+j]; j += 1
    else
      i += 1; j += 1
  return -1 if x == 0
  return 0 if size == 1
  x = wassat_channel_root(parent,x); y = wassat_channel_root(parent,y)
  return 0 if x == y
  if x < y
    parent[y] = x
  else
    parent[x] = y
  1

-> wassat_channel_normalize(n,rows,parent) (i64 i32[] i32[]) i64
  at = 0
  while at < n*WASSAT_CHANNEL_STRIDE
    j = 1; size = 0
    while j <= rows[at]
      v = parent[rows[at+j]]; j += 1
      next if v == 0
      p = size
      while p > 0 && rows[at+p] > v
        rows[at+p+1] = rows[at+p]; p -= 1
      rows[at+p+1] = v; size += 1
    return 0 if size == 0
    rows[at] = size
    at += WASSAT_CHANNEL_STRIDE
  1

# The minimum representative always comes from the earliest original
# domain. Keep the original domains ahead of any duplicate derived row.
-> wassat_channel_reduce(n,count,raw,number,rank,parent,heads,edges,offset,ban,rows,priority,m,stop,deadline) (i64 i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[] i64[] i64) i64
  chain = i32[count+1]; mark = i32[count+1]; dead = i8[count+1]
  x = 1
  while x <= count
    parent[x] = x; x += 1
  pass = 0
  while pass < 32
    pass += 1
    return 0 if wassat_channel_normalize(n,rows,parent) == 0
    return 0 if wassat_channel_exclusions(count,raw,number,rank,parent,heads,edges,offset,ban,chain,mark,m,stop,deadline) == 0
    x = 1
    while x <= count
      chain[x] = 0; x += 1
    changed = wassat_channel_prune(n,rows,offset,ban,chain,dead)
    # Wait until all self-excluding choices have gone before equating
    # rows. In particular, two aliases in one row cannot both be true.
    if changed == 0
      length = 0; i = 0
      while i < n
        return 0 if (i & 63) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
        b = i*WASSAT_CHANNEL_STRIDE; j = 0
        while j < length
          delta = wassat_channel_match(rows,j*WASSAT_CHANNEL_STRIDE,b,parent)
          break if delta < 0
          changed += delta; j += 1
        if j == length
          if length < i
            p = 0
            while p <= rows[b]
              rows[length*WASSAT_CHANNEL_STRIDE+p] = rows[b+p]; p += 1
            priority[length] = priority[i]
          length += 1
        i += 1
      n = length
    return n if changed == 0
    x = 1
    while x <= count
      r = wassat_channel_root(parent,x)
      parent[x] = dead[r] == 0 ? r : 0
      x += 1
  0

-> wassat_channel_before(rows,a,b) (i32[] i64 i64) bool
  i = 0
  while i <= rows[a]
    return rows[a+i] < rows[b+i] if rows[a+i] != rows[b+i]
    i += 1
  false

# Activate a derived row once the earliest owner of every alternative
# has appeared. Break ties by width and then by the choices themselves.
-> wassat_channel_schedule(n,rows,rank,priority,order) (i64 i32[] i32[] i32[] i32[]) i64
  i = 0
  while i < n
    a = i*WASSAT_CHANNEL_STRIDE
    if priority[i] < 0
      j = 1
      while j <= rows[a]
        v = rank[rows[a+j]]
        priority[i] = v if v > priority[i]
        j += 1
    at = i
    while at > 0
      j = order[at-1]
      break if priority[j] < priority[i]
      break if priority[j] == priority[i] && !wassat_channel_before(rows,a,j*WASSAT_CHANNEL_STRIDE)
      order[at] = j; at -= 1
    order[at] = i; i += 1
  n

# In a second schedule give earlier access to the scarce channels. Within
# the dense half, move domains narrower than the midrange to the front.
# Preserve pressure order in both subsequences, including derived rows.
-> wassat_channel_narrow(domains,rank,count,priority,order,alternate) (i64 i32[] i64 i32[] i32[] i32[]) i64
  widths = i32[domains]; x = 1
  while x <= count
    widths[rank[x]] += 1; x += 1
  low = widths[0]; high = low; i = 1
  while i < domains
    low = widths[i] if widths[i] < low
    high = widths[i] if widths[i] > high
    i += 1
  at = 0; changed = 0; part = 0
  while part < 2
    i = 0
    while i < order.size
      row = order[i]; b = priority[row]
      narrow = 2*b < domains && 2*widths[b] < low+high
      if narrow == (part == 0)
        changed = 1 if i != at
        alternate[at] = row; at += 1
      i += 1
    part += 1
  changed
