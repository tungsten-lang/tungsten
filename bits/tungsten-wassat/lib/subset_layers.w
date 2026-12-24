# On the subsets of an n-set, forbid a single insertion, deletion or
# exchange. Bound the size of an independent family by its layer counts.
# All these exclusions must actually occur. Extra edges can only help.
-> wassat_layer_choose(n,k) (i64 i64) i64
  value = 1
  i = 1
  while i <= k
    value = value * (n+1-i) / i
    i += 1
  value

# Let t and a count chosen (k-1)-sets and k-sets. Their lower shadows
# are disjoint within each layer. At a fixed (k-2)-set, the k-sets
# extending it form a matching on n-k+2 remaining elements. If their
# number is even, a selected singleton extension costs one matching edge.
-> wassat_layer_pair(n,k,t,a) (i64 i64 i64 i64) bool
  return false if t+k*a > wassat_layer_choose(n,k-1)
  if k >= 2
    d = n-k+2
    used = k*(k-1)/2*a
    used += (k-1)*t if (d & 1) == 0
    return false if used > d/2*wassat_layer_choose(n,k-2)
  true

# With an odd number of remaining elements, at least one extension of
# each selected (k-2)-set is missed by the matching. That (k-1)-set
# cannot itself be chosen. These missed extensions are distinct because
# no two selected (k-2)-sets can differ by an exchange.
-> wassat_layer_triple(n,k,u,t,a) (i64 i64 i64 i64 i64) bool
  waste = ((n-k) & 1) == 1 ? u : 0
  t+k*a+waste <= wassat_layer_choose(n,k-1)

# A packing of 17 four-sets on nine points (no shared triple) can
# always be extended to 18. Verify the small finite lemma here. A
# point belongs to at most eight blocks, by counting pairs through it.
# Some point attains eight since 4*17 > 7*9. At that point the eight
# triples on the other eight points leave a perfect matching of pairs.
# Label that matching (0,1),(2,3),... and enumerate all completions.
-> wassat_layer_addable(chosen,count,x) (i32[] i64 i64) bool
  i = 0
  while i < count
    return false if popcount(chosen[i] & x) >= 3
    i += 1
  true

-> wassat_layer_finish(chosen,blocks,count,start) (i32[] i32[] i64 i64) i64
  if count == 17
    i = 0
    while i < blocks.size
      return 1 if wassat_layer_addable(chosen,count,blocks[i])
      i += 1
    return -1
  total = 0
  i = start
  while i <= blocks.size-(17-count)
    if wassat_layer_addable(chosen,count,blocks[i])
      chosen[count] = blocks[i]
      sub = wassat_layer_finish(chosen,blocks,count+1,i+1)
      return -1 if sub < 0
      total += sub
    i += 1
  total

-> wassat_layer_star(chosen,blocks,edges,count) (i32[] i32[] i32[] i64) i64
  if count == 8
    return wassat_layer_finish(chosen,blocks,count,0)
  a = 0
  while a < 8 && edges[a] == 0
    a += 1
  return -1 if a == 8
  b = ctz(edges[a])
  choices = edges[a] & edges[b]
  total = 0
  while choices != 0
    c = ctz(choices)
    choices &= choices-1
    triple = (1 << a) | (1 << b) | (1 << c)
    chosen[count] = triple | 256
    edges[a] ^= triple ^ (1 << a)
    edges[b] ^= triple ^ (1 << b)
    edges[c] ^= triple ^ (1 << c)
    sub = wassat_layer_star(chosen,blocks,edges,count+1)
    edges[a] ^= triple ^ (1 << a)
    edges[b] ^= triple ^ (1 << b)
    edges[c] ^= triple ^ (1 << c)
    return -1 if sub < 0
    total += sub
  total

-> wassat_layer_extensions
  edges = i32[8]
  blocks = i32[70]
  i = 0
  while i < 8
    edges[i] = 255 ^ (3 << (i & -2))
    i += 1
  j = 0
  x = 0
  while x < 256
    if popcount(x) == 4
      blocks[j] = x
      j += 1
    x += 1
  wassat_layer_star(i32[17],blocks,edges,0)

# On ten points let z be the number of selected five-sets. Each point
# occurs in 16..18 of them when z >= 34 (apply the 18 bound also to
# complements). With z=34, at most two points can occur 16 times if the
# sum over positive sections of the three layer counts is >= 298:
# each section contributes <= 30, and one with 16 contributes <= 13+16.
#
# A point v occurring 17 times proposes a new five-set through v by
# the lemma. Each other point in it shares fewer than eight blocks
# with v, so cannot occur 18 times (at 18 all pairs are saturated).
# At least one of them, w, also occurs 17 times. Both proposals coincide:
# the other three points are exactly those forming an unsaturated triple
# with v,w, since after extension each triple through v occurs three times.
# Thus no old block covers any of its four-subsets, including the one
# missing v. Add it and repeat at 35, where every point occurs >= 17 times.
#
# At 36, each triple is in three blocks. Exactly one of its seven
# four-set extensions is uncovered. These 30 uncovered four-sets
# accommodate the chosen triples (at most one per four-set) and the
# chosen four-sets, except at most one four-set per added block.
-> wassat_layer_completion_ok(p,q,z) (i64 i64 i64) bool
  return true if z < 34 || (z == 34 && 3*p+4*q+5*z < 298)
  p+q <= 30+(36-z)

# Maximize the sum over a sliding window of three counts. For each
# window length 1..3 also record a local upper bound. Deleting one
# coordinate, in either of its two states, gives another independent
# family. Sum its window bounds over all coordinates. Each selected
# k-set occurs in k positive sections and n-k negative sections.
-> wassat_layer_dp(n,windows,project) (i64 i64[] bool) i64
  stride = wassat_layer_choose(n,n/2) / (n/2+1)+2
  dp = i32[stride*stride]
  dp[0] = 1
  extend = n == 10 && project && windows[3*4] <= 18 && windows[3*3+1] <= 13 && windows[3*4+2] <= 30 && wassat_layer_extensions() > 0
  best = 0
  k = 0
  while k <= n
    layer = i32[stride*stride]
    # Deleting one element or adding one produces disjoint shadows.
    # The largest possible layer bound occurs at a middle layer.
    cap = 1
    if k > 0 && k < n
      divisor = (k > n-k ? k : n-k)+1
      cap = wassat_layer_choose(n,k) / divisor
    t = 0
    while t < stride
      a = 0
      while a <= cap
        if k != 0
          break unless wassat_layer_pair(n,k,t,a) && wassat_layer_pair(n,n-k+1,a,t)
        u = 0
        while u < stride
          prev = dp[u*stride+t]
          if prev != 0
            if k >= 2
              break unless wassat_layer_triple(n,k,u,t,a) && wassat_layer_triple(n,n-k+2,a,t,u)
            if extend && ((k == 5 && !wassat_layer_completion_ok(u,t,a)) || (k == 7 && !wassat_layer_completion_ok(a,t,u)))
              u += 1
              continue
            width = 0
            total = 0
            high = 0
            while width <= 2 && width <= k
              j = k-width
              x = width == 0 ? a : (width == 1 ? t : u)
              total += x
              high += j*x
              if project
                break if j > 0 && high > n*windows[3*(k-1)+width]
                break if k < n && n*total-high > n*windows[3*k+width]
              elsif total > windows[3*k+width]
                windows[3*k+width] = total
              width += 1
            if width > 2 || width > k
              score = prev+a
              layer[t*stride+a] = score if score > layer[t*stride+a]
              best = score if k == n && score > best
          u += 1
        a += 1
      t += 1
    dp = layer
    k += 1
  best-1

-> wassat_layer_bound(n) (i64) i64
  windows = i64[3*(n+1)]
  wassat_layer_dp(n-1,windows,false)
  wassat_layer_dp(n,windows,true)

# Check all edges on variables 1..count in binary subset order. Extra
# variables are states of an ordered counter. A negative unit rules out
# a state. Two implications (-u x lo) and (-u -x hi) force its successor.
# The high branch costs one selected element. Strictly increasing test
# positions keep a path from charging the same variable twice.
-> wassat_layer_demand(lits,offs,lens,nv,nc,count) (i64[] i64[] i64[] i64 i64 i64) i64
  size = nv+1
  edge = i8[count*count]
  low = i32[size]
  high = i32[size]
  pos = i32[size]
  cost = i32[size]
  first = 0
  second = 0
  i = 0
  while i < nc
    p = offs[i]
    width = lens[i]
    i += 1
    next if width < 1 || width > 3
    x = lits[p]
    if width == 1
      cost[0-x] = count+1 if x < 0-count
      next
    y = lits[p+1]
    if width == 2
      if x < 0 && y < 0 && x >= 0-count && y >= 0-count
        a = 0-x-1; b = 0-y-1
        edge[a*count+b] = 1
        edge[b*count+a] = 1
      elsif y > count
        first = y if x == 1
        second = y if x == 0-1
      next
    v = lits[p+2]
    u = 0-x
    if u > count && v > u && y != 0 && y >= 0-count && y <= count
      j = y < 0 ? 0-y : y
      next if pos[u] != 0 && pos[u] != j
      pos[u] = j
      if y < 0
        high[u] = v
      else
        low[u] = v
  return 0 if first == 0 || second == 0
  x = 0
  while x < count
    b = 1
    while b < count
      return 0 if edge[x*count+(x ^ b)] == 0
      if (x & b) != 0
        add = (count-1) ^ x
        while add != 0
          bit = add & (0-add)
          return 0 if edge[x*count+(x ^ b ^ bit)] == 0
          add ^= bit
      b *= 2
    x += 1
  u = nv
  while u > count
    j = pos[u]
    if cost[u] == 0 && j != 0
      l = low[u]; h = high[u]
      a = pos[l] == 0 || pos[l] > j ? cost[l] : 0
      b = pos[h] == 0 || pos[h] > j ? cost[h] : 0
      cost[u] = a < b+1 ? a : b+1
    u -= 1
  return 0 if pos[first] == 1 || pos[second] == 1
  cost[first] < cost[second]+1 ? cost[first] : cost[second]+1

-> wassat_subset_layers(f,work)
  nv = f["nvars"]
  nc = f["flat_ncl"]
  return false if nv < 10 || nv > 250000 || nc < 16 || nc > 8000000
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  i = 0
  while i < nc
    if lens[i] == 2 && lits[offs[i]] == 1
      count = lits[offs[i]+1]-1
      if count >= 8 && count <= 1024 && (count & (count-1)) == 0
        work[0] = ctz(count)
        work[2] = wassat_layer_demand(lits,offs,lens,nv,nc,count)
        return false if work[2] == 0
        work[1] = wassat_layer_bound(work[0])
        return work[2] > work[1]
    i += 1
  false
