# Recover a single-agent box pushing problem from a layered transition
# encoding. A SAT model may omit facts. The invariant is one-way: every
# asserted fact must hold in the simulated state. Never infer a fact just
# because the other values of its domain are false.
#
# Variable (x,t) has number 1+x*h+t, with t=0 the final layer. Compare
# every step to that layer, omitting only the predecessor tests at the
# initial boundary. Those tests are checked against initial units below.
-> wassat_box_layers(lits,offs,lens,lo,hi,h) (i64[] i64[] i64[] i64 i64 i64) i64
  first = hi ## i64
  while first > lo && (-lits[offs[first-1]]-1)%h == 0
    first -= 1
  stride = hi-first ## i64
  boundary = hi-stride*(h-1) ## i64
  return -1 if stride <= 0 || boundary <= lo
  c = first ## i64
  while c < hi
    p = offs[c] ## i64
    return -1 if lits[p] >= 0 || lens[c] < 2
    lag = false
    j = 1 ## i64
    while j < lens[c]
      x = lits[p+j] ## i64
      if (x.abs-1)%h != 0
        return -1 unless lens[c] == 2 && x > 0 && (x-1)%h == 1
        lag = true
      j += 1
    t = 1 ## i64
    while t < h
      if t == h-1 && lag
        break
      r = t == h-1 ? lo : c-t*stride ## i64
      return -1 if r >= boundary && t == h-1
      return -1 if lens[r] != lens[c]
      q = offs[r] ## i64
      j = 0
      while j < lens[c]
        x = lits[p+j]
        return -1 if lits[q+j] != (x > 0 ? x+t : x-t)
        j += 1
      lo += 1 if t == h-1
      t += 1
    c += 1
  lo == boundary ? first : -1

# Three consecutive banks contain actions, state values and transitions.
# Index only actual clauses: mutex pairs, requirements of actions, links
# to prior and subsequent values, and disjunctive supports.
-> wassat_box_index(lits,offs,lens,first,hi,h,a,end_f,pre,post,support,mutex,need) (i64[] i64[] i64[] i64 i64 i64 i64 i64 i32[] i32[] i32[] i8[] i32[]) bool
  c = first ## i64
  while c < hi
    p = offs[c] ## i64
    x = (-lits[p]-1) / h ## i64
    y = lits[p+1] ## i64
    if lens[c] == 2 && y < 0
      z = (-y-1) / h ## i64
      if x >= a && x < end_f && z >= a && z < end_f
        mutex[x*end_f+z] = 1; mutex[z*end_f+x] = 1
    elsif y > 0 && lens[c] == 2 && (y-1)%h == 1
      z = (y-1) / h ## i64
      return false if x < end_f || z < a || z >= end_f
      pre[x] = z
    elsif x < a
      z = (y-1) / h ## i64
      return false if z < end_f || lens[c] != 2 || need[6*x] >= 5
      need[6*x] += 1
      need[6*x+need[6*x]] = z
    elsif x >= end_f && lens[c] == 2 && y > a*h && y <= end_f*h
      post[x] = (y-1) / h
    else
      support[x] = c+1
    c += 1
  true

# Each state value must be supported by an incoming transition.
# Except for persistence, every transition must in turn be supported
# by an action that actually requires that transition.
-> wassat_box_support(lits,offs,lens,h,a,end_f,pre,post,support,need) (i64[] i64[] i64[] i64 i64 i64 i32[] i32[] i32[] i32[]) bool
  x = a ## i64
  while x < pre.size
    if x >= end_f
      return false if post[x] < a
      if pre[x] == post[x]
        x += 1
        next
    c = support[x]-1 ## i64
    return false if c < 0
    j = 1 ## i64
    while j < lens[c]
      y = lits[offs[c]+j] ## i64
      return false if y <= 0
      t = (y-1) / h ## i64
      if x < end_f
        return false if t < end_f || post[t] != x
      else
        return false if t >= a
        k = need[6*t] ## i64
        while k > 0 && need[6*t+k] != x
          k -= 1
        return false if k == 0
      j += 1
    x += 1
  true

# An action moves the player u->v. A push also moves a box v->w
# and updates that box's goal bit. Both types vacate u and enter
# a previously clear square. Every effect is mandatory, so mutex
# within each domain prevents an obsolete value from persisting.
-> wassat_box_actions(a,n,b,pre,post,need,edges,push,work) (i64 i64 i64 i32[] i32[] i32[] i64[] i32[] i64[]) bool
  flags = a+n*(b+1) ## i64
  clear = flags+2*b ## i64
  i = 0 ## i64
  while i < a
    u = -1 ## i64
    v = -1 ## i64
    w = -1 ## i64
    box = -1 ## i64
    vacate = -1 ## i64
    enter = -1 ## i64
    flag = -1 ## i64
    k = need[6*i] ## i64
    while k > 0
      z = need[6*i+k] ## i64
      x = pre[z] ## i64
      y = post[z] ## i64
      if y < a+n
        return false if u >= 0 || x < a || x >= a+n
        u = x-a; v = y-a
      elsif y < flags
        return false if box >= 0 || x < a+n || (x-a) / n != (y-a) / n
        box = (y-a) / n - 1
        w = (y-a)%n
      elsif y < clear
        return false if flag >= 0
        flag = y-flags
      elsif (y-clear)%2 == 0
        return false if vacate >= 0
        vacate = (y-clear) / 2
      else
        return false if enter >= 0 || x != y-1
        enter = (y-clear) / 2
      k -= 1
    return false if u < 0 || u == v || vacate != u
    if box < 0
      return false if enter != v || flag >= 0
      edges[u] |= 1 << v
    else
      return false if enter != w || w == u || w == v || flag < 0 || flag / 2 != box
      k = need[6*i]
      while k > 0 && pre[need[6*i+k]] != a+n*(box+1)+v
        k -= 1
      return false if k == 0
      # All simultaneous actions must agree on the player endpoints.
      # A walk and push disagree on prior occupancy. Pushes with the
      # same endpoints move the same box to the same destination.
      return false if push[u*n+v] != 0 && push[u*n+v] != w+1
      push[u*n+v] = w+1
      edges[u] |= 1 << v
      work[3] |= 1 << w if flag%2 == 0
    i += 1
  true

# Read the initial positions from persistence units, require consistent
# occupancy, and check that every transition with a false precondition
# is forbidden at the first step. Do not rely on a total assignment
# of state values in any layer.
-> wassat_box_start(a,n,b,end_f,pre,post,mutex,blocked,work) (i64 i64 i64 i64 i32[] i32[] i8[] i8[] i64[]) bool
  last = pre.size-(end_f-a) ## i64
  flags = a+n*(b+1) ## i64
  clear = flags+2*b ## i64
  occupied = 0 ## i64
  x = a ## i64
  while x < end_f
    width = x < flags ? n : 2 ## i64
    chosen = -1 ## i64
    i = x ## i64
    while i < x+width
      j = x ## i64
      while j < i
        return false if mutex[i*end_f+j] == 0
        j += 1
      z = last+i-a ## i64
      return false if z < end_f || post[z] != i || pre[z] != i
      if blocked[z] == 0
        return false if chosen >= 0
        chosen = i-x
      i += 1
    return false if chosen < 0
    if x < flags
      bit = 1 << chosen ## i64
      return false if (occupied & bit) != 0
      occupied |= bit
      if x == a
        work[1] = chosen
      else
        work[2] |= bit
    elsif x < clear
      return false if chosen != 1
    else
      return false if chosen != ((occupied >> ((x-clear) / 2)) & 1)
    x += width
  z = end_f ## i64
  while z < pre.size
    if pre[z] != 0 && blocked[last+pre[z]-a] != 0
      return false if blocked[z] == 0
    z += 1
  true

# The goal requires every box to be on a marked square. Even without
# obstacles, each box needs at least its shortest directed push distance.
# Cache exact (board, player) states with the largest remaining horizon.
# On a repeated state a shortest path never needs the intervening loop.
-> wassat_box_visit(edges,push,cost,cache,depth,work,n,board,u,left,gap) (i64[] i32[] i32[] i64[] i8[] i64[] i64 i64 i64 i64 i64) bool
  return true if gap > left
  return false if gap == 0
  key = (board << 6) | u ## i64
  # Mix the low player bits and the high board bits before indexing.
  hash = (key & 2147483647)*982451653 + (key >> 31)*15485863 ## i64
  slot = (hash ^ (hash >> 23)) & (cache.size-1) ## i64
  return true if cache[slot] == key && depth[slot] >= left
  cache[slot] = key; depth[slot] = left
  work[4] += 1
  return false if (work[4] & 65535) == 1 && clock_ms() >= work[0]
  todo = edges[u] ## i64
  while todo != 0
    v = ctz(todo) ## i64
    todo &= todo-1
    child = board ## i64
    lower = gap ## i64
    if ((board >> v) & 1) != 0
      w = push[u*n+v]-1 ## i64
      next if w < 0 || ((board >> w) & 1) != 0
      child ^= (1 << v) | (1 << w)
      lower += cost[w]-cost[v]
    return false unless wassat_box_visit(edges,push,cost,cache,depth,work,n,child,v,left-1,lower)
  true

-> wassat_box_bound(edges,push,work,n,h) (i64[] i32[] i64[] i64 i64) bool
  cost = i32[n]
  i = 0 ## i64
  while i < n
    cost[i] = n if ((work[3] >> i) & 1) == 0
    i += 1
  i = 0
  while i < n
    j = 0 ## i64
    while j < n*n
      w = push[j]-1 ## i64
      v = j%n ## i64
      cost[v] = 1+cost[w] if w >= 0 && cost[v] > 1+cost[w]
      j += 1
    i += 1
  gap = 0 ## i64
  i = 0
  while i < n
    gap += cost[i] if ((work[2] >> i) & 1) != 0
    i += 1
  size = n < 20 ? 65536 : 16777216 ## i64
  wassat_box_visit(edges,push,cost,i64[size],i8[size],work,n,work[2],work[1],h,gap)

-> wassat_box_plan(f,work)
  nc = f["flat_ncl"]; nv = f["nvars"]
  return false if nc < 10 || nc > 5000000 || nv < 1 || nv > 1000000 || f["flat_lits_bits"] == 32
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  return false unless lens[0] == 1 && lens[nc-1] == 1 && lens[nc-2] == 1
  h = (lits[offs[nc-1]]-lits[offs[nc-2]]) / 2
  return false if h < 3 || h > 64 || nv%h != 0
  m = nv / h
  return false if m > 16000
  blocked = i8[m]
  lo = 0
  while lo < nc && lens[lo] == 1
    x = -lits[offs[lo]]
    return false if x <= 0 || x%h != 0
    blocked[x / h-1] = 1
    lo += 1
  hi = nc
  while hi > lo && lens[hi-1] == 1
    hi -= 1
  b = nc-hi
  return false if b < 2 || b > 30
  k = lo
  while k < hi && lens[k] <= 2
    k += 1
  return false if k == hi
  a = (-lits[offs[k]]-1) / h
  flags = (lits[offs[hi]]-1) / h
  n = (flags-a) / (b+1)
  end_f = flags+2*(b+n)
  return false if a < 1 || n <= b || n > 55 || flags != a+n*(b+1) || end_f >= m || end_f > 5000
  i = 0
  while i < b
    return false if lits[offs[hi+i]] != 1+(flags+2*i)*h
    i += 1
  first = wassat_box_layers(lits,offs,lens,lo,hi,h)
  return false if first < 0
  pre = i32[m]; post = i32[m]; support = i32[m]
  mutex = i8[end_f*end_f]; need = i32[6*a]
  return false unless wassat_box_index(lits,offs,lens,first,hi,h,a,end_f,pre,post,support,mutex,need)
  return false unless wassat_box_support(lits,offs,lens,h,a,end_f,pre,post,support,need)
  work[2] = 0; work[3] = 0; work[4] = 0
  return false unless wassat_box_start(a,n,b,end_f,pre,post,mutex,blocked,work)
  edges = i64[n]; push = i32[n*n]
  return false unless wassat_box_actions(a,n,b,pre,post,need,edges,push,work)
  wassat_box_bound(edges,push,work,n,h) && clock_ms() < work[0]
