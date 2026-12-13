# Grow a connected partial common net, starting with a path between the
# two fixed squares. A move can displace whole branches. Only the component
# containing both anchors survives, then the patch grows into the gaps.
use box_net_walk

WASSAT_PATCH_STEPS = 256
WASSAT_PATCH_WORDS = 386

# A label packs a square and its orientation in the plane. When comparing
# two labels on different surfaces, only their relative rotation matters.
-> wassat_patch_step(g, side, u, d) (i64[] i64 i64 i64) i64
  a = side*3072 + 12*u + 3*d ## i64
  4*g[a]+g[a+1]

-> wassat_patch_relative(u, v) (i64 i64) i64
  (v & -4) + ((v-u)&3)

# Shortest simultaneous walks to the far anchor. Ignore occupancy here,
# so the distance is a lower bound for a simple path. Index by source
# square and relative target label. Zero means unreachable, one means
# zero steps remaining. Neither anchor can be used as a stepping stone.
-> wassat_patch_distances(g, m, dist) (i64[] i64[] i32[]) i64
  n = m[0] ## i64
  queue = i32[4*n*n]
  front = 0 ## i64
  back = 0 ## i64
  while back < 4
    key = 4*n+4*m[2]+back ## i64
    dist[key] = 1
    queue[back] = key
    back += 1
  while front < back
    key = queue[front] ## i64
    front += 1
    a = 4*(key / (4*n)) ## i64
    b = key%(4*n) ## i64
    d = 0 ## i64
    while d < 4
      u = wassat_patch_step(g,0,a,d) ## i64
      v = wassat_patch_step(g,1,b,d) ## i64
      i = u >> 2 ## i64
      j = v >> 2 ## i64
      dest = 4*n*i+wassat_patch_relative(u,v) ## i64
      if dist[dest] == 0 && (i == 0) == (j == m[1]) && (i == 1) == (j == m[2])
        dist[dest] = dist[key]+1
        if i != 0
          queue[back] = dest
          back += 1
      d += 1
  dist[4*m[1]]

# Layout by source square: oriented source / target at 0 / 64, planar
# coordinate at 128, inverse target map at 192, kept neighbors at 256.
# Buckets at 320 hold masks of squares with the same coordinate hash.
# Entries 384 and 385 are the occupied masks on the two surfaces.
# With at most 62 squares the stride exceeds any two points' x separation.
-> wassat_patch_delta(d) (i64) i64
  wassat_box_net_dx(d)+131*wassat_box_net_dy(d)

-> wassat_patch_at(p, xy) (i64[] i64) i64
  todo = p[320+(xy & 63)] ## i64
  while todo != 0
    i = cttz(todo) ## i64
    return 1<<i if p[128+i] == xy
    todo &= todo-1
  0

-> wassat_patch_add(g, p, u, v, xy) (i64[] i64[] i64 i64 i64) bool
  i = u >> 2 ## i64
  j = v >> 2 ## i64
  bit = 1<<i ## i64
  return false if (p[384] & bit) != 0 || (p[385] & (1<<j)) != 0
  return false if wassat_patch_at(p,xy) != 0
  # A preserved edge forces the other endpoint's position and orientation.
  # Check all such edges before changing either surface.
  joins = 0 ## i64
  d = 0 ## i64
  while d < 4
    a = wassat_patch_step(g,0,u,d) ## i64
    k = a >> 2 ## i64
    if (p[384] & (1<<k)) != 0
      b = wassat_patch_step(g,1,v,d) ## i64
      if wassat_patch_relative(a,b) == wassat_patch_relative(p[k],p[64+k])
        return false if p[k] != a || p[128+k] != xy+wassat_patch_delta(d)
        joins |= 1<<k
    d += 1
  p[i] = u
  p[64+i] = v
  p[128+i] = xy
  p[192+j] = i
  p[256+i] = joins
  p[320+(xy & 63)] |= bit
  p[384] |= bit
  p[385] |= 1<<j
  while joins != 0
    k = cttz(joins) ## i64
    p[256+k] |= bit
    joins &= joins-1
  true

-> wassat_patch_remove(p, drop) (i64[] i64) i64
  p[384] &= drop ^ -1
  while drop != 0
    i = cttz(drop) ## i64
    p[385] ^= 1 << (p[64+i] >> 2)
    p[320+(p[128+i] & 63)] ^= 1<<i
    joins = p[256+i] & p[384] ## i64
    while joins != 0
      k = cttz(joins) ## i64
      p[256+k] ^= 1<<i
      joins &= joins-1
    drop &= drop-1
  0

-> wassat_patch_path(g, p, m, dist, rng, i, left) (i64[] i64[] i64[] i32[] u64[] i64 i64) bool
  m[11] += 1
  return false if m[11] > 256
  return true if i == 1
  d = wassat_box_net_rand(rng,4) ## i64
  stride = 1+2*wassat_box_net_rand(rng,2) ## i64
  k = 0 ## i64
  while k < 4
    u = wassat_patch_step(g,0,p[i],d) ## i64
    v = wassat_patch_step(g,1,p[64+i],d) ## i64
    j = u >> 2 ## i64
    steps = dist[4*m[0]*j+wassat_patch_relative(u,v)] ## i64
    if steps > 0 && steps <= left && wassat_patch_add(g,p,u,v,p[128+i]+wassat_patch_delta(d))
      return true if wassat_patch_path(g,p,m,dist,rng,j,left-1)
      z = wassat_patch_remove(p,1<<j) ## i64
    d = (d+stride)&3
    k += 1
  false

# Pick the next set bit from a random starting position, wrapping once.
-> wassat_patch_pick(mask, rng) (i64 u64[]) i64
  start = wassat_box_net_rand(rng,64) ## i64
  upper = mask & (-1 << start) ## i64
  cttz(upper == 0 ? mask : upper) ## i64

-> wassat_patch_grow(g, p, rng) (i64[] i64[] u64[]) i64
  todo = p[384] ## i64
  while todo != 0
    i = wassat_patch_pick(todo,rng) ## i64
    todo ^= 1<<i
    d = wassat_box_net_rand(rng,4) ## i64
    k = 0 ## i64
    while k < 4
      u = wassat_patch_step(g,0,p[i],d) ## i64
      v = wassat_patch_step(g,1,p[64+i],d) ## i64
      if wassat_patch_add(g,p,u,v,p[128+i]+wassat_patch_delta(d))
        todo |= 1 << (u >> 2)
      d = (d+1)&3
      k += 1
  popcount(p[384])

# Force a new pair into the patch. Both surface labels and its position
# must be free. A displaced square can leave an entire branch disconnected.
-> wassat_patch_force(g, p, u, v, xy) (i64[] i64[] i64 i64 i64) bool
  bit = 1 << (u >> 2) ## i64
  j = v >> 2 ## i64
  drop = (p[384] & bit) | wassat_patch_at(p,xy) ## i64
  drop |= 1<<p[192+j] if (p[385] & (1<<j)) != 0
  return false if drop == 0 || (drop & 3) != 0
  z = wassat_patch_remove(p,drop) ## i64
  return false unless wassat_patch_add(g,p,u,v,xy)
  seen = 0 ## i64
  frontier = 1 ## i64
  while frontier != 0
    seen |= frontier
    neighbors = 0 ## i64
    while frontier != 0
      i = cttz(frontier) ## i64
      neighbors |= p[256+i]
      frontier &= frontier-1
    frontier = neighbors & (seen ^ -1)
  return false if (seen & 2) == 0 || (seen & bit) == 0
  z = wassat_patch_remove(p,p[384]^seen)
  true

# Usually target a missing square, sometimes reroute an occupied one.
# An occupied neighbor on either surface determines the proposed pair.
-> wassat_patch_move(g, p, n, rng) (i64[] i64[] i64 u64[]) bool
  attempt = 0 ## i64
  while attempt < 12
    attempt += 1
    side = wassat_box_net_rand(rng,2) ## i64
    missing = ((1<<n)-1) ^ p[384+side] ## i64
    i = wassat_patch_pick(missing,rng) ## i64
    i = wassat_box_net_rand(rng,n) if wassat_box_net_rand(rng,100) < 30
    j = wassat_patch_step(g,side,4*i,wassat_box_net_rand(rng,4)) >> 2 ## i64
    if (p[384+side] & (1<<j)) != 0
      parent = side == 0 ? j : p[192+j] ## i64
      d = 0 ## i64
      while d < 4 && (wassat_patch_step(g,side,p[64*side+parent],d) >> 2) != i
        d += 1
      return false if d == 4
      u = wassat_patch_step(g,0,p[parent],d) ## i64
      v = wassat_patch_step(g,1,p[64+parent],d) ## i64
      k = u >> 2 ## i64
      if (p[384] & (1<<k)) == 0 || wassat_patch_relative(u,v) != wassat_patch_relative(p[k],p[64+k])
        return wassat_patch_force(g,p,u,v,p[128+parent]+wassat_patch_delta(d))
  false

# Use two layouts so a rejected move rolls back all evictions and links.
# Check the full geometry before handing a candidate to CDCL completion.
-> wassat_box_net_regrow(g, s, m, stop, deadline) (i64[] i64[] i64[] i64[] i64) bool
  n = m[0] ## i64
  return false if n < 8 || n > 62 || wassat_stop_load(stop) != 0 || clock_ms() >= deadline
  dist = i32[4*n*n]
  length = wassat_patch_distances(g,m,dist)-1 ## i64
  return false if length < 0 || length >= n
  rng = u64[1]
  rng[0] = 712837
  p = i64[WASSAT_PATCH_WORDS]
  trial = i64[WASSAT_PATCH_WORDS]
  while wassat_stop_load(stop) == 0 && clock_ms() < deadline
    m[26] += 1
    m[11] = 0
    z = wassat_patch_remove(p,p[384]) ## i64
    return false unless wassat_patch_add(g,p,0,4*m[1],0)
    # Longer paths explore different routes between the fixed squares.
    limit = length+8+wassat_box_net_rand(rng,24) ## i64
    found = wassat_patch_path(g,p,m,dist,rng,0,limit)
    m[29] += m[11]
    if found
      size = wassat_patch_grow(g,p,rng) ## i64
      iter = 0 ## i64
      while iter < WASSAT_PATCH_STEPS && size < n
        i = 0 ## i64
        while i < WASSAT_PATCH_WORDS
          trial[i] = p[i]
          i += 1
        if wassat_patch_move(g,trial,n,rng)
          after = wassat_patch_grow(g,trial,rng) ## i64
          accept = after >= size
          unless accept
            heat = ~1.2 * (~1.0 - ~0.8 * iter / WASSAT_PATCH_STEPS) ## f64
            draw = wassat_box_net_rand(rng,1000000) / ~1000000.0 ## f64
            accept = draw < Math.exp((after-size) / heat)
          if accept
            old = p
            p = trial
            trial = old
            size = after
        iter += 1
      m[8] += iter
      if size == n
        i = 0
        while i < n
          s[i] = p[64+i] >> 2
          s[64+i] = wassat_patch_relative(p[i],p[64+i])&3
          i += 1
        score = wassat_box_net_evaluate(g,s,m) ## i64
        return true if wassat_box_net_record(s,m,score)
  false
