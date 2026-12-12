# A thin box has a chain of four-square rings between its two caps.
# Grow a connected patch from each cap. Each horizontal run must descend
# from a square on the preceding ring. This is a restriction on proposals,
# not on the original solver. Other nets still reach the unrestricted walk.
use box_net_walk

# Enumerate directed forests on a cycle of four. Each square is either a
# root or points to its left or right neighbor. Reject pointers in a loop.
# A stored offset selects one of the seven positions around each root.
-> wassat_net_forests(patterns) (i64[]) i64
  parent = i64[4]
  z = 0 ## i64
  code = 0 ## i64
  while code < 81
    rest = code ## i64
    root = 0 ## i64
    j = 0 ## i64
    while j < 4
      parent[j] = rest%3 - 1
      root |= 1<<j if parent[j] == 0
      rest = rest / 3
      j += 1
    j = 0
    while j < 4
      x = j ## i64
      d = 0 ## i64
      hops = 0 ## i64
      while parent[x] != 0 && hops < 4
        d -= parent[x]
        x = (x+parent[x]+4)&3
        hops += 1
      break if hops == 4
      patterns[z+j] = 7*x+3+d
      j += 1
    if j == 4
      patterns[z+4] = root
      z += 5
    code += 1
  z

# Verify the two rails and the four-cycle at every level in the decoded
# surface. A step on the other box carries both a square and a rotation.
-> wassat_net_rings(g, n, length, ring, near, jump, neighbors) (i64[] i64 i64 i64[] i64[] i64[] i64[]) bool
  seen = i8[n]
  x = g[9] ## i64
  i = 0 ## i64
  while i < length
    start = x ## i64
    j = 0 ## i64
    while j < 4
      return false if x < 2 || x >= n || seen[x] != 0
      seen[x] = 1
      ring[4*i+j] = x
      return false if g[48*x+1] != 0
      if i > 0
        prev = ring[4*(i-1)+j] ## i64
        return false if g[48*prev+6] != x || g[48*prev+7] != 0
      x = g[48*x]
      j += 1
    return false if x != start
    x = g[48*start+6]
    i += 1
  cap = 0 ## i64
  while cap < 2
    j = 0 ## i64
    while j < 4
      square = ring[cap*4*(length-1)+j] ## i64
      d = 0 ## i64
      while d < 4 && g[48*cap+3*d] != square
        d += 1
      return false if d == 4
      near[4*cap+j] = 3*d+48*cap
      j += 1
    cap += 1
  i = 0
  while i < 16*n
    off = 3072+3*i ## i64
    jump[i] = 4*g[off]+g[off+1]
    neighbors[i >> 4] |= 1 << g[off]
    i += 1
  true

# Every unassigned square must remain reachable from a vertical continuation
# or, before starting the opposite patch, from the far cap.
-> wassat_net_reachable(frontier, used, all, neighbors) (i64 i64 i64 i64[]) bool
  frontier &= (used ^ -1)
  while frontier != 0
    used |= frontier
    return true if used == all
    add = 0 ## i64
    while frontier != 0
      v = ccall_nobox("__w_bit_cttz_u64",frontier) ## i64
      add |= neighbors[v]
      frontier &= frontier-1
    frontier = add & (used ^ -1)
  false

# Reject a closed belt, a three-sided corner, and three edges of a planar
# quad. Choose the first vertical connection in each run as its unique root.
-> wassat_net_links(h, vertical, prev, root) (i64 i64 i64 i64) bool
  return false if h == 15 || popcount(h)+popcount(root) != 4
  j = 0 ## i64
  while j < 4
    k = (j+1)&3 ## i64
    links = ((vertical >> j)&1) + ((vertical >> k)&1) + ((h >> j)&1) ## i64
    links += (prev >> j)&1 if prev >= 0
    return false if links == 3
    if ((h >> j)&1) == 0
      while ((vertical >> k)&1) == 0
        return false if ((h >> k)&1) == 0
        k = (k+1)&3
      return false if ((root >> k)&1) == 0
    j += 1
  true

-> wassat_net_strip(g, s, m, ring, near, jump, neighbors, patterns, count, work,
                     labels, depth, split, used, prev, stop, deadline) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64[] i64[] i64 i64 i64 i64 i64[] i64) bool
  m[31] += 1
  if (m[31]&1023) == 1
    return false if wassat_stop_load(stop) != 0 || clock_ms() >= deadline
  n = m[0] ## i64
  length = (n-2) >> 2 ## i64
  if depth == length
    i = 0 ## i64
    while i < n
      s[i] = labels[i] >> 2
      s[64+i] = labels[i]&3
      i += 1
    score = wassat_box_net_evaluate(g,s,m) ## i64
    return false if m[18] != 1 || m[19]+m[20]+m[21]+m[22] != 0
    z = wassat_box_net_copy(s,192,0,n)
    z = wassat_box_net_copy(s,256,64,n)
    m[24] += 1
    return true
  cap = (depth < split ? 0 : 1) ## i64
  row = 4*(cap == 0 ? depth : length-1-(depth-split)) ## i64
  base = 28*depth ## i64
  fresh = depth == 0 || depth == split
  r = 0 ## i64
  while r < (depth == split ? 4 : 1)
    labels[1] = 4*m[2]+r if depth == split
    frontier = 0 ## i64
    j = 0 ## i64
    while j < 4
      u = 0 ## i64
      if fresh
        a = near[4*cap+j] ## i64
        t = jump[4*labels[cap]+(a%48) / 3] ## i64
        u = (t & -4) + ((t-g[a+1]+4) & 3)
      else
        u = jump[4*labels[ring[row+j+(cap == 0 ? -4 : 4)]]+2+cap]
      frontier |= 1 << (u >> 2)
      center = base+7*j+3 ## i64
      work[center] = u
      j += 1
    open = used ## i64
    open ^= 1<<m[2] if cap == 0
    if wassat_net_reachable(frontier,open,(1<<n)-1,neighbors)
      j = 0
      while j < 4
        center = base+7*j+3
        k = 1 ## i64
        while k <= 3
          work[center+k] = jump[4*work[center+k-1]]
          work[center-k] = jump[4*work[center-k+1]+1]
          k += 1
        j += 1
      z = 0 ## i64
      while z < count
        taken = used ## i64
        vertical = 0 ## i64
        j = 0
        while j < 4
          u = work[base+patterns[z+j]]
          bit = 1 << (u >> 2) ## i64
          break if (taken & bit) != 0
          taken |= bit
          labels[ring[row+j]] = u
          vertical |= 1<<j if u == work[base+7*j+3]
          j += 1
        if j == 4
          h = 0 ## i64
          j = 0
          while j < 4
            h |= 1<<j if jump[4*labels[ring[row+j]]] == labels[ring[row+((j+1)&3)]]
            j += 1
          if wassat_net_links(h,vertical,fresh ? -1 : prev,patterns[z+4])
            return true if wassat_net_strip(g,s,m,ring,near,jump,neighbors,patterns,count,work,
              labels,depth+1,split,taken,h,stop,deadline)
            return false if m[31] >= 1000000 || ((m[31]&1023) == 1 && (wassat_stop_load(stop) != 0 || clock_ms() >= deadline))
        z += 5
    r += 1
  false

-> wassat_box_net_strip(g, s, m, stop, deadline)
  n = m[0]
  return false if n < 10 || n > 62 || n%4 != 2 || clock_ms() >= deadline
  length = (n-2) / 4
  ring = i64[n]
  near = i64[8]
  jump = i64[16*n]
  neighbors = i64[n]
  return false unless wassat_net_rings(g,n,length,ring,near,jump,neighbors)
  patterns = i64[405]
  count = wassat_net_forests(patterns)
  split = length > 3 ? length-2 : 1
  labels = i64[n]
  labels[0] = 4*m[1]
  used = (1<<m[1]) | (1<<m[2])
  wassat_net_strip(g,s,m,ring,near,jump,neighbors,patterns,count,i64[28*length],
    labels,0,split,used,-1,stop,deadline)
