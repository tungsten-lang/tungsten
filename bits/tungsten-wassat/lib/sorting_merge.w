# Input-derived proposals for networks whose test vectors already carry
# a partial order. Pair equally shaped blocks in butterfly stages, deduplicate
# the images, then search only the suffix. All comparator IDs come from the
# decoder. Only a completed model checked against the CNF may be published.
use sorting_walk

# Each block has a least wire. When that wire is high, every other wire
# in the block is high too. Order the wires by the number they imply.
-> wassat_sorting_blocks(vectors, count, n, wires) (i32[] i64 i64 i32[]) i64
  implies = i32[n]
  full = (1 << n)-1
  size = 0
  a = 0
  while a < n
    mask = full
    i = 0
    while i < count
      x = vectors[i]
      mask &= x if (x & (1 << a)) != 0
      i += 1
    implies[a] = mask
    size = popcount(mask) if popcount(mask) > size
    a += 1
  return 0 if size < 2 || size >= n || n % size != 0
  blocks = n / size
  return 0 if (blocks & (blocks-1)) != 0
  seen = 0
  k = 0
  a = 0
  while a < n
    mask = implies[a]
    if popcount(mask) == size
      return 0 if (seen & mask) != 0
      seen |= mask
      start = k
      while mask != 0
        v = ctz(mask)
        return 0 if (implies[v] & implies[a]) != implies[v]
        p = k
        while p > start && popcount(implies[wires[p-1]]) < popcount(implies[v])
          wires[p] = wires[p-1]
          p -= 1
        wires[p] = v
        k += 1
        mask &= mask-1
    a += 1
  seen == full ? size : 0

# Simulate one layer on a scalar bit pattern in abstract wire order.
-> wassat_sorting_layer(x, net, base, n) (i64 i8[] i64 i64) i64
  a = 0
  while a < n
    b = net[base+a]
    if b > a && (x & (1 << a)) != 0 && (x & (1 << b)) == 0
      x ^= (1 << a) | (1 << b)
    a += 1
  x

# Orient comparators on the actual wire numbers. If the order is reversed,
# exchange the labels for all subsequent layers. Drop idle comparators.
-> wassat_sorting_route(vectors, count, n, depth, net, wires, allowed, mate) (i32[] i64 i64 i64 i8[] i32[] i32[] i8[]) i64
  state = i32[count]
  i = 0
  while i < count
    state[i] = vectors[i]
    i += 1
  layer = 0
  while layer < depth
    base = layer*n
    a = 0
    while a < n
      mate[base+a] = -1
      a += 1
    a = 0
    while a < n
      b = net[base+a]
      if b > a
        if wires[a] > wires[b]
          tmp = wires[a]
          wires[a] = wires[b]
          wires[b] = tmp
        u = wires[a]
        v = wires[b]
        active = false
        i = 0
        while i < count
          if (state[i] & (1 << u)) != 0 && (state[i] & (1 << v)) == 0
            state[i] ^= (1 << u) | (1 << v)
            active = true
          i += 1
        if active
          return 0 if allowed[(base+u)*n+v] == 0
          mate[base+u] = v
          mate[base+v] = u
      a += 1
    layer += 1
  i = 0
  while i < count
    if state[i] != ((1 << popcount(vectors[i]))-1) << (n-popcount(vectors[i]))
      return 0
    i += 1
  1

# Last-layer normal form. Slide a comparator through an idle pair, then
# fill free adjacent slots. A pair idle to the end is already sorted.
-> wassat_sorting_pack(allowed, mate, n, depth) (i32[] i8[] i64 i64) i64
  base = (depth-2)*n
  while base >= 0
    a = 0
    while a < n
      b = mate[base+a]
      if b > a && mate[base+n+a] < 0 && mate[base+n+b] < 0 && allowed[(base+n+a)*n+b] > 0
        mate[base+a] = -1
        mate[base+b] = -1
        mate[base+n+a] = b
        mate[base+n+b] = a
      a += 1
    base -= n
  last = (depth-1)*n
  base = last-n
  while base <= last
    a = 0
    while a+1 < n
      if mate[base+a] < 0 && mate[base+a+1] < 0 && mate[last+a] < 0 && mate[last+a+1] < 0
        if allowed[(base+a)*n+a+1] > 0
          mate[base+a] = a+1
          mate[base+a+1] = a
      a += 1
    base += n
  1

-> wassat_sorting_merge(allowed, vectors, mate, m, stop, deadline) (i32[] i32[] i8[] i64[] i64[] i64) i64
  n = m[0]
  depth = m[1]
  count = m[4]
  return 0 if n < 4 || n > 16 || depth < 3 || depth > 10 || count < 1 || count > 4096
  return 0 if wassat_sorting_poll(m, stop, deadline) != 0
  wires = i32[n]
  size = wassat_sorting_blocks(vectors, count, n, wires)
  return 0 if size == 0
  net = i8[n*depth]
  stages = 0
  while size < n
    return 0 if stages >= depth-1
    a = 0
    while a < n
      net[stages*n+a] = ((a / size) & 1) == 0 ? a+size : a-size
      a += 1
    stages += 1
    size *= 2
  seen = i8[1 << n]
  images = i32[count]
  used = 0
  i = 0
  while i < count
    x = 0
    a = 0
    while a < n
      x |= ((vectors[i] >> wires[a]) & 1) << a
      a += 1
    layer = 0
    while layer < stages
      x = wassat_sorting_layer(x, net, layer*n, n)
      layer += 1
    if seen[x] == 0
      seen[x] = 1
      images[used] = x
      used += 1
    i += 1
  return 0 if used >= count
  # Restrict the last layer to adjacent pairs and the preceding layer
  # to distance at most three. These restrictions guide proposals only.
  rest = depth-stages
  moves = i32[rest*n*n]
  layer = 0
  while layer < rest
    distance = layer == rest-1 ? 1 : (layer == rest-2 ? 3 : n)
    a = 0
    while a < n
      b = a+1
      while b < n && b <= a+distance
        moves[(layer*n+a)*n+b] = 1
        moves[(layer*n+b)*n+a] = 1
        b += 1
      a += 1
    layer += 1
  tail = i8[rest*n]
  stats = i64[32]
  stats[0] = n
  stats[1] = rest
  stats[4] = used
  m[25] = used
  found = wassat_sorting_walk(moves, images, tail, stats, stop, deadline, 1000000, 8192, ~2.0)
  m[6] = stats[6]
  m[9] = stats[9]
  return 0 if found == 0
  i = 0
  while i < rest*n
    net[stages*n+i] = tail[i]
    i += 1
  return 0 if wassat_sorting_route(vectors, count, n, depth, net, wires, allowed, mate) == 0
  wassat_sorting_pack(allowed, mate, n, depth)
