# Search the same four-depth chart as keychart.w, but replace a whole
# key in one move. Each nibble is a one-hot depth. The bounded catalog
# enforces adjacency even when no single-position change is legal.
use keychart
use xorshift

-> wassat_key_words(words, positions, i, prev, code, count) (i64[] i64 i64 i64 i64 i64) i64
  if i == positions
    words[count] = code
    return count+1
  d = 0 ## i64
  while d < 4
    if i == 0 || (d-prev <= 1 && prev-d <= 1)
      count = wassat_key_words(words,positions,i+1,d,code | (1 << (4*i+d)),count)
    d += 1
  count

-> wassat_key_pick(rng, n) (i64[] i64) i64
  (wassat_xorshift32(rng)*n)>>32

# Compute each lock's union and the union with any one contributing
# key removed. Bits shared by multiple keys survive every removal.
-> wassat_key_violations(nk, nl, allowed, value, union_bits, without, bad) (i64 i64 i8[] i64[] i64[] i64[] i64[]) i64
  total = 0 ## i64
  lock = 0 ## i64
  while lock < nl
    base = lock*nk ## i64
    seen = 0 ## i64
    shared = 0 ## i64
    k = 0 ## i64
    while k < nk
      if allowed[base+k] == 1
        shared |= seen & value[k]
        seen |= value[k]
      k += 1
    union_bits[lock] = seen
    k = 0
    while k < nk
      if allowed[base+k] == 1
        without[base+k] = seen & ((value[k] ^ -1) | shared)
      elsif (value[k] & seen) == value[k]
        bad[total] = base+k
        total += 1
      k += 1
    lock += 1
  total

# If this lock denies the moving key, charge every new word it would
# admit. Otherwise, for each denied key, charge words that supply all
# its currently missing bits. Constant terms do not affect the choice.
-> wassat_key_costs(nk, nl, allowed, value, union_bits, without, weights, key, words, count, costs, compact) (i64 i64 i8[] i64[] i64[] i64[] i64[] i64 i64[] i64 i64[] bool)
  i = 0 ## i64
  while i < count
    costs[i] = 0
    i += 1
  lock = 0 ## i64
  while lock < nl
    base = lock*nk ## i64
    if allowed[base+key] == 0
      mask = union_bits[lock] ## i64
      weight = weights[base+key] ## i64
      i = 0
      while i < count
        costs[i] += (words[i] & mask) == words[i] ? weight : 0
        i += 1
    else
      # For master-key systems, prefer moves that introduce fewer
      # additional depths. Smaller products leave more words available
      # to the private keys of other locks.
      if compact
        mask = without[base+key] ^ -1
        i = 0
        while i < count
          costs[i] += popcount(words[i] & mask)
          i += 1
      k = 0 ## i64
      while k < nk
        if allowed[base+k] == 0
          missing = value[k] & (without[base+key] ^ -1) ## i64
          if missing != 0
            weight = weights[base+k]
            i = 0
            while i < count
              costs[i] += (words[i] & missing) == missing ? weight : 0
              i += 1
        k += 1
    lock += 1

-> wassat_key_word_walk(nk, nl, np, allowed, out, meta, deadline) (i64 i64 i64 i8[] i64[] i64[] i64) bool
  return false if np < 2 || np > 8
  # At most 4 initial choices followed by at most 3 per position.
  words = i64[4*2187]
  count = wassat_key_words(words,np,0,0,0,0) ## i64
  costs = i64[count]
  value = i64[nk]
  weights = i64[nk*nl]
  bad = i64[nk*nl]
  without = i64[nk*nl]
  union_bits = i64[nl]
  banned = i64[nk]
  members = i64[nk*nl]
  sizes = i64[nl]
  degree = i64[nk]
  rng = i64[1]
  i = 0 ## i64
  while i < nk*nl
    if allowed[i] == 1
      degree[i%nk] += 1
      lock = i / nk ## i64
      members[lock*nk+sizes[lock]] = i%nk
      sizes[lock] += 1
    i += 1
  master = -1 ## i64
  i = 0
  while i < nk
    master = i if degree[i] == nl
    i += 1
  compact = master >= 0
  if nk > 64 || nl > 64
    # A dense chart would make each complete move scan expensive.
    return false unless compact
    i = 0
    while i < nk
      return false if i != master && degree[i] > 128
      i += 1
  weight = compact ? 24 : 8 ## i64
  noise = compact ? 34 : 18 ## i64
  meta[0] = count
  meta[1] = 0
  meta[2] = nk*nl
  seed = 0 ## i64
  step = 0 ## i64
  while meta[1] < 5000000
    return false if clock_ms() >= deadline
    # Restart from a fresh legal placement. A plateau can leave the
    # same few unavoidable violations trading places indefinitely.
    if step == 0 || step >= 400000
      step = 0
      seed += 1
      rng[0] = seed
      i = 0
      while i < nk
        value[i] = words[wassat_key_pick(rng,count)]
        banned[i] = 0
        i += 1
      # Start a universal key at the minimum depth. Other keys can
      # share this depth everywhere without accidental exclusions.
      value[master] = words[0] if compact
      i = 0
      while i < nk*nl
        weights[i] = weight
        i += 1
    step += 1
    meta[1] += 1
    n = wassat_key_violations(nk,nl,allowed,value,union_bits,without,bad) ## i64
    meta[2] = n if n < meta[2]
    if n == 0
      i = 0
      while i < nk*np
        out[i] = ctz((value[i / np] >> (4*(i%np))) & 15)
        i += 1
      return true
    # Change either side of a violation. Prefer an authorized key
    # whose removal is enough to restore the missing exclusion.
    pair = bad[wassat_key_pick(rng,n)] ## i64
    key = pair%nk ## i64
    lock = pair / nk
    if wassat_key_pick(rng,3) > 0 && sizes[lock] > 0
      trial = 0 ## i64
      while trial < 12
        contributor = members[lock*nk+wassat_key_pick(rng,sizes[lock])] ## i64
        if (value[key] & (without[lock*nk+contributor] ^ -1)) != 0 && banned[contributor] < step
          key = contributor
          break
        trial += 1
    key = wassat_key_pick(rng,nk) if step%6 == 0
    next if key == master || banned[key] > step
    wassat_key_costs(nk,nl,allowed,value,union_bits,without,weights,key,words,count,costs,compact)
    best = 1000000000 ## i64
    old = 0 ## i64
    pick = 0 ## i64
    ties = 0 ## i64
    i = 0
    while i < count
      if words[i] == value[key]
        old = costs[i]
      else
        if costs[i] < best
          best = costs[i]
          ties = 0
        if costs[i] == best
          ties += 1
          pick = i if wassat_key_pick(rng,ties) == 0
      i += 1
    if old <= best
      i = 0
      while i < n
        weights[bad[i]] += 1
        i += 1
    if step%500 == 0
      i = 0
      while i < nk*nl
        weights[i] = weight / 2+weights[i] / 2
        i += 1
    if best <= old+wassat_key_pick(rng,noise) || wassat_key_pick(rng,50) == 0
      value[key] = words[pick]
      banned[key] = step+1
  false

-> wassat_key_word_model(formula, deadline, stats)
  plan = wassat_keychart_plan(formula,true)
  return nil if plan == nil
  size = plan["meta"]
  return nil unless wassat_key_word_walk(size[0],size[1],size[2],plan["allowed"],plan["value"],stats,deadline)
  wassat_keychart_rebuild(plan["allowed"],plan["value"],plan["count"],plan["other"],plan["dist"],
    plan["weight"],plan["gain"],plan["state"],size[0],size[1],size[2],4)
  wassat_keychart_phases(plan["value"],plan["count"],plan["allowed"],plan["dist"],plan["mutable"],
    plan["wkey"],plan["wlock"],plan["phases"],plan["sign"],size[0],size[1],size[2],formula["nvars"])
  return nil unless wassat_model_satisfies?(formula,plan["phases"])
  plan["phases"]
