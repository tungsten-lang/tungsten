# Clauses over repeatedly paired bits can be read as forbidden tuples over
# four-valued variables. Changing a pair together can cross a barrier that
# defeats single-bit flips. Every scope must use distinct complete pairs.
use backdoor

-> wassat_paired_domains(lits, offs, lens, nv, nc, partner, code, tuples, heads) (i64[] i64[] i64[] i64 i64 i32[] i32[] i32[] i32[]) bool
  # The walk draws one initial value per block. Number blocks by clause
  # order so that renaming DIMACS variables leaves the trajectory intact.
  # Start with rows led by the same pair value as the first row, then
  # number any remaining pairs in encounter order. The sign of each
  # one-based code records which bit comes first.
  blocks = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    len = lens[ci] ## i64
    return false if len < 4 || len > 12 || (len & 1) != 0
    off = offs[ci] ## i64
    j = 0 ## i64
    while j < len
      a = lits[off+j] ## i64
      b = lits[off+j+1] ## i64
      a = -a if a < 0
      b = -b if b < 0
      return false if a == b || a < 1 || b < 1 || a > nv || b > nv
      if partner[a] == 0 && partner[b] == 0
        partner[a] = b
        partner[b] = a
      elsif partner[a] != b
        return false
      if j == 0 && code[a] == 0 && (lits[off] < 0) == (lits[offs[0]] < 0) && (lits[off+1] < 0) == (lits[offs[0]+1] < 0)
        blocks += 1
        code[a] = blocks
        code[b] = -blocks
      j += 2
    ci += 1
  stamp = i32[nv >> 1]
  ci = 0
  while ci < nc
    off = offs[ci]
    j = 0
    while j < lens[ci]
      a = lits[off+j]
      b = lits[off+j+1]
      v = a > 0 ? a : -a
      if code[v] == 0
        blocks += 1
        code[v] = blocks
        code[partner[v]] = -blocks
      block = (code[v] > 0 ? code[v] : -code[v])-1 ## i64
      return false if stamp[block] == ci+1
      stamp[block] = ci+1
      first = (a < 0 ? 1 : 0) ## i64
      second = (b < 0 ? 1 : 0) ## i64
      key = 4*block + (code[v] > 0 ? 2*first+second : first+2*second) ## i64
      tuples[6*ci+(j >> 1)] = key
      heads[key+1] += 1
      j += 2
    ci += 1
  2*blocks == nv

# A violated tuple contributes one to the gain for leaving each current
# value. A tuple one variable away from violation charges that alternative.
# XOR of the mismatches identifies the last remaining alternative in O(1).
-> wassat_tuple_update(ci, change, lens, tuples, distance, remaining, scores,
                       bad, index, size) (i64 i64 i64[] i32[] i32[] i32[] i32[] i32[] i32[] i64) i64
  if distance[ci] == 0
    if change == 1
      index[ci] = size
      bad[size] = ci
      size += 1
    else
      size -= 1
      last = bad[size] ## i64
      bad[index[ci]] = last
      index[last] = index[ci]
    j = 0 ## i64
    while j < (lens[ci] >> 1)
      scores[tuples[6*ci+j]] += change
      j += 1
  elsif distance[ci] == 1
    scores[remaining[ci]] += change
  size

-> wassat_tuple_walk(lens, tuples, heads, occ, values, nc, deadline) (i64[] i32[] i32[] i32[] i32[] i64 i64) i64
  distance = i32[nc]
  remaining = i32[nc]
  scores = i32[4*values.size]
  bad = i32[nc]
  index = i32[nc]
  rng = i64[1]
  rng[0] = 1
  size = 0 ## i64
  step = 0 ## i64
  while step < 250000
    return 0 if (step & 255) == 0 && clock_ms() >= deadline
    if step%20000 == 0
      i = 0 ## i64
      while i < values.size
        values[i] = wassat_xorshift32(rng)&3
        j = 0 ## i64
        while j < 4
          scores[4*i+j] = 0
          j += 1
        i += 1
      size = 0
      ci = 0 ## i64
      while ci < nc
        distance[ci] = 0
        remaining[ci] = 0
        j = 0
        while j < (lens[ci] >> 1)
          key = tuples[6*ci+j] ## i64
          if values[key >> 2] != (key&3)
            distance[ci] += 1
            remaining[ci] ^= key
          j += 1
        size = wassat_tuple_update(ci,1,lens,tuples,distance,remaining,scores,bad,index,size)
        ci += 1
    return step+1 if size == 0
    ci = bad[wassat_xorshift32(rng)%size]
    noisy = wassat_xorshift32(rng)%100 < 20
    best = nc+1 ## i64
    ties = 0 ## i64
    pick = 0 ## i64
    j = 0
    while j < (lens[ci] >> 1)
      current = tuples[6*ci+j] ## i64
      key = current & -4 ## i64
      while key < (current & -4)+4
        if key != current
          delta = (noisy ? 0 : scores[key]-scores[current]) ## i64
          if delta < best
            best = delta
            ties = 0
          if delta == best
            ties += 1
            pick = key if wassat_xorshift32(rng)%ties == 0
        key += 1
      j += 1
    block = pick >> 2 ## i64
    key = 4*block+values[block]
    # Only tuples requesting the old or new value change their distance.
    change = 1 ## i64
    while change >= -1
      i = heads[key]
      while i < heads[key+1]
        ci = occ[i]
        size = wassat_tuple_update(ci,-1,lens,tuples,distance,remaining,scores,bad,index,size)
        distance[ci] += change
        remaining[ci] ^= key
        size = wassat_tuple_update(ci,1,lens,tuples,distance,remaining,scores,bad,index,size)
        i += 1
      change -= 2
      key = pick
    values[block] = pick&3
    step += 1
    return step if size == 0
  0

-> wassat_paired_walk(formula, result, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return result if nv < 4 || nv > 1024 || (nv&1) != 0 || nc < 1 || nc > 100000
  return result if formula["flat_lits_bits"] == 32 || clock_ms() >= deadline
  partner = i32[nv+1]
  code = i32[nv+1]
  heads = i32[2*nv+1]
  tuples = i32[6*nc]
  lens = formula["flat_lens"]
  return result unless wassat_paired_domains(formula["flat_lits"],formula["flat_offs"],lens,nv,nc,partner,code,tuples,heads)
  cursor = i32[2*nv]
  i = 0
  while i < 2*nv
    heads[i+1] += heads[i]
    cursor[i] = heads[i]
    i += 1
  occ = i32[heads[2*nv]]
  ci = 0
  while ci < nc
    j = 0
    while j < (lens[ci] >> 1)
      key = tuples[6*ci+j]
      occ[cursor[key]] = ci
      cursor[key] += 1
      j += 1
    ci += 1
  values = i32[nv >> 1]
  steps = wassat_tuple_walk(lens,tuples,heads,occ,values,nc,deadline)
  return result if steps == 0
  model = i64[nv]
  v = 1
  while v <= nv
    mask = code[v] > 0 ? 2 : 1
    block = (code[v] > 0 ? code[v] : -code[v])-1
    model[v-1] = (values[block] & mask) != 0 ? v : -v
    v += 1
  return result unless wassat_model_satisfies?(formula,model)
  result["model"] = model
  result["status"] = 1
  result["recognized"] = true
  result["bits"] = nv
  result["samples"] = nc
  result["trials"] = steps
  result
