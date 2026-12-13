# Project disjoint domains onto exact covers. A candidate ordering of the
# values suggests columns. Only actual exclusions justify using a column.
use domain_sparse_decode

WASSAT_CHANNEL_MAX_DOMAINS = 1536
WASSAT_CHANNEL_MAX_ROWS = 3072
WASSAT_CHANNEL_STRIDE = 33

# Number each component in breadth-first order, ignoring pruned values.
-> wassat_channel_component(start,queue,index,owner,first,values,allowed,peeled,heads,edges,m,stop,deadline) (i64 i32[] i32[] i32[] i32[] i32[] i8[] i8[] i32[] i32[] i64[] i64[] i64) i64
  queue[0] = start; index[start] = 1; size = 1; i = 0
  while i < size
    return 0 if wassat_sparse_domain_poll(m,stop,deadline) != 0
    b = queue[i]; i += 1; j = first[b]
    while j < first[b+1]
      v = values[j]; j += 1
      next if allowed[v] == 0
      p = heads[v]
      while p < heads[v+1]
        u = edges[p]; p += 1; c = owner[u]-1
        if allowed[u] != 0 && peeled[c] == 0 && index[c] == 0
          queue[size] = c; size += 1; index[c] = size
  size

# Strip off the least constrained domain repeatedly. The fraction of
# incompatible pairs estimates the pressure of a neighbour. Reversing
# this elimination order puts the densest part of the problem first.
-> wassat_channel_order(n,queue,index,owner,first,values,allowed,peeled,heads,edges,order,m,stop,deadline) (i64 i32[] i32[] i32[] i32[] i32[] i8[] i8[] i32[] i32[] i32[] i64[] i64[] i64) i64
  degree = i32[n*n]; size = i32[n]; pressure = f64[n]; used = i8[n]
  i = 0
  while i < n
    return 0 if wassat_sparse_domain_poll(m,stop,deadline) != 0
    b = queue[i]; j = first[b]
    while j < first[b+1]
      v = values[j]; j += 1
      next if allowed[v] == 0
      size[i] += 1; p = heads[v]
      while p < heads[v+1]
        u = edges[p]; p += 1; c = owner[u]-1
        degree[i*n+index[c]-1] += 1 if allowed[u] != 0 && peeled[c] == 0
    i += 1
  i = 0
  while i < n
    j = 0
    while j < n
      a = degree[i*n+j]
      pressure[i] += a / (~1.0*size[i]*size[j]) if a != 0
      j += 1
    i += 1
  left = n
  while left > 0
    i = 0; best = -1
    while i < n
      best = i if used[i] == 0 && (best < 0 || pressure[i] < pressure[best])
      i += 1
    left -= 1; order[left] = queue[best]; used[best] = 1
    j = 0
    while j < n
      a = degree[best*n+j]
      pressure[j] -= a / (~1.0*size[best]*size[j]) if a != 0
      j += 1
  1

# Every row has a length followed by at most 32 sorted compact identifiers.
# Values are aligned from the right so a shorter domain uses a suffix.
-> wassat_channel_number(n,order,first,values,allowed,raw,number,rank,rows) (i64 i32[] i32[] i32[] i8[] i32[] i32[] i32[] i32[]) i64
  i = 0; count = 0
  while i < n
    b = order[i]; j = first[b]; base = i*WASSAT_CHANNEL_STRIDE
    start = count+1
    while j < first[b+1]
      v = values[j]; j += 1
      next if allowed[v] == 0
      count += 1; p = count
      while p > start && raw[p-1] > v
        raw[p] = raw[p-1]; p -= 1
      raw[p] = v
    rows[base] = count-start+1; p = start
    while p <= count
      number[raw[p]] = p; rank[p] = i
      rows[base+1+p-start] = p; p += 1
    i += 1
  count

# An edge certifies that no aligned column can be shared. Repeated CNF
# clauses must not compensate for a missing exclusion.
-> wassat_channel_graph(n,rows,raw,number,rank,heads,edges,adj,m,stop,deadline) (i64 i32[] i32[] i32[] i32[] i32[] i32[] i8[] i64[] i64[] i64) i64
  mask = i64[n]; i = 0
  while i < n
    return 0 if wassat_sparse_domain_poll(m,stop,deadline) != 0
    base = i*WASSAT_CHANNEL_STRIDE; width = rows[base]; col = 0
    while col < width
      v = raw[rows[base+width-col]]; p = heads[v]
      while p < heads[v+1]
        x = number[edges[p]]; p += 1
        next if x == 0
        j = rank[x]; r = j*WASSAT_CHANNEL_STRIDE
        if j < i && rows[r] > col && rows[r+rows[r]-col] == x
          mask[j] |= 1 << col
      col += 1
    j = 0
    while j < i
      smaller = rows[j*WASSAT_CHANNEL_STRIDE]
      smaller = width if smaller > width
      if mask[j] == (1 << smaller)-1
        adj[i*n+j] = 1; adj[j*n+i] = 1
      mask[j] = 0; j += 1
    i += 1
  1

# A clique of k domains with at most k columns uses every column exactly
# once. Enumerate it from its last widest member. The node and row caps
# only limit the added constraints, never the original problem.
-> wassat_channel_cliques(n,k,depth,size,adj,pool,path,rows,state,m,stop,deadline) (i64 i64 i64 i64 i8[] i32[] i32[] i32[] i64[] i64[] i64[] i64) i64
  state[1] += 1
  if (state[1] & 1023) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
    return 0
  if depth == k
    return 0 if state[0]+k > WASSAT_CHANNEL_MAX_ROWS
    col = 0
    while col < k
      at = state[0]*WASSAT_CHANNEL_STRIDE; i = 0
      while i < k
        b = path[i]*WASSAT_CHANNEL_STRIDE
        if rows[b] > col
          rows[at] += 1; rows[at+rows[at]] = rows[b+rows[b]-col]
        i += 1
      state[0] += 1; col += 1
    return 1
  base = (depth-1)*n; i = 0
  while depth+size-i >= k
    return 0 if state[1] >= 200000
    v = pool[base+i]; i += 1
    path[depth] = v; j = i; left = 0
    while j < size
      u = pool[base+j]; j += 1
      if adj[v*n+u] != 0
        pool[base+n+left] = u; left += 1
    if depth+1+left >= k
      return 0 if wassat_channel_cliques(n,k,depth+1,left,adj,pool,path,rows,state,m,stop,deadline) == 0
  1

-> wassat_channel_columns(n,adj,rows,m,stop,deadline) (i64 i8[] i32[] i64[] i64[] i64) i64
  state = i64[2]; state[0] = n
  pool = i32[32*n]; path = i32[32]; i = 0
  while i < n
    k = rows[i*WASSAT_CHANNEL_STRIDE]; size = 0; path[0] = i; j = 0
    while j < n
      w = rows[j*WASSAT_CHANNEL_STRIDE]
      if adj[i*n+j] != 0 && (w < k || (w == k && j < i))
        pool[size] = j; size += 1
      j += 1
    if size+1 >= k
      break if wassat_channel_cliques(n,k,1,size,adj,pool,path,rows,state,m,stop,deadline) == 0
    i += 1
  state[0]
