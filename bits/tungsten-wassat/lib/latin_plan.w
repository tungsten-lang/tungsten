# A model search for Latin relations with many generating domains.
# Which domains an assignment forces is independent of its value, so
# compile propagation once. The search then performs just table lookups
# between choices instead of repeatedly scanning incident constraints.
use xorshift

# Try adding a seed to a partial closure. At the second visit to each
# relation we either determine its third value or check it if already
# known. Score the proposal by the incidence it resolves. Roll back
# speculative trials and record only the winning seed's operations.
-> wassat_latin_trial(g, offset, queue, seen, hits, starts, inc, scope, ops, meta, commit) (i64 i64 i32[] i8[] i8[] i64[] i64[] i32[] i32[] i64[] bool) i64
  first = offset ## i64
  tail = offset+1 ## i64
  queue[offset] = g
  seen[g] = 1
  score = 0 ## i64
  while offset < tail
    v = queue[offset] ## i64
    offset += 1
    j = starts[v] ## i64
    score += starts[v+1]-j
    while j < starts[v+1]
      k = inc[j] ## i64
      j += 1
      hits[k] += 1
      next if hits[k] != 2
      base = 3*k ## i64
      a = scope[base] ## i64
      b = scope[base+1] ## i64
      c = scope[base+2] ## i64
      missing = 2 ## i64
      if seen[a] == 0
        missing = 0
        c = a
        a = b
        b = scope[base+2]
      elsif seen[b] == 0
        missing = 1
        c = b
        b = scope[base+2]
      if commit
        p = meta[0] ## i64
        ops[p] = a
        ops[p+1] = b
        ops[p+2] = c
        ops[p+3] = seen[c] == 0 ? base+missing : -1-base-missing
        meta[0] += 4
      if seen[c] == 0
        queue[tail] = c
        tail += 1
        seen[c] = 1
  return tail if commit
  while tail > first
    tail -= 1
    v = queue[tail]
    seen[v] = 0
    j = starts[v]
    while j < starts[v+1]
      hits[inc[j]] -= 1
      j += 1
  score

# Each record holds two known inputs, a destination and a function
# index, complemented for checks. A negative first input means branch.
-> wassat_latin_run_plan(ops, funcs, value, p, width, rng, meta) (i32[] i8[] i32[] i64 i64 i64[] i64[]) bool
  while p < meta[0]
    a = ops[p] ## i64
    dest = ops[p+2] ## i64
    if a < 0
      if (meta[1] & 8191) == 0 && (meta[1] >= meta[2] || clock_ms() >= meta[3])
        meta[4] = 1
        return false
      meta[1] += 1
      start = (wassat_xorshift32(rng)*width)>>32 ## i64
      i = 0 ## i64
      while i < width && meta[4] == 0
        value[dest] = (start+i)%width
        return true if wassat_latin_run_plan(ops,funcs,value,p+4,width,rng,meta)
        i += 1
      return false
    f = ops[p+3] ## i64
    index = f < 0 ? -1-f : f ## i64
    result = funcs[(index*width+value[a])*width+value[ops[p+1]]]-1 ## i64
    if f < 0
      return false if value[dest] != result
    else
      value[dest] = result
    p += 4
  true

-> wassat_latin_plan(scope0, scope1, scope2, starts, inc, funcs, width, values, meta) (i64[] i64[] i64[] i64[] i64[] i8[] i64 i32[] i64[]) bool
  n = values.size ## i64
  m = inc.size / 3 ## i64
  scope = i32[3*m]
  i = 0 ## i64
  while i < m
    scope[3*i] = scope0[i]
    scope[3*i+1] = scope1[i]
    scope[3*i+2] = scope2[i]
    i += 1
  queue = i32[n]
  seen = i8[n]
  hits = i8[m]
  rng = i64[1]
  rng[0] = 1
  ops = i32[4*(n+m)]
  best = i32[ops.size]
  limit = 33 ## i64
  # Vary the relative importance of the greedy score and the random
  # tie break. Stop constructing a plan once it cannot improve the best.
  trial = 0 ## i64
  while trial < 300
    i = 0
    while i < n
      seen[i] = 0
      i += 1
    i = 0
    while i < m
      hits[i] = 0
      i += 1
    meta[0] = 0
    bound = 0 ## i64
    seeds = 0 ## i64
    while bound < n && seeds < limit
      return false if clock_ms() >= meta[3]
      high = -1 ## i64
      key = 0 ## i64
      i = 0
      while i < n
        if seen[i] == 0
          score = wassat_latin_trial(i,bound,queue,seen,hits,starts,inc,scope,ops,meta,false) ## i64
          score = 10*score+((wassat_xorshift32(rng)*(10+10*(trial%4)))>>32)
          if score > high
            key = i
            high = score
        i += 1
      seeds += 1
      ops[meta[0]] = -1
      ops[meta[0]+2] = key
      meta[0] += 4
      bound = wassat_latin_trial(key,bound,queue,seen,hits,starts,inc,scope,ops,meta,true)
    if bound == n && seeds < limit
      limit = seeds
      i = 0
      while i < meta[0]
        best[i] = ops[i]
        i += 1
      break if seeds <= 12
    trial += 1
  return false if limit > 32
  meta[0] = 4*(m+limit)
  meta[5] = limit
  wassat_latin_run_plan(best,funcs,values,0,width,rng,meta)
