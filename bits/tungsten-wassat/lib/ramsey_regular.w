# Local obstruction for a 12-regular graph on 25 vertices with no
# K4 and no independent five. We enumerate neighborhoods, then try
# to attach the remaining vertices by their incidence vectors.
# All search routines return true on a possible completion OR a
# timeout. Only exhaustion of all cases can rule out the graph.
use ramsey_degrees

# A certificate lists each neighborhood in canonical order, followed
# by all its exact residual-degree matches. The ordinary fast path has
# six counters only. A full trace buffer makes this run inconclusive.
-> wassat_regular_record(work, tag, masks) (i64[] i64 i64[]) bool
  return true if work.size == 6
  pos = 7 + work[6] ## i64
  return false if pos+13 > work.size
  work[pos] = tag
  i = 0 ## i64
  while i < 12
    work[pos+i+1] = masks[i]
    i += 1
  work[6] += 13
  true

-> wassat_regular_independent(g,mask,k) (i64[] i64 i64) bool
  return mask != 0 if k == 1
  while popcount(mask) >= k
    v = ctz(mask) ## i64
    mask &= mask-1
    return true if wassat_regular_independent(g,mask & (-1 ^ g[v]),k-1)
  false

# The neighbors A of a root x induce a triangle-free graph with no
# independent five. Within A a vertex has at most four neighbors.
# Its nonneighbors in A cannot include an independent four, so there
# are at most eight of them (R(3,4) <= 9). Thus every edge in the
# full graph has either three or four common neighbors.
#
# Consider a nonneighbor y of x. Put S = A intersect N(y) and q = |S|.
# There are q-1 vertices D adjacent to neither. They have no independent
# triple or four-clique, hence q <= 9. Also q >= 4, as y has at most
# eight neighbors outside A (triangle-free with no independent four).
#
# A vertex z of S has two neighbors x,y. Its remaining neighbors
# outside D belong to A or N(y). Counting their union gives at least
# 10 - deg_A(z) - 4 + deg_S(z) neighbors in D. There can be at most
# five (no triangle or independent triple). Adjacent z,w in S can
# share at most two of those, since x and y are already common.
-> wassat_regular_incidence(g,s,need) (i64[] i64 i64[]) bool
  q = popcount(s) ## i64
  return false if q < 4 || q > 9
  bits = s ## i64
  while bits != 0
    v = ctz(bits) ## i64
    bits &= bits-1
    degree = popcount(g[v]) ## i64
    joint = popcount(g[v] & s) ## i64
    # Within the neighborhood of v, joint counts the neighbors that
    # x and y share.
    # The zero case below is validated on EVERY possible neighborhood
    # by wassat_regular_attach before accepting a refutation.
    return false if joint == 0 && degree == 4
    need[v] = 6-degree+joint
    return false if need[v] > 5
    earlier = g[v] & s & ((1 << v)-1) ## i64
    while earlier != 0
      return false if need[v]+need[ctz(earlier)] > q+1
      earlier &= earlier-1
  true

# Pick a multiset of incidence vectors. Their column sums must supply
# the residual degrees in A. An edge of A can appear together in at
# most three rows, as x itself is a fourth common neighbor.
-> wassat_regular_rows(g,options,count,first,chosen,remain,depth,total,work) (i64[] i64[] i64 i64 i64[] i64[] i64 i64 i64[]) bool
  work[2] += 1
  return true if (work[2] & 4095) == 0 && clock_ms() >= work[0]
  n = g.size ## i64
  if depth == n
    work[3] += 1
    return true unless wassat_regular_record(work, 2, chosen)
    v = 0 ## i64
    while v < n
      others = g[v] & ((1 << v)-1) ## i64
      while others != 0
        pair = (1 << v) | (others & (0-others)) ## i64
        common = 0 ## i64
        k = 0 ## i64
        while k < n
          common += 1 if (chosen[k] & pair) == pair
          k += 1
        return false if common > 3
        others &= others-1
      v += 1
    return true
  left = n-depth ## i64
  i = first ## i64
  while i < count
    s = options[i] ## i64
    size = popcount(s) ## i64
    return false if size*left < total
    j = 0 ## i64
    while j < n
      d = remain[j]-((s >> j) & 1) ## i64
      break if d < 0 || d >= left
      j += 1
    if j == n
      chosen[depth] = s
      bits = s ## i64
      while bits != 0
        remain[ctz(bits)] -= 1
        bits &= bits-1
      return true if wassat_regular_rows(g,options,count,i,chosen,remain,depth+1,total-size,work)
      bits = s
      while bits != 0
        remain[ctz(bits)] += 1
        bits &= bits-1
    i += 1
  false

-> wassat_regular_attach(g,work) (i64[] i64[]) bool
  n = g.size ## i64
  work[1] += 1
  return true unless wassat_regular_record(work, 1, g)
  remain = i64[n]
  total = 0 ## i64
  v = 0 ## i64
  while v < n
    # Verify the lemma used for joint == 0. If even one local graph
    # violates it, abandon the whole proof, including previous rows.
    if popcount(g[v]) == 4
      w = 0 ## i64
      while w < n
        return true if v != w && (g[v] & (1 << w)) == 0 && (g[v] & g[w]) == 0
        w += 1
    remain[v] = n-1-popcount(g[v])
    total += remain[v]
    v += 1
  options = i64[1 << n]; need = i64[n]
  count = 0 ## i64
  s = 1 ## i64
  while s < (1 << n)
    if wassat_regular_incidence(g,s,need)
      pos = count ## i64
      while pos > 0 && popcount(s) > popcount(options[pos-1])
        options[pos] = options[pos-1]
        pos -= 1
      options[pos] = s
      count += 1
    s += 1
  wassat_regular_rows(g,options,count,0,i64[n],remain,0,total,work)

# If xy has three common neighbors, a common neighbor z meets at
# most four vertices outside N(x) union N(y). Reaching degree twelve
# requires all four and four neighbors in each of N(x) and N(y).
# These latter sets are disjoint on N(z), since a fourth vertex
# adjacent to x,y,z would make K4. Hence the degree-three vertices
# in a neighborhood are independent. There are at most four, and
# their count is even by the degree sum.
#
# Label these vertices first. Within each degree class take the
# lexicographically greatest upper triangle, reading rows in order.
# Vertices still indistinguishable by earlier rows must be used in
# prefix order, since exchanging two of them preserves those rows.
-> wassat_regular_local(g,low,i,work) (i64[] i64 i64 i64[]) bool
  n = g.size ## i64
  work[4] += 1
  return true if (work[4] & 4095) == 0 && clock_ms() >= work[0]
  return wassat_regular_attach(g,work) if i == n
  more = (i < low ? 3 : 4)-popcount(g[i]) ## i64
  available = (1 << n)-(1 << (i+1)) ## i64
  t = available ## i64
  while true
    if popcount(t) == more
      ok = true
      j = i+1 ## i64
      while ok && j < n
        degree = j < low ? 3 : 4 ## i64
        if (t & (1 << j)) != 0
          ok = j >= low && popcount(g[j]) < degree && (g[i] & g[j]) == 0
          k = i+1 ## i64
          while ok && k < j
            if (k < low) == (j < low) && g[k] == g[j] && (t & (1 << k)) == 0
              ok = false
            k += 1
        elsif popcount(g[j])+n-i-2 < degree
          ok = false
        j += 1
      if ok
        g[i] |= t
        bits = t ## i64
        while bits != 0
          g[ctz(bits)] |= 1 << i
          bits &= bits-1
        if !wassat_regular_independent(g,(1 << (i+1))-1,5) && wassat_regular_local(g,low,i+1,work)
          return true
        bits = t
        while bits != 0
          g[ctz(bits)] ^= 1 << i
          bits &= bits-1
        g[i] ^= t
    break if t == 0
    t = (t-1) & available
  false

# Work: deadline, neighborhoods, multiset nodes, exact residual
# degree matches, partial neighborhood nodes, verified counters.
-> wassat_regular_obstruction(work) (i64[]) bool
  low = 0 ## i64
  while low <= 4
    return false if clock_ms() >= work[0] || wassat_regular_local(i64[12],low,0,work)
    low += 2
  work[1] > 0 && clock_ms() < work[0]

-> wassat_regular_proof(f)
  work = i64[65536]
  work[0] = clock_ms()+60000
  return nil unless wassat_regular_decode(f["flat_lits"], f["flat_offs"], f["flat_lens"], f["nvars"], f["flat_ncl"], 12, work)
  return nil unless wassat_regular_obstruction(work)
  result = StringBuffer()
  result << "regular 1\n"
  i = 7
  while i < work[6]+7
    result << (work[i] == 1 ? "neighbors" : "incidence")
    j = 1
    while j <= 12
      result << " [work[i+j]]"
      j += 1
    result << "\n"
    i += 13
  result.to_s
