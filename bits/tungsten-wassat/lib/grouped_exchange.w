# Exchange search for grouped covers where each choice contributes one or
# two hits. Try to pack the minimum number of choices without violating any
# negative clauses. Only a cover of all the actual demands may win the race.
use atomic_stop
use xorshift

-> wassat_grouped_draw(rng, n) (i64[] i64) i64
  (wassat_xorshift32(rng)*n) >> 32

-> wassat_exchange_target(groups, twice, hit, single) (i64 i64 i64[] i64[]) i64
  demand = groups+popcount(twice)
  doubles = 0
  v = 0
  while v < hit.size
    weight = popcount(hit[v])+popcount(single[v] & twice)
    return 0 if weight == 0 || weight > 2
    doubles += 1 if weight == 2
    v += 1
  return 0 if doubles < demand / 2
  (demand+1) / 2

# Convert the bit sets used by the branching search to sparse lists. Each
# pair contributes at most two entries and each triple at most six.
-> wassat_exchange_index(words, ban, offsets, entries, deadline) (i64 i64[] i32[] i16[] i64) bool
  p = 0
  k = 0
  w = 0
  while w < ban.size
    return false if (k & 8191) == 0 && clock_ms() >= deadline
    base = w
    while w < base+words
      bits = ban[w]
      while bits != 0
        entries[p] = (w-base)*64+ctz(bits)
        p += 1
        bits &= bits-1
      w += 1
    k += 1
    offsets[k] = p
  true

# For each blocked choice count its active exclusions. A pair is blocked
# by one occupied slot, a triple by two. With exactly two exclusions the
# slots that release both are the intersection of their masks. Recover
# that intersection from the sum and XOR, using a+b = (a XOR b)+2*(a AND b).
-> wassat_exchange_release(count, total, parity) (i64 i64 i64) i64
  return parity if count == 1
  return (total-parity) >> 1 if count == 2
  0

-> wassat_exchange_flip(slot, v, active, path, chosen, offsets, entries, count, total, parity) (i64 i64 i64 i64[] i64[] i32[] i16[] i64[] i64[] i64[]) i64
  bit = 1 << slot
  delta = (active & bit) == 0 ? 1 : -1
  path[slot] = v
  chosen[v >> 6] ^= 1 << (v & 63)
  # A selected choice has no active exclusion. Mark it unavailable.
  count[v] = delta == 1 ? -1 : 0
  rest = active & (bit ^ -1)
  base = v*(count.size+1)
  while true
    mask = bit
    key = base+count.size
    if rest != 0
      j = ctz(rest)
      key = base+path[j]
      mask |= 1 << j
    k = offsets[key] ## i64
    last = offsets[key+1] ## i64
    change = mask*delta
    while k < last
      u = entries[k] ## i64
      count[u] += delta
      total[u] += change
      parity[u] ^= mask
      k += 1
    break if rest == 0
    rest &= rest-1
  active ^ bit

# Both additions individually fit once old leaves. Only the clauses
# containing both of them can still fail.
-> wassat_exchange_pair(nv, ban, chosen, old, u, v) (i64 i64[] i64[] i64 i64 i64) bool
  words = chosen.size
  base = u*(nv+1)*words
  return false if (ban[base+nv*words+(v >> 6)] & (1 << (v & 63))) != 0
  base += v*words
  w = 0
  while w < words
    bits = chosen[w]
    bits ^= 1 << (old & 63) if w == (old >> 6)
    return false if (ban[base+w] & bits) != 0
    w += 1
  true

-> wassat_exchange_covers(active, path, hit, single, need, twice) (i64 i64[] i64[] i64[] i64 i64) bool
  while active != 0
    v = path[ctz(active)]
    need &= (hit[v] ^ -1) | (twice & (single[v] ^ -1))
    twice &= hit[v] ^ -1
    active &= active-1
  need == 0

# Keep a short history of visited sets independent of their slot order.
# A collision can skip a move, never justify accepting an assignment.
-> wassat_exchange_search(groups, twice, target, hit, single, order, ban, offsets, entries,
                          deadline, stream, stop, answer) (i64 i64 i64 i64[] i64[] i64[] i64[] i32[] i16[] i64 i64 i64[] i64[]) i64
  nv = order.size
  path = i64[target]
  chosen = i64[(nv+63) >> 6]
  count = i64[nv]
  total = i64[nv]
  parity = i64[nv]
  locked = i64[nv]
  seen = i64[target]
  stamp = i64[target]
  history = i64[1 << 18]
  keys = i64[nv]
  rng = i64[1]
  rng[0] = 312
  r = 0
  while r < nv
    # Leave the 46-bit fingerprint in the inline integer range even when
    # a worker boxes an intermediate. Use its top 18 bits as the index.
    high = wassat_grouped_draw(rng,1 << 23) ## i64
    keys[order[r]] = (high << 23) | wassat_grouped_draw(rng,1 << 23)
    r += 1
  rng[0] = stream
  tenure = 1+(stream-1)%3
  step = 0 ## i64
  active = 0 ## i64
  signature = 0 ## i64
  sideways = 0 ## i64
  while true
    if (step & 255) == 0 && (clock_ms() >= deadline || wassat_stop_load(stop) != 0)
      return 0
    step += 1
    depth = popcount(active)
    if depth == target
      if wassat_exchange_covers(active,path,hit,single,(1 << groups)-1,twice)
        if wassat_stop_publish(stop,1) == 1
          answer[0] = step-1
          answer[1] = target
          answer[2] = 5
          answer[3+target] = stream
          r = 0
          while r < target
            answer[3+r] = path[r]
            r += 1
        return 0
    if depth == target || step%50000 == 0
      while active != 0
        i = ctz(active)
        active = wassat_exchange_flip(i,path[i],active,path,chosen,offsets,entries,count,total,parity)
      depth = 0
      signature = 0
      sideways = 0
    # Sample free additions and equal-size swaps uniformly. When two
    # candidates share a victim, try growing the set by one immediately.
    swaps = 0 ## i64
    free = 0 ## i64
    victim = -1 ## i64
    pick = -1 ## i64
    other = -1 ## i64
    r = 0
    while r < nv
      v = order[r]
      r += 1
      n = count[v] ## i64
      next if n < 0 || n > 2
      if n == 0
        if depth == target-1
          free = 1
          pick = v
          break
        key = (signature ^ keys[v]) ## i64
        next if locked[v] > step || history[key >> 28] == key
        free += 1
        pick = v if wassat_grouped_draw(rng,free) == 0
      elsif free == 0 && depth >= target-6 && locked[v] <= step
        choices = wassat_exchange_release(n,total[v],parity[v])
        while choices != 0
          i = ctz(choices)
          choices &= choices-1
          key = (signature ^ keys[path[i]] ^ keys[v]) ## i64
          if depth >= target-5
            if stamp[i] == step
              u = seen[i] ## i64
              pair = (key ^ keys[u]) ## i64
              if (depth == target-1 || history[pair >> 28] != pair) && wassat_exchange_pair(nv,ban,chosen,path[i],u,v)
                victim = i
                pick = v
                other = u
                break
            stamp[i] = step
            seen[i] = v
          next if history[key >> 28] == key
          swaps += 1
          if wassat_grouped_draw(rng,swaps) == 0
            victim = i
            pick = v
        break if other >= 0
    # If the walk stalls, release one randomly chosen slot. Discourage
    # immediate reversal for a few steps after any removal.
    if free != 0
      victim = ctz(active ^ -1)
      sideways = 0
    else
      if other < 0 && (swaps == 0 || sideways >= 200)
        next if depth == 0
        mask = active
        skip = wassat_grouped_draw(rng,depth)
        while skip > 0
          mask &= mask-1
          skip -= 1
        victim = ctz(mask)
        pick = -1
        sideways = 0
      else
        sideways = other < 0 ? sideways+1 : 0
      old = path[victim]
      locked[old] = step+1+wassat_grouped_draw(rng,tenure)
      signature ^= keys[old]
      active = wassat_exchange_flip(victim,old,active,path,chosen,offsets,entries,count,total,parity)
    if pick >= 0
      signature ^= keys[pick]
      active = wassat_exchange_flip(victim,pick,active,path,chosen,offsets,entries,count,total,parity)
    if other >= 0
      signature ^= keys[other]
      active = wassat_exchange_flip(ctz(active ^ -1),other,active,path,chosen,offsets,entries,count,total,parity)
    history[signature >> 28] = signature
  0

-> wassat_exchange_start(groups, twice, target, hit, single, order, ban, offsets, entries, deadline, stream, stop, answer)
  Thread.new -> wassat_exchange_search(groups,twice,target,hit,single,order,ban,offsets,entries,deadline,stream,stop,answer)
