# Sparse two-coloring. For each positive triple, a negative copy bans
# the other monochromatic color. A longer negative row may replace
# several such bans. Start by trying to satisfy the stronger system.
# With one unmatched monochromatic triple, exchange colors if necessary
# and check whether the original clauses already accept the coloring.
use solver
use xorshift

# Each mixed triple has one odd vertex. Its flip would break the
# triple. Keep these counts and a packed list of monochromatic triples
# up to date in time proportional to the degree of the flipped vertex.
-> wassat_triple_flip(v, offset, refs, parity, odd, breaks, bits, bad, index, count) (i64 i32[] i32[] i32[] i32[] i32[] i8[] i32[] i32[] i64) i64
  k = offset[v] ## i64
  while k < offset[v+1]
    t = refs[k] ## i64
    y = odd[t] ## i64
    if y == 0
      count -= 1
      j = index[t] ## i64
      bad[j] = bad[count]
      index[bad[j]] = j
      breaks[v] += 1
      odd[t] = v
    elsif y == v
      breaks[v] -= 1
      bad[count] = t
      index[t] = count
      count += 1
      odd[t] = 0
    else
      # XOR of all three vertex IDs recovers the remaining one.
      z = parity[t] ^ v ^ y ## i64
      breaks[y] -= 1
      breaks[z] += 1
      odd[t] = z
    k += 1
  bits[v] ^= 1
  count

-> wassat_triple_sample(triples, offset, refs, paired, bits, deadline, limit, work) (i32[] i32[] i32[] i8[] i8[] i64 i64 i64[]) i64
  size = triples.size / 3 ## i64
  bad = i32[size]
  index = i32[size]
  odd = i32[size]
  parity = i32[size]
  breaks = i32[bits.size]
  rng = i64[1]
  rng[0] = 42
  count = size ## i64
  t = 0 ## i64
  while t < size
    bad[t] = t
    index[t] = t
    parity[t] = triples[3*t] ^ triples[3*t+1] ^ triples[3*t+2]
    t += 1
  # Fixed-point weights (10/den)^breaks, cycling cb across restarts after an
  # initial cb=2.5 (den=25) run. Three weights fit in 31 bits, so the product
  # with a 32-bit draw is safe in a signed machine word.
  weights = i64[129]
  cb_dens = i64[5]
  cb_dens[0] = 25; cb_dens[1] = 22; cb_dens[2] = 20; cb_dens[3] = 23; cb_dens[4] = 21
  step = 0 ## i64
  next_restart = 0 ## i64
  restart = 0 ## i64
  while step < limit
    return -1 if (step & 16383) == 0 && clock_ms() >= deadline
    if step == next_restart
      den = cb_dens[restart % 5]
      weights[0] = 1 << 29
      i = 1 ## i64
      while i < weights.size
        weights[i] = (weights[i-1]*10) / den
        weights[i] = 1 if weights[i] == 0
        i += 1
      i = 1
      while i < bits.size
        if offset[i] != offset[i+1] && wassat_xorshift32(rng) >= 2147483648
          count = wassat_triple_flip(i,offset,refs,parity,odd,breaks,bits,bad,index,count)
        i += 1
      next_restart = restart == 0 ? 5000000 : step + 12000000
      restart += 1
    work[0] = step
    return 0 if count == 0
    if count == 1 && paired[bad[0]] == 0
      return 1 ^ bits[triples[3*bad[0]]]
    t = 3*bad[(wassat_xorshift32(rng)*count) >> 32]
    a = triples[t] ## i64
    b = triples[t+1] ## i64
    c = triples[t+2] ## i64
    x = weights[breaks[a]] ## i64
    y = weights[breaks[b]] ## i64
    z = weights[breaks[c]] ## i64
    draw = (wassat_xorshift32(rng)*(x+y+z)) >> 32 ## i64
    v = draw < x ? a : (draw < x+y ? b : c) ## i64
    count = wassat_triple_flip(v,offset,refs,parity,odd,breaks,bits,bad,index,count)
    step += 1
  -1

# Index unordered triples by incidence. A missing mate is a candidate
# for the single exception, never evidence that an exception is legal.
-> wassat_triple_mates(lits, offs, lens, nc, triples, offset, refs, paired) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i8[]) bool
  c = 0 ## i64
  while c < nc
    p = offs[c] ## i64
    if lens[c] == 3 && lits[p] < 0
      a = -lits[p] ## i64
      b = -lits[p+1] ## i64
      d = -lits[p+2] ## i64
      return false if a == b || a == d || b == d
      k = offset[a] ## i64
      while k < offset[a+1]
        i = 3*refs[k] ## i64
        x = triples[i] ## i64
        y = triples[i+1] ## i64
        z = triples[i+2] ## i64
        if (x == b || y == b || z == b) && (x == d || y == d || z == d)
          paired[refs[k]] = 1
          break
        k += 1
      return false if k == offset[a+1]
    c += 1
  true

-> wassat_triple_walk_model(f, deadline, work, limit = 300000000)
  nv = f["nvars"]
  nc = f["flat_ncl"]
  return nil if nv < 3 || nv > 500000 || nc < 2 || nc > 2000000 || f["flat_lits_bits"] == 32
  return nil if clock_ms() >= deadline || limit <= 0
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  offset = i32[nv+2]
  size = 0
  c = 0
  while c < nc
    w = lens[c] ## i64
    p = offs[c] ## i64
    return nil if w < 3 || w > 16
    if lits[p] > 0
      a = lits[p] ## i64
      b = lits[p+1] ## i64
      d = lits[p+2] ## i64
      return nil if w != 3 || b <= 0 || d <= 0 || a == b || a == d || b == d
      offset[a] += 1
      offset[b] += 1
      offset[d] += 1
      size += 1
    else
      j = 1
      while j < w
        return nil if lits[p+j] >= 0
        j += 1
    c += 1
  return nil if size == 0 || size == nc
  v = 1
  while v <= nv+1
    return nil if offset[v] > 128
    offset[v] += offset[v-1]
    v += 1
  triples = i32[3*size]
  refs = i32[3*size]
  paired = i8[size]
  t = size
  c = nc
  while c > 0
    c -= 1
    p = offs[c]
    if lits[p] > 0
      t -= 1
      j = 0
      while j < 3
        v = lits[p+j]
        triples[3*t+j] = v
        offset[v] -= 1
        refs[offset[v]] = t
        j += 1
  return nil unless wassat_triple_mates(lits,offs,lens,nc,triples,offset,refs,paired)
  bits = i8[nv+1]
  swap = wassat_triple_sample(triples,offset,refs,paired,bits,deadline,limit,work)
  return nil if swap < 0 || clock_ms() >= deadline
  model = i64[nv]
  v = 1
  while v <= nv
    model[v-1] = bits[v] == swap ? -v : v
    v += 1
  return nil unless wassat_model_satisfies?(f,model)
  model
