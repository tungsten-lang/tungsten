# R-Novelty+ with the default noise (1/2) and a one percent random walk.
# An opt-in SAT proposal only. The search never changes the input clauses.
# The random stream, tie-breaking and order of queue updates allow replay
# of published UBCSAT experiments. See docs/sc2026-coverage.md.
use solver

# MT19937, with the 2002 single-word initialization. Keep unsigned words
# in i64 for logical right shifts. Twist one word at a time in a ring.
-> wassat_mt19937(seed) (i64) i64[]
  state = i64[625]
  state[0] = seed
  i = 1
  while i < 624
    x = state[i-1] ## i64
    state[i] = (1812433253*(x ^ (x>>30))+i)&4294967295
    i += 1
  state

-> wassat_mt_draw(state) (i64[]) i64
  i = state[624] ## i64
  j = i+1 ## i64
  j = 0 if j == 624
  k = i+397 ## i64
  k -= 624 if k >= 624
  pair = (state[i]&2147483648) | (state[j]&2147483647) ## i64
  x = state[k] ^ (pair>>1) ## i64
  x ^= 2567483615 if (pair&1) != 0
  state[i] = x; state[624] = j
  x ^= x>>11
  x ^= (x<<7)&2636928640
  x ^= (x<<15)&4022730752
  x ^ (x>>18)

# The Maxima DIMACS exporter sorted sets of signed integers first. The
# strings in each printed set were then ordered as decimal text. Normalize
# to six digits and break prefix ties by length, so 1 < 10 < 100 < 2.
-> wassat_rnovelty_text_key(lit, offset) (i64 i64) i64
  x = offset+(lit < 0 ? -lit : lit) ## i64
  digits = 6
  while x < 100000
    x *= 10; digits -= 1
  (lit < 0 ? 0 : 8000000) + 8*x + digits

-> wassat_rnovelty_before(data, offs, lens, a, b) (i32[] i64[] i64[] i64 i64) bool
  i = 0
  while i < lens[a] && i < lens[b]
    x = data[offs[a]+i] ## i64
    y = data[offs[b]+i] ## i64
    return x < y if x != y
    i += 1
  lens[a] < lens[b]

-> wassat_rnovelty_order(data, offs, lens, order, offset, deadline) (i32[] i64[] i64[] i32[] i64 i64) bool
  nc = order.size ## i64
  buf = i32[nc]
  keys = i64[32]
  pass = 0
  while pass < 2
    c = 0
    while c < nc
      return false if (c&4095) == 0 && clock_ms() >= deadline
      p = offs[c] ## i64
      i = 0
      while i < lens[c]
        lit = data[p+i] ## i64
        key = pass == 0 ? lit : wassat_rnovelty_text_key(lit,offset)
        j = i
        while j > 0 && keys[j-1] > key
          keys[j] = keys[j-1]; data[p+j] = data[p+j-1]
          j -= 1
        keys[j] = key; data[p+j] = lit
        i += 1
      c += 1
    break if pass == 1

    width = 1
    while width < nc
      return false if clock_ms() >= deadline
      lo = 0
      while lo < nc
        mid = (lo+width).min(nc)
        hi = (mid+width).min(nc)
        a = lo; b = mid; i = lo
        while i < hi
          if b < hi && (a >= mid || wassat_rnovelty_before(data,offs,lens,order[b],order[a]))
            buf[i] = order[b]; b += 1
          else
            buf[i] = order[a]; a += 1
          i += 1
        lo = hi
      i = 0
      while i < nc
        order[i] = buf[i]; i += 1
      width *= 2
    pass += 1
  true

# Use a private literal array. After building the two occurrence lists for
# each variable, only the variable IDs are needed in the scoring loop.
-> wassat_rnovelty_prepare(ls, offs, lens, data, order, index, occ, offset, maxima, deadline) (i64[] i64[] i64[] i32[] i32[] i32[] i32[] i64 bool i64) i64
  nv = (index.size-4) >> 1
  stamp = i32[nv+1]
  nc = order.size ## i64
  c = 0; p = 0
  while c < nc
    return -1 if (c&8191) == 0 && clock_ms() >= deadline
    return -1 if offs[c] != p || lens[c] < 1 || lens[c] > 32 || lens[c] > data.size-p
    order[c] = c
    last = p+lens[c] ## i64
    while p < last
      lit = ls[p] ## i64
      v = lit < 0 ? -lit : lit
      return -1 if v < 1 || v > nv || stamp[v] == c+1
      stamp[v] = c+1
      data[p] = lit
      k = 2*v+(lit > 0 ? 1 : 0)
      index[k] += 1
      p += 1
    c += 1
  return -1 if p != data.size
  if maxima
    return -1 unless wassat_rnovelty_order(data,offs,lens,order,offset,deadline)
  i = 1; degree = 0
  while i < index.size
    degree = index[i] if index[i] > degree
    index[i] += index[i-1]; i += 1
  i = nc
  while i > 0
    i -= 1; c = order[i]
    p = offs[c]; last = p+lens[c]
    while p < last
      lit = data[p]
      v = lit < 0 ? -lit : lit
      k = 2*v+(lit > 0 ? 1 : 0)
      index[k] -= 1; occ[index[k]] = c
      p += 1
  degree

# State packs the true literal count above the XOR of the IDs of its
# satisfiers. With one true literal the low bits identify its sole support.
# score[v] is the change in unsatisfied clauses from flipping v.
-> wassat_rnovelty_init(data, offs, lens, order, state, bad, slot, value, score) (i32[] i64[] i64[] i32[] i32[] i32[] i32[] i8[] i32[]) i64
  i = 0; size = 0
  while i < order.size
    c = order[i] ## i64
    p = offs[c] ## i64
    last = p+lens[c] ## i64
    word = 0 ## i64
    while p < last
      lit = data[p] ## i64
      v = lit < 0 ? -lit : lit
      data[p] = v
      word = (word^v)+65536 if (value[v] == 1) == (lit > 0)
      p += 1
    state[c] = word
    if word == 0
      slot[c] = size; bad[size] = c; size += 1
      p = offs[c]
      while p < last
        score[data[p]] -= 1; p += 1
    elsif word < 131072
      score[word-65536] += 1
    i += 1
  size

# At noise 1/2 the runner-up wins exactly when the best variable
# was flipped most recently and its advantage is one. Equal scores
# prefer older variables. Equal ages retain the first occurrence.
-> wassat_rnovelty_pick(data, p, n, score, age) (i32[] i64 i64 i32[] i64[]) i64
  best = data[p] ## i64
  return best if n == 1
  recent = best; other = 0
  last = p+n ## i64
  p += 1
  while p < last
    v = data[p] ## i64
    recent = v if age[v] > age[recent]
    if score[v] < score[best] || (score[v] == score[best] && age[v] < age[best])
      other = best; best = v
    elsif other == 0 || score[v] < score[other] || (score[v] == score[other] && age[v] < age[other])
      other = v
    p += 1
  return other if best == recent && score[other] == score[best]+1
  best

# Append newly broken clauses before removing repaired ones by swapping
# with the tail. Changing this order would change the next random choice.
# Compact just the 0/1 and 1/2 transitions into a small event list first.
-> wassat_rnovelty_steps(data, offs, lens, state, index, occ, bad, slot, value, score,
                         rng, degree, size, deadline, limit, work) (i32[] i64[] i64[] i32[] i32[] i32[] i32[] i32[] i8[] i32[] i64[] i64 i64 i64 i64 i64[]) i64
  age = i64[value.size]
  events = i32[degree]; rows = i32[degree]
  t = 1 ## i64
  best = size; found = t
  while size > 0 && t < limit
    break if (t&8191) == 0 && clock_ms() >= deadline
    t += 1
    random = wassat_mt_draw(rng) <= 42949672
    c = bad[wassat_mt_draw(rng)%size] ## i64
    p = offs[c] ## i64
    v = 0 ## i64
    if random
      v = data[p+wassat_mt_draw(rng)%lens[c]]
    else
      v = wassat_rnovelty_pick(data,p,lens[c],score,age)
    age[v] = t
    side = 2*v+value[v] ## i64
    value[v] ^= 1

    i = index[side] ## i64
    last = index[side+1] ## i64
    n = 0 ## i64
    while i < last
      r = occ[i] ## i64
      x = state[r] ## i64
      state[r] = (x^v)-65536
      events[n] = x; rows[n] = r
      n += 1 if x < 196608
      i += 1
    i = 0
    while i < n
      x = events[i]
      if x < 131072
        score[v] -= 1
        r = rows[i]; bad[size] = r; slot[r] = size; size += 1
        p = offs[r]
        stop = p+lens[r] ## i64
        while p < stop
          score[data[p]] -= 1; p += 1
      else
        score[(x^v)-131072] += 1
      i += 1

    side ^= 1
    i = index[side]; last = index[side+1]
    n = 0
    while i < last
      r = occ[i]
      x = state[r]
      state[r] = (x^v)+65536
      events[n] = x; rows[n] = r
      n += 1 if x < 131072
      i += 1
    i = 0
    while i < n
      x = events[i]
      if x == 0
        score[v] += 1
        r = rows[i]; size -= 1
        q = slot[r] ## i64
        moved = bad[size] ## i64
        bad[q] = moved; slot[moved] = q
        p = offs[r]; stop = p+lens[r]
        while p < stop
          score[data[p]] += 1; p += 1
      else
        score[x-65536] -= 1
      i += 1
    if size < best
      best = size; found = t
  work[0] = t; work[1] = best; work[2] = found; work[3] = size
  size

# The initial assignment counts as step one. Offset restores any leading
# unused variable IDs removed by dense renumbering. They consume draws,
# but do not occur in the model we return to the caller.
-> wassat_rnovelty(f, deadline, work, seed, maxima = false, offset = 0, limit = 4294967295)
  return nil if work.size < 4 || seed < 0 || seed > 4294967295 || offset < 0 || offset > 65535
  return nil if limit < 1 || clock_ms() >= deadline
  return nil if !f.has_key?("flat_ncl") || f["flat_lits_bits"] == 32
  nv = f["nvars"]; nc = f["flat_ncl"]; nl = f["flat_nlits"]
  return nil if nv < 1 || nv > 65535 || nc < 1 || nc > 1000000 || nl < nc || nl > 6000000
  ls = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  return nil if ls.size < nl || offs.size < nc || lens.size < nc
  data = i32[nl]; order = i32[nc]; index = i32[2*nv+4]; occ = i32[nl]
  degree = wassat_rnovelty_prepare(ls,offs,lens,data,order,index,occ,offset,maxima,deadline)
  return nil if degree < 1 || clock_ms() >= deadline
  value = i8[nv+1]; score = i32[nv+1]
  state = i32[nc]; bad = i32[nc]; slot = i32[nc]
  rng = wassat_mt19937(seed)
  i = 0
  while i < offset
    draw = wassat_mt_draw(rng); i += 1
  v = 1
  while v <= nv
    value[v] = wassat_mt_draw(rng)&1
    v += 1
  size = wassat_rnovelty_init(data,offs,lens,order,state,bad,slot,value,score)
  return nil if clock_ms() >= deadline
  left = wassat_rnovelty_steps(data,offs,lens,state,index,occ,bad,slot,value,score,rng,degree,size,deadline,limit,work)
  return nil if left != 0 || clock_ms() >= deadline
  model = i64[nv]
  v = 1
  while v <= nv
    model[v-1] = value[v] == 1 ? v : -v
    v += 1
  return nil unless wassat_model_satisfies?(f,model)
  model
