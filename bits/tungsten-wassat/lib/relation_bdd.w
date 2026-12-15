# A reduced ordered decision diagram with complemented edges. Edge 0 is
# false, 1 is true and the other edges are twice a node index plus a sign.
# The low edge stored in the unique table is always positive. Only the
# apply cache is lossy. A full unique table aborts the whole refutation.
# work: next node, calls, aborted, deadline, words replaced, bits replaced.
-> wassat_rel_hash(x, y, z) (i64 i64 i64) i64
  h = (x*751411 + y*2756197391 + z*1622549119) & 4294967295 ## i64
  h = ((h ^ (h >> 15)) * 2146121005) & 4294967295
  h ^ (h >> 16)

-> wassat_rel_mk(v, lo, hi, nodes, unique, work) (i64 i64 i64 i32[] i32[] i64[]) i64
  return lo if lo == hi || work[2] != 0
  sign = lo & 1 ## i64
  lo ^= sign
  hi ^= sign
  mask = unique.size - 1 ## i64
  h = wassat_rel_hash(v, lo, hi) & mask ## i64
  probes = 0 ## i64
  while probes < 128
    a = unique[h] ## i64
    if a == 0
      a = work[0]
      break if 3*a+2 >= nodes.size
      work[0] += 1
      nodes[3*a] = v
      nodes[3*a+1] = lo
      nodes[3*a+2] = hi
      unique[h] = a
      return 2*a + sign
    return 2*a + sign if nodes[3*a] == v && nodes[3*a+1] == lo && nodes[3*a+2] == hi
    probes += 1
    h = (h+1) & mask
  work[2] = 1
  0

-> wassat_rel_stop(work) (i64[]) bool
  work[1] += 1
  if (work[1] & 4095) == 0
    work[2] = 1 if work[1] > 200000000 || clock_ms() >= work[3]
  work[2] != 0

# op 0 is conjunction, op 1 is exclusive or.
-> wassat_rel_apply(op, x, y, nodes, unique, cache, work) (i64 i64 i64 i32[] i32[] i32[] i64[]) i64
  if x > y
    t = x ## i64
    x = y
    y = t
  sign = 0 ## i64
  if op == 0
    return 0 if x == 0 || (x ^ y) == 1
    return y if x == 1 || x == y
  else
    return x ^ y if x < 2 || (x ^ y) < 2
    sign = (x ^ y) & 1
    x -= x & 1
    y -= y & 1
  return 0 if wassat_rel_stop(work)
  p = 4*(wassat_rel_hash(op, x, y) & ((cache.size >> 2)-1)) ## i64
  return cache[p+3] ^ sign if cache[p] == op && cache[p+1] == x && cache[p+2] == y
  a = 3*(x >> 1) ## i64
  b = 3*(y >> 1) ## i64
  v = nodes[a] < nodes[b] ? nodes[a] : nodes[b] ## i64
  xl = x ## i64
  xh = x ## i64
  yl = y ## i64
  yh = y ## i64
  if nodes[a] == v
    xl = nodes[a+1] ^ (x & 1)
    xh = nodes[a+2] ^ (x & 1)
  if nodes[b] == v
    yl = nodes[b+1] ^ (y & 1)
    yh = nodes[b+2] ^ (y & 1)
  lo = wassat_rel_apply(op, xl, yl, nodes, unique, cache, work) ## i64
  hi = wassat_rel_apply(op, xh, yh, nodes, unique, cache, work) ## i64
  r = wassat_rel_mk(v, lo, hi, nodes, unique, work) ## i64
  cache[p] = op
  cache[p+1] = x
  cache[p+2] = y
  cache[p+3] = r
  r ^ sign

# Put the candidate output bits at levels split..split+width-1. After
# choosing the inputs the remaining diagram must be one full cube, with
# exactly one live edge at every output level. Otherwise this relation
# is partial or ambiguous. Return -1 in either case. Rebuild the input
# prefix with that cube's selected bit at each leaf.
-> wassat_rel_project(u, split, width, bit, nodes, unique, cache, work) (i64 i64 i64 i64 i32[] i32[] i32[] i64[]) i64
  return -1 if u < 2 || wassat_rel_stop(work)
  a = 3*(u >> 1) ## i64
  v = nodes[a] ## i64
  if v >= split
    i = 0 ## i64
    out = 0 ## i64
    while i < width
      a = 3*(u >> 1)
      return -1 if u < 2 || nodes[a] != split+i
      l = nodes[a+1] ^ (u & 1) ## i64
      h = nodes[a+2] ^ (u & 1) ## i64
      return -1 if (l == 0) == (h == 0)
      out = 1 if i == bit && h != 0
      u = l | h
      i += 1
    return u == 1 ? out : -1
  # The split level is fixed for the lifetime of this cache.
  key = 2 + bit ## i64
  p = 4*(wassat_rel_hash(key, width, u) & ((cache.size >> 2)-1)) ## i64
  return cache[p+3] if cache[p] == key && cache[p+1] == width && cache[p+2] == u
  lo = wassat_rel_project(nodes[a+1] ^ (u & 1), split, width, bit, nodes, unique, cache, work) ## i64
  return -1 if lo < 0
  hi = wassat_rel_project(nodes[a+2] ^ (u & 1), split, width, bit, nodes, unique, cache, work) ## i64
  return -1 if hi < 0
  r = wassat_rel_mk(v, lo, hi, nodes, unique, work) ## i64
  cache[p] = key
  cache[p+1] = width
  cache[p+2] = u
  cache[p+3] = r
  r
